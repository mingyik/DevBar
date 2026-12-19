import AppKit
import UniformTypeIdentifiers
import WebKit

/// File URLs go to the native reader instead of WebKit navigation or editor insertion.
@MainActor final class FileDropWebView: WKWebView {
  var acceptsFiles: (() -> Bool)?
  var receivedFiles: (([URL], NSPoint) -> Void)?
  var imageDrag: ((NSPoint?) -> Void)?
  var canPickImages: (() -> Bool)?
  var pickImages: (() -> Void)?
  private var draggingImage = false

  override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
    super.willOpenMenu(menu, with: event)
    guard canPickImages?() == true,
      menu.items.contains(where: {
        $0.identifier?.rawValue == "WKMenuItemIdentifierPaste"
          || $0.action == #selector(NSText.paste(_:))
      })
    else { return }
    menu.addItem(.separator())
    let insert = menu.addItem(
      withTitle: Strings.documentInsertImages, action: #selector(selectImages), keyEquivalent: "")
    insert.target = self
  }

  @objc private func selectImages() { pickImages?() }

  private func location(_ sender: any NSDraggingInfo) -> NSPoint {
    let point = convert(sender.draggingLocation, from: nil)
    return NSPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y)
  }

  private func endImageDrag() {
    if draggingImage { imageDrag?(nil) }
    draggingImage = false
  }

  override func draggingExited(_ sender: (any NSDraggingInfo)?) {
    endImageDrag()
    super.draggingExited(sender)
  }

  override func draggingEnded(_ sender: any NSDraggingInfo) {
    endImageDrag()
    super.draggingEnded(sender)
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  private func files(_ sender: any NSDraggingInfo) -> [URL] {
    sender.draggingPasteboard.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
  }
  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    guard sender.draggingPasteboard.types?.contains(.fileURL) == true else {
      return super.draggingEntered(sender)
    }
    if canPickImages?() == true, let first = files(sender).first,
      UTType(filenameExtension: first.pathExtension)?.conforms(to: .image) == true
    {
      draggingImage = true
    }
    return acceptsFiles?() == true ? .copy : []
  }
  override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
    guard sender.draggingPasteboard.types?.contains(.fileURL) == true else {
      return super.draggingUpdated(sender)
    }
    if draggingImage { imageDrag?(location(sender)) }
    return acceptsFiles?() == true ? .copy : []
  }
  override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    guard sender.draggingPasteboard.types?.contains(.fileURL) == true else {
      return super.prepareForDragOperation(sender)
    }
    return acceptsFiles?() == true
  }
  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    guard sender.draggingPasteboard.types?.contains(.fileURL) == true else {
      return super.performDragOperation(sender)
    }
    guard acceptsFiles?() == true else { return false }
    let urls = files(sender)
    guard !urls.isEmpty else { return false }
    endImageDrag()
    receivedFiles?(urls, location(sender))
    return true
  }
}
