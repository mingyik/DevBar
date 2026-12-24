import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  #if DEBUG
    private let theme = ThemeManager(defaults: SelfCheckEnvironment.defaults)
  #else
    private let theme = ThemeManager()
  #endif
  private let statusItem = StatusItemController()
  private let panel: PanelController
  private let terminalYield = TerminalYield()
  private var fileDrop: FileDropCoordinator?
  private var terminationPending = false
  private var pendingOpenFiles: [URL] = []

  override init() {
    panel = PanelController(theme: theme)
    super.init()
  }

  static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
      app.run()
    }
  }

  func applicationDidFinishLaunching(_: Notification) {
    theme.refresh()
    statusItem.onPrimaryClick = { [weak self] in
      self?.panel.openFromMenuBar(anchor: self?.statusItem.anchor)
    }
    statusItem.onCaptureRegion = { [weak self] in self?.panel.capture.start(scrolling: false) }
    statusItem.onCaptureScroll = { [weak self] in self?.panel.capture.start(scrolling: true) }
    statusItem.onSettings = { [weak self] in
      self?.panel.showSettings(anchor: self?.statusItem.anchor)
    }
    statusItem.onAbout = { [weak self] in
      self?.panel.model.page = .settings
      self?.panel.show(anchor: self?.statusItem.anchor)
    }
    let fileDrop = FileDropCoordinator(panel: panel, status: statusItem)
    self.fileDrop = fileDrop
    if !pendingOpenFiles.isEmpty {
      let urls = pendingOpenFiles
      pendingOpenFiles.removeAll()
      openFiles(urls, via: fileDrop)
    }
    panel.model.fileDrop = fileDrop
    panel.webHost.acceptsFiles = { [weak self] in
      self?.panel.model.page == .json || self?.panel.model.page == .doc
    }
    panel.webHost.receivedFiles = { [weak fileDrop] urls, point in
      fileDrop?.receive(urls, at: point)
    }
    statusItem.installFileDrop(fileDrop)
    ShortcutActions.register(panel: panel, status: statusItem)
    terminalYield.start()
    #if !DEBUG
      Task { @MainActor in self.offerFilePreviewPermissions() }
    #endif
    #if DEBUG
      WebSelfCheck.runIfRequested(panel: panel)
      R7UICheck.runIfRequested(panel: panel)
      R8UICheck.runIfRequested(panel: panel)
      R9UICheck.runIfRequested(panel: panel)
      if CommandLine.arguments.contains("--devbar-manual-editor") {
        panel.model.page = .json
        panel.show(anchor: statusItem.anchor)
      }
    #endif
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard !terminationPending else { return .terminateLater }
    terminationPending = true
    let timeout = Task {
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled, terminationPending else { return }
      terminationPending = false
      sender.reply(toApplicationShouldTerminate: true)
    }
    Task {
      let snapshot = await panel.webHost.documentSnapshot()
      guard terminationPending else { return }
      if let snapshot { try? panel.documents.cacheCurrentDraft(snapshot) }
      terminationPending = false
      timeout.cancel()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  private func offerFilePreviewPermissions() {
    let key = "didOfferFilePreviewPermissions"
    guard !UserDefaults.standard.bool(forKey: key) else { return }
    UserDefaults.standard.set(true, forKey: key)

    let alert = NSAlert()
    alert.messageText = Strings.filePreviewPermissionTitle
    alert.informativeText = Strings.filePreviewPermissionBody
    alert.addButton(withTitle: Strings.filePreviewPermissionAllow)
    alert.addButton(withTitle: Strings.filePreviewPermissionLater)
    NSApp.activate()
    guard alert.runModal() == .alertFirstButtonReturn else { return }

    Task.detached(priority: .utility) {
      let manager = FileManager.default
      let folders: [FileManager.SearchPathDirectory] = [
        .desktopDirectory, .documentDirectory, .downloadsDirectory,
      ]
      for folder in folders {
        guard let url = manager.urls(for: folder, in: .userDomainMask).first else { continue }
        let entries = manager.enumerator(
          at: url, includingPropertiesForKeys: [],
          options: [.skipsSubdirectoryDescendants, .skipsPackageDescendants])
        _ = entries?.nextObject()
      }
    }
  }

  func application(_ sender: NSApplication, openFiles filenames: [String]) {
    sender.reply(toOpenOrPrint: .success)
    let urls = filenames.map { URL(fileURLWithPath: $0) }
    guard let fileDrop else {
      if let first = urls.first, ["md", "markdown"].contains(first.pathExtension.lowercased()) {
        pendingOpenFiles = urls
      } else {
        pendingOpenFiles.append(contentsOf: urls)
      }
      return
    }
    openFiles(urls, via: fileDrop)
  }

  private func openFiles(_ urls: [URL], via fileDrop: FileDropCoordinator) {
    if let first = urls.first, ["md", "markdown"].contains(first.pathExtension.lowercased()),
      MemoryBudget.allows(bytes: 0)
    {
      panel.openMarkdown(first, anchor: statusItem.anchor)
      if urls.count > 1 { panel.model.toast = Strings.fileDropFirst }
      return
    }
    panel.show(anchor: statusItem.anchor)
    fileDrop.receive(urls)
  }
}
