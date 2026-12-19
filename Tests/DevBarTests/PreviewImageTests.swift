import AppKit
import PDFKit
import Testing
import WebKit

@testable import DevBar

@Test @MainActor func previewImageLimitsApplyAfterDoublingDimensions() {
  #expect(PreviewImage.dimensions(width: 8192, height: 100)?.0 == 16384)
  #expect(PreviewImage.dimensions(width: 8192.1, height: 100) == nil)
  #expect(PreviewImage.dimensions(width: 4001, height: 4000) == nil)
  #expect(PreviewImage.dimensions(width: 794, height: 16_384, page: "doc")?.1 == 32_768)
  #expect(PreviewImage.dimensions(width: 794, height: 16_384.5, page: "doc") == nil)
  #expect(PreviewImage.dimensions(width: 1000, height: 16_384, page: "doc") == nil)
  #expect(PreviewImage.dimensions(width: 794, height: 8192.5) == nil)
  #expect(PreviewImage.dimensions(width: .greatestFiniteMagnitude, height: 10) == nil)
  #expect(PreviewImage.dimensions(width: .infinity, height: 10) == nil)
  #expect(PreviewImage.dimensions(width: 1, height: 0) == nil)
  #expect(PreviewImage.snapshotPointWidth(pixels: 720, scale: 2) == 360)
  #expect(PreviewImage.snapshotPointWidth(pixels: 720, scale: 1) == 720)
}

@Test @MainActor func previewImageFileNameFollowsScreenshotConvention() {
  let directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
  let date = Date(timeIntervalSince1970: 1_762_000_000)
  var taken = Set<String>()
  let first = PreviewImage.destination(directory: directory, now: date) { taken.contains($0) }
  taken.insert(first.path)
  let second = PreviewImage.destination(directory: directory, now: date) { taken.contains($0) }
  #expect(first.lastPathComponent.hasPrefix("DevBar 截图 "))
  #expect(first.pathExtension == "png")
  #expect(!first.lastPathComponent.contains(".SSS"))
  #expect(second.lastPathComponent.contains(" (2)"))
  let html = PreviewImage.destination(directory: directory, now: date, format: .html) { _ in
    false
  }
  #expect(html.lastPathComponent.hasPrefix("DevBar 文稿 "))

  let parts = PreviewImage.partDestinations(directory: directory, now: date, count: 2) { _ in
    false
  }
  let takenPart = parts.last?.path
  let renamed = PreviewImage.partDestinations(directory: directory, now: date, count: 2) {
    $0 == takenPart
  }
  #expect(renamed.first?.lastPathComponent.hasSuffix(" (2)-01.png") == true)
  #expect(renamed.last?.lastPathComponent.hasSuffix(" (2)-02.png") == true)
}

@Test @MainActor func previewImageCapturesContentBelowASmallViewport() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let exporter = PreviewImage()
  exporter.writesClipboard = false
  let html = """
    <div class="snapshot-root" style="width:180px">
      <div style="height:30px;background:CanvasText"></div>
      <div style="height:700px"></div>
      <div style="height:30px;background:CanvasText"></div>
    </div>
    """
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 180, height: 100), styleMask: .borderless,
    backing: .buffered, defer: false)
  window.orderBack(nil)
  defer { window.orderOut(nil) }
  let reply = await exporter.export(
    page: "json", width: 180, height: 760, html: html, css: "", theme: "light", background: "",
    directory: directory, host: window.contentView)
  let object = try #require(
    JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: String])
  let path = try #require(object["path"])
  let data = try Data(contentsOf: URL(fileURLWithPath: path))
  let bitmap = try #require(NSBitmapImageRep(data: data))
  #expect(bitmap.pixelsWide == 360)
  #expect(bitmap.pixelsHigh == 1520)
  let top = try #require(bitmap.colorAt(x: 8, y: 8)?.usingColorSpace(.sRGB))
  let middle = try #require(
    bitmap.colorAt(x: 8, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
  let bottom = try #require(
    bitmap.colorAt(x: 8, y: bitmap.pixelsHigh - 8)?.usingColorSpace(.sRGB))
  #expect(abs(top.redComponent - bottom.redComponent) < 0.08)
  #expect(abs(top.greenComponent - bottom.greenComponent) < 0.08)
  #expect(abs(top.blueComponent - bottom.blueComponent) < 0.08)
  #expect(abs(top.redComponent - middle.redComponent) > 0.2)
}

@Test @MainActor func previewImageCapturesCompositedDocumentFooterBeyondViewport() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let exporter = PreviewImage(pasteboard: board)
  let html = """
    <div class="snapshot-root prose" style="width:794px">
      <div style="height:30px;background:CanvasText"></div>
      <div style="height:984px"></div>
      <div style="height:20px;background:CanvasText"></div>
      <div style="height:15320px"></div>
      <div style="height:30px;background:CanvasText"></div>
    </div>
    """
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 180, height: 100), styleMask: .borderless,
    backing: .buffered, defer: false)
  window.orderBack(nil)
  defer { window.orderOut(nil) }
  let reply = await exporter.export(
    page: "doc", width: 794, height: 16_384, html: html,
    css:
      "html,body{height:100%}body{display:flex}.prose{container-type:inline-size;transform:translateZ(0)}",
    theme: "light", background: "",
    directory: directory, host: window.contentView)
  let object = try #require(
    JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: String])
  let path = try #require(object["path"])
  let data = try Data(contentsOf: URL(fileURLWithPath: path))
  #expect(board.data(forType: .png) == data)
  #expect(object["paths"] == nil)
  let bitmap = try #require(NSBitmapImageRep(data: data))
  #expect(bitmap.pixelsWide == 1_588)
  #expect(bitmap.pixelsHigh == 32_768)
  let top = try #require(bitmap.colorAt(x: 8, y: 8)?.usingColorSpace(.sRGB))
  let middle = try #require(
    bitmap.colorAt(x: 8, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
  let bottom = try #require(
    bitmap.colorAt(x: 8, y: bitmap.pixelsHigh - 8)?.usingColorSpace(.sRGB))
  #expect(abs(top.redComponent - bottom.redComponent) < 0.08)
  #expect(abs(top.greenComponent - bottom.greenComponent) < 0.08)
  #expect(abs(top.blueComponent - bottom.blueComponent) < 0.08)
  #expect(abs(top.redComponent - middle.redComponent) > 0.2)
  for row in [2_044, 2_052] {
    let boundary = try #require(bitmap.colorAt(x: 8, y: row)?.usingColorSpace(.sRGB))
    #expect(abs(top.redComponent - boundary.redComponent) < 0.08)
  }
}

private let darkExportBackground = "#252527"  // devbar:allow-color
private let blackPNG =
  "iVBORw0KGgoAAAANSUhEUgAAAAwAAAAMCAIAAADZF8uwAAAADklEQVR4nGNgGAVDFQAAAbwAATg0HvcAAAAASUVORK5CYII="

@Test @MainActor func oversizedMarkdownPNGPreserves2xAndSplitsAtAGap() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  board.setString("original clipboard", forType: .string)
  let originalChangeCount = board.changeCount
  let exporter = PreviewImage(pasteboard: board)
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 120, height: 100), styleMask: .borderless,
    backing: .buffered, defer: false)
  window.orderBack(nil)
  defer { window.orderOut(nil) }
  let result = await exporter.export(
    page: "doc", width: 120, height: 17_010,
    html: """
      <div class="snapshot-root">
        <div style="height:10000px;background:CanvasText"></div>
        <div style="margin-top:10px;height:7000px;background:CanvasText"></div>
      </div>
      """,
    css: "", theme: "light", background: "", directory: directory, host: window.contentView)
  let reply = try #require(JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
  let paths = try #require(reply["paths"] as? [String])
  #expect(reply["path"] as? String == paths.first)
  #expect(paths.count == 2)
  #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 2)
  var heights = [Int]()
  for (index, path) in paths.enumerated() {
    #expect(path.hasSuffix(index == 0 ? "-01.png" : "-02.png"))
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let bitmap = try #require(NSBitmapImageRep(data: data))
    #expect(bitmap.pixelsWide == 240)
    heights.append(bitmap.pixelsHigh)
    let nearSeam = index == 0 ? bitmap.pixelsHigh - 6 : 6
    let nearContent = index == 0 ? nearSeam - 20 : nearSeam + 20
    let seam = try #require(bitmap.colorAt(x: 10, y: nearSeam)?.usingColorSpace(.sRGB))
    let content = try #require(bitmap.colorAt(x: 10, y: nearContent)?.usingColorSpace(.sRGB))
    #expect(abs(seam.redComponent - content.redComponent) > 0.5)
  }
  #expect(heights == [20_010, 14_010])
  #expect(board.changeCount == originalChangeCount)
  #expect(board.string(forType: .string) == "original clipboard")
}

@Test @MainActor func markdownPNGRejectsDocumentsThatWouldNeedMoreThanSixteenParts() async {
  let result = await PreviewImage().export(
    page: "doc", width: 794, height: 16_384 * 16 + 1,
    html: "<div class='snapshot-root'>Document</div>",
    css: "", theme: "light", background: "", host: NSView())
  #expect(result == #"{"status":"tooLarge"}"#)
}

@Test @MainActor func markdownPNGHardCutsAnElementTallerThanOneImage() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let exporter = PreviewImage()
  exporter.writesClipboard = false
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 120, height: 100), styleMask: .borderless,
    backing: .buffered, defer: false)
  window.orderBack(nil)
  defer { window.orderOut(nil) }
  let result = await exporter.export(
    page: "doc", width: 120, height: 16_400,
    html: """
      <div class="snapshot-root">
        <div style="height:16400px;background:CanvasText"></div>
      </div>
      """,
    css: "", theme: "light", background: "", directory: directory, host: window.contentView)
  let reply = try #require(JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
  let paths = try #require(reply["paths"] as? [String])
  let heights = try paths.map { path in
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    return try #require(NSBitmapImageRep(data: data)).pixelsHigh
  }
  #expect(heights == [32_768, 32])
}

@Test @MainActor func markdownPreviewPDFContainsTheWholeDocumentInItsTheme() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let exporter = PreviewImage()
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 180, height: 100), styleMask: .borderless,
    backing: .buffered, defer: false)
  window.orderBack(nil)
  defer { window.orderOut(nil) }
  let result = await exporter.export(
    page: "doc", width: 180, height: 2_500,
    html: """
      <div class="snapshot-root"><div>First paragraph</div>
      <div style="height:1960px"></div>
      <div style="background:Canvas;height:80px">
      <img loading="lazy" src="data:image/png;base64,\(blackPNG)" style="width:80px;height:80px">
      </div>
      <div style="height:360px"></div><div>Last paragraph</div></div>
      """,
    css: "html[data-theme=dark]{color:white}", theme: "dark", background: darkExportBackground,
    format: .pdf, fileName: "项目.周报.md", directory: directory, host: window.contentView)
  let reply = try #require(
    JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: String])
  let url = URL(fileURLWithPath: try #require(reply["path"]))
  #expect(url.pathExtension == "pdf")
  #expect(url.lastPathComponent.hasPrefix("项目.周报 "))
  let pdf = try #require(PDFDocument(url: url))
  #expect(pdf.string?.contains("First paragraph") == true)
  #expect(pdf.string?.contains("Last paragraph") == true)
  #expect(pdf.pageCount >= 3)
  for index in 0..<pdf.pageCount {
    let page = try #require(pdf.page(at: index))
    let size = page.bounds(for: .mediaBox).size
    #expect(abs(size.width - 595.28) < 0.1)
    #expect(abs(size.height - 841.89) < 0.1)
    let context = try #require(
      CGContext(
        data: nil, width: 32, height: 48, bitsPerComponent: 8, bytesPerRow: 128,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.scaleBy(x: 32 / size.width, y: 48 / size.height)
    context.drawPDFPage(try #require(page.pageRef))
    let bytes = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
    for (x, y) in [(0, 0), (31, 0), (0, 47), (31, 47), (16, 0), (16, 47), (0, 24), (31, 24)] {
      let pixel = y * 128 + x * 4
      #expect(abs(Int(bytes[pixel]) - 37) < 12, "Page \(index + 1), pixel \(x),\(y)")
      #expect(bytes[pixel + 3] == 255, "Page \(index + 1), pixel \(x),\(y)")
    }
  }
}

@Test @MainActor func markdownPreviewPDFPaginatesAboveTheFormerHeightLimit() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let exporter = PreviewImage()
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 180, height: 100), styleMask: .borderless,
    backing: .buffered, defer: false)
  window.orderBack(nil)
  defer { window.orderOut(nil) }
  let paragraphs = (1...16).map { "<p style='height:940px'>Section \($0)</p>" }.joined()
  let result = await exporter.export(
    page: "doc", width: 794, height: 16_000,
    html: "<div class='snapshot-root'>\(paragraphs)<p>Final section</p></div>",
    css: "", theme: "light", background: "", format: .pdf, directory: directory,
    host: window.contentView)
  let reply = try #require(
    JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: String])
  let path = try #require(reply["path"])
  let pdf = try #require(PDFDocument(url: URL(fileURLWithPath: path)))
  #expect(pdf.pageCount > 10)
  #expect(pdf.string?.contains("Final section") == true)
}

@Test @MainActor func markdownPreviewPDFSplitsTablesAndCodeAcrossPages() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 180, height: 100), styleMask: .borderless,
    backing: .buffered, defer: false)
  window.orderBack(nil)
  defer { window.orderOut(nil) }
  let rows = (1...95).map { "<tr><td>Table row \($0)</td></tr>" }.joined()
  let lines = (1...110).map { "Code line \($0)" }.joined(separator: "\n")
  let result = await PreviewImage().export(
    page: "doc", width: 794, height: 4_500,
    html: """
      <div class="snapshot-root prose" style="width:794px">
        <h2>Table heading</h2>
        <div class="table-wrap">
          <table><thead><tr><th>Repeated header</th></tr></thead><tbody>\(rows)</tbody></table>
        </div>
        <pre>\(lines)</pre>
        <p>Document footer</p>
      </div>
      """,
    css: ".table-wrap{overflow-x:auto}td{height:25px}pre{line-height:20px}",
    theme: "light", background: "", format: .pdf, directory: directory, host: window.contentView)
  let reply = try #require(
    JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: String])
  let path = try #require(reply["path"])
  let pdf = try #require(PDFDocument(url: URL(fileURLWithPath: path)))
  let pages = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }
  #expect(pages.first?.contains("Table heading") == true)
  #expect(pages.first?.contains("Table row 1") == true)
  #expect(pages.first?.contains("Repeated header") == true)
  #expect(pages.dropFirst().contains { $0.contains("Table row 95") })
  #expect(pages.filter { $0.contains("Code line ") }.count >= 2)
  #expect(pages.last?.contains("Code line 110") == true)
  #expect(pages.last?.contains("Document footer") == true)
}

@Test @MainActor func markdownPreviewPDFFitsAnOversizedMermaidOnOnePage() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 180, height: 100), styleMask: .borderless,
    backing: .buffered, defer: false)
  window.orderBack(nil)
  defer { window.orderOut(nil) }
  let result = await PreviewImage().export(
    page: "doc", width: 794, height: 3_600,
    html: """
      <div class="snapshot-root prose" style="width:794px">
        <div class="mmd"><div class="mmd-scroll">
          <svg width="800" height="3600" viewBox="0 0 800 3600">
            <text x="20" y="100" font-size="90">Diagram start</text>
            <text x="20" y="3520" font-size="90">Diagram end</text>
          </svg>
        </div></div>
      </div>
      """,
    css: "", theme: "light", background: "", format: .pdf, directory: directory,
    host: window.contentView)
  let reply = try #require(
    JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: String])
  let path = try #require(reply["path"])
  let pdf = try #require(PDFDocument(url: URL(fileURLWithPath: path)))
  #expect(pdf.pageCount == 1)
  #expect(pdf.string?.contains("Diagram start") == true)
  #expect(pdf.string?.contains("Diagram end") == true)
}

@Test @MainActor func markdownPreviewHTMLKeepsTheThemeAndInlineResourcesWithoutPNGLimits()
  async throws
{
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let exporter = PreviewImage()
  let markup = """
    <div class="snapshot-root" style="width:794px"><p>Document</p>
    <img src="data:image/png;base64,abc=" alt="Image">
    <svg xmlns="http://www.w3.org/2000/svg"><path d="M0 0h1"/></svg>
    <div style="height:600px"></div></div>
    """
  let result = await exporter.export(
    page: "doc", width: 794, height: 25_000, html: markup,
    css:
      "*{scrollbar-width:none}*::-webkit-scrollbar{width:0;height:0}.snapshot-root{padding:12px}",
    theme: "dark", background: darkExportBackground, format: .html,
    fileName: "A & <b>.md", highContrast: true,
    directory: directory)
  let reply = try #require(
    JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: String])
  let url = URL(fileURLWithPath: try #require(reply["path"]))
  let html = try String(contentsOf: url, encoding: .utf8)
  #expect(url.pathExtension == "html")
  #expect(url.lastPathComponent.hasPrefix("A & <b> "))
  #expect(html.contains(#"data-theme="dark" data-contrast="high""#))
  #expect(html.contains("background:\(darkExportBackground)"))
  #expect(html.contains(".snapshot-root{padding:12px}"))
  #expect(html.contains("script-src 'none'"))
  #expect(html.contains(markup))
  let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1_000, height: 200))
  view.loadFileURL(url, allowingReadAccessTo: url)
  var layout: [String: Any]?
  for _ in 0..<100 {
    layout =
      try? await view.evaluateJavaScript(
        """
        (() => {
          const root = document.querySelector('.snapshot-root');
          if (!root) return null;
          const rect = root.getBoundingClientRect();
          return {
          title: document.title, left: rect.left,
          right: document.documentElement.clientWidth - rect.right,
            scrollbar: getComputedStyle(document.documentElement).scrollbarWidth
          };
        })()
        """
      ) as? [String: Any]
    if layout != nil { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  let left = try #require(layout?["left"] as? Double)
  let right = try #require(layout?["right"] as? Double)
  #expect(left > 0)
  #expect(abs(left - right) < 1)
  #expect(layout?["scrollbar"] as? String == "auto")
  #expect(layout?["title"] as? String == "A & <b>")
}

@Test @MainActor func importedMarkdownImageRendersAndExportsBelowTheViewport() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let webRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Web/dist")
  let controller = PanelController(
    theme: ThemeManager(defaults: defaults), webRoot: webRoot, defaults: defaults)
  controller.model.autoImport = false
  controller.model.page = .doc
  controller.show(anchor: nil, activateApplication: false)
  defer { controller.dismiss() }
  let source = directory.appending(path: "source.png")
  let png = try #require(
    Data(
      base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAwAAAAMCAIAAADZF8uwAAAADklEQVR4nGNgGAVDFQAAAbwAATg0HvcAAAAASUVORK5CYII="
    ))
  try png.write(to: source)
  let file = directory.appending(path: "note.md")
  try Data("# Images\n\n".utf8).write(to: file)
  for _ in 0..<200 {
    if await controller.webHost.documentSnapshot() != nil { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  await controller.openDocument(file, previewMarkdown: true)
  for _ in 0..<200 {
    if await controller.webHost.documentText() == "# Images\n\n" { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  let status = StatusItemController()
  let receiver = FileDropCoordinator(panel: controller, status: status)
  receiver.receive([source])
  for _ in 0..<200 {
    if controller.model.toast == Strings.documentImageNeedsEditor { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(controller.model.toast == Strings.documentImageNeedsEditor)
  #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "assets").path))
  controller.webHost.setDocumentDisplay("split")
  for _ in 0..<200 {
    if controller.model.documentDisplay == "split" { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  let second = directory.appending(path: "second.png")
  try documentTestPNG().write(to: second)
  let web = controller.webHost
  let oldTarget = try #require(
    await web.documentImageTarget(documentID: controller.documents.documentID, at: nil))
  receiver.receive([source, second])
  var image: String?
  for _ in 0..<200 {
    image =
      (try? await controller.webHost.webView.evaluateJavaScript(
        """
        (() => {
          const img = document.querySelector('#doc .preview img');
          return img?.naturalWidth === 12 ? img.outerHTML : null;
        })()
        """
      )) as? String
    if image != nil { break }
    try await Task.sleep(for: .milliseconds(25))
  }
  let markup = try #require(image)
  let stale = await web.insertDocumentImages(
    ["assets/stale.png"], documentID: controller.documents.documentID, target: oldTarget)
  #expect(!stale)
  let checkmarkRule =
    (try? await controller.webHost.webView.evaluateJavaScript(
      """
      (() => {
        for (const sheet of document.styleSheets) {
          for (const rule of sheet.cssRules) {
            if (rule.cssText.includes("task-list-item-checkbox:checked::after")) return rule.cssText;
          }
        }
        return null;
      })()
      """
    )) as? String
  let afterRule = try #require(checkmarkRule)
  #expect(!afterRule.contains("border-right-color: ;"))
  #expect(afterRule.contains("border-right:") && afterRule.contains("border-bottom:"))
  let exporter = PreviewImage()
  exporter.writesClipboard = false
  let result = await exporter.export(
    page: "doc", width: 794, height: 540,
    html: "<div class='snapshot-root'><div style='height:500px'></div>\(markup)</div>",
    css: "", theme: "light", background: "", directory: directory,
    host: controller.panel.contentView)
  let reply = try #require(
    JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: String])
  let path = try #require(reply["path"])
  let bitmap = try #require(NSBitmapImageRep(data: Data(contentsOf: URL(fileURLWithPath: path))))
  let imagePixel = try #require(bitmap.colorAt(x: 10, y: 1010)?.usingColorSpace(.sRGB))
  let background = try #require(bitmap.colorAt(x: 10, y: 300)?.usingColorSpace(.sRGB))
  #expect(background.redComponent - imagePixel.redComponent > 0.5)

  _ = try await controller.webHost.webView.callAsyncJavaScript(
    """
    const data = new DataTransfer();
    const bytes = Uint8Array.from(atob(encoded), char => char.charCodeAt(0));
    data.items.add(new File([bytes], "pasted.png", { type: "image/png" }));
    data.items.add(new File([bytes], "duplicate.png", { type: "image/png" }));
    document.querySelector('#doc .cm-content').dispatchEvent(
      new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true })
    );
    return true;
    """, arguments: ["encoded": png.base64EncodedString()], in: nil, contentWorld: .page)
  let assets = directory.appending(path: "assets")
  for _ in 0..<200 {
    if (await controller.webHost.documentText())?.components(separatedBy: "![](assets/").count == 5
    {
      break
    }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(
    (await controller.webHost.documentText())?.components(separatedBy: "![](assets/").count == 5)
  #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path).count == 2)
}
