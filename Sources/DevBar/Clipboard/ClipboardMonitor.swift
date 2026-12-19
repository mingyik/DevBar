import AppKit
import Observation
import os

@MainActor @Observable
final class ClipboardMonitor {
  nonisolated private static let logger = Logger(
    subsystem: "local.devbar.app", category: "clipboard-monitor")
  private let reader: any PasteboardReading
  private var timer: Task<Void, Never>?
  private var observedCount: Int?
  private var lastSelfWrite: Int?
  private(set) var access: PasteboardMetadata.Access = .ask
  private(set) var pending = false
  private(set) var waiting = false
  private(set) var busy = false
  @ObservationIgnored private var readGeneration = 0
  var suspended = false {
    didSet {
      if suspended { readGeneration &+= 1 }
    }
  }
  var onMemoryRejected: (() -> Void)?
  var onCapture: ((ClipboardCapture, String?) async -> Void)?

  init(reader: any PasteboardReading = SystemPasteboardReader()) { self.reader = reader }

  func start() {
    guard timer == nil else { return }
    timer = Task { [weak self] in
      while !Task.isCancelled {
        await self?.poll()
        try? await Task.sleep(for: .milliseconds(500))
      }
    }
  }

  func stop() {
    readGeneration &+= 1
    timer?.cancel()
    timer = nil
  }
  func markSelfWrite(_ count: Int) {
    lastSelfWrite = count
    observedCount = count
    pending = false
  }

  func poll(userInitiated: Bool = false) async {
    guard !busy, !suspended else { return }
    let metadata: PasteboardMetadata
    if !userInitiated, let observedCount {
      guard let changed = reader.changedMetadata(since: observedCount, access: access) else {
        return
      }
      metadata = changed
    } else {
      metadata = reader.metadata()
    }
    access = metadata.access
    if access == .deny { pending = false }
    guard userInitiated || metadata.count != observedCount || (pending && access == .allow) else {
      return
    }
    observedCount = metadata.count
    // Read types before asking for access, including for explicit reads.
    guard metadata.count != lastSelfWrite, !metadata.concealed else {
      pending = false
      return
    }
    guard access != .deny else {
      pending = false
      return
    }
    guard access == .allow || userInitiated else {
      pending = true
      return
    }
    guard MemoryBudget.allows(bytes: 0) else {
      onMemoryRejected?()
      return
    }
    busy = true
    waiting = access == .ask
    pending = false
    defer {
      busy = false
      waiting = false
    }
    let generation = readGeneration
    let reader = reader
    let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    let expectedCount = metadata.count
    let explicit = userInitiated
    Self.logger.notice(
      "read scheduled changeCount=\(expectedCount, privacy: .public) explicit=\(explicit, privacy: .public)"
    )
    let capture = await Task.detached(priority: .utility) { () -> ClipboardCapture? in
      Self.logger.notice("worker metadata start changeCount=\(expectedCount, privacy: .public)")
      let before = reader.metadata()
      guard before.permitsRead(count: expectedCount, explicit: explicit) else { return nil }
      Self.logger.notice("worker read start changeCount=\(expectedCount, privacy: .public)")
      let payloads = reader.read()
      let after = reader.metadata()
      Self.logger.notice(
        "worker read end changeCount=\(expectedCount, privacy: .public) currentCount=\(after.count, privacy: .public) types=\(payloads.count, privacy: .public)"
      )
      guard after.permitsRead(count: expectedCount, explicit: explicit) else { return nil }
      return ClipboardCapture(payloads: payloads)
    }.value
    // A pause during a storage move invalidates the read even if monitoring already resumed.
    guard generation == readGeneration, !Task.isCancelled else { return }
    let current = reader.metadata()
    access = current.access
    guard current.permitsRead(count: expectedCount, explicit: explicit),
      expectedCount != lastSelfWrite, let capture
    else { return }
    guard MemoryBudget.allows(bytes: capture.payloads.reduce(0) { $0 + $1.data.count }) else {
      onMemoryRejected?()
      return
    }
    await onCapture?(capture, source)
  }
}

extension PasteboardMetadata {
  fileprivate func permitsRead(count expected: Int, explicit: Bool) -> Bool {
    count == expected && !concealed && (access == .allow || (explicit && access == .ask))
  }
}
