import AppKit
import DevBarCore
import KeyboardShortcuts
import SwiftUI
import Testing

@testable import DevBar

@Suite(.serialized)
struct ClipboardCardTests {
  @Test @MainActor func clipboardCardClosesWhenFocusMovesToAnotherApplication() async {
    _ = NSApplication.shared
    var process: pid_t? = 1001
    let card = ClipboardCard(
      theme: ThemeManager(), focusedProcess: { process }, caretBounds: { _ in nil })
    card.show(
      index: 0, count: 2, title: "测试", subtitle: "", thumbnail: nil, swatch: nil,
      fileCount: 0, boundary: false, target: 1001)
    process = 1002
    await card.refreshLocation()
    #expect(!card.panel.isVisible)
    #expect(!card.temporaryKeys.isRegistered)
  }

  @Test @MainActor func clipboardCardFollowsChangedCaretWhileAlreadyVisible() async {
    _ = NSApplication.shared
    guard let screen = NSScreen.screens.first else { return }
    var bounds = CGRect(x: screen.frame.midX, y: 200, width: 1, height: 20)
    let card = ClipboardCard(
      theme: ThemeManager(), focusedProcess: { 1001 }, caretBounds: { _ in bounds })
    card.show(
      index: 0, count: 2, title: "测试", subtitle: "", thumbnail: nil, swatch: nil,
      fileCount: 0, boundary: false, target: 1001)
    await card.refreshLocation()
    let oldFrame = card.panel.frame
    bounds.origin.y += 160
    await card.refreshLocation()
    #expect(abs(card.panel.frame.minY - oldFrame.minY) > 100)
    card.dismiss()
    let closedFrame = card.panel.frame
    bounds.origin.y += 80
    await card.refreshLocation()
    #expect(card.panel.frame == closedFrame)
    #expect(!card.panel.isVisible)
  }

  @Test @MainActor func clipboardCardEnterConfirmsOnceAfterClosing() {
    _ = NSApplication.shared
    let card = ClipboardCard(theme: ThemeManager())
    var confirmations = 0
    card.onConfirm = {
      #expect(!card.panel.isVisible)
      #expect(!card.temporaryKeys.isRegistered)
      confirmations += 1
    }
    card.show(
      index: 0, count: 1, title: "测试", subtitle: "", thumbnail: nil, swatch: nil, fileCount: 0,
      boundary: false)
    card.temporaryKeys.onKey?(36)
    #expect(confirmations == 1)
  }

  @Test @MainActor func clipboardCardConfirmationNotifiesDismissAfterCallback() {
    _ = NSApplication.shared
    let card = ClipboardCard(theme: ThemeManager())
    var events: [String] = []
    card.onConfirm = { events.append("confirm") }
    card.onDismiss = { events.append("dismiss") }
    card.show(
      index: 0, count: 1, title: "测试", subtitle: "", thumbnail: nil, swatch: nil,
      fileCount: 0, boundary: false)

    card.temporaryKeys.onKey?(36)

    #expect(events == ["confirm", "dismiss"])
  }

  @Test @MainActor func clipboardCardAuthorizationNoticeReusesTheSamePosition() {
    _ = NSApplication.shared
    let card = ClipboardCard(theme: ThemeManager())
    card.show(
      index: 0, count: 1, title: "测试", subtitle: "", thumbnail: nil, swatch: nil,
      fileCount: 0, boundary: false)
    let oldCenter = NSPoint(x: card.panel.frame.midX, y: card.panel.frame.midY)

    card.showAuthorizationNotice(
      title: "已复制，可按 ⌘V 粘贴", subtitle: "授权辅助功能后可直接粘贴")

    #expect(card.panel.isVisible)
    #expect(card.isAuthorizationNoticeVisible)
    #expect(!card.temporaryKeys.isRegistered)
    #expect(abs(card.panel.frame.midX - oldCenter.x) < 0.5)
    #expect(abs(card.panel.frame.midY - oldCenter.y) < 0.5)
    card.dismiss()
  }

  @Test(arguments: [false, true])
  @MainActor func clipboardCardInterruptsFadeWhenUpdatingContent(showNotice: Bool) async throws {
    @MainActor final class DismissalClock {
      private var pauses: [(Duration, CheckedContinuation<Void, Never>)] = []
      private var stopped = false
      private var cancelledSleepCompleted = false

      func sleep(for duration: Duration) async throws {
        guard !stopped else { throw CancellationError() }
        await withCheckedContinuation { pauses.append((duration, $0)) }
        cancelledSleepCompleted = cancelledSleepCompleted || Task.isCancelled
      }

      func waitForPause(afterCancellation: Bool = false) async throws -> Duration {
        let deadline = ContinuousClock.now + .seconds(3)
        while (pauses.isEmpty || (afterCancellation && !cancelledSleepCompleted))
          && ContinuousClock.now < deadline
        {
          try await Task.sleep(for: .milliseconds(5))
        }
        try #require(!afterCancellation || cancelledSleepCompleted)
        return try #require(pauses.first?.0)
      }

      func advance() {
        pauses.removeFirst().1.resume()
      }

      func stop() {
        stopped = true
        let pending = pauses
        pauses.removeAll()
        for (_, continuation) in pending { continuation.resume() }
      }
    }

    _ = NSApplication.shared
    let clock = DismissalClock()
    let card = ClipboardCard(theme: ThemeManager(), dismissalSleep: clock.sleep(for:))
    defer {
      card.dismiss()
      clock.stop()
    }
    card.show(
      index: 0, count: 2, title: "第一条", subtitle: "", thumbnail: nil, swatch: nil,
      fileCount: 0, boundary: false)
    try #require(card.panel.isVisible)
    #expect(try await clock.waitForPause() == .seconds(2))
    clock.advance()
    #expect(try await clock.waitForPause() == .milliseconds(200))

    let deadline = ContinuousClock.now + .seconds(3)
    while card.panel.alphaValue == 1 && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(card.panel.isVisible)
    try #require(card.panel.alphaValue < 1)

    if showNotice {
      card.showAuthorizationNotice(title: "已复制", subtitle: "可按 ⌘V 粘贴")
    } else {
      card.show(
        index: 1, count: 2, title: "第二条", subtitle: "", thumbnail: nil, swatch: nil,
        fileCount: 0, boundary: false)
    }
    clock.advance()
    #expect(
      try await clock.waitForPause(afterCancellation: true)
        == (showNotice ? .milliseconds(2300) : .seconds(2)))
    #expect(card.panel.isVisible)
    #expect(card.panel.alphaValue == 1)
    #expect(card.temporaryKeys.isRegistered == !showNotice)
  }

  @Test @MainActor func clipboardCardKeepsItsFrameAndGlassAcrossContentChanges() throws {
    _ = NSApplication.shared
    let card = ClipboardCard(theme: ThemeManager())
    defer { card.dismiss() }
    card.show(
      index: 0, count: 2, title: "好", subtitle: "", thumbnail: nil, swatch: nil,
      fileCount: 0, boundary: false)
    let frame = card.panel.frame
    let container = try #require(card.panel.contentView)
    let glass = try #require(container.subviews.first { $0 is NSVisualEffectView })
    let images = container.subviews.compactMap { $0 as? NSImageView }
    let chrome = try #require(images.first)
    let previousChrome = chrome.image
    let content = try #require(images.last)
    let previousContent = content.image

    card.show(
      index: 1, count: 2, title: "1568 × 2060", subtitle: "303 KB",
      thumbnail: NSImage(size: NSSize(width: 40, height: 60)), swatch: nil,
      fileCount: 0, boundary: true, tag: "PNG")

    #expect(frame.size == NSSize(width: 300, height: 124))
    #expect(card.panel.frame == frame)
    #expect(card.panel.contentView === container)
    #expect(container.subviews.first { $0 is NSVisualEffectView } === glass)
    #expect(container.subviews.compactMap { $0 as? NSImageView }.last === content)
    #expect(content.image !== previousContent)
    #expect(chrome.image === previousChrome)

    card.showAuthorizationNotice(title: "已复制", subtitle: "可按 ⌘V 粘贴")
    #expect(card.panel.frame == frame)
    #expect(card.panel.contentView === container)
  }

  @Test @MainActor func floatingCardKeepsItsBodyClearOfTheCaretNearTheTopEdge() {
    let visible = NSRect(x: 0, y: 0, width: 800, height: 600)
    let caret = NSRect(x: 790, y: 572, width: 1, height: 16)
    let frame = ClipboardCard.caretFrame(
      caret: caret, size: DragCardImage.floatingFrame.size, visible: visible,
      headroom: DragCardImage.floatingHeadroom)
    #expect(visible.contains(frame))
    #expect(frame.maxY == 560)
    #expect(frame.height == 124)
  }

  @Test @MainActor func floatingCardDrawsThemedDogAboveTheThumbnail() throws {
    for scheme in [ColorScheme.light, .dark] {
      let image = DragCardImage.floatingChrome(scheme: scheme)
      let tiff = try #require(image.tiffRepresentation)
      let bitmap = try #require(NSBitmapImageRep(data: tiff))
      let scale = bitmap.pixelsWide / Int(image.size.width)

      for (x, y) in [(36, 9), (68, 24), (52, 35)] {
        let pixel = try #require(bitmap.colorAt(x: x * scale, y: y * scale))
        let color = try #require(pixel.usingColorSpace(.sRGB))
        #expect(color.alphaComponent > 0.9)
        if scheme == .light {
          #expect(color.redComponent < 0.3)
        } else {
          #expect(color.redComponent > 0.75)
        }
      }
      let belowPaw = try #require(bitmap.colorAt(x: 52 * scale, y: 42 * scale))
      #expect(belowPaw.alphaComponent == 0)
    }
  }

  @Test @MainActor func floatingCardCastsAnOutwardHaloOnlyInDarkMode() throws {
    func raster(_ scheme: ColorScheme) throws -> NSBitmapImageRep {
      let card = DragCardImage.floatingChrome(scheme: scheme)
      let tiff = try #require(card.tiffRepresentation)
      return try #require(NSBitmapImageRep(data: tiff))
    }

    let dark = try raster(.dark)
    let light = try raster(.light)
    let dx = dark.pixelsWide / 300
    let dy = dark.pixelsHigh / 124
    for (x, y) in [(8, 72), (292, 72), (150, 28), (150, 116)] {
      let darkPixel = try #require(dark.colorAt(x: x * dx, y: y * dy))
      let lightPixel = try #require(light.colorAt(x: x * dx, y: y * dy))
      #expect(darkPixel.alphaComponent > 0.02)
      #expect(lightPixel.alphaComponent == 0)
    }
    func peakAlpha(x: Range<Int>, y: Range<Int>) -> CGFloat {
      x.flatMap { u in
        y.compactMap { dark.colorAt(x: u * dx, y: $0 * dy)?.alphaComponent }
      }.max() ?? 0
    }

    let straightEdge = peakAlpha(x: 149..<151, y: 27..<33)
    for x in [9..<23, 277..<291] {
      for y in [29..<43, 101..<115] {
        #expect(peakAlpha(x: x, y: y) <= straightEdge + 0.06)
      }
    }
    let interior = try #require(dark.colorAt(x: 12 * dx, y: 72 * dy))
    #expect(interior.alphaComponent == 0)
  }

  @Test @MainActor func floatingTextWrapsAtWordsAndTruncatesOnThirdLine() {
    let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    let lines = DragCardImage.wrappedLines(
      "one two three four five extra fourth line", firstLineWidth: 52, lineWidth: 52,
      font: font)
    #expect(lines == ["one", "two", "three…"])
  }

  @Test @MainActor func floatingTextPreviewUsesAtMostTwoLines() {
    let font = NSFont.systemFont(ofSize: 12)
    let oneLine = DragCardImage.previewLines(
      "短文本", firstLineWidth: 120, secondLineWidth: 70, font: font)
    #expect(oneLine.first == "短文本")
    #expect(oneLine.second == nil)

    let twoLines = DragCardImage.previewLines(
      "这是一段需要换行的长文本", firstLineWidth: 72, secondLineWidth: 62, font: font)
    #expect(!twoLines.first.isEmpty)
    #expect(twoLines.second?.isEmpty == false)
    #expect(twoLines.second?.hasSuffix("…") == true)
  }

  @Test @MainActor func clipboardShortcutMigratesRetiredDefaultsButKeepsCustomBindings() {
    let expected = KeyboardShortcuts.Shortcut(.v, modifiers: [.command, .shift])
    #expect(ClipboardShortcutMigration.migrated(nil) == expected)
    #expect(ClipboardShortcutMigration.migrated(.init(.v, modifiers: [.control])) == expected)
    #expect(
      ClipboardShortcutMigration.migrated(.init(.v, modifiers: [.control, .shift])) == expected)
    let custom = KeyboardShortcuts.Shortcut(.b, modifiers: [.control, .option])
    #expect(ClipboardShortcutMigration.migrated(custom) == custom)
  }
  @Test @MainActor func clipboardCardAnchorsAbovePointerAndClampsVisibleScreen() {
    let screen = NSRect(x: 100, y: 100, width: 900, height: 700)
    let middle = ClipboardCard.frame(
      pointer: NSPoint(x: 550, y: 400), size: NSSize(width: 240, height: 76), visible: screen)
    #expect(middle.minX == 430)
    #expect(middle.minY + 10 == 436)
    let edge = ClipboardCard.frame(
      pointer: NSPoint(x: 998, y: 799), size: NSSize(width: 280, height: 76), visible: screen)
    #expect(screen.contains(edge))
  }
  @Test @MainActor func clipboardCardDismissesAndReleasesTemporaryKeysTogether() {
    _ = NSApplication.shared
    let card = ClipboardCard(theme: ThemeManager())
    var dismissed = 0
    card.onDismiss = { dismissed += 1 }
    card.show(
      index: 2, count: 10, title: "合成测试", subtitle: "4 字符", thumbnail: nil, swatch: nil,
      fileCount: 0,
      boundary: false)
    #expect(card.panel.isVisible)
    card.dismiss()
    #expect(!card.panel.isVisible)
    #expect(dismissed == 1)
    #expect(!card.temporaryKeys.isRegistered)
  }

  @Test @MainActor func clipboardCardEscapeHidesWithoutActivatingAndReleasesKeys() {
    _ = NSApplication.shared
    let card = ClipboardCard(theme: ThemeManager())
    card.show(
      index: 0, count: 2, title: "合成测试", subtitle: "文本", thumbnail: nil, swatch: nil,
      fileCount: 0, boundary: false)
    #expect(card.panel.isVisible)
    #expect(card.panel.contentView?.subviews.contains { $0 is NSVisualEffectView } == true)
    card.temporaryKeys.onKey?(53)
    #expect(!card.panel.isVisible)
    #expect(!card.temporaryKeys.isRegistered)
  }

  @Test @MainActor func clipboardCardCaretPlacementPrefersAboveAndFallsBelow() {
    let screen = NSRect(x: 0, y: 0, width: 800, height: 600)
    let size = NSSize(width: 240, height: 80)
    let middle = ClipboardCard.caretFrame(
      caret: NSRect(x: 400, y: 300, width: 1, height: 20), size: size, visible: screen)
    #expect(middle.minY >= 320)
    let top = ClipboardCard.caretFrame(
      caret: NSRect(x: 790, y: 570, width: 1, height: 20), size: size, visible: screen)
    #expect(top.maxY <= 570)
    #expect(screen.contains(top))
  }

  @Test @MainActor func clipboardCardFallbackCentersWhenPointerIsOutsideScreens() {
    let screen = NSRect(x: 0, y: 0, width: 800, height: 600)
    let frame = ClipboardCard.fallbackFrame(
      pointer: NSPoint(x: 5000, y: 5000), size: NSSize(width: 200, height: 80), visible: screen)
    #expect(frame.midX == screen.midX)
    #expect(frame.midY == screen.midY)
  }

  @Test @MainActor func clipboardCardPanelStaysVisibleAcrossInactiveFullScreenSpaces() {
    _ = NSApplication.shared
    let card = ClipboardCard(theme: ThemeManager())
    #expect(card.panel.level == .popUpMenu)
    #expect(!card.panel.hidesOnDeactivate)
    #expect(
      card.panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary, .transient]))
    #expect(!card.panel.collectionBehavior.contains(.stationary))
  }

  @Test @MainActor func clipboardCardKeepsItsPositionDuringBoundaryFeedback() async {
    _ = NSApplication.shared
    guard let screen = NSScreen.screens.first else { return }
    let bounds = CGRect(x: screen.frame.midX, y: 260, width: 1, height: 20)
    let card = ClipboardCard(
      theme: ThemeManager(), focusedProcess: { 1001 }, caretBounds: { _ in bounds })
    card.show(
      index: 0, count: 2, title: "短文本", subtitle: "3 字符", thumbnail: nil, swatch: nil,
      fileCount: 0, boundary: false, target: 1001)
    await card.refreshLocation()
    let lockedMinY = card.panel.frame.minY

    card.show(
      index: 1, count: 2, title: "第一行很长很长\n第二行也很长很长", subtitle: "16 字符",
      thumbnail: NSImage(size: NSSize(width: 60, height: 60)), swatch: nil,
      fileCount: 0, boundary: true, multilineContent: true, target: 1001)
    let originAfterBoundary = card.panel.frame.origin
    #expect(abs(card.panel.frame.minY - lockedMinY) < 0.5)
    try? await Task.sleep(for: .milliseconds(50))
    #expect(card.panel.frame.origin == originAfterBoundary)
    card.dismiss()
  }

  @Test @MainActor func clipboardCardPointerNearTopStaysInPlaceWhenContentChanges() {
    _ = NSApplication.shared
    guard let screen = NSScreen.screens.first else { return }
    let visible = screen.visibleFrame
    let nearTopPointer = NSPoint(x: visible.midX, y: visible.maxY - 12)
    let card = ClipboardCard(
      theme: ThemeManager(), focusedProcess: { 1001 }, caretBounds: { _ in nil },
      mouseLocation: { nearTopPointer })
    card.show(
      index: 0, count: 2, title: "短文本", subtitle: "3 字符", thumbnail: nil, swatch: nil,
      fileCount: 0, boundary: false)
    let initialFrame = card.panel.frame
    #expect(initialFrame.maxY <= nearTopPointer.y)
    #expect(visible.contains(initialFrame))

    card.show(
      index: 1, count: 2, title: "第一行很长很长\n第二行也很长很长", subtitle: "16 字符",
      thumbnail: NSImage(size: NSSize(width: 60, height: 60)), swatch: nil,
      fileCount: 0, boundary: false, multilineContent: true)
    #expect(card.panel.frame == initialFrame)
    card.dismiss()
  }

  @Test @MainActor
  func clipboardReloadPreservesSelectionMadeDuringAsyncReloadAndDirectPasteMatchesCard()
    async throws
  {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let fileURL = root.appending(path: "sample.txt")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("file".utf8).write(to: fileURL)

    let defaults = UserDefaults(suiteName: "devbar-reload-race-test-\(UUID())")!
    let controller = ClipboardController(
      theme: ThemeManager(defaults: defaults), directory: root.appending(path: "store"),
      startMonitoring: false, defaults: defaults)
    let textPayloads = [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.string.rawValue, data: Data("plain text".utf8))
    ]
    let filePayloads = [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        data: Data(fileURL.absoluteString.utf8))
    ]
    await controller.record(ClipboardCapture(payloads: textPayloads)!, source: nil)
    await controller.record(ClipboardCapture(payloads: filePayloads)!, source: nil)
    #expect(controller.items.count == 2)
    #expect(controller.items[0].kind == .files)
    #expect(controller.items[1].kind == .text)
    let expectedTextID = controller.items[1].id

    @MainActor final class ReloadGate {
      var suspended = false
      var waitSuspended: CheckedContinuation<Void, Never>?
      var releaseReload: CheckedContinuation<Void, Never>?

      func pauseReload() async {
        suspended = true
        waitSuspended?.resume()
        waitSuspended = nil
        await withCheckedContinuation { continuation in
          releaseReload = continuation
        }
      }

      func waitUntilSuspended() async {
        if suspended { return }
        await withCheckedContinuation { continuation in
          waitSuspended = continuation
        }
      }

      func resumeReload() {
        releaseReload?.resume()
        releaseReload = nil
      }
    }

    let gate = ReloadGate()
    controller.onReloadSuspended = { await gate.pauseReload() }

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let reloadTask = Task { await controller.reload() }
    await gate.waitUntilSuspended()
    controller.cycle(older: true, board: board)
    gate.resumeReload()
    await reloadTask.value
    controller.onReloadSuspended = nil

    #expect(controller.items[controller.currentIndex].id == expectedTextID)
    let pasteTarget = try #require(controller.directPasteItem(board: board))
    #expect(pasteTarget.id == expectedTextID)
    #expect(pasteTarget.kind == .text)
    #expect(
      pasteTarget.payloads.first.flatMap { String(data: $0.data, encoding: .utf8) } == "plain text")
    #expect(board.string(forType: .string) == "plain text")
    controller.card.dismiss()
  }

  @Test @MainActor
  func clipboardDirectPasteCancelsWhenPasteboardChangesOrCardItemInvalidates() async throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let defaults = UserDefaults(suiteName: "devbar-paste-guard-test-\(UUID())")!
    let controller = ClipboardController(
      theme: ThemeManager(defaults: defaults), directory: root, startMonitoring: false,
      defaults: defaults)
    for text in ["older text", "newer text"] {
      let payloads = [
        ClipboardPayload(
          type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))
      ]
      await controller.record(ClipboardCapture(payloads: payloads)!, source: nil)
    }

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }

    // 1. External pasteboard overwrite before Enter cancels direct paste instead of pasting B.
    controller.cycle(older: true, board: board)
    #expect(controller.card.panel.isVisible)
    #expect(controller.directPasteItem(board: board)?.id == controller.items[1].id)
    board.clearContents()
    board.setString("external overwrite", forType: .string)
    #expect(controller.directPasteItem(board: board) == nil)
    controller.card.dismiss()

    // 2. Deleting the displayed item dismisses the card and never falls back to another entry.
    controller.cycle(older: true, board: board)
    let displayedID = try #require(controller.displayedCardItem?.id)
    #expect(controller.card.panel.isVisible)
    await controller.remove(displayedID)
    #expect(!controller.card.panel.isVisible)
    #expect(controller.displayedCardItem == nil)
    #expect(controller.directPasteItem(board: board) == nil)

    // 3. New capture arriving while the card is visible dismisses the card and cancels paste.
    controller.cycle(older: true, board: board)
    #expect(controller.card.panel.isVisible)
    let externalPayloads = [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.string.rawValue, data: Data("brand new".utf8))
    ]
    await controller.record(ClipboardCapture(payloads: externalPayloads)!, source: nil)
    #expect(!controller.card.panel.isVisible)
    #expect(controller.displayedCardItem == nil)
    #expect(controller.directPasteItem(board: board) == nil)
  }

  @Test @MainActor func cycleShortcutReplacesVisiblePastePanelWithFloatingCard() async throws {
    struct EmptyPasteboardReader: PasteboardReading {
      func metadata() -> PasteboardMetadata {
        PasteboardMetadata(count: 0, types: [], access: .allow)
      }
      func read() -> [ClipboardPayload] { [] }
    }

    _ = NSApplication.shared
    let suite = "devbar.cycle-shortcut.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let controller = PanelController(
      theme: ThemeManager(defaults: defaults),
      defaults: defaults,
      clipboardDirectory: dir,
      clipboardReader: EmptyPasteboardReader(),
      startClipboardMonitoring: false)
    controller.model.autoImport = false
    let first = [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.string.rawValue, data: Data("first".utf8))
    ]
    let second = [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.string.rawValue, data: Data("second".utf8))
    ]
    await controller.clipboard.record(ClipboardCapture(payloads: first)!, source: nil)
    await controller.clipboard.record(ClipboardCapture(payloads: second)!, source: nil)
    await controller.clipboard.restoreVisualCaches()
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    controller.model.page = .clipboard
    controller.show(anchor: nil, activateApplication: false)
    defer {
      controller.clipboard.card.dismiss()
      controller.dismiss()
    }

    #expect(controller.panel.isVisible)
    ShortcutActions.handleCycleOlder(panel: controller, board: board)
    #expect(!controller.panel.isVisible)
    #expect(controller.clipboard.card.panel.isVisible)

    controller.clipboard.card.dismiss()
    controller.model.page = .json
    controller.show(anchor: nil, activateApplication: false)
    ShortcutActions.handleCycleOlder(panel: controller, board: board)
    #expect(controller.panel.isVisible)
    #expect(!controller.clipboard.card.panel.isVisible)

    controller.dismiss()
    await controller.clipboard.restoreVisualCaches()
    ShortcutActions.handleCycleOlder(panel: controller, board: board)
    #expect(controller.clipboard.card.panel.isVisible)
  }
}
