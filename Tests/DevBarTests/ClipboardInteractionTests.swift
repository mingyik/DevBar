import AppKit
import DevBarCore
import SwiftUI
import Testing

@testable import DevBar

@Test func clipboardCyclerWrapsAtBothEndsAndResets() {
  var cycler = ClipboardCycler()
  let newestBoundary = cycler.move(older: false, count: 10)
  #expect(!newestBoundary)
  #expect(cycler.currentIndex == 9)
  cycler.reset()
  for index in 1...9 {
    let boundary = cycler.move(older: true, count: 10)
    #expect(!boundary)
    #expect(cycler.currentIndex == index)
  }
  let oldestBoundary = cycler.move(older: true, count: 10)
  #expect(!oldestBoundary)
  #expect(cycler.currentIndex == 0)
  cycler.reset()
  #expect(cycler.currentIndex == 0)
  let emptyBoundary = cycler.move(older: true, count: 0)
  #expect(emptyBoundary)
}

@Test func clipboardColorRequiresEntireValidValue() {
  #expect(ClipboardColor.parse("#abc")?.red == Double(170) / 255)  // devbar:allow-color
  #expect(ClipboardColor.parse("#11223380")?.alpha == Double(128) / 255)  // devbar:allow-color
  #expect(ClipboardColor.parse("rgba(1, 2, 3, .5)")?.alpha == 0.5)  // devbar:allow-color
  let invalid = [
    "text #abc", "#abcd",  // devbar:allow-color
    "rgb(256, 2, 3)", "rgba(1,2,3,2)", "rgb(1,2,3,.5)",  // devbar:allow-color
  ]
  for value in invalid {
    #expect(ClipboardColor.parse(value) == nil)
  }
}

@MainActor @Test func clipboardWritebackPreservesEveryRepresentationAndFileURL() {
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let data = [
    ClipboardPayload(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("text".utf8)),
    ClipboardPayload(
      type: NSPasteboard.PasteboardType.rtf.rawValue, data: Data("{\\rtf1 original}".utf8)),
    ClipboardPayload(
      type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>text</b>".utf8)),
  ]
  #expect(board.writeObjects(ClipboardController.pasteboardItems(payloads: data)))
  for representation in data {
    #expect(board.data(forType: .init(representation.type)) == representation.data)
  }
  let files = ["file:///tmp/first.txt", "file:///tmp/second.txt"].map {
    ClipboardPayload(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data($0.utf8))
  }
  board.clearContents()
  #expect(board.writeObjects(ClipboardController.pasteboardItems(payloads: files)))
  #expect(board.pasteboardItems?.count == 2)
  for (index, file) in files.enumerated() {
    #expect(board.pasteboardItems?[index].data(forType: .fileURL) == file.data)
  }
  let original = Data(repeating: 42, count: 4096)
  board.clearContents()
  #expect(
    board.writeObjects(
      ClipboardController.pasteboardItems(payloads: [
        ClipboardPayload(type: NSPasteboard.PasteboardType.png.rawValue, data: original)
      ])))
  #expect(board.data(forType: .png) == original)
}

@MainActor @Test func dragCardImageStaysInsideWidthLimits() {
  let narrow = DragCardImage.make(
    title: "a", subtitle: "1 字符", fileCount: 1, thumbnail: nil, swatch: nil, scheme: .light)
  let wide = DragCardImage.make(
    title: String(repeating: "字", count: 80), subtitle: "x", fileCount: 3, thumbnail: nil,
    swatch: nil, scheme: .dark)
  #expect(narrow.image.size.height == DragCard.height + 20)
  #expect(narrow.image.size.width == DragCard.minWidth + 20)
  #expect(wide.image.size.width == DragCard.maxWidth + 20)
  #expect(wide.image.size.height == DragCard.height + 20)
}

@MainActor @Test func clipboardSelectionNeverReordersAndNewCaptureResetsCursor() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let controller = ClipboardController(
    theme: ThemeManager(), directory: root, startMonitoring: false)
  for index in 0..<10 {
    let payloads = [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.string.rawValue,
        data: Data("item \(index)".utf8))
    ]
    await controller.record(ClipboardCapture(payloads: payloads)!, source: nil)
  }
  let order = controller.items.map(\.id)
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  controller.select(5, board: board)
  #expect(controller.currentIndex == 5)
  #expect(controller.items.map(\.id) == order)
  controller.focusedIndex = 9
  #expect(controller.handleKey(125, board: board))
  #expect(controller.focusedIndex == 0)
  #expect(controller.handleKey(126, board: board))
  #expect(controller.focusedIndex == 9)
  controller.focusedIndex = 5
  #expect(controller.handleKey(125, board: board))
  #expect(controller.focusedIndex == 6)
  #expect(board.string(forType: .string) == "item 3")
  #expect(controller.handleKey(126, board: board))
  #expect(controller.focusedIndex == 5)
  #expect(board.string(forType: .string) == "item 4")
  #expect(!controller.handleKey(0))
  let payloads = [
    ClipboardPayload(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("new".utf8))
  ]
  await controller.record(ClipboardCapture(payloads: payloads)!, source: nil)
  #expect(controller.currentIndex == 0)
  #expect(controller.items.count == 10)
}

@MainActor @Test(arguments: ["public.jpeg", "public.heic", "public.png", "public.tiff"])
func clipboardReadsAndClassifiesEachOriginalImageType(type: String) {
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let original = Data([1, 2, 3, 4])
  board.setData(original, forType: .init(type))
  let reader = SystemPasteboardReader(name: board.name)
  let payloads = reader.read()
  #expect(payloads == [ClipboardPayload(type: type, data: original)])
  #expect(ClipboardCapture(payloads: payloads)?.kind == .image)
}

@MainActor @Test func clipboardPreservesMixedImageRepresentationsExceptTIFFWhenPNGExists() {
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let payloads = ["public.png", "public.tiff", "public.jpeg", "public.heic"].enumerated().map {
    ClipboardPayload(type: $0.element, data: Data(repeating: UInt8($0.offset), count: 64))
  }
  #expect(board.writeObjects(ClipboardController.pasteboardItems(payloads: payloads)))
  #expect(
    SystemPasteboardReader(name: board.name).read() == payloads.filter { $0.type != "public.tiff" })
}

@MainActor @Test func clipboardKeepsPNGWhenTIFFExceedsHistoryLimit() throws {
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let png = try #require(
    Data(
      base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l2sAAAAASUVORK5CYII="
    ))
  let expected = ClipboardPayload(type: "public.png", data: png)
  let tiff = ClipboardPayload(
    type: "public.tiff", data: Data(count: ClipboardStore.imageByteLimit))
  #expect(board.writeObjects(ClipboardController.pasteboardItems(payloads: [expected, tiff])))
  #expect(SystemPasteboardReader(name: board.name).read() == [expected])
}

@MainActor @Test func clipboardOversizedFirstImageLeavesVisibleFeedbackAndNoHistory() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let controller = ClipboardController(
    theme: ThemeManager(), directory: root, startMonitoring: false)
  let payloads = [
    ClipboardPayload(
      type: "public.jpeg", data: Data(repeating: 1, count: ClipboardStore.imageByteLimit + 1))
  ]
  await controller.record(ClipboardCapture(payloads: payloads)!, source: nil)
  #expect(controller.items.isEmpty)
  #expect(controller.message == Strings.imageTooLarge)
}

@MainActor @Test func clipboardKeyboardNavigationRemainsAvailable() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let controller = ClipboardController(
    theme: ThemeManager(), directory: root, startMonitoring: false)
  let payloads = ["较旧内容", "最新内容"].map {
    ClipboardPayload(type: NSPasteboard.PasteboardType.string.rawValue, data: Data($0.utf8))
  }
  for payload in payloads {
    await controller.record(ClipboardCapture(payloads: [payload])!, source: nil)
  }
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  #expect(controller.handleKey(125))
  #expect(controller.focusedIndex == 1)
  #expect(controller.handleKey(126))
  #expect(controller.focusedIndex == 0)
  #expect(controller.handleKey(36, board: board))
  #expect(board.string(forType: .string) == controller.items[0].preview)
}

@Test func fileURLsConvertToDecodedPathsInOrder() {
  let files = ["file:///tmp/first%20name.txt", "file:///tmp/%E4%B8%AD%E6%96%87.txt"].map {
    ClipboardPayload(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data($0.utf8))
  }
  #expect(ClipboardController.filePaths(payloads: files) == "/tmp/first name.txt\n/tmp/中文.txt")
  let bad = ClipboardPayload(
    type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data("https://example.com".utf8))
  #expect(ClipboardController.filePaths(payloads: files + [bad]) == nil)
}

@MainActor @Test func clipboardDeletePreviewAddsRedWithoutChangingCardSize() throws {
  let ordinary = DragCardImage.make(
    title: "测试", subtitle: "2 字符", fileCount: 0, thumbnail: nil, swatch: nil,
    scheme: .light)
  let deleting = DragCardImage.make(
    title: "测试", subtitle: "2 字符", fileCount: 0, thumbnail: nil, swatch: nil,
    scheme: .light, deleteHover: true)
  #expect(ordinary.image.size == deleting.image.size)
  let data = try #require(deleting.image.tiffRepresentation)
  let bitmap = try #require(NSBitmapImageRep(data: data))
  var redPixels = 0
  for y in 0..<bitmap.pixelsHigh {
    for x in 0..<bitmap.pixelsWide {
      guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
      if c.alphaComponent > 0.1 && c.redComponent > c.greenComponent + 0.2
        && c.redComponent > c.blueComponent + 0.2
      {
        redPixels += 1
      }
    }
  }
  #expect(redPixels > 0)
}

@MainActor @Test func clipboardHoverPreviewTracksOnlyCurrentRow() {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let controller = ClipboardController(
    theme: ThemeManager(), directory: directory, startMonitoring: false)
  let first = UUID()
  let second = UUID()
  var observed: [UUID?] = []
  controller.onHoverPreview = { observed.append($0) }
  controller.setHovered(first, inside: true)
  controller.setHovered(second, inside: true)
  controller.setHovered(first, inside: false)
  #expect(controller.hoverID == second)
  #expect(observed.count == 2)
  controller.setHovered(second, inside: false)
  #expect(controller.hoverID == nil)
  #expect(observed.count == 3)
  #expect(observed.last! == nil)
}

@MainActor @Test func clipboardRowHoverMovesImmediatelyAndIgnoresLateExit() {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let controller = ClipboardController(
    theme: ThemeManager(), directory: directory, startMonitoring: false)
  let first = UUID()
  let second = UUID()

  controller.setRowHovered(first, inside: true)
  #expect(controller.hoveredRowID == first)
  controller.setRowHovered(second, inside: true)
  #expect(controller.hoveredRowID == second)
  controller.setRowHovered(first, inside: false)
  #expect(controller.hoveredRowID == second)
  #expect(controller.hoverID == nil)

  controller.setDragging(true)
  #expect(controller.hoveredRowID == nil)
  controller.setRowHovered(second, inside: true)
  #expect(controller.hoveredRowID == nil)
}

@MainActor @Test func clipboardHoverPreviewShowsTextWhileLoadingAndPreservesFullContent()
  async throws
{
  _ = NSApplication.shared
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let controller = ClipboardController(
    theme: ThemeManager(), directory: directory, startMonitoring: false)
  let fullText = String(repeating: "内容\n", count: 2_000)
  let capture = try #require(
    ClipboardCapture(payloads: [
      ClipboardPayload(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(fullText.utf8))
    ]))
  await controller.record(capture, source: nil)
  let item = try #require(controller.items.first)
  let state = ClipboardHoverPreviewState()
  state.begin(item: item, cachedContent: controller.previewTexts[item.id])
  #expect(state.isSizing)
  #expect(state.content == fullText)
  let prepared = ClipboardHoverContentLoader.prepare(
    item: item, payloads: try #require(controller.originals[item.id]), width: 300, maximum: 800)
  #expect(prepared.imageHeight == nil)
  #expect(prepared.content == fullText)
  state.finish(
    itemID: item.id, content: prepared.content, image: prepared.image, media: prepared.media)
  #expect(!state.isLoading)
  #expect(state.content == fullText)
  state.finishSizing(itemID: item.id)
  #expect(!state.isSizing)
  state.begin(item: item, cachedContent: fullText, sizingComplete: true)
  #expect(!state.isLoading)
  #expect(!state.isSizing)
  #expect(state.content == fullText)
}

@MainActor @Test func clipboardPreviewPanelMatchesMainPanelActiveGlassLayers() {
  _ = NSApplication.shared
  let theme = ThemeManager()
  func layerSignature(in panel: NSPanel) -> [String] {
    let host = NSHostingView(
      rootView: PanelChrome(theme: theme, scheme: .dark).frame(width: 240, height: 160))
    host.frame = NSRect(x: 0, y: 0, width: 240, height: 160)
    panel.contentView = host
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    CATransaction.flush()
    var lines: [String] = []
    func walk(_ layer: CALayer, depth: Int) {
      var line = "\(depth) \(type(of: layer)) \(layer.opacity)"
      for case let filter as NSObject in layer.filters ?? [] {
        line += " \(filter.value(forKey: "name") ?? "")"
        let keys =
          filter.responds(to: NSSelectorFromString("inputKeys"))
          ? filter.value(forKey: "inputKeys") as? [String] ?? [] : []
        for key in keys.sorted() {
          if let number = filter.value(forKey: key) as? NSNumber {
            line += " \(key)=\(number)"
          }
        }
      }
      lines.append(line)
      for sublayer in layer.sublayers ?? [] { walk(sublayer, depth: depth + 1) }
    }
    if let layer = host.layer { walk(layer, depth: 0) }
    return lines
  }
  let mainPanel = DevBarPanel()
  let previewPanel = ClipboardPreviewPanel(
    contentRect: NSRect(x: 0, y: 0, width: 240, height: 160))
  let mainSignature = layerSignature(in: mainPanel)
  let previewSignature = layerSignature(in: previewPanel)
  #expect(!previewPanel.isKeyWindow)
  #expect(!previewSignature.isEmpty)
  #expect(previewSignature == mainSignature)
}

@MainActor @Test func clipboardReleasedPayloadsReloadFromDiskForSelection() async throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let defaults = UserDefaults(suiteName: "devbar-storage-test-\(UUID())")!
  let controller = ClipboardController(
    theme: ThemeManager(defaults: defaults), directory: root, startMonitoring: false,
    defaults: defaults)
  let capture = try #require(
    ClipboardCapture(payloads: [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.string.rawValue, data: Data("saved text".utf8))
    ]))
  await controller.record(capture, source: nil)
  #expect(controller.items.count == 1)
  controller.releaseVisualCaches()
  #expect(controller.originals.isEmpty)
  #expect(controller.items.count == 1)
  // Background capture updates disk/index without repopulating released original caches.
  await controller.record(capture, source: nil)
  #expect(controller.originals.isEmpty)
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  controller.select(0, board: board)
  for _ in 0..<100 {
    if board.string(forType: .string) == "saved text" { break }
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(board.string(forType: .string) == "saved text")
  #expect(controller.items.count == 1)
}

@MainActor @Test func finderCopiedImageFilePromotesUnderLimitAndKeepsLargeFileAsFiles()
  async throws
{
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }

  let pngData = try #require(
    Data(
      base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
    ))
  let smallPNG = root.appending(path: "small.png")
  try pngData.write(to: smallPNG)

  let smallCapture = try #require(
    ClipboardCapture(payloads: [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        data: Data(smallPNG.absoluteString.utf8))
    ]))
  #expect(smallCapture.kind == .image)
  #expect(
    smallCapture.payloads.contains {
      $0.type == NSPasteboard.PasteboardType.fileURL.rawValue
        && String(data: $0.data, encoding: .utf8) == smallPNG.absoluteString
    })
  #expect(smallCapture.thumbnail != nil)

  let largeTIFF = root.appending(path: "large.tiff")
  let rep = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 3000, pixelsHigh: 2500, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0))
  let tiffData = try #require(rep.tiffRepresentation(using: .none, factor: 0))
  #expect(tiffData.count > ClipboardStore.imageByteLimit)
  try tiffData.write(to: largeTIFF)
  let largeCapture = try #require(
    ClipboardCapture(payloads: [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        data: Data(largeTIFF.absoluteString.utf8))
    ]))
  #expect(largeCapture.kind == .files)

  let defaults = UserDefaults(suiteName: "devbar-file-image-test-\(UUID())")!
  let controller = ClipboardController(
    theme: ThemeManager(defaults: defaults), directory: root.appending(path: "store"),
    startMonitoring: false, defaults: defaults)
  await controller.record(largeCapture, source: nil)
  #expect(controller.items.count == 1)
  #expect(controller.items[0].kind == .files)
}

@MainActor @Test func multipleCopiedImageFilesGenerateThumbnailAndUseImageStackCard() async throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }

  let pngData = try #require(
    Data(
      base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
    ))
  let urls = ["one.png", "two.png", "three.png"].map { root.appending(path: $0) }
  for url in urls { try pngData.write(to: url) }

  let payloads = urls.map {
    ClipboardPayload(
      type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data($0.absoluteString.utf8))
  }
  let capture = try #require(ClipboardCapture(payloads: payloads))
  #expect(capture.kind == .files)
  #expect(capture.thumbnail != nil)

  let defaults = UserDefaults(suiteName: "devbar-multi-image-test-\(UUID())")!
  let controller = ClipboardController(
    theme: ThemeManager(defaults: defaults), directory: root.appending(path: "store"),
    startMonitoring: false, defaults: defaults)
  await controller.record(capture, source: nil)
  let item = try #require(controller.items.first)
  let thumb = try #require(controller.thumbnails[item.id])
  let content = ClipCardContent.make(item: item, payloads: payloads, thumbnail: thumb)
  #expect(content.isImageThumbnail)
  #expect(content.icon != nil)
  #expect(content.stack == 3)
  #expect(content.title == "3 张图片")
}

@Test func clipboardDragDeleteOnlyTriggersInsideMenuBarWithoutAcceptedDrop() {
  let menuFrames = [NSRect(x: 0, y: 1050, width: 1728, height: 30)]
  let justBelowMenuBar = NSPoint(x: 400, y: 1045)
  let insideMenuBar = NSPoint(x: 400, y: 1065)

  #expect(!ClipboardDragDeletePolicy.isDeleteTarget(at: justBelowMenuBar, menuFrames: menuFrames))
  #expect(ClipboardDragDeletePolicy.isDeleteTarget(at: insideMenuBar, menuFrames: menuFrames))
  #expect(
    !ClipboardDragDeletePolicy.shouldDelete(
      deletionPerformed: false, operation: .copy, screenPoint: insideMenuBar,
      menuFrames: menuFrames))
  #expect(
    ClipboardDragDeletePolicy.shouldDelete(
      deletionPerformed: false, operation: [], screenPoint: insideMenuBar, menuFrames: menuFrames))
  #expect(
    ClipboardDragDeletePolicy.shouldDelete(
      deletionPerformed: true, operation: .copy, screenPoint: justBelowMenuBar,
      menuFrames: menuFrames))
}

@MainActor @Test func clipboardClearRemovesAllItemsAndResetsState() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let defaults = UserDefaults(suiteName: "devbar-clear-test-\(UUID())")!
  let controller = ClipboardController(
    theme: ThemeManager(defaults: defaults), directory: root, startMonitoring: false,
    defaults: defaults)
  for index in 0..<3 {
    let payloads = [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.string.rawValue,
        data: Data("entry \(index)".utf8))
    ]
    await controller.record(ClipboardCapture(payloads: payloads)!, source: nil)
  }
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  controller.select(1, board: board)
  controller.setHovered(controller.items[0].id, inside: true)
  #expect(controller.items.count == 3)
  #expect(controller.copiedID != nil)
  #expect(controller.hoverID != nil)

  await controller.clear()
  #expect(controller.items.isEmpty)
  #expect(controller.originals.isEmpty)
  #expect(controller.previewTexts.isEmpty)
  #expect(controller.thumbnails.isEmpty)
  #expect(controller.copiedID == nil)
  #expect(controller.hoverID == nil)
  #expect(controller.currentIndex == 0)
  #expect(controller.focusedIndex == 0)
  #expect(Strings.clipboardEmptyShortcut("⇧⌘V") == "⇧⌘V 快速切换历史")
}

@Test func clipboardListScrollOnlyMovesWhenRowLeavesViewport() {
  #expect(ClipboardListScroll.anchor(index: 0, offset: 0, viewport: 300) == nil)
  #expect(ClipboardListScroll.anchor(index: 3, offset: 0, viewport: 300) == nil)
  #expect(ClipboardListScroll.anchor(index: 5, offset: 0, viewport: 300) == .bottom)
  #expect(ClipboardListScroll.anchor(index: 1, offset: 140, viewport: 300) == .top)
  #expect(ClipboardListScroll.anchor(index: 3, offset: 140, viewport: 300) == nil)
  #expect(ClipboardListScroll.anchor(index: 0, offset: 0, viewport: 0) == nil)
}

@Test func clipboardRowHoverZoneOnlyAllowsPreviewInLeadingHalf() {
  #expect(ClipboardRowHoverZone.allowsPreview(localX: 0, width: 320))
  #expect(ClipboardRowHoverZone.allowsPreview(localX: 159.5, width: 320))
  #expect(!ClipboardRowHoverZone.allowsPreview(localX: 160, width: 320))
  #expect(!ClipboardRowHoverZone.allowsPreview(localX: 310, width: 320))
  #expect(!ClipboardRowHoverZone.allowsPreview(localX: -1, width: 320))
  #expect(!ClipboardRowHoverZone.allowsPreview(localX: 10, width: 0))
}

@MainActor @Test func clipboardRemovalPreservesFocusedItemByID() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let defaults = UserDefaults(suiteName: "devbar-focus-id-test-\(UUID())")!
  let controller = ClipboardController(
    theme: ThemeManager(defaults: defaults), directory: root, startMonitoring: false,
    defaults: defaults)
  for index in 0..<4 {
    let payloads = [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.string.rawValue,
        data: Data("row \(index)".utf8))
    ]
    await controller.record(ClipboardCapture(payloads: payloads)!, source: nil)
  }
  let targetID = controller.items[2].id
  let topID = controller.items[0].id
  controller.focusedIndex = 2
  #expect(controller.focusedItemID == targetID)

  await controller.remove(topID)
  #expect(controller.focusedItemID == targetID)
  #expect(controller.focusedIndex == 1)
}

@MainActor @Test func clipboardHoverPreviewSchedulerDebouncesRapidSweepAndCancel() async {
  @MainActor final class Clock: Sendable {
    var delays: [Duration] = []
    var continuations: [(id: UUID, continuation: CheckedContinuation<Void, any Error>)] = []
    var cancelled: Set<UUID> = []
    func record(_ delay: Duration) { delays.append(delay) }
    func enqueue(id: UUID, _ continuation: CheckedContinuation<Void, any Error>) {
      if cancelled.remove(id) != nil {
        continuation.resume(throwing: CancellationError())
      } else {
        continuations.append((id, continuation))
      }
    }
    func cancel(id: UUID) {
      if let index = continuations.firstIndex(where: { $0.id == id }) {
        let entry = continuations.remove(at: index)
        entry.continuation.resume(throwing: CancellationError())
      } else {
        cancelled.insert(id)
      }
    }
    func resumeLast() {
      guard !continuations.isEmpty else { return }
      continuations.removeLast().continuation.resume()
    }
  }
  let clock = Clock()
  let initialDelay = Duration.milliseconds(180)
  let switchDelay = Duration.milliseconds(90)
  let scheduler = ClipboardHoverPreviewScheduler(
    initialDelay: initialDelay, switchDelay: switchDelay
  ) { delay in
    let token = UUID()
    await MainActor.run { clock.record(delay) }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        Task { @MainActor in clock.enqueue(id: token, continuation) }
      }
    } onCancel: {
      Task { @MainActor in clock.cancel(id: token) }
    }
  }

  var fired: [UUID] = []
  let first = UUID()
  let second = UUID()
  let third = UUID()

  scheduler.schedule(id: first, isPreviewVisible: false) { fired.append($0) }
  scheduler.schedule(id: second, isPreviewVisible: false) { fired.append($0) }
  while clock.continuations.isEmpty { await Task.yield() }
  #expect(fired.isEmpty)
  clock.resumeLast()
  while fired.isEmpty { await Task.yield() }
  #expect(fired == [second])
  #expect(clock.delays.last == initialDelay)

  scheduler.schedule(id: third, isPreviewVisible: true) { fired.append($0) }
  while clock.continuations.isEmpty { await Task.yield() }
  scheduler.cancel()
  await Task.yield()
  #expect(fired == [second])

  scheduler.schedule(id: third, isPreviewVisible: true) { fired.append($0) }
  while clock.continuations.isEmpty { await Task.yield() }
  clock.resumeLast()
  while fired.count < 2 { await Task.yield() }
  #expect(fired == [second, third])
  #expect(clock.delays.last == switchDelay)
}

@MainActor @Test func clipboardInsertAtTopPreservesExplicitlyFocusedItemByID() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let defaults = UserDefaults(suiteName: "devbar-insert-focus-test-\(UUID())")!
  let controller = ClipboardController(
    theme: ThemeManager(defaults: defaults), directory: root, startMonitoring: false,
    defaults: defaults)
  for index in 0..<3 {
    let payloads = [
      ClipboardPayload(
        type: NSPasteboard.PasteboardType.string.rawValue,
        data: Data("item \(index)".utf8))
    ]
    await controller.record(ClipboardCapture(payloads: payloads)!, source: nil)
  }
  let targetID = controller.items[1].id
  controller.focusedIndex = 1
  #expect(controller.focusedItemID == targetID)

  let inserted = [
    ClipboardPayload(
      type: NSPasteboard.PasteboardType.string.rawValue,
      data: Data("brand new".utf8))
  ]
  await controller.record(ClipboardCapture(payloads: inserted)!, source: nil)
  #expect(controller.currentIndex == 0)
  #expect(controller.focusedItemID == targetID)
  #expect(controller.focusedIndex == 2)
}

@MainActor @Test func multipleFileDraggingItemsHaveValidFrames() throws {
  let payloads = (1...5).map { index in
    ClipboardPayload(
      type: NSPasteboard.PasteboardType.fileURL.rawValue,
      data: Data(URL(fileURLWithPath: "/tmp/example-\(index).jpg").absoluteString.utf8))
  }
  let entries = ClipboardController.pasteboardItems(payloads: payloads)
  #expect(entries.count == 5)
  let image = NSImage(size: NSSize(width: 160, height: 56))
  let items = clipboardDraggingItems(
    entries: entries, image: image, local: NSPoint(x: 40, y: 30),
    hotspot: NSPoint(x: 10, y: 5))
  #expect(items.count == 5)
  #expect(items[0].draggingFrame == NSRect(x: 30, y: 25, width: 160, height: 56))
  #expect(items[0].imageComponentsProvider != nil)
  for item in items.dropFirst() {
    #expect(item.draggingFrame == NSRect(x: 40, y: 30, width: 1, height: 1))
  }
}
