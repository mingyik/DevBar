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
  let exporter = PreviewImage()
  exporter.writesClipboard = false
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
  let page = try #require(pdf.page(at: 0))
  #expect(page.bounds(for: .mediaBox).height == 2_500)
  let thumbnail = page.thumbnail(of: CGSize(width: 45, height: 625), for: .mediaBox)
  let tiff = try #require(thumbnail.tiffRepresentation)
  let bitmap = try #require(NSBitmapImageRep(data: tiff))
  let background = try #require(
    bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
  #expect(abs(background.redComponent - 37.0 / 255) < 0.06)
  let imagePixel = try #require(bitmap.colorAt(x: 10, y: 505)?.usingColorSpace(.sRGB))
  let imageBackdrop = try #require(bitmap.colorAt(x: 35, y: 505)?.usingColorSpace(.sRGB))
  #expect(imageBackdrop.redComponent - imagePixel.redComponent > 0.5)
}

@Test @MainActor func markdownPreviewPDFEnforcesTheSinglePageLimit() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let exporter = PreviewImage()
  let host = NSView()
  let result = await exporter.export(
    page: "doc", width: 794, height: 14_400.5,
    html: "<div class='snapshot-root' style='height:14400.5px'>Document</div>",
    css: "", theme: "light", background: "", format: .pdf, directory: directory, host: host)
  let reply = try #require(
    JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: String])
  #expect(reply["status"] == "pdfTooTall")
  #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)

  let allowed = await exporter.export(
    page: "doc", width: 794, height: 14_400,
    html: "<div class='snapshot-root' style='height:14400px'>Document</div>",
    css: "", theme: "light", background: "", format: .pdf, directory: directory, host: host)
  let saved = try #require(
    JSONSerialization.jsonObject(with: Data(allowed.utf8)) as? [String: String])
  let path = try #require(saved["path"])
  let pdf = try #require(PDFDocument(url: URL(fileURLWithPath: path)))
  #expect(pdf.page(at: 0)?.bounds(for: .mediaBox).height == 14_400)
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
  receiver.receive([source])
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
    document.querySelector('#doc .cm-content').dispatchEvent(
      new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true })
    );
    return true;
    """, arguments: ["encoded": png.base64EncodedString()], in: nil, contentWorld: .page)
  let assets = directory.appending(path: "assets")
  for _ in 0..<200 {
    if (await controller.webHost.documentText())?.components(separatedBy: "![](assets/").count == 3
    {
      break
    }
    try await Task.sleep(for: .milliseconds(25))
  }
  #expect(
    (await controller.webHost.documentText())?.components(separatedBy: "![](assets/").count == 3)
  #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path).count == 2)
}
