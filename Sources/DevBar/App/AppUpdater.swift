import AppKit
import DevBarCore
import Foundation
import os

@MainActor
@Observable
final class AppUpdater {
  enum State: Equatable {
    case idle
    case checking
    case upToDate(version: String)
    case available(AppUpdateRelease)
    case downloading(AppUpdateRelease, progress: Double?)
    case verifying(AppUpdateRelease)
    case readyToInstall(AppUpdateRelease, stagedAppURL: URL)
    case installing(AppUpdateRelease)
    case failed(message: String, release: AppUpdateRelease?)
  }

  static let latestReleaseEndpoint = URL(
    string: "https://api.github.com/repos/mingyik/DevBar/releases/latest")!

  private(set) var state: State = .idle
  let currentVersion: String
  private let bundleURL: URL
  private let endpoint: URL
  private let logger = Logger(subsystem: "local.devbar.app", category: "update")
  private var activeTask: Task<Void, Never>?
  private var activeDownload: URLSessionDownloadTask?
  private var activeSession: URLSession?
  private var stagingDirectory: URL?

  init(
    currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
      as? String ?? "0.0.0",
    bundleURL: URL = Bundle.main.bundleURL,
    endpoint: URL = AppUpdater.latestReleaseEndpoint
  ) {
    self.currentVersion = currentVersion
    self.bundleURL = bundleURL
    self.endpoint = endpoint
  }

  func checkForUpdates() {
    switch state {
    case .checking, .downloading, .verifying, .installing:
      return
    default:
      break
    }
    cleanupStaging()
    state = .checking
    let endpoint = self.endpoint
    let currentVersion = self.currentVersion
    activeTask = Task { [weak self] in
      do {
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("DevBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard !Task.isCancelled else { return }
        guard let http = response as? HTTPURLResponse else {
          self?.state = .failed(message: Strings.updateCheckFailed, release: nil)
          return
        }
        guard (200...299).contains(http.statusCode) else {
          self?.logger.error("updateCheckHTTP status=\(http.statusCode, privacy: .public)")
          self?.state = .failed(message: Strings.updateCheckFailed, release: nil)
          return
        }
        let outcome = try AppUpdatePlanner.parseLatestRelease(
          data: data, currentVersion: currentVersion, architecture: Self.currentArchitecture())
        switch outcome {
        case .upToDate(let current):
          self?.logger.notice("updateUpToDate version=\(current.description, privacy: .public)")
          self?.state = .upToDate(version: current.description)
        case .available(let release):
          self?.logger.notice(
            "updateAvailable version=\(release.version.description, privacy: .public)")
          self?.state = .available(release)
        }
      } catch is CancellationError {
        self?.state = .idle
      } catch {
        self?.logger.error("updateCheckFailed")
        self?.state = .failed(message: Strings.updateCheckFailed, release: nil)
      }
    }
  }

  func downloadUpdate() {
    let release: AppUpdateRelease
    switch state {
    case .available(let candidate):
      release = candidate
    case .failed(_, let candidate?):
      release = candidate
    default:
      return
    }
    guard AppUpdatePlanner.isTrustedDownloadURL(release.downloadURL) else {
      state = .failed(message: Strings.updateDownloadFailed, release: release)
      return
    }
    cleanupStaging()
    state = .downloading(release, progress: nil)

    let delegate = DownloadDelegate(
      onProgress: { [weak self] fraction in
        Task { @MainActor [weak self] in
          guard let self, case .downloading(let current, _) = self.state,
            current.tagName == release.tagName
          else { return }
          self.state = .downloading(current, progress: fraction)
        }
      },
      onComplete: { [weak self] result in
        Task { @MainActor [weak self] in
          self?.handleDownloadCompletion(result, release: release)
        }
      }
    )
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 30
    configuration.timeoutIntervalForResource = 600
    let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    var request = URLRequest(url: release.downloadURL)
    request.setValue("DevBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")
    let task = session.downloadTask(with: request)
    activeSession = session
    activeDownload = task
    task.resume()
  }

  func cancelActiveWork() {
    activeTask?.cancel()
    activeTask = nil
    activeDownload?.cancel()
    activeDownload = nil
    activeSession?.invalidateAndCancel()
    activeSession = nil
    switch state {
    case .downloading(let release, _), .verifying(let release):
      cleanupStaging()
      state = .available(release)
    case .checking:
      state = .idle
    default:
      break
    }
  }

  func installAndRelaunch() {
    guard case .readyToInstall(let release, let stagedAppURL) = state else { return }
    guard Self.isReplaceableAppBundle(bundleURL) else {
      state = .failed(message: Strings.updateInstallNotWritable, release: release)
      return
    }
    guard let stagingRoot = stagingDirectory else {
      state = .failed(message: Strings.updateInstallFailed, release: release)
      return
    }
    state = .installing(release)
    do {
      try Self.launchReplaceHelper(
        pid: ProcessInfo.processInfo.processIdentifier,
        targetApp: bundleURL,
        stagedApp: stagedAppURL,
        stagingRoot: stagingRoot
      )
      // Hand off cleanup to the helper process so staging stays intact during replacement.
      stagingDirectory = nil
      NSApp.terminate(nil)
    } catch {
      logger.error("updateInstallLaunchFailed")
      state = .failed(message: Strings.updateInstallFailed, release: release)
    }
  }

  func openReleasePage() {
    let url: URL
    switch state {
    case .available(let release), .downloading(let release, _), .verifying(let release),
      .readyToInstall(let release, _), .installing(let release):
      url = release.releaseURL
    case .failed(_, let release?):
      url = release.releaseURL
    default:
      url = URL(string: "https://github.com/mingyik/DevBar/releases/latest")!
    }
    NSWorkspace.shared.open(url)
  }

  private func handleDownloadCompletion(
    _ result: Result<URL, Error>, release: AppUpdateRelease
  ) {
    activeDownload = nil
    activeSession?.finishTasksAndInvalidate()
    activeSession = nil
    switch result {
    case .failure(let error):
      if (error as NSError).code == NSURLErrorCancelled {
        state = .available(release)
        return
      }
      logger.error("updateDownloadFailed")
      state = .failed(message: Strings.updateDownloadFailed, release: release)
    case .success(let downloadedZip):
      let root = FileManager.default.temporaryDirectory.appending(
        path: "DevBar-Update-\(UUID().uuidString)", directoryHint: .isDirectory)
      let archive = root.appending(path: "update.zip")
      do {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: downloadedZip, to: archive)
        stagingDirectory = root
      } catch {
        try? FileManager.default.removeItem(at: root)
        state = .failed(message: Strings.updateDownloadFailed, release: release)
        return
      }
      state = .verifying(release)
      let currentBundle = bundleURL
      activeTask = Task.detached(priority: .userInitiated) {
        let verified = Self.extractAndVerify(
          archive: archive, stagingRoot: root, currentBundle: currentBundle)
        await MainActor.run { [weak self] in
          guard let self, !Task.isCancelled else { return }
          switch verified {
          case .success(let appURL):
            self.logger.notice(
              "updateReady version=\(release.version.description, privacy: .public)")
            self.state = .readyToInstall(release, stagedAppURL: appURL)
          case .failure(let reason):
            self.logger.error("updateVerifyFailed")
            self.cleanupStaging()
            self.state = .failed(message: reason.message, release: release)
          }
        }
      }
    }
  }

  private func cleanupStaging() {
    if let stagingDirectory {
      try? FileManager.default.removeItem(at: stagingDirectory)
      self.stagingDirectory = nil
    }
  }

  private static func currentArchitecture() -> String {
    #if arch(arm64)
      return "arm64"
    #else
      return "x86_64"
    #endif
  }

  static func isReplaceableAppBundle(_ url: URL) -> Bool {
    guard url.pathExtension == "app" else { return false }
    let parent = url.deletingLastPathComponent()
    return FileManager.default.isWritableFile(atPath: parent.path)
  }

  private enum VerifyError: Error {
    case extractFailed
    case appNotFound
    case bundleMismatch
    case signatureInvalid
    case teamMismatch

    var message: String {
      switch self {
      case .extractFailed: Strings.updateExtractFailed
      case .appNotFound, .bundleMismatch: Strings.updateVerifyFailed
      case .signatureInvalid: Strings.updateSignatureFailed
      case .teamMismatch: Strings.updateTeamMismatch
      }
    }
  }

  private nonisolated static func extractAndVerify(
    archive: URL, stagingRoot: URL, currentBundle: URL
  ) -> Result<URL, VerifyError> {
    let extracted = stagingRoot.appending(path: "extracted", directoryHint: .isDirectory)
    do {
      try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)
    } catch {
      return .failure(.extractFailed)
    }
    guard runProcess("/usr/bin/ditto", ["-x", "-k", archive.path, extracted.path]).status == 0
    else {
      return .failure(.extractFailed)
    }
    guard let stagedApp = findAppBundle(in: extracted) else {
      return .failure(.appNotFound)
    }
    let plistURL = stagedApp.appending(path: "Contents/Info.plist")
    guard let plistData = try? Data(contentsOf: plistURL),
      let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil)
        as? [String: Any],
      plist["CFBundleIdentifier"] as? String == "local.devbar.app"
    else {
      return .failure(.bundleMismatch)
    }
    guard
      runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", stagedApp.path])
        .status == 0
    else {
      return .failure(.signatureInvalid)
    }
    if currentBundle.pathExtension == "app",
      let currentTeam = teamIdentifier(of: currentBundle)
    {
      guard teamIdentifier(of: stagedApp) == currentTeam else {
        return .failure(.teamMismatch)
      }
    }
    return .success(stagedApp)
  }

  private nonisolated static func findAppBundle(in directory: URL) -> URL? {
    let direct = directory.appending(path: "DevBar.app")
    if FileManager.default.fileExists(atPath: direct.path) { return direct }
    guard
      let enumerator = FileManager.default.enumerator(
        at: directory, includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles])
    else { return nil }
    for case let item as URL in enumerator {
      if item.pathExtension == "app" {
        return item
      }
    }
    return nil
  }

  private nonisolated static func teamIdentifier(of appURL: URL) -> String? {
    let output = runProcess("/usr/bin/codesign", ["-dv", appURL.path]).stderr
    for line in output.split(separator: "\n") where line.hasPrefix("TeamIdentifier=") {
      let value = String(line.dropFirst("TeamIdentifier=".count))
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !value.isEmpty && value != "not set" {
        return value
      }
    }
    return nil
  }

  private nonisolated static func runProcess(_ path: String, _ arguments: [String]) -> (
    status: Int32, stderr: String
  ) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let errorPipe = Pipe()
    process.standardError = errorPipe
    process.standardOutput = Pipe()
    do {
      try process.run()
      process.waitUntilExit()
      let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
      return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    } catch {
      return (-1, "")
    }
  }

  private static func launchReplaceHelper(
    pid: Int32, targetApp: URL, stagedApp: URL, stagingRoot: URL
  ) throws {
    let script = """
      pid="$1"
      target="$2"
      staged="$3"
      staging="$4"
      backup="${target}.devbar-backup"
      i=0
      while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 150 ]; do
        sleep 0.1
        i=$((i + 1))
      done
      rm -rf "$backup"
      if [ -e "$target" ]; then
        mv "$target" "$backup" || exit 1
      fi
      if mv "$staged" "$target"; then
        rm -rf "$backup" "$staging"
        /usr/bin/open "$target"
      else
        if [ -e "$backup" ]; then
          mv "$backup" "$target"
        fi
        rm -rf "$staging"
        exit 1
      fi
      """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [
      "-c", script, "devbar-updater", "\(pid)", targetApp.path, stagedApp.path, stagingRoot.path,
    ]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
  }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
  private let onProgress: @Sendable (Double?) -> Void
  private let onComplete: @Sendable (Result<URL, Error>) -> Void
  private let lock = NSLock()
  private var finished = false

  init(
    onProgress: @escaping @Sendable (Double?) -> Void,
    onComplete: @escaping @Sendable (Result<URL, Error>) -> Void
  ) {
    self.onProgress = onProgress
    self.onComplete = onComplete
  }

  private func finish(_ result: Result<URL, Error>) {
    lock.lock()
    defer { lock.unlock() }
    guard !finished else { return }
    finished = true
    onComplete(result)
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    if let url = request.url, AppUpdatePlanner.isTrustedDownloadURL(url) {
      completionHandler(request)
    } else {
      completionHandler(nil)
    }
  }

  func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64,
    totalBytesExpectedToWrite: Int64
  ) {
    if totalBytesExpectedToWrite > 0 {
      onProgress(min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))))
    } else {
      onProgress(nil)
    }
  }

  func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    let temp = FileManager.default.temporaryDirectory.appending(
      path: "DevBar-Download-\(UUID().uuidString).zip")
    do {
      try FileManager.default.moveItem(at: location, to: temp)
      finish(.success(temp))
    } catch {
      finish(.failure(error))
    }
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: Error?
  ) {
    if let error {
      finish(.failure(error))
    }
  }
}
