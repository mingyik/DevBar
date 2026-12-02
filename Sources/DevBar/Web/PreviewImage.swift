import AppKit
import DevBarCapture
import WebKit
import os

/// Exports the rendered preview using an isolated WebView for PNG and PDF.
/// The live panel is never resized or scrolled.
@MainActor final class PreviewImage: NSObject, WKNavigationDelegate {
  enum Format: String {
    case png, pdf, html
  }

  private let logger = Logger(subsystem: "local.devbar.app", category: "preview")
  private static let maximumDocumentPNGHeight = 32_768
  private static let maximumPNGPixels = 64_000_000
  private static let maximumPNGParts = 16
  private let pasteboard: NSPasteboard
  private var savedExports: [String: [URL]] = [:]
  private var busy = false
  private var releaseWhenIdle = false
  private var canvas: WKWebView?
  private var loadContinuation: CheckedContinuation<Bool, Never>?
  private var loadGeneration = 0
  var writesClipboard = true
  private(set) var lastSavedPath: String?

  init(pasteboard: NSPasteboard = .general) {
    self.pasteboard = pasteboard
    super.init()
  }

  static func dimensions(width: Double, height: Double, page: String = "json") -> (Int, Int)? {
    let maximumPixelHeight = page == "doc" ? maximumDocumentPNGHeight : 16_384
    guard width.isFinite, height.isFinite, width > 0, height > 0,
      width <= 8192, height <= Double(maximumPixelHeight) / 2
    else { return nil }
    let w = Int(ceil(width * 2))
    let h = Int(ceil(height * 2))
    guard w * h <= maximumPNGPixels else { return nil }
    return (w, h)
  }

  /// `snapshotWidth` is in points. Divide the wanted pixel width by the screen
  /// scale so the bitmap is 2× the CSS size on both 1× and 2× displays.
  static func snapshotPointWidth(pixels: Int, scale: CGFloat) -> CGFloat {
    CGFloat(pixels) / (scale > 0 ? scale : 2)
  }

  func releaseMemory() {
    guard !busy else {
      releaseWhenIdle = true
      return
    }
    releaseCanvas()
  }

  static func destination(
    directory: URL, now: Date, format: Format = .png, fileName: String? = nil,
    exists: (String) -> Bool
  ) -> URL {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
    var prefix = format == .png ? "DevBar 截图" : documentTitle(fileName)
    // Leave room for the timestamp, collision suffix and extension.
    while prefix.utf8.count > 200 { prefix.removeLast() }
    let base = "\(prefix) \(formatter.string(from: now))"
    var url = directory.appending(path: "\(base).\(format.rawValue)")
    var index = 2
    while exists(url.path) {
      url = directory.appending(path: "\(base) (\(index)).\(format.rawValue)")
      index += 1
    }
    return url
  }

  static func partDestinations(
    directory: URL, now: Date, count: Int, exists: (String) -> Bool
  ) -> [URL] {
    func numberedFiles(_ base: URL) -> [URL] {
      let name = base.deletingPathExtension().lastPathComponent
      return (0..<count).map { index in
        let suffix = String(format: "%02d", index + 1)
        return directory.appending(path: "\(name)-\(suffix).png")
      }
    }
    let base = destination(directory: directory, now: now) { path in
      numberedFiles(URL(fileURLWithPath: path)).contains { exists($0.path) }
    }
    return numberedFiles(base)
  }

  static func snapshotDocument(
    html: String, css: String, theme: String, background: String, format: Format = .png,
    fileName: String? = nil, highContrast: Bool = false
  ) -> String {
    let safeTheme = theme == "dark" ? "dark" : "light"
    let contrast = highContrast ? "high" : "normal"
    let safeCSS = css.replacingOccurrences(
      of: "</style", with: "<\\/style", options: .caseInsensitive)
    let backdrop = sanitizedHex(background) ?? "var(--snapshot-background)"
    let title: String
    let layout: String
    if format == .html {
      let escapedTitle = documentTitle(fileName)
        .replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
      title =
        "<title>\(escapedTitle)</title><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
      layout = """
        html{scrollbar-width:auto}
        html::-webkit-scrollbar{display:revert;width:revert;height:revert}
        html body .snapshot-root{margin:24px auto;max-width:100%}
        """
    } else if format == .pdf {
      title = ""
      layout = PreviewPDF.printCSS
    } else {
      title = ""
      layout = """
        /* Reserve the full viewport for document pixels on every tile. */
        html{scrollbar-width:none}
        html::-webkit-scrollbar{display:none}
        """
    }
    return """
      <!doctype html><html data-theme="\(safeTheme)" data-contrast="\(contrast)"><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; script-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'">\(title)<style>
      \(safeCSS)
      html,body{background:\(backdrop)}
      html,body{margin:0;display:block;height:auto;overflow:visible}
      html body .snapshot-root{display:block;visibility:visible;position:static;left:auto;top:auto;height:auto;overflow:visible}
      \(layout)
      </style></head><body>\(html)</body></html>
      """
  }

  func export(
    page: String,
    width: Double,
    height: Double,
    html: String,
    css: String,
    theme: String,
    background: String,
    format: Format = .png,
    fileName: String? = nil,
    highContrast: Bool = false,
    directory: URL? = nil, host: NSView? = nil
  ) async -> String {
    guard page == "doc" || (page == "json" && format == .png), !busy, !html.isEmpty else {
      return #"{"status":"failed"}"#
    }
    let pixels = Self.dimensions(width: width, height: height, page: page)
    let partHeight: Int?
    if format == .png && pixels == nil {
      guard page == "doc", let widthPixels = Self.dimensions(width: width, height: 0.5)?.0 else {
        return #"{"status":"tooLarge"}"#
      }
      let limit = min(Self.maximumDocumentPNGHeight, Self.maximumPNGPixels / widthPixels)
      guard height.isFinite, height > 0, height * 2 <= Double(limit * Self.maximumPNGParts) else {
        return #"{"status":"tooLarge"}"#
      }
      partHeight = limit
    } else {
      partHeight = nil
    }
    if format == .pdf {
      guard width.isFinite, height.isFinite, width > 0, height > 0 else {
        return #"{"status":"failed"}"#
      }
    }
    busy = true
    defer {
      busy = false
      if releaseWhenIdle {
        releaseWhenIdle = false
        releaseCanvas()
      }
    }
    let document = Self.snapshotDocument(
      html: html, css: css, theme: theme, background: background, format: format,
      fileName: fileName, highContrast: highContrast)
    let folder =
      directory ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    do {
      let data: Data
      if format == .html {
        data = Data(document.utf8)
      } else {
        guard let host = host ?? NSApp?.keyWindow?.contentView else {
          return #"{"status":"failed"}"#
        }
        let viewportHeight: Double = page == "doc" ? 1024 : 512
        let view = ensureCanvas(
          width: format == .pdf ? 794 : width, height: min(height, viewportHeight), host: host)
        guard await load(document, in: view) else { return #"{"status":"failed"}"# }
        if format == .pdf {
          try await prepareForExport(view)
          data = try await PreviewPDF().render(view)
        } else {
          let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
          if let partHeight {
            try await prepareForExport(view)
            guard
              let parts = try await pngParts(view, height: height, maximumHeight: partHeight)
            else { return #"{"status":"tooLarge"}"# }
            let files = try await savePNGParts(
              parts, view: view, width: width, scale: scale, folder: folder)
            lastSavedPath = files.first?.path
            logger.notice("previewExport format=png parts=\(files.count, privacy: .public)")
            return recordSaved(files)
          }
          guard let pixels else { return #"{"status":"tooLarge"}"# }
          try? await Task.sleep(for: .milliseconds(200))
          data = try CaptureFileWriter.encode(
            await tiledSnapshot(view, width: width, height: height, pixels: pixels, scale: scale))
        }
      }
      let file = Self.destination(
        directory: folder, now: Date(), format: format, fileName: fileName
      ) {
        FileManager.default.fileExists(atPath: $0)
      }
      try data.write(to: file, options: .atomic)
      if format == .png, writesClipboard {
        PasteboardBridge.writePNG(data, file: file, board: pasteboard)
      }
      if format == .png { lastSavedPath = file.path }
      logger.notice(
        "previewExport format=\(format.rawValue, privacy: .public) bytes=\(data.count, privacy: .public)"
      )
      return recordSaved([file])
    } catch {
      logger.error("previewExportFailed format=\(format.rawValue, privacy: .public)")
      return #"{"status":"failed"}"#
    }
  }

  private enum SnapshotError: Error { case invalidViewport, invalidTile, allocation }

  private func prepareForExport(_ view: WKWebView) async throws {
    _ = try await view.callAsyncJavaScript(
      """
      await Promise.allSettled(Array.from(document.images, image => {
        image.loading = "eager";
        return image.decode();
      }));
      await document.fonts.ready;
      return document.documentElement.offsetHeight;
      """, arguments: [:], in: nil, contentWorld: .defaultClient)
  }

  private func pngParts(
    _ view: WKWebView, height: Double, maximumHeight: Int
  ) async throws -> [Range<Int>]? {
    let result = try await view.callAsyncJavaScript(
      """
      const root = document.querySelector(".snapshot-root");
      if (!root) return [];
      const origin = root.getBoundingClientRect().top;
      const boxes = Array.from(root.children).flatMap(block => {
        const table = block.matches("table") ? block : block.querySelector(":scope > table");
        return table?.rows.length ? Array.from(table.rows) : [block];
      }).map(block => block.getBoundingClientRect())
        .filter(rect => rect.height > 0)
        .sort((a, b) => a.top - b.top);
      let bottom = 0;
      const cuts = [];
      for (const rect of boxes) {
        const top = rect.top - origin;
        if (top >= bottom) cuts.push(top + bottom);
        bottom = Math.max(bottom, rect.bottom - origin);
      }
      return cuts;
      """, arguments: [:], in: nil, contentWorld: .defaultClient)
    let total = Int(ceil(height * 2))
    // The sum of the two CSS coordinates is the midpoint in 2× pixels.
    let cuts = (result as? [Double] ?? []).filter { $0 > 0 && $0 < Double(total) }.map {
      Int($0.rounded(.down))
    }
    var parts: [Range<Int>] = []
    var start = 0
    while start < total {
      let remainingSlots = Self.maximumPNGParts - parts.count - 1
      guard remainingSlots >= 0 else { return nil }
      let limit = start + maximumHeight
      let earliest = max(start + 1, total - remainingSlots * maximumHeight)
      let end = total <= limit ? total : cuts.last { earliest <= $0 && $0 <= limit } ?? limit
      parts.append(start..<end)
      start = end
    }
    return parts
  }

  private func savePNGParts(
    _ parts: [Range<Int>], view: WKWebView, width: Double, scale: CGFloat, folder: URL
  ) async throws -> [URL] {
    let manager = FileManager.default
    let staging = folder.appending(path: ".\(UUID())", directoryHint: .isDirectory)
    try manager.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: staging) }
    let temporaryFiles = parts.indices.map { staging.appending(path: "\($0).png") }
    for (part, file) in zip(parts, temporaryFiles) {
      let image = try await tiledSnapshot(
        view, width: width, height: Double(part.upperBound) / 2,
        pixels: (Int(ceil(width * 2)), part.count), scale: scale, startPixel: part.lowerBound)
      try autoreleasepool {
        try CaptureFileWriter.encode(image).write(to: file)
      }
    }
    let files = Self.partDestinations(
      directory: folder, now: Date(), count: parts.count, exists: manager.fileExists(atPath:))
    var published: [URL] = []
    do {
      for (temporaryFile, file) in zip(temporaryFiles, files) {
        try manager.moveItem(at: temporaryFile, to: file)
        published.append(file)
      }
    } catch {
      for file in published { try? manager.removeItem(at: file) }
      throw error
    }
    return files
  }

  /// WebKit can omit composited/text content beyond its real viewport even when
  /// takeSnapshot's rect is taller. Scroll only the isolated export document and
  /// assemble viewport-sized tiles; never scroll or resize the user's panel.
  private func tiledSnapshot(
    _ view: WKWebView, width: Double, height: Double,
    pixels: (Int, Int), scale: CGFloat, startPixel: Int = 0
  ) async throws -> CGImage {
    guard let viewport = try await view.evaluateJavaScript("window.innerHeight") as? Double,
      viewport > 0
    else { throw SnapshotError.invalidViewport }
    guard
      let context = CGContext(
        data: nil, width: pixels.0, height: pixels.1,
        bitsPerComponent: 8, bytesPerRow: pixels.0 * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw SnapshotError.allocation }
    var top = Double(startPixel) / 2
    while top < height {
      guard
        let scroll = try await view.evaluateJavaScript(
          "window.scrollTo(0, \(top.rounded(.down))); window.scrollY")
          as? Double
      else { throw SnapshotError.invalidTile }
      let localTop = max(0, top - scroll)
      let tileHeight = min(viewport - localTop, height - top)
      guard tileHeight > 0 else { throw SnapshotError.invalidTile }
      try await Task.sleep(for: .milliseconds(40))
      let config = WKSnapshotConfiguration()
      config.rect = CGRect(x: 0, y: localTop, width: width, height: tileHeight)
      config.snapshotWidth = NSNumber(
        value: Double(Self.snapshotPointWidth(pixels: pixels.0, scale: scale)))
      config.afterScreenUpdates = true
      let image = try await view.takeSnapshot(configuration: config)
      guard let tiff = image.tiffRepresentation, let tile = NSBitmapImageRep(data: tiff)?.cgImage
      else { throw SnapshotError.invalidTile }
      let startRow = Int(ceil(top * 2)) - startPixel
      let endRow = min(pixels.1, Int(ceil((top + tileHeight) * 2)) - startPixel)
      context.draw(
        tile,
        in: CGRect(x: 0, y: pixels.1 - endRow, width: pixels.0, height: endRow - startRow))
      top += tileHeight
    }
    guard let image = context.makeImage() else { throw SnapshotError.allocation }
    return image
  }

  func reveal(path: String) {
    guard let files = savedExports[path] else { return }
    NSWorkspace.shared.activateFileViewerSelecting(files)
  }

  private func recordSaved(_ files: [URL]) -> String {
    let path = files[0].path
    savedExports[path] = files
    var result: [String: BridgeJSON] = ["status": .string("saved"), "path": .string(path)]
    if files.count > 1 {
      result["paths"] = .array(files.map { .string($0.path) })
    }
    return BridgeJSON.object(result).canonical()
  }

  private func ensureCanvas(width: Double, height: Double, host: NSView) -> WKWebView {
    let size = NSSize(width: width, height: height)
    if let canvas {
      canvas.setFrameSize(size)
      if canvas.superview !== host {
        canvas.removeFromSuperview()
        host.addSubview(canvas, positioned: .below, relativeTo: nil)
      }
      return canvas
    }
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    let view = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
    view.navigationDelegate = self
    view.setFrameOrigin(NSPoint(x: -20000, y: 0))
    host.addSubview(view, positioned: .below, relativeTo: nil)
    canvas = view
    return view
  }

  private func releaseCanvas() {
    loadGeneration += 1
    finishLoad(false)
    guard let canvas else { return }
    canvas.stopLoading()
    canvas.navigationDelegate = nil
    canvas.removeFromSuperview()
    self.canvas = nil
  }

  private func load(_ html: String, in view: WKWebView) async -> Bool {
    loadGeneration += 1
    let generation = loadGeneration
    return await withCheckedContinuation { continuation in
      finishLoad(false)
      loadContinuation = continuation
      view.loadHTMLString(html, baseURL: nil)
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(30))
        guard generation == self.loadGeneration else { return }
        self.finishLoad(false)
      }
    }
  }

  private func finishLoad(_ ok: Bool) {
    loadContinuation?.resume(returning: ok)
    loadContinuation = nil
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    finishLoad(true)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    finishLoad(false)
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    finishLoad(false)
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
  ) {
    let scheme = navigationAction.request.url?.scheme?.lowercased()
    decisionHandler(scheme == "http" || scheme == "https" ? .cancel : .allow)
  }

  private static func sanitizedHex(_ value: String) -> String? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil else {
      return nil
    }
    return trimmed
  }

  private static func documentTitle(_ fileName: String?) -> String {
    guard let fileName, !fileName.contains("\0") else { return Strings.documentExportFileName }
    let component = (fileName as NSString).lastPathComponent
    let stem = (component as NSString).deletingPathExtension
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return stem.isEmpty ? Strings.documentExportFileName : stem
  }
}
