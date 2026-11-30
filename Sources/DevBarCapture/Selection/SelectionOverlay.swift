// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Adapted for DevBar.

import AppKit
import CoreImage

/// One selection overlay per display, optionally using a frozen frame.
@MainActor
public final class SelectionOverlay {
  private var panels: [NSPanel] = []
  private var scrollingMouseShields: [NSPanel] = []
  private weak var activeScrollingView: SelectionView?
  private var frozenFrames: [CGDirectDisplayID: CGImage] = [:]
  public private(set) var scrollingRequested = false
  public private(set) var saveRequested = false
  public var insetControl: ScrollingInsetControl?
  public var onVisibilityChange: ((Bool) -> Void)?
  private var renderedFrame: CGImage?
  private var preparing = false
  private var continuation: CheckedContinuation<CaptureRegion, any Error>?
  private var timeoutTask: Task<Void, Never>?

  private let appearanceName: NSAppearance.Name?
  private let iconColor: NSColor
  private let disabledIconColor: NSColor
  private let toolbarTintColor: NSColor
  private let toolbarBorderColor: NSColor
  public init(
    appearanceName: NSAppearance.Name? = nil,
    iconColor: NSColor = .labelColor, disabledIconColor: NSColor = .disabledControlTextColor,
    toolbarTintColor: NSColor = .clear, toolbarBorderColor: NSColor = .separatorColor
  ) {
    self.appearanceName = appearanceName
    self.iconColor = iconColor
    self.disabledIconColor = disabledIconColor
    self.toolbarTintColor = toolbarTintColor
    self.toolbarBorderColor = toolbarBorderColor
  }

  public func selectImage(timeout: Duration = .seconds(60)) async throws -> (CaptureRegion, CGImage)
  {
    guard continuation == nil, !preparing else { throw CaptureError.alreadyRunning }
    defer { frozenFrames.removeAll() }
    let region = try await select(timeout: timeout)
    guard let frame = renderedFrame ?? frozenFrames[region.displayID],
      let image = frame.cropping(to: region.pixelRect)
    else { throw CaptureError.noImage }
    return (region, image)
  }

  public func select(freeze: Bool = true, timeout: Duration = .seconds(60)) async throws
    -> CaptureRegion
  {
    guard continuation == nil, !preparing else { throw CaptureError.alreadyRunning }
    preparing = true
    defer { preparing = false }
    frozenFrames.removeAll()
    renderedFrame = nil
    scrollingRequested = false
    saveRequested = false
    // Freeze before showing any overlays; each image is captured at native pixels.
    if freeze {
      for screen in NSScreen.screens {
        guard
          let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
            as? NSNumber
        else { continue }
        let region = try CaptureRegion(
          displayID: number.uint32Value, globalRect: screen.frame,
          screenFrame: screen.frame, scale: screen.backingScaleFactor)
        guard let image = await ScreenshotCaptureEngine.captureDisplayRegion(region: region)
        else { throw CaptureError.noImage }
        frozenFrames[number.uint32Value] = image
      }
    }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { reply in
        continuation = reply
        if Task.isCancelled {
          finish(.failure(CaptureError.cancelled))
          return
        }
        var assignedKeyPanel = false
        for screen in NSScreen.screens {
          guard
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
              as? NSNumber
          else { continue }
          let panel = SelectionPanel(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
          panel.isReleasedWhenClosed = false
          panel.sharingType = .none
          if let appearanceName { panel.appearance = NSAppearance(named: appearanceName) }
          panel.level = .screenSaver
          panel.isOpaque = false
          panel.backgroundColor = .clear
          panel.collectionBehavior = [
            .canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary,
          ]
          let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
          view.iconColor = iconColor
          view.disabledIconColor = disabledIconColor
          view.toolbarTintColor = toolbarTintColor
          view.toolbarBorderColor = toolbarBorderColor
          view.frozenFrame = frozenFrames[number.uint32Value]
          view.scrollingRequested = !freeze
          view.screenFrame = screen.frame
          view.displayID = number.uint32Value
          view.scale = screen.backingScaleFactor
          view.onInteraction = { [weak self] in self?.timeoutTask?.cancel() }
          view.complete = { [weak self, weak view] result in
            let scrolling = view?.scrollingRequested ?? false
            self?.scrollingRequested = scrolling
            self?.saveRequested = view?.saveRequested ?? false
            self?.renderedFrame = scrolling ? nil : view?.exportFrame()
            self?.finish(result)
          }
          panel.onEscape = { [weak self] in
            self?.finish(.failure(CaptureError.cancelled))
          }
          panel.contentView = view
          panels.append(panel)
          panel.orderFrontRegardless()
          if screen.frame.contains(NSEvent.mouseLocation) {
            panel.makeKey()
            panel.makeFirstResponder(view)
            assignedKeyPanel = true
          }
        }
        guard !panels.isEmpty else {
          finish(.failure(CaptureError.displayUnavailable))
          return
        }
        if !assignedKeyPanel, let first = panels.first {
          first.makeKey()
          if let view = first.contentView { first.makeFirstResponder(view) }
        }
        onVisibilityChange?(true)
        timeoutTask = Task { [weak self] in
          do { try await Task.sleep(for: timeout) } catch { return }
          self?.finish(.failure(CaptureError.timedOut))
        }
      }
    } onCancel: {
      Task { @MainActor [weak self] in self?.finish(.failure(CaptureError.cancelled)) }
    }
  }

  private func finish(_ result: Result<CaptureRegion, any Error>) {
    guard let reply = continuation else { return }
    continuation = nil
    timeoutTask?.cancel()
    timeoutTask = nil
    if case .success(let region) = result, scrollingRequested {
      for panel in panels {
        guard let view = panel.contentView as? SelectionView else { continue }
        if view.displayID == region.displayID {
          view.beginScrollingProgress(region: region, initialInsets: insetControl?.current)
          activeScrollingView = view
          shieldOutsideScrollingRegion(view.selection, on: panel.frame)
        } else {
          view.beginScrollingProgress()
          shieldOutsideScrollingRegion(.zero, on: panel.frame)
        }
        panel.ignoresMouseEvents = true
        if panel.isKeyWindow { panel.resignKey() }
      }
    } else {
      dismissScrollingOverlay()
    }
    reply.resume(with: result)
  }

  public func setScrollingInsets(top: Int, bottom: Int, right: Int) {
    guard let view = activeScrollingView
    else {
      return
    }
    view.topInsetPixels = top
    view.bottomInsetPixels = bottom
    view.rightInsetPixels = right
    view.needsDisplay = true
  }

  private func shieldOutsideScrollingRegion(_ selection: CGRect, on screen: CGRect) {
    let cutout = selection.offsetBy(dx: screen.minX, dy: screen.minY).intersection(screen)
    let frames: [CGRect]
    if cutout.isEmpty {
      frames = [screen]
    } else {
      frames = [
        CGRect(
          x: screen.minX, y: screen.minY, width: screen.width, height: cutout.minY - screen.minY),
        CGRect(
          x: screen.minX, y: cutout.maxY, width: screen.width, height: screen.maxY - cutout.maxY),
        CGRect(
          x: screen.minX, y: cutout.minY, width: cutout.minX - screen.minX, height: cutout.height),
        CGRect(
          x: cutout.maxX, y: cutout.minY, width: screen.maxX - cutout.maxX, height: cutout.height),
      ]
    }
    for frame in frames where !frame.isEmpty {
      let shield = ScrollingShieldPanel(
        contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
      shield.isReleasedWhenClosed = false
      shield.sharingType = .none
      shield.level = .screenSaver
      shield.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
      shield.isOpaque = false
      shield.backgroundColor = .clear
      shield.hasShadow = false
      let view = ScrollingMouseShield()
      shield.contentView = view
      scrollingMouseShields.append(shield)
      shield.orderFrontRegardless()
    }
  }

  public func dismissScrollingOverlay() {
    if !panels.isEmpty { onVisibilityChange?(false) }
    for shield in scrollingMouseShields { shield.orderOut(nil) }
    scrollingMouseShields.removeAll()

    activeScrollingView = nil
    for panel in panels { panel.orderOut(nil) }
    panels.removeAll()
  }

}

@MainActor
final class SelectionPanel: NSPanel {
  var onEscape: (() -> Void)?

  override func sendEvent(_ event: NSEvent) {
    if isVisible, isKeyWindow, event.type == .keyDown {
      if event.keyCode == 53 {
        onEscape?()
        return
      }
      if let selectionView = contentView as? SelectionView,
        selectionView.handleDeleteKeyEvent(event)
      {
        return
      }
    }
    super.sendEvent(event)
  }

  override init(
    contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType,
    defer flag: Bool
  ) {
    super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
    animationBehavior = .none
    isMovable = false
    isMovableByWindowBackground = false
    hasShadow = false
  }
  required init?(coder: NSCoder) { nil }
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

@MainActor
private final class AnnotationTextView: NSTextView {
  var onMarkedTextChange: (() -> Void)?

  override func setMarkedText(
    _ string: Any, selectedRange: NSRange, replacementRange: NSRange
  ) {
    super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    onMarkedTextChange?()
  }
}

@MainActor
final class SelectionView: NSView, NSTextViewDelegate {
  var iconColor: NSColor = .labelColor
  var disabledIconColor: NSColor = .disabledControlTextColor
  var toolbarTintColor: NSColor = .clear
  var toolbarBorderColor: NSColor = .separatorColor
  var frozenFrame: CGImage?
  var screenFrame = CGRect.zero
  var displayID: CGDirectDisplayID = 0
  var scale: CGFloat = 1
  var complete: ((Result<CaptureRegion, any Error>) -> Void)?
  private var anchor: CGPoint?
  private(set) var selection = CGRect.zero
  private var hoveredWindowFrame: CGRect?
  private var selectedWindowOutline: CGRect?
  private var windowCandidate:
    (start: CGPoint, frame: CGRect, target: (frame: CGRect, id: CGWindowID))?
  var scrollingRequested = false
  var saveRequested = false
  var topInsetPixels = 0
  var bottomInsetPixels = 0
  var rightInsetPixels = 0
  var onInteraction: (() -> Void)?
  private var captureInProgress = false
  private var tool = "select"
  private struct ToolStyle {
    var color = NSColor.systemRed  // devbar:allow-color
    var width: CGFloat = 3
    var size: CGFloat = 18
  }
  private var styles: [String: ToolStyle] = [:]
  private var ink: NSColor {
    get { styles[tool, default: ToolStyle()].color }
    set { styles[tool, default: ToolStyle()].color = newValue }
  }
  private var stroke: CGFloat {
    get { styles[tool, default: ToolStyle()].width }
    set { styles[tool, default: ToolStyle()].width = newValue }
  }
  private var fontSize: CGFloat {
    get { styles[tool, default: ToolStyle()].size }
    set { styles[tool, default: ToolStyle()].size = newValue }
  }
  private var largeArrow = false
  private var editingArrow: (index: Int, start: Bool, fixed: CGPoint)?
  private var resizingMark: (index: Int, origin: CGRect, edge: ResizeEdge)?
  private var mosaicBrush = true
  private var optionsBar: NSVisualEffectView?
  struct Mark {
    var kind: String
    var path: NSBezierPath
    var color: NSColor
    var weight: CGFloat
    var arrowEndpoints: (start: CGPoint, end: CGPoint)?
  }
  private var marks: [Mark] = []
  private var draft: NSBezierPath?
  private var draftArrowEndpoints: (start: CGPoint, end: CGPoint)?
  private var draftTravelDistance: CGFloat = 0
  private var draftLastPoint: CGPoint?
  private var moveOrigin: CGRect?
  private var resizeHandle: CGPoint?
  private var toolbar: NSVisualEffectView?
  private struct TextAnnotation {
    var text: String
    var origin: CGPoint
    var wrapWidth: CGFloat
    var maxHeight: CGFloat
    var color: NSColor
    var fontSize: CGFloat
  }
  private enum AnnotationUndo {
    case addMark
    case addText
    case removeMark(Int, Mark)
    case removeText(Int, TextAnnotation)
  }

  private var mosaicFrame: CGImage?
  private var texts: [TextAnnotation] = []
  private var textEditor: NSTextView?
  private var textEditorCenter: CGPoint?
  private static let textPaddingX: CGFloat = 6
  private static let textPaddingY: CGFloat = 4
  private let centeredParagraph: NSParagraphStyle = {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    return paragraph
  }()
  private var undoActions: [AnnotationUndo] = []
  private var selectionStyleEditing = false
  private var selectedMark: Int?
  private var selectedText: Int?
  private var hoverTrackingArea: NSTrackingArea?
  private var draggingTextIndex: Int?
  private var draggingMarkIndex: Int?
  private var dragStartPoint: CGPoint?
  private var dragTextOrigin: CGPoint?
  private var dragMarkLastPoint: CGPoint?

  func exportFrame() -> CGImage? {
    guard let frozenFrame else { return nil }
    guard
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: frozenFrame.width,
        pixelsHigh: frozenFrame.height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(
      x: CGFloat(frozenFrame.width) / bounds.width, y: CGFloat(frozenFrame.height) / bounds.height)
    NSImage(cgImage: frozenFrame, size: bounds.size).draw(in: bounds)
    drawMarks()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.cgImage
  }

  private var drawingKind: String {
    if tool == "arrow" && largeArrow { return "arrowFilled" }
    if tool == "mosaic" && !mosaicBrush { return "mosaicRect" }
    return tool
  }

  private func drawMarks(clipped: Bool = true) {
    NSGraphicsContext.saveGraphicsState()
    if clipped { NSBezierPath(rect: selection).addClip() }
    NSColor.labelColor.setStroke()
    let displayed =
      marks
      + (draft.map {
        [
          Mark(
            kind: drawingKind, path: $0, color: ink, weight: stroke,
            arrowEndpoints: draftArrowEndpoints)
        ]
      } ?? [])
    for mark in displayed {
      mark.color.setStroke()
      if mark.kind.hasPrefix("mosaic"), let frozenFrame {
        if mosaicFrame == nil {
          let source = CIImage(cgImage: frozenFrame)
          let filtered = source.applyingFilter(
            "CIPixellate", parameters: [kCIInputScaleKey: 14 * scale])
          mosaicFrame = CIContext().createCGImage(filtered, from: source.extent)
        }
        if let mosaicFrame {
          NSGraphicsContext.saveGraphicsState()
          mark.path.addClip()
          NSImage(cgImage: mosaicFrame, size: bounds.size).draw(in: bounds)
          NSGraphicsContext.restoreGraphicsState()
        }
      } else {
        if mark.kind != "arrow" {
          mark.path.lineWidth = mark.weight
        }
        if mark.kind == "arrowFilled" {
          mark.color.setFill()
          mark.path.fill()
        } else {
          if mark.kind == "pen" || mark.kind == "arrow" {
            mark.path.lineCapStyle = .round
            mark.path.lineJoinStyle = .round
          }
          mark.path.stroke()
        }
      }
    }
    for item in texts {
      let rect = textRect(
        text: item.text, origin: item.origin, wrapWidth: item.wrapWidth,
        maxHeight: item.maxHeight, fontSize: item.fontSize)
      let drawRect = CGRect(x: rect.minX, y: rect.minY, width: item.wrapWidth, height: rect.height)
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(rect: drawRect).addClip()
      (item.text as NSString).draw(
        with: drawRect,
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: [
          .font: NSFont.systemFont(ofSize: item.fontSize), .foregroundColor: item.color,
          .paragraphStyle: centeredParagraph,
        ])
      NSGraphicsContext.restoreGraphicsState()
    }
    NSGraphicsContext.restoreGraphicsState()
  }

  private func drawObjectSelection() {
    var points: [CGPoint] = []
    var box: CGRect?
    if let draft, isResizableBoxKind(drawingKind) {
      points = objectHandles(draft.bounds)
    } else if let index = selectedMark, marks.indices.contains(index) {
      let mark = marks[index]
      if let endpoints = mark.arrowEndpoints {
        points = [endpoints.start, endpoints.end]
      } else if isResizableBoxKind(mark.kind) {
        points = objectHandles(mark.path.bounds)
      } else {
        box = mark.path.bounds.insetBy(dx: -5, dy: -5)
      }
    } else if let index = selectedText, texts.indices.contains(index) {
      box = textBounds(index).insetBy(dx: -6, dy: -4)
    }
    NSColor.systemBlue.setStroke()  // devbar:allow-color
    if let box {
      let path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
      path.lineWidth = 2
      path.stroke()
    }
    for point in points {
      let dot = NSBezierPath(
        ovalIn: NSRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7))
      NSColor.systemBlue.setFill()  // devbar:allow-color
      dot.fill()
      NSColor.white.setStroke()  // devbar:allow-color
      dot.lineWidth = 1
      dot.stroke()
    }
  }

  static func arrowPath(
    start: CGPoint, end: CGPoint, width: CGFloat, large: Bool,
    headFraction: CGFloat? = nil
  ) -> NSBezierPath {
    let path = NSBezierPath()
    let length = hypot(end.x - start.x, end.y - start.y)
    guard length > 0.001 else { return path }
    let ux = (end.x - start.x) / length
    let uy = (end.y - start.y) / length
    let nx = -uy
    let ny = ux
    if large {
      let maxHeadLength = min(88, (16 + width * 5.5) * 1.45)
      let headLength = min(length * (headFraction ?? (0.11 + width * 0.01)), maxHeadLength)
      let headBase = CGPoint(x: end.x - headLength * ux, y: end.y - headLength * uy)
      let shoulderSweep = headLength * 0.15
      let neck = CGPoint(x: headBase.x + shoulderSweep * ux, y: headBase.y + shoulderSweep * uy)
      let headHalf = headLength * 0.40
      let neckHalf = headLength * 0.18
      let tailHalf = neckHalf * 0.20
      path.move(to: CGPoint(x: start.x + tailHalf * nx, y: start.y + tailHalf * ny))
      path.line(to: CGPoint(x: neck.x + neckHalf * nx, y: neck.y + neckHalf * ny))
      path.line(to: CGPoint(x: headBase.x + headHalf * nx, y: headBase.y + headHalf * ny))
      path.line(to: end)
      path.line(to: CGPoint(x: headBase.x - headHalf * nx, y: headBase.y - headHalf * ny))
      path.line(to: CGPoint(x: neck.x - neckHalf * nx, y: neck.y - neckHalf * ny))
      path.line(to: CGPoint(x: start.x - tailHalf * nx, y: start.y - tailHalf * ny))
      path.close()
    } else {
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      let angle = atan2(end.y - start.y, end.x - start.x)
      let head = min(length * (headFraction ?? (0.16 + width * 0.01)), max(12, width * 3))
      path.lineWidth = min(width, head / 4)
      let left = CGPoint(x: end.x - head * cos(angle - 0.5), y: end.y - head * sin(angle - 0.5))
      let right = CGPoint(x: end.x - head * cos(angle + 0.5), y: end.y - head * sin(angle + 0.5))
      path.move(to: start)
      path.line(to: end)
      path.move(to: left)
      path.line(to: end)
      path.line(to: right)
    }
    return path
  }

  private func objectHandles(_ rect: CGRect) -> [CGPoint] {
    [
      CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY),
      CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
      CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY),
      CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY),
    ]
  }

  private func isResizableBoxKind(_ kind: String) -> Bool {
    kind == "rect" || kind == "ellipse" || kind == "mosaicRect"
  }

  private func markResizeEdge(for rect: CGRect, at point: CGPoint) -> ResizeEdge? {
    let edges: [ResizeEdge] = [
      ResizeEdge(left: true, right: false, bottom: true, top: false),
      ResizeEdge(left: false, right: false, bottom: true, top: false),
      ResizeEdge(left: false, right: true, bottom: true, top: false),
      ResizeEdge(left: false, right: true, bottom: false, top: false),
      ResizeEdge(left: false, right: true, bottom: false, top: true),
      ResizeEdge(left: false, right: false, bottom: false, top: true),
      ResizeEdge(left: true, right: false, bottom: false, top: true),
      ResizeEdge(left: true, right: false, bottom: false, top: false),
    ]
    for (handle, edge) in zip(objectHandles(rect), edges) {
      if hypot(point.x - handle.x, point.y - handle.y) < 9 {
        return edge
      }
    }
    return nil
  }

  private func isArrowHandleHovered(for mark: Mark, at point: CGPoint) -> Bool {
    guard let endpoints = mark.arrowEndpoints else { return false }
    return hypot(point.x - endpoints.start.x, point.y - endpoints.start.y) < 9
      || hypot(point.x - endpoints.end.x, point.y - endpoints.end.y) < 9
  }

  private func textRect(
    text: String, origin: CGPoint, wrapWidth: CGFloat, maxHeight: CGFloat, fontSize: CGFloat
  ) -> CGRect {
    let bounding = (text as NSString).boundingRect(
      with: CGSize(width: max(1, wrapWidth), height: max(1, maxHeight)),
      options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: [.font: NSFont.systemFont(ofSize: fontSize)])
    return CGRect(
      x: origin.x, y: origin.y,
      width: wrapWidth,
      height: min(maxHeight, ceil(bounding.height)))
  }

  private func textBounds(_ index: Int) -> CGRect {
    let item = texts[index]
    return textRect(
      text: item.text, origin: item.origin, wrapWidth: item.wrapWidth,
      maxHeight: item.maxHeight, fontSize: item.fontSize)
  }

  #if DEBUG
    var markBoundsForTesting: [CGRect] { marks.map(\.path.bounds) }
    var markKindsForTesting: [String] { marks.map(\.kind) }
    var arrowEndpointsForTesting: [(start: CGPoint, end: CGPoint)?] { marks.map(\.arrowEndpoints) }
    var selectedMarkIndexForTesting: Int? { selectedMark }
    var selectedTextIndexForTesting: Int? { selectedText }
    func hitMarkForTesting(at point: CGPoint) -> Int? { hitMark(at: point) }
    var textBoundsForTesting: [CGRect] { texts.indices.map { textBounds($0) } }
  #endif

  private func makeToolbar(cornerRadius: CGFloat) -> NSVisualEffectView {
    let bar = NSVisualEffectView()
    bar.material = .hudWindow
    bar.blendingMode = .withinWindow
    bar.state = .active
    bar.wantsLayer = true
    bar.layer?.cornerRadius = cornerRadius
    bar.layer?.masksToBounds = true
    bar.layer?.borderWidth = 1
    bar.layer?.borderColor = toolbarBorderColor.cgColor
    let tint = CaptureToolbarTintView(frame: bar.bounds)
    tint.autoresizingMask = [.width, .height]
    tint.wantsLayer = true
    tint.layer?.backgroundColor = toolbarTintColor.cgColor
    bar.addSubview(tint)
    return bar
  }

  private func showToolbar() {
    toolbar?.removeFromSuperview()
    optionsBar?.removeFromSuperview()
    let bar = makeToolbar(cornerRadius: 10)
    var tools = [
      ("rectangle", "rect"), ("circle", "ellipse"),
      ("arrow.up.right", "arrow"), ("pencil", "pen"), ("textformat", "text"),
      ("square.on.square", "mosaic"), ("arrow.uturn.backward", "undo"),
      ("rectangle.stack", "scroll"), ("arrow.down.to.line", "save"), ("xmark", "cancel"),
    ]
    if frozenFrame == nil {
      tools = [
        ("xmark", "cancel"), ("checkmark", "confirm"),
      ]
    }
    let breaks: Set<Int> = frozenFrame == nil ? [] : [6, 8]
    let width = CGFloat(tools.count * 44 + 24 + breaks.count * 12)
    let x = min(max(selection.maxX - width, 8), bounds.maxX - width - 8)
    let y = selection.minY > 54 ? selection.minY - 50 : min(selection.maxY + 10, bounds.maxY - 44)
    bar.frame = NSRect(x: x, y: y, width: width, height: 40)
    var offset: CGFloat = 12
    for (index, entry) in tools.enumerated() {
      if breaks.contains(index) {
        let separator = NSBox(frame: NSRect(x: offset + 5, y: 10, width: 1, height: 20))
        separator.boxType = .separator
        bar.addSubview(separator)
        offset += 12
      }
      let button = CaptureToolbarButton(
        image: toolbarImage(symbol: entry.0, tool: entry.1), target: self,
        action: #selector(toolClicked(_:)))
      button.refusesFirstResponder = true
      button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
      let action = ["save", "cancel", "confirm", "undo", "scroll"].contains(entry.1)
      let selected = !action && entry.1 == tool
      button.toolSelected = selected
      button.highlightColor = iconColor
      button.isEnabled = entry.1 != "undo" || !undoActions.isEmpty
      if !button.isEnabled {
        button.contentTintColor = disabledIconColor
      } else if selected {
        button.contentTintColor = .systemBlue
      }  // devbar:allow-color
      else {
        button.contentTintColor = iconColor
      }
      button.wantsLayer = true
      button.layer?.cornerRadius = 7
      button.layer?.backgroundColor =
        selected ? iconColor.withAlphaComponent(0.12).cgColor : nil
      button.setAccessibilityValue(selected ? "1" : "0")
      button.identifier = NSUserInterfaceItemIdentifier(entry.1)
      button.isBordered = false
      button.frame = NSRect(x: offset, y: 5, width: 42, height: 30)
      offset += 44
      bar.addSubview(button)
    }
    addSubview(bar)
    toolbar = bar
    showOptions(below: bar.frame)
    restoreResponder()
  }

  private func restoreResponder() {
    guard let window else { return }
    let target: NSResponder = textEditor ?? self
    if window.firstResponder !== target {
      window.makeFirstResponder(target)
    }
  }

  private func toolbarImage(symbol: String, tool: String) -> NSImage {
    if [
      "rect", "ellipse", "text", "arrow", "pen", "mosaic", "undo", "scroll", "save",
      "cancel", "confirm",
    ].contains(tool) {
      let path = NSBezierPath()
      path.lineWidth = 1.35
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      switch tool {
      case "rect":
        path.append(
          NSBezierPath(
            roundedRect: CGRect(x: 2, y: 3, width: 14, height: 12), xRadius: 1.5, yRadius: 1.5))
      case "ellipse":
        path.appendOval(in: CGRect(x: 2, y: 2, width: 14, height: 14))
      case "mosaic":
        path.append(
          NSBezierPath(
            roundedRect: CGRect(x: 2, y: 6, width: 10, height: 10), xRadius: 1.5, yRadius: 1.5))
        path.append(
          NSBezierPath(
            roundedRect: CGRect(x: 6, y: 2, width: 10, height: 10), xRadius: 1.5, yRadius: 1.5))
      case "undo":
        path.move(to: CGPoint(x: 3, y: 11))
        path.line(to: CGPoint(x: 11, y: 11))
        path.curve(
          to: CGPoint(x: 11, y: 3), controlPoint1: CGPoint(x: 18, y: 11),
          controlPoint2: CGPoint(x: 18, y: 3))
        path.line(to: CGPoint(x: 7, y: 3))
        path.move(to: CGPoint(x: 7, y: 15))
        path.line(to: CGPoint(x: 3, y: 11))
        path.line(to: CGPoint(x: 7, y: 7))
      case "scroll":
        path.append(
          NSBezierPath(
            roundedRect: CGRect(x: 2, y: 2, width: 14, height: 10), xRadius: 1.5, yRadius: 1.5))
        path.move(to: CGPoint(x: 3, y: 14))
        path.line(to: CGPoint(x: 15, y: 14))
        path.move(to: CGPoint(x: 5, y: 16))
        path.line(to: CGPoint(x: 13, y: 16))
      case "save":
        path.move(to: CGPoint(x: 9, y: 16))
        path.line(to: CGPoint(x: 9, y: 5))
        path.move(to: CGPoint(x: 4.5, y: 9.5))
        path.line(to: CGPoint(x: 9, y: 5))
        path.line(to: CGPoint(x: 13.5, y: 9.5))
        path.move(to: CGPoint(x: 2, y: 6))
        path.line(to: CGPoint(x: 2, y: 2))
        path.line(to: CGPoint(x: 16, y: 2))
        path.line(to: CGPoint(x: 16, y: 6))
      case "cancel":
        path.move(to: CGPoint(x: 3, y: 3))
        path.line(to: CGPoint(x: 15, y: 15))
        path.move(to: CGPoint(x: 3, y: 15))
        path.line(to: CGPoint(x: 15, y: 3))
      case "confirm":
        path.move(to: CGPoint(x: 2, y: 9))
        path.line(to: CGPoint(x: 7, y: 4))
        path.line(to: CGPoint(x: 16, y: 15))
      case "arrow":
        path.move(to: CGPoint(x: 3, y: 3))
        path.line(to: CGPoint(x: 15, y: 15))
        path.move(to: CGPoint(x: 5, y: 15))
        path.line(to: CGPoint(x: 15, y: 15))
        path.line(to: CGPoint(x: 15, y: 5))
      case "pen":
        path.move(to: CGPoint(x: 3, y: 3))
        path.line(to: CGPoint(x: 4, y: 7))
        path.line(to: CGPoint(x: 13, y: 16))
        path.line(to: CGPoint(x: 16, y: 13))
        path.line(to: CGPoint(x: 7, y: 4))
        path.close()
        path.move(to: CGPoint(x: 11, y: 14))
        path.line(to: CGPoint(x: 14, y: 11))
        path.move(to: CGPoint(x: 3, y: 1))
        path.line(to: CGPoint(x: 15, y: 1))
      default:
        path.move(to: CGPoint(x: 3, y: 15))
        path.line(to: CGPoint(x: 15, y: 15))
        path.move(to: CGPoint(x: 9, y: 15))
        path.line(to: CGPoint(x: 9, y: 3))
        path.move(to: CGPoint(x: 6, y: 3))
        path.line(to: CGPoint(x: 12, y: 3))
      }
      let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        NSColor.labelColor.setStroke()
        path.stroke()
        return true
      }
      image.isTemplate = true
      image.cacheMode = .never
      return image
    }
    let symbolImage =
      NSImage(systemSymbolName: symbol, accessibilityDescription: tool)
      ?? NSImage(size: NSSize(width: 18, height: 18))
    return normalizedToolbarImage(
      symbolImage.withSymbolConfiguration(
        NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)) ?? symbolImage)
  }

  private func normalizedToolbarImage(_ source: NSImage) -> NSImage {
    guard source.size.width > 0, source.size.height > 0 else {
      return NSImage(size: NSSize(width: 18, height: 18))
    }
    let scale = min(18 / source.size.width, 18 / source.size.height)
    let size = NSSize(width: source.size.width * scale, height: source.size.height * scale)
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      source.draw(
        in: NSRect(
          x: (18 - size.width) / 2, y: (18 - size.height) / 2,
          width: size.width, height: size.height))
      return true
    }
    image.isTemplate = true
    image.cacheMode = .never
    return image
  }

  private var palette: [NSColor] {
    [
      .systemRed, .systemYellow, .systemBlue, .systemGreen,  // devbar:allow-color
      .black, .gray, .white,  // devbar:allow-color
    ]
  }

  private func showOptions(below frame: CGRect) {
    guard frozenFrame != nil,
      ["rect", "ellipse", "arrow", "pen", "text", "mosaic"].contains(tool)
    else { return }
    let bar = makeToolbar(cornerRadius: 9)
    let offset: CGFloat = tool == "arrow" || tool == "mosaic" ? 100 : 0
    let width: CGFloat = (tool == "mosaic" ? 180 : 430) + offset
    let y = frame.minY >= 56 ? frame.minY - 54 : min(frame.maxY + 6, bounds.maxY - 48)
    bar.frame = CGRect(
      x: min(max(frame.minX, 8), bounds.maxX - width - 8), y: y, width: width, height: 46)
    let slider = NSSlider(
      value: Double(tool == "text" ? fontSize : stroke), minValue: tool == "text" ? 10 : 1,
      maxValue: tool == "text" ? 48 : 12, target: self, action: #selector(styleChanged(_:)))
    slider.refusesFirstResponder = true
    if offset > 0 {
      for index in 0..<2 {
        let title = tool == "arrow" ? (index == 0 ? "大头" : "普通") : (index == 0 ? "涂抹" : "框选")
        let button = CaptureToolbarButton(
          image: modeImage(index: index), target: self, action: #selector(modeChanged(_:)))
        button.refusesFirstResponder = true
        button.toolTip = title
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        button.tag = index
        button.isBordered = false
        button.wantsLayer = true
        let active = tool == "arrow" ? (largeArrow == (index == 0)) : (mosaicBrush == (index == 0))
        button.toolSelected = active
        button.highlightColor = iconColor
        button.contentTintColor = active ? .systemBlue : iconColor  // devbar:allow-color
        button.layer?.cornerRadius = 5
        button.layer?.backgroundColor =
          active ? iconColor.withAlphaComponent(0.12).cgColor : nil
        button.frame = CGRect(x: 6 + index * 46, y: 7, width: 44, height: 32)
        bar.addSubview(button)
      }
    }
    slider.frame = CGRect(x: 12 + offset, y: 10, width: 140, height: 26)
    bar.addSubview(slider)
    if tool != "mosaic" {
      for (index, color) in palette.enumerated() {
        let button = NSButton(
          title: color == ink ? "✓" : "", target: self, action: #selector(colorChanged(_:)))
        button.refusesFirstResponder = true
        button.tag = index
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 4
        button.layer?.backgroundColor = color.cgColor
        button.contentTintColor = index == 1 || index == 6 ? .black : .white  // devbar:allow-color
        button.frame = CGRect(x: 165 + index * 36 + Int(offset), y: 9, width: 28, height: 28)
        bar.addSubview(button)
      }
    }
    addSubview(bar)
    optionsBar = bar
  }

  private func modeImage(index: Int) -> NSImage {
    if tool == "mosaic", index == 0 {
      return toolbarImage(symbol: "hand.point.up.left", tool: "mosaicBrush")
    }
    let isArrow = tool == "arrow"
    let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { _ in
      NSColor.labelColor.setFill()
      NSColor.labelColor.setStroke()
      if isArrow {
        let path = Self.arrowPath(
          start: CGPoint(x: 3, y: 3), end: CGPoint(x: 21, y: 21), width: 2, large: index == 0,
          headFraction: index == 0 ? 0.56 : 0.6)
        if index == 0 {
          path.fill()
        } else {
          path.lineWidth = 1.5
          path.stroke()
        }
      } else {
        let rect = CGRect(x: 4, y: 4, width: 16, height: 16)
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 1.5
        path.stroke()
        for point in [
          CGPoint(x: 4, y: 4), CGPoint(x: 20, y: 4), CGPoint(x: 4, y: 20), CGPoint(x: 20, y: 20),
        ] {
          NSBezierPath(ovalIn: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4)).fill()
        }
      }
      return true
    }
    image.isTemplate = true
    image.cacheMode = .never
    return normalizedToolbarImage(image)
  }

  @objc private func modeChanged(_ sender: NSButton) {
    if tool == "arrow" {
      largeArrow = sender.tag == 0
      if selectionStyleEditing, let index = selectedMark, marks.indices.contains(index),
        marks[index].kind.hasPrefix("arrow")
      {
        marks[index].kind = largeArrow ? "arrowFilled" : "arrow"
        applyStyle()
      }
    } else {
      mosaicBrush = sender.tag == 0
    }
    showToolbar()
  }

  @objc private func styleChanged(_ slider: NSSlider) {
    if tool == "text" {
      fontSize = CGFloat(slider.doubleValue)
    } else {
      stroke = CGFloat(slider.doubleValue)
    }
    applyStyle()
    restoreResponder()
  }
  @objc private func colorChanged(_ button: NSButton) {
    ink = palette[button.tag]
    applyStyle()
    showToolbar()
  }
  private func applyStyle() {
    if let editor = textEditor {
      editor.font = .systemFont(ofSize: fontSize)
      editor.textColor = ink
      layoutTextEditor(editor)
    }
    if selectionStyleEditing, let index = selectedText, texts.indices.contains(index),
      tool == "text"
    {
      texts[index].color = ink
      texts[index].fontSize = fontSize
      texts[index].wrapWidth = min(
        selection.maxX - texts[index].origin.x,
        max(
          texts[index].wrapWidth,
          ceil(
            (texts[index].text as NSString).size(
              withAttributes: [.font: NSFont.systemFont(ofSize: fontSize)]).width) + 12))
      texts[index].maxHeight = selection.maxY - texts[index].origin.y
    }
    if selectionStyleEditing, let index = selectedMark, marks.indices.contains(index) {
      marks[index].color = ink
      marks[index].weight = stroke
      if let endpoints = marks[index].arrowEndpoints {
        marks[index].path = Self.arrowPath(
          start: endpoints.start, end: endpoints.end, width: stroke,
          large: marks[index].kind == "arrowFilled")
      }
    }
    needsDisplay = true
  }

  private func startTextEditor(at point: CGPoint) {
    let editor = AnnotationTextView(frame: .zero)
    editor.onMarkedTextChange = { [weak self, weak editor] in
      guard let self, let editor else { return }
      self.layoutTextEditor(editor)
    }
    editor.delegate = self
    editor.isRichText = false
    editor.drawsBackground = false
    editor.isHorizontallyResizable = false
    editor.isVerticallyResizable = false
    editor.textContainer?.widthTracksTextView = true
    editor.textContainer?.lineFragmentPadding = 0
    editor.font = .systemFont(ofSize: fontSize)
    editor.textColor = ink
    editor.alignment = .center
    editor.defaultParagraphStyle = centeredParagraph
    editor.wantsLayer = true
    editor.layer?.cornerRadius = 4
    editor.layer?.borderWidth = 2
    editor.layer?.masksToBounds = true
    editor.layer?.borderColor = NSColor.systemBlue.cgColor  // devbar:allow-color
    textEditor = editor
    textEditorCenter = point
    layoutTextEditor(editor)
    addSubview(editor)
    window?.makeFirstResponder(editor)
  }

  private func layoutTextEditor(_ editor: NSTextView) {
    guard let center = textEditorCenter, !selection.isEmpty else { return }
    let font = editor.font ?? .systemFont(ofSize: fontSize)
    let content = editor.string as NSString
    let paddingX = Self.textPaddingX
    let paddingY = Self.textPaddingY
    let minWidth = min(selection.width, max(120, ceil(font.pointSize * 8)))
    let contentWidth = ceil(content.size(withAttributes: [.font: font]).width)
    let desiredWidth = min(selection.width, max(minWidth, contentWidth + paddingX * 2))
    let width = editor.hasMarkedText() ? max(editor.frame.width, desiredWidth) : desiredWidth
    let lineHeight = ceil(font.ascender - font.descender + font.leading)
    let bounding = ((editor.string.isEmpty ? " " : editor.string) as NSString).boundingRect(
      with: CGSize(width: max(1, width - paddingX * 2), height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: [.font: font, .paragraphStyle: centeredParagraph])
    let textHeight = max(lineHeight, ceil(bounding.height))
    let height =
      editor.hasMarkedText() && editor.frame.height > 0
      ? editor.frame.height : min(selection.height, max(lineHeight + 12, textHeight + paddingY * 2))
    let x = min(max(center.x - width / 2, selection.minX), selection.maxX - width)
    let y = min(max(center.y - height / 2, selection.minY), selection.maxY - height)
    let frame = CGRect(x: x, y: y, width: width, height: height)
    if editor.frame != frame { editor.frame = frame }
    guard !editor.hasMarkedText() else { return }
    let inset = NSSize(
      width: min(paddingX, max(0, (width - 1) / 2)),
      height: min(max(0, (height - 1) / 2), max(paddingY, floor((height - textHeight) / 2))))
    if editor.textContainerInset != inset { editor.textContainerInset = inset }
  }

  func textDidChange(_ notification: Notification) {
    guard let editor = notification.object as? NSTextView, editor === textEditor else { return }
    layoutTextEditor(editor)
  }

  func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    guard textView === textEditor, !textView.hasMarkedText() else { return false }
    if commandSelector == #selector(NSResponder.insertNewline(_:)) {
      if let flags = NSApp.currentEvent?.modifierFlags,
        flags.contains(.shift) || flags.contains(.option)
      {
        textView.insertNewlineIgnoringFieldEditor(nil)
      } else {
        commitText()
      }
      return true
    }
    return false
  }

  @objc private func toolClicked(_ sender: NSButton) {
    commitText()
    switch sender.identifier?.rawValue {
    case "save":
      saveRequested = true
      confirm()
    case "confirm":
      scrollingRequested = true
      confirm()
    case "cancel": complete?(.failure(CaptureError.cancelled))
    case "scroll":
      scrollingRequested = true
      confirm()
    case "undo":
      selectedMark = nil
      selectedText = nil
      selectionStyleEditing = false
      clearTransientInteractionState()
      if let action = undoActions.popLast() {
        switch action {
        case .addMark:
          if !marks.isEmpty { marks.removeLast() }
        case .addText:
          if !texts.isEmpty { texts.removeLast() }
        case .removeMark(let index, let mark):
          marks.insert(mark, at: min(index, marks.count))
        case .removeText(let index, let text):
          texts.insert(text, at: min(index, texts.count))
        }
      }
      needsDisplay = true
      showToolbar()
      refreshCursor()
    case let value?:
      selectionStyleEditing = false
      selectedMark = nil
      selectedText = nil
      clearTransientInteractionState()
      tool = tool == value ? "select" : value
      showToolbar()
    default: break
    }
  }
  private func clearTransientInteractionState() {
    anchor = nil
    draft = nil
    draftArrowEndpoints = nil
    draftTravelDistance = 0
    draftLastPoint = nil
    editingArrow = nil
    resizingMark = nil
    draggingTextIndex = nil
    draggingMarkIndex = nil
    dragStartPoint = nil
    dragTextOrigin = nil
    dragMarkLastPoint = nil
    moveOrigin = nil
    resizeHandle = nil
    windowCandidate = nil
  }

  private func refreshCursor() {
    guard let window else { return }
    let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
    updateCursor(at: point)
  }

  func beginScrollingProgress(
    region: CaptureRegion? = nil, initialInsets: ScrollingInsetControl.Values? = nil
  ) {
    captureInProgress = true
    frozenFrame = nil
    if let region {
      selection = CGRect(
        x: region.rectInPoints.minX,
        y: screenFrame.height - region.rectInPoints.maxY,
        width: region.rectInPoints.width,
        height: region.rectInPoints.height)
    }
    topInsetPixels = initialInsets?.top ?? 0
    bottomInsetPixels = initialInsets?.bottom ?? 0
    rightInsetPixels = initialInsets?.right ?? 0
    toolbar?.removeFromSuperview()
    optionsBar?.removeFromSuperview()
    toolbar = nil
    optionsBar = nil
    marks.removeAll()
    texts.removeAll()
    undoActions.removeAll()
    selectedMark = nil
    selectedText = nil
    clearTransientInteractionState()
    needsDisplay = true
  }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  private func drawLiveSelection(_ rect: CGRect) {
    NSGraphicsContext.current?.cgContext.clear(rect)
    guard !captureInProgress else { return }
    // A fully transparent hole can pass the click to the window below.
    NSColor.black.withAlphaComponent(0.01).setFill()  // devbar:allow-color
    rect.fill()
  }

  override func draw(_ dirtyRect: NSRect) {
    NSGraphicsContext.current?.cgContext.clear(bounds)
    if let frame = frozenFrame {
      NSImage(cgImage: frame, size: bounds.size).draw(in: bounds)
    }
    drawMarks(clipped: false)
    if !captureInProgress {
      NSColor.black.withAlphaComponent(0.4).setFill()  // devbar:allow-color
      bounds.fill()
    } else if !selection.isEmpty {
      // Keep the frozen selection readable while the page below scrolls.
      let mask = NSBezierPath(rect: bounds)
      mask.append(NSBezierPath(rect: selection))
      mask.windingRule = .evenOdd
      NSColor.black.withAlphaComponent(0.4).setFill()  // devbar:allow-color
      mask.fill()
    }
    if selection.isEmpty, anchor == nil, !captureInProgress,
      let hoveredWindowFrame
    {
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(rect: hoveredWindowFrame).addClip()
      if let frame = frozenFrame {
        NSImage(cgImage: frame, size: bounds.size).draw(in: bounds)
      } else {
        drawLiveSelection(hoveredWindowFrame)
      }
      NSGraphicsContext.restoreGraphicsState()
      NSColor.systemBlue.setStroke()  // devbar:allow-color
      let outline = NSBezierPath(rect: hoveredWindowFrame)
      outline.lineWidth = 3
      outline.stroke()
    }
    if !selection.isEmpty {
      if let frame = frozenFrame {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: selection).addClip()
        NSImage(cgImage: frame, size: bounds.size).draw(in: bounds)
        NSGraphicsContext.restoreGraphicsState()
      } else {
        drawLiveSelection(selection)
      }
      NSColor.systemBlue.setStroke()  // devbar:allow-color
      let outline = NSBezierPath(rect: captureInProgress ? scrollingOutlineRect : selection)
      outline.lineWidth = 3
      outline.stroke()
      drawMarks()
      drawObjectSelection()
      if captureInProgress, selectedWindowOutline == nil { drawScrollingInsets() }
      for point in captureInProgress ? [] : handles {
        let dot = NSBezierPath(
          ovalIn: NSRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8))
        NSColor.systemBlue.setFill()  // devbar:allow-color
        dot.fill()
        NSColor.white.setStroke()  // devbar:allow-color
        dot.lineWidth = 1
        dot.stroke()
      }
      let effectiveWidth = max(
        1, Int(selection.width * scale) - (captureInProgress ? rightInsetPixels : 0))
      let label = "\(effectiveWidth) × \(Int(selection.height * scale))"
      let attributes: [NSAttributedString.Key: Any] = [
        .foregroundColor: NSColor.white,
        .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),  // devbar:allow-color
      ]
      let size = label.size(withAttributes: attributes)
      let badge = NSRect(
        x: min(selection.minX, bounds.maxX - size.width - 20),
        y: min(selection.maxY + 8, bounds.maxY - 30), width: size.width + 20, height: 26)
      NSColor.black.withAlphaComponent(0.65).setFill()  // devbar:allow-color
      NSBezierPath(roundedRect: badge, xRadius: 4, yRadius: 4).fill()
      label.draw(at: CGPoint(x: badge.minX + 10, y: badge.minY + 5), withAttributes: attributes)
    }
  }

  private func drawScrollingInsets() {
    let topPts = min(selection.height, CGFloat(max(0, topInsetPixels)) / scale)
    let bottomPts = min(selection.height - topPts, CGFloat(max(0, bottomInsetPixels)) / scale)
    let rightPts = min(selection.width, CGFloat(max(0, rightInsetPixels)) / scale)
    let excludedFill = NSColor.black.withAlphaComponent(0.22)  // devbar:allow-color
    excludedFill.setFill()
    if topPts > 0 {
      CGRect(x: selection.minX, y: selection.maxY - topPts, width: selection.width, height: topPts)
        .fill()
    }
    if bottomPts > 0 {
      CGRect(x: selection.minX, y: selection.minY, width: selection.width, height: bottomPts)
        .fill()
    }
    if rightPts > 0 {
      CGRect(
        x: selection.maxX - rightPts, y: selection.minY + bottomPts,
        width: rightPts, height: max(0, selection.height - topPts - bottomPts)
      ).fill()
    }
  }

  var scrollingOutlineRect: CGRect { selectedWindowOutline ?? selection }

  private var handles: [CGPoint] {
    [
      CGPoint(x: selection.minX, y: selection.minY), CGPoint(x: selection.midX, y: selection.minY),
      CGPoint(x: selection.maxX, y: selection.minY), CGPoint(x: selection.maxX, y: selection.midY),
      CGPoint(x: selection.maxX, y: selection.maxY), CGPoint(x: selection.midX, y: selection.maxY),
      CGPoint(x: selection.minX, y: selection.maxY), CGPoint(x: selection.minX, y: selection.midY),
    ]
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
      owner: self)
    addTrackingArea(area)
    hoverTrackingArea = area
  }

  override func mouseExited(with event: NSEvent) {
    hoveredWindowFrame = nil
    needsDisplay = true
    NSCursor.arrow.set()
  }

  override func mouseMoved(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if selection.isEmpty, anchor == nil, !captureInProgress {
      hoveredWindowFrame = Self.targetWindow(
        for: CGRect(
          x: point.x + screenFrame.minX, y: point.y + screenFrame.minY,
          width: 1, height: 1))?.frame.offsetBy(
          dx: -screenFrame.minX, dy: -screenFrame.minY
        ).intersection(bounds)
      needsDisplay = true
    }
    updateCursor(at: point)
  }

  private struct ResizeEdge {
    let left: Bool
    let right: Bool
    let bottom: Bool
    let top: Bool
  }

  private func selectionResizeEdge(at point: CGPoint) -> ResizeEdge? {
    guard !selection.isEmpty, selection.insetBy(dx: -8, dy: -8).contains(point) else { return nil }
    let left = abs(point.x - selection.minX) <= 8
    let right = abs(point.x - selection.maxX) <= 8
    let bottom = abs(point.y - selection.minY) <= 8
    let top = abs(point.y - selection.maxY) <= 8
    guard left || right || bottom || top else { return nil }
    return ResizeEdge(left: left, right: right, bottom: bottom, top: top)
  }

  private func resizeCursor(for edge: ResizeEdge) -> NSCursor {
    if (edge.left && edge.top) || (edge.right && edge.bottom) {
      return NSCursor.frameResize(
        position: edge.left ? .topLeft : .bottomRight, directions: .all)
    }
    if (edge.right && edge.top) || (edge.left && edge.bottom) {
      return NSCursor.frameResize(
        position: edge.right ? .topRight : .bottomLeft, directions: .all)
    }
    if edge.left || edge.right { return .resizeLeftRight }
    return .resizeUpDown
  }

  private func hitText(at point: CGPoint) -> Int? {
    texts.indices.reversed().first {
      textBounds($0).insetBy(dx: -6, dy: -4).contains(point)
    }
  }

  private func clampToSelection(_ point: CGPoint) -> CGPoint {
    CGPoint(
      x: min(max(point.x, selection.minX), selection.maxX),
      y: min(max(point.y, selection.minY), selection.maxY))
  }

  private func hitMark(at point: CGPoint) -> Int? {
    marks.indices.reversed().first { index in
      let mark = marks[index]
      guard !mark.path.isEmpty else { return false }
      let tolerance = max(12, mark.weight + 8)
      guard mark.path.bounds.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(point)
      else { return false }
      if (mark.kind == "arrowFilled" || mark.kind.hasPrefix("mosaic"))
        && mark.path.contains(point)
      {
        return true
      }
      return mark.path.cgPath.copy(
        strokingWithWidth: tolerance, lineCap: .round, lineJoin: .round, miterLimit: 1
      ).contains(point)
    }
  }

  private func updateCursor(at point: CGPoint) {
    guard !captureInProgress else {
      NSCursor.arrow.set()
      return
    }
    if let edit = resizingMark {
      resizeCursor(for: edit.edge).set()
      return
    }
    if editingArrow != nil || draggingTextIndex != nil || draggingMarkIndex != nil {
      NSCursor.closedHand.set()
      return
    }
    if moveOrigin != nil {
      if let handle = resizeHandle {
        let edge = ResizeEdge(
          left: handle.x == selection.minX, right: handle.x == selection.maxX,
          bottom: handle.y == selection.minY, top: handle.y == selection.maxY)
        resizeCursor(for: edge).set()
      } else {
        NSCursor.closedHand.set()
      }
      return
    }
    if selection.isEmpty {
      NSCursor.crosshair.set()
      return
    }
    if let index = selectedMark, marks.indices.contains(index) {
      let mark = marks[index]
      if isArrowHandleHovered(for: mark, at: point) {
        NSCursor.pointingHand.set()
        return
      }
      if isResizableBoxKind(mark.kind), let edge = markResizeEdge(for: mark.path.bounds, at: point)
      {
        resizeCursor(for: edge).set()
        return
      }
    }
    if selection.contains(point), hitText(at: point) != nil || hitMark(at: point) != nil {
      NSCursor.openHand.set()
      return
    }
    if let edge = selectionResizeEdge(at: point) {
      resizeCursor(for: edge).set()
      return
    }
    if tool == "select", selection.contains(point) {
      NSCursor.openHand.set()
      return
    }
    if tool == "text", selection.contains(point) {
      NSCursor.iBeam.set()
      return
    }
    NSCursor.crosshair.set()
  }

  override func mouseDown(with event: NSEvent) {
    guard !captureInProgress else { return }
    window?.makeKey()
    commitText()
    window?.makeFirstResponder(self)
    let point = convert(event.locationInWindow, from: nil)
    onInteraction?()
    if selection.isEmpty,
      let target = Self.targetWindow(
        for: CGRect(
          x: point.x + screenFrame.minX, y: point.y + screenFrame.minY,
          width: 1, height: 1))
    {
      let local = target.frame.offsetBy(
        dx: -screenFrame.minX, dy: -screenFrame.minY
      ).intersection(bounds)
      if local.width > 1, local.height > 1 {
        windowCandidate = (point, local, target)
        anchor = point
        if scrollingRequested {
          // Lock the window immediately so moving the mouse cannot switch it.
          selection = local
          hoveredWindowFrame = nil
          needsDisplay = true
        }
        return
      }
    }
    if let index = selectedMark, marks.indices.contains(index),
      let endpoints = marks[index].arrowEndpoints
    {
      if hypot(point.x - endpoints.start.x, point.y - endpoints.start.y) < 9 {
        editingArrow = (index, true, endpoints.end)
        anchor = point
        updateCursor(at: point)
        return
      }
      if hypot(point.x - endpoints.end.x, point.y - endpoints.end.y) < 9 {
        editingArrow = (index, false, endpoints.start)
        anchor = point
        updateCursor(at: point)
        return
      }
    }
    if let index = selectedMark, marks.indices.contains(index),
      isResizableBoxKind(marks[index].kind),
      let edge = markResizeEdge(for: marks[index].path.bounds, at: point)
    {
      resizingMark = (index, marks[index].path.bounds, edge)
      anchor = point
      updateCursor(at: point)
      return
    }
    anchor = point
    if !selection.isEmpty && !selection.insetBy(dx: -9, dy: -9).contains(point) {
      selectedMark = nil
      selectedText = nil
      selectionStyleEditing = false
      anchor = nil
      needsDisplay = true
      return
    }
    selectedMark = nil
    selectedText = nil
    selectionStyleEditing = false
    if selection.contains(point), let index = hitText(at: point) {
      selectedText = index
      selectionStyleEditing = true
      tool = "text"
      styles[tool, default: ToolStyle()].color = texts[index].color
      styles[tool, default: ToolStyle()].size = texts[index].fontSize
      showToolbar()
      draggingTextIndex = index
      dragStartPoint = point
      dragTextOrigin = texts[index].origin
      anchor = nil
      needsDisplay = true
      return
    }
    if selection.contains(point), let index = hitMark(at: point) {
      selectedMark = index
      selectionStyleEditing = true
      let kind = marks[index].kind
      tool = kind.hasPrefix("arrow") ? "arrow" : kind.hasPrefix("mosaic") ? "mosaic" : kind
      largeArrow = kind == "arrowFilled"
      mosaicBrush = kind == "mosaic"
      styles[tool, default: ToolStyle()].color = marks[index].color
      styles[tool, default: ToolStyle()].width = marks[index].weight
      showToolbar()
      draggingMarkIndex = index
      dragMarkLastPoint = point
      anchor = nil
      needsDisplay = true
      return
    }
    guard !selection.isEmpty else { return }
    if let edge = selectionResizeEdge(at: point) {
      resizeHandle = CGPoint(
        x: edge.left ? selection.minX : edge.right ? selection.maxX : selection.midX,
        y: edge.bottom ? selection.minY : edge.top ? selection.maxY : selection.midY)
      moveOrigin = selection
      updateCursor(at: point)
    } else if tool == "text" && selection.contains(point) {
      startTextEditor(at: point)
      anchor = nil
    } else if tool != "select" && selection.contains(point) {
      draft = NSBezierPath()
      draft?.move(to: point)
      draftArrowEndpoints = nil
      draftTravelDistance = 0
      draftLastPoint = point
    } else if selection.contains(point) {
      moveOrigin = selection
      updateCursor(at: point)
    }
  }

  private func commitText() {
    guard let editor = textEditor else { return }
    if editor.hasMarkedText() { editor.unmarkText() }
    layoutTextEditor(editor)
    let text = editor.string
    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      let content = editor.frame.insetBy(
        dx: editor.textContainerInset.width, dy: editor.textContainerInset.height)
      texts.append(
        TextAnnotation(
          text: text, origin: content.origin, wrapWidth: max(1, content.width),
          maxHeight: max(1, content.height), color: editor.textColor ?? ink,
          fontSize: editor.font?.pointSize ?? fontSize))
      undoActions.append(.addText)
      selectedMark = nil
      selectedText = texts.count - 1
    }
    textEditor = nil
    textEditorCenter = nil
    editor.removeFromSuperview()
    window?.makeFirstResponder(self)
    needsDisplay = true
    showToolbar()
  }

  override func mouseDragged(with event: NSEvent) {
    guard !captureInProgress else { return }
    let point = convert(event.locationInWindow, from: nil)
    if let index = draggingTextIndex, let start = dragStartPoint, let origin = dragTextOrigin {
      let bounds = textBounds(index)
      let maxX = max(selection.minX, selection.maxX - bounds.width)
      let maxY = max(selection.minY, selection.maxY - bounds.height)
      texts[index].origin = CGPoint(
        x: min(max(origin.x + point.x - start.x, selection.minX), maxX),
        y: min(max(origin.y + point.y - start.y, selection.minY), maxY))
      needsDisplay = true
      updateCursor(at: point)
      return
    }
    if let index = draggingMarkIndex, let last = dragMarkLastPoint {
      let markBounds = marks[index].path.bounds
      let minDX = selection.minX - markBounds.minX
      let maxDX = selection.maxX - markBounds.maxX
      let dx = minDX <= maxDX ? min(max(point.x - last.x, minDX), maxDX) : 0
      let minDY = selection.minY - markBounds.minY
      let maxDY = selection.maxY - markBounds.maxY
      let dy = minDY <= maxDY ? min(max(point.y - last.y, minDY), maxDY) : 0
      marks[index].path.transform(using: AffineTransform(translationByX: dx, byY: dy))
      if let endpoints = marks[index].arrowEndpoints {
        marks[index].arrowEndpoints = (
          CGPoint(x: endpoints.start.x + dx, y: endpoints.start.y + dy),
          CGPoint(x: endpoints.end.x + dx, y: endpoints.end.y + dy)
        )
      }
      dragMarkLastPoint = CGPoint(x: last.x + dx, y: last.y + dy)
      needsDisplay = true
      updateCursor(at: point)
      return
    }
    guard let anchor else { return }
    if let edit = resizingMark {
      let clamped = clampToSelection(point)
      var left = edit.origin.minX
      var right = edit.origin.maxX
      var bottom = edit.origin.minY
      var top = edit.origin.maxY
      if edit.edge.left { left = max(selection.minX, min(clamped.x, right - 4)) }
      if edit.edge.right { right = min(selection.maxX, max(clamped.x, left + 4)) }
      if edit.edge.bottom { bottom = max(selection.minY, min(clamped.y, top - 4)) }
      if edit.edge.top { top = min(selection.maxY, max(clamped.y, bottom + 4)) }
      let rect = CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
      let kind = marks[edit.index].kind
      marks[edit.index].path =
        kind == "ellipse" ? NSBezierPath(ovalIn: rect) : NSBezierPath(rect: rect)
      needsDisplay = true
      updateCursor(at: point)
      return
    }
    if let edit = editingArrow {
      let clamped = clampToSelection(point)
      if hypot(clamped.x - edit.fixed.x, clamped.y - edit.fixed.y) >= 3 {
        let start = edit.start ? clamped : edit.fixed
        let end = edit.start ? edit.fixed : clamped
        marks[edit.index].arrowEndpoints = (start, end)
        marks[edit.index].path = Self.arrowPath(
          start: start, end: end, width: marks[edit.index].weight,
          large: marks[edit.index].kind == "arrowFilled")
        needsDisplay = true
      }
      updateCursor(at: point)
      return
    }
    if draft != nil {
      let clamped = clampToSelection(point)
      if let previous = draftLastPoint {
        draftTravelDistance += hypot(clamped.x - previous.x, clamped.y - previous.y)
      }
      draftLastPoint = clamped
      if tool == "mosaic" && mosaicBrush {
        let last = draft?.currentPoint ?? anchor
        let distance = hypot(clamped.x - last.x, clamped.y - last.y)
        let steps = max(1, Int(distance / 3))
        let diameter = max(16, stroke * 6)
        for step in 0...steps {
          let t = CGFloat(step) / CGFloat(steps)
          let center = CGPoint(
            x: last.x + (clamped.x - last.x) * t, y: last.y + (clamped.y - last.y) * t)
          draft?.appendOval(
            in: CGRect(
              x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter,
              height: diameter))
        }
        draft?.move(to: clamped)
      } else if tool == "pen" {
        draft?.lineCapStyle = .round
        draft?.lineJoinStyle = .round
        draft?.line(to: clamped)
      } else {
        let rect = CGRect(
          x: min(anchor.x, clamped.x), y: min(anchor.y, clamped.y),
          width: abs(clamped.x - anchor.x), height: abs(clamped.y - anchor.y))
        if tool == "rect" || tool == "mosaic" {
          draft = NSBezierPath(rect: rect)
        } else if tool == "ellipse" {
          draft = NSBezierPath(ovalIn: rect)
        } else {
          draftArrowEndpoints = (anchor, clamped)
          draft = Self.arrowPath(start: anchor, end: clamped, width: stroke, large: largeArrow)
        }
      }
    } else if let original = moveOrigin {
      if let handle = resizeHandle {
        var left = original.minX
        var right = original.maxX
        var bottom = original.minY
        var top = original.maxY
        if handle.x == original.minX { left = min(point.x, right - 4) }
        if handle.x == original.maxX { right = max(point.x, left + 4) }
        if handle.y == original.minY { bottom = min(point.y, top - 4) }
        if handle.y == original.maxY { top = max(point.y, bottom + 4) }
        selection = CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
          .intersection(bounds)
      } else {
        selection.origin = CGPoint(
          x: min(max(original.minX + point.x - anchor.x, 0), bounds.width - original.width),
          y: min(max(original.minY + point.y - anchor.y, 0), bounds.height - original.height))

      }
    } else {
      selection = CGRect(
        x: min(anchor.x, point.x), y: min(anchor.y, point.y),
        width: abs(anchor.x - point.x), height: abs(anchor.y - point.y)
      ).intersection(bounds)
    }
    needsDisplay = true
  }

  override func mouseUp(with event: NSEvent) {
    guard !captureInProgress, textEditor == nil else { return }
    let end = convert(event.locationInWindow, from: nil)
    if let candidate = windowCandidate {
      windowCandidate = nil
      if hypot(end.x - candidate.start.x, end.y - candidate.start.y) < 12,
        candidate.frame.contains(end)
      {
        anchor = nil
        selection = candidate.frame
        if scrollingRequested { selectedWindowOutline = candidate.frame }
        needsDisplay = true
        if !selection.isEmpty {
          if scrollingRequested { confirm(targetWindow: candidate.target) } else { showToolbar() }
        }
        return
      }
    }
    let clampedEnd = selection.isEmpty ? end : clampToSelection(end)
    let isFreehand = tool == "pen" || (tool == "mosaic" && mosaicBrush)
    if let anchor, draft != nil,
      hypot(clampedEnd.x - anchor.x, clampedEnd.y - anchor.y) < 3,
      !(isFreehand && draftTravelDistance >= 3)
    {
      draft = nil
      draftArrowEndpoints = nil
    } else {
      mouseDragged(with: event)
    }
    if let draft, !draft.isEmpty {
      marks.append(
        Mark(
          kind: drawingKind, path: draft, color: ink, weight: stroke,
          arrowEndpoints: tool == "arrow" ? draftArrowEndpoints : nil))
      undoActions.append(.addMark)
      selectedMark = marks.count - 1
      self.draft = nil
      self.draftArrowEndpoints = nil
      self.draftTravelDistance = 0
      self.draftLastPoint = nil
    }
    if let selectedWindowOutline, selectedWindowOutline != selection {
      self.selectedWindowOutline = nil
    }
    clearTransientInteractionState()
    if !selection.isEmpty {
      if scrollingRequested && frozenFrame == nil { confirm() } else { showToolbar() }
    }
    needsDisplay = true
    updateCursor(at: end)
  }

  func handleDeleteKeyEvent(_ event: NSEvent) -> Bool {
    guard !captureInProgress, textEditor == nil,
      !(window?.firstResponder is NSTextView),
      event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
      event.keyCode == 51 || event.keyCode == 117
    else { return false }
    return deleteSelectedAnnotation()
  }

  override func keyDown(with event: NSEvent) {
    guard !captureInProgress else { return }
    if handleDeleteKeyEvent(event) { return }
    if event.keyCode == 53 {
      complete?(.failure(CaptureError.cancelled))
    } else if event.keyCode == 36 || event.keyCode == 76 {
      confirm()
    } else {
      super.keyDown(with: event)
    }
  }

  @discardableResult
  private func deleteSelectedAnnotation() -> Bool {
    if let index = selectedMark, marks.indices.contains(index) {
      undoActions.append(.removeMark(index, marks.remove(at: index)))
      selectedMark = nil
    } else if let index = selectedText, texts.indices.contains(index) {
      undoActions.append(.removeText(index, texts.remove(at: index)))
      selectedText = nil
    } else {
      return false
    }
    selectionStyleEditing = false
    clearTransientInteractionState()
    needsDisplay = true
    showToolbar()
    refreshCursor()
    return true
  }

  private func confirm(targetWindow: (frame: CGRect, id: CGWindowID)? = nil) {
    commitText()
    guard selection.width > 0, selection.height > 0 else { return }
    var global = selection.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY)
    var windowID: CGWindowID?
    var touchesTop = false
    var touchesBottom = false
    var touchesRight = false
    if scrollingRequested, let target = targetWindow ?? Self.targetWindow(for: global) {
      global = global.intersection(target.frame)
      windowID = target.id
      touchesTop = abs(global.maxY - target.frame.maxY) <= 2
      touchesBottom = abs(global.minY - target.frame.minY) <= 2
      touchesRight = abs(global.maxX - target.frame.maxX) <= 2
    }
    complete?(
      Result {
        try CaptureRegion(
          displayID: displayID, globalRect: global, screenFrame: screenFrame, scale: scale,
          windowID: windowID,
          touchesWindowTop: touchesTop,
          touchesWindowBottom: touchesBottom,
          touchesWindowRight: touchesRight)
      })
  }

  /// A scrolling capture only makes sense on one scrollable surface. Prefer
  /// the frontmost normal window under the selection center; a larger window
  /// behind it must not win on area alone. Fall back to the largest overlap
  /// only when the center is not inside any window.
  private static func targetWindow(
    for rect: CGRect
  ) -> (frame: CGRect, id: CGWindowID)? {
    guard rect.width > 0, rect.height > 0,
      let mainTop = NSScreen.screens.first?.frame.maxY,
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return nil }
    let ownPID = ProcessInfo.processInfo.processIdentifier
    var frames: [CGRect] = []
    var ids: [CGWindowID] = []
    for window in windows {
      guard (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
        (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != ownPID,
        (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0.01,
        let number = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
        let raw = window[kCGWindowBounds as String] as? [String: Any],
        let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary)
      else { continue }
      frames.append(
        CGRect(
          x: bounds.minX, y: mainTop - bounds.maxY,
          width: bounds.width, height: bounds.height))
      ids.append(CGWindowID(number))
    }
    guard let index = windowChoice(frames: frames, selection: rect) else { return nil }
    return (frames[index], ids[index])
  }

  /// Window frames arrive front to back. A larger window behind the visible one
  /// can cover more of the selection; the window the person sees at the
  /// selection's center must win, with the largest overlap only as a fallback.
  nonisolated static func windowChoice(frames: [CGRect], selection: CGRect) -> Int? {
    let center = CGPoint(x: selection.midX, y: selection.midY)
    if let frontmost = frames.firstIndex(where: { $0.contains(center) }) {
      return frontmost
    }
    var best: (index: Int, area: CGFloat)?
    for (index, frame) in frames.enumerated() {
      let overlap = frame.intersection(selection)
      guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { continue }
      let area = overlap.width * overlap.height
      if area > (best?.area ?? 0) { best = (index, area) }
    }
    return best?.index
  }
}

@MainActor private final class CaptureToolbarButton: NSButton {
  override var allowsVibrancy: Bool { false }
  override var acceptsFirstResponder: Bool { false }
  var toolSelected = false
  var highlightColor: NSColor = .labelColor
  private var hovered = false
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas { removeTrackingArea(area) }
    addTrackingArea(
      NSTrackingArea(
        rect: bounds,
        options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) {
    hovered = true
    refreshBackground()
  }
  override func mouseExited(with event: NSEvent) {
    hovered = false
    refreshBackground()
  }
  private func refreshBackground() {
    layer?.backgroundColor =
      isEnabled && (toolSelected || hovered)
      ? highlightColor.withAlphaComponent(toolSelected ? 0.12 : 0.08).cgColor : nil
  }
}

@MainActor private final class CaptureToolbarTintView: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class ScrollingShieldPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

private final class ScrollingMouseShield: NSView {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.black.withAlphaComponent(0.01).setFill()  // devbar:allow-color
    bounds.fill()
  }

  override func scrollWheel(with event: NSEvent) {}
  override func magnify(with event: NSEvent) {}
  override func rotate(with event: NSEvent) {}
  override func swipe(with event: NSEvent) {}
  override func smartMagnify(with event: NSEvent) {}
  override func rightMouseDown(with event: NSEvent) {}
  override func rightMouseDragged(with event: NSEvent) {}
  override func rightMouseUp(with event: NSEvent) {}
  override func otherMouseDown(with event: NSEvent) {}
  override func otherMouseDragged(with event: NSEvent) {}
  override func otherMouseUp(with event: NSEvent) {}
  override func mouseDown(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {}
}
