import AppKit
import Foundation
import Testing

@testable import DevBar

func documentTestPNG() throws -> Data {
  return try #require(
    Data(
      base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l2sAAAAASUVORK5CYII="
    ))
}

@Test func documentImagesResolveRelativeToTheOpenedFile() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let folder = root.appendingPathComponent("notes")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }

  let sample = try documentTestPNG()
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
  try documentTestPNG().write(to: original)
  try Data([2]).write(to: existing)
  let text = "![](assets/image.png) `assets/image.png`"
  var created: [URL] = []
  let result = try DocumentAssets.copy(
    [DocumentAssetReference(path: path, range: NSRange(location: 4, length: path.utf16.count))],
    text: text, from: source, to: target, created: &created)
  #expect(result == "![](assets/image-2.png) `assets/image.png`")
  #expect(try Data(contentsOf: existing) == Data([2]))
  #expect(try Data(contentsOf: #require(created.first)) == documentTestPNG())
}

@MainActor
@Test func saveAsCopiesOnlyReferencedLocalImagesAcrossFolders() async throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? fm.removeItem(at: root) }
  let source = root.appending(path: "notes")
  let media = source.appending(path: "media/12")
  try fm.createDirectory(at: media, withIntermediateDirectories: true)
  let png = try documentTestPNG()
  try png.write(to: media.appending(path: "图 (1).png"))
  let outside = root.appending(path: "outside.png")
  try png.write(to: outside)
  try fm.createSymbolicLink(at: source.appending(path: "link.png"), withDestinationURL: outside)
  try Data("invalid".utf8).write(to: source.appending(path: "invalid.png"))
  let path = "media/12/图%20%281%29.png"
  var text = ""
  var refs: [DocumentAssetReference] = []
  for address in [path, path, "link.png", "invalid.png", "../outside.png"] {
    text += "![图-w120]("
    refs.append(
      DocumentAssetReference(
        path: address, range: NSRange(location: text.utf16.count, length: address.utf16.count)))
    text += address + ")\n"
  }
  let file = source.appending(path: "note.md")
  try Data(text.utf8).write(to: file)
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let session = DocumentSession(defaults: defaults, draftRoot: root.appending(path: "drafts"))
  session.adopt(try await session.read(file).get())
  let target = root.appending(path: "copy")
  let copy = target.appending(path: "note.md")
  guard
    case .saved(let saved) = await session.save(
      text, saveAs: true, references: refs, chooseDestination: { copy })
  else {
    Issue.record("Save failed")
    return
  }
  let encoded = "assets/%E5%9B%BE%20%281%29.png"
  #expect(saved.text == text.replacingOccurrences(of: path, with: encoded))
  #expect(
    try fm.contentsOfDirectory(atPath: target.appending(path: "assets").path) == ["图 (1).png"])
  #expect(await DocumentImage.load(encoded, relativeTo: copy) != nil)
  #expect(try String(contentsOf: file, encoding: .utf8) == text)
}

@Test func importedImagesReuseOnlyMatchingBytes() throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let bytes = try documentTestPNG()
  let path = try DocumentAssets.write(bytes, in: root)
  #expect(try DocumentAssets.write(bytes, in: root) == path)
  let first = root.appending(path: path)
  try Data([1]).write(to: first)
  #expect(try DocumentAssets.write(bytes, in: root) != path)
  #expect(try Data(contentsOf: first) == Data([1]))
}

@MainActor @Test func documentImageMenuReturnsSelectedWidth() throws {
  let menu = NSMenu()
  let actions = DocumentImageMenu()
  actions.append(to: menu)
  let widths = try #require(menu.items.first(where: { $0.submenu != nil })?.submenu)
  let index = try #require(widths.items.firstIndex(where: { $0.tag == 50 }))
  widths.performActionForItem(at: index)
  #expect(actions.result { _ in nil } == #"{"action":"width","percent":50}"#)
}
