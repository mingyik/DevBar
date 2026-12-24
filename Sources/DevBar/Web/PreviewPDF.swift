import AppKit
import WebKit

/// Prints the export canvas without presenting AppKit's print UI.
@MainActor final class PreviewPDF: NSObject {
  private enum PrintError: Error { case noWindow, failed }

  private static let paperSize = CGSize(width: 595, height: 842)
  private var printContinuation: CheckedContinuation<Bool, Never>?

  static let printCSS = """
    @page { size: 595pt 842pt }
    @media print {
      html,body{-webkit-print-color-adjust:exact;print-color-adjust:exact}
      html body .snapshot-root{width:100% !important;margin:0;padding:0 !important;
        box-sizing:border-box;overflow-wrap:anywhere}
      .snapshot-root h1,.snapshot-root h2,.snapshot-root h3,
      .snapshot-root h4,.snapshot-root h5,.snapshot-root h6{
        break-after:avoid;page-break-after:avoid}
      .snapshot-root img,.snapshot-root .mmd,.snapshot-root blockquote{
        break-inside:avoid;page-break-inside:avoid}
      .snapshot-root img,.snapshot-root .mmd svg{
        max-height:260mm !important;max-width:100% !important;min-width:0 !important;
        width:auto !important;height:auto !important;object-fit:contain}
      .snapshot-root .table-wrap,.snapshot-root pre{overflow:visible}
      .snapshot-root table{width:100%;table-layout:fixed}
      .snapshot-root td,.snapshot-root th,.snapshot-root td code,.snapshot-root th code{
        min-width:0 !important;white-space:normal !important;overflow-wrap:anywhere !important}
      .snapshot-root tr{break-inside:avoid;page-break-inside:avoid}
      .snapshot-root thead{display:table-header-group}
      .snapshot-root pre{break-inside:auto;page-break-inside:auto}
    }
    """

  func render(_ view: WKWebView) async throws -> Data {
    guard let window = view.window else { throw PrintError.noWindow }
    let result = try await view.evaluateJavaScript(
      """
      (() => {
        const canvas = document.createElement("canvas");
        canvas.width = canvas.height = 1;
        const context = canvas.getContext("2d");
        context.fillStyle = getComputedStyle(document.body).backgroundColor;
        context.fillRect(0, 0, 1, 1);
        return Array.from(context.getImageData(0, 0, 1, 1).data);
      })()
      """)
    let background = result as? [Double]
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).pdf")
    defer { try? FileManager.default.removeItem(at: file) }
    let info = NSPrintInfo(dictionary: [:])
    info.paperSize = Self.paperSize
    info.topMargin = 22
    info.bottomMargin = 22
    info.leftMargin = 28
    info.rightMargin = 28
    info.isHorizontallyCentered = false
    info.isVerticallyCentered = false
    info.horizontalPagination = .fit
    info.verticalPagination = .automatic
    info.jobDisposition = .save
    info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
    let operation = view.printOperation(with: info)
    operation.showsPrintPanel = false
    operation.showsProgressPanel = false
    let succeeded = await withCheckedContinuation { continuation in
      printContinuation = continuation
      operation.runModal(
        for: window, delegate: self,
        didRun: #selector(printDidRun(_:success:contextInfo:)), contextInfo: nil)
    }
    guard succeeded else { throw PrintError.failed }
    return try Self.finishPrintedPages(file, background: background)
  }

  /// The print system can substitute fractional A4 bounds. Write the requested
  /// media box explicitly and keep the original vector content centered.
  private static func finishPrintedPages(_ file: URL, background: [Double]?) throws -> Data {
    let data = NSMutableData()
    guard let source = CGPDFDocument(file as CFURL), source.numberOfPages > 0,
      let consumer = CGDataConsumer(data: data as CFMutableData),
      let output = CGContext(consumer: consumer, mediaBox: nil, nil)
    else { throw PrintError.failed }
    for index in 1...source.numberOfPages {
      guard let page = source.page(at: index) else { throw PrintError.failed }
      var bounds = CGRect(origin: .zero, size: paperSize)
      let box = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
      output.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
      if let rgb = background, rgb.count == 4, rgb[3] == 255 {
        output.setFillColor(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255, alpha: 1)
        output.fill(bounds)
      }
      output.concatenate(
        page.getDrawingTransform(.mediaBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
      output.drawPDFPage(page)
      output.endPDFPage()
    }
    output.closePDF()
    return data as Data
  }

  @objc nonisolated private func printDidRun(
    _ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?
  ) {
    Task { @MainActor in
      let continuation = printContinuation
      printContinuation = nil
      continuation?.resume(returning: success)
    }
  }
}
