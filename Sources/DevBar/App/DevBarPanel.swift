import AppKit

@MainActor
final class DevBarPanel: NSPanel {
  var onDocumentMode: (() -> Bool)?
  var onDocumentSave: (() -> Bool)?
  var globalCycleOwnsShiftD: (() -> Bool)?
  var onCyclePage: ((Bool) -> Void)?
  var onClipboardKey: ((UInt16) -> Bool)?
  var onClosePanel: (() -> Void)?

  init() {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 560),
      styleMask: [.borderless, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    level = .normal
    isFloatingPanel = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    hasShadow = true
    isOpaque = false
    backgroundColor = .clear
    hidesOnDeactivate = false
    isMovableByWindowBackground = false
    animationBehavior = .none
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  @objc func _hasActiveAppearance() -> Bool { true }
  @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
  @objc func hasKeyAppearance() -> Bool { true }

  override func sendEvent(_ event: NSEvent) {
    // Scroll views can consume arrows before keyDown reaches the window.
    // Clipboard navigation owns unmodified arrows/return on that page only.
    let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
    if event.type == .keyDown, modifiers.isEmpty,
      [UInt16(125), 126, 36, 51].contains(event.keyCode), onClipboardKey?(event.keyCode) == true
    {
      return
    }
    super.sendEvent(event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if handle(event) {
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  override func keyDown(with event: NSEvent) {
    if handle(event) {
      return
    }
    super.keyDown(with: event)
  }

  private func handle(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
    if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "s" {
      return onDocumentSave?() ?? false
    }
    if flags == [.command, .shift],
      event.charactersIgnoringModifiers?.lowercased() == "p"
    {
      return onDocumentMode?() ?? false
    }
    if flags == [.command, .shift],
      event.charactersIgnoringModifiers?.lowercased() == "d"
    {
      // The registered global shortcut handles this key on key-up.
      if globalCycleOwnsShiftD?() != true {
        onCyclePage?(false)
      }
      return true
    }
    if flags == .command,
      event.charactersIgnoringModifiers?.lowercased() == "w"
    {
      // Agent apps have no Close menu item, so handle ⌘W while the panel is key.
      onClosePanel?()
      return true
    }
    if flags.isEmpty, onClipboardKey?(event.keyCode) == true { return true }
    guard flags == .command, let characters = event.charactersIgnoringModifiers?.lowercased() else {
      return false
    }
    // Menu-less agent apps have no Edit menu to dispatch these AppKit actions.
    // Leave select-all and history shortcuts to WKWebView / CodeMirror.
    let actions = ["v": "paste:", "c": "copy:", "x": "cut:"]
    if let action = actions[characters] {
      return firstResponder?.tryToPerform(NSSelectorFromString(action), with: self) ?? false
    }
    return false
  }
}

/// Supplies the resize cursors that the borderless frame does not provide.
@MainActor
final class PanelContentView: NSView {
  var resizeCursorRegions: [(rect: CGRect, position: NSCursor.FrameResizePosition)] {
    guard window?.styleMask.contains(.resizable) == true else { return [] }
    let edge = min(6, bounds.width / 2, bounds.height / 2)
    guard edge > 0 else { return [] }
    let inner = bounds.insetBy(dx: edge, dy: edge)
    return [
      (CGRect(x: bounds.minX, y: inner.minY, width: edge, height: inner.height), .left),
      (CGRect(x: inner.maxX, y: inner.minY, width: edge, height: inner.height), .right),
      (CGRect(x: inner.minX, y: bounds.minY, width: inner.width, height: edge), .bottom),
      (CGRect(x: inner.minX, y: inner.maxY, width: inner.width, height: edge), .top),
      (CGRect(x: bounds.minX, y: bounds.minY, width: edge, height: edge), .bottomLeft),
      (CGRect(x: inner.maxX, y: bounds.minY, width: edge, height: edge), .bottomRight),
      (CGRect(x: bounds.minX, y: inner.maxY, width: edge, height: edge), .topLeft),
      (CGRect(x: inner.maxX, y: inner.maxY, width: edge, height: edge), .topRight),
    ]
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    for (rect, position) in resizeCursorRegions {
      addCursorRect(rect, cursor: .frameResize(position: position, directions: .all))
    }
  }
}

/// Keeps Liquid Glass in its active appearance without stealing key focus from the main panel.
@MainActor
final class ClipboardPreviewPanel: NSPanel {
  init(contentRect: NSRect) {
    super.init(
      contentRect: contentRect,
      styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    level = .popUpMenu
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    backgroundColor = .clear
    isOpaque = false
    hasShadow = true
    hidesOnDeactivate = false
    ignoresMouseEvents = false
    animationBehavior = .none
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  @objc func _hasActiveAppearance() -> Bool { true }
  @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
  @objc func hasKeyAppearance() -> Bool { true }
}
