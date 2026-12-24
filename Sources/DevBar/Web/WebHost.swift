import AppKit
import Observation
import Synchronization
import WebKit
import os

@MainActor
@Observable
final class WebHost: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {
  var documentImageBase: ((String?) -> URL?)?
  private(set) var webView: WKWebView
  private(set) var generation = 0
  private(set) var panelVisible = false
  var autoImport = false
  var onClipboardWrite: ((Int) -> Void)?
  var onToast: ((String) -> Void)?
  var onPreviewExportSaved: (([URL]) -> Void)?
  var onMemoryFlush: (() -> Void)?
  var lastPreviewImagePath: String? { previewImage.lastSavedPath }
  var acceptsFiles: (() -> Bool)?
  var receivedFiles: (([URL], NSPoint) -> Void)?
  var canLoadRemoteImage: ((String?) -> Bool)?
  private var activeRemoteImages = 0
  var canPickImages: (() -> Bool)?
  var pickImages: (() -> Void)?
  var saveDocument: ((String, String?) async -> String)?
  var onDocumentMode: ((String, String, String, String?) async -> Void)?
  var onDocumentLink: ((String) async -> Bool)?
  var onDocumentModeShortcut: (() -> Void)?
  var onImageImport: ((Data, String?) -> String?)?
  var onDraftSnapshot: (([String: Any]) -> Void)?
  var onDocumentDirty: ((Bool) -> Void)?
  var onDocumentRenderFailed: ((String?) -> Void)?
  private var loadingImport: [String: BridgeJSON]?
  private var imported = false
  var onDocumentLoaded: ((String?) -> Void)?

  private let previewImage = PreviewImage()
  private let theme: ThemeManager
  private let store: ScreenStateStore
  private let handler: DevBarSchemeHandler
  private let logger = Logger(subsystem: "local.devbar.app", category: "web")
  private var ready = false
  private var readyWaiters: [UUID: (CheckedContinuation<Bool, Never>, Task<Void, Never>)] = [:]
  private var pending: [BridgeEnvelope] = []
  private var targetPage: String?
  private var panelSize = "normal"
  private var visibilityRevision = 0
  private var latestState: [String: BridgeEnvelope] = [:]
  private var previewPending = false
  private var loadID = 0
  private var deliveryTask: Task<Void, Never>?
  private var memorySource: DispatchSourceMemoryPressure?
  private var hiddenFlushTask: Task<Void, Never>?
  private var memoryFlushInProgress = false
  private var webViewReleased = false
  private var ruleList: WKContentRuleList?
  private var loading = false

  init(
    theme: ThemeManager, webRoot: URL? = nil,
    store: ScreenStateStore = ScreenStateStore()
  ) {
    self.theme = theme
    self.store = store
    #if DEBUG
      if SelfCheckEnvironment.isActive { autoImport = false }
    #endif
    let root =
      webRoot ?? Bundle.main.resourceURL?.appending(path: "Web") ?? URL(fileURLWithPath: "/")
    handler = DevBarSchemeHandler(root: root)
    webView = WKWebView()
    super.init()
    installMemoryWatch()
    Task {
      await start()
      if !panelVisible { scheduleHiddenMemoryFlush() }
    }
  }

  var isReady: Bool { ready && !webViewReleased }

  func waitUntilReady(timeout: Duration = .seconds(5)) async -> Bool {
    if isReady { return true }
    if webViewReleased && !panelVisible { return false }
    let id = UUID()
    return await withCheckedContinuation { continuation in
      let timer = Task { @MainActor [weak self] in
        do { try await Task.sleep(for: timeout) } catch { return }
        self?.resumeReadyWaiter(id: id, value: false)
      }
      readyWaiters[id] = (continuation, timer)
    }
  }

  private func resumeReadyWaiter(id: UUID, value: Bool) {
    guard let (continuation, timer) = readyWaiters.removeValue(forKey: id) else { return }
    timer.cancel()
    continuation.resume(returning: value)
  }

  private func resumeAllReadyWaiters(_ value: Bool) {
    let waiters = Array(readyWaiters.values)
    readyWaiters.removeAll()
    for (continuation, timer) in waiters {
      timer.cancel()
      continuation.resume(returning: value)
    }
  }

  func setPanelVisible(_ visible: Bool) {
    guard panelVisible != visible else { return }
    visibilityRevision += 1
    panelVisible = visible
    hiddenFlushTask?.cancel()
    hiddenFlushTask = nil
    if visible {
      if webViewReleased { rebuild() }
    } else {
      scheduleHiddenMemoryFlush()
    }
  }

  enum StateError: Error { case saveFailed }
  func relocateStorage(to destination: URL) async throws {
    try await store.relocate(to: destination)
  }

  func saveState() async throws {
    guard ready else {
      if webViewReleased { return }
      throw StateError.saveFailed
    }
    let envelope = BridgeEnvelope(v: 1, id: UUID().uuidString, type: "state.flush", payload: [:])
      .encoded()
    let saved = try await webView.callAsyncJavaScript(
      "return (await window.__devbar.receive(env)).ok === true", arguments: ["env": envelope],
      in: nil,
      contentWorld: .page)
    guard saved as? Bool == true else { throw StateError.saveFailed }
  }

  func importFile(text: String, name: String, docMode: String? = nil, document: Bool) {
    guard MemoryBudget.allows(bytes: text.utf8.count) else {
      onToast?(Strings.insufficientMemory)
      return
    }
    var payload: [String: BridgeJSON] = [
      "text": .string(text), "fileName": .string(name), "mode": .string("replace"),
    ]
    if let docMode { payload["docMode"] = .string(docMode) }
    send(type: document ? "doc.import" : "tools.import", payload: payload)
  }

  @discardableResult
  func importDocument(_ document: OpenedDocument, display: String? = nil) -> Bool {
    guard MemoryBudget.allows(bytes: document.text.utf8.count) else {
      onToast?(Strings.insufficientMemory)
      return false
    }
    var payload: [String: BridgeJSON] = [
      "text": .string(document.text), "fileName": .string(document.fileName),
      "documentId": .string(document.id), "mode": .string("replace"),
    ]
    if let mode = document.mode { payload["docMode"] = .string(mode.rawValue) }
    if let display { payload["display"] = .string(display) }
    send(type: "doc.import", payload: payload)
    return true
  }

  @discardableResult
  func importDocumentDraft(_ draft: DocumentDraft, display: String? = nil) -> Bool {
    guard MemoryBudget.allows(bytes: draft.text.utf8.count) else {
      onToast?(Strings.insufficientMemory)
      return false
    }
    var payload: [String: BridgeJSON] = [
      "text": .string(draft.text),
      "fileName": draft.fileName.map(BridgeJSON.string) ?? .null,
      "documentId": .string(draft.id),
      "savedText": .string(draft.savedText),
      "display": .string(display ?? draft.display),
      "modeLocked": .bool(draft.modeLocked),
      "mode": .string("replace"),
    ]
    payload["docMode"] = .string(draft.docMode)
    send(type: "doc.import", payload: payload)
    return true
  }

  func setDocumentPreviewPending(_ pending: Bool) {
    if pending { loadID += 1 }
    loadingImport = nil
    imported = false
    previewPending = pending
    send(
      type: "doc.previewPending",
      payload: ["pending": .bool(pending), "loadID": .number(Double(loadID))])
  }

  func retryDocumentRender() {
    guard let loadingImport else { return }
    loadID += 1
    send(
      type: "doc.previewPending",
      payload: ["pending": .bool(true), "loadID": .number(Double(loadID))])
    if imported {
      send(type: "doc.retry", payload: ["loadID": .number(Double(loadID))])
    } else {
      send(type: "doc.import", payload: loadingImport)
    }
  }

  func retryStartup() {
    if !ready && panelVisible && generation > 0 { rebuild() }
  }

  func toggleDocumentMode() { send(type: "doc.toggleMode", payload: [:]) }

  func cycleDocumentMode() { send(type: "doc.cycleMode", payload: [:]) }

  func saveCurrentDocument(needsLocation: Bool = false) {
    send(type: "doc.triggerSave", payload: ["needsLocation": .bool(needsLocation)])
  }

  func showDocumentSaveFailure() { send(type: "doc.saveFailed", payload: [:]) }

  func clearDocument() { send(type: "doc.clear", payload: [:]) }

  func exportDocumentImage() { send(type: "doc.exportImage", payload: [:]) }

  func clearJSON() { send(type: "json.clear", payload: [:]) }

  func clearQR() { send(type: "qr.clear", payload: [:]) }

  func setDocumentDisplay(_ mode: String) {
    send(type: "doc.display", payload: ["mode": .string(mode)])
  }

  func documentMode() async -> String? {
    guard ready, !webViewReleased else { return nil }
    return try? await webView.callAsyncJavaScript(
      "return window.__devbar.docMode()", arguments: [:], in: nil, contentWorld: .page
    ) as? String
  }

  func documentStatus(textOverride: String? = nil) async -> [String: Any]? {
    guard ready, !webViewReleased else { return nil }
    return try? await webView.callAsyncJavaScript(
      "return window.__devbar.docStatus(text)",
      arguments: ["text": textOverride as Any? ?? NSNull()], in: nil, contentWorld: .page
    ) as? [String: Any]
  }

  func resetDocument(display: String) {
    send(type: "doc.reset", payload: ["display": .string(display)])
  }

  func renameDocument(_ name: String, id: String?) async {
    _ = try? await webView.callAsyncJavaScript(
      "return window.__devbar.docRename(name, id)",
      arguments: ["name": name, "id": id as Any? ?? NSNull()], in: nil, contentWorld: .page)
  }

  func documentAssets(in text: String) async -> [DocumentAssetReference]? {
    guard
      let raw = try? await webView.callAsyncJavaScript(
        "return window.__devbar.docAssets(text)", arguments: ["text": text], in: nil,
        contentWorld: .page) as? [[String: Any]]
    else { return nil }
    return raw.compactMap { entry in
      guard let path = entry["path"] as? String, let from = entry["from"] as? Int,
        let to = entry["to"] as? Int, from >= 0, to >= from, to <= text.utf16.count
      else { return nil }
      return DocumentAssetReference(path: path, range: NSRange(location: from, length: to - from))
    }
  }

  func documentImageTarget(documentID: String?, at point: NSPoint?) async -> [String: Int]? {
    try? await webView.callAsyncJavaScript(
      "return window.__devbar.docImageTarget(id,x,y)",
      arguments: [
        "id": documentID as Any? ?? NSNull(), "x": point?.x as Any? ?? NSNull(),
        "y": point?.y as Any? ?? NSNull(),
      ], in: nil, contentWorld: .page
    ) as? [String: Int]
  }

  func insertDocumentImages(_ paths: [String], documentID: String?, target: [String: Int]) async
    -> Bool
  {
    (try? await webView.callAsyncJavaScript(
      "return window.__devbar.docInsertImages(paths, id, target)",
      arguments: ["paths": paths, "id": documentID as Any? ?? NSNull(), "target": target], in: nil,
      contentWorld: .page)) as? Bool == true
  }

  func documentText() async -> String? {
    guard ready, !webViewReleased else { return nil }
    return try? await webView.callAsyncJavaScript(
      "return window.__devbar.docText()", arguments: [:], in: nil, contentWorld: .page
    ) as? String
  }

  func documentSnapshot() async -> [String: Any]? {
    guard ready, !webViewReleased else { return nil }
    return try? await webView.callAsyncJavaScript(
      "return window.__devbar.docState()", arguments: [:], in: nil,
      contentWorld: .page) as? [String: Any]
  }

  func markDocumentSaved(
    text: String, fileName: String?, documentId: String?, replacing original: String? = nil
  ) async {
    _ = try? await webView.callAsyncJavaScript(
      "return window.__devbar.docMarkSaved(text, fileName, documentId, original)",
      arguments: [
        "text": text, "fileName": fileName ?? "", "documentId": documentId ?? "",
        "original": original as Any? ?? NSNull(),
      ],
      in: nil, contentWorld: .page)
  }

  func refreshClipboardImport() {
    if ready && autoImport { send(type: "screen.autoImport", payload: [:]) }
  }

  func hideScreen() {
    targetPage = nil
    send(type: "screen.hide", payload: [:])
  }

  func showScreen(_ screen: String) {
    targetPage = screen
    send(type: "screen.show", payload: ["page": .string(screen)])
  }

  func syncAppearance(panelSize: String, autoImport: Bool = false) {
    self.panelSize = panelSize
    self.autoImport = autoImport
    send(
      type: "theme.set", payload: ["theme": .string(theme.effective == .dark ? "dark" : "light")])
    send(type: "panel.size", payload: ["size": .string(panelSize)])
    send(
      type: "settings.set",
      payload: [
        "autoImport": .bool(autoImport)
      ]
    )
    applyContrast()
  }

  func applyContrast() {
    let value = theme.increaseContrast ? "high" : "normal"
    webView.evaluateJavaScript("document.documentElement.dataset.contrast = '\(value)'")
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) async -> (Any?, String?) {
    guard message.webView === webView, let raw = message.body as? String,
      let envelope = BridgeEnvelope.decode(raw)
    else {
      return (nil, "bad envelope")
    }
    if envelope.type == "doc.remoteImage" {
      guard message.frameInfo.isMainFrame, message.webView === webView,
        message.frameInfo.securityOrigin.protocol == "devbar",
        message.frameInfo.securityOrigin.host == "app"
      else { return (#"{"status":"blocked"}"#, nil) }
    }
    logger.notice("bridgeIn type=\(envelope.type, privacy: .public)")
    return (await handle(envelope), nil)
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
  ) {
    let url = navigationAction.request.url
    let mainFrame = navigationAction.targetFrame?.isMainFrame ?? false
    if mainFrame, let url, url.scheme == "devbar", url.host == "app" {
      decisionHandler(.allow)
      return
    }
    decisionHandler(.cancel)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    guard webView === self.webView, !webViewReleased else { return }
    logger.error("webContentTerminated")
    rebuild()
    if let loadingImport,
      !pending.contains(where: {
        $0.type == "doc.import" && $0.payload["loadID"] == .number(Double(loadID))
      })
    {
      imported = false
      send(type: "doc.import", payload: loadingImport)
    }
  }

  func webView(
    _ webView: WKWebView,
    createWebViewWith configuration: WKWebViewConfiguration,
    for navigationAction: WKNavigationAction,
    windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    nil
  }

  private func start() async {
    ruleList = await Self.compileRuleList()
    rebuild()
  }

  private var createdAt = CACurrentMediaTime()
  var onTiming: ((String, Double) -> Void)?
  private func trace(_ stage: String) {
    let ms = (CACurrentMediaTime() - createdAt) * 1000
    logger.notice(
      "generation=\(self.generation, privacy: .public) \(stage, privacy: .public) elapsedMs=\(ms, privacy: .public)"
    )
    onTiming?(stage, ms)
  }

  func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
    if view === webView { trace("navigationCommit") }
  }

  private func rebuild() {
    latestState.removeAll()
    createdAt = CACurrentMediaTime()
    deliveryTask?.cancel()
    deliveryTask = nil
    webViewReleased = false
    ready = false
    loading = true
    generation += 1
    let configuration = WKWebViewConfiguration()
    handler.trace = { [weak self] stage in self?.trace(stage) }
    configuration.userContentController.addUserScript(
      WKUserScript(
        source: "performance.mark('documentStart')", injectionTime: .atDocumentStart,
        forMainFrameOnly: true))
    configuration.setURLSchemeHandler(handler, forURLScheme: "devbar")
    configuration.websiteDataStore = .nonPersistent()
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
    if let ruleList {
      configuration.userContentController.add(ruleList)
    }
    configuration.userContentController.addScriptMessageHandler(
      self,
      contentWorld: .page,
      name: "devbar"
    )
    let view = FileDropWebView(frame: webView.frame, configuration: configuration)
    view.acceptsFiles = { [weak self] in self?.acceptsFiles?() ?? false }
    view.receivedFiles = { [weak self] urls, point in self?.receivedFiles?(urls, point) }
    view.canPickImages = { [weak self] in self?.canPickImages?() == true }
    view.pickImages = { [weak self] in self?.pickImages?() }
    view.imageDrag = { [weak view] point in
      view?.callAsyncJavaScript(
        "window.__devbar.docImageDrag(x,y)",
        arguments: ["x": point?.x as Any? ?? NSNull(), "y": point?.y as Any? ?? NSNull()], in: nil,
        in: .page, completionHandler: nil)
    }
    view.registerForDraggedTypes([.fileURL])
    view.navigationDelegate = self
    view.uiDelegate = self
    view.setValue(false, forKey: "drawsBackground")
    #if DEBUG
      view.isInspectable = true
    #else
      view.isInspectable = false
    #endif
    webView = view
    trace("webViewCreate")
    trace("navigationStart")
    view.load(URLRequest(url: URL(string: "devbar://app/index.html")!))
    logger.notice("webViewLoad generation=\(self.generation, privacy: .public)")
  }

  private func handle(_ envelope: BridgeEnvelope) async -> String {
    let payload = envelope.payload
    switch envelope.type {
    case "app.bootstrap": return readyPayload()
    case "app.ready":
      for key in ["documentStart", "entryModuleStart", "pageShellCreated", "stateLoad"] {
        if case .number(let time) = payload[key] { trace("\(key) webMs=\(time)") }
      }
      trace("appReady")
      ready = true
      let reply = readyPayload()
      flushPending()
      applyContrast()
      resumeAllReadyWaiters(true)
      return reply
    case "input.check":
      let bytes: Int
      if case .number(let value) = payload["bytes"], value.isFinite, value >= 0,
        value < Double(Int.max)
      {
        bytes = Int(value)
      } else {
        return #"{"allowed":false}"#
      }
      let allowed = MemoryBudget.allows(bytes: bytes)
      if !allowed { onToast?(Strings.insufficientMemory) }
      return allowed ? #"{"allowed":true}"# : #"{"allowed":false}"#
    case "clipboard.readText":
      guard MemoryBudget.allows(bytes: 0) else {
        onToast?(Strings.insufficientMemory)
        return #"{"status":"memory"}"#
      }
      return PasteboardBridge.readText()
    case "clipboard.writeText":
      copyText(payload["text"]?.stringValue ?? "")
      return #"{"ok":true}"#
    case "clipboard.writeImage":
      PasteboardBridge.writePNGBase64(payload["pngBase64"]?.stringValue ?? "")
      onClipboardWrite?(NSPasteboard.general.changeCount)
      return #"{"ok":true}"#
    case "preview.export", "preview.exportImage":
      let format: PreviewImage.Format
      if envelope.type == "preview.exportImage" {
        format = .png
      } else {
        guard let raw = payload["format"]?.stringValue,
          let requested = PreviewImage.Format(rawValue: raw)
        else { return #"{"status":"failed"}"# }
        format = requested
      }
      let highContrast = payload["contrast"] == .string("high")
      guard case .number(let width) = payload["width"], case .number(let height) = payload["height"]
      else { return "{}" }
      #if DEBUG
        let exportDirectory = SelfCheckEnvironment.stateDirectory?.appending(path: "exports")
        if let exportDirectory {
          try? FileManager.default.createDirectory(
            at: exportDirectory, withIntermediateDirectories: true)
          previewImage.writesClipboard = false
        }
      #else
        let exportDirectory: URL? = nil
      #endif
      let result = await previewImage.export(
        page: payload["page"]?.stringValue ?? "",
        width: width,
        height: height,
        html: payload["html"]?.stringValue ?? "",
        css: payload["css"]?.stringValue ?? "",
        theme: payload["theme"]?.stringValue ?? "light",
        background: payload["background"]?.stringValue ?? "",
        format: format, fileName: payload["fileName"]?.stringValue, highContrast: highContrast,
        directory: exportDirectory ?? DataLocations.captures,
        host: webView.window?.contentView)
      if let object = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
        object["status"] as? String == "saved"
      {
        if let path = object["path"] as? String {
          let paths = object["paths"] as? [String] ?? [path]
          if format == .png, paths.count == 1, previewImage.writesClipboard {
            onClipboardWrite?(NSPasteboard.general.changeCount)
          }
          onPreviewExportSaved?(paths.map { URL(fileURLWithPath: $0) })
        }
      }
      return result
    case "preview.reveal":
      previewImage.reveal(path: payload["path"]?.stringValue ?? "")
      return "{}"
    case "qr.show":
      return QRGenerator.reply(text: payload["text"]?.stringValue ?? "")
    case "doc.cycleMode", "doc.toggleMode":
      onDocumentModeShortcut?()
      return "{}"
    case "doc.importImage":
      guard let encoded = payload["data"]?.stringValue,
        encoded.utf8.count <= ((DocumentAssets.byteLimit + 2) / 3) * 4,
        let bytes = Data(base64Encoded: encoded),
        let path = onImageImport?(bytes, payload["documentId"]?.stringValue)
      else { return "{}" }
      return BridgeJSON.object(["path": .string(path)]).canonical()
    case "doc.imageMenu":
      let id = payload["documentId"]?.stringValue
      guard panelVisible, let address = payload["address"]?.stringValue,
        let base = documentImageBase?(id)
      else { return "{}" }
      let point = NSEvent.mouseLocation
      let image = await Task.detached(priority: .userInitiated) {
        DocumentImage.resolve(address, in: base.deletingLastPathComponent())
      }.value
      if let image, panelVisible, documentImageBase?(id) == base, webView.window?.isVisible == true
      {
        let actions = DocumentImageMenu()
        showImageMenu(image, at: point, actions: payload["editable"] == .bool(true) ? actions : nil)
        return actions.result { bytes in
          guard documentImageBase?(id) == base else { return nil }
          return onImageImport?(bytes, id)
        }
      }
      return "{}"
    case "doc.remoteImage":
      let id = payload["documentId"]?.stringValue
      let revision = generation
      guard panelVisible, webView.window?.isVisible == true, activeRemoteImages < 4,
        payload["documentId"] == (id.map(BridgeJSON.string) ?? .null),
        canLoadRemoteImage?(id) == true, let address = payload["address"]?.stringValue
      else { return #"{"status":"blocked"}"# }
      activeRemoteImages += 1
      defer { activeRemoteImages -= 1 }
      do {
        let source = try await RemoteDocumentImage.load(address)
        guard panelVisible, revision == generation, canLoadRemoteImage?(id) == true else {
          return #"{"status":"blocked"}"#
        }
        // The loader returns only a fixed MIME prefix and base64, both JSON-safe.
        return #"{"status":"ok","source":"\#(source)"}"#
      } catch let error as RemoteDocumentImage.Failure {
        return #"{"status":"\#(error.rawValue)"}"#
      } catch {
        return #"{"status":"failed"}"#
      }
    case "doc.image":
      guard let address = payload["address"]?.stringValue else { return "{}" }
      let base = documentImageBase?(payload["documentId"]?.stringValue)
      guard let source = await DocumentImage.load(address, relativeTo: base) else { return "{}" }
      return #"{"source":"# + BridgeJSON.quoted(source) + "}"
    case "doc.save":
      guard let saveDocument else { return #"{"status":"failed"}"# }
      return await saveDocument(
        payload["text"]?.stringValue ?? "", payload["documentId"]?.stringValue)
    case "doc.mode":
      await onDocumentMode?(
        payload["mode"]?.stringValue ?? "source",
        payload["text"]?.stringValue ?? "",
        payload["docMode"]?.stringValue ?? "markdown",
        payload["documentId"]?.stringValue)
      return "{}"
    case "doc.cacheDraft":
      var snapshot: [String: Any] = payload.compactMapValues(\.stringValue)
      if case .bool(let locked) = payload["modeLocked"] { snapshot["modeLocked"] = locked }
      onDraftSnapshot?(snapshot)
      return "{}"
    case "doc.dirty":
      if case .bool(let dirty) = payload["dirty"] {
        onDocumentDirty?(dirty)
      }
      return "{}"
    case "doc.imported", "doc.loaded", "doc.hydrated", "doc.renderFailed":
      guard payload["loadID"] == .number(Double(loadID)) else { return "{}" }
      if envelope.type == "doc.imported" {
        imported = true
        trace("documentImported")
      } else if envelope.type == "doc.hydrated" {
        trace("documentHydrated")
      } else if envelope.type == "doc.loaded" {
        trace("documentFirstVisible")
        onDocumentLoaded?(payload["documentId"]?.stringValue)
      } else {
        onDocumentRenderFailed?(payload["documentId"]?.stringValue)
      }
      return "{}"
    case "state.save":
      if let screen = payload["screen"]?.stringValue, let state = payload["state"] {
        let saved = await store.save(screen: screen, json: state.canonical())
        logger.notice(
          "stateSave screen=\(screen, privacy: .public) ok=\(saved, privacy: .public)")
        return saved ? #"{"ok":true}"# : #"{"ok":false}"#
      }
      return #"{"ok":true}"#
    case "state.load":
      trace("stateLoadStart")
      let screen = payload["screen"]?.stringValue ?? ""
      if let saved = await store.load(screen: screen) {
        if screen == "doc", previewPending {
          return #"{"previewPending":true,"state":"# + saved + "}"
        }
        return #"{"state":"# + saved + "}"
      }
      return #"{"state":null}"#
    case "link.menu":
      logger.notice("link context menu opened")
      return "{}"
    case "link.open":
      guard let url = payload["url"]?.stringValue else { return #"{"opened":false}"# }
      let opened = await onDocumentLink?(url) ?? false
      return opened ? #"{"opened":true}"# : #"{"opened":false}"#
    case "ui.toast":
      let text = payload["text"]?.stringValue ?? ""
      logger.notice("toast bytes=\(text.utf8.count, privacy: .public)")
      onToast?(text)
      return "{}"
    case "memory.flush":
      return #"{"ok":true}"#
    default:
      return "{}"
    }
  }

  private func showImageMenu(_ image: DocumentImage, at point: NSPoint, actions: DocumentImageMenu?)
  {
    let menu = NSMenu()
    for (title, action) in [
      (Strings.documentCopyImage, #selector(copyDocumentImage(_:))),
      (Strings.documentCopyPath, #selector(copyDocumentPath(_:))),
      (Strings.captureReveal, #selector(revealDocumentImage(_:))),
    ] {
      let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      item.target = self
      item.representedObject = image
    }
    actions?.append(to: menu)
    menu.popUp(positioning: nil, at: point, in: nil)
  }

  @objc private func copyDocumentImage(_ sender: NSMenuItem) {
    guard let image = sender.representedObject as? DocumentImage,
      let bitmap = NSImage(data: image.data)
    else { return }
    let board = NSPasteboard.general
    board.clearContents()
    if board.writeObjects([bitmap]) { onClipboardWrite?(board.changeCount) }
  }

  @objc private func copyDocumentPath(_ sender: NSMenuItem) {
    guard let image = sender.representedObject as? DocumentImage else { return }
    copyText(image.file.path)
  }

  @objc private func revealDocumentImage(_ sender: NSMenuItem) {
    guard let image = sender.representedObject as? DocumentImage else { return }
    NSWorkspace.shared.activateFileViewerSelecting([image.file])
  }

  private func copyText(_ text: String) {
    PasteboardBridge.writeText(text)
    onClipboardWrite?(NSPasteboard.general.changeCount)
  }

  private func readyPayload() -> String {
    let themeName = theme.effective == .dark ? "dark" : "light"
    let mode = theme.mode.rawValue
    return BridgeJSON.object([
      "generation": .number(Double(generation)), "theme": .string(themeName), "mode": .string(mode),
      "panelSize": .string(panelSize), "targetPage": targetPage.map(BridgeJSON.string) ?? .null,
      "previewPending": .bool(previewPending), "loadID": .number(Double(loadID)),
      "settings": .object(["autoImport": .bool(autoImport)]),
    ]).canonical()
  }

  private func send(type: String, payload: [String: BridgeJSON]) {
    var message = BridgeEnvelope(v: 1, id: UUID().uuidString, type: type, payload: payload)
    let key: String?
    switch type {
    case "screen.hide", "screen.show": key = "screen"
    case "theme.set", "panel.size", "settings.set", "doc.previewPending": key = type
    default: key = nil
    }
    if type == "doc.import" && previewPending { loadingImport = payload }
    if type == "doc.import" { message.payload["loadID"] = .number(Double(loadID)) }
    guard ready else {
      if key == nil { pending.append(message) }
      return
    }
    if let key {
      if let old = latestState[key], old.type == type, old.payload == payload { return }
      latestState[key] = message
    }
    deliver(message, key: key)
  }

  private func flushPending() {
    // Bootstrap may have changed during restore. Replay only the current screen.
    if let targetPage { showScreen(targetPage) }
    let queued = pending
    pending.removeAll()
    for message in queued { deliver(message, key: nil) }
  }

  private func deliver(_ message: BridgeEnvelope, key: String?) {
    let epoch = generation
    var tagged = message
    tagged.payload["generation"] = .number(Double(epoch))
    let envelope = tagged.encoded()
    let previous = deliveryTask
    let currentWebView = webView
    deliveryTask = Task { [weak self] in
      await previous?.value
      guard let self, self.webView === currentWebView, !Task.isCancelled else { return }
      guard self.generation == epoch else { return }
      if let key, self.latestState[key]?.id != message.id { return }
      if message.type == "doc.import", message.payload["loadID"] != .number(Double(self.loadID)) {
        return
      }
      do {
        _ = try await currentWebView.callAsyncJavaScript(
          "return await window.__devbar.receive(env)",
          arguments: ["env": envelope],
          in: nil,
          contentWorld: .page
        )
      } catch {
        self.logger.error("bridgeOutFailed")
      }
    }
    logger.notice("bridgeOut bytes=\(envelope.utf8.count, privacy: .public)")
  }

  private func installMemoryWatch() {
    let source = DispatchSource.makeMemoryPressureSource(
      eventMask: [.normal, .warning, .critical], queue: .main)
    source.setEventHandler { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        MemoryBudget.critical = self.memorySource?.data.contains(.critical) == true
        if self.memorySource?.data.contains(.normal) != true { self.handleMemoryPressure() }
      }
    }
    source.resume()
    memorySource = source
  }

  private func handleMemoryPressure() {
    guard !panelVisible else { return }
    hiddenFlushTask?.cancel()
    hiddenFlushTask = Task { @MainActor [weak self] in await self?.flushHiddenMemory() }
  }

  private func scheduleHiddenMemoryFlush() {
    hiddenFlushTask?.cancel()
    hiddenFlushTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(60))
      guard !Task.isCancelled else { return }
      await self?.flushHiddenMemory()
    }
  }

  func flushHiddenMemory() async {
    guard !panelVisible, !memoryFlushInProgress, !webViewReleased else { return }
    let revision = visibilityRevision
    let epoch = generation
    memoryFlushInProgress = true
    defer { memoryFlushInProgress = false }
    logger.notice("memoryFlush")
    if ready {
      let envelope = BridgeEnvelope(
        v: 1, id: UUID().uuidString, type: "state.flush", payload: ["cacheDraft": .bool(true)]
      ).encoded()
      let replied = await requestMemoryFlush(envelope)
      guard revision == visibilityRevision, epoch == generation, !panelVisible else { return }
      logger.notice("memoryFlushReply=\(replied, privacy: .public)")
      guard replied else {
        logger.error("memoryFlushReply=false")
        scheduleHiddenMemoryFlush()
        return
      }
    }
    guard !panelVisible else { return }
    onMemoryFlush?()
    previewImage.releaseMemory()
    releaseHiddenWebView()
  }

  private func requestMemoryFlush(_ envelope: String) async -> Bool {
    let view = webView
    return await withCheckedContinuation { continuation in
      let gate = MemoryFlushGate()
      let request = Task { @MainActor in
        let success: Bool
        do {
          let reply = try await view.callAsyncJavaScript(
            "return (await window.__devbar.receive(env)).ok === true",
            arguments: ["env": envelope],
            in: nil,
            contentWorld: .page
          )
          success = reply as? Bool == true
        } catch {
          success = false
        }
        if gate.claim() { continuation.resume(returning: success) }
      }
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(1))
        if gate.claim() {
          request.cancel()
          // Saving may still complete after a reopen. Never stop the live navigation.
          continuation.resume(returning: false)
        }
      }
    }
  }

  private func releaseHiddenWebView() {
    guard !panelVisible else { return }
    deliveryTask?.cancel()
    latestState.removeAll()
    let old = webView
    old.stopLoading()
    old.navigationDelegate = nil
    old.uiDelegate = nil
    old.configuration.userContentController.removeScriptMessageHandler(
      forName: "devbar", contentWorld: .page)
    old.removeFromSuperview()
    webView = WKWebView(frame: old.frame, configuration: WKWebViewConfiguration())
    generation += 1
    ready = false
    loading = false
    webViewReleased = true
    resumeAllReadyWaiters(false)
    logger.notice("webViewReleased")
  }

  private static func compileRuleList() async -> WKContentRuleList? {
    let source = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
    return await withCheckedContinuation { continuation in
      WKContentRuleListStore.default().compileContentRuleList(
        forIdentifier: "devbar-block-http",
        encodedContentRuleList: source
      ) { list, error in
        if error != nil {
          Logger(subsystem: "local.devbar.app", category: "web").error("contentRuleCompileFailed")
        }
        continuation.resume(returning: list)
      }
    }
  }

}

private final class MemoryFlushGate: @unchecked Sendable {
  private let claimed = Mutex(false)

  func claim() -> Bool {
    claimed.withLock { value in
      guard !value else { return false }
      value = true
      return true
    }
  }
}
