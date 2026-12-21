import AppKit
import CoreText
import DevBarCore
import SwiftUI

enum ClipboardDragDeletePolicy {
  static func isDeleteTarget(at screenPoint: NSPoint, menuFrames: [NSRect]) -> Bool {
    menuFrames.contains { $0.contains(screenPoint) }
  }

  static func shouldDelete(
    deletionPerformed: Bool, operation: NSDragOperation, screenPoint: NSPoint,
    menuFrames: [NSRect]
  ) -> Bool {
    deletionPerformed
      || (operation.isEmpty && isDeleteTarget(at: screenPoint, menuFrames: menuFrames))
  }
}

@MainActor
func clipboardDraggingItems(
  entries: [any NSPasteboardWriting], image: NSImage, local: NSPoint, hotspot: NSPoint
) -> [NSDraggingItem] {
  entries.enumerated().map { index, entry in
    let item = NSDraggingItem(pasteboardWriter: entry)
    if index == 0 {
      item.setDraggingFrame(
        NSRect(
          x: local.x - hotspot.x, y: local.y - hotspot.y,
          width: image.size.width, height: image.size.height), contents: image)
    } else {
      item.setDraggingFrame(NSRect(x: local.x, y: local.y, width: 1, height: 1), contents: nil)
    }
    return item
  }
}

enum ClipboardRowHoverZone {
  /// Only the leading half of a clipboard cell triggers hover preview; the trailing half stays quiet for dragging.
  static func allowsPreview(localX: CGFloat, width: CGFloat) -> Bool {
    guard width > 0 else { return false }
    return localX >= 0 && localX < width * 0.5
  }
}

/// AppKit supplies one dragging item per file; a single SwiftUI provider would lose extra URLs.
struct ClipboardDragView: NSViewRepresentable {
  let payloads: [ClipboardPayload]
  let cardContent: ClipCardContent
  let scheme: ColorScheme
  let onClick: () -> Void
  let onRightClick: () -> Void
  let onDelete: () -> Void
  let onHover: (Bool) -> Void
  let onPreviewHover: (Bool) -> Void
  let onDragging: @MainActor @Sendable (Bool) -> Void

  func makeNSView(context: Context) -> DragSource { DragSource() }
  func updateNSView(_ view: DragSource, context: Context) {
    view.payloads = payloads
    view.cardContent = cardContent
    view.scheme = scheme
    view.onClick = onClick
    view.onRightClick = onRightClick
    view.onDelete = onDelete
    view.onHover = onHover
    view.onPreviewHover = onPreviewHover
    view.onDragging = onDragging
  }

  final class DragSource: NSView, NSDraggingSource {
    var payloads: [ClipboardPayload] = []
    var cardContent = ClipCardContent()
    var scheme: ColorScheme = .light
    var onClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    var onDelete: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var onPreviewHover: ((Bool) -> Void)?
    var onDragging: (@MainActor @Sendable (Bool) -> Void)?
    private var origin: NSPoint?
    private var dragging = false
    private var previewHovered = false
    private var deleteZones: [NSPanel] = []
    private var menuFrames: [NSRect] = []
    private var deleteHover = false
    private var deletionPerformed = false
    // Keep the provider alive after drag end while Finder receives its promised file.
    private var promisedFile: ClipboardDragFile?

    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      for area in trackingAreas { removeTrackingArea(area) }
      addTrackingArea(
        NSTrackingArea(
          rect: .zero,
          options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
          owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
      onHover?(true)
      updatePreviewHover(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
      updatePreviewHover(with: event)
    }

    override func mouseExited(with event: NSEvent) {
      onHover?(false)
      setPreviewHovered(false)
    }

    private func updatePreviewHover(with event: NSEvent) {
      let local = convert(event.locationInWindow, from: nil)
      let allows = ClipboardRowHoverZone.allowsPreview(localX: local.x, width: bounds.width)
      setPreviewHovered(allows)
    }

    private func setPreviewHovered(_ value: Bool) {
      guard previewHovered != value else { return }
      previewHovered = value
      onPreviewHover?(value)
    }

    override func rightMouseDown(with event: NSEvent) {
      setPreviewHovered(false)
      onRightClick?()
    }

    override func mouseDown(with event: NSEvent) {
      origin = event.locationInWindow
      dragging = false
    }

    override func mouseUp(with event: NSEvent) {
      if !dragging { onClick?() }
      origin = nil
    }

    override func mouseDragged(with event: NSEvent) {
      guard !dragging, let origin,
        hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) >= 4
      else { return }
      let promise = ClipboardDragFile(payloads: payloads)
      let entries: [any NSPasteboardWriting] =
        promise.map { [$0] } ?? ClipboardController.pasteboardItems(payloads: payloads)
      guard !entries.isEmpty else { return }
      let card = DragCardImage.make(cardContent, scheme: scheme)
      let local = convert(event.locationInWindow, from: nil)
      let items = clipboardDraggingItems(
        entries: entries, image: card.image, local: local, hotspot: card.hotspot)
      promisedFile = promise
      dragging = true
      onDragging?(true)
      deleteHover = false
      deletionPerformed = false
      showDeleteZones()
      let session = beginDraggingSession(with: items, event: event, source: self)
      session.animatesToStartingPositionsOnCancelOrFail = false
    }

    private func showDeleteZones() {
      let thickness = NSStatusBar.system.thickness
      menuFrames = NSScreen.screens.map { screen in
        NSRect(
          x: screen.frame.minX, y: screen.frame.maxY - thickness,
          width: screen.frame.width, height: thickness)
      }
      deleteZones = menuFrames.map { menuFrame in
        let frame = menuFrame
        let panel = NSPanel(
          contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
          backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = ClipboardDeleteDropView(frame: NSRect(origin: .zero, size: frame.size))
        view.canDelete = { [weak self] in self?.deleteHover ?? false }
        view.onDelete = { [weak self] in
          guard let self else { return }
          self.deletionPerformed = true
          self.onDelete?()
        }
        panel.contentView = view
        panel.orderFrontRegardless()
        return panel
      }
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
      let hovered = isDeleteTarget(at: screenPoint)
      guard hovered != deleteHover else { return }
      deleteHover = hovered
      session.enumerateDraggingItems(
        options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]
      ) { item, index, _ in
        guard index == 0 else { return }
        let card = DragCardImage.make(
          self.cardContent, scheme: self.scheme, deleteHover: hovered)
        item.setDraggingFrame(item.draggingFrame, contents: card.image)
      }
    }

    func draggingSession(
      _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation { .copy }

    func draggingSession(
      _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
      let shouldDelete = ClipboardDragDeletePolicy.shouldDelete(
        deletionPerformed: deletionPerformed, operation: operation, screenPoint: screenPoint,
        menuFrames: menuFrames)
      for panel in deleteZones { panel.orderOut(nil) }
      deleteZones.removeAll()
      menuFrames.removeAll()
      deleteHover = false
      dragging = false
      if shouldDelete {
        if !deletionPerformed { onDelete?() }
        deletionPerformed = false
        onDragging?(false)
        return
      }
      deletionPerformed = false
      // Finder can request the promised file after the drag session has ended.
      if operation.isEmpty && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
        let window
      {
        let target = window.convertToScreen(convert(bounds, to: nil))
        let card = DragCardImage.make(cardContent, scheme: scheme)
        let pointer = NSEvent.mouseLocation
        let start = NSRect(
          x: pointer.x - card.hotspot.x, y: pointer.y - card.hotspot.y,
          width: card.image.size.width, height: card.image.size.height)
        let ghost = NSPanel(
          contentRect: start, styleMask: [.borderless, .nonactivatingPanel],
          backing: .buffered, defer: false)
        ghost.level = .popUpMenu
        ghost.backgroundColor = .clear
        ghost.isOpaque = false
        ghost.hasShadow = false
        ghost.ignoresMouseEvents = true
        ghost.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let image = NSImageView(frame: NSRect(origin: .zero, size: start.size))
        image.image = card.image
        image.imageScaling = .scaleAxesIndependently
        image.autoresizingMask = [.width, .height]
        ghost.contentView = image
        ghost.orderFrontRegardless()
        // Capture the callback strongly: SwiftUI may tear this view down mid-animation, and a
        // weak self would leave the row hidden (opacity 0) forever.
        let finish = onDragging
        NSAnimationContext.runAnimationGroup { context in
          context.duration = 0.2
          context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          ghost.animator().setFrame(target, display: true)
          ghost.animator().alphaValue = 0
        } completionHandler: {
          MainActor.assumeIsolated {
            ghost.orderOut(nil)
            finish?(false)
          }
        }
      } else {
        onDragging?(false)
      }
    }

    private func isDeleteTarget(at screenPoint: NSPoint) -> Bool {
      ClipboardDragDeletePolicy.isDeleteTarget(at: screenPoint, menuFrames: menuFrames)
    }
  }
}

/// Exists only during a clipboard drag, so dropping in the menu bar is explicit and cancellable.
@MainActor final class ClipboardDeleteDropView: NSView {
  var onDelete: (() -> Void)?
  var canDelete: (() -> Bool)?
  override init(frame: NSRect) {
    super.init(frame: frame)
    registerForDraggedTypes([
      .fileURL, .string, .png, .tiff, .rtf, .html,
      NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic"),
    ])
  }
  required init?(coder: NSCoder) { nil }
  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { .copy }
  override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { .copy }
  override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    canDelete?() == true
  }
  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    guard canDelete?() == true else { return false }
    onDelete?()
    return true
  }
}

@MainActor enum DragCardImage {
  static func make(
    _ content: ClipCardContent, scheme: ColorScheme,
    deleteHover: Bool = false
  ) -> (image: NSImage, hotspot: NSPoint) {
    make(
      title: content.title, subtitle: content.subtitle, fileCount: content.stack,
      thumbnail: content.icon, swatch: content.swatch, scheme: scheme,
      deleteHover: deleteHover, footer: content.note, multilineContent: content.multiline,
      tag: content.tag, isImageThumbnail: content.isImageThumbnail)
  }
  static func make(
    title: String, subtitle: String, fileCount: Int, thumbnail: NSImage?, swatch: NSColor?,
    scheme: ColorScheme, deleteHover: Bool = false,
    footer: String? = nil, multilineContent: Bool = false, tag: String? = nil,
    isImageThumbnail: Bool = false
  ) -> (image: NSImage, hotspot: NSPoint) {
    let displayTitle = DragCard.firstLine(title)
    let displaySubtitle = DragCard.firstLine(subtitle)
    let hasThumb = thumbnail != nil || swatch != nil
    let tagWidth = deleteHover ? 0 : tag.map { tagSize($0) } ?? 0
    let tagReserve = tagWidth > 0 ? tagWidth + 6 : 0
    let topRightReserve: CGFloat = deleteHover ? 28 : tagReserve
    let width =
      multilineContent
      ? DragCard.width(
        title: DragCard.firstLine(title), hasThumb: hasThumb,
        trailingAccessoryWidth: topRightReserve)
      : max(
        DragCard.width(
          title: displayTitle, hasThumb: hasThumb, trailingAccessoryWidth: topRightReserve),
        DragCard.width(title: displaySubtitle, hasThumb: hasThumb, trailingAccessoryWidth: 0))
    let card = NSSize(width: width, height: DragCard.height)
    let pad: CGFloat = 10
    let image = NSImage(size: NSSize(width: card.width + pad * 2, height: card.height + pad * 2))
    image.lockFocus()
    let bounds = NSRect(x: pad, y: pad, width: card.width, height: card.height)
    let path = NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10)
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -1)
    shadow.shadowBlurRadius = 6
    shadow.shadowColor =
      deleteHover
      ? NSColor.systemRed.withAlphaComponent(0.65)  // devbar:allow-color
      : NSColor(DesignTokens.textPrimary(scheme)).withAlphaComponent(0.18)
    if deleteHover { shadow.shadowBlurRadius = 12 }
    shadow.set()
    NSColor(DesignTokens.opaqueBackdrop(scheme)).setFill()
    path.fill()
    NSColor(DesignTokens.panelRaised(scheme)).setFill()
    path.fill()
    NSShadow().set()
    path.lineWidth = 0.5
    if deleteHover {
      NSColor.systemRed.setStroke()  // devbar:allow-color
    } else {
      NSColor(Color.blue).setStroke()  // devbar:allow-color
    }
    path.stroke()
    var textX = bounds.minX + 12
    if let swatch {
      let chip = NSRect(x: textX, y: bounds.midY - 8, width: 16, height: 16)
      swatch.setFill()
      NSBezierPath(roundedRect: chip, xRadius: 4, yRadius: 4).fill()
      textX += 24
    } else if let thumbnail {
      // Multiple files: up to three stacked copies of the first icon, front one fully opaque.
      let layers = min(max(fileCount, 1), 3)
      let side: CGFloat = layers > 1 ? 34 : 40
      for layer in (0..<layers).reversed() {
        let shift = CGFloat(layer) * 3
        let slot = NSRect(
          x: textX + shift, y: bounds.midY - 20 + (40 - side) - shift, width: side, height: side)
        let clip = NSBezierPath(roundedRect: slot, xRadius: 6, yRadius: 6)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        if isImageThumbnail {
          NSColor(DesignTokens.panelControl(scheme)).setFill()
          clip.fill()
        }
        let imageFrame =
          fileCount > 0 && !isImageThumbnail
          ? slot : DragCard.imageFillFrame(size: thumbnail.size, in: slot)
        thumbnail.draw(
          in: imageFrame, from: .zero, operation: .sourceOver, fraction: layer == 0 ? 1 : 0.45)
        NSGraphicsContext.restoreGraphicsState()
        if isImageThumbnail {
          NSColor(DesignTokens.lineBorder(scheme)).setStroke()
          clip.lineWidth = 0.5
          clip.stroke()
        }
      }
      textX += 48
    }
    let primary = NSColor(DesignTokens.textPrimary(scheme))
    let tertiary = NSColor(DesignTokens.textTertiary(scheme))
    let fullTextWidth = bounds.maxX - textX - 12
    let titleRect = NSRect(
      x: textX, y: bounds.midY + 1, width: max(0, fullTextWidth - topRightReserve), height: 16)
    if multilineContent {
      let textFont = NSFont.systemFont(ofSize: 12)
      let firstLineWidth = max(1, fullTextWidth - topRightReserve)
      let footerWidth =
        (footer?.isEmpty == false)
        ? min(fullTextWidth, max(44, textWidth(footer ?? "", font: .systemFont(ofSize: 11)) + 6))
        : 0
      let secondLineWidth =
        footerWidth > 0 ? max(1, fullTextWidth - footerWidth - 8) : fullTextWidth
      let lines = previewLines(
        title, firstLineWidth: firstLineWidth, secondLineWidth: secondLineWidth, font: textFont)
      draw(
        lines.first,
        in: NSRect(x: textX, y: bounds.midY + 1, width: firstLineWidth, height: 16),
        font: textFont, color: primary, lineBreak: .byClipping)
      if let second = lines.second {
        draw(
          second, in: NSRect(x: textX, y: bounds.midY - 15, width: secondLineWidth, height: 14),
          font: textFont, color: primary, lineBreak: .byClipping)
      }
    } else if !displayTitle.isEmpty {
      draw(
        displayTitle, in: titleRect, font: .systemFont(ofSize: 12), color: primary,
        lineBreak: .byTruncatingTail)
    }
    if multilineContent {
      if let footer {
        draw(
          footer,
          in: NSRect(x: textX, y: bounds.midY - 15, width: fullTextWidth, height: 14),
          font: .systemFont(ofSize: 11), color: tertiary,
          lineBreak: .byTruncatingTail, align: .right)
      }
    } else {
      draw(
        displaySubtitle,
        in: NSRect(x: textX, y: bounds.midY - 16, width: max(0, fullTextWidth), height: 14),
        font: .systemFont(ofSize: 11), color: tertiary, lineBreak: .byTruncatingTail)
    }
    if deleteHover {
      let iconRect = NSRect(x: bounds.maxX - 25, y: bounds.midY - 7, width: 14, height: 14)
      if let trash = NSImage(systemSymbolName: "trash", accessibilityDescription: nil) {
        let config = NSImage.SymbolConfiguration(paletteColors: [.systemRed])  // devbar:allow-color
        let redTrash = trash.withSymbolConfiguration(config) ?? trash
        redTrash.isTemplate = false
        redTrash.draw(in: iconRect)
      }
    } else if let tag, tagWidth > 0 {
      drawTag(tag, x: bounds.maxX - 12 - tagWidth, midY: bounds.midY + 9, scheme: scheme)
    }
    image.unlockFocus()
    return (image, NSPoint(x: pad + card.width, y: pad))
  }
  private static let tagFont = NSFont.systemFont(ofSize: 10, weight: .semibold)

  private static func tagSize(_ tag: String) -> CGFloat {
    tag.isEmpty ? 0 : ceil(textWidth(tag, font: tagFont)) + 10
  }

  /// Filled monochrome chip: a hairline outline washed out on glass.
  private static func drawTag(_ tag: String, x: CGFloat, midY: CGFloat, scheme: ColorScheme) {
    let primary = NSColor(DesignTokens.textPrimary(scheme))
    let rect = NSRect(x: x, y: midY - 8, width: tagSize(tag), height: 16)
    NSColor(DesignTokens.panelControl(scheme)).setFill()
    let shape = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
    shape.fill()
    NSColor(DesignTokens.lineBorder(scheme)).setStroke()
    shape.lineWidth = DesignTokens.strokeHairline
    let border = NSBezierPath(
      roundedRect: rect.insetBy(dx: shape.lineWidth / 2, dy: shape.lineWidth / 2),
      xRadius: 4, yRadius: 4)
    border.lineWidth = shape.lineWidth
    border.stroke()
    draw(
      tag, in: rect.offsetBy(dx: 0, dy: -1.5), font: tagFont,
      color: primary.withAlphaComponent(0.85), lineBreak: .byClipping, align: .center)
  }

  private static func draw(
    _ text: String, in rect: NSRect, font: NSFont, color: NSColor, lineBreak: NSLineBreakMode,
    align: NSTextAlignment = .left
  ) {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = lineBreak
    style.alignment = align
    (text as NSString).draw(
      in: rect,
      withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
  }

  private static func textWidth(_ text: String, font: NSFont) -> CGFloat {
    (text as NSString).size(withAttributes: [.font: font]).width
  }

  static func previewLines(
    _ text: String, firstLineWidth: CGFloat, secondLineWidth: CGFloat, font: NSFont
  ) -> (first: String, second: String?) {
    let characters = Array(text.prefix(320))
    var lines = ["", ""]
    var lineIndex = 0
    var truncated = false
    for (index, character) in characters.enumerated() {
      if character == "\n" || character == "\r" || character == "\r\n" {
        if lineIndex == 0 {
          lineIndex = 1
          continue
        }
        truncated = index + 1 < characters.count
        break
      }
      let piece = String(character)
      let candidate = lines[lineIndex] + piece
      let width = lineIndex == 0 ? firstLineWidth : secondLineWidth
      if !lines[lineIndex].isEmpty && textWidth(candidate, font: font) > width {
        guard lineIndex == 0 else {
          truncated = true
          break
        }
        lineIndex = 1
        lines[lineIndex] = piece
      } else {
        lines[lineIndex] = candidate
      }
    }
    if lineIndex == 0 { return (lines[0], nil) }
    if truncated {
      while !lines[1].isEmpty && textWidth(lines[1] + "…", font: font) > secondLineWidth {
        lines[1].removeLast()
      }
      lines[1] += "…"
    }
    return (lines[0], lines[1])
  }

  static func wrappedLines(
    _ text: String, firstLineWidth: CGFloat, lineWidth: CGFloat, font: NSFont
  ) -> [String] {
    let sample = DragCard.previewText(text).trimmingCharacters(in: .newlines)
    let source = sample as NSString
    let typesetter = CTTypesetterCreateWithAttributedString(
      NSAttributedString(string: sample, attributes: [.font: font]))
    var offset = 0
    var lines: [String] = []
    while offset < source.length && lines.count < 3 {
      let width = lines.isEmpty ? firstLineWidth : lineWidth
      let length = CTTypesetterSuggestLineBreak(typesetter, offset, width)
      guard length > 0 else { break }
      let line = source.substring(with: NSRange(location: offset, length: length))
      lines.append(String(line.reversed().drop(while: \.isWhitespace).reversed()))
      offset += length
    }
    if offset < source.length, var last = lines.popLast() {
      let width = lines.isEmpty ? firstLineWidth : lineWidth
      while !last.isEmpty && textWidth(last + "…", font: font) > width {
        last.removeLast()
      }
      lines.append(last + "…")
    }
    return lines
  }

  static let floatingPadding: CGFloat = 10
  static let floatingHeadroom: CGFloat = 20
  static let floatingCornerRadius: CGFloat = 12
  static let floatingBounds = NSRect(
    x: floatingPadding, y: floatingPadding, width: DragCard.floatingWidth,
    height: DragCard.floatingHeight)
  static let floatingFrame = NSRect(
    x: 0, y: 0, width: floatingBounds.maxX + floatingPadding,
    height: floatingBounds.maxY + floatingPadding + floatingHeadroom)

  static func floatingChrome(scheme: ColorScheme) -> NSImage {
    let image = NSImage(size: floatingFrame.size)
    image.lockFocus()
    let bounds = floatingBounds
    let strokeWidth: CGFloat = 0.5
    var path = NSBezierPath(
      roundedRect: bounds, xRadius: floatingCornerRadius, yRadius: floatingCornerRadius)
    if scheme == .dark {
      NSGraphicsContext.saveGraphicsState()
      let outside = NSBezierPath(rect: NSRect(origin: .zero, size: image.size))
      outside.append(path)
      outside.windingRule = .evenOdd
      outside.addClip()

      let white = NSColor(DesignTokens.textPrimary(scheme))
      // Only the shadow should reach the clip. Filling the path there leaks white at curved edges.
      let displacement = image.size.width
      let shadow = NSShadow()
      shadow.shadowOffset = NSSize(width: -displacement, height: 0)
      shadow.shadowBlurRadius = 6
      shadow.shadowColor = white.withAlphaComponent(0.30)
      shadow.set()
      white.setFill()
      NSBezierPath(
        roundedRect: bounds.offsetBy(dx: displacement, dy: 0),
        xRadius: floatingCornerRadius, yRadius: floatingCornerRadius
      ).fill()
      NSGraphicsContext.restoreGraphicsState()

      // Keep the stroke inside the rim so it does not stack on the halo at the corners.
      let inset = strokeWidth / 2
      let innerRadius = floatingCornerRadius - inset
      path = NSBezierPath(
        roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: innerRadius,
        yRadius: innerRadius)
    }
    path.lineWidth = strokeWidth
    NSColor(DesignTokens.lineBorder(scheme)).setStroke()
    path.stroke()

    FloatingClipboardDog.draw(on: bounds, scheme: scheme)
    image.unlockFocus()
    return image
  }

  static func floatingContent(
    title: String, subtitle: String, fileCount: Int, thumbnail: NSImage?, swatch: NSColor?,
    scheme: ColorScheme, multilineContent: Bool = false, tag: String? = nil,
    isImageThumbnail: Bool = false
  ) -> NSImage {
    let horizontalPad: CGFloat = 14
    let isImageCard = thumbnail != nil && fileCount == 0
    let isImageFileStack = thumbnail != nil && fileCount > 0 && isImageThumbnail
    let displayTitle =
      fileCount == 1
      ? String(title.prefix(while: { !$0.isNewline })) : DragCard.firstLine(title)
    let displaySubtitle = DragCard.firstLine(subtitle)
    let visibleTag = fileCount > 0 || swatch != nil || tag == "TXT" ? nil : tag
    let tagWidth = visibleTag.map { tagSize($0) } ?? 0
    let topRightReserve: CGFloat = tagWidth > 0 ? tagWidth + 8 : 0
    let leadingReserve: CGFloat =
      swatch != nil
      ? 26 : (isImageCard ? 72 : (isImageFileStack ? 64 : (thumbnail != nil ? 40 : 0)))
    let fullTextWidth = DragCard.floatingWidth - horizontalPad * 2 - leadingReserve
    let firstLineWidth = fullTextWidth - topRightReserve
    let wrapsText = multilineContent && swatch == nil && visibleTag != "URL"

    let bodyFont = NSFont.systemFont(ofSize: 12.5)
    let titleFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    let subtitleFont = NSFont.systemFont(ofSize: 11.5)
    let swatchFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    let singleLineFont = swatch == nil ? titleFont : swatchFont

    let lines =
      wrapsText
      ? wrappedLines(
        title, firstLineWidth: firstLineWidth, lineWidth: fullTextWidth,
        font: bodyFont)
      : []
    let lineHeight: CGFloat = 17
    let image = NSImage(size: floatingFrame.size)
    image.lockFocus()
    let bounds = floatingBounds

    var textX = bounds.minX + horizontalPad
    if let swatch {
      let chip = NSRect(x: textX, y: bounds.midY - 9, width: 18, height: 18)
      swatch.setFill()
      let chipPath = NSBezierPath(roundedRect: chip, xRadius: 5, yRadius: 5)
      chipPath.fill()
      NSColor(DesignTokens.lineBorder(scheme)).setStroke()
      chipPath.lineWidth = 0.5
      chipPath.stroke()
      textX += 26
    } else if isImageCard, let thumbnail {
      let side: CGFloat = 60
      let slot = NSRect(x: textX, y: bounds.midY - side / 2, width: side, height: side)
      let clip = NSBezierPath(roundedRect: slot, xRadius: 8, yRadius: 8)
      NSGraphicsContext.saveGraphicsState()
      clip.addClip()
      NSColor(DesignTokens.panelControl(scheme)).setFill()
      clip.fill()
      let imageFrame = DragCard.imageFitFrame(size: thumbnail.size, in: slot)
      thumbnail.draw(in: imageFrame, from: .zero, operation: .sourceOver, fraction: 1)
      NSGraphicsContext.restoreGraphicsState()
      NSColor(DesignTokens.lineBorder(scheme)).setStroke()
      clip.lineWidth = 0.5
      clip.stroke()
      textX += 72
    } else if isImageFileStack, let thumbnail {
      let layers = min(max(fileCount, 1), 3)
      let side: CGFloat = layers > 1 ? 46 : 52
      let step: CGFloat = 3
      for layer in (0..<layers).reversed() {
        let shift = CGFloat(layer) * step
        let slot = NSRect(
          x: textX + shift,
          y: bounds.midY - side / 2 + CGFloat(layers - 1) * step / 2 - shift,
          width: side, height: side)
        let clip = NSBezierPath(roundedRect: slot, xRadius: 7, yRadius: 7)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        NSColor(DesignTokens.panelControl(scheme)).setFill()
        clip.fill()
        let imageFrame = DragCard.imageFillFrame(size: thumbnail.size, in: slot)
        thumbnail.draw(
          in: imageFrame, from: .zero, operation: .sourceOver, fraction: layer == 0 ? 1 : 0.55)
        NSGraphicsContext.restoreGraphicsState()
        NSColor(DesignTokens.lineBorder(scheme)).setStroke()
        clip.lineWidth = 0.5
        clip.stroke()
      }
      textX += 64
    } else if let thumbnail {
      let layers = min(max(fileCount, 1), 3)
      let side: CGFloat = layers > 1 ? 28 : 32
      for layer in (0..<layers).reversed() {
        let shift = CGFloat(layer) * 3
        let slot = NSRect(
          x: textX + shift, y: bounds.midY - side / 2 - shift / 2, width: side, height: side)
        thumbnail.draw(
          in: slot, from: .zero, operation: .sourceOver, fraction: layer == 0 ? 1 : 0.45)
      }
      textX += 40
    }

    let primary = NSColor(DesignTokens.textPrimary(scheme))
    let tertiary = NSColor(DesignTokens.textTertiary(scheme))
    if wrapsText {
      let topLineY = bounds.midY + CGFloat(lines.count - 1) * lineHeight / 2 - 8
      for (index, line) in lines.enumerated() {
        let lineWidth = index == 0 ? firstLineWidth : fullTextWidth
        draw(
          line,
          in: NSRect(
            x: textX, y: topLineY - CGFloat(index) * lineHeight, width: lineWidth, height: 16),
          font: bodyFont, color: primary, lineBreak: .byClipping)
      }
    } else {
      let titleBreak: NSLineBreakMode = fileCount == 1 ? .byTruncatingMiddle : .byTruncatingTail
      if displaySubtitle.isEmpty {
        if !displayTitle.isEmpty {
          draw(
            displayTitle,
            in: NSRect(x: textX, y: bounds.midY - 9, width: firstLineWidth, height: 18),
            font: singleLineFont, color: primary, lineBreak: titleBreak)
        }
      } else {
        if !displayTitle.isEmpty {
          draw(
            displayTitle,
            in: NSRect(x: textX, y: bounds.midY + 2, width: firstLineWidth, height: 18),
            font: singleLineFont, color: primary, lineBreak: titleBreak)
        }
        draw(
          displaySubtitle,
          in: NSRect(x: textX, y: bounds.midY - 17, width: fullTextWidth, height: 15),
          font: subtitleFont, color: tertiary, lineBreak: .byTruncatingTail)
      }
    }

    if let visibleTag, tagWidth > 0 {
      let tagMidY = displaySubtitle.isEmpty ? bounds.midY : bounds.midY + 9
      drawTag(visibleTag, x: bounds.maxX - horizontalPad - tagWidth, midY: tagMidY, scheme: scheme)
    }

    image.unlockFocus()
    return image
  }
}
