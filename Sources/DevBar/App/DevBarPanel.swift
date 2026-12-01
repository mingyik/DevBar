import AppKit

private struct PanelResizeDrag {
  let position: NSCursor.FrameResizePosition
  let startFrame: CGRect
  let startPointer: CGPoint

  func frame(at pointer: CGPoint, minimum: CGSize, maximum: CGSize) -> CGRect {
    let dx = pointer.x - startPointer.x
    let dy = pointer.y - startPointer.y
    var frame = startFrame
    switch position {
    case .left, .topLeft, .bottomLeft:
      frame.size.width = min(maximum.width, max(minimum.width, startFrame.width - dx))
      frame.origin.x = startFrame.maxX - frame.width
    case .right, .topRight, .bottomRight:
      frame.size.width = min(maximum.width, max(minimum.width, startFrame.width + dx))
    default: break
    }
    switch position {
    case .bottom, .bottomLeft, .bottomRight:
      frame.size.height = min(maximum.height, max(minimum.height, startFrame.height - dy))
      frame.origin.y = startFrame.maxY - frame.height
    case .top, .topLeft, .topRight:
      frame.size.height = min(maximum.height, max(minimum.height, startFrame.height + dy))
    default: break
    }
    return frame
  }
}

@MainActor
final class DevBarPanel: NSPanel {
  private var resizeDrag: PanelResizeDrag?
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
      guard let content = contentView as? PanelContentView else { return false }
      let point = content.convert(event.locationInWindow, from: nil)
      guard let region = content.resizeCursorRegions.first(where: { $0.rect.contains(point) })
      else { return false }
      resizeDrag = PanelResizeDrag(
        position: region.position, startFrame: frame,
        startPointer: convertPoint(toScreen: event.locationInWindow))
      return true
    case .leftMouseDragged:
      guard let drag = resizeDrag else { return false }
      if styleMask.contains(.resizable) {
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

/// Shares the resize hit regions between cursor updates and mouse events.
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
    updateResizeCursors()
  }

  func updateResizeCursors() {
    bottomRightResizeCorner.isHidden = window?.styleMask.contains(.resizable) != true
    window?.invalidateCursorRects(for: self)
  }

  var resizeCursorRegions: [(rect: CGRect, position: NSCursor.FrameResizePosition)] {
    guard window?.styleMask.contains(.resizable) == true else { return [] }
    let corner = min(DesignTokens.radiusLarge, bounds.width / 2, bounds.height / 2)
    let edge = min(8, corner)
    guard edge > 0 else { return [] }
    let inner = bounds.insetBy(dx: corner, dy: corner)
    let right = bounds.maxX - edge
    let top = bounds.maxY - edge
    let lowerRight = bottomRightResizeCorner.frame
    // Extend the diagonal regions along the adjacent edges while keeping
    // the interior of the corner available to the toolbar.
    return [
      (CGRect(x: bounds.minX, y: inner.minY, width: edge, height: inner.height), .left),
      (
        CGRect(x: right, y: lowerRight.maxY, width: edge, height: inner.maxY - lowerRight.maxY),
        .right
      ),
      (
        CGRect(x: inner.minX, y: bounds.minY, width: lowerRight.minX - inner.minX, height: edge),
        .bottom
      ),
      (CGRect(x: inner.minX, y: top, width: inner.width, height: edge), .top),
      (CGRect(x: bounds.minX, y: bounds.minY, width: corner, height: edge), .bottomLeft),
      (lowerRight, .bottomRight),
      (CGRect(x: bounds.minX, y: top, width: corner, height: edge), .topLeft),
      (CGRect(x: inner.maxX, y: top, width: corner, height: edge), .topRight),
      (
        CGRect(x: bounds.minX, y: bounds.minY + edge, width: edge, height: corner - edge),
        .bottomLeft
      ),
      (CGRect(x: bounds.minX, y: inner.maxY, width: edge, height: corner - edge), .topLeft),
      (CGRect(x: right, y: inner.maxY, width: edge, height: corner - edge), .topRight),
    ]
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    for (rect, position) in resizeCursorRegions where position != .bottomRight {
      addCursorRect(rect, cursor: .frameResize(position: position, directions: .all))
    }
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
