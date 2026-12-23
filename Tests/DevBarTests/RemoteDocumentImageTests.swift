import AppKit
import Foundation
import ImageIO
import Testing

@testable import DevBar

private final class BitmapProtocol: URLProtocol, @unchecked Sendable {
  static let png = Data(
    base64Encoded:
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
  )!
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!
    var headers = ["Content-Type": "image/png"]
    var body = Self.png
    switch url.path {
    case "/private": headers["Location"] = "https://127.0.0.1/logo"
    case "/downgrade": headers["Location"] = "http://8.8.8.8/logo"
    case "/loop": headers["Location"] = "/loop"
    case "/redirect": headers["Location"] = "/logo"
    case "/length": headers["Content-Length"] = String(DocumentAssets.byteLimit + 1)
    case "/chunked": body = Data(count: DocumentAssets.byteLimit + 1)
    case "/svg": body = Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8)
    case "/html": body = Data("<html><script></script></html>".utf8)
    case "/mime": headers["Content-Type"] = "image/svg+xml"
    case "/timeout":
      client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
      return
    default: break
    }
    let response = HTTPURLResponse(
      url: url, statusCode: headers["Location"] == nil ? 200 : 302, httpVersion: "HTTP/1.1",
      headerFields: headers)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: body)
    client?.urlProtocolDidFinishLoading(self)
  }
}

@Test func remoteImageRejectsUnsafeTargetsBeforeLoading() throws {
  for address in [
    "http://example.org/a", "file:///tmp/x", "data:image/png;base64,AA==", "ftp://example.org/a",
    "https://u:p@example.org/a", "https://localhost./", "https://a.local/", "https://127.1",
    "https://2130706433", "https://0x7f000001", "https://0.0.0.0", "https://10.1.1.1",
    "https://172.31.0.1", "https://192.168.1.1", "https://169.254.1.1", "https://100.64.1.1",
    "https://224.0.0.1", "https://[::]", "https://[::1]", "https://[::ffff:127.0.0.1]",
    "https://[fd00::1]", "https://[fe80::1]", "https://[ff02::1]",
  ] {
    #expect(throws: RemoteDocumentImage.Failure.self) {
      try RemoteDocumentImage.target(URL(string: address)!)
    }
  }
  #expect(
    try RemoteDocumentImage.target(URL(string: "https://cdn.example.org/logo")!)
      == "cdn.example.org")
  let config = RemoteDocumentImage.configuration()
  #expect(!config.httpShouldSetCookies)
  #expect(config.httpCookieStorage == nil)
  #expect(config.urlCache == nil)
  #expect(config.urlCredentialStorage == nil)
}

@Test func remoteImageValidatesEachResponseWithoutNetwork() async throws {
  func load(_ path: String) async throws -> String {
    try await RemoteDocumentImage.load(
      "https://8.8.8.8/" + path, protocolClass: BitmapProtocol.self)
  }
  for path in ["logo", "redirect"] {
    #expect(
      try await load(path) == "data:image/png;base64," + BitmapProtocol.png.base64EncodedString())
  }
  let failures: [String: RemoteDocumentImage.Failure] = [
    "private": .blocked, "downgrade": .invalidURL, "loop": .blocked, "svg": .unsupported,
    "html": .unsupported,
    "mime": .unsupported, "length": .tooLarge, "chunked": .tooLarge, "timeout": .timeout,
  ]
  for (path, reason) in failures {
    await #expect(throws: reason) { try await load(path) }
  }
}

@Test func remoteImageRejectsExcessivePixelDimensions() throws {
  let context = try #require(
    CGContext(
      data: nil, width: 16385, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  )
  let bytes = NSMutableData()
  let destination = try #require(
    CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
  CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
  try #require(CGImageDestinationFinalize(destination))
  #expect(throws: RemoteDocumentImage.Failure.tooLarge) {
    try RemoteDocumentImage.bitmap(bytes as Data, mime: "image/png")
  }
}

@MainActor @Test func remoteImageBridgeChecksVisibleDocumentAndOrigin() async throws {
  _ = NSApplication.shared
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  let host = WebHost(
    theme: ThemeManager(defaults: UserDefaults(suiteName: "devbar.remote.\(UUID())")!),
    webRoot: root.appending(path: "Web/dist"), store: ScreenStateStore(inMemory: true))
  host.setPanelVisible(true)
  try #require(await host.waitUntilReady(timeout: .seconds(20)))
  let window = NSPanel(
    contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  window.contentView = host.webView
  window.orderFrontRegardless()
  defer { window.orderOut(nil) }
  host.canLoadRemoteImage = { $0 == "current" }
  func status(_ id: String) async throws -> String? {
    try await host.webView.callAsyncJavaScript(
      """
      const reply = await window.webkit.messageHandlers.devbar.postMessage(JSON.stringify({
        v:1,id:"test",type:"doc.remoteImage",payload:{documentId:id,address:"file:///invalid"}
      }));
      return JSON.parse(reply).status;
      """, arguments: ["id": id], in: nil, contentWorld: .page) as? String
  }
  #expect(try await status("stale") == "blocked")
  #expect(try await status("current") == "invalidURL")
  host.setPanelVisible(false)
  #expect(try await status("current") == "blocked")
}
