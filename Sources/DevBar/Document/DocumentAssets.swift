import Foundation
import ImageIO
import UniformTypeIdentifiers

struct DocumentAssetReference {
  let path: String
  let range: NSRange
}

enum DocumentAssets {
  static let byteLimit = 8 * 1024 * 1024

  static func read(_ url: URL) throws -> Data {
    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values.isRegularFile == true, let size = values.fileSize, size <= byteLimit else {
      throw CocoaError(.fileReadTooLarge)
    }
    return try Data(contentsOf: url)
  }

  static func write(_ bytes: Data, in folder: URL) throws -> String {
    guard bytes.count <= byteLimit,
      let image = CGImageSourceCreateWithData(bytes as CFData, nil),
      let identifier = CGImageSourceGetType(image) as String?,
      let type = UTType(identifier), let suffix = type.preferredFilenameExtension,
      let mime = type.preferredMIMEType,
      ["image/png", "image/jpeg", "image/gif", "image/webp", "image/heic"].contains(mime)
    else { throw CocoaError(.fileReadCorruptFile) }
    let name = "img-" + UUID().uuidString.lowercased() + "." + suffix
    let assets = try assetFolder(in: folder)
    try bytes.write(to: assets.appending(path: name), options: .withoutOverwriting)
    return "assets/" + name
  }

  static func assetFolder(in folder: URL) throws -> URL {
    let assets = folder.appending(path: "assets", directoryHint: .isDirectory)
    let base = folder.resolvingSymlinksInPath().standardizedFileURL
    guard
      assets.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent().path
        == base.path
    else { throw CocoaError(.fileWriteNoPermission) }
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    return assets
  }

  static func copy(
    _ references: [DocumentAssetReference], text: String, from source: URL, to target: URL,
    created: inout [URL]
  ) throws -> String {
    let rewritten = NSMutableString(string: text)
    var destinations: [String: String] = [:]
    for reference in references.sorted(by: { $0.range.location > $1.range.location }) {
      let parts = reference.path.split(separator: "/")
      guard parts.count == 2, parts.first == "assets",
        let name = parts.last.map(String.init), name != ".", name != "..",
        NSMaxRange(reference.range) <= rewritten.length,
        rewritten.substring(with: reference.range) == reference.path
      else { continue }
      if let destination = destinations[reference.path] {
        rewritten.replaceCharacters(in: reference.range, with: destination)
        continue
      }
      let original = source.appending(path: reference.path)
      let root = source.resolvingSymlinksInPath().standardizedFileURL.path
      guard original.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root + "/"),
        FileManager.default.fileExists(atPath: original.path)
      else { continue }
      let assets = try assetFolder(in: target)
      let bytes = try read(original)
      var candidate = name
      var index = 1
      while true {
        let file = assets.appending(path: candidate)
        do {
          try bytes.write(to: file, options: .withoutOverwriting)
          created.append(file)
          break
        } catch let error as NSError
          where error.domain == NSCocoaErrorDomain
          && error.code == NSFileWriteFileExistsError
        {
          index += 1
          let stem = (name as NSString).deletingPathExtension
          let suffix = (name as NSString).pathExtension
          candidate = stem + "-" + String(index) + (suffix.isEmpty ? "" : "." + suffix)
        }
      }
      let destination = "assets/" + candidate
      destinations[reference.path] = destination
      rewritten.replaceCharacters(in: reference.range, with: destination)
    }
    return rewritten as String
  }
}
