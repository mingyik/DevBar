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
