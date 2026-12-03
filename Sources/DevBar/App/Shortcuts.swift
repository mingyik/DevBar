import AppKit
import KeyboardShortcuts
import os

@MainActor
extension KeyboardShortcuts.Name {
  static let pageClipboard = Self("page.clipboard")
  static let pageJSON = Self("page.json")
  static let pageQR = Self("page.qr")
  static let pageDoc = Self("page.doc")
  static let togglePanel = Self(
    "togglePanel", default: .init(.d, modifiers: [.command, .shift]))
  static let cycleOlder = Self("cycleOlder", default: .init(.v, modifiers: [.command, .shift]))
  static let captureRegion = Self(
    "captureRegion", default: .init(.a, modifiers: [.command, .shift]))
  static let captureScroll = Self(
    "captureScroll", default: .init(.l, modifiers: [.command, .shift]))
  static let captureExit = Self("captureExit")
}

@MainActor
enum ShortcutActions {
  private static let logger = Logger(subsystem: "local.devbar.app", category: "shortcut")

  static func register(panel: PanelController, status: StatusItemController) {
    panel.panel.globalCycleOwnsShiftD = {
      KeyboardShortcuts.getShortcut(for: .togglePanel)
        == KeyboardShortcuts.Shortcut(.d, modifiers: [.command, .shift])
    }
    for (name, old) in [
      (
        KeyboardShortcuts.Name.captureRegion,
        KeyboardShortcuts.Shortcut(.four, modifiers: [.option, .command])
      ),
      (
        KeyboardShortcuts.Name.captureScroll,
        KeyboardShortcuts.Shortcut(.five, modifiers: [.option, .command])
      ),
    ] {
      if KeyboardShortcuts.getShortcut(for: name) == old { KeyboardShortcuts.reset(name) }
    }
    ClipboardShortcutMigration.apply()
    KeyboardShortcuts.reset(KeyboardShortcuts.Name("page.encode"))
    for page in PanelModel.Page.contentPages {
      KeyboardShortcuts.onKeyUp(for: page.shortcutName) {
        Task { @MainActor in panel.open(page: page, anchor: status.anchor) }
      }
    }
    let retired = [
      KeyboardShortcuts.Shortcut(.space, modifiers: [.option, .command]),
      KeyboardShortcuts.Shortcut(.d, modifiers: [.control, .option]),
      KeyboardShortcuts.Shortcut(.w, modifiers: [.command]),
      KeyboardShortcuts.Shortcut(.r, modifiers: [.command]),
    ]
    if let current = KeyboardShortcuts.getShortcut(for: .togglePanel), retired.contains(current) {
      KeyboardShortcuts.reset(.togglePanel)
      logger.notice("shortcut=togglePanel reset retired default")
    }
    KeyboardShortcuts.onKeyUp(for: .togglePanel) {
      Task { @MainActor in
        log("togglePanel")
        if panel.panel.isVisible {
          panel.model.cyclePage()
        } else {
          panel.openFromMenuBar(anchor: status.anchor)
        }
      }
    }
    KeyboardShortcuts.onKeyDown(for: .cycleOlder) {
      Task { @MainActor in
        log("cycleOlder")
        handleCycleOlder(panel: panel)
      }
    }
    KeyboardShortcuts.onKeyUp(for: .captureRegion) {
      Task { @MainActor in
        log("captureRegion")
        panel.capture.start(scrolling: false)
      }
    }
    KeyboardShortcuts.onKeyUp(for: .captureScroll) {
      Task { @MainActor in
        log("captureScroll")
        panel.capture.start(scrolling: true)
      }
    }
  }

  static func handleCycleOlder(panel: PanelController, board: NSPasteboard = .general) {
    if panel.panel.isVisible {
      guard panel.model.page == .clipboard else { return }
      panel.dismiss()
    }
    panel.clipboard.cycle(older: true, board: board)
  }

  private static func log(_ name: String) {
    logger.notice("shortcut=\(name, privacy: .public)")
  }
}
