import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum RemoteDocumentImage {
  enum Failure: String, Error {
    case blocked, invalidURL, tooLarge, unsupported, timeout, failed
  }

  // Reject noncanonical IP literals too (integer, octal and hex IPv4).
  static func publicIP(_ host: String) -> Bool? {
    var address = in_addr()
    if inet_aton(host, &address) == 1 {
      let ip = UInt32(bigEndian: address.s_addr)
      func matches(_ network: UInt32, _ bits: Int) -> Bool {
        ip >> (32 - bits) == network >> (32 - bits)
      }
      return ip < 0xe000_0000 && !matches(0, 8) && !matches(0x0a00_0000, 8)
        && !matches(0x6440_0000, 10) && !matches(0x7f00_0000, 8)
        && !matches(0xa9fe_0000, 16) && !matches(0xac10_0000, 12)
        && !matches(0xc000_0000, 24) && !matches(0xc000_0200, 24)
        && !matches(0xc058_6300, 24) && !matches(0xc0a8_0000, 16)
        && !matches(0xc612_0000, 15) && !matches(0xc633_6400, 24)
        && !matches(0xcb00_7100, 24)
    }
    var v6 = in6_addr()
    guard inet_pton(AF_INET6, host, &v6) == 1 else { return nil }
    // Only global unicast, excluding special-purpose, documentation and 6to4.
    let prefix = withUnsafeBytes(of: v6) { UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self)) }
    return prefix >> 29 == 1 && !(0x2001_0000...0x2001_01ff).contains(prefix)
      && prefix != 0x2001_0db8 && prefix >> 16 != 0x2002 && prefix >> 12 != 0x3fff0
  }

  static func target(_ url: URL) throws -> String {
    guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
      var host = url.host?.lowercased(), !host.isEmpty, !host.contains("%"),
      !url.absoluteString.contains("\\")
    else { throw Failure.invalidURL }
    if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
    if host.hasSuffix(".") { host.removeLast() }
    if let allowed = publicIP(host) {
      guard allowed else { throw Failure.blocked }
    } else {
      let labels = host.components(separatedBy: ".")
      guard labels.count > 1,
        !["localhost", "local", "internal", "home", "lan", "arpa"].contains(labels.last ?? ""),
        labels.allSatisfy({
          !$0.isEmpty && $0.utf8.count <= 63
            && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        })
      else { throw Failure.blocked }
    }
    return host
  }

  private static func resolve(_ host: String) async throws {
    if publicIP(host) == true { return }
    // getaddrinfo may outlive the UI request. Bound the wait and check every answer.
    let answers = AsyncStream<Bool> { stream in
      DispatchQueue.global(qos: .utility).async {
        defer { stream.finish() }
        var first: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, nil, &first) == 0, let first else {
          stream.yield(false)
          return
        }
        defer { freeaddrinfo(first) }
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor?.pointee {
          var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
          guard
            getnameinfo(
              entry.ai_addr, entry.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0,
              NI_NUMERICHOST) == 0,
            let ip = buffer.withUnsafeBufferPointer({ String(validatingCString: $0.baseAddress!) }),
            publicIP(ip) == true
          else {
            stream.yield(false)
            return
          }
          cursor = entry.ai_next
        }
        stream.yield(true)
      }
      DispatchQueue.global().asyncAfter(deadline: .now() + 3) { stream.finish() }
    }
    for await allowed in answers {
      guard allowed else { throw Failure.blocked }
      return
    }
    throw Failure.timeout
  }

  private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
  }

  static func configuration() -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCache = nil
    config.urlCredentialStorage = nil
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.timeoutIntervalForRequest = 10
    config.timeoutIntervalForResource = 10
    return config
  }

  static func load(_ address: String, protocolClass: URLProtocol.Type? = nil) async throws -> String
  {
    guard address.utf8.count <= 8192, var url = URL(string: address) else {
      throw Failure.invalidURL
    }
    let config = configuration()
    if let protocolClass { config.protocolClasses = [protocolClass] }
    let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let deadline = ContinuousClock.now + .seconds(10)
    do {
      for hop in 0...5 {
        let host = try target(url)
        try await resolve(host)
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw Failure.timeout }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse else { throw Failure.failed }
        if [301, 302, 303, 307, 308].contains(http.statusCode) {
          bytes.task.cancel()
          guard hop < 5, let location = http.value(forHTTPHeaderField: "Location"),
            let next = URL(string: location, relativeTo: url)?.absoluteURL
          else { throw Failure.blocked }
          url = next
          continue
        }
        guard http.statusCode == 200 else { throw Failure.failed }
        guard http.expectedContentLength <= DocumentAssets.byteLimit else { throw Failure.tooLarge }
        let mime = http.mimeType ?? ""
        guard types.contains(mime) else { throw Failure.unsupported }
        var body = Data()
        for try await byte in bytes {
          guard body.count < DocumentAssets.byteLimit else { throw Failure.tooLarge }
          body.append(byte)
        }
        return try bitmap(body, mime: mime)
      }
      throw Failure.blocked
    } catch let error as URLError {
      throw error.code == .timedOut ? Failure.timeout : Failure.failed
    }
  }

  private static let types: Set<String> = [
    "image/png", "image/jpeg", "image/gif", "image/webp", "image/heic", "image/bmp", "image/tiff",
  ]

  static func bitmap(_ data: Data, mime: String) throws -> String {
    guard data.count <= DocumentAssets.byteLimit else { throw Failure.tooLarge }
    guard types.contains(mime),
      let source = CGImageSourceCreateWithData(data as CFData, nil),
      let id = CGImageSourceGetType(source) as String?,
      UTType(id)?.preferredMIMEType == mime,
      CGImageSourceGetStatus(source) == .statusComplete
    else { throw Failure.unsupported }
    let count = CGImageSourceGetCount(source)
    guard (1...256).contains(count) else { throw Failure.tooLarge }
    var remaining = 24_000_000
    for index in 0..<count {
      guard
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
        let width = properties[kCGImagePropertyPixelWidth] as? Int,
        let height = properties[kCGImagePropertyPixelHeight] as? Int
      else { throw Failure.unsupported }
      guard (1...16384).contains(width), (1...16384).contains(height), width <= remaining / height
      else { throw Failure.tooLarge }
      remaining -= width * height
    }
    guard CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { throw Failure.unsupported }
    return "data:\(mime);base64," + data.base64EncodedString()
  }
}
