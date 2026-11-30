import Foundation
import Testing

@testable import DevBar

@Test func documentImagesResolveRelativeToTheOpenedFile() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let folder = root.appendingPathComponent("notes")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }

  let sample = try #require(
    Data(
      base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l2sAAAAASUVORK5CYII="
    ))
  try sample.write(to: folder.appendingPathComponent("图 片.png"))
  try sample.write(to: root.appendingPathComponent("outside.png"))
  let document = folder.appendingPathComponent("README.md")

  #expect(
    await DocumentImage.load("%E5%9B%BE%20%E7%89%87.png", relativeTo: document)
      == "data:image/png;base64," + sample.base64EncodedString())
  #expect(await DocumentImage.load("../outside.png", relativeTo: document) == nil)
  #expect(await DocumentImage.load("missing.png", relativeTo: document) == nil)
}

@Test func draftAssetsCopyWithoutOverwritingAndOnlyRewriteImageRange() throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let source = root.appending(path: "draft")
  let target = root.appending(path: "saved")
  let path = "assets/image.png"
  let original = try DocumentAssets.assetFolder(in: source).appending(path: "image.png")
  let existing = try DocumentAssets.assetFolder(in: target).appending(path: "image.png")
  try Data([1]).write(to: original)
  try Data([2]).write(to: existing)
  let text = "![](assets/image.png) `assets/image.png`"
  var created: [URL] = []
  let result = try DocumentAssets.copy(
    [DocumentAssetReference(path: path, range: NSRange(location: 4, length: path.utf16.count))],
    text: text, from: source, to: target, created: &created)
  #expect(result == "![](assets/image-2.png) `assets/image.png`")
  #expect(try Data(contentsOf: existing) == Data([2]))
  #expect(try Data(contentsOf: #require(created.first)) == Data([1]))
}
