import AppKit
import DevBarCore
import Testing

@testable import DevBar

@MainActor @Test func pageCycleWrapsAndRestoresLastContentPage() {
  let defaults = UserDefaults(suiteName: "local.devbar.test.navigation.\(UUID())")!
  let model = PanelModel(defaults: defaults)
  #expect(model.page == .clipboard)
  model.cyclePage(backwards: true)
  #expect(model.page == .doc)
  model.cyclePage()
  #expect(model.page == .clipboard)
  model.page = .json
  model.page = .settings
  #expect(PanelModel(defaults: defaults).page == .json)
  model.cyclePage()
  #expect(model.page == .qr)
}

@MainActor @Test func fourPagesCycleInOrderAndFirstOpenUsesFirstEnabledPage() {
  let defaults = UserDefaults(suiteName: "local.devbar.test.fivepages.\(UUID())")!
  defaults.set("qr", forKey: "defaultPage")
  let model = PanelModel(defaults: defaults)
  model.prepareToOpen()
  #expect(model.page == .clipboard)
  for expected in [PanelModel.Page.json, .qr, .doc, .clipboard] {
    model.cyclePage()
    #expect(model.page == expected)
  }
  model.page = .json
  #expect(model.showsEnlarge)
  model.page = .doc
  #expect(model.showsEnlarge)
  model.page = .qr
  #expect(!model.showsEnlarge)
}

@MainActor @Test func reopeningAfterSettingsReturnsToRememberedContentPage() {
  let defaults = UserDefaults(suiteName: "local.devbar.test.reopen.\(UUID())")!
  let model = PanelModel(defaults: defaults)
  model.prepareToOpen()
  model.page = .json
  model.page = .settings
  model.prepareToOpen()
  #expect(model.page == .json)
}

@MainActor @Test func pageSizesUseLargeJSONAndMarkdownDefaults() {
  let defaults = UserDefaults(suiteName: "local.devbar.test.sizes.\(UUID())")!
  let model = PanelModel(defaults: defaults)
  #expect(model.panelSize == CGSize(width: 380, height: 520))
  model.page = .json
  #expect(model.panelSize == CGSize(width: 640, height: 720))
  model.enlarged = true
  #expect(model.panelSize == CGSize(width: 640, height: 720))
  model.page = .doc
  #expect(model.panelSize == CGSize(width: 640, height: 720))
  model.page = .qr
  #expect(model.panelSize == CGSize(width: 360, height: 480))
  model.page = .json
  #expect(model.enlarged)
  defaults.set(true, forKey: "enlarged.json")
  defaults.set(true, forKey: "enlarged.doc")
  let restored = PanelModel(defaults: defaults)
  restored.page = .json
  #expect(restored.enlarged)
  restored.page = .doc
  #expect(restored.enlarged)
}

@MainActor @Test func removedEncodeMemoryMigratesToJSONAndFourPageCycle() {
  let defaults = UserDefaults(suiteName: "local.devbar.test.r8.\(UUID())")!
  defaults.set("encode", forKey: "lastContentPage")
  let model = PanelModel(defaults: defaults)
  #expect(model.page == .json)
  #expect(PanelModel.Page.contentPages.map(\.rawValue) == ["clipboard", "json", "qr", "doc"])
  model.cyclePage()
  #expect(model.page == .qr)
}

@MainActor @Test func settingsReturnsToOriginAndTargetsOneSharedGroup() {
  let defaults = UserDefaults(suiteName: "local.devbar.test.r8.settings.\(UUID())")!
  let model = PanelModel(defaults: defaults)
  model.enterSettings()
  #expect(model.settingsGroup == "general")
  let opening = model.settingsOpenGeneration
  model.enterSettings()
  #expect(model.settingsOpenGeneration == opening + 1)
  #expect(model.page == .settings)
  model.leaveSettings()
  #expect(model.page == .clipboard)
  model.page = .qr
  model.enterSettings()
  #expect(model.settingsGroup == "general")
  model.leaveSettings()
  #expect(model.page == .qr)
}

@MainActor @Test func iconDropUsesCompactSizeAndRestoresPageDimensions() {
  let defaults = UserDefaults(suiteName: "local.devbar.test.drop-size.\(UUID())")!
  let model = PanelModel(defaults: defaults)
  model.page = .json
  model.enlarged = true
  let before = model.panelSize
  model.dropActive = true
  #expect(model.panelSize == CGSize(width: 360, height: 96))
  #expect(model.page == .json && model.enlarged)
  model.dropActive = false
  #expect(model.panelSize == before)
}

@MainActor @Test func pageCycleSkipsDisabledAndPreservesDirectShortcutAccess() {
  let defaults = UserDefaults(suiteName: "devbar.cycle.\(UUID())")!
  let model = PanelModel(defaults: defaults)
  model.setCycleParticipation(.json, enabled: false)
  model.cyclePage()
  #expect(model.page == .qr)
  model.page = .json  // Dedicated shortcuts set the target directly.
  #expect(model.page == .json)
  model.cyclePage()
  #expect(model.page == .qr)
  model.page = .json
  model.prepareToOpen()
  #expect(model.page == .clipboard)
  #expect(!PanelModel(defaults: defaults).participatesInCycle(.json))
}

@MainActor @Test func pageCycleAlwaysRetainsOneEnabledPageAndRepairsEmptyPreferences() {
  let defaults = UserDefaults(suiteName: "devbar.cycle.single.\(UUID())")!
  let model = PanelModel(defaults: defaults)
  for page in [PanelModel.Page.json, .qr, .doc, .clipboard] {
    model.setCycleParticipation(page, enabled: false)
  }
  #expect(model.cyclingPages == [.clipboard])
  #expect(!model.canChangeCycleParticipation(.clipboard))
  model.cyclePage()
  #expect(model.page == .clipboard)
  model.setCycleParticipation(.doc, enabled: true)
  #expect(model.cyclingPages == [.clipboard, .doc])
  defaults.set([], forKey: "cyclingPages")
  #expect(PanelModel(defaults: defaults).cyclingPages == [.clipboard])
}

@MainActor @Test func commandShiftDCyclesPagesWhileCommandRAndCommandPDoNot() throws {
  let panel = DevBarPanel()
  var calls = 0
  panel.onCyclePage = { _ in calls += 1 }
  let cmdR = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
      windowNumber: 0, context: nil, characters: "r", charactersIgnoringModifiers: "r",
      isARepeat: false, keyCode: 15))
  #expect(!panel.performKeyEquivalent(with: cmdR))
  let oldP = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
      windowNumber: 0, context: nil, characters: "p", charactersIgnoringModifiers: "p",
      isARepeat: false, keyCode: 35))
  #expect(!panel.performKeyEquivalent(with: oldP))
  #expect(calls == 0)
  let shiftD = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
      windowNumber: 0, context: nil, characters: "D", charactersIgnoringModifiers: "d",
      isARepeat: false, keyCode: 2))
  #expect(panel.performKeyEquivalent(with: shiftD))
  #expect(calls == 1)
}

@MainActor @Test func commandShiftPDispatchesModeToggleWhileCommandEDoesNot() throws {
  let panel = DevBarPanel()
  var modeCalls = 0
  var cycleCalls = 0
  panel.onDocumentMode = {
    modeCalls += 1
    return true
  }
  panel.onCyclePage = { _ in cycleCalls += 1 }
  let shiftP = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
      windowNumber: 0, context: nil, characters: "P", charactersIgnoringModifiers: "p",
      isARepeat: false, keyCode: 35))
  #expect(panel.performKeyEquivalent(with: shiftP))
  #expect(modeCalls == 1)

  let cmdE = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
      windowNumber: 0, context: nil, characters: "e", charactersIgnoringModifiers: "e",
      isARepeat: false, keyCode: 14))
  #expect(!panel.performKeyEquivalent(with: cmdE))
  #expect(modeCalls == 1)
  #expect(cycleCalls == 0)
}

@MainActor @Test func customPageOrderControlsStartupAndEnabledCycleAndPersists() {
  let defaults = UserDefaults(suiteName: "devbar.ordered.\(UUID())")!
  let model = PanelModel(defaults: defaults)
  model.movePage(.doc, to: .clipboard)
  model.setCycleParticipation(.json, enabled: false)
  #expect(model.pageOrder == [.doc, .clipboard, .json, .qr])
  #expect(model.cyclingPages == [.doc, .clipboard, .qr])
  model.prepareToOpen()
  #expect(model.page == .doc)
  for next in [PanelModel.Page.clipboard, .qr, .doc] {
    model.cyclePage()
    #expect(model.page == next)
  }
  model.page = .qr
  let restored = PanelModel(defaults: defaults)
  restored.prepareToOpen()
  #expect(restored.page == .doc)
  #expect(restored.pageOrder == model.pageOrder)
  restored.setCycleParticipation(.json, enabled: true)
  #expect(restored.cyclingPages == restored.pageOrder)
}

@MainActor @Test func pageOrderMovesDownAndDirectOpeningDoesNotResetToStartup() {
  let defaults = UserDefaults(suiteName: "devbar.ordered.direct.\(UUID())")!
  let model = PanelModel(defaults: defaults)
  model.movePage(.clipboard, to: .doc)
  #expect(model.pageOrder == [.json, .qr, .doc, .clipboard])
  model.prepareToOpen(page: .doc)
  model.prepareToOpen()
  #expect(model.page == .doc)
  model.setCycleParticipation(.json, enabled: false)
  model.page = .clipboard
  model.cyclePage()
  #expect(model.page == .qr)
}

@MainActor @Test func malformedPageOrderIsCompletedWithoutDuplicates() {
  let defaults = UserDefaults(suiteName: "devbar.ordered.repair.\(UUID())")!
  defaults.set(["doc", "doc", "settings", "unknown"], forKey: "pageOrder")
  let model = PanelModel(defaults: defaults)
  #expect(model.pageOrder == [.doc, .clipboard, .json, .qr])
  #expect(model.cyclingPages == model.pageOrder)
}

@MainActor @Test func commandETogglesBothDocAndQRPagesAndSkipsJsonTree() async throws {
  #expect(PanelController.supportsModeToggle(.doc))
  #expect(PanelController.supportsModeToggle(.qr))
  #expect(!PanelController.supportsModeToggle(.json))
  #expect(!PanelController.supportsModeToggle(.clipboard))
  #expect(!PanelController.supportsModeToggle(.settings))

  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  let webDist = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appending(path: "Web/dist")
  let host = WebHost(
    theme: ThemeManager(defaults: UserDefaults(suiteName: "devbar.mode.\(UUID())")!),
    webRoot: webDist, store: ScreenStateStore(directory: root, inMemory: true))
  host.setPanelVisible(true)

  for _ in 0..<200 {
    if (try? await host.webView.evaluateJavaScript("!!window.__devbar")) as? Bool == true { break }
    try? await Task.sleep(for: .milliseconds(50))
  }
  host.showScreen("qr")
  host.importFile(text: "DevBar QR", name: "qr.txt", document: false)
  for _ in 0..<100 {
    if (try? await host.webView.evaluateJavaScript(
      "document.querySelector('#qr .cm-content')?.cmTile?.root?.view?.state.doc.toString() === 'DevBar QR'"
    )) as? Bool == true {
      break
    }
    try? await Task.sleep(for: .milliseconds(50))
  }
  host.toggleDocumentMode()
  var qrPreviewed = false
  for _ in 0..<100 {
    if (try? await host.webView.evaluateJavaScript(
      "document.querySelector('#qr .preview')?.hidden === false"
    )) as? Bool == true {
      qrPreviewed = true
      break
    }
    try? await Task.sleep(for: .milliseconds(50))
  }
  #expect(qrPreviewed)

  host.toggleDocumentMode()
  var qrReturnedToEdit = false
  for _ in 0..<100 {
    if (try? await host.webView.evaluateJavaScript(
      "document.querySelector('#qr .preview')?.hidden === true"
    )) as? Bool == true {
      qrReturnedToEdit = true
      break
    }
    try? await Task.sleep(for: .milliseconds(50))
  }
  #expect(qrReturnedToEdit)
}

@MainActor @Test func commandShiftDDoesNotCycleTwiceAndCommandWClosesThePanel() throws {
  _ = NSApplication.shared
  let controller = PanelController(theme: ThemeManager())
  controller.show(anchor: nil)
  defer { controller.dismiss() }
  var cycles = 0
  let panel = controller.panel
  panel.onCyclePage = { _ in cycles += 1 }
  panel.globalCycleOwnsShiftD = { true }
  let eventShiftD = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
      windowNumber: panel.windowNumber, context: nil, characters: "D",
      charactersIgnoringModifiers: "d", isARepeat: false, keyCode: 2))
  _ = panel.performKeyEquivalent(with: eventShiftD)
  #expect(cycles == 0)
  #expect(panel.isVisible)
  let eventW = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
      windowNumber: panel.windowNumber, context: nil, characters: "w",
      charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
  _ = panel.performKeyEquivalent(with: eventW)
  #expect(!panel.isVisible)
}

@MainActor @Test func markdownSingleWindowSplitLifecycleAndPersistence() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  let webDist = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appending(path: "Web/dist")
  let theme = ThemeManager(defaults: UserDefaults(suiteName: "devbar.docsplit.\(UUID())")!)
  let host = WebHost(
    theme: theme, webRoot: webDist, store: ScreenStateStore(directory: root, inMemory: true))
  host.webView.frame = NSRect(x: 0, y: 0, width: 960, height: 600)
  let window = NSWindow(
    contentRect: host.webView.frame, styleMask: .borderless,
    backing: .buffered, defer: false)
  window.contentView = host.webView
  window.orderFrontRegardless()
  defer { window.orderOut(nil) }
  host.setPanelVisible(true)

  for _ in 0..<200 {
    if (try? await host.webView.evaluateJavaScript("!!window.__devbar")) as? Bool == true { break }
    try? await Task.sleep(for: .milliseconds(50))
  }
  host.showScreen("doc")
  host.importFile(text: "# Initial", name: "note.md", document: true)
  host.setDocumentDisplay("source")
  for _ in 0..<100 {
    if await host.documentText() == "# Initial" { break }
    try? await Task.sleep(for: .milliseconds(50))
  }

  // Move from source to preview and verify both panes when entering split.
  _ = try await host.webView.evaluateJavaScript(
    """
    (() => {
      const view = document.querySelector('#doc .cm-content')?.cmTile?.root?.view;
      if (!view) return false;
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: '# Edited' }, userEvent: 'input.type' });
      return true;
    })()
    """)
  host.cycleDocumentMode()  // source -> preview
  for _ in 0..<100 {
    if (try? await host.webView.evaluateJavaScript(
      "document.querySelector('#doc .source')?.hidden === true && document.querySelector('#doc .preview')?.hidden === false"
    )) as? Bool == true {
      break
    }
    try? await Task.sleep(for: .milliseconds(50))
  }
  #expect(
    (try? await host.webView.evaluateJavaScript(
      "document.querySelector('#doc .page-content')?.classList.contains('split') === false"
    )) as? Bool == true)

  host.cycleDocumentMode()  // preview -> split
  var splitReady = false
  for _ in 0..<100 {
    if (try? await host.webView.evaluateJavaScript(
      """
      (() => {
        const content = document.querySelector('#doc .page-content');
        const src = document.querySelector('#doc .source');
        const prv = document.querySelector('#doc .preview');
        return !!content?.classList.contains('split') && !src?.hidden && !prv?.hidden
          && (prv?.textContent?.includes('Edited') ?? false);
      })()
      """
    )) as? Bool == true {
      splitReady = true
      break
    }
    try? await Task.sleep(for: .milliseconds(50))
  }
  #expect(splitReady)
  var equalWidth = false
  for _ in 0..<40 {
    equalWidth =
      (try? await host.webView.evaluateJavaScript(
        """
        (() => {
          const s = document.querySelector('#doc .source').getBoundingClientRect().width;
          const p = document.querySelector('#doc .preview').getBoundingClientRect().width;
          return s > 100 && p > 100 && Math.abs(s - p) <= 2;
        })()
        """)) as? Bool == true
    if equalWidth { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  let widths = try await host.webView.evaluateJavaScript(
    """
    ['.source','.preview'].map(s => { const e = document.querySelector('#doc '+s); const r=e.getBoundingClientRect(); const c=getComputedStyle(e); return [r.width,c.left,c.right,c.padding,c.transition]; })
    """)
  #expect(equalWidth, "Widths: \(String(describing: widths))")

  host.cycleDocumentMode()  // split -> preview
  for _ in 0..<100 {
    if (try? await host.webView.evaluateJavaScript(
      "document.querySelector('#doc .source')?.hidden === true && document.querySelector('#doc .preview')?.hidden === false"
    )) as? Bool == true {
      break
    }
    try? await Task.sleep(for: .milliseconds(50))
  }
  #expect(await host.documentText() == "# Edited")

  // Scroll sync in split mode before memory release.
  let longDoc = (1...80).map { "Line \($0)\n\nParagraph \($0) content." }.joined(separator: "\n\n")
  host.importFile(text: longDoc, name: "long.md", document: true)
  host.setDocumentDisplay("split")
  for _ in 0..<100 {
    if (try? await host.webView.evaluateJavaScript(
      """
      (() => {
        const s = document.querySelector('#doc .cm-scroller');
        const p = document.querySelector('#doc .preview');
        return !!s && !!p && s.scrollHeight > s.clientHeight && p.scrollHeight > p.clientHeight;
      })()
      """
    )) as? Bool == true {
      break
    }
    try? await Task.sleep(for: .milliseconds(50))
  }
  _ = try await host.webView.evaluateJavaScript(
    """
    (() => {
      const s = document.querySelector('#doc .cm-scroller');
      s.scrollTop = Math.round((s.scrollHeight - s.clientHeight) * 0.5);
      s.dispatchEvent(new Event('scroll'));
      return true;
    })()
    """)
  try? await Task.sleep(for: .milliseconds(100))
  let syncedPreview =
    try await host.webView.evaluateJavaScript(
      """
      (() => {
        const s = document.querySelector('#doc .cm-scroller');
        const p = document.querySelector('#doc .preview');
        return [s.scrollTop, s.scrollHeight, s.clientHeight, p.scrollTop, p.scrollHeight, p.clientHeight];
      })()
      """) as? [Double]
  let metrics = try #require(syncedPreview)
  let ratio = metrics[3] / max(1, metrics[4] - metrics[5])
  #expect(ratio > 0.4 && ratio < 0.6, "metrics=\(metrics)")

  // Restore original short doc for subsequent save/restore checks.
  host.importFile(text: "# Edited", name: "note.md", document: true)
  for _ in 0..<100 {
    if await host.documentText() == "# Edited" { break }
    try? await Task.sleep(for: .milliseconds(50))
  }

  // 3 & 4. Rapid typing + typing during in-flight save does not overwrite newer text.
  host.setDocumentDisplay("split")
  for _ in 0..<100 {
    if (try? await host.webView.evaluateJavaScript(
      "document.querySelector('#doc .page-content')?.classList.contains('split') === true"
    )) as? Bool == true {
      break
    }
    try? await Task.sleep(for: .milliseconds(50))
  }
  var saveContinuation: CheckedContinuation<String, Never>?
  var savedPayloadText: String?
  host.saveDocument = { text, _ in
    savedPayloadText = text
    return await withCheckedContinuation { continuation in
      saveContinuation = continuation
    }
  }
  _ = try await host.webView.evaluateJavaScript(
    """
    (() => {
      const view = document.querySelector('#doc .cm-content')?.cmTile?.root?.view;
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: '# Rapid' }, userEvent: 'input.type' });
      return true;
    })()
    """)
  host.saveCurrentDocument()
  for _ in 0..<100 {
    if saveContinuation != nil { break }
    try? await Task.sleep(for: .milliseconds(20))
  }
  #expect(savedPayloadText == "# Rapid")
  _ = try await host.webView.evaluateJavaScript(
    """
    (() => {
      const view = document.querySelector('#doc .cm-content')?.cmTile?.root?.view;
      view.dispatch({ changes: { from: view.state.doc.length, to: view.state.doc.length, insert: ' + during-save' }, userEvent: 'input.type' });
      return true;
    })()
    """)
  saveContinuation?.resume(
    returning: ##"{"status":"saved","fileName":"note.md","documentId":"doc-1","text":"# Rapid"}"##)
  for _ in 0..<100 {
    if (await host.documentStatus())?["documentId"] as? String == "doc-1" {
      break
    }
    try? await Task.sleep(for: .milliseconds(20))
  }
  #expect(await host.documentText() == "# Rapid + during-save")
  #expect((await host.documentStatus())?["dirty"] as? Bool == true)

  // 5. Resize, release memory, and restore keeps split mode and preview content.
  host.setPanelVisible(false)
  await host.flushHiddenMemory()
  host.setPanelVisible(true)
  host.webView.frame = NSRect(x: 0, y: 0, width: 720, height: 600)
  var restoredSplit = false
  for _ in 0..<200 {
    if (try? await host.webView.evaluateJavaScript(
      """
      (() => {
        const content = document.querySelector('#doc .page-content');
        const prv = document.querySelector('#doc .preview');
        return !!content?.classList.contains('split') && !prv?.hidden
          && (prv?.textContent?.includes('during-save') ?? false);
      })()
      """
    )) as? Bool == true {
      restoredSplit = true
      break
    }
    try? await Task.sleep(for: .milliseconds(50))
  }
  #expect(restoredSplit)

  // 6. Export in split mode preserves split mode.
  host.exportDocumentImage()
  try? await Task.sleep(for: .milliseconds(100))
  #expect(
    (try? await host.webView.evaluateJavaScript(
      "document.querySelector('#doc .page-content')?.classList.contains('split') === true"
    )) as? Bool == true)
}

@MainActor
private final class SidebarViewportFrames: NSObject {
  var sizes: [CGSize] = []

  @objc func record(_ notification: Notification) {
    if let view = notification.object as? NSView { sizes.append(view.frame.size) }
  }
}

@MainActor @Test func singleWindowHostsSidebarSplitAndNeverSpawnsAuxiliaryPanels() async throws {
  _ = NSApplication.shared
  let webRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Web/dist")
  let defaults = UserDefaults(suiteName: "devbar.singlewin.\(UUID())")!
  let controller = PanelController(theme: ThemeManager(defaults: defaults), webRoot: webRoot)
  controller.model.prepareToOpen(page: .doc)
  controller.show(anchor: nil, activateApplication: false)
  defer { controller.dismiss() }
  for _ in 0..<100 {
    if (try? await controller.webHost.webView.evaluateJavaScript("!!window.__devbar")) as? Bool
      == true
    {
      break
    }
    try await Task.sleep(for: .milliseconds(50))
  }
  let webView = controller.webHost.webView
  controller.webHost.importFile(text: "# Single window", name: "note.md", document: true)
  let visible = try #require(controller.panel.screen?.visibleFrame)
  func toolbarCornerOnScreen() async throws -> CGPoint? {
    let result = try await webView.evaluateJavaScript(
      """
      (() => {
        const rect = document.querySelector('#doc .doc-floating-actions').getBoundingClientRect();
        return rect.width > 0 && rect.height > 0 ? [rect.right, rect.bottom] : [];
      })()
      """)
    let coordinates = try #require(result as? [Double])
    guard coordinates.count == 2 else { return nil }
    let webFrame = controller.panel.convertToScreen(webView.convert(webView.bounds, to: nil))
    return CGPoint(x: webFrame.minX + coordinates[0], y: webFrame.maxY - coordinates[1])
  }
  func waitForToolbarCornerStable() async throws -> CGPoint {
    var previous: CGPoint?
    for _ in 0..<100 {
      let current = try await toolbarCornerOnScreen()
      if let current, let previous,
        abs(current.x - previous.x) < 0.5,
        abs(current.y - previous.y) < 0.5
      {
        return current
      }
      previous = current
      try await Task.sleep(for: .milliseconds(20))
    }
    return try #require(await toolbarCornerOnScreen())
  }
  func waitForLayoutSettled() async throws {
    var previous = controller.panel.frame
    var stable = 0
    for _ in 0..<100 {
      try await Task.sleep(for: .milliseconds(20))
      let current = controller.panel.frame
      if current == previous {
        stable += 1
        if stable >= 2 { break }
      } else {
        stable = 0
        previous = current
      }
    }
    let container = try #require(webView.superview)
    for _ in 0..<100 {
      if abs(webView.frame.width - container.bounds.width) < 1,
        abs(webView.frame.height - container.bounds.height) < 1
      {
        break
      }
      try await Task.sleep(for: .milliseconds(10))
    }
  }
  for alignRight in [true, false] {
    controller.webHost.setDocumentDisplay("split")
    for _ in 0..<100 {
      if controller.model.documentSplit { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    try #require(controller.model.documentSplit)
    try await waitForLayoutSettled()
    let frame = controller.panel.frame
    let originX = alignRight ? visible.maxX - frame.width : visible.minX
    controller.panel.setFrameOrigin(CGPoint(x: originX, y: frame.minY))
    try await Task.sleep(for: .milliseconds(100))
    let toolbarCorner = try await waitForToolbarCornerStable()
    for mode in ["preview", "split", "preview"] {
      controller.webHost.setDocumentDisplay(mode)
      for _ in 0..<100 {
        if controller.model.documentDisplay == mode { break }
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(controller.model.documentDisplay == mode)
      #expect(controller.model.documentSplit == (mode == "split"))
      try await waitForLayoutSettled()
      _ = try await waitForToolbarCornerStable()
      for _ in 0..<10 {
        let current = try #require(await toolbarCornerOnScreen())
        #expect(abs(current.x - toolbarCorner.x) < 1)
        #expect(abs(current.y - toolbarCorner.y) < 1)
        try await Task.sleep(for: .milliseconds(20))
      }
    }
  }
  controller.webHost.setDocumentDisplay("preview")
  for _ in 0..<100 {
    if controller.model.documentDisplay == "preview" { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  try await waitForLayoutSettled()
  let frameRecorder = SidebarViewportFrames()
  webView.postsFrameChangedNotifications = true
  NotificationCenter.default.addObserver(
    frameRecorder, selector: #selector(SidebarViewportFrames.record(_:)),
    name: NSView.frameDidChangeNotification, object: webView)
  defer { NotificationCenter.default.removeObserver(frameRecorder) }
  for x in [visible.maxX - controller.panel.frame.width, visible.minX] {
    controller.panel.setFrameOrigin(CGPoint(x: x, y: controller.panel.frame.minY))
    try await waitForLayoutSettled()
    let originalViewport = controller.panel.convertToScreen(
      webView.convert(webView.bounds, to: nil))
    let recordedWidth =
      try await webView.evaluateJavaScript(
        """
        (() => {
          const preview = document.querySelector('#doc .preview');
          window.__sidebarStableHeading = preview.querySelector('h1');
          return preview.clientWidth;
        })()
        """) as? Int
    let previewWidth = try #require(recordedWidth)
    frameRecorder.sizes.removeAll()
    for _ in 0..<4 {
      controller.model.onToggleDocumentSidebar?()
      try await Task.sleep(for: .milliseconds(45))
      let state =
        try await webView.evaluateJavaScript(
          """
          (() => {
            const preview = document.querySelector('#doc .preview');
            return [preview.clientWidth,
              Number(!!window.__sidebarStableHeading &&
                preview.querySelector('h1') === window.__sidebarStableHeading)];
          })()
          """) as? [Int]
      #expect(state == [previewWidth, 1])
      #expect(
        controller.panel.convertToScreen(webView.convert(webView.bounds, to: nil))
          == originalViewport)
    }
    #expect(frameRecorder.sizes.allSatisfy { $0 == originalViewport.size })
  }

  controller.webHost.setDocumentDisplay("split")
  for _ in 0..<100 {
    if controller.model.documentSplit { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(controller.model.documentSplit)
  for _ in 0..<2 {
    controller.model.onToggleDocumentSidebar?()
    try await waitForLayoutSettled()
    for _ in 0..<15 {
      try await Task.sleep(for: .milliseconds(20))
      let container = try #require(webView.superview)
      #expect(abs(webView.frame.width - container.bounds.width) < 1)
      #expect(abs(webView.frame.height - container.bounds.height) < 1)
      let content = try #require(controller.panel.contentView)
      let rect = container.convert(container.bounds, to: content)
      #expect(abs(rect.maxX - (content.bounds.maxX - 10)) < 1)
    }
    #expect(controller.webHost.webView === webView)
    #expect(webView.window === controller.panel)
  }
  #expect(!controller.model.documentSidebarVisible)
  let controls = try await webView.evaluateJavaScript(
    """
    (() => {
      const content = document.querySelector('#doc .page-content');
      const previewActions = content.querySelector('.doc-preview-actions');
      const editorActions = content.querySelector('.doc-editing-actions');
      const toolbar = content.querySelector('.page-toolbar');
      const clear = previewActions.querySelector('.icon-clear');
      const image = previewActions.querySelector('.icon-exportImage');
      const menu = content.querySelector('.doc-export-menu');
      image?.click();
      const menuOpens = menu?.matches(':popover-open') === true;
      const firstFocused = document.activeElement === menu?.querySelector('[role=menuitem]');
      const formats = Array.from(menu?.querySelectorAll('[role=menuitem]') ?? [],
        item => item.textContent).join(',');
      if (menuOpens) menu.hidePopover();
      const reading = previewActions.querySelector('.icon-solidReading');
      return content.classList.contains('split') && editorActions === null
        && content.querySelector('.icon-save') === null
        && clear !== null && image !== null && reading === null
        && menuOpens && !firstFocused && formats === 'PDF,HTML,IMAGE'
        && getComputedStyle(toolbar).display === 'none'
        && getComputedStyle(content.querySelector('.file-label')).display === 'none'
        && getComputedStyle(clear).display === 'flex'
        && getComputedStyle(clear).justifyContent === 'center'
        && getComputedStyle(content.querySelector('.preview')).bottom === '0px';
    })()
    """)
  #expect(controls as? Bool == true)
  let auxiliary = NSApp.windows.filter {
    let name = NSStringFromClass(type(of: $0))
    return name.contains("DocumentSidebarPanel") || name.contains("DocumentEditorPanel")
  }
  #expect(auxiliary.isEmpty)
}

@MainActor @Test func captureMarkdownMultiPaneScreenshotsIfRequested() async throws {
  guard let outDir = ProcessInfo.processInfo.environment["DEVBAR_DOC_REVIEW_DIR"], !outDir.isEmpty
  else { return }
  _ = NSApplication.shared
  let webDist = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appending(path: "Web/dist")
  let sample = """
    # DevBar Markdown

    单窗口多面板布局验证：

    - 左侧目录栏
    - 中间编辑器
    - 右侧实时预览

    ```swift
    let layout = PanelLayout.documentPanelSize(
      enlarged: false, split: true, sidebar: true, screenFrame: frame, visibleFrame: frame)
    ```
    """
  let dirURL = URL(fileURLWithPath: outDir)
  try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

  for themeName in ["light", "dark"] {
    let defaults = UserDefaults(suiteName: "devbar.docreview.\(themeName).\(UUID())")!
    let theme = ThemeManager(defaults: defaults)
    theme.mode = themeName == "dark" ? .dark : .light
    let controller = PanelController(theme: theme, webRoot: webDist)
    controller.model.autoImport = false
    controller.model.page = .doc
    controller.show(anchor: nil, activateApplication: false)

    for _ in 0..<200 {
      if (try? await controller.webHost.webView.evaluateJavaScript("!!window.__devbar")) as? Bool
        == true
      {
        break
      }
      try? await Task.sleep(for: .milliseconds(50))
    }
    controller.webHost.importFile(text: sample, name: "README.md", document: true)
    try? await Task.sleep(for: .milliseconds(400))

    func capture(_ name: String) async throws {
      try? await Task.sleep(for: .milliseconds(400))
      _ = try? await controller.webHost.webView.evaluateJavaScript(
        "new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => r(true))))")
      controller.panel.displayIfNeeded()
      let path = dirURL.appending(path: "\(name).png").path
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      process.arguments = ["-x", "-o", "-l", "\(controller.panel.windowNumber)", path]
      try process.run()
      process.waitUntilExit()
    }

    try await capture("1pane-edit-\(themeName)")

    controller.model.onToggleDocumentSidebar?()
    try await capture("2pane-sidebar-\(themeName)")

    controller.model.onToggleDocumentSidebar?()
    controller.webHost.setDocumentDisplay("split")
    try await capture("2pane-split-\(themeName)")

    controller.model.onToggleDocumentSidebar?()
    try await capture("3pane-split-sidebar-\(themeName)")

    controller.dismiss()
  }
}

@MainActor @Test func devBarPanelUsesNormalActivatingWindowOrdering() {
  _ = NSApplication.shared
  let panel = DevBarPanel()
  #expect(panel.level == .normal)
  #expect(!panel.isFloatingPanel)
  #expect(!panel.styleMask.contains(.nonactivatingPanel))
  #expect(!panel.hidesOnDeactivate)
}

@MainActor @Test func documentModeButtonTogglesBetweenSplitAndPreview() {
  let defaults = UserDefaults(suiteName: "devbar.doc.split.\(UUID())")!
  let model = PanelModel(defaults: defaults)
  #expect(model.documentDisplay == "preview")
  #expect(!model.documentSplit)
  #expect(model.documentSplitButtonTarget == "split")
  model.documentDisplay = "split"
  #expect(model.documentSplit)
  #expect(model.documentSplitButtonTarget == "preview")
  model.documentDisplay = "source"
  #expect(model.documentSplitButtonTarget == "preview")
}

@MainActor @Test func jsonPanelResizesFromTheBottomRightAndResetsOnPageChange() throws {
  _ = NSApplication.shared
  let suite = "devbar.json.resize.\(UUID())"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let controller = PanelController(
    theme: ThemeManager(defaults: defaults), defaults: defaults, startClipboardMonitoring: false)
  controller.model.autoImport = false
  controller.model.page = .json
  controller.show(anchor: nil, activateApplication: false)
  defer { controller.dismiss() }

  let panel = controller.panel
  let original = panel.frame
  let chrome = try #require(panel.contentView as? PanelContentView)
  try #require(panel.allowsCornerResize)
  try #require(chrome.resizeCornerRect != nil)
  #expect(!panel.styleMask.contains(.resizable))
  let grip = CGPoint(x: original.maxX - 17, y: original.minY + 17)
  let target = CGPoint(x: grip.x + 35, y: grip.y + 30)
  for (type, point) in [
    (NSEvent.EventType.leftMouseDown, grip), (.leftMouseDragged, target), (.leftMouseUp, target),
  ] {
    let event = try #require(
      NSEvent.mouseEvent(
        with: type, location: panel.convertPoint(fromScreen: point), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    panel.sendEvent(event)
  }
  #expect(panel.frame.minX == original.minX)
  #expect(panel.frame.maxY == original.maxY)
  #expect(panel.frame.width == original.width + 35)
  #expect(panel.frame.height == original.height - 30)

  controller.model.page = .qr
  #expect(chrome.resizeCornerRect == nil)
  controller.model.page = .json
  #expect(panel.frame.size == original.size)
  #expect(chrome.resizeCornerRect != nil)
}

@MainActor @Test func markdownPreviewResizeEnablesResizableAndResetsOnModeSwitch() async throws {
  _ = NSApplication.shared
  let suite = "devbar.doc.resize.\(UUID())"
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let webRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Web/dist")
  let controller = PanelController(theme: ThemeManager(defaults: defaults), webRoot: webRoot)
  controller.model.autoImport = false
  controller.model.page = .doc
  controller.show(anchor: nil, activateApplication: false)
  defer { controller.dismiss() }

  var firstDisplay: Bool?
  for _ in 0..<200 {
    firstDisplay =
      (try? await controller.webHost.webView.evaluateJavaScript(
        """
        (() => {
          const page = document.querySelector('#doc .page-content');
          if (!window.__devbar || !page || page.getBoundingClientRect().width === 0)
            return null;
          return page.querySelector('.source').hidden
            && !page.querySelector('.preview').hidden
            && !page.classList.contains('split');
        })()
        """)) as? Bool
    if firstDisplay != nil { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(firstDisplay == true)
  #expect(controller.model.documentDisplay == "preview")
  #expect(!controller.model.documentSplit)
  #expect(!controller.panel.styleMask.contains(.resizable))
  #expect(controller.panel.allowsCornerResize)
  let chrome = try #require(controller.panel.contentView as? PanelContentView)
  let bounds = chrome.bounds
  let resizeCorner = try #require(chrome.resizeCornerRect)
  #expect(resizeCorner.contains(CGPoint(x: bounds.maxX - 17, y: bounds.minY + 17)))
  let outsideCorner = [
    CGPoint(x: bounds.minX + 1, y: bounds.midY),
    CGPoint(x: bounds.maxX - 1, y: bounds.midY),
    CGPoint(x: bounds.midX, y: bounds.maxY - 1),
    CGPoint(x: bounds.midX, y: bounds.minY + 1),
    CGPoint(x: bounds.minX + 1, y: bounds.minY + 1),
    CGPoint(x: bounds.minX + 1, y: bounds.maxY - 1),
    CGPoint(x: bounds.maxX - 1, y: bounds.maxY - 1),
  ]
  #expect(outsideCorner.allSatisfy { !resizeCorner.contains($0) })
  let cornerView = try #require(
    chrome.hitTest(CGPoint(x: bounds.maxX - 17, y: bounds.minY + 17)))
  #expect(cornerView.superview === chrome)
  #expect(cornerView.frame.size == CGSize(width: 22, height: 22))
  #expect(chrome.hitTest(CGPoint(x: bounds.maxX - 22, y: bounds.minY + 24)) !== cornerView)

  let defaultPreviewSize = controller.panel.frame.size
  var resized = controller.panel.frame
  let webView = controller.webHost.webView
  for delta in [60.0, -40.0, 120.0] {
    resized.size.width = defaultPreviewSize.width + delta
    resized.size.height = defaultPreviewSize.height + delta * 2 / 3
    controller.panel.setFrame(resized, display: true)
    let container = try #require(webView.superview)
    let viewport = container.convert(container.bounds, to: chrome)
    #expect(abs(viewport.minX - 10) < 1)
    #expect(abs(chrome.bounds.maxX - viewport.maxX - 10) < 1)
    #expect(abs(viewport.minY - 10) < 1)
    #expect(webView.frame == container.bounds)
    let result = try await webView.evaluateJavaScript(
      """
      (() => {
        const card = document.querySelector('#doc .page-content').getBoundingClientRect();
        const toolbar = document.querySelector('#doc .doc-floating-actions').getBoundingClientRect();
        return [innerWidth, innerHeight, innerWidth - card.right, innerHeight - card.bottom,
                card.right - toolbar.right, card.bottom - toolbar.bottom];
      })()
      """
    )
    let metrics = try #require(result as? [Double])
    try #require(metrics.count == 6)
    #expect(abs(metrics[0] - viewport.width) < 1)
    #expect(abs(metrics[1] - viewport.height) < 1)
    #expect(Array(metrics.suffix(4)) == [0, 0, 12, 12])
  }
  #expect(abs(controller.panel.frame.width - (defaultPreviewSize.width + 120)) < 2)
  #expect(abs(controller.panel.frame.height - (defaultPreviewSize.height + 80)) < 2)

  controller.webHost.setDocumentDisplay("split")
  for _ in 0..<100 {
    if controller.model.documentDisplay == "split" { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  let defaultSplitSize = controller.panel.frame.size
  #expect(controller.model.documentDisplay == "split")
  #expect(!controller.panel.styleMask.contains(.resizable))
  #expect(controller.panel.allowsCornerResize)
  #expect(chrome.resizeCornerRect != nil)
  #expect(!cornerView.isHidden)
  #expect(abs(controller.panel.frame.height - defaultPreviewSize.height) < 2)
  var enlargedSplit = controller.panel.frame
  enlargedSplit.size.width = min(
    (controller.panel.screen?.visibleFrame.width ?? enlargedSplit.width),
    defaultSplitSize.width + 80)
  enlargedSplit.size.height = min(
    (controller.panel.screen?.visibleFrame.height ?? enlargedSplit.height),
    defaultSplitSize.height + 60)
  controller.panel.setFrame(enlargedSplit, display: true)
  #expect(abs(controller.panel.frame.width - enlargedSplit.width) < 2)
  #expect(abs(controller.panel.frame.height - enlargedSplit.height) < 2)

  let visible = try #require(controller.panel.screen?.visibleFrame)
  var nearLeft = controller.panel.frame
  nearLeft.origin.x = visible.minX
  nearLeft.size.width = min(visible.width, defaultPreviewSize.width + 40)
  controller.panel.setFrame(nearLeft, display: true)
  controller.webHost.setDocumentDisplay("preview")
  for _ in 0..<100 {
    if controller.model.documentDisplay == "preview" { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(controller.panel.allowsCornerResize)
  #expect(controller.panel.maxSize == visible.size)
  #expect(abs(controller.panel.frame.width - defaultPreviewSize.width) < 2)
  #expect(abs(controller.panel.frame.height - defaultPreviewSize.height) < 2)
  controller.panel.setFrame(
    CGRect(
      x: visible.maxX - 420, y: controller.panel.frame.minY, width: 420,
      height: controller.panel.frame.height), display: true)
  controller.model.onToggleDocumentSidebar?()
  #expect(controller.panel.minSize.width >= 420 + controller.model.documentSidebarWidth)
  #expect(controller.panel.frame.width >= controller.panel.minSize.width)

  // Send the same events that a mouse drag delivers to the panel.
  let panel = controller.panel
  func sendMouse(_ type: NSEvent.EventType, at point: CGPoint) throws {
    let event = try #require(
      NSEvent.mouseEvent(
        with: type, location: panel.convertPoint(fromScreen: point), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    panel.sendEvent(event)
  }
  let beforeDrag = panel.frame
  let grip = CGPoint(x: beforeDrag.maxX - 17, y: beforeDrag.minY + 17)
  let wider = CGPoint(x: grip.x + 35, y: grip.y)
  try sendMouse(.leftMouseDown, at: grip)
  try sendMouse(.leftMouseDragged, at: wider)
  try sendMouse(.leftMouseUp, at: wider)
  #expect(panel.frame.origin == beforeDrag.origin)
  #expect(panel.frame.width == beforeDrag.width + 35)
  #expect(panel.frame.height == beforeDrag.height)

  let beforeCorner = panel.frame
  let corner = CGPoint(x: beforeCorner.maxX - 17, y: beforeCorner.minY + 17)
  let narrower = CGPoint(x: corner.x - 150, y: corner.y + 30)
  try sendMouse(.leftMouseDown, at: corner)
  try sendMouse(.leftMouseDragged, at: narrower)
  try sendMouse(.leftMouseUp, at: narrower)
  #expect(panel.frame.minX == beforeCorner.minX)
  #expect(panel.frame.maxY == beforeCorner.maxY)
  #expect(panel.frame.width == panel.minSize.width)
  #expect(panel.frame.height == beforeCorner.height - 30)

  controller.model.onToggleDocumentSidebar?()
  #expect(controller.panel.minSize.width == 420)
}

@MainActor @Test func pageTitlesAndSwitchTooltipFollowUnifiedCopy() {
  #expect(PanelModel.Page.clipboard.title == "Paste")
  #expect(PanelModel.Page.json.title == "JSON")
  #expect(PanelModel.Page.qr.title == "QR")
  #expect(PanelModel.Page.doc.title == "Markdown")
  #expect(Strings.switchNextPage("⌘⇧D") == "切换到下一页 · ⌘⇧D")
  #expect(Strings.switchNextPage("") == "切换到下一页 · ⌘⇧D（面板内）")
  #expect(Strings.switchNextPage(nil) == "切换到下一页 · ⌘⇧D（面板内）")
}

@MainActor @Test func documentSolidReadingPersistsAcrossPanelModels() {
  let suite = "devbar.solid-reading.\(UUID())"
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let first = PanelModel(defaults: defaults)
  #expect(!first.documentSolidReading)
  first.documentSolidReading = true
  let second = PanelModel(defaults: defaults)
  #expect(second.documentSolidReading)
}

@MainActor @Test func commandSSavesOnlyOnDocumentPage() throws {
  _ = NSApplication.shared
  let panel = DevBarPanel()
  var triggered = 0
  panel.onDocumentSave = {
    triggered += 1
    return true
  }
  let event = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
      windowNumber: panel.windowNumber, context: nil, characters: "s",
      charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
  #expect(panel.performKeyEquivalent(with: event))
  #expect(triggered == 1)

  panel.onDocumentSave = { false }
  #expect(!panel.performKeyEquivalent(with: event))
}

@MainActor @Test func commandSDoesNotOverwriteNewlyAdoptedFileBeforeWebLoadsIt() async throws {
  _ = NSApplication.shared
  let webRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Web/dist")
  let tempDir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: tempDir) }
  let fileB = tempDir.appending(path: "target-b.md")
  let originalB = "# Original File B\n"
  try Data(originalB.utf8).write(to: fileB)

  let suiteName = "devbar.save-race.\(UUID())"
  let defaults = UserDefaults(suiteName: suiteName)!
  defer { defaults.removePersistentDomain(forName: suiteName) }
  struct EmptyPasteboardReader: PasteboardReading {
    func metadata() -> PasteboardMetadata {
      PasteboardMetadata(count: 0, types: [], access: .allow)
    }
    func read() -> [ClipboardPayload] { [] }
  }
  let controller = PanelController(
    theme: ThemeManager(defaults: defaults),
    webRoot: webRoot,
    defaults: defaults,
    clipboardDirectory: tempDir.appending(path: "clipboard"),
    clipboardReader: EmptyPasteboardReader(),
    startClipboardMonitoring: false,
    screenStateStore: ScreenStateStore(directory: tempDir.appending(path: "state")))
  controller.model.prepareToOpen(page: .doc)
  controller.show(anchor: nil, activateApplication: false)
  defer { controller.dismiss() }
  for _ in 0..<100 {
    if (try? await controller.webHost.webView.evaluateJavaScript("!!window.__devbar")) as? Bool
      == true
    {
      break
    }
    try await Task.sleep(for: .milliseconds(50))
  }

  let commandS = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
      windowNumber: controller.panel.windowNumber, context: nil, characters: "s",
      charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))

  // Untitled content may have a clean editor baseline before its first file save.
  let firstSaveText = "# Untitled content"
  controller.webHost.importFile(text: firstSaveText, name: "note.md", document: true)
  for _ in 0..<100 {
    if (await controller.webHost.documentStatus())?["dirty"] as? Bool == false,
      await controller.webHost.documentText() == firstSaveText
    {
      break
    }
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(controller.documents.url == nil)
  let saveToFile = controller.webHost.saveDocument
  var firstSaveRequest: String?
  controller.webHost.saveDocument = { text, _ in
    firstSaveRequest = text
    return #"{"status":"canceled"}"#
  }
  #expect(controller.panel.performKeyEquivalent(with: commandS))
  for _ in 0..<100 {
    if firstSaveRequest != nil { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(firstSaveRequest == firstSaveText)
  controller.webHost.saveDocument = saveToFile

  // Create an untitled dirty draft A in Web (documentID == nil).
  _ = try await controller.webHost.webView.evaluateJavaScript(
    """
    (() => {
      const view = document.querySelector('#doc .cm-content')?.cmTile?.root?.view;
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: '# Untitled Draft A' }, userEvent: 'input.type' });
      return true;
    })()
    """)
  for _ in 0..<50 {
    if await controller.webHost.documentText() == "# Untitled Draft A" { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect((await controller.webHost.documentStatus())?["dirty"] as? Bool == true)

  // Native adopts file B before Web has imported file B.
  let openedB = try await controller.documents.read(fileB).get()
  controller.documents.adopt(openedB)

  #expect(controller.panel.performKeyEquivalent(with: commandS))

  // Wait for the rejected save round-trip to show the failure notice in Web.
  var failureVisible = false
  for _ in 0..<100 {
    if (try? await controller.webHost.webView.evaluateJavaScript(
      """
      (() => {
        const info = document.querySelector('#doc .page-info');
        if (!info || info.hidden || info.textContent !== '保存失败，内容已保留') return false;
        const rect = info.getBoundingClientRect();
        return document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2) === info;
      })()
      """
    )) as? Bool == true {
      failureVisible = true
      break
    }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(failureVisible)
  #expect(try String(contentsOf: fileB, encoding: .utf8) == originalB)

  // Once Web loads file B and edits it, ⌘S saves normally to file B.
  controller.webHost.importDocument(openedB, display: "source")
  for _ in 0..<100 {
    if await controller.webHost.documentText() == originalB { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  _ = try await controller.webHost.webView.evaluateJavaScript(
    """
    (() => {
      const view = document.querySelector('#doc .cm-content')?.cmTile?.root?.view;
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: '# Updated File B\\n' }, userEvent: 'input.type' });
      return true;
    })()
    """)
  for _ in 0..<50 {
    if await controller.webHost.documentText() == "# Updated File B\n" { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(controller.panel.performKeyEquivalent(with: commandS))
  for _ in 0..<100 {
    if (try? String(contentsOf: fileB, encoding: .utf8)) == "# Updated File B\n" { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(try String(contentsOf: fileB, encoding: .utf8) == "# Updated File B\n")
}

@MainActor @Test func externalOpenMarkdownDefaultsToPreviewMode() async throws {
  _ = NSApplication.shared
  let webRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Web/dist")
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let mdFile = directory.appending(path: "external.md")
  try Data("# External Preview\n".utf8).write(to: mdFile)

  let defaults = UserDefaults(suiteName: "devbar.external.preview.\(UUID())")!
  let controller = PanelController(theme: ThemeManager(defaults: defaults), webRoot: webRoot)
  let status = StatusItemController()
  let coordinator = FileDropCoordinator(panel: controller, status: status)
  controller.model.prepareToOpen(page: .clipboard)
  controller.show(anchor: nil, activateApplication: false)
  defer { controller.dismiss() }
  for _ in 0..<100 {
    if (try? await controller.webHost.webView.evaluateJavaScript("!!window.__devbar")) as? Bool
      == true
    {
      break
    }
    try await Task.sleep(for: .milliseconds(50))
  }

  coordinator.receive([mdFile])
  for _ in 0..<100 {
    if controller.model.page == .doc && controller.model.documentDisplay == "preview"
      && controller.documents.url?.standardizedFileURL == mdFile.standardizedFileURL
    {
      break
    }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(controller.model.page == .doc)
  #expect(controller.model.documentDisplay == "preview")
  #expect(!controller.model.documentSplit)
}

@MainActor @Test func newMarkdownDraftOpensBlankEditorAndKeepsCurrentFile() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let suite = "devbar.new-draft.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let webRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Web/dist")
  let controller = PanelController(
    theme: ThemeManager(defaults: defaults), webRoot: webRoot, defaults: defaults,
    startClipboardMonitoring: false)
  controller.model.autoImport = false
  controller.model.page = .doc
  controller.show(anchor: nil, activateApplication: false)
  defer { controller.dismiss() }

  let file = root.appending(path: "previous.md")
  let text = "# Already saved"
  try Data(text.utf8).write(to: file)
  for _ in 0..<200 {
    if await controller.webHost.documentSnapshot() != nil { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  await controller.openDocument(file, previewMarkdown: true)
  for _ in 0..<200 {
    if await controller.webHost.documentText() == text { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  try #require(await controller.webHost.documentText() == text)

  let create = try #require(controller.model.onNewDocument)
  create()
  for _ in 0..<200 {
    if await controller.webHost.documentText() == "" { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(await controller.webHost.documentText() == "")
  #expect(controller.documents.url == nil)
  #expect(controller.documents.documentID == nil)
  #expect(controller.model.documentSplit)
  #expect(controller.documents.recent == [file])
  #expect(try String(contentsOf: file, encoding: .utf8) == text)
  let editorVisible = try await controller.webHost.webView.evaluateJavaScript(
    "!document.querySelector('#doc .source').hidden && document.activeElement?.classList.contains('cm-content')"
  )
  #expect(editorVisible as? Bool == true)
}

@MainActor @Test(arguments: ["preview", "split"])
func removingCurrentDocumentContinuesInItsModeThenShowsEmptyPreview(display: String) async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let webRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Web/dist")
  let controller = PanelController(
    theme: ThemeManager(defaults: defaults), webRoot: webRoot, defaults: defaults)
  controller.model.autoImport = false
  controller.model.page = .doc
  controller.show(anchor: nil, activateApplication: false)
  defer { controller.dismiss() }

  let url = root.appending(path: "note.md")
  let next = root.appending(path: "next.md")
  let previous = root.appending(path: "previous.md")
  try Data("# original".utf8).write(to: url)
  try Data("# next".utf8).write(to: next)
  try Data("# previous".utf8).write(to: previous)
  controller.documents.adopt(try await controller.documents.read(next).get())
  controller.documents.adopt(try await controller.documents.read(url).get())
  controller.documents.adopt(try await controller.documents.read(previous).get())
  for _ in 0..<200 {
    if await controller.webHost.documentSnapshot() != nil { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  await controller.openDocument(url, previewMarkdown: true)
  for _ in 0..<200 {
    if await controller.webHost.documentText() == "# original" { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(await controller.webHost.documentText() == "# original")
  controller.webHost.setDocumentDisplay(display)
  for _ in 0..<100 {
    if controller.model.documentDisplay == display { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  try #require(controller.model.documentDisplay == display)

  let entries = controller.documents.sidebarEntries(dirty: false)
  #expect(entries.map(\.url) == [previous, url, next])
  func selectedEntry() throws -> DocumentSidebarEntry {
    let selected = controller.documents.sidebarEntries(dirty: false).first(where: \.selected)
    return try #require(selected)
  }
  let entry = try selectedEntry()
  controller.model.onDocumentSidebarAction?(entry, .remove)
  for _ in 0..<200 {
    if await controller.webHost.documentText() == "# next" { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  try #require(await controller.webHost.documentText() == "# next")
  #expect(controller.documents.url == next)
  #expect(controller.model.documentDisplay == display)
  #expect(controller.panel.allowsCornerResize)
  let nextMode = try await controller.webHost.webView.evaluateJavaScript(
    """
    (() => {
      const doc = document.querySelector('#doc');
      if (doc.querySelector('.preview').hidden) return 'source';
      return doc.querySelector('.source').hidden ? 'preview' : 'split';
    })()
    """
  )
  #expect(nextMode as? String == display)
  #expect(FileManager.default.fileExists(atPath: url.path))

  let nextEntry = try selectedEntry()
  controller.model.onDocumentSidebarAction?(nextEntry, .remove)
  for _ in 0..<200 {
    if await controller.webHost.documentText() == "# previous" { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  try #require(await controller.webHost.documentText() == "# previous")
  let previousEntry = try selectedEntry()
  controller.model.onDocumentSidebarAction?(previousEntry, .remove)
  for _ in 0..<200 {
    if await controller.webHost.documentText() == "" { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(await controller.webHost.documentText() == "")
  #expect(controller.model.documentDisplay == "preview")
  #expect(controller.panel.allowsCornerResize)
  #expect(controller.documents.url == nil)
  #expect(controller.documents.sidebarEntries(dirty: false).isEmpty)
  #expect(FileManager.default.fileExists(atPath: next.path))
  let emptyPreview = try await controller.webHost.webView.evaluateJavaScript(
    "document.querySelector('#doc .source').hidden && !document.querySelector('#doc .preview').hidden"
  )
  #expect(emptyPreview as? Bool == true)
}

@MainActor @Test func openingDocumentClearsLoadingStateAfterRenderAndOnFailure() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let suite = "devbar.doc-loading.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let webRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Web/dist")
  let controller = PanelController(
    theme: ThemeManager(defaults: defaults), webRoot: webRoot, defaults: defaults,
    startClipboardMonitoring: false)
  controller.model.autoImport = false
  controller.model.page = .doc
  controller.show(anchor: nil, activateApplication: false)
  defer { controller.dismiss() }

  for _ in 0..<200 {
    if await controller.webHost.documentSnapshot() != nil { break }
    try await Task.sleep(for: .milliseconds(25))
  }

  let file = root.appending(path: "loaded.md")
  try Data("# Loaded\n\nParagraph".utf8).write(to: file)
  await controller.openDocument(file, previewMarkdown: true)
  for _ in 0..<200 {
    if !controller.model.documentLoading,
      await controller.webHost.documentText() == "# Loaded\n\nParagraph"
    {
      break
    }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(!controller.model.documentLoading)
  #expect(controller.model.pendingDocumentSelectionID == nil)
  #expect(controller.documents.url == file)

  func previewVisibility() async -> String? {
    (try? await controller.webHost.webView.evaluateJavaScript(
      "getComputedStyle(document.querySelector('#doc .preview')).visibility"
    )) as? String
  }

  for _ in 0..<100 {
    if await previewVisibility() == "visible" { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(await previewVisibility() == "visible")
  let heading = try await controller.webHost.webView.evaluateJavaScript(
    "document.querySelector('#doc .preview h1')?.textContent"
  )
  #expect(heading as? String == "Loaded")

  controller.webHost.setDocumentPreviewPending(true)
  for _ in 0..<100 {
    if await previewVisibility() == "hidden" { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(await previewVisibility() == "hidden")

  let missing = root.appending(path: "missing.md")
  await controller.openDocument(missing, previewMarkdown: true)
  for _ in 0..<100 {
    if await previewVisibility() == "visible" { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(!controller.model.documentLoading)
  #expect(controller.model.pendingDocumentSelectionID == nil)
  #expect(await previewVisibility() == "visible")
  #expect(controller.documents.url == file)
}

@MainActor @Test func openDocumentWaitsForWebViewReadyAfterHiddenRelease() async throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }

  let suite = "devbar-open-after-release-\(UUID())"
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let webRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Web/dist")
  let controller = PanelController(
    theme: ThemeManager(defaults: defaults), webRoot: webRoot, defaults: defaults,
    startClipboardMonitoring: false,
    screenStateStore: ScreenStateStore(directory: root.appending(path: "state")))
  controller.model.autoImport = false
  controller.model.page = .doc
  controller.show(anchor: nil, activateApplication: false)
  defer { controller.dismiss() }

  let first = root.appending(path: "first.md")
  let second = root.appending(path: "second.md")
  try Data("# First\n\nOld body".utf8).write(to: first)
  try Data("# Second\n\nNew body".utf8).write(to: second)

  // First open also exercises cold-start WebView loading while page is .doc.
  await controller.openDocument(first, previewMarkdown: true)
  for _ in 0..<200 {
    if !controller.model.documentLoading,
      await controller.webHost.documentText() == "# First\n\nOld body"
    {
      break
    }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(controller.documents.url == first)

  // Simulate hiding the panel past the 60s idle release threshold.
  controller.dismiss()
  await controller.webHost.flushHiddenMemory()
  #expect(!controller.webHost.isReady)

  // Double-clicking a second markdown file rebuilds the WebView and opens immediately.
  controller.show(anchor: nil, activateApplication: false)
  #expect(!controller.webHost.isReady)
  await controller.openDocument(second, previewMarkdown: true)
  for _ in 0..<200 {
    if !controller.model.documentLoading,
      await controller.webHost.documentText() == "# Second\n\nNew body"
    {
      break
    }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(controller.documents.url == second)
  #expect(await controller.webHost.documentText() == "# Second\n\nNew body")
  let heading = try await controller.webHost.webView.evaluateJavaScript(
    "document.querySelector('#doc .preview h1')?.textContent"
  )
  #expect(heading as? String == "Second")
}

@MainActor @Test func latestMarkdownWinsAndMissedFrameCanRetry() async throws {
  _ = NSApplication.shared
  let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()
  let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let suite = "devbar.open.\(UUID())"
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let panel = PanelController(
    theme: ThemeManager(defaults: defaults), webRoot: root.appending(path: "Web/dist"),
    defaults: defaults, startClipboardMonitoring: false,
    screenStateStore: ScreenStateStore(inMemory: true))
  defer { panel.dismiss() }
  let host = panel.webHost
  var stages: [String] = []
  host.onTiming = { stage, _ in stages.append(stage) }
  let loaded = host.onDocumentLoaded
  host.onDocumentLoaded = nil
  panel.documentRenderTimeout = .milliseconds(300)
  for title in ["A", "B", "C"] {
    let file = dir.appending(path: "\(title).md")
    try Data("# \(title)".utf8).write(to: file)
    panel.openMarkdown(file, anchor: nil, activateApplication: false)
    #expect(panel.model.page == .doc)
    #expect(panel.model.documentLoading)
  }
  for _ in 0..<350 where !panel.model.documentLoadFailed {
    try await Task.sleep(for: .milliseconds(20))
  }
  try #require(panel.model.documentLoadFailed)
  #expect(await host.documentText() == "# C")
  host.onDocumentLoaded = loaded
  panel.documentRenderTimeout = .seconds(5)
  panel.model.retryDocumentLoad?()
  for _ in 0..<250 where panel.model.documentLoading {
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(!panel.model.documentLoadFailed && !panel.model.documentLoading)
  #expect(stages.contains("appReady"))
  #expect(stages.contains("documentImported"))
  #expect(stages.contains("documentFirstVisible"))
  #expect(await host.documentText() == "# C")
  let visible = try await host.webView.evaluateJavaScript(
    "!document.querySelector('#doc').hidden && document.querySelector('#doc h1')?.textContent==='C' && getComputedStyle(document.querySelector('#doc .preview')).visibility==='visible'"
  )
  #expect(visible as? Bool == true)
}
