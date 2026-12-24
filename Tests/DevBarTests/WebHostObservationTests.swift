import AppKit
import Observation
import Synchronization
import Testing

@testable import DevBar

@MainActor @Test func webViewReplacementNotifiesObservation() async {
  _ = NSApplication.shared
  let theme = ThemeManager(defaults: UserDefaults(suiteName: "local.devbar.test.observation")!)
  let host = WebHost(theme: theme)
  let changed = Mutex(false)
  withObservationTracking {
    _ = host.webView
    _ = host.generation
  } onChange: {
    changed.withLock { $0 = true }
  }
  for _ in 0..<100 {
    if changed.withLock({ $0 }) { break }
    try? await Task.sleep(for: .milliseconds(20))
  }
  #expect(host.generation > 0)
  #expect(changed.withLock { $0 })
}

@MainActor @Test func openingFileDefersRestoredPreviewUntilOpenFails() async throws {
  _ = NSApplication.shared
  let store = ScreenStateStore(inMemory: true)
  await store.save(
    screen: "doc",
    json: ##"{"text":"# Draft","savedText":"old","display":"preview","fileName":"draft.md"}"##)
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  let host = WebHost(
    theme: ThemeManager(defaults: UserDefaults(suiteName: "devbar.open.\(UUID())")!),
    webRoot: root.appending(path: "Web/dist"), store: store)
  host.setPanelVisible(true)
  host.showScreen("doc")
  host.setDocumentPreviewPending(true)

  func waitFor(_ condition: String) async throws {
    for _ in 0..<200 {
      if (try? await host.webView.evaluateJavaScript(condition)) as? Bool == true {
        return
      }
      try await Task.sleep(for: .milliseconds(25))
    }
    Issue.record("Timed out waiting for preview state")
  }

  try await waitFor(
    "!document.querySelector('#doc').hidden && !!document.querySelector('#doc .document-preview-pending')"
  )
  let state = await host.documentSnapshot()
  #expect(state?["text"] as? String == "# Draft")
  #expect(state?["savedText"] as? String == "old")
  let rendered = try await host.webView.evaluateJavaScript("!!document.querySelector('#doc h1')")
  #expect(rendered as? Bool == false)

  host.setDocumentPreviewPending(false)
  try await waitFor("document.querySelector('#doc h1')?.textContent === 'Draft'")
}

@MainActor @Test func startupCoalescesScreensAndRestoresAfterTermination() async throws {
  _ = NSApplication.shared
  let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()
  let store = ScreenStateStore(inMemory: true)
  let host = WebHost(
    theme: ThemeManager(defaults: UserDefaults(suiteName: "devbar.lifecycle.\(UUID())")!),
    webRoot: root.appending(path: "Web/dist"), store: store)
  host.setPanelVisible(true)
  host.showScreen("json")
  host.hideScreen()
  host.syncAppearance(panelSize: "large")
  host.showScreen("doc")
  func checkScreen() async throws {
    try #require(await host.waitUntilReady())
    for _ in 0..<150 {
      if try await host.webView.evaluateJavaScript(
        "!document.querySelector('#doc').hidden && document.documentElement.dataset.size==='large'")
        as? Bool == true
      {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("Missing document after rebuild")
  }
  try await checkScreen()
  for page in ["qr", "json", "doc"] { #expect(await store.load(screen: page) == nil) }
  host.importFile(text: "# Draft", name: "draft.md", document: true)
  host.showScreen("qr")
  for _ in 0..<150 {
    if await store.load(screen: "doc") != nil { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(await store.load(screen: "doc")?.contains("Draft") == true)
  #expect(await store.load(screen: "json") == nil)
  host.showScreen("doc")
  host.webViewWebContentProcessDidTerminate(host.webView)
  try await checkScreen()
  _ = try await host.webView.evaluateJavaScript(
    """
    const receive = window.__devbar.receive;
    window.__devbar.receive = async raw => {
      if (JSON.parse(raw).type === "state.flush") {
        await new Promise(resolve => window.finishFlush = resolve);
      }
      return receive(raw);
    }; true
    """)
  let epoch = host.generation
  host.setPanelVisible(false)
  async let flush: Void = host.flushHiddenMemory()
  for _ in 0..<100 {
    if try await host.webView.evaluateJavaScript("!!window.finishFlush") as? Bool == true { break }
    try await Task.sleep(for: .milliseconds(5))
  }
  host.setPanelVisible(true)
  _ = try await host.webView.evaluateJavaScript("window.finishFlush()")
  await flush
  #expect(host.generation == epoch)
  try await checkScreen()
}
