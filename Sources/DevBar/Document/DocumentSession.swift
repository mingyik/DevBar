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
  private var standaloneDraftOrder: [String] = []
  private var signature: FileSignature?
  private var hadBOM = false
  private var newline = "\n"
  private(set) var saveInProgress = false

  private let draftRoot: URL?
  private let cachesDrafts: Bool
  private(set) var activeDraftName: String?
  private var cacheID = UUID().uuidString

  var imageBase: URL {
    url ?? cacheRoot.appending(path: documentID ?? cacheID).appending(path: "draft.md")
  }

  func importImage(_ bytes: Data) throws -> String {
    guard !saveInProgress else { throw CocoaError(.fileWriteUnknown) }
    return try DocumentAssets.write(bytes, in: imageBase.deletingLastPathComponent())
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
    var seen = Set<URL>()
    var unique: [URL] = []
    for path in paths {
      let url = URL(fileURLWithPath: path).standardizedFileURL
      guard supportedExtensions.contains(url.pathExtension.lowercased()),
        FileManager.default.fileExists(atPath: url.path)
      else { continue }
      if seen.insert(url).inserted { unique.append(url) }
    }
    recent = unique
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
    standaloneDraftOrder = drafts.map(\.id)
  }

  func cacheCurrentDraft(_ snapshot: [String: Any]) throws {
    guard cachesDrafts, url == nil, snapshot["documentId"] as? String == documentID,
      let text = snapshot["text"] as? String
    else { return }
    let name = (snapshot["fileName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    activeDraftName = name
    let id = documentID ?? cacheID
    let folder = cacheRoot.appending(path: id)
    if text.isEmpty && name == nil && !FileManager.default.fileExists(atPath: folder.path) {
      return
    }
    let metadata = DraftMetadata(
      fileName: name, docMode: snapshot["docMode"] as? String ?? "markdown",
      modeLocked: snapshot["modeLocked"] as? Bool ?? false,
      display: snapshot["display"] as? String ?? "preview")
    try storeDraft(text, metadata: metadata, in: folder)
  }

  private func storeDraft(_ text: String, metadata: DraftMetadata, in folder: URL) throws {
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
    standaloneDraftOrder.removeAll { $0 == id }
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
    activeDraftName = nil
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
      display: snapshot["display"] as? String ?? "preview",
      url: url,
      signature: signature,
      hadBOM: hadBOM,
      newline: newline)
    drafts.removeAll { $0.id == id }
    drafts.insert(draft, at: 0)
    if draft.url == nil, !standaloneDraftOrder.contains(id) {
      standaloneDraftOrder.insert(id, at: 0)
    }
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
    activeDraftName = draft.url == nil ? draft.fileName : nil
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
    _ text: String, saveAs: Bool, references: [DocumentAssetReference] = [],
    draft: DocumentDraft? = nil, chooseDestination: (() -> URL?)? = nil
  ) async -> DocumentSaveOutcome {
    guard !saveInProgress else { return .failed }
    saveInProgress = true
    defer { saveInProgress = false }
    let target: URL
    let checksExisting: Bool
    let originalURL = draft == nil ? url : draft?.url
    if let originalURL, !saveAs {
      target = originalURL
      checksExisting = true
    } else {
      let pick =
        chooseDestination ?? { [self] in
          chooseSaveLocation(originalURL: originalURL, name: draft?.fileName ?? activeDraftName)
        }
      guard let chosen = pick() else { return .canceled }
      target = chosen
      checksExisting = false
    }
    let id = draft?.id ?? documentID ?? cacheID
    let source = originalURL?.deletingLastPathComponent() ?? cacheRoot.appending(path: id)
    let expected = draft == nil ? signature : draft?.signature
    let hadBOM = draft?.hadBOM ?? hadBOM
    let newline = draft?.newline ?? newline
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
        if !checksExisting, !references.isEmpty,
          source.resolvingSymlinksInPath().standardizedFileURL.path
            != target.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        {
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
      savedText = text
      if draft == nil {
        self.signature = signature
        url = target
        documentID = id
        activeDraftName = nil
      }
    }
    removeDraft(id: id)
    addRecent(target)
    return .saved(
      SavedDocument(text: savedText, id: id, url: target, fileName: target.lastPathComponent))
  }

  func sidebarEntries(dirty: Bool) -> [DocumentSidebarEntry] {
    let visibleRecents = recentEntries
    var entries: [DocumentSidebarEntry] = []
    var seen = Set<String>()
    let currentID = documentID ?? cacheID
    func add(
      _ url: URL?, _ draftID: String?, _ title: String,
      _ status: DocumentSidebarEntry.Status, selected: Bool
    ) {
      let entry = DocumentSidebarEntry(
        url: url, draftID: draftID, title: title, status: status, selected: selected)
      if seen.insert(entry.id).inserted { entries.append(entry) }
    }
    if let url {
      add(
        url, nil, url.deletingPathExtension().lastPathComponent,
        dirty ? .edited : .saved, selected: true)
    } else if dirty || activeDraftName != nil {
      let name =
        activeDraftName.map { ($0 as NSString).deletingPathExtension } ?? Strings.documentUntitled
      add(nil, currentID, name, .draft, selected: true)
    }
    for draft in drafts {
      add(
        draft.url, draft.id, draft.title, draft.url == nil ? .draft : .edited,
        selected: false)
    }
    for entry in visibleRecents {
      let target = entry.url
      add(
        target, nil, target.deletingPathExtension().lastPathComponent,
        .saved, selected: false)
    }
    // Keep selection and dirty-state changes independent of list order.
    var rows = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    var order = standaloneDraftOrder
    if url == nil, !order.contains(currentID) { order.insert(currentID, at: 0) }
    order.append(contentsOf: visibleRecents.map { $0.url.path })
    let ordered = order.compactMap { rows.removeValue(forKey: $0) }
    return ordered + entries.filter { rows[$0.id] != nil }
  }

  func rename(_ entry: DocumentSidebarEntry, to proposedName: String) throws -> String {
    guard !saveInProgress else { throw CocoaError(.fileWriteUnknown) }
    let name = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name != ".", name != "..",
      name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:").union(.controlCharacters)) == nil
    else { throw CocoaError(.fileWriteInvalidFileName) }
    let oldDraft = entry.draftID.flatMap { draft(id: $0) }
    if let original = entry.url {
      let renamed = original.deletingLastPathComponent()
        .appending(path: name).appendingPathExtension(original.pathExtension)
      if original == renamed { return original.lastPathComponent }
      let current = url == original
      let expected =
        current ? signature : oldDraft?.signature ?? DocumentFile.signature(of: original)
      guard let before = DocumentFile.signature(of: original), before.matches(expected) else {
        throw CocoaError(.fileWriteUnknown)
      }
      guard !FileManager.default.fileExists(atPath: renamed.path) else {
        throw CocoaError(.fileWriteFileExists)
      }
      try FileManager.default.moveItem(at: original, to: renamed)
      if current { url = renamed }
      if let oldDraft {
        replaceDraft(oldDraft, name: renamed.lastPathComponent, url: renamed)
      }
      recent = recent.map { $0 == original ? renamed : $0 }
      defaults.set(recent.map(\.path), forKey: Self.recentKey)
      return renamed.lastPathComponent
    }
    let ext = oldDraft?.fileName.map { ($0 as NSString).pathExtension } ?? "md"
    let fileName = name + "." + (ext.isEmpty ? "md" : ext)
    guard !drafts.contains(where: { $0.id != entry.draftID && $0.fileName == fileName }),
      entry.selected || activeDraftName != fileName
    else { throw CocoaError(.fileWriteFileExists) }
    if entry.selected {
      activeDraftName = fileName
    } else if let oldDraft {
      if cachesDrafts {
        let folder = cacheRoot.appending(path: oldDraft.id)
        let metadata = DraftMetadata(
          fileName: fileName, docMode: oldDraft.docMode,
          modeLocked: oldDraft.modeLocked, display: oldDraft.display)
        try storeDraft(oldDraft.text, metadata: metadata, in: folder)
      }
      replaceDraft(oldDraft, name: fileName, url: nil)
    }
    return fileName
  }

  func removeSidebarEntry(_ entry: DocumentSidebarEntry, trash: Bool) throws {
    guard !saveInProgress else { throw CocoaError(.fileWriteUnknown) }
    let manager = FileManager.default
    if let url = entry.url {
      if trash { try manager.trashItem(at: url, resultingItemURL: nil) }
      removeRecent(url)
    } else if let id = entry.draftID, cachesDrafts {
      let folder = cacheRoot.appending(path: id)
      if manager.fileExists(atPath: folder.path) { try manager.removeItem(at: folder) }
    }
    if let id = entry.draftID {
      drafts.removeAll { $0.id == id }
      standaloneDraftOrder.removeAll { $0 == id }
    }
    if entry.selected { resetCurrentDocument() }
  }

  func resetCurrentDocument() {
    url = nil
    documentID = nil
    cacheID = UUID().uuidString
    activeDraftName = nil
    signature = nil
    hadBOM = false
    newline = "\n"
  }

  private func replaceDraft(_ draft: DocumentDraft, name: String, url: URL?) {
    guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
    drafts[index] = DocumentDraft(
      id: draft.id, fileName: name, text: draft.text,
      savedText: draft.savedText, docMode: draft.docMode, modeLocked: draft.modeLocked,
      display: draft.display, url: url, signature: draft.signature,
      hadBOM: draft.hadBOM, newline: draft.newline)
  }

  private func addRecent(_ url: URL) {
    let updated = RecentDocuments.adding(url, to: recent)
    guard updated != recent else { return }
    recent = updated
    defaults.set(recent.map(\.path), forKey: Self.recentKey)
  }

  private func chooseSaveLocation(originalURL: URL?, name: String?) -> URL? {
    let panel = NSSavePanel()
    let types = FileRoute.documentExtensions.compactMap {
      UTType(filenameExtension: $0)
    }
    if !types.isEmpty { panel.allowedContentTypes = types }
    panel.canCreateDirectories = true
    panel.isExtensionHidden = false
    panel.nameFieldStringValue = originalURL?.lastPathComponent ?? name ?? "未命名.md"
    let markdownFolder = DataLocations.root.appending(path: "Markdown")
    if originalURL == nil {
      try? FileManager.default.createDirectory(
        at: markdownFolder, withIntermediateDirectories: true)
    }
    panel.directoryURL =
      originalURL?.deletingLastPathComponent()
      ?? (FileManager.default.fileExists(atPath: markdownFolder.path)
        ? markdownFolder
        : FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
    panel.title = Strings.documentSavePanelTitle
    panel.prompt = Strings.documentSavePanelAction
    return panel.runModal() == .OK ? panel.url : nil
  }
}
