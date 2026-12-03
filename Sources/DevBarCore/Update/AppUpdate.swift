import Foundation

public struct SemanticVersion: Equatable, Comparable, Hashable, Sendable, CustomStringConvertible {
  public let major: Int
  public let minor: Int
  public let patch: Int
  public let prerelease: String?

  public var description: String {
    if let prerelease, !prerelease.isEmpty {
      return "\(major).\(minor).\(patch)-\(prerelease)"
    }
    return "\(major).\(minor).\(patch)"
  }

  public init?(parsing raw: String) {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasPrefix("v") || text.hasPrefix("V") {
      text.removeFirst()
    }
    guard !text.isEmpty else { return nil }
    let mainAndBuild = text.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
    let withoutBuild = String(mainAndBuild[0])
    let mainAndPre = withoutBuild.split(
      separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
    let coreParts = mainAndPre[0].split(separator: ".", omittingEmptySubsequences: false)
    guard !coreParts.isEmpty, coreParts.count <= 3 else { return nil }
    var numbers: [Int] = []
    for part in coreParts {
      guard let value = Int(part), value >= 0 else { return nil }
      numbers.append(value)
    }
    while numbers.count < 3 { numbers.append(0) }
    self.major = numbers[0]
    self.minor = numbers[1]
    self.patch = numbers[2]
    if mainAndPre.count == 2 {
      let pre = String(mainAndPre[1])
      guard !pre.isEmpty else { return nil }
      self.prerelease = pre
    } else {
      self.prerelease = nil
    }
  }

  public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
    if lhs.major != rhs.major { return lhs.major < rhs.major }
    if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
    if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
    switch (lhs.prerelease, rhs.prerelease) {
    case (nil, nil):
      return false
    case (nil, .some):
      return false
    case (.some, nil):
      return true
    case (.some(let left), .some(let right)):
      return left.localizedStandardCompare(right) == .orderedAscending
    }
  }
}

public struct AppUpdateRelease: Equatable, Sendable {
  public let version: SemanticVersion
  public let tagName: String
  public let notes: String
  public let releaseURL: URL
  public let assetName: String
  public let downloadURL: URL
  public let assetSize: Int64

  public init(
    version: SemanticVersion,
    tagName: String,
    notes: String,
    releaseURL: URL,
    assetName: String,
    downloadURL: URL,
    assetSize: Int64
  ) {
    self.version = version
    self.tagName = tagName
    self.notes = notes
    self.releaseURL = releaseURL
    self.assetName = assetName
    self.downloadURL = downloadURL
    self.assetSize = assetSize
  }
}

public enum AppUpdateCheckOutcome: Equatable, Sendable {
  case upToDate(current: SemanticVersion)
  case available(AppUpdateRelease)
}

public enum AppUpdateParseError: Error, Equatable, Sendable {
  case invalidJSON
  case invalidCurrentVersion
  case invalidReleaseVersion
  case noEligibleRelease
  case noCompatibleAsset
  case untrustedDownloadURL
}

public enum AppUpdatePlanner {
  public static let allowedDownloadHosts: Set<String> = [
    "github.com",
    "api.github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
  ]

  public static func isTrustedDownloadURL(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
      return false
    }
    return allowedDownloadHosts.contains(host)
  }

  public static func parseLatestRelease(
    data: Data,
    currentVersion rawCurrent: String,
    architecture: String = "arm64"
  ) throws -> AppUpdateCheckOutcome {
    guard let current = SemanticVersion(parsing: rawCurrent) else {
      throw AppUpdateParseError.invalidCurrentVersion
    }
    let release: GitHubReleasePayload
    do {
      release = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
    } catch {
      throw AppUpdateParseError.invalidJSON
    }
    guard !release.draft, !release.prerelease else {
      throw AppUpdateParseError.noEligibleRelease
    }
    guard let latest = SemanticVersion(parsing: release.tagName) else {
      throw AppUpdateParseError.invalidReleaseVersion
    }
    guard latest > current else {
      return .upToDate(current: current)
    }
    guard let asset = selectAsset(from: release.assets, architecture: architecture) else {
      throw AppUpdateParseError.noCompatibleAsset
    }
    guard let downloadURL = URL(string: asset.browserDownloadURL),
      isTrustedDownloadURL(downloadURL)
    else {
      throw AppUpdateParseError.untrustedDownloadURL
    }
    let releaseURL =
      URL(string: release.htmlURL)
      ?? URL(string: "https://github.com/mingyik/DevBar/releases/latest")!
    let notes = (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return .available(
      AppUpdateRelease(
        version: latest,
        tagName: release.tagName,
        notes: notes,
        releaseURL: releaseURL,
        assetName: asset.name,
        downloadURL: downloadURL,
        assetSize: asset.size
      ))
  }

  private static func selectAsset(
    from assets: [GitHubAssetPayload], architecture: String
  ) -> GitHubAssetPayload? {
    let arch = architecture.lowercased()
    let zips = assets.filter { $0.name.lowercased().hasSuffix(".zip") }
    guard !zips.isEmpty else { return nil }

    let scored = zips.map { asset -> (GitHubAssetPayload, Int) in
      let lower = asset.name.lowercased()
      var score = 0
      if lower.contains("devbar") { score += 10 }
      if lower.contains(arch) { score += 40 } else if lower.contains("universal") { score += 30 }
      // Prefer signed release archives over ad-hoc free packages when both exist.
      if !lower.contains("free") { score += 15 }
      return (asset, score)
    }
    return scored.max(by: { $0.1 < $1.1 })?.0
  }
}

private struct GitHubReleasePayload: Decodable {
  let tagName: String
  let htmlURL: String
  let body: String?
  let draft: Bool
  let prerelease: Bool
  let assets: [GitHubAssetPayload]

  enum CodingKeys: String, CodingKey {
    case tagName = "tag_name"
    case htmlURL = "html_url"
    case body
    case draft
    case prerelease
    case assets
  }
}

private struct GitHubAssetPayload: Decodable {
  let name: String
  let browserDownloadURL: String
  let size: Int64

  enum CodingKeys: String, CodingKey {
    case name
    case browserDownloadURL = "browser_download_url"
    case size
  }
}
