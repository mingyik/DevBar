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
  let typeTag: String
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
  let onOpen: (DocumentSidebarEntry) -> Void
  let onPick: () -> Void
  let onAction: (DocumentSidebarEntry, DocumentSidebarAction) -> Void

  private var scheme: ColorScheme { theme.effective }

  var body: some View {
    let entries = session.sidebarEntries(dirty: documentDirty)
    VStack(alignment: .leading, spacing: 0) {
      section(Strings.documentRecentSection)
      rows(entries.filter { $0.status == .saved })
      let unsaved = entries.filter { $0.status != .saved }
      if !unsaved.isEmpty {
        Rectangle()
          .fill(DesignTokens.lineDivider(scheme))
          .frame(height: 0.5)
          .padding(.horizontal, 8)
          .padding(.vertical, 6)
        section(Strings.documentUnsavedSection)
        ScrollView { rows(unsaved) }
      }
      Spacer(minLength: 12)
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
    VStack(alignment: .leading, spacing: 2) {
      ForEach(entries) { entry in
        DocumentSidebarRow(
          entry: entry, scheme: scheme,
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
  let scheme: ColorScheme
  let onOpen: () -> Void
  let onAction: (DocumentSidebarAction) -> Void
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
          .focused($nameFocused)
          .onAppear { nameFocused = true }
          .onChange(of: nameFocused) { _, focused in
            if !focused { editing = false }
          }
          .onExitCommand { editing = false }
          .onSubmit {
            editing = false
            onAction(.rename(name))
          }
      } else {
        titleLabel
      }
      DocumentTypeBadge(label: entry.typeTag, scheme: scheme)
    }
    .padding(.horizontal, 6)
    .frame(height: 32)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      RoundedRectangle(cornerRadius: DesignTokens.radiusSmall, style: .continuous)
        .fill(DesignTokens.panelControl(scheme).opacity(entry.selected ? 1 : hovered ? 0.45 : 0))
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
    let doubleClick = TapGesture(count: 2).onEnded { _ in rename() }
    let singleClick = TapGesture().onEnded { _ in onOpen() }
    return Text(entry.title)
      .font(.system(size: 13))
      .foregroundStyle(DesignTokens.textPrimary(scheme))
      .lineLimit(1)
      .truncationMode(.middle)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .contentShape(Rectangle())
      .gesture(doubleClick.exclusively(before: singleClick))
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { onOpen() }
  }

  private func rename() {
    name = entry.title
    editing = true
  }
}

private struct DocumentTypeBadge: View {
  let label: String
  let scheme: ColorScheme

  var body: some View {
    Text(label)
      .font(.system(size: 9, weight: .medium))
      .foregroundStyle(DesignTokens.textSecondary(scheme))
      .padding(.horizontal, 5)
      .padding(.vertical, 2)
      .background {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .fill(DesignTokens.panelControl(scheme))
      }
      .overlay {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .strokeBorder(DesignTokens.lineBorder(scheme), lineWidth: DesignTokens.strokeHairline)
      }
      .fixedSize()
  }
}
