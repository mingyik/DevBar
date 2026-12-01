import AppKit
import DevBarCore
import SwiftUI

struct DocumentSidebarEntry: Identifiable {
  enum Status {
    case draft, edited, saved

    func color(_ scheme: ColorScheme) -> Color {
      switch self {
      case .draft: DesignTokens.documentStatusDraft(scheme)
      case .edited: DesignTokens.documentStatusEdited(scheme)
      case .saved: DesignTokens.documentStatusSaved(scheme)
      }
    }
  }

  let url: URL?
  let draftID: String?
  let title: String
  let status: Status
  let selected: Bool

  var id: String { url?.standardizedFileURL.path ?? draftID ?? "" }
}

enum DocumentSidebarAction {
  case rename(String)
  case reveal, saveAs, remove, delete
}

struct DocumentSidebarView: View {
  let theme: ThemeManager
  @Bindable var session: DocumentSession
  var width: CGFloat = 240
  let documentDirty: Bool
  var pendingSelectionID: String?
  let onOpen: (DocumentSidebarEntry) -> Void
  let onNew: () -> Void
  let onPick: () -> Void
  let onAction: (DocumentSidebarEntry, DocumentSidebarAction) -> Void

  private var scheme: ColorScheme { theme.effective }

  var body: some View {
    let entries = session.sidebarEntries(dirty: documentDirty)
    VStack(alignment: .leading, spacing: 0) {
      section(Strings.documentRecentSection)
      ScrollView { rows(entries) }
        .padding(.bottom, 12)
      footerActions
    }
    .padding(.horizontal, 10)
    .padding(.top, 12)
    .padding(.bottom, 10)
    .frame(width: width)
    .frame(maxHeight: .infinity, alignment: .top)
    .environment(\.colorScheme, scheme)
  }

  private func rows(_ entries: [DocumentSidebarEntry]) -> some View {
    LazyVStack(alignment: .leading, spacing: 2) {
      ForEach(entries) { entry in
        let isSelected = pendingSelectionID.map { entry.id == $0 } ?? entry.selected
        DocumentSidebarRow(
          entry: entry, selected: isSelected, scheme: scheme,
          onOpen: { onOpen(entry) }, onAction: { onAction(entry, $0) })
      }
    }
  }

  private func section(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 11))
      .foregroundStyle(DesignTokens.textTertiary(scheme))
      .padding(.horizontal, 8)
      .frame(height: 24, alignment: .leading)
  }

  private var footerActions: some View {
    HStack(spacing: 8) {
      Button(action: onNew) {
        Image(systemName: "plus").devbarIconColor(scheme)
          .font(.system(size: 13))
          .frame(width: 24, height: 24)
      }
      .buttonStyle(DevBarToolbarIconButtonStyle(scheme: scheme))
      .help(Strings.documentNew)
      .accessibilityLabel(Strings.documentNew)
      Button(action: onPick) {
        Image(systemName: "folder").devbarIconColor(scheme)
          .font(.system(size: 13))
          .frame(width: 24, height: 24)
      }
      .buttonStyle(DevBarToolbarIconButtonStyle(scheme: scheme))
      .help(Strings.documentChooseFile)
      .accessibilityLabel(Strings.documentChooseFile)
      Spacer(minLength: 8)
      Button {
        session.clearSidebarEntries()
      } label: {
        Image(systemName: "trash").devbarIconColor(scheme)
          .font(.system(size: 13))
          .frame(width: 24, height: 24)
      }
      .buttonStyle(DevBarToolbarIconButtonStyle(scheme: scheme))
      .disabled(session.recentEntries.isEmpty && session.drafts.isEmpty)
      .help(Strings.clipboardClear)
      .accessibilityLabel(Strings.clipboardClear)
    }
    .padding(.horizontal, 4)
  }
}

private struct DocumentSidebarRow: View {
  let entry: DocumentSidebarEntry
  let selected: Bool
  let scheme: ColorScheme
  let onOpen: () -> Void
  let onAction: (DocumentSidebarAction) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hovered = false
  @State private var editing = false
  @State private var name = ""
  @FocusState private var nameFocused: Bool

  var body: some View {
    HStack(spacing: 6) {
      Circle()
        .fill(entry.status.color(scheme))
        .frame(width: 7, height: 7)
        .padding(.horizontal, 4)
        .accessibilityHidden(true)
      if editing {
        TextField(Strings.documentRename, text: $name)
          .textFieldStyle(.plain)
          .font(.system(size: 13))
          .background {
            DocumentRenameFocusBoundary(onExit: finishRename)
              .allowsHitTesting(false)
          }
          .focused($nameFocused)
          .onAppear { nameFocused = true }
          .onChange(of: nameFocused) { _, focused in
            if !focused { finishRename() }
          }
          .onExitCommand(perform: cancelRename)
          .onSubmit(finishRename)
      } else {
        titleLabel
      }
    }
    .padding(.horizontal, 6)
    .frame(height: 32)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      RoundedRectangle(cornerRadius: DesignTokens.radiusSmall, style: .continuous)
        .fill(DesignTokens.panelControl(scheme).opacity(selected ? 1 : hovered ? 0.45 : 0))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
    }
    .onHover { hovered = $0 }
    .contextMenu {
      Button(Strings.documentRename, action: rename)
      if entry.url != nil {
        Button(Strings.documentRevealOriginal) { onAction(.reveal) }
      } else {
        Button(Strings.documentSaveAs) { onAction(.saveAs) }
      }
      Button(Strings.documentRemoveFromList) { onAction(.remove) }
      Divider()
      Button(
        entry.url == nil ? Strings.documentDeleteDraft : Strings.documentTrashFile,
        role: .destructive
      ) { onAction(.delete) }
    }
    .help(entry.url?.path ?? entry.title)
  }

  private var titleLabel: some View {
    Button {
      if NSApp.currentEvent?.clickCount == 2 {
        rename()
      } else {
        onOpen()
      }
    } label: {
      Text(entry.title)
        .font(.system(size: 13))
        .foregroundStyle(DesignTokens.textPrimary(scheme))
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func rename() {
    name = entry.title
    editing = true
  }

  private func cancelRename() {
    editing = false
    nameFocused = false
  }

  private func finishRename() {
    guard editing else { return }
    let proposed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    cancelRename()
    if !proposed.isEmpty, proposed != entry.title { onAction(.rename(proposed)) }
  }
}

/// Blank areas don't take keyboard focus, so an outside click must end editing explicitly.
private struct DocumentRenameFocusBoundary: NSViewRepresentable {
  let onExit: () -> Void

  func makeNSView(context: Context) -> BoundaryView {
    let view = BoundaryView()
    view.onExit = onExit
    return view
  }

  func updateNSView(_ view: BoundaryView, context: Context) {
    view.onExit = onExit
  }

  static func dismantleNSView(_ view: BoundaryView, coordinator: ()) {
    view.stopObserving()
  }

  final class BoundaryView: NSView {
    var onExit: (() -> Void)?
    private var clickMonitor: Any?
    private var focusObserver: NSObjectProtocol?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stopObserving()
      guard let window else { return }
      clickMonitor = NSEvent.addLocalMonitorForEvents(
        matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
      ) { [weak self] event in
        if let self,
          event.window !== self.window
            || !self.bounds.contains(self.convert(event.locationInWindow, from: nil))
        {
          self.onExit?()
        }
        return event
      }
      focusObserver = NotificationCenter.default.addObserver(
        forName: NSWindow.didResignKeyNotification, object: window, queue: nil
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.onExit?() }
      }
    }

    func stopObserving() {
      if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
      clickMonitor = nil
      if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
      focusObserver = nil
    }
  }
}
