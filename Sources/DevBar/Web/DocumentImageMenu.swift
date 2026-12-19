import AppKit
import UniformTypeIdentifiers

@MainActor final class DocumentImageMenu: NSObject {
  enum Action: Int {
    case original = 0
    case quarter = 25
    case half = 50
    case threeQuarters = 75
    case custom, replace, locate
  }
  private(set) var choice: Action?

  static func choose(multiple: Bool) -> [URL]? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.png, .jpeg, .gif, .webP, .heic]
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = multiple
    panel.level = .modalPanel
    return panel.runModal() == .OK ? panel.urls : nil
  }

  func append(to menu: NSMenu) {
    menu.addItem(.separator())
    let width = NSMenu(title: Strings.documentImageWidth)
    menu.addItem(withTitle: Strings.documentImageWidth, action: nil, keyEquivalent: "").submenu =
      width
    add(.original, Strings.documentImageOriginal, to: width)
    for action in [Action.quarter, .half, .threeQuarters] {
      add(action, "\(action.rawValue)%", to: width)
    }
    add(.custom, Strings.documentImageCustom, to: width)
    add(.replace, Strings.documentImageReplace, to: menu)
    add(.locate, Strings.documentImageLocate, to: menu)
  }

  private func add(_ action: Action, _ title: String, to menu: NSMenu) {
    let item = menu.addItem(withTitle: title, action: #selector(selectItem(_:)), keyEquivalent: "")
    item.tag = action.rawValue
    item.target = self
  }

  @objc private func selectItem(_ item: NSMenuItem) {
    choice = Action(rawValue: item.tag)
  }

  private func customWidth() -> Int? {
    let alert = NSAlert()
    alert.messageText = Strings.documentImagePixels
    alert.addButton(withTitle: Strings.documentImageApply)
    alert.addButton(withTitle: Strings.documentCancel)
    let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
    alert.accessoryView = input
    alert.window.initialFirstResponder = input
    alert.window.level = .modalPanel
    while alert.runModal() == .alertFirstButtonReturn {
      if let value = Int(input.stringValue), (1...99999).contains(value) { return value }
      input.selectText(nil)
      NSSound.beep()
    }
    return nil
  }

  func result(importFile: (Data) -> String?) -> String {
    guard let choice else { return "{}" }
    switch choice {
    case .locate: return #"{"action":"locate"}"#
    case .original: return #"{"action":"width","width":0}"#
    case .quarter, .half, .threeQuarters:
      return #"{"action":"width","percent":\#(choice.rawValue)}"#
    case .custom:
      guard let width = customWidth() else { return "{}" }
      return #"{"action":"width","width":\#(width)}"#
    case .replace:
      guard let file = Self.choose(multiple: false)?.first else { return "{}" }
      guard let bytes = try? DocumentAssets.read(file), let path = importFile(bytes)
      else { return #"{"action":"error"}"# }
      return BridgeJSON.object(["action": .string("replace"), "path": .string(path)]).canonical()
    }
  }
}
