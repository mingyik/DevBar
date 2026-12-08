import AppKit

private struct PanelResizeDrag {
  let startFrame: CGRect
  let startPointer: CGPoint

  func frame(at pointer: CGPoint, minimum: CGSize, maximum: CGSize) -> CGRect {
    let dx = pointer.x - startPointer.x
    let dy = pointer.y - startPointer.y
    let width = min(maximum.width, max(minimum.width, startFrame.width + dx))
    let height = min(maximum.height, max(minimum.height, startFrame.height - dy))
    return CGRect(x: startFrame.minX, y: startFrame.maxY - height, width: width, height: height)
  }
}

@MainActor
final class DevBarPanel: NSPanel {
  private var resizeDrag: PanelResizeDrag?
  var allowsCornerResize = false {
    didSet {
      (contentView as? PanelContentView)?.setResizeCornerEnabled(allowsCornerResize)
    }
  }
  var onDocumentMode: (() -> Bool)?
  var onDocumentSave: (() -> Bool)?
  var onDocumentNew: (() -> Bool)?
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
    if handleResizeEvent(event) { return }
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

  private func handleResizeEvent(_ event: NSEvent) -> Bool {
    switch event.type {
    case .leftMouseDown:
      resizeDrag = nil
      guard let content = contentView as? PanelContentView,
        let resizeCorner = content.resizeCornerRect
      else { return false }
      let point = content.convert(event.locationInWindow, from: nil)
      guard resizeCorner.contains(point) else { return false }
      resizeDrag = PanelResizeDrag(
        startFrame: frame,
        startPointer: convertPoint(toScreen: event.locationInWindow))
      return true
    case .leftMouseDragged:
      guard let drag = resizeDrag else { return false }
      if allowsCornerResize {
        let pointer = convertPoint(toScreen: event.locationInWindow)
        let resized = drag.frame(at: pointer, minimum: minSize, maximum: maxSize)
        if resized != frame { setFrame(resized, display: true) }
      }
      return true
    case .leftMouseUp:
      guard resizeDrag != nil else { return false }
      resizeDrag = nil
      return true
    default:
      return false
    }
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
    if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "n" {
      return onDocumentNew?() ?? false
    }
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

/// Hosts the single resize corner and shares its frame with mouse hit testing.
@MainActor
final class PanelContentView: NSView {
  private let bottomRightResizeCorner = PanelResizeCornerView()

  func installResizeCorner() {
    // The toolbar starts 22 points in from the panel's right and bottom edges.
    let size: CGFloat = 22
    bottomRightResizeCorner.frame = CGRect(
      x: bounds.maxX - size, y: bounds.minY, width: size, height: size)
    bottomRightResizeCorner.autoresizingMask = [.minXMargin, .maxYMargin]
    addSubview(bottomRightResizeCorner, positioned: .above, relativeTo: nil)
    setResizeCornerEnabled(false)
  }

  func setResizeCornerEnabled(_ enabled: Bool) {
    bottomRightResizeCorner.isHidden = !enabled
  }

  var resizeCornerRect: CGRect? {
    bottomRightResizeCorner.isHidden ? nil : bottomRightResizeCorner.frame
  }
}

/// Owns the corner cursor above the hosted content, including its WKWebView.
private final class PanelResizeCornerView: NSView {
  private var cursorTracking: NSTrackingArea?

  override var mouseDownCanMoveWindow: Bool { false }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let cursorTracking { removeTrackingArea(cursorTracking) }
    let area = NSTrackingArea(
      rect: .zero, options: [.cursorUpdate, .activeInActiveApp, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    cursorTracking = area
  }

  override func cursorUpdate(with event: NSEvent) {
    NSCursor.frameResize(position: .bottomRight, directions: .all).set()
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
