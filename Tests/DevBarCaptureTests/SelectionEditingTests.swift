import AppKit
import Testing

@testable import DevBarCapture

@MainActor @Test func scrollingSelectionStartsWhenRegionIsReleased() throws {
  _ = NSApplication.shared
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
    backing: .buffered, defer: false)
  let view = SelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
  window.contentView = view
  view.screenFrame = view.bounds
  view.scrollingRequested = true
  var completed = false
  view.complete = { result in
    if case .success = result { completed = true }
  }
  func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    )
  }
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 100, y: 150)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 600, y: 450)))
  #expect(completed)
  #expect(view.scrollingRequested)
  #expect(!view.saveRequested)

}

@MainActor @Test func scrollingSelectionIgnoresFurtherDraggingAfterCaptureBegins() throws {
  _ = NSApplication.shared
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
    backing: .buffered, defer: false)
  let view = SelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
  window.contentView = view
  view.screenFrame = view.bounds
  view.scrollingRequested = true
  var completions = 0
  view.complete = { _ in completions += 1 }
  func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    )
  }
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 100, y: 150)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 600, y: 450)))
  let original = view.selection
  view.beginScrollingProgress()
  for point in [
    CGPoint(x: original.midX, y: original.midY),
    CGPoint(x: original.minX, y: original.minY), CGPoint(x: original.midX, y: original.minY),
    CGPoint(x: original.maxX, y: original.minY), CGPoint(x: original.maxX, y: original.midY),
    CGPoint(x: original.maxX, y: original.maxY), CGPoint(x: original.midX, y: original.maxY),
    CGPoint(x: original.minX, y: original.maxY), CGPoint(x: original.minX, y: original.midY),
  ] {
    view.mouseDown(with: try event(.leftMouseDown, point))
    view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 700, y: 500)))
    view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 700, y: 500)))
  }
  for code: UInt16 in [36, 53, 123, 124, 125, 126] {
    view.keyDown(
      with: try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: "",
          charactersIgnoringModifiers: "",
          isARepeat: false, keyCode: code)))
  }
  #expect(view.selection == original)
  #expect(completions == 1)
  #expect(view.subviews.isEmpty)
}

@MainActor @Test func deletingASelectedAnnotationRemovesItAndUndoRestoresIt() throws {
  _ = NSApplication.shared
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
    backing: .buffered, defer: false)
  let view = SelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
  window.contentView = view
  view.screenFrame = view.bounds
  let bitmap = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 600,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = context
  NSColor.white.setFill()
  view.bounds.fill()
  NSGraphicsContext.restoreGraphicsState()
  view.frozenFrame = bitmap.cgImage
  func png(_ image: CGImage?) -> Data? {
    image.flatMap {
      NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
    }
  }
  let baseline = try #require(png(view.exportFrame()))
  func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
        pressure: 1))
  }
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 100, y: 150)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 600, y: 450)))
  let toolbar = try #require(view.subviews.compactMap { $0 as? NSVisualEffectView }.first)
  let rectangle = try #require(
    toolbar.subviews.compactMap { $0 as? NSButton }.first {
      $0.identifier?.rawValue == "rect"
    })
  rectangle.performClick(nil)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 200, y: 200)))
  view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 400, y: 350)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 400, y: 350)))
  let drawn = try #require(png(view.exportFrame()))
  #expect(drawn != baseline)

  let delete = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: window.windowNumber, context: nil, characters: "",
      charactersIgnoringModifiers: "", isARepeat: false, keyCode: 51))
  view.keyDown(with: delete)
  #expect(try #require(png(view.exportFrame())) == baseline)

  let undoBar = try #require(view.subviews.compactMap { $0 as? NSVisualEffectView }.first)
  let undo = try #require(
    undoBar.subviews.compactMap { $0 as? NSButton }.first {
      $0.identifier?.rawValue == "undo"
    })
  undo.performClick(nil)
  #expect(try #require(png(view.exportFrame())) == drawn)
}

@MainActor @Test func screenshotToolbarUsesConsistentColorsInBothAppearances() throws {
  _ = NSApplication.shared
  for name in [NSAppearance.Name.aqua, .darkAqua] {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
      backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: name)
    let view = SelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    window.contentView = view
    view.screenFrame = view.bounds
    view.iconColor = .textColor
    view.disabledIconColor = .tertiaryLabelColor
    let bitmap = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 600,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    view.frozenFrame = bitmap.cgImage
    func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
      try #require(
        NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: [], timestamp: 0,
          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
          pressure: 1))
    }
    view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 100, y: 150)))
    view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 600, y: 450)))
    let bar = try #require(view.subviews.first as? NSVisualEffectView)
    #expect(bar.frame.height == 40)
    #expect(bar.layer?.borderWidth == 1)
    let buttons = bar.subviews.compactMap { $0 as? NSButton }
    for button in buttons {
      #expect(button.frame.height == 30)
      #expect(!button.allowsVibrancy)
      #expect(bar.bounds.contains(button.frame))
      #expect(button.image?.size == NSSize(width: 18, height: 18))
      #expect(button.image?.isTemplate == true)
      #expect(button.image?.representations.contains { $0 is NSCustomImageRep } == true)
      #expect(button.identifier?.rawValue != "select")
      if button.identifier?.rawValue == "undo" {
        #expect(!button.isEnabled)
        #expect(button.contentTintColor == view.disabledIconColor)
      } else {
        #expect(button.contentTintColor == view.iconColor)
      }
    }
    let arrow = try #require(buttons.first { $0.identifier?.rawValue == "arrow" })
    if let directory = ProcessInfo.processInfo.environment["DEVBAR_TOOLBAR_REVIEW_DIR"],
      let bitmap = bar.bitmapImageRepForCachingDisplay(in: bar.bounds)
    {
      bar.cacheDisplay(in: bar.bounds, to: bitmap)
      try bitmap.representation(using: .png, properties: [:])?.write(
        to: URL(fileURLWithPath: directory).appending(path: "toolbar-\(name.rawValue).png"))
    }
    arrow.performClick(nil)
    let bars = view.subviews.compactMap { $0 as? NSVisualEffectView }
    let options = try #require(bars.last)
    let modeButtons = options.subviews.compactMap { $0 as? NSButton }.prefix(2)
    #expect(modeButtons.count == 2)
    for button in modeButtons {
      #expect(button.image?.size == NSSize(width: 18, height: 18))
      #expect(button.image?.representations.contains { $0 is NSCustomImageRep } == true)
      #expect(NSStringFromClass(type(of: button)) == NSStringFromClass(type(of: arrow)))
    }
    var completed = false
    view.complete = { _ in completed = true }
    let currentBar = try #require(view.subviews.compactMap { $0 as? NSVisualEffectView }.first)
    let scroll = try #require(
      currentBar.subviews.compactMap { $0 as? NSButton }.first {
        $0.identifier?.rawValue == "scroll"
      })
    scroll.performClick(nil)
    #expect(completed)
    #expect(view.scrollingRequested)
    view.beginScrollingProgress()
    #expect(view.subviews.compactMap { $0 as? NSVisualEffectView }.isEmpty)
  }
}

@MainActor @Test func selectionStaysOpenUntilSaveAndExportsNativePixels() throws {
  _ = NSApplication.shared
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
    backing: .buffered, defer: false)
  let view = SelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
  window.contentView = view
  let bitmap = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 1200,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  view.frozenFrame = bitmap.cgImage
  view.screenFrame = view.bounds
  view.scale = 2
  var completed = false
  view.complete = { _ in completed = true }
  func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    )
  }
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 100, y: 150)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 600, y: 450)))
  #expect(!completed)
  let bar = try #require(view.subviews.first as? NSVisualEffectView)
  let save = try #require(
    bar.subviews.compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "save" })
  let exported = try #require(view.exportFrame())
  #expect(exported.width == 1600)
  #expect(exported.height == 1200)
  save.performClick(nil)
  #expect(completed)
}

@MainActor @Test func liveSelectionRedrawDoesNotAccumulateMask() throws {
  let view = SelectionView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
  let bitmap = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 20,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = context
  view.draw(view.bounds)
  let first = Data(
    bytes: try #require(bitmap.bitmapData), count: bitmap.bytesPerRow * bitmap.pixelsHigh)
  view.draw(view.bounds)
  let second = Data(
    bytes: try #require(bitmap.bitmapData), count: bitmap.bytesPerRow * bitmap.pixelsHigh)
  #expect(first == second)
}

@MainActor @Test func annotationClickRequiresDragAndOutsideClickPreservesSelection() throws {
  let window = NSWindow(
    contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
    backing: .buffered, defer: false)
  let view = SelectionView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
  window.contentView = view
  let bitmap = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 600,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  view.frozenFrame = bitmap.cgImage
  view.screenFrame = view.bounds
  view.scale = 1
  func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    )
  }
  func button(_ name: String) throws -> NSButton {
    try #require(
      view.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first {
        $0.identifier?.rawValue == name
      })
  }
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 100, y: 150)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 600, y: 450)))
  try button("arrow").performClick(nil)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 200, y: 200)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 200, y: 200)))
  #expect(try !button("undo").isEnabled)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 200, y: 200)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 300, y: 300)))
  #expect(try button("undo").isEnabled)
  let beforeStyleChange = try CaptureFileWriter.encode(#require(view.exportFrame()))
  let slider = try #require(view.subviews.flatMap(\.subviews).compactMap { $0 as? NSSlider }.first)
  slider.doubleValue = 9
  NSApp.sendAction(try #require(slider.action), to: slider.target, from: slider)
  #expect(try CaptureFileWriter.encode(#require(view.exportFrame())) == beforeStyleChange)
  try button("rect").performClick(nil)
  let rectangleSlider = try #require(
    view.subviews.flatMap(\.subviews).compactMap { $0 as? NSSlider }.first)
  #expect(rectangleSlider.doubleValue == 3)
  try button("arrow").performClick(nil)
  let arrowSlider = try #require(
    view.subviews.flatMap(\.subviews).compactMap { $0 as? NSSlider }.first)
  #expect(arrowSlider.doubleValue == 9)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 20, y: 20)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 20, y: 20)))
  var region: CaptureRegion?
  view.complete = { region = try? $0.get() }
  try button("save").performClick(nil)
  #expect(region?.pixelRect.width == 500)
  #expect(region?.pixelRect.height == 300)
}

@Test func scrollingSelectionPrefersTheFrontmostWindowAtItsCenter() {
  // The window behind overlaps more of the selection, but the center is on
  // the front window. The old largest-area rule would pick the one behind.
  let front = CGRect(x: 100, y: 100, width: 200, height: 200)
  let behind = CGRect(x: 0, y: 0, width: 1000, height: 1000)
  let selection = CGRect(x: 80, y: 80, width: 400, height: 400)
  #expect(SelectionView.windowChoice(frames: [front, behind], selection: selection) == 0)
  // Center outside every window: fall back to the largest overlap.
  let left = CGRect(x: 0, y: 0, width: 100, height: 100)
  let right = CGRect(x: 300, y: 0, width: 200, height: 200)
  let outside = CGRect(x: 50, y: 0, width: 400, height: 80)
  #expect(SelectionView.windowChoice(frames: [left, right], selection: outside) == 1)
}

@MainActor @Test func markHandlesResizeRectAndEllipseAndUpdateCursor() throws {
  _ = NSApplication.shared
  let window = NSWindow(
    contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
    backing: .buffered, defer: false)
  let view = SelectionView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
  window.contentView = view
  let bitmap = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 600,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  view.frozenFrame = bitmap.cgImage
  view.screenFrame = view.bounds
  view.scale = 1
  func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    )
  }
  func button(_ name: String) throws -> NSButton {
    try #require(
      view.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first {
        $0.identifier?.rawValue == name
      })
  }
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 100, y: 150)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 600, y: 450)))

  // Draw an arrow and verify endpoint hover cursor differs from select-mode openHand.
  try button("arrow").performClick(nil)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 180, y: 200)))
  view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 280, y: 300)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 280, y: 300)))
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 230, y: 250)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 230, y: 250)))
  view.mouseMoved(with: try event(.mouseMoved, CGPoint(x: 180, y: 200)))
  #expect(NSCursor.current == NSCursor.pointingHand)
  view.mouseMoved(with: try event(.mouseMoved, CGPoint(x: 230, y: 250)))
  #expect(NSCursor.current == NSCursor.openHand)

  try button("text").performClick(nil)
  view.mouseMoved(with: try event(.mouseMoved, CGPoint(x: 230, y: 250)))
  #expect(NSCursor.current == NSCursor.openHand)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 230, y: 250)))
  view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 430, y: 330)))
  #expect(NSCursor.current == NSCursor.closedHand)
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 430, y: 330)))
  #expect(view.markBoundsForTesting.count == 1)
  #expect(view.subviews.compactMap { $0 as? NSTextView }.isEmpty)

  // Draw a rectangle and resize it from its right-middle and left-middle handles.
  try button("rect").performClick(nil)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 200, y: 200)))
  view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 300, y: 280)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 300, y: 280)))
  #expect(view.markBoundsForTesting.last == CGRect(x: 200, y: 200, width: 100, height: 80))
  view.mouseMoved(with: try event(.mouseMoved, CGPoint(x: 300, y: 240)))
  #expect(NSCursor.current == NSCursor.resizeLeftRight)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 300, y: 240)))
  view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 400, y: 240)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 400, y: 240)))
  #expect(view.markBoundsForTesting.last == CGRect(x: 200, y: 200, width: 200, height: 80))
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 200, y: 240)))
  view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 150, y: 240)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 150, y: 240)))
  #expect(view.markBoundsForTesting.last == CGRect(x: 150, y: 200, width: 250, height: 80))

  // Draw an ellipse, hover top-middle handle, resize it, and clamp to selection.
  try button("ellipse").performClick(nil)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 420, y: 280)))
  view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 320, y: 200)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 320, y: 200)))
  view.mouseMoved(with: try event(.mouseMoved, CGPoint(x: 370, y: 280)))
  #expect(NSCursor.current == NSCursor.resizeUpDown)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 370, y: 280)))
  view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 370, y: 360)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 370, y: 360)))
  #expect(view.markBoundsForTesting.last == CGRect(x: 320, y: 200, width: 100, height: 160))
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 420, y: 360)))
  view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 700, y: 500)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 700, y: 500)))
  let clampedEllipse = try #require(view.markBoundsForTesting.last)
  #expect(abs(clampedEllipse.minX - 320) < 0.001)
  #expect(abs(clampedEllipse.minY - 200) < 0.001)
  #expect(abs(clampedEllipse.width - 280) < 0.001)
  #expect(abs(clampedEllipse.height - 250) < 0.001)
}

@MainActor @Test func annotationTextStaysCenteredAndStillDuringMarkedInput() throws {
  _ = NSApplication.shared
  let window = NSWindow(
    contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
    backing: .buffered, defer: false)
  let view = SelectionView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
  window.contentView = view
  let bitmap = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 600,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  view.frozenFrame = bitmap.cgImage
  view.screenFrame = view.bounds
  view.scale = 1
  func event(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks,
        pressure: 1)
    )
  }
  func button(_ name: String) throws -> NSButton {
    try #require(
      view.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first {
        $0.identifier?.rawValue == name
      })
  }

  // Narrow selection (< minWidth) still constrains the text field inside selection.
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 100, y: 150)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 140, y: 230)))
  try button("text").performClick(nil)
  view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 120, y: 190)))
  view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 120, y: 190)))
  let editor = try #require(view.subviews.compactMap { $0 as? NSTextView }.first)
  #expect(view.selection.contains(editor.frame))
  #expect(editor.alignment == .center)
  let initialFrame = editor.frame
  editor.setMarkedText(
    "輸入法組字中的長文字", selectedRange: NSRange(location: 8, length: 0),
    replacementRange: NSRange(location: NSNotFound, length: 0))
  #expect(editor.hasMarkedText())
  view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
  #expect(editor.frame == initialFrame)
  editor.unmarkText()

  // Multi-line overflow and font-size increase stay inside selection.
  editor.string = "line1\nline2\nline3\nline4\nline5\nline6\nline7"
  view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
  #expect(view.selection.contains(editor.frame))

  let slider = try #require(view.subviews.flatMap(\.subviews).compactMap { $0 as? NSSlider }.first)
  slider.doubleValue = 36
  NSApp.sendAction(try #require(slider.action), to: slider.target, from: slider)
  #expect(view.selection.contains(editor.frame))

  let expectedOrigin = CGPoint(
    x: editor.frame.minX + editor.textContainerInset.width,
    y: editor.frame.minY + editor.textContainerInset.height)
  #expect(view.textView(editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
  #expect(view.subviews.compactMap { $0 as? NSTextView }.isEmpty)
  let committedBounds = try #require(view.textBoundsForTesting.first)
  #expect(committedBounds.origin == expectedOrigin)
  #expect(view.selection.contains(committedBounds))
  let existingText = CGPoint(x: committedBounds.midX, y: committedBounds.midY)
  view.mouseMoved(with: try event(.mouseMoved, existingText))
  #expect(NSCursor.current == .openHand)
  view.mouseDown(with: try event(.leftMouseDown, existingText, clicks: 2))
  view.mouseUp(with: try event(.leftMouseUp, existingText, clicks: 2))
  #expect(view.subviews.compactMap { $0 as? NSTextView }.isEmpty)
  #expect(view.textBoundsForTesting == [committedBounds])
}

@MainActor private func makeStripedBitmap(width: Int = 800, height: Int = 600) throws -> CGImage {
  let bitmap = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = context
  NSColor.white.setFill()
  NSRect(x: 0, y: 0, width: width, height: height).fill()
  NSColor.black.setFill()
  for x in stride(from: 0, to: width, by: 16) {
    NSRect(x: x, y: 0, width: 8, height: height).fill()
  }
  return try #require(bitmap.cgImage)
}

@MainActor private func pngData(_ image: CGImage?) -> Data? {
  image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
}

@MainActor private func testMouseEvent(
  _ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow
) -> NSEvent {
  NSEvent.mouseEvent(
    with: type, location: point, modifierFlags: [], timestamp: 0,
    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
    pressure: 1)!
}

@MainActor private func testKeyEvent(
  _ code: UInt16, flags: NSEvent.ModifierFlags = [], text: String = "", in window: NSWindow
) -> NSEvent {
  NSEvent.keyEvent(
    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
    windowNumber: window.windowNumber, context: nil, characters: text,
    charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
}

@MainActor private func testToolbarButton(_ id: String, in view: NSView) throws -> NSButton {
  try #require(
    view.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first {
      $0.identifier?.rawValue == id
    })
}

@MainActor private func testOptionButtons(in view: NSView) -> [NSButton] {
  guard let options = view.subviews.compactMap({ $0 as? NSVisualEffectView }).dropFirst().first
  else { return [] }
  return options.subviews.compactMap { $0 as? NSButton }
}

@MainActor @Test func keyboardDeleteRemovesAllAnnotationTypesAndUndo() throws {
  _ = NSApplication.shared
  let panel = SelectionPanel(
    contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  let view = SelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
  panel.contentView = view
  panel.makeFirstResponder(view)
  view.screenFrame = view.bounds
  view.frozenFrame = try makeStripedBitmap()
  let baseline = try #require(pngData(view.exportFrame()))

  view.mouseDown(with: testMouseEvent(.leftMouseDown, CGPoint(x: 100, y: 150), in: panel))
  view.mouseUp(with: testMouseEvent(.leftMouseUp, CGPoint(x: 650, y: 500), in: panel))

  struct ShapeCase {
    let tool: String
    let modeIndex: Int?
    let expectedKind: String
    let keyCode: UInt16
    let flags: NSEvent.ModifierFlags
    let hitPoint: CGPoint
  }
  let shapeCases: [ShapeCase] = [
    ShapeCase(
      tool: "rect", modeIndex: nil, expectedKind: "rect", keyCode: 51, flags: [],
      hitPoint: CGPoint(x: 200, y: 290)),
    ShapeCase(
      tool: "ellipse", modeIndex: nil, expectedKind: "ellipse", keyCode: 117,
      flags: [.function, .numericPad], hitPoint: CGPoint(x: 200, y: 290)),
    ShapeCase(
      tool: "arrow", modeIndex: 1, expectedKind: "arrow", keyCode: 51, flags: [],
      hitPoint: CGPoint(x: 290, y: 290)),
    ShapeCase(
      tool: "arrow", modeIndex: 0, expectedKind: "arrowFilled", keyCode: 117, flags: [.function],
      hitPoint: CGPoint(x: 290, y: 290)),
    ShapeCase(
      tool: "pen", modeIndex: nil, expectedKind: "pen", keyCode: 51, flags: [],
      hitPoint: CGPoint(x: 340, y: 310)),
    ShapeCase(
      tool: "mosaic", modeIndex: 0, expectedKind: "mosaic", keyCode: 117,
      flags: [.function, .numericPad], hitPoint: CGPoint(x: 340, y: 310)),
    ShapeCase(
      tool: "mosaic", modeIndex: 1, expectedKind: "mosaicRect", keyCode: 51, flags: [],
      hitPoint: CGPoint(x: 290, y: 290)),
  ]

  for entry in shapeCases {
    let toolButton = try testToolbarButton(entry.tool, in: view)
    #expect(toolButton.refusesFirstResponder)
    if (toolButton.accessibilityValue() as? String) != "1" {
      toolButton.performClick(nil)
    }
    if let modeIndex = entry.modeIndex {
      let modeBtn = try #require(testOptionButtons(in: view).first { $0.tag == modeIndex })
      #expect(modeBtn.refusesFirstResponder)
      modeBtn.performClick(nil)
    }
    if let slider = view.subviews.flatMap(\.subviews).compactMap({ $0 as? NSSlider }).first {
      #expect(slider.refusesFirstResponder)
      slider.doubleValue = 5
      NSApp.sendAction(try #require(slider.action), to: slider.target, from: slider)
    }
    view.mouseDown(with: testMouseEvent(.leftMouseDown, CGPoint(x: 200, y: 220), in: panel))
    view.mouseDragged(with: testMouseEvent(.leftMouseDragged, CGPoint(x: 340, y: 310), in: panel))
    view.mouseDragged(with: testMouseEvent(.leftMouseDragged, CGPoint(x: 380, y: 360), in: panel))
    view.mouseUp(with: testMouseEvent(.leftMouseUp, CGPoint(x: 380, y: 360), in: panel))
    #expect(view.markKindsForTesting == [entry.expectedKind])
    let withMark = try #require(pngData(view.exportFrame()))
    #expect(withMark != baseline)

    // Command+Delete must not delete the annotation.
    let cmdDelete = testKeyEvent(entry.keyCode, flags: .command, in: panel)
    if panel.isKeyWindow { panel.sendEvent(cmdDelete) } else { view.keyDown(with: cmdDelete) }
    #expect(view.markKindsForTesting == [entry.expectedKind])

    // Interact with a color swatch when visible, then delete via Backspace / Fn+Delete.
    if let colorBtn = testOptionButtons(in: view).first(where: { $0.frame.width == 28 }) {
      #expect(colorBtn.refusesFirstResponder)
      colorBtn.performClick(nil)
    }
    let delEvent = testKeyEvent(entry.keyCode, flags: entry.flags, in: panel)
    if panel.isKeyWindow { panel.sendEvent(delEvent) } else { view.keyDown(with: delEvent) }
    #expect(view.markBoundsForTesting.isEmpty)
    #expect(try #require(pngData(view.exportFrame())) == baseline)

    try testToolbarButton("undo", in: view).performClick(nil)
    #expect(view.markKindsForTesting == [entry.expectedKind])
    #expect(try #require(pngData(view.exportFrame())) == withMark)

    // Select again and delete while dragging to ensure transient state cleanup prevents OOB crash.
    let hit = entry.hitPoint
    view.mouseDown(with: testMouseEvent(.leftMouseDown, hit, in: panel))
    #expect(view.selectedMarkIndexForTesting == 0)
    view.mouseDragged(
      with: testMouseEvent(.leftMouseDragged, CGPoint(x: hit.x + 15, y: hit.y + 15), in: panel))
    let midDragDel = testKeyEvent(entry.keyCode, flags: entry.flags, in: panel)
    if panel.isKeyWindow { panel.sendEvent(midDragDel) } else { view.keyDown(with: midDragDel) }
    view.mouseDragged(
      with: testMouseEvent(.leftMouseDragged, CGPoint(x: hit.x + 30, y: hit.y + 30), in: panel))
    view.mouseUp(
      with: testMouseEvent(.leftMouseUp, CGPoint(x: hit.x + 30, y: hit.y + 30), in: panel))
    #expect(view.markBoundsForTesting.isEmpty)
  }

  // Selected text annotation is deleted by Forward Delete, restored by Undo, and deleted by Backspace.
  try testToolbarButton("text", in: view).performClick(nil)
  view.mouseDown(with: testMouseEvent(.leftMouseDown, CGPoint(x: 300, y: 300), in: panel))
  view.mouseUp(with: testMouseEvent(.leftMouseUp, CGPoint(x: 300, y: 300), in: panel))
  let editor = try #require(view.subviews.compactMap { $0 as? NSTextView }.first)
  editor.string = "Delete Me"
  view.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
  #expect(view.textView(editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
  #expect(view.textBoundsForTesting.count == 1)
  let withText = try #require(pngData(view.exportFrame()))
  #expect(withText != baseline)

  let forwardDelete = testKeyEvent(117, flags: [.function, .numericPad], in: panel)
  if panel.isKeyWindow {
    panel.sendEvent(forwardDelete)
  } else {
    view.keyDown(with: forwardDelete)
  }
  #expect(view.textBoundsForTesting.isEmpty)
  #expect(try #require(pngData(view.exportFrame())) == baseline)
  try testToolbarButton("undo", in: view).performClick(nil)
  #expect(view.textBoundsForTesting.count == 1)
  #expect(try #require(pngData(view.exportFrame())) == withText)

  let textBounds = try #require(view.textBoundsForTesting.first)
  let textCenter = CGPoint(x: textBounds.midX, y: textBounds.midY)
  view.mouseDown(with: testMouseEvent(.leftMouseDown, textCenter, in: panel))
  view.mouseUp(with: testMouseEvent(.leftMouseUp, textCenter, in: panel))
  #expect(view.selectedTextIndexForTesting == 0)
  if let colorBtn = testOptionButtons(in: view).first(where: { $0.frame.width == 28 }) {
    colorBtn.performClick(nil)
  }
  let backspace = testKeyEvent(51, in: panel)
  if panel.isKeyWindow { panel.sendEvent(backspace) } else { view.keyDown(with: backspace) }
  #expect(view.textBoundsForTesting.isEmpty)
}

@MainActor @Test func deleteDuringActiveTextEditingEditsTextWithoutRemovingAnnotations() throws {
  _ = NSApplication.shared
  let panel = SelectionPanel(
    contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  let view = SelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
  panel.contentView = view
  panel.makeFirstResponder(view)
  view.screenFrame = view.bounds
  view.frozenFrame = try makeStripedBitmap()

  view.mouseDown(with: testMouseEvent(.leftMouseDown, CGPoint(x: 100, y: 150), in: panel))
  view.mouseUp(with: testMouseEvent(.leftMouseUp, CGPoint(x: 600, y: 450), in: panel))

  // Add a rectangle first so we can verify it survives active text editing deletes.
  try testToolbarButton("rect", in: view).performClick(nil)
  view.mouseDown(with: testMouseEvent(.leftMouseDown, CGPoint(x: 150, y: 200), in: panel))
  view.mouseDragged(with: testMouseEvent(.leftMouseDragged, CGPoint(x: 250, y: 280), in: panel))
  view.mouseUp(with: testMouseEvent(.leftMouseUp, CGPoint(x: 250, y: 280), in: panel))
  #expect(view.markBoundsForTesting.count == 1)

  try testToolbarButton("text", in: view).performClick(nil)
  view.mouseDown(with: testMouseEvent(.leftMouseDown, CGPoint(x: 400, y: 300), in: panel))
  view.mouseUp(with: testMouseEvent(.leftMouseUp, CGPoint(x: 400, y: 300), in: panel))
  let editor = try #require(view.subviews.compactMap { $0 as? NSTextView }.first)
  editor.string = "abcd"
  editor.setSelectedRange(NSRange(location: 2, length: 0))

  // Neither handleDeleteKeyEvent nor direct keyDown may delete annotations while editing text.
  let backspace = testKeyEvent(51, text: "\u{7f}", in: panel)
  let forwardDelete = testKeyEvent(117, flags: [.function], text: "\u{f728}", in: panel)
  #expect(!view.handleDeleteKeyEvent(backspace))
  #expect(!view.handleDeleteKeyEvent(forwardDelete))
  view.keyDown(with: backspace)
  view.keyDown(with: forwardDelete)
  #expect(view.markBoundsForTesting.count == 1)
  #expect(view.subviews.compactMap { $0 as? NSTextView }.count == 1)

  // Slider adjustment while typing keeps textEditor as firstResponder and edits text normally.
  if let slider = view.subviews.flatMap(\.subviews).compactMap({ $0 as? NSSlider }).first {
    slider.doubleValue = 24
    NSApp.sendAction(try #require(slider.action), to: slider.target, from: slider)
    #expect(panel.firstResponder === editor)
  }
  editor.deleteBackward(nil)
  editor.deleteForward(nil)
  #expect(editor.string == "ad")
  #expect(view.markBoundsForTesting.count == 1)
}

@MainActor private func closedPolygonVertices(of path: NSBezierPath) -> [CGPoint] {
  var vertices: [CGPoint] = []
  var pts = [NSPoint](repeating: .zero, count: 3)
  var closed = false
  for index in 0..<path.elementCount {
    let type = path.element(at: index, associatedPoints: &pts)
    switch type {
    case .moveTo:
      if !closed { vertices.append(pts[0]) }
    case .lineTo:
      if !closed { vertices.append(pts[0]) }
    case .closePath:
      closed = true
    default:
      break
    }
  }
  return closed ? vertices : []
}

@MainActor @Test func arrowHeadsGrowUniformlyAndStopAtTheirSizeLimits() {
  func arrow(length: CGFloat, large: Bool) -> NSBezierPath {
    SelectionView.arrowPath(start: .zero, end: CGPoint(x: length, y: 0), width: 3, large: large)
  }

  let filledWidths = [80.0, 160, 240].map { arrow(length: $0, large: true).bounds.height }
  #expect(filledWidths[0] > 0)
  #expect(abs(filledWidths[1] - filledWidths[0] * 2) < 0.001)
  #expect(abs(filledWidths[2] - filledWidths[0] * 3) < 0.001)
  let mediumFilled = arrow(length: 240, large: true)
  let longFilled = arrow(length: 600, large: true)
  let longerFilled = arrow(length: 900, large: true)
  #expect(mediumFilled.bounds.height < longFilled.bounds.height)
  #expect(longFilled.bounds.height == longerFilled.bounds.height)
  #expect(longFilled.bounds.width < longerFilled.bounds.width)
  let narrowTail = closedPolygonVertices(of: mediumFilled)[0].y
  let fullSizeTail = closedPolygonVertices(of: longFilled)[0].y
  #expect(narrowTail < fullSizeTail)
  #expect(fullSizeTail == closedPolygonVertices(of: longerFilled)[0].y)

  let shortOpen = arrow(length: 20, large: false)
  let mediumOpen = arrow(length: 40, large: false)
  let longOpen = arrow(length: 80, large: false)
  #expect(abs(mediumOpen.bounds.height - shortOpen.bounds.height * 2) < 0.001)
  #expect(shortOpen.lineWidth < longOpen.lineWidth)
  #expect(longOpen.lineWidth == 3)
  #expect(longOpen.bounds.height == arrow(length: 160, large: false).bounds.height)
}

@MainActor @Test func largeArrowGeometryHitTestingHandlesAndExport() throws {
  _ = NSApplication.shared
  defer { NSCursor.arrow.set() }
  // 1. A closed polygon with a fine tail, widening shaft, and a broad triangular head.
  let start = CGPoint(x: 40, y: 40)
  let end = CGPoint(x: 360, y: 260)
  let largePath = SelectionView.arrowPath(start: start, end: end, width: 4, large: true)
  let vertices = closedPolygonVertices(of: largePath)
  #expect(vertices.count == 7)
  let len = hypot(end.x - start.x, end.y - start.y)
  let ux = (end.x - start.x) / len
  let uy = (end.y - start.y) / len
  let nx = -uy
  let ny = ux
  func proj(_ p: CGPoint) -> (along: CGFloat, perp: CGFloat) {
    let dx = p.x - start.x
    let dy = p.y - start.y
    return (dx * ux + dy * uy, dx * nx + dy * ny)
  }
  let tailTop = proj(vertices[0])
  let notchTop = proj(vertices[1])
  let barbTop = proj(vertices[2])
  let tip = vertices[3]
  let barbBot = proj(vertices[4])
  let notchBot = proj(vertices[5])
  let tailBot = proj(vertices[6])
  #expect(hypot(tip.x - end.x, tip.y - end.y) < 0.001)
  // Tail sits at the start and remains visibly thinner than the neck.
  #expect(abs(tailTop.along) < 0.001)
  #expect(abs(tailBot.along) < 0.001)
  let tailWidth = hypot(vertices[0].x - vertices[6].x, vertices[0].y - vertices[6].y)
  let neckWidth = hypot(vertices[1].x - vertices[5].x, vertices[1].y - vertices[5].y)
  let headWidth = hypot(vertices[2].x - vertices[4].x, vertices[2].y - vertices[4].y)
  #expect(tailWidth > 0)
  #expect(tailWidth < neckWidth * 0.25)
  #expect(headWidth > 2 * neckWidth)
  // Both shoulders sweep back toward the tail instead of meeting the shaft at a right angle.
  let headLength = len - barbTop.along
  let shoulderSweep = notchTop.along - barbTop.along
  #expect(shoulderSweep > headLength * 0.1)
  #expect(shoulderSweep < headLength * 0.2)
  #expect(abs((notchBot.along - barbBot.along) - shoulderSweep) < 0.001)
  #expect(notchTop.perp > 0)
  #expect(barbTop.perp > notchTop.perp)
  #expect(abs(notchTop.perp + notchBot.perp) < 0.001)
  #expect(abs(barbTop.perp + barbBot.perp) < 0.001)
  #expect(abs(tailTop.perp + tailBot.perp) < 0.001)

  // A short thick arrow keeps its taper without inverting.
  let shortThick = SelectionView.arrowPath(
    start: CGPoint(x: 0, y: 0), end: CGPoint(x: 20, y: 0), width: 12, large: true)
  let shortVerts = closedPolygonVertices(of: shortThick)
  #expect(shortVerts.count == 7)
  #expect(shortVerts[0].y > 0)
  #expect(shortVerts[1].y > 0)
  #expect(shortVerts[2].y > shortVerts[1].y)
  #expect(shortVerts[0].y < shortVerts[1].y)

  // Zero-length arrow produces empty path.
  #expect(SelectionView.arrowPath(start: start, end: start, width: 3, large: true).isEmpty)

  // 2. Interactive workflow: draw, hit-test, endpoint drag, body drag, mode toggle, and export.
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
    backing: .buffered, defer: false)
  let view = SelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
  window.contentView = view
  view.screenFrame = view.bounds
  let bitmap = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 600,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  let ctx = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = ctx
  NSColor.white.setFill()
  view.bounds.fill()
  NSGraphicsContext.restoreGraphicsState()
  view.frozenFrame = bitmap.cgImage
  let blankPNG = try #require(pngData(view.exportFrame()))

  func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
        pressure: 1))
  }
  func button(_ id: String) throws -> NSButton {
    try #require(
      view.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first {
        $0.identifier?.rawValue == id
      })
  }
  func modeButton(_ tag: Int) throws -> NSButton {
    let options = try #require(view.subviews.compactMap { $0 as? NSVisualEffectView }.last)
    return try #require(options.subviews.compactMap { $0 as? NSButton }.first { $0.tag == tag })
  }

  view.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 100, y: 150)))
  view.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 650, y: 500)))
  try button("arrow").performClick(nil)
  try modeButton(0).performClick(nil)  // 大头

  view.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 200, y: 240)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 420, y: 380)))
  view.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 420, y: 380)))
  #expect(view.markKindsForTesting == ["arrowFilled"])
  let ep0 = try #require(view.arrowEndpointsForTesting.first ?? nil)
  #expect(ep0.start == CGPoint(x: 200, y: 240))
  #expect(ep0.end == CGPoint(x: 420, y: 380))

  // Hit-testing succeeds on head interior, shaft midpoint, and narrow tail start, and misses outside.
  #expect(view.hitMarkForTesting(at: CGPoint(x: 400, y: 367)) == 0)
  #expect(view.hitMarkForTesting(at: CGPoint(x: 310, y: 310)) == 0)
  #expect(view.hitMarkForTesting(at: CGPoint(x: 200, y: 240)) == 0)
  #expect(view.hitMarkForTesting(at: CGPoint(x: 150, y: 450)) == nil)

  // Export renders the filled arrow visibly.
  let exported = try #require(view.exportFrame())
  #expect(try #require(pngData(exported)) != blankPNG)
  let exportedRep = NSBitmapImageRep(cgImage: exported)
  let midColor = try #require(exportedRep.colorAt(x: 310, y: 600 - 310))
  #expect(midColor.redComponent > 0.7 && midColor.greenComponent < 0.4)

  // Dragging endpoint onto fixed point keeps valid arrow; dragging out updates endpoints.
  view.mouseMoved(with: try mouse(.mouseMoved, CGPoint(x: 420, y: 380)))
  view.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 420, y: 380)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 200, y: 240)))
  #expect(!view.markBoundsForTesting[0].isEmpty)
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 460, y: 240)))
  view.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 460, y: 240)))
  let ep1 = try #require(view.arrowEndpointsForTesting.first ?? nil)
  #expect(ep1.start == CGPoint(x: 200, y: 240))
  #expect(ep1.end == CGPoint(x: 460, y: 240))

  // Translating arrow body updates both path and endpoints.
  view.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 330, y: 240)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 350, y: 260)))
  view.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 350, y: 260)))
  let ep2 = try #require(view.arrowEndpointsForTesting.first ?? nil)
  #expect(ep2.start == CGPoint(x: 220, y: 260))
  #expect(ep2.end == CGPoint(x: 480, y: 260))

  // Mode toggle switches between arrowFilled and arrow while preserving endpoints.
  try modeButton(1).performClick(nil)
  #expect(view.markKindsForTesting == ["arrow"])
  let ep3 = try #require(view.arrowEndpointsForTesting.first ?? nil)
  #expect(ep3.start == CGPoint(x: 220, y: 260))
  #expect(ep3.end == CGPoint(x: 480, y: 260))
}

@MainActor @Test func closedLoopPenStrokeIsNotDiscardedAndDraftClampsToSelection() throws {
  _ = NSApplication.shared
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless,
    backing: .buffered, defer: false)
  let view = SelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
  window.contentView = view
  view.screenFrame = view.bounds
  view.frozenFrame = try makeStripedBitmap()
  var completed = false
  view.complete = { if case .success = $0 { completed = true } }

  func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
        pressure: 1))
  }
  func button(_ id: String) throws -> NSButton {
    try #require(
      view.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first {
        $0.identifier?.rawValue == id
      })
  }

  view.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 100, y: 150)))
  view.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 500, y: 450)))

  // Closed loop returning to exact start point must be retained.
  try button("pen").performClick(nil)
  view.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 250, y: 250)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 320, y: 310)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 250, y: 250)))
  view.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 250, y: 250)))
  #expect(view.markKindsForTesting == ["pen"])

  // Tiny 2pt-step closed loop whose points never leave a 2pt radius is still retained via cumulative travel.
  view.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 200, y: 200)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 202, y: 200)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 202, y: 202)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 200, y: 202)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 200, y: 200)))
  view.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 200, y: 200)))
  #expect(view.markKindsForTesting == ["pen", "pen"])

  // Draft drawn beyond selection edge clamps inside selection.
  try button("rect").performClick(nil)
  view.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 300, y: 300)))
  view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 750, y: 550)))
  view.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 750, y: 550)))
  #expect(view.selection.contains(try #require(view.markBoundsForTesting.last)))

  // Numpad Enter (keyCode 76) confirms selection.
  let numpadEnter = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [.numericPad], timestamp: 0,
      windowNumber: window.windowNumber, context: nil, characters: "\r",
      charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 76))
  view.keyDown(with: numpadEnter)
  #expect(completed)
}
