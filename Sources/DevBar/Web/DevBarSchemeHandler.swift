import Foundation
import QuartzCore
import WebKit

@MainActor final class DevBarSchemeHandler: NSObject, WKURLSchemeHandler {
  let root: URL
  private var active: Set<ObjectIdentifier> = []
  var trace: ((String) -> Void)?

  init(root: URL) {
    self.root = root
  }

  func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
    let id = ObjectIdentifier(task)
    active.insert(id)
    defer { active.remove(id) }
    let started = CACurrentMediaTime()
    guard let url = task.request.url, let file = WebFileMap.file(for: url, root: root) else {
      fail(task, status: 403)
      return
    }
    guard let data = try? Data(contentsOf: file)
    else {
      fail(task, status: 404)
      return
    }
    guard active.contains(id) else { return }
    let kind = ["js", "html", "css"].contains(file.pathExtension) ? file.pathExtension : "other"
    trace?(
      "schemeResourceRead kind=\(kind) bytes=\(data.count) readMs=\((CACurrentMediaTime()-started)*1000)"
    )
    guard
      let response = HTTPURLResponse(
        url: url,
        statusCode: 200,
        httpVersion: "HTTP/1.1",
        headerFields: [
          "Content-Type": WebFileMap.mimeType(for: file),
          "Content-Security-Policy": DevBarCSP.header,
          "Content-Length": String(data.count),
          "Cache-Control": "no-store",
        ]
      )
    else {
      fail(task, status: 500)
      return
    }
    task.didReceive(response)
    guard active.contains(id) else { return }
    task.didReceive(data)
    if active.contains(ObjectIdentifier(task)) { task.didFinish() }
  }

  func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
    active.remove(ObjectIdentifier(task))
  }

  private func fail(_ task: any WKURLSchemeTask, status: Int) {
    guard active.contains(ObjectIdentifier(task)) else { return }
    let url = task.request.url ?? URL(string: "devbar://app/")!
    if let response = HTTPURLResponse(
      url: url, statusCode: status, httpVersion: "HTTP/1.1",
      headerFields: [
        "Content-Security-Policy": DevBarCSP.header
      ])
    {
      task.didReceive(response)
    }
    if active.contains(ObjectIdentifier(task)) { task.didFinish() }
  }
}
