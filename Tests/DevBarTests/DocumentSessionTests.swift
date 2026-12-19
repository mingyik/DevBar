import Foundation
import Testing

@testable import DevBar

@MainActor
@Test func documentSessionSavesWithOriginalBOMAndCRLF() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let url = directory.appending(path: "notes.md")
  try (Data([0xEF, 0xBB, 0xBF]) + Data("旧内容\r\n".utf8)).write(to: url)
  let session = DocumentSession(defaults: UserDefaults(suiteName: UUID().uuidString)!)
  guard case .success(let opened) = await session.read(url) else {
    Issue.record("read failed")
    return
  }
  #expect(opened.hadBOM)
  session.adopt(opened)
  let outcome = await session.save("第一行\n第二行\n", saveAs: false)
  guard case .saved = outcome else {
    Issue.record("save failed: \(outcome)")
    return
  }
  let data = try Data(contentsOf: url)
  #expect(data.starts(with: [0xEF, 0xBB, 0xBF]))
  #expect(String(data: data.dropFirst(3), encoding: .utf8) == "第一行\r\n第二行\r\n")
}

@MainActor
@Test func documentSessionRefusesToOverwriteExternallyChangedFile() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let url = directory.appending(path: "notes.md")
  try Data("original".utf8).write(to: url)
  let session = DocumentSession(defaults: UserDefaults(suiteName: UUID().uuidString)!)
  guard case .success(let opened) = await session.read(url) else {
    Issue.record("read failed")
    return
  }
  session.adopt(opened)
  try Data("changed elsewhere".utf8).write(to: url)
  let outcome = await session.save("from DevBar", saveAs: false)
  #expect(outcome == .externalChanged)
  #expect(try String(contentsOf: url, encoding: .utf8) == "changed elsewhere")
}

@MainActor
@Test func documentSessionRemembersRecentFiles() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let defaults = UserDefaults(suiteName: UUID().uuidString)!
  let session = DocumentSession(defaults: defaults)
  var urls: [URL] = []
  for index in 0..<4 {
    let url = directory.appending(path: "\(index).md")
    try Data("file \(index)".utf8).write(to: url)
    urls.append(url)
    guard case .success(let opened) = await session.read(url) else {
      Issue.record("read failed")
      return
    }
    session.adopt(opened)
  }
  #expect(session.recent == [urls[3], urls[2], urls[1], urls[0]])
  #expect(defaults.stringArray(forKey: "recentDocumentPaths") == session.recent.map(\.path))
  guard case .success(let again) = await session.read(urls[1]) else {
    Issue.record("read failed")
    return
  }
  session.adopt(again)
  #expect(session.recent == [urls[3], urls[2], urls[1], urls[0]])
  #expect(DocumentSession(defaults: defaults).recent == session.recent)
  let entries = session.sidebarEntries(dirty: true)
  #expect(entries.map(\.url) == session.recent)
  #expect(entries.filter(\.selected).first?.url == urls[1])
}

@MainActor @Test func missingRecentDocumentsAreHiddenAndPruned() throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let existing = root.appending(path: "keep.md")
  let missing = root.appending(path: "gone.md")
  try Data("hello".utf8).write(to: existing)
  let defaults = UserDefaults(suiteName: UUID().uuidString)!
  defaults.set([missing.path, existing.path], forKey: "recentDocumentPaths")
  let session = DocumentSession(defaults: defaults)
  #expect(session.recent == [existing])
  try FileManager.default.removeItem(at: existing)
  #expect(session.recentEntries.isEmpty)
  session.pruneMissingRecent()
  #expect(session.recent.isEmpty)
  #expect(defaults.stringArray(forKey: "recentDocumentPaths") == [])
}

@MainActor @Test func selectingAnExistingDraftKeepsItsSidebarPosition() throws {
  let suite = "devbar.sidebar.order.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let session = DocumentSession(defaults: defaults)
  let first = try #require(session.stashDraft(["text": "first"]))
  let file = OpenedDocument(
    id: UUID().uuidString, url: FileManager.default.temporaryDirectory.appending(path: "order.md"),
    text: "", fileName: "order.md", mode: .markdown, hadBOM: false, newline: "\n")
  session.adopt(file)
  let activeFile = session.sidebarEntries(dirty: false).first { $0.selected }
  try session.removeSidebarEntry(try #require(activeFile), trash: false)
  let second = try #require(session.stashDraft(["text": "second"]))
  session.adopt(file)

  let order = session.sidebarEntries(dirty: false).compactMap(\.draftID)
  #expect(order == [second.id, first.id])
  #expect(session.activateDraft(id: first.id) != nil)
  let entries = session.sidebarEntries(dirty: true)
  #expect(entries.compactMap(\.draftID) == order)
  #expect(entries.first { $0.selected }?.draftID == first.id)
}

@MainActor
@Test func documentSessionResolvesRelativeMarkdownLinksFromTheOpenFile() {
  let document = URL(fileURLWithPath: "/tmp/devbar-link-test/方案.md")
  let session = DocumentSession(defaults: UserDefaults(suiteName: UUID().uuidString)!)
  let link = "docs/UI%E5%9F%BA%E5%87%86.md"
  #expect(session.resolveDocumentLink(link) == nil)

  session.adopt(
    OpenedDocument(
      id: "plan", url: document, text: "", fileName: "方案.md",
      mode: .markdown, hadBOM: false, newline: "\n"))

  #expect(session.resolveDocumentLink(link)?.path == "/tmp/devbar-link-test/docs/UI基准.md")
  #expect(session.resolveDocumentLink("docs/说明与视频制作提纲.md")?.lastPathComponent == "说明与视频制作提纲.md")
  #expect(session.resolveDocumentLink("file:///tmp/private.md") == nil)
  #expect(session.resolveDocumentLink("//example.com/page.md") == nil)
  #expect(session.resolveDocumentLink("%2Ftmp/private.md") == nil)
  #expect(session.resolveDocumentLink("docs/手册.pdf")?.lastPathComponent == "手册.pdf")
}

@MainActor
@Test func documentSessionRemovesIndividualEntriesAndClearsSidebar() throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let first = directory.appending(path: "a.md").standardizedFileURL
  let second = directory.appending(path: "b.md").standardizedFileURL
  try Data("# A".utf8).write(to: first)
  try Data("# B".utf8).write(to: second)
  let suite = "devbar.sidebar.clear.\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }

  let session = DocumentSession(defaults: defaults)
  session.adopt(
    OpenedDocument(
      id: "doc-a", url: first, text: "# A", fileName: "a.md",
      mode: .markdown, hadBOM: false, newline: "\n"))
  session.adopt(
    OpenedDocument(
      id: "doc-b", url: second, text: "# B", fileName: "b.md",
      mode: .markdown, hadBOM: false, newline: "\n"))
  let draft = session.stashDraft(["text": "# B edited", "savedText": "# B", "fileName": "b.md"])
  #expect(draft != nil)
  #expect(session.recent == [second, first])
  #expect(session.drafts.count == 1)

  session.removeRecent(first)
  #expect(session.recent == [second])
  #expect(defaults.stringArray(forKey: "recentDocumentPaths") == [second.path])

  if let draft {
    session.removeDraft(id: draft.id)
  }
  #expect(session.drafts.isEmpty)

  _ = session.stashDraft(["text": "# B edited again", "savedText": "# B", "fileName": "b.md"])
  #expect(session.drafts.count == 1)
  session.clearSidebarEntries()
  #expect(session.recent.isEmpty)
  #expect(session.drafts.isEmpty)
  #expect(defaults.stringArray(forKey: "recentDocumentPaths") == [])
}

@MainActor
@Test func documentSessionRestoresNamedEmptyDraft() throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let session = DocumentSession(defaults: defaults, draftRoot: root)
  try session.cacheCurrentDraft(["text": "", "fileName": "草稿"])
  let restored = DocumentSession(defaults: defaults, draftRoot: root)
  #expect(restored.drafts.first?.fileName == "草稿")
  #expect(restored.drafts.first?.text == "")
}

@MainActor
@Test func sidebarShowsOneDirtyRowForTheCurrentFile() async throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let url = root.appending(path: "note.md")
  try Data("original".utf8).write(to: url)
  let session = DocumentSession(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
  let file = try await session.read(url).get()
  session.adopt(file)
  let entries = session.sidebarEntries(dirty: true)
  let entry = try #require(entries.first)
  #expect(entries.count == 1)
  #expect(entry.status == .edited)
  #expect(entry.selected)
  try Data("changed outside DevBar".utf8).write(to: url)
  #expect(throws: (any Error).self) { try session.rename(entry, to: "renamed") }
  #expect(session.url == url)
}

@MainActor
@Test func removingCurrentFileResetsAssociationAndPreservesTheFile() async throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let url = root.appending(path: "note.md")
  try Data("original".utf8).write(to: url)
  let session = DocumentSession(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
  session.adopt(try await session.read(url).get())
  let entry = try #require(session.sidebarEntries(dirty: false).first)
  try session.removeSidebarEntry(entry, trash: false)
  #expect(session.url == nil)
  #expect(session.documentID == nil)
  #expect(session.sidebarEntries(dirty: false).isEmpty)
  #expect(try String(contentsOf: url, encoding: .utf8) == "original")
}

@MainActor
@Test func deletingRecoveredDraftClearsItsAttachments() throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let session = DocumentSession(defaults: defaults, draftRoot: root)
  try session.cacheCurrentDraft(["text": "draft"])
  let asset = session.imageBase.deletingLastPathComponent().appending(path: "assets")
  try FileManager.default.createDirectory(at: asset, withIntermediateDirectories: true)
  try Data([0]).write(to: asset.appending(path: "fixture.png"))
  let restored = DocumentSession(defaults: defaults, draftRoot: root)
  let entry = try #require(restored.sidebarEntries(dirty: false).first)
  try restored.removeSidebarEntry(entry, trash: true)
  #expect(restored.drafts.isEmpty)
  #expect(!FileManager.default.fileExists(atPath: asset.path))
}

@MainActor
@Test func renamingInactiveDraftRecreatesMissingCache() throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let session = DocumentSession(defaults: defaults, draftRoot: root)
  let draft = try #require(session.stashDraft(["text": "body"]))
  let entry = try #require(session.sidebarEntries(dirty: false).first)
  try FileManager.default.removeItem(at: root.appending(path: draft.id))
  #expect(try session.rename(entry, to: "新的名称") == "新的名称.md")
  let restored = DocumentSession(defaults: defaults, draftRoot: root)
  #expect(restored.drafts.first?.fileName == "新的名称.md")
  #expect(restored.drafts.first?.text == "body")
}

@MainActor
@Test func renamingInactiveDraftWorksWithoutPersistentCache() throws {
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let session = DocumentSession(defaults: defaults)
  let draft = try #require(session.stashDraft(["text": "body"]))
  let entry = try #require(session.sidebarEntries(dirty: false).first)
  #expect(try session.rename(entry, to: "新的名称") == "新的名称.md")
  #expect(session.draft(id: draft.id)?.fileName == "新的名称.md")
}

@MainActor
@Test func savingInactiveDraftKeepsActiveFileAndRetainsCacheOnFailure() async throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let cache = root.appending(path: "drafts")
  let blocked = root.appending(path: "blocked.md")
  try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let session = DocumentSession(defaults: defaults, draftRoot: cache)
  let path = "assets/image.png"
  let text = "![](\(path))"
  let draft = try #require(session.stashDraft(["text": text]))
  let source = cache.appending(path: draft.id)
  let original = try DocumentAssets.assetFolder(in: source).appending(path: "image.png")
  try documentTestPNG().write(to: original)

  let active = root.appending(path: "active.md")
  try Data("# Active".utf8).write(to: active)
  session.adopt(try await session.read(active).get())
  let activeID = session.documentID
  let references = [
    DocumentAssetReference(path: path, range: NSRange(location: 4, length: path.count))
  ]

  let failed = await session.save(text, saveAs: true, references: references, draft: draft) {
    blocked
  }
  #expect(failed == .failed)
  #expect(session.draft(id: draft.id)?.text == text)
  #expect(FileManager.default.fileExists(atPath: original.path))
  #expect(!FileManager.default.fileExists(atPath: root.appending(path: path).path))

  let destination = root.appending(path: "saved.md")
  let outcome = await session.save(text, saveAs: true, references: references, draft: draft) {
    destination
  }
  guard case .saved(let saved) = outcome else {
    Issue.record("Failed to save inactive draft")
    return
  }
  #expect(saved.url == destination)
  #expect(session.url == active)
  #expect(session.documentID == activeID)
  #expect(session.draft(id: draft.id) == nil)
  #expect(!FileManager.default.fileExists(atPath: source.path))
  #expect(try Data(contentsOf: root.appending(path: path)) == documentTestPNG())
}
