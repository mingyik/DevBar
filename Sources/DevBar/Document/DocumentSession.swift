import AppKit
import DevBarCore
import Foundation
import UniformTypeIdentifiers

struct OpenedDocument: Equatable {
  let id: String
  let url: URL
  let text: String
  let fileName: String
  let mode: DocMode?
  let hadBOM: Bool
  let newline: String
}

enum DocumentOpenError: Error {
  case unsupported, tooLarge, notUTF8, unreadable
}

struct SavedDocument: Equatable {
  let text: String
  let id: String
  let url: URL
  let fileName: String
}

struct DocumentDraft: Identifiable, Equatable {
  let id: String
  let fileName: String?
  let text: String
  let savedText: String
  let docMode: String
  let modeLocked: Bool
  let display: String
  let url: URL?
  let signature: FileSignature?
  let hadBOM: Bool
  let newline: String

  var title: String {
    guard let fileName, !fileName.isEmpty else { return Strings.documentUntitled }
    let name = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
    return name.isEmpty ? fileName : name
  }

  var typeTag: String {
    guard let fileName, !fileName.isEmpty else { return docMode == "mermaid" ? "MMD" : "MD" }
    return documentTypeLabel(URL(fileURLWithPath: fileName).pathExtension)
  }
}

private struct DraftMetadata: Codable {
  let fileName: String?
  let docMode: String
  let modeLocked: Bool
  let display: String
}

enum DocumentSaveOutcome: Equatable {
  case saved(SavedDocument)
  case canceled
  case failed
  case externalChanged
  case missing
}

/// Owns the current text source file association, file signatures, recent
/// documents and safe writes. The Web process only ever sees opaque ids.
@MainActor @Observable
final class DocumentSession {
  private let defaults: UserDefaults
  private static let recentKey = "recentDocumentPaths"
  private(set) var url: URL?
  private(set) var documentID: String?
  private(set) var recent: [URL]
  private(set) var drafts: [DocumentDraft] = []
  private var signature: FileSignature?
  private var hadBOM = false
  private var newline = "\n"
  private var saveInProgress = false

  private let draftRoot: URL?
  private let cachesDrafts: Bool
  private var cacheID = UUID().uuidString

  var imageBase: URL {
    url ?? cacheRoot.appending(path: documentID ?? cacheID).appending(path: "draft.md")
  }

  func importImage(_ bytes: Data) throws -> String {
    try DocumentAssets.write(bytes, in: imageBase.deletingLastPathComponent())
  }

  private var cacheRoot: URL {
    draftRoot ?? DataLocations.root.appending(path: "Markdown/Temp")
  }

  init(
    defaults: UserDefaults = .standard, draftRoot: URL? = nil, cachesDrafts: Bool = false
  ) {
    self.cachesDrafts = cachesDrafts || draftRoot != nil
    self.draftRoot = draftRoot
    self.defaults = defaults
    let paths = defaults.stringArray(forKey: Self.recentKey) ?? []
    let supportedExtensions = Set(FileRoute.documentExtensions)
    var unique: [URL] = []
    for path in paths {
      let url = URL(fileURLWithPath: path).standardizedFileURL
      guard supportedExtensions.contains(url.pathExtension.lowercased()),
        FileManager.default.fileExists(atPath: url.path)
      else { continue }
      if !unique.contains(url) { unique.append(url) }
    }
    recent = Array(unique.prefix(RecentDocuments.limit))
    if recent.map(\.path) != paths {
      defaults.set(recent.map(\.path), forKey: Self.recentKey)
    }
    if self.cachesDrafts { restoreDrafts() }
  }

  private func restoreDrafts() {
    let manager = FileManager.default
    let folders =
      (try? manager.contentsOfDirectory(
        at: cacheRoot,
        includingPropertiesForKeys: [
          .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey,
        ]
      )) ?? []
    var recovered: [(DocumentDraft, Date)] = []
    for folder in folders {
      guard UUID(uuidString: folder.lastPathComponent) != nil,
        let info = try? folder.resourceValues(forKeys: [
          .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey,
        ]), info.isDirectory == true, info.isSymbolicLink != true
      else { continue }
      let date = info.contentModificationDate ?? .distantPast
      let body = folder.appending(path: "draft.md")
      let bodySize = try? body.resourceValues(forKeys: [.fileSizeKey]).fileSize
      if let bodySize, bodySize <= DocumentFile.byteLimit,
        MemoryBudget.allows(bytes: bodySize),
        let data = try? Data(contentsOf: folder.appending(path: "meta.json")),
        let metadata = try? JSONDecoder().decode(DraftMetadata.self, from: data),
        let text = try? String(contentsOf: body, encoding: .utf8),
        !text.isEmpty || metadata.fileName != nil
      {
        recovered.append(
          (
            DocumentDraft(
              id: folder.lastPathComponent, fileName: metadata.fileName, text: text,
              savedText: "", docMode: metadata.docMode, modeLocked: metadata.modeLocked,
              display: metadata.display, url: nil, signature: nil, hadBOM: false, newline: "\n"),
            date
          ))
      } else if date < Date().addingTimeInterval(-7 * 24 * 60 * 60) {
        try? manager.removeItem(at: folder)
      }
    }
    drafts = recovered.sorted { $0.1 > $1.1 }.map(\.0)
  }

  func cacheCurrentDraft(_ snapshot: [String: Any]) throws {
    guard cachesDrafts, url == nil, snapshot["documentId"] as? String == documentID,
      let text = snapshot["text"] as? String
    else { return }
    let name = (snapshot["fileName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    let id = documentID ?? cacheID
    let folder = cacheRoot.appending(path: id)
    if text.isEmpty && name == nil && !FileManager.default.fileExists(atPath: folder.path) {
      return
    }
    let metadata = DraftMetadata(
      fileName: name, docMode: snapshot["docMode"] as? String ?? "markdown",
      modeLocked: snapshot["modeLocked"] as? Bool ?? false,
      display: snapshot["display"] as? String ?? "source")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: folder.appending(path: "draft.md"), options: .atomic)
    try JSONEncoder().encode(metadata).write(
      to: folder.appending(path: "meta.json"), options: .atomic)
  }

  var recentEntries: [(url: URL, exists: Bool)] {
    recent.filter { FileManager.default.fileExists(atPath: $0.path) }.map { ($0, true) }
  }

  func pruneMissingRecent() {
    let existing = recent.filter { FileManager.default.fileExists(atPath: $0.path) }
    guard existing != recent else { return }
    recent = existing
    defaults.set(recent.map(\.path), forKey: Self.recentKey)
  }

  func removeRecent(_ target: URL) {
    let standardized = target.standardizedFileURL.path
    let remaining = recent.filter { $0.standardizedFileURL.path != standardized }
    guard remaining != recent else { return }
    recent = remaining
    defaults.set(recent.map(\.path), forKey: Self.recentKey)
  }

  func removeDraft(id: String) {
    drafts.removeAll { $0.id == id }
    if cachesDrafts { try? FileManager.default.removeItem(at: cacheRoot.appending(path: id)) }
  }

  func clearSidebarEntries() {
    if !recent.isEmpty {
      recent = []
      defaults.set([String](), forKey: Self.recentKey)
    }
    for draft in drafts { removeDraft(id: draft.id) }
  }

  func resolveDocumentLink(_ href: String) -> URL? {
    guard let url, let link = URLComponents(string: href),
      link.scheme == nil, link.host == nil, !link.path.isEmpty,
      !link.path.hasPrefix("/"), !link.path.contains("\0")
    else { return nil }
    return url.deletingLastPathComponent().appending(path: link.path).standardizedFileURL
  }

  func read(_ file: URL) async -> Result<OpenedDocument, DocumentOpenError> {
    let url = file.standardizedFileURL
    let result = await Task.detached(priority: .userInitiated) {
      () -> Result<
        (DocumentFile.Decoded, DocMode?), DocumentOpenError
      > in
      do {
        let values = try url.resourceValues(forKeys: [
          .isRegularFileKey, .isPackageKey, .fileSizeKey,
        ])
        guard values.isRegularFile == true, values.isPackage != true else {
          return .failure(.unreadable)
        }
        guard let size = values.fileSize, size <= DocumentFile.byteLimit else {
          return .failure(.tooLarge)
        }
        let data = try Data(contentsOf: url)
        guard data.count <= DocumentFile.byteLimit else { return .failure(.tooLarge) }
        guard let decoded = DocumentFile.decode(data) else { return .failure(.notUTF8) }
        let route = FileRoute.route(
          fileName: url.lastPathComponent, sniff: String(decoded.text.prefix(4096)))
        guard case .doc(let mode) = route else { return .failure(.unsupported) }
        return .success((decoded, mode))
      } catch {
        return .failure(.unreadable)
      }
    }.value
    guard case .success((let decoded, let mode)) = result else {
      if case .failure(let error) = result { return .failure(error) }
      return .failure(.unreadable)
    }
    return .success(
      OpenedDocument(
        id: UUID().uuidString, url: url, text: decoded.text,
        fileName: url.lastPathComponent, mode: mode, hadBOM: decoded.hadBOM,
        newline: decoded.newline))
  }

  func adopt(_ opened: OpenedDocument) {
    cacheID = UUID().uuidString
    url = opened.url
    documentID = opened.id
    hadBOM = opened.hadBOM
    newline = opened.newline
    signature = DocumentFile.signature(of: opened.url)
    addRecent(opened.url)
  }

  /// Keeps an unsaved document in memory when the user opens another file.
  /// Standalone drafts also have a recovery copy.
  @discardableResult
  func stashDraft(_ snapshot: [String: Any]) -> DocumentDraft? {
    guard let text = snapshot["text"] as? String, requiresDraft(snapshot),
      MemoryBudget.allows(bytes: text.utf8.count)
    else { return nil }
    let savedText = snapshot["savedText"] as? String ?? text

    try? cacheCurrentDraft(snapshot)
    let id = documentID ?? cacheID
    documentID = id
    let draft = DocumentDraft(
      id: id,
      fileName: url?.lastPathComponent ?? snapshot["fileName"] as? String,
      text: text,
      savedText: savedText,
      docMode: snapshot["docMode"] as? String ?? "markdown",
      modeLocked: snapshot["modeLocked"] as? Bool ?? false,
      display: snapshot["display"] as? String ?? "source",
      url: url,
      signature: signature,
      hadBOM: hadBOM,
      newline: newline)
    drafts.removeAll { $0.id == id }
    drafts.insert(draft, at: 0)
    return draft
  }

  func requiresDraft(_ snapshot: [String: Any]) -> Bool {
    guard let text = snapshot["text"] as? String else { return false }
    let savedText = snapshot["savedText"] as? String ?? text
    return url == nil ? !text.isEmpty || snapshot["fileName"] is String : text != savedText
  }

  func draft(id: String) -> DocumentDraft? {
    drafts.first { $0.id == id }
  }

  func activateDraft(id: String) -> DocumentDraft? {
    guard let index = drafts.firstIndex(where: { $0.id == id }) else { return nil }
    let draft = drafts.remove(at: index)
    url = draft.url
    documentID = draft.id
    signature = draft.signature
    hadBOM = draft.hadBOM
    newline = draft.newline
    return draft
  }

  func ensureID(_ candidate: String?) -> String {
    if documentID == nil { documentID = candidate ?? UUID().uuidString }
    return documentID!
  }

  func save(
    _ text: String, saveAs: Bool, references: [DocumentAssetReference] = []
  ) async -> DocumentSaveOutcome {
    guard !saveInProgress else { return .failed }
    saveInProgress = true
    defer { saveInProgress = false }
    let target: URL
    let checksExisting: Bool
    if let url, !saveAs {
      target = url
      checksExisting = true
    } else {
      guard let chosen = chooseSaveLocation() else { return .canceled }
      target = chosen
      checksExisting = false
    }
    let source = url == nil ? imageBase.deletingLastPathComponent() : nil
    let expected = signature
    let hadBOM = hadBOM
    let newline = newline
    enum DiskFailure: Error { case missing, externalChanged, failed }
    let written = await Task.detached(priority: .userInitiated) {
      () -> Result<
        (FileSignature, String), DiskFailure
      > in
      if checksExisting {
        guard FileManager.default.fileExists(atPath: target.path) else {
          return .failure(.missing)
        }
        guard let current = DocumentFile.signature(of: target) else {
          return .failure(.missing)
        }
        guard current.matches(expected) else { return .failure(.externalChanged) }
      }
      var created: [URL] = []
      var savedText = text
      do {
        if let source {
          savedText = try DocumentAssets.copy(
            references, text: text, from: source, to: target.deletingLastPathComponent(),
            created: &created)
        }
        let data = DocumentFile.encode(savedText, hadBOM: hadBOM, newline: newline)
        try data.write(to: target, options: .atomic)
      } catch {
        for file in created { try? FileManager.default.removeItem(at: file) }
        return .failure(.failed)
      }
      guard let signature = DocumentFile.signature(of: target) else {
        return .failure(.failed)
      }
      return .success((signature, savedText))
    }.value
    let savedText: String
    switch written {
    case .failure(.missing): return .missing
    case .failure(.externalChanged): return .externalChanged
    case .failure(.failed): return .failed
    case .success(let (signature, text)):
      self.signature = signature
      savedText = text
    }
    if url == nil { removeDraft(id: documentID ?? cacheID) }
    url = target
    if documentID == nil { documentID = cacheID }
    addRecent(target)
    return .saved(
      SavedDocument(
        text: savedText, id: documentID ?? UUID().uuidString, url: target,
        fileName: target.lastPathComponent))
  }

  private func addRecent(_ url: URL) {
    recent = RecentDocuments.adding(url, to: recent)
    defaults.set(recent.map(\.path), forKey: Self.recentKey)
  }

  private func chooseSaveLocation() -> URL? {
    let panel = NSSavePanel()
    let types = FileRoute.documentExtensions.compactMap {
      UTType(filenameExtension: $0)
    }
    if !types.isEmpty { panel.allowedContentTypes = types }
    panel.canCreateDirectories = true
    panel.isExtensionHidden = false
    panel.nameFieldStringValue = url?.lastPathComponent ?? "未命名.md"
    let markdownFolder = DataLocations.root.appending(path: "Markdown")
    if url == nil {
      try? FileManager.default.createDirectory(
        at: markdownFolder, withIntermediateDirectories: true)
    }
    panel.directoryURL =
      url?.deletingLastPathComponent()
      ?? (FileManager.default.fileExists(atPath: markdownFolder.path)
        ? markdownFolder
        : FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
    panel.title = Strings.documentSavePanelTitle
    panel.prompt = Strings.documentSavePanelAction
    return panel.runModal() == .OK ? panel.url : nil
  }
}

func documentTypeLabel(_ extensionName: String) -> String {
  switch extensionName.lowercased() {
  case "md", "markdown": "MD"
  case "mmd", "mermaid": "MMD"
  default: ""
  }
}
