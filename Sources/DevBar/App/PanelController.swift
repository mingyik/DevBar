import AppKit
import DevBarCore
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import os

@MainActor
final class PanelController {
  private static let cornerResizeMinimum = CGSize(width: 420, height: 360)
  lazy var capture = CaptureCoordinator(panel: self)
  let model: PanelModel
  let theme: ThemeManager
  let panel: DevBarPanel
  let webHost: WebHost
  let storage = StorageSettings()
  let updater = AppUpdater()
  let clipboard: ClipboardController
  let documents: DocumentSession
  private var updateWindow: UpdateWindowController?
  private var jsonCustomSize: CGSize?
  private var documentCustomSize: CGSize?
  private var documentSidebarOverlap: CGFloat = 0
  private var openGeneration = 0
  private var loadingDocumentID: String?
  var documentRenderTimeout: Duration = .seconds(8)
  private var documentLoadingTimeoutTask: Task<Void, Never>?
  private var documentAlertVisible = false
  private let host: NSHostingView<PanelView>
  private var layoutAnimationTask: Task<Void, Never>?
  private var activationObserver: NSObjectProtocol?
  private var dismissing = false
  private var lastAnchor: CGRect?
  private var windowUserMoved = false
  private var applyingLayout = false
  private var previousPage: PanelModel.Page?
  private var windowMoveObserver: NSObjectProtocol?
  private var windowResizeObserver: NSObjectProtocol?
  private var clipboardPreview: NSPanel?
  private var clipboardPreviewItemID: UUID?
  private var clipboardPreviewState: ClipboardHoverPreviewState?
  private var clipboardPreviewHost: NSHostingView<ClipboardHoverPreview>?
  private var clipboardPreviewScheme: ColorScheme?
  private var previewHeights: [UUID: (width: CGFloat, maximum: CGFloat, height: CGFloat)] = [:]
  private var previewContents: [UUID: String] = [:]
  private var previewLoadTask: Task<Void, Never>?
  private var previewGeneration = UUID()
  private var previewPointerInside = false
  private var previewHideTask: Task<Void, Never>?
  private let previewScheduler = ClipboardHoverPreviewScheduler()
  private let logger = Logger(subsystem: "local.devbar.app", category: "panel")
  private let signposter = OSSignposter(subsystem: "local.devbar.app", category: "panel")

  init(
    theme: ThemeManager,
    webRoot: URL? = nil,
    defaults: UserDefaults? = nil,
    clipboardDirectory: URL? = nil,
    clipboardReader: (any PasteboardReading)? = nil,
    startClipboardMonitoring: Bool? = nil,
    screenStateStore: ScreenStateStore = ScreenStateStore()
  ) {
    #if DEBUG
      let resolvedDefaults = defaults ?? SelfCheckEnvironment.defaults
      let resolvedClipboardDirectory =
        clipboardDirectory
        ?? SelfCheckEnvironment.stateDirectory?.deletingLastPathComponent().appending(
          path: "clipboard")
      let resolvedClipboardReader: any PasteboardReading =
        clipboardReader
        ?? (SelfCheckEnvironment.isActive
          ? SelfCheckPasteboardReader() as any PasteboardReading : SystemPasteboardReader())
      let resolvedMonitoring = startClipboardMonitoring ?? !SelfCheckEnvironment.isActive
    #else
      let resolvedDefaults = defaults ?? .standard
      let resolvedClipboardDirectory = clipboardDirectory
      let resolvedClipboardReader: any PasteboardReading =
        clipboardReader ?? SystemPasteboardReader()
      let resolvedMonitoring = startClipboardMonitoring ?? true
    #endif
    let model = PanelModel(defaults: resolvedDefaults)
    let clipboard = ClipboardController(
      theme: theme,
      directory: resolvedClipboardDirectory,
      reader: resolvedClipboardReader,
      startMonitoring: resolvedMonitoring,
      defaults: resolvedDefaults)
    let webHost = WebHost(theme: theme, webRoot: webRoot, store: screenStateStore)
    self.clipboard = clipboard
    self.model = model
    self.theme = theme
    self.webHost = webHost
    documents = DocumentSession(
      defaults: resolvedDefaults, cachesDrafts: defaults == nil && webRoot == nil)
    panel = DevBarPanel()
    host = NSHostingView(
      rootView: PanelView(
        model: model, theme: theme, webHost: webHost, clipboard: clipboard, storage: storage,
        documents: documents, updater: updater))
    storage.clipboard = clipboard
    model.onCheckUpdates = { [weak self] in self?.presentUpdateCheck() }
    model.onToggleDocumentSidebar = { [weak self] in self?.toggleDocumentSidebar() }
    model.onOpenDocument = { [weak self] url in
      Task { await self?.openDocument(url) }
    }
    model.onOpenDocumentDraft = { [weak self] id in
      Task { await self?.openDocumentDraft(id: id) }
    }
    model.onNewDocument = { [weak self] in
      Task { await self?.newDocumentDraft() }
    }
    model.onDocumentSidebarAction = { [weak self] entry, action in
      Task { await self?.handleSidebarAction(entry, action) }
    }
    model.onPickDocument = { [weak self] in self?.pickDocument() }
    storage.saveState = { [weak webHost] in
      guard let webHost else { throw WebHost.StateError.saveFailed }
      try await webHost.saveState()
    }
    storage.relocate = { [weak webHost] destination in
      guard let webHost else { throw WebHost.StateError.saveFailed }
      try await webHost.relocateStorage(to: destination)
    }
    clipboard.onHoverPreview = { [weak self] id in
      self?.scheduleClipboardPreview(id)
    }
    webHost.onToast = { text in
      model.toast = text
    }
    webHost.onPreviewExportSaved = { [weak self] paths in
      let message = paths.count > 1 ? Strings.capturePartsSaved(paths.count) : Strings.captureSaved
      self?.capture.showSavedNotice(message, paths: paths)
    }
    webHost.onClipboardWrite = { [weak clipboard] count in clipboard?.monitor.markSelfWrite(count) }
    webHost.onMemoryFlush = { [weak self] in self?.releaseHiddenVisualCaches() }
    webHost.saveDocument = { [weak self] text, id in
      await self?.saveDocument(text: text, documentID: id) ?? #"{"status":"failed"}"#
    }
    webHost.onDraftSnapshot = { [weak self] snapshot in
      try? self?.documents.cacheCurrentDraft(snapshot)
    }
    webHost.onDocumentDirty = { [weak self] dirty in
      self?.model.documentDirty = dirty
    }
    webHost.onDocumentRenderFailed = { [weak self] id in
      guard let self, let id, loadingDocumentID == id else { return }
      failDocumentRender()
    }
    webHost.onDocumentLoaded = { [weak self] documentID in
      guard let self, let expectedID = self.loadingDocumentID, expectedID == documentID else {
        return
      }
      self.finishDocumentLoading()
    }
    webHost.autoImport = model.autoImport
    webHost.documentImageBase = { [weak self] id in
      guard let self, documents.documentID == id else { return nil }
      return documents.imageBase
    }
    webHost.canLoadRemoteImage = { [weak self] id in
      guard let self else { return false }
      return model.page == .doc && model.documentDisplay != "source"
        && !model.documentLoading && documents.documentID == id
    }
    webHost.canPickImages = { [weak self] in
      guard let self else { return false }
      return self.model.page == .doc && self.model.documentDisplay != "preview"
    }
    webHost.pickImages = { [weak self] in
      guard let self, let urls = DocumentImageMenu.choose(multiple: true) else { return }
      Task { await self.importDocumentImages(urls) }
    }
    webHost.onImageImport = { [weak self] bytes, id in
      guard let self, model.page == .doc, documents.documentID == id else { return nil }
      return try? documents.importImage(bytes)
    }
    webHost.onDocumentLink = { [weak self] href in
      await self?.openDocumentLink(href) ?? false
    }
    webHost.onDocumentMode = { [weak self] mode, text, docMode, documentID in
      await self?.handleDocumentMode(
        mode, text: text, docMode: docMode, documentID: documentID)
    }
    panel.onClipboardKey = { [weak self] code in
      guard self?.model.page == .clipboard else { return false }
      return self?.clipboard.handleKey(code) ?? false
    }
    activationObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        guard let self else { return }
        await self.clipboard.monitor.poll()
        if self.panel.isVisible, self.model.autoImport,
          self.model.page == .json || self.model.page == .qr
        {
          self.webHost.refreshClipboardImport()
        }
      }
    }
    installChrome()
    model.onClosePanel = { [weak self] in
      guard let self else { return }
      if model.dropActive {
        model.fileDrop?.cancel()
        model.dropActive = false
      }
      dismiss()
    }
    panel.onClosePanel = { [weak self] in
      self?.model.onClosePanel?()
    }
    panel.onDocumentMode = { [weak self] in
      guard let self, Self.supportsModeToggle(self.model.page) else { return false }
      if self.model.page == .doc {
        self.webHost.cycleDocumentMode()
      } else {
        self.webHost.toggleDocumentMode()
      }
      return true
    }
    panel.onDocumentSave = { [weak self] in
      guard let self, self.model.page == .doc else { return false }
      self.webHost.saveCurrentDocument(needsLocation: self.documents.url == nil)
      return true
    }
    panel.onDocumentNew = { [weak self] in
      guard let self, self.model.page == .doc else { return false }
      self.model.onNewDocument?()
      return true
    }
    panel.onCyclePage = { [weak self] backwards in
      self?.model.cyclePage(backwards: backwards)
    }
    windowMoveObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didMoveNotification, object: panel, queue: nil
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, [.doc, .json].contains(self.model.page), !self.applyingLayout else {
          return
        }
        self.windowUserMoved = true
      }
    }
    windowResizeObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didResizeNotification, object: panel, queue: nil
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.allowsPanelCornerResize, self.panel.isVisible, !self.applyingLayout
        else {
          return
        }
        if self.model.page == .json {
          self.jsonCustomSize = self.panel.frame.size
        } else {
          let sidebar = self.model.documentSidebarPresentationWidth
          self.documentCustomSize = CGSize(
            width: max(0, self.panel.frame.width - sidebar), height: self.panel.frame.height)
        }
        self.windowUserMoved = true
        // AppKit has resized the host. Lay out its WebView before drawing this frame.
        self.host.layoutSubtreeIfNeeded()
      }
    }
    model.onPageChange = { [weak self] in
      guard let self else { return }
      let previous = self.previousPage
      let next = self.model.page
      self.previousPage = next
      self.finishPageChange(from: previous, to: next)
    }
    previousPage = model.page
    clipboard.releaseVisualCaches()
    watchSize()
  }

  private var allowsDocumentResize: Bool {
    model.page == .doc && !model.dropActive
      && ["preview", "split", "source"].contains(model.documentDisplay)
  }

  private var allowsPanelCornerResize: Bool {
    (model.page == .json && !model.dropActive) || allowsDocumentResize
  }

  private func updatePanelResizability(visibleFrame: CGRect, sidebar: CGFloat) {
    // Keep AppKit edge resizing disabled and use the custom corner.
    panel.allowsCornerResize = allowsPanelCornerResize
    if allowsPanelCornerResize {
      panel.maxSize = visibleFrame.size
      panel.minSize = CGSize(
        width: min(floor(visibleFrame.width), ceil(Self.cornerResizeMinimum.width + sidebar)),
        height: min(visibleFrame.height, Self.cornerResizeMinimum.height))
    }
  }

  private func finishPageChange(from previous: PanelModel.Page?, to next: PanelModel.Page) {
    panel.isMovableByWindowBackground = [.doc, .json].contains(next)
    if previous != next {
      windowUserMoved = false
      jsonCustomSize = nil
      documentCustomSize = nil
      if next != .doc {
        documentSidebarOverlap = 0
        finishDocumentLoading()
      }
    }
    if previous == .clipboard, next != .clipboard { releaseClipboardVisualCaches() }
    if next == .clipboard, clipboard.needsVisualCacheReload {
      Task { await clipboard.restoreVisualCaches() }
    }
    updateMaterial()
    reposition(animated: false)
  }

  static func supportsModeToggle(_ page: PanelModel.Page) -> Bool {
    page == .doc || page == .qr
  }

  func openFromMenuBar(anchor: CGRect?) {
    if !panel.isVisible { model.prepareToOpen() }
    show(anchor: anchor)
  }

  func open(page: PanelModel.Page, anchor: CGRect?) {
    if let anchor {
      lastAnchor = anchor
    }
    model.prepareToOpen(page: page)
    show(anchor: anchor)
  }

  func show(anchor: CGRect?, activateApplication: Bool = true) {
    let interval = signposter.beginInterval("openPanel")
    let started = ContinuousClock.now
    if let anchor {
      lastAnchor = anchor
    }
    clipboard.card.dismiss()
    webHost.setPanelVisible(true)
    updateMaterial()
    reposition()
    if activateApplication {
      // Raise above windows of other apps without pinning the level.
      NSApp.activate(ignoringOtherApps: true)
      panel.orderFrontRegardless()
      panel.makeKeyAndOrderFront(nil)
    } else {
      panel.orderFrontRegardless()
    }
    Task {
      if model.page == .clipboard, clipboard.needsVisualCacheReload {
        await clipboard.restoreVisualCaches()
      }
      await clipboard.monitor.poll()
    }
    let elapsed = started.duration(to: .now)
    let milliseconds = milliseconds(elapsed)
    signposter.endInterval("openPanel", interval)
    logger.notice("panelOpenMs=\(milliseconds, privacy: .public)")
  }

  func dismiss() {
    guard panel.isVisible, !dismissing else { return }
    dismissing = true
    finishDismiss()
  }

  /// Complete panel dismissal before freezing the display.
  func prepareForCapture() async -> Bool {
    guard !dismissing else { return false }
    if panel.isVisible {
      dismissing = true
      finishDismiss()
    }
    await Task.yield()
    return true
  }

  private func finishDismiss() {
    layoutAnimationTask?.cancel()
    finishDocumentLoading()
    jsonCustomSize = nil
    documentCustomSize = nil
    panel.orderOut(nil)
    previewHideTask?.cancel()
    hideClipboardPreview()
    webHost.setPanelVisible(false)
    dismissing = false
  }

  func showSettings(anchor: CGRect?) {
    if let anchor {
      lastAnchor = anchor
    }
    model.enterSettings()
    if panel.isVisible {
      reposition()
    } else {
      show(anchor: anchor)
    }
  }

  private var isMouseInPreview: Bool {
    guard let preview = clipboardPreview, preview.isVisible else { return false }
    return preview.frame.insetBy(dx: -16, dy: -8).contains(NSEvent.mouseLocation)
  }

  private func schedulePreviewHide() {
    previewHideTask?.cancel()
    previewHideTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(250))
      while !Task.isCancelled {
        guard let self else { return }
        if self.clipboard.hoverID != nil { return }
        if !self.previewPointerInside && !self.isMouseInPreview {
          self.hideClipboardPreview()
          return
        }
        try? await Task.sleep(for: .milliseconds(120))
      }
    }
  }

  private func scheduleClipboardPreview(_ id: UUID?) {
    guard panel.isVisible, model.page == .clipboard, !clipboard.isDragging else {
      previewScheduler.cancel()
      previewHideTask?.cancel()
      hideClipboardPreview()
      return
    }
    guard let id else {
      previewScheduler.cancel()
      if clipboardPreview?.isVisible == true {
        schedulePreviewHide()
      }
      return
    }
    previewHideTask?.cancel()
    if clipboardPreviewItemID == id, clipboardPreview?.isVisible == true {
      previewScheduler.cancel()
      return
    }
    let visible = clipboardPreview?.isVisible == true
    previewScheduler.schedule(id: id, isPreviewVisible: visible) { [weak self] targetID in
      guard let self, self.clipboard.hoverID == targetID else { return }
      self.showClipboardPreview(targetID)
    }
  }

  private func showClipboardPreview(_ id: UUID?) {
    guard panel.isVisible, model.page == .clipboard, !clipboard.isDragging else {
      previewHideTask?.cancel()
      hideClipboardPreview()
      return
    }
    guard let id else {
      schedulePreviewHide()
      return
    }
    guard let item = clipboard.items.first(where: { $0.id == id }),
      let screen = panel.screen ?? NSScreen.main
    else {
      hideClipboardPreview()
      return
    }
    previewHideTask?.cancel()
    previewPointerInside = false
    if clipboardPreviewItemID == id, clipboardPreview?.isVisible == true { return }
    clipboardPreviewItemID = id
    let visible = screen.visibleFrame
    let width = min(300, panel.frame.width - 20, visible.width)
    let maximum = visible.height * 2 / 3
    let cachedContent =
      item.kind == .image ? nil : previewContents[id] ?? clipboard.previewTexts[id]
    previewLoadTask?.cancel()
    let generation = UUID()
    previewGeneration = generation
    let cachedHeight = previewHeights[id].flatMap {
      $0.width == width && $0.maximum == maximum ? $0.height : nil
    }
    let height = cachedHeight ?? min(width, maximum)
    let frame = clipboardPreviewFrame(width: width, height: height, visible: visible)
    let state = clipboardPreviewState ?? ClipboardHoverPreviewState()
    clipboardPreviewState = state
    state.begin(
      item: item, tag: clipboard.tag(for: item), cachedContent: cachedContent,
      sizingComplete: cachedHeight != nil)
    let previewContent = ClipboardHoverPreview(
      state: state, scheme: theme.effective, theme: theme,
      onHoverChange: { [weak self] inside in
        guard let self else { return }
        self.previewPointerInside = inside
        if inside {
          self.previewScheduler.cancel()
          self.previewHideTask?.cancel()
        } else {
          self.schedulePreviewHide()
        }
      },
      onContentHeightChange: { [weak self] contentHeight in
        guard let self, let id = self.clipboardPreviewItemID,
          let preview = self.clipboardPreview, preview.isVisible,
          self.clipboardPreviewState?.item?.id == id,
          let screen = self.panel.screen ?? NSScreen.main
        else { return }
        self.updateClipboardPreviewHeight(
          contentHeight + 60, id: id,
          width: preview.frame.width, maximum: screen.visibleFrame.height * 2 / 3,
          visible: screen.visibleFrame)
      })
    let preview = clipboardPreview ?? ClipboardPreviewPanel(contentRect: frame)
    preview.appearance = theme.appearance()
    if let host = clipboardPreviewHost {
      if clipboardPreviewScheme != theme.effective { host.rootView = previewContent }
    } else {
      let host = NSHostingView(rootView: previewContent)
      clipboardPreviewHost = host
      preview.contentView = host
    }
    clipboardPreviewScheme = theme.effective
    preview.setFrame(frame, display: true)
    clipboardPreview = preview
    preview.orderFrontRegardless()
    if cachedContent != nil { return }

    let payloads = clipboard.originals[id] ?? []
    let scale = min(2, preview.backingScaleFactor)
    previewLoadTask = Task.detached(priority: .userInitiated) { [weak self] in
      let thumbnail: CGImage?
      if item.kind == .files, let url = ClipboardHoverContentLoader.singleFileURL(payloads) {
        thumbnail = await ClipboardHoverContentLoader.systemThumbnail(
          url: url, width: max(1, width - 28), scale: scale)
      } else {
        thumbnail = nil
      }
      guard !Task.isCancelled else { return }
      let prepared = ClipboardHoverContentLoader.prepare(
        item: item, payloads: payloads, width: width, maximum: maximum,
        systemThumbnail: thumbnail)
      guard !Task.isCancelled else { return }
      await MainActor.run {
        guard let self,
          self.previewGeneration == generation,
          self.clipboardPreviewItemID == id,
          self.clipboardPreview?.isVisible == true
        else { return }
        self.clipboardPreviewState?.finish(
          itemID: id, content: prepared.content, image: prepared.image, media: prepared.media)
        if item.kind == .text, prepared.media == nil, prepared.content.utf8.count <= 128_000 {
          if self.previewContents.count >= 20 { self.previewContents.removeAll() }
          self.previewContents[id] = prepared.content
        }
        if let imageHeight = prepared.imageHeight {
          self.updateClipboardPreviewHeight(
            imageHeight, id: id, width: width,
            maximum: maximum, visible: visible)
        }
      }
    }
  }

  private func updateClipboardPreviewHeight(
    _ proposedHeight: CGFloat, id: UUID,
    width: CGFloat, maximum: CGFloat, visible: NSRect
  ) {
    let height = min(maximum, max(width, proposedHeight))
    if let cached = previewHeights[id], cached.width == width,
      cached.maximum == maximum, abs(cached.height - height) <= 0.5
    {
      return
    }
    if previewHeights.count >= 20 { previewHeights.removeAll() }
    previewHeights[id] = (width, maximum, height)
    guard let preview = clipboardPreview, preview.isVisible else { return }
    guard abs(preview.frame.height - height) > 0.5 else {
      clipboardPreviewState?.finishSizing(itemID: id)
      return
    }
    let generation = previewGeneration
    let frame = clipboardPreviewFrame(width: width, height: height, visible: visible)
    NSAnimationContext.runAnimationGroup(
      { context in
        context.duration = 0.16
        context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        preview.animator().setFrame(frame, display: true)
      },
      completionHandler: { [weak self] in
        Task { @MainActor in
          guard let self, self.previewGeneration == generation else { return }
          self.clipboardPreviewState?.finishSizing(itemID: id)
        }
      })
  }

  private func clipboardPreviewFrame(width: CGFloat, height: CGFloat, visible: NSRect) -> NSRect {
    let left = panel.frame.minX - width - 6
    let right = panel.frame.maxX + 6
    let x = left >= visible.minX ? left : min(right, visible.maxX - width)
    let y = min(max(panel.frame.maxY - height, visible.minY), visible.maxY - height)
    return NSRect(x: x, y: y, width: width, height: height)
  }

  private func hideClipboardPreview() {
    previewScheduler.cancel()
    previewLoadTask?.cancel()
    previewLoadTask = nil
    previewGeneration = UUID()
    clipboardPreviewItemID = nil
    previewPointerInside = false
    clipboardPreview?.orderOut(nil)
  }

  private func releaseHiddenVisualCaches() {
    guard !panel.isVisible else { return }
    releaseClipboardVisualCaches()
  }

  private func releaseClipboardVisualCaches() {
    previewHideTask?.cancel()
    hideClipboardPreview()
    clipboardPreviewState?.releaseMemory()
    clipboardPreview?.contentView = nil
    clipboardPreview = nil
    clipboardPreviewHost = nil
    clipboardPreviewState = nil
    clipboardPreviewScheme = nil
    previewContents.removeAll(keepingCapacity: false)
    previewHeights.removeAll(keepingCapacity: false)
    clipboard.releaseVisualCaches()
  }

  private func installChrome() {
    let container = PanelContentView()
    panel.contentView = container
    panel.isMovableByWindowBackground = [.doc, .json].contains(model.page)
    host.sizingOptions = []
    host.translatesAutoresizingMaskIntoConstraints = true
    host.autoresizingMask = [.width, .height]
    host.frame = container.bounds
    container.addSubview(host)
    container.installResizeCorner()
    panel.appearance = theme.appearance()
  }

  private func updateMaterial() {
    if model.page != .clipboard {
      previewHideTask?.cancel()
      hideClipboardPreview()
    }
    panel.appearance = theme.appearance()
    webHost.syncAppearance(
      panelSize: model.page == .doc ? "large" : "normal",
      autoImport: model.autoImport)
    if model.page == .json || model.page == .qr {
      webHost.showScreen(model.page.rawValue)
    } else if model.page == .doc {
      webHost.showScreen("doc")
    } else {
      webHost.hideScreen()
    }
  }

  private func watchSize() {
    withObservationTracking {
      _ = model.dropActive
      _ = model.autoImport
      _ = model.sizePreferences
      _ = theme.mode
      _ = theme.systemScheme
      _ = theme.increaseContrast
      _ = theme.reduceTransparency
    } onChange: { [weak self] in
      Task { @MainActor in
        self?.updateMaterial()
        self?.reposition()
        self?.watchSize()
      }
    }
  }

  private func reposition(
    animated: Bool = true,
    anchorTrailingEdge: Bool = false
  ) {
    let screens = NSScreen.screens.map {
      PanelLayout.DisplaySlice(frame: $0.frame, visibleFrame: $0.visibleFrame)
    }
    let mouse = NSEvent.mouseLocation
    let mouseScreen =
      NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
    let placed = PanelLayout.placement(
      anchor: lastAnchor, screens: screens,
      fallbackScreenFrame: mouseScreen.frame,
      fallbackVisible: mouseScreen.visibleFrame)
    let keepTrailingEdge =
      panel.isVisible
      && (([.doc, .json].contains(model.page) && windowUserMoved)
        || (anchorTrailingEdge && model.page == .doc))
    let layoutScreen = keepTrailingEdge ? panel.screen : nil
    let screenVisible = layoutScreen?.visibleFrame ?? placed.visible
    var layoutVisible = screenVisible
    let layoutFrame = layoutScreen?.frame ?? placed.screenFrame
    if keepTrailingEdge, anchorTrailingEdge {
      let availableWidth = panel.frame.maxX - layoutVisible.minX
      if availableWidth > 0 {
        let minimumWidth =
          allowsDocumentResize && model.documentSidebarVisible
          ? ceil(
            Self.cornerResizeMinimum.width
              + max(0, PanelLayout.sidebarWidth - documentSidebarOverlap)) : 0
        layoutVisible.size.width = min(layoutVisible.width, max(availableWidth, minimumWidth))
      }
    }
    var size = model.panelSize
    var sidebar: CGFloat = 0
    if model.page == .doc, !model.dropActive {
      let layout = PanelLayout.documentPanelSize(
        enlarged: model.enlarged, split: model.documentSplit,
        sidebar: model.documentSidebarVisible, screenFrame: layoutFrame,
        visibleFrame: layoutVisible)
      if model.documentSidebarWidth != layout.sidebarWidth {
        model.documentSidebarWidth = layout.sidebarWidth
      }
      sidebar = max(0, layout.sidebarWidth - documentSidebarOverlap)
      if allowsDocumentResize, let custom = documentCustomSize {
        let customWidth = min(
          layoutVisible.width, ceil(max(Self.cornerResizeMinimum.width, custom.width) + sidebar))
        let customHeight = min(
          layoutVisible.height, max(Self.cornerResizeMinimum.height, custom.height))
        size = CGSize(width: customWidth, height: customHeight)
      } else {
        size = layout.panelSize
        size.width -= layout.sidebarWidth - sidebar
      }
    } else if model.page == .json, !model.dropActive, let jsonCustomSize {
      size = jsonCustomSize
    } else if model.showsEnlarge, model.enlarged, !model.dropActive {
      size.height = floor(layoutVisible.height * 4 / 5)
    }
    updatePanelResizability(visibleFrame: screenVisible, sidebar: sidebar)
    let frame: CGRect
    if keepTrailingEdge {
      frame = PanelLayout.clamp(
        CGRect(
          x: panel.frame.maxX - size.width,
          y: panel.frame.maxY - size.height,
          width: size.width,
          height: size.height),
        in: layoutVisible)
    } else if [.doc, .json].contains(model.page), !model.dropActive {
      frame = PanelLayout.clamp(
        CGRect(
          x: layoutVisible.midX - size.width / 2,
          y: layoutVisible.midY - size.height / 2,
          width: size.width,
          height: size.height),
        in: layoutVisible)
    } else {
      frame = PanelLayout.frame(
        iconCenterX: placed.centerX, menuBarBottomY: placed.menuBottom,
        size: size, visibleFrame: layoutVisible)
    }
    layoutAnimationTask?.cancel()
    let meetsResizeMinimum = !allowsPanelCornerResize || panel.frame.width >= panel.minSize.width
    guard animated, meetsResizeMinimum, panel.isVisible,
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
      panel.frame != frame || model.documentSidebarPresentationWidth != sidebar
    else {
      applyLayout(frame: frame, sidebar: sidebar)
      return
    }
    let startFrame = panel.frame
    let startSidebar = model.documentSidebarPresentationWidth
    layoutAnimationTask = Task { @MainActor [weak self] in
      let started = CACurrentMediaTime()
      while !Task.isCancelled {
        guard let self else { return }
        let t = min(1, (CACurrentMediaTime() - started) / 0.22)
        let progress = t * t * (3 - 2 * t)
        func interpolate(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        self.applyLayout(
          frame: CGRect(
            x: interpolate(startFrame.minX, frame.minX),
            y: interpolate(startFrame.minY, frame.minY),
            width: interpolate(startFrame.width, frame.width),
            height: interpolate(startFrame.height, frame.height)),
          sidebar: interpolate(startSidebar, sidebar))
        if t >= 1 { return }
        try? await Task.sleep(for: .milliseconds(16))
      }
    }
  }

  private func applyLayout(frame: CGRect, sidebar: CGFloat) {
    applyingLayout = true
    defer { applyingLayout = false }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      model.documentSidebarPresentationWidth = sidebar
      panel.setFrame(frame, display: false)
      if let content = panel.contentView {
        host.frame = content.bounds
        content.layoutSubtreeIfNeeded()
        host.layoutSubtreeIfNeeded()
      }
      panel.displayIfNeeded()
    }
  }

  // MARK: - Markdown document

  private func handleDocumentMode(
    _ mode: String, text _: String, docMode _: String, documentID: String?
  ) async {
    let resolved = ["source", "preview", "split"].contains(mode) ? mode : "preview"
    guard documentID == documents.documentID else { return }
    let changed = model.documentDisplay != resolved
    if changed {
      documentCustomSize = nil
    }
    model.documentDisplay = resolved
    if changed {
      reposition(animated: false, anchorTrailingEdge: true)
    }
  }

  private func toggleDocumentSidebar() {
    guard panel.isVisible, model.page == .doc,
      let screen = panel.screen ?? NSScreen.main
    else { return }
    layoutAnimationTask?.cancel()
    documents.pruneMissingRecent()
    let opening = !model.documentSidebarVisible
    let currentFrame = panel.frame
    let visible = screen.visibleFrame
    let sidebarWidth =
      opening
      ? PanelLayout.documentPanelSize(
        enlarged: model.enlarged, split: model.documentSplit, sidebar: true,
        screenFrame: screen.frame, visibleFrame: visible
      ).sidebarWidth
      : 0
    // Use whatever space exists to the left. The rest overlays the pane without sizing it.
    let reserved = min(sidebarWidth, max(0, floor(currentFrame.minX - visible.minX)))
    let change = reserved - model.documentSidebarPresentationWidth
    let frame = CGRect(
      x: currentFrame.minX - change, y: currentFrame.minY,
      width: currentFrame.width + change, height: currentFrame.height)
    documentSidebarOverlap = sidebarWidth - reserved

    let webView = webHost.webView
    let mask = webView.autoresizingMask
    webView.autoresizingMask = []
    defer { webView.autoresizingMask = mask }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      model.documentSidebarWidth = sidebarWidth
      model.documentSidebarVisible = opening
      updatePanelResizability(visibleFrame: visible, sidebar: reserved)
      applyLayout(frame: frame, sidebar: reserved)
    }
  }

  private var sidebarActionInProgress = false

  private func handleSidebarAction(_ entry: DocumentSidebarEntry, _ action: DocumentSidebarAction)
    async
  {
    guard !sidebarActionInProgress else { return }
    sidebarActionInProgress = true
    openGeneration += 1
    defer { sidebarActionInProgress = false }
    switch action {
    case .rename(let name):
      do {
        let fileName = try documents.rename(entry, to: name)
        if entry.selected {
          await webHost.renameDocument(fileName, id: documents.documentID)
          if let snapshot = await webHost.documentSnapshot() {
            try documents.cacheCurrentDraft(snapshot)
          }
        }
      } catch {
        model.toast = Strings.documentActionFailed
      }
    case .reveal:
      if let url = entry.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    case .saveAs:
      if entry.selected {
        webHost.saveCurrentDocument(needsLocation: true)
      } else if let id = entry.draftID, let draft = documents.draft(id: id) {
        guard let references = await webHost.documentAssets(in: draft.text) else {
          webHost.showDocumentSaveFailure()
          return
        }
        let outcome = await documents.save(
          draft.text, saveAs: true, references: references, draft: draft)
        if case .saved(let saved) = outcome {
          capture.showSavedNotice(Strings.captureSaved, path: saved.url)
        } else if outcome != .canceled {
          webHost.showDocumentSaveFailure()
        }
      }
    case .remove:
      await removeSidebarEntry(entry, destructive: false)
    case .delete:
      await removeSidebarEntry(entry, destructive: true)
    }
  }

  private func removeSidebarEntry(_ entry: DocumentSidebarEntry, destructive: Bool) async {
    let display = model.documentSplit ? "split" : "preview"
    let order = entry.selected ? documents.sidebarEntries(dirty: model.documentDirty).map(\.id) : []
    var savedURL: URL?
    if destructive {
      let alert = NSAlert()
      let title = entry.url == nil ? Strings.documentDeleteDraft : Strings.documentTrashFile
      alert.messageText = title + "「" + (entry.url?.lastPathComponent ?? entry.title) + "」"
      alert.informativeText =
        entry.url == nil
        ? Strings.documentDeleteDraftPrompt
        : entry.status == .edited ? Strings.documentTrashEditedPrompt : Strings.documentTrashPrompt
      alert.addButton(withTitle: Strings.documentCancel)
      let button = alert.addButton(withTitle: title)
      button.hasDestructiveAction = true
      guard alert.runModal() == .alertSecondButtonReturn else { return }
    } else if entry.status != .saved {
      let alert = NSAlert()
      alert.messageText = Strings.documentRemoveFromList + "「" + entry.title + "」"
      alert.informativeText = Strings.documentRemovePrompt
      alert.addButton(withTitle: Strings.documentSaveAndRemove)
      alert.addButton(withTitle: Strings.documentDiscardAndRemove)
      alert.addButton(withTitle: Strings.documentCancel)
      switch alert.runModal() {
      case .alertFirstButtonReturn:
        let outcome: DocumentSaveOutcome
        var activeText: String?
        if entry.selected, let text = await webHost.documentText() {
          activeText = text
          outcome = await saveDocumentFiles(text)
        } else if let id = entry.draftID, let draft = documents.draft(id: id) {
          let references = draft.url == nil ? await webHost.documentAssets(in: draft.text) : []
          guard let references else {
            webHost.showDocumentSaveFailure()
            return
          }
          outcome = await documents.save(
            draft.text, saveAs: false, references: references, draft: draft)
        } else {
          outcome = .failed
        }
        guard case .saved(let saved) = outcome else {
          if outcome != .canceled { webHost.showDocumentSaveFailure() }
          return
        }
        if let activeText, await webHost.documentText() != activeText {
          await webHost.markDocumentSaved(
            text: saved.text, fileName: saved.fileName, documentId: saved.id)
          model.toast = Strings.documentActionFailed
          return
        }
        savedURL = saved.url
      case .alertSecondButtonReturn:
        break
      default:
        return
      }
    }
    do {
      try documents.removeSidebarEntry(entry, trash: destructive)
      if let savedURL { documents.removeRecent(savedURL) }
      if entry.selected {
        await showSidebarSuccessor(afterRemoving: entry.id, in: order, display: display)
      }
    } catch {
      model.toast = Strings.documentActionFailed
    }
  }

  private func showSidebarSuccessor(afterRemoving id: String, in order: [String], display: String)
    async
  {
    let entries = documents.sidebarEntries(dirty: false).filter { $0.id != id }
    let remaining: [DocumentSidebarEntry]
    if let index = order.firstIndex(of: id) {
      let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
      let candidates = Array(order.dropFirst(index + 1)) + order.prefix(index).reversed()
      remaining = candidates.compactMap { byID[$0] }
    } else {
      remaining = entries
    }
    let nextDisplay = remaining.isEmpty ? "preview" : display
    resetDocumentPresentation(display: nextDisplay)

    for candidate in remaining {
      if let id = candidate.draftID {
        guard let draft = documents.draft(id: id),
          webHost.importDocumentDraft(draft, display: nextDisplay)
        else { continue }
        _ = documents.activateDraft(id: id)
        return
      }
      if let url = candidate.url, case .success(let opened) = await documents.read(url),
        webHost.importDocument(opened, display: nextDisplay)
      {
        documents.adopt(opened)
        return
      }
    }

    if nextDisplay == "split" { resetDocumentPresentation(display: "preview") }
  }

  private func resetDocumentPresentation(display: String) {
    finishDocumentLoading()
    model.documentDirty = false
    model.documentDisplay = display
    documentCustomSize = nil
    if model.page == .doc { reposition(animated: false, anchorTrailingEdge: true) }
    webHost.resetDocument(display: display)
  }

  private func beginDocumentLoading(selectionID: String?) {
    documentLoadingTimeoutTask?.cancel()
    model.retryDocumentLoad = nil
    model.documentLoadFailed = false
    model.pendingDocumentSelectionID = selectionID
    model.documentLoading = true
    webHost.setDocumentPreviewPending(true)
    loadingDocumentID = nil
  }

  private func expectDocumentRender(id: String) {
    loadingDocumentID = id
    let timeout = documentRenderTimeout
    let generation = openGeneration
    documentLoadingTimeoutTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: timeout)
      guard let self, !Task.isCancelled, self.openGeneration == generation else { return }
      self.failDocumentRender()
    }
  }

  private func failDocumentRender() {
    guard let id = loadingDocumentID else { return }
    documentLoadingTimeoutTask?.cancel()
    model.documentLoadFailed = true
    model.documentLoading = false
    model.retryDocumentLoad = { [weak self] in
      guard let self, self.loadingDocumentID == id else { return }
      self.model.documentLoadFailed = false
      self.model.documentLoading = true
      self.expectDocumentRender(id: id)
      self.webHost.retryDocumentRender()
    }
  }

  private func finishDocumentLoadingIfCurrent(_ generation: Int) {
    guard generation == openGeneration else { return }
    finishDocumentLoading()
  }

  private func finishDocumentLoading() {
    documentLoadingTimeoutTask?.cancel()
    documentLoadingTimeoutTask = nil
    if model.documentLoading || model.documentLoadFailed { openGeneration += 1 }
    loadingDocumentID = nil
    model.pendingDocumentSelectionID = nil
    model.retryDocumentLoad = nil
    if model.documentLoading || model.documentLoadFailed {
      model.documentLoadFailed = false
      model.documentLoading = false
      webHost.setDocumentPreviewPending(false)
    }
  }

  func importDocumentImages(_ urls: [URL], at point: NSPoint? = nil) async {
    guard model.page == .doc else { return }
    let id = documents.documentID
    let base = documents.imageBase
    guard let target = await webHost.documentImageTarget(documentID: id, at: point),
      model.page == .doc, documents.documentID == id, documents.imageBase == base
    else {
      model.toast = Strings.documentImageNeedsEditor
      return
    }
    var paths: [String] = []
    for url in urls {
      let bytes = await Task.detached(priority: .userInitiated) { try? DocumentAssets.read(url) }
        .value
      guard model.page == .doc, documents.documentID == id, documents.imageBase == base else {
        return
      }
      if let bytes, let path = try? documents.importImage(bytes) { paths.append(path) }
    }
    if paths.count != urls.count { model.toast = Strings.documentImageInvalid }
    guard !paths.isEmpty else { return }
    if !(await webHost.insertDocumentImages(paths, documentID: id, target: target)) {
      model.toast = Strings.documentImageNeedsEditor
    }
  }

  private func saveDocumentFiles(_ text: String) async -> DocumentSaveOutcome {
    let id = documents.documentID
    if documents.url == nil {
      guard let references = await webHost.documentAssets(in: text),
        documents.documentID == id
      else { return .failed }
      return await documents.save(text, saveAs: false, references: references)
    }
    return await documents.save(text, saveAs: false)
  }

  private func openDocumentLink(_ href: String) async -> Bool {
    guard model.page == .doc else { return false }
    if let url = URL(string: href), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https", let host = url.host(), !host.isEmpty
    {
      guard !documentAlertVisible else { return false }
      documentAlertVisible = true
      defer { documentAlertVisible = false }
      let alert = NSAlert()
      alert.messageText = Strings.documentOpenBrowserTitle
      alert.informativeText = url.absoluteString
      alert.addButton(withTitle: Strings.documentOpenBrowser)
      alert.addButton(withTitle: Strings.documentCancel)
      alert.window.level = .modalPanel
      guard alert.runModal() == .alertFirstButtonReturn else { return false }
      return NSWorkspace.shared.open(url)
    }
    guard let target = documents.resolveDocumentLink(href) else { return false }
    if ["md", "markdown"].contains(target.pathExtension.lowercased()) {
      await openDocument(target, previewMarkdown: true, revealSidebar: true)
      return documents.url == target
    }
    let values = try? target.resourceValues(forKeys: [.isRegularFileKey, .isExecutableKey])
    guard values?.isRegularFile == true, values?.isExecutable == false,
      NSWorkspace.shared.open(target)
    else {
      model.toast = Strings.documentLinkOpenFailed
      return false
    }
    return true
  }

  func openMarkdown(_ url: URL, anchor: CGRect?, activateApplication: Bool = true) {
    guard !sidebarActionInProgress, !documents.saveInProgress else { return }
    openGeneration += 1
    let ticket = openGeneration
    beginDocumentLoading(selectionID: url.standardizedFileURL.path)
    model.page = .doc
    show(anchor: anchor, activateApplication: activateApplication)
    Task { [weak self] in
      guard let self, self.openGeneration == ticket else { return }
      await self.performDocumentOpen(url, previewMarkdown: true, revealSidebar: false)
    }
  }

  func openDocument(
    _ url: URL, previewMarkdown: Bool = false, revealSidebar: Bool = false
  ) async {
    guard !sidebarActionInProgress, !documents.saveInProgress else { return }
    openGeneration += 1
    beginDocumentLoading(selectionID: url.standardizedFileURL.path)
    await performDocumentOpen(url, previewMarkdown: previewMarkdown, revealSidebar: revealSidebar)
  }

  private func performDocumentOpen(_ url: URL, previewMarkdown: Bool, revealSidebar: Bool) async {
    let generation = openGeneration
    let startingPage = model.page
    logger.notice("documentOpen start")
    let keepsDraftSilently =
      previewMarkdown && ["md", "markdown"].contains(url.pathExtension.lowercased())
    if !keepsDraftSilently {
      if model.page == .doc && !webHost.isReady {
        guard await webHost.waitUntilReady(), generation == openGeneration else {
          finishDocumentLoadingIfCurrent(generation)
          return
        }
      }
      guard await confirmReplaceIfNeeded(generation: generation) else {
        finishDocumentLoadingIfCurrent(generation)
        return
      }
    }
    guard generation == openGeneration else { return }
    let result = await documents.read(url)
    guard generation == openGeneration else { return }
    logger.notice("documentOpen read done")
    switch result {
    case .failure(let error):
      finishDocumentLoadingIfCurrent(generation)
      documents.pruneMissingRecent()
      if model.page == startingPage {
        model.toast = Strings.fileDropError(Self.dropReason(error))
      }
    case .success(let opened):
      if model.page == .doc && !webHost.isReady {
        let ready = await webHost.waitUntilReady()
        guard generation == openGeneration else { return }
        guard ready else {
          finishDocumentLoading()
          model.documentLoadFailed = true
          model.retryDocumentLoad = { [weak self] in
            guard let self else { return }
            self.webHost.retryStartup()
            let ticket = self.openGeneration
            Task {
              guard ticket == self.openGeneration else { return }
              await self.openDocument(
                url, previewMarkdown: previewMarkdown, revealSidebar: revealSidebar)
            }
          }
          return
        }
      }
      guard await stashCurrentDocumentDraft(), generation == openGeneration,
        !documents.saveInProgress
      else {
        finishDocumentLoadingIfCurrent(generation)
        return
      }
      documents.adopt(opened)
      expectDocumentRender(id: opened.id)
      model.pendingDocumentSelectionID = nil
      model.toast = ""
      model.page = .doc
      let opensInPreview = previewMarkdown && opened.mode == .markdown
      if opensInPreview {
        model.documentDisplay = "preview"
      } else if opened.mode == nil {
        model.documentDisplay = "source"
      }
      if revealSidebar { model.documentSidebarVisible = true }
      if !webHost.importDocument(opened, display: opensInPreview ? "preview" : nil) {
        finishDocumentLoadingIfCurrent(generation)
      }
      reposition(animated: false)
    }
  }

  private func newDocumentDraft() async {
    guard model.page == .doc, !sidebarActionInProgress, !documents.saveInProgress else { return }
    openGeneration += 1
    let generation = openGeneration
    guard await confirmReplaceIfNeeded(generation: generation), generation == openGeneration,
      await stashCurrentDocumentDraft(), generation == openGeneration, model.page == .doc,
      !documents.saveInProgress
    else { return }
    documents.resetCurrentDocument()
    model.toast = ""
    resetDocumentPresentation(display: "split")
  }

  private func openDocumentDraft(id: String) async {
    guard !sidebarActionInProgress, !documents.saveInProgress else { return }
    openGeneration += 1
    let generation = openGeneration
    let targetSelectionID = documents.draft(id: id)?.url?.standardizedFileURL.path ?? id
    beginDocumentLoading(selectionID: targetSelectionID)
    guard await confirmReplaceIfNeeded(generation: generation), generation == openGeneration,
      await stashCurrentDocumentDraft(), generation == openGeneration,
      !documents.saveInProgress, let candidate = documents.draft(id: id),
      webHost.importDocumentDraft(candidate),
      let draft = documents.activateDraft(id: id)
    else {
      finishDocumentLoadingIfCurrent(generation)
      return
    }

    expectDocumentRender(id: draft.id)
    model.pendingDocumentSelectionID = nil
    model.page = .doc
    model.toast = ""
    model.documentDisplay = draft.display
    reposition(animated: false)
  }

  private func stashCurrentDocumentDraft() async -> Bool {
    guard model.page == .doc else { return true }
    guard let snapshot = await webHost.documentSnapshot() else { return false }
    guard documents.requiresDraft(snapshot) else { return true }
    guard documents.stashDraft(snapshot) != nil else {
      model.toast = Strings.insufficientMemory
      return false
    }
    return true
  }

  private func confirmReplaceIfNeeded(generation: Int) async -> Bool {
    let status = await webHost.documentStatus()
    guard generation == openGeneration else { return false }
    switch DocumentFile.replacementReadiness(
      requiresEditorSnapshot: false, hasEditorSnapshot: false,
      dirty: status?["dirty"] as? Bool)
    {
    case .unavailable: return false
    case .clean: return true
    case .modified: break
    }
    let alert = NSAlert()
    alert.messageText = Strings.documentUnsavedTitle
    alert.informativeText = Strings.documentUnsavedBody
    alert.addButton(withTitle: Strings.documentSave)
    alert.addButton(withTitle: Strings.documentKeepDraft)
    alert.addButton(withTitle: Strings.documentCancel)
    alert.window.level = .modalPanel
    switch alert.runModal() {
    case .alertFirstButtonReturn:
      guard let text = await webHost.documentText() else { return false }
      guard generation == openGeneration else { return false }
      let outcome = await saveDocumentFiles(text)
      switch outcome {
      case .saved(let saved):
        let id = documents.ensureID(saved.id)
        await webHost.markDocumentSaved(
          text: saved.text, fileName: saved.fileName, documentId: id, replacing: text)
        capture.showSavedNotice(Strings.captureSaved, path: saved.url)
        let currentText = await webHost.documentText() ?? saved.text
        guard currentText == saved.text else { return false }
        return generation == openGeneration
      case .canceled:
        return false
      case .failed:
        webHost.showDocumentSaveFailure()
        return false
      case .externalChanged:
        showDocumentAlert(
          title: Strings.documentExternalTitle, body: Strings.documentExternalBody)
        return false
      case .missing:
        showDocumentAlert(
          title: Strings.documentMissingTitle, body: Strings.documentMissingBody)
        return false
      }
    case .alertSecondButtonReturn:
      return true
    default:
      return false
    }
  }

  private func saveDocument(text: String, documentID: String?) async -> String {
    guard !sidebarActionInProgress, documentID == documents.documentID else {
      return #"{"status":"failed"}"#
    }
    let outcome = await saveDocumentFiles(text)
    switch outcome {
    case .saved(let saved):
      let id = documents.ensureID(saved.id)
      capture.showSavedNotice(Strings.captureSaved, path: saved.url)
      return BridgeJSON.object([
        "status": .string("saved"), "fileName": .string(saved.fileName),
        "documentId": .string(id), "text": .string(saved.text),
      ]).canonical()
    case .canceled: return #"{"status":"canceled"}"#
    case .failed: return #"{"status":"failed"}"#
    case .externalChanged: return #"{"status":"externalChanged"}"#
    case .missing: return #"{"status":"missing"}"#
    }
  }

  private func pickDocument() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.allowedContentTypes = FileRoute.documentExtensions.compactMap {
      UTType(filenameExtension: $0)
    }
    guard panel.runModal() == .OK, let url = panel.url else { return }
    Task { await openDocument(url) }
  }

  private func showDocumentAlert(title: String, body: String) {
    guard !documentAlertVisible else { return }
    documentAlertVisible = true
    defer { documentAlertVisible = false }
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = body
    alert.addButton(withTitle: Strings.captureCancel)
    alert.window.level = .modalPanel
    _ = alert.runModal()
  }

  private static func dropReason(_ error: DocumentOpenError) -> FileDropReason {
    switch error {
    case .tooLarge: .tooLarge
    case .notUTF8: .notUTF8
    case .unsupported: .unsupportedType
    case .unreadable: .unreadable
    }
  }

  func presentUpdateCheck() {
    let controller = updateWindow ?? UpdateWindowController(updater: updater, theme: theme)
    updateWindow = controller
    switch updater.state {
    case .idle, .upToDate, .failed:
      updater.checkForUpdates()
    case .checking, .available, .downloading, .verifying, .readyToInstall, .installing:
      break
    }
    controller.present()
  }

  private func milliseconds(_ elapsed: Duration) -> Double {
    let parts = elapsed.components
    return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1_000_000_000_000_000
  }
}
