import Foundation
import ImageIO
import UniformTypeIdentifiers

struct DocumentImage: Sendable {
  let file: URL
  let data: Data
  let mime: String

  static func resolve(_ address: String, in directory: URL) -> DocumentImage? {
    // URLComponents may double-escape %20 when the path also contains raw Unicode.
    let rawPath = address.prefix { $0 != "?" && $0 != "#" }
    guard let components = URLComponents(string: address),
      components.scheme == nil, components.host == nil,
      let path = rawPath.removingPercentEncoding, !path.hasPrefix("/"),
      !path.isEmpty, !path.contains("\0")
    else { return nil }
    let base = directory.resolvingSymlinksInPath().standardizedFileURL
    let file = base.appendingPathComponent(path).resolvingSymlinksInPath()
      .standardizedFileURL
    guard file.path.hasPrefix(base.path == "/" ? "/" : base.path + "/"),
      let data = try? DocumentAssets.read(file), data.count <= DocumentAssets.byteLimit
    else { return nil }
    guard let image = CGImageSourceCreateWithData(data as CFData, nil),
      let identifier = CGImageSourceGetType(image) as String?,
      let mime = UTType(identifier)?.preferredMIMEType,
      [
        "image/png", "image/jpeg", "image/gif", "image/webp", "image/bmp", "image/tiff",
        "image/x-icon", "image/heic",
      ].contains(mime)
    else { return nil }
    return DocumentImage(file: file, data: data, mime: mime)
  }

  static func load(_ address: String, relativeTo document: URL?) async -> String? {
    guard let document else { return nil }
    return await Task.detached(priority: .utility) { () -> String? in
      guard let image = resolve(address, in: document.deletingLastPathComponent()) else {
        return nil
      }
      return "data:" + image.mime + ";base64," + image.data.base64EncodedString()
    }.value
  }
}
