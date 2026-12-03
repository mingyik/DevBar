import AppKit
import DevBarCore
import SwiftUI

@MainActor
final class UpdateWindowController: NSObject, NSWindowDelegate {
  private let updater: AppUpdater
  private let theme: ThemeManager
  private var window: NSWindow?

  init(updater: AppUpdater, theme: ThemeManager) {
    self.updater = updater
    self.theme = theme
    super.init()
  }

  func present() {
    if let window {
      window.appearance = theme.appearance()
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }
    let content = UpdateDialogView(updater: updater, theme: theme) { [weak self] in
      self?.close()
    }
    let hosting = NSHostingView(rootView: content)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
      styleMask: [.titled, .closable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.title = Strings.updateWindowTitle
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
    window.isReleasedWhenClosed = false
    window.standardWindowButton(.miniaturizeButton)?.isHidden = true
    window.standardWindowButton(.zoomButton)?.isHidden = true
    window.appearance = theme.appearance()
    window.contentView = hosting
    window.delegate = self
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    self.window = window
  }

  func close() {
    updater.cancelActiveWork()
    window?.orderOut(nil)
  }

  func windowWillClose(_ notification: Notification) {
    updater.cancelActiveWork()
  }
}

private struct UpdateDialogView: View {
  @Bindable var updater: AppUpdater
  @Bindable var theme: ThemeManager
  let onClose: () -> Void

  var body: some View {
    let scheme = theme.effective
    VStack(alignment: .leading, spacing: 14) {
      header(scheme)
      detailBody(scheme)
      Spacer(minLength: 0)
      footer(scheme)
    }
    .padding(.horizontal, 20)
    .padding(.top, 28)
    .padding(.bottom, 18)
    .frame(width: 420, height: 320)
    .background(DesignTokens.opaqueBackdrop(scheme))
    .foregroundStyle(DesignTokens.textPrimary(scheme))
    .environment(\.colorScheme, scheme)
  }

  private func header(_ scheme: ColorScheme) -> some View {
    HStack(alignment: .center, spacing: 12) {
      if let icon = NSApp.applicationIconImage {
        Image(nsImage: icon)
          .resizable()
          .frame(width: 44, height: 44)
      }
      VStack(alignment: .leading, spacing: 3) {
        Text(headerTitle)
          .font(.system(size: 15, weight: .semibold))
          .lineLimit(1)
        Text(headerSubtitle)
          .font(.system(size: 12))
          .foregroundStyle(DesignTokens.textSecondary(scheme))
          .lineLimit(1)
      }
      Spacer(minLength: 0)
    }
  }

  private var headerTitle: String {
    switch updater.state {
    case .idle, .checking:
      Strings.updateChecking
    case .upToDate:
      Strings.updateWindowTitle
    case .available(let release), .downloading(let release, _), .verifying(let release),
      .readyToInstall(let release, _), .installing(let release):
      Strings.updateAvailableTitle(release.version.description)
    case .failed(_, let release?):
      Strings.updateAvailableTitle(release.version.description)
    case .failed:
      Strings.updateWindowTitle
    }
  }

  private var headerSubtitle: String {
    switch updater.state {
    case .available(let release), .downloading(let release, _), .verifying(let release),
      .readyToInstall(let release, _), .installing(let release):
      Strings.updateVersionCompare(updater.currentVersion, release.version.description)
    case .failed(_, let release?):
      Strings.updateVersionCompare(updater.currentVersion, release.version.description)
    default:
      Strings.appVersion(updater.currentVersion)
    }
  }

  @ViewBuilder
  private func detailBody(_ scheme: ColorScheme) -> some View {
    switch updater.state {
    case .idle, .checking:
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text(Strings.updateChecking)
          .font(.system(size: 12))
          .foregroundStyle(DesignTokens.textSecondary(scheme))
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

    case .upToDate(let version):
      Text(Strings.updateUpToDate(version))
        .font(.system(size: 13))
        .foregroundStyle(DesignTokens.textSecondary(scheme))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

    case .available(let release):
      releaseNotesBox(release.notes, scheme: scheme)

    case .downloading(let release, let progress):
      VStack(alignment: .leading, spacing: 10) {
        releaseNotesBox(release.notes, scheme: scheme)
        progressRow(
          label: progressLabel(progress),
          fraction: progress,
          scheme: scheme
        )
      }

    case .verifying(let release):
      VStack(alignment: .leading, spacing: 10) {
        releaseNotesBox(release.notes, scheme: scheme)
        progressRow(label: Strings.updateVerifying, fraction: nil, scheme: scheme)
      }

    case .readyToInstall(let release, _):
      VStack(alignment: .leading, spacing: 10) {
        releaseNotesBox(release.notes, scheme: scheme)
        Text(Strings.updateReadyHint)
          .font(.system(size: 12))
          .foregroundStyle(DesignTokens.textSecondary(scheme))
      }

    case .installing(let release):
      VStack(alignment: .leading, spacing: 10) {
        releaseNotesBox(release.notes, scheme: scheme)
        progressRow(label: Strings.updateInstalling, fraction: nil, scheme: scheme)
      }

    case .failed(let message, _):
      Text(message)
        .font(.system(size: 13))
        .foregroundStyle(DesignTokens.textSecondary(scheme))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .multilineTextAlignment(.center)
    }
  }

  private func releaseNotesBox(_ notes: String, scheme: ColorScheme) -> some View {
    let shape = RoundedRectangle(cornerRadius: DesignTokens.radiusSmall, style: .continuous)
    return ScrollView {
      Text(notes.isEmpty ? Strings.updateNoNotes : notes)
        .font(.system(size: 12))
        .foregroundStyle(DesignTokens.textSecondary(scheme))
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .padding(10)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background { shape.fill(DesignTokens.panelCard(scheme)) }
    .overlay {
      shape.strokeBorder(DesignTokens.lineBorder(scheme), lineWidth: DesignTokens.strokeHairline)
    }
  }

  private func progressRow(label: String, fraction: Double?, scheme: ColorScheme) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(label)
          .font(.system(size: 11))
          .foregroundStyle(DesignTokens.textSecondary(scheme))
        Spacer()
        if let fraction {
          Text("\(Int((fraction * 100).rounded()))%")
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(DesignTokens.textSecondary(scheme))
        }
      }
      if let fraction {
        GeometryReader { proxy in
          let track = Capsule()
          ZStack(alignment: .leading) {
            track.fill(DesignTokens.lineDivider(scheme))
            track.fill(DesignTokens.textPrimary(scheme))
              .frame(width: max(4, proxy.size.width * min(1, max(0, fraction))))
          }
        }
        .frame(height: 5)
      } else {
        ProgressView().controlSize(.small)
      }
    }
  }

  private func progressLabel(_ fraction: Double?) -> String {
    guard fraction != nil else { return Strings.updateDownloading }
    return Strings.updateDownloading
  }

  private func footer(_ scheme: ColorScheme) -> some View {
    HStack(spacing: 8) {
      if case .failed = updater.state {
        secondaryButton(Strings.updateOpenReleasePage, scheme: scheme) {
          updater.openReleasePage()
        }
      }
      Spacer(minLength: 0)
      switch updater.state {
      case .idle, .checking:
        secondaryButton(Strings.captureCancel, scheme: scheme) { onClose() }
      case .upToDate:
        primaryButton(Strings.updateCloseButton, scheme: scheme) { onClose() }
      case .available:
        secondaryButton(Strings.updateLaterButton, scheme: scheme) { onClose() }
        primaryButton(Strings.updateDownloadButton, scheme: scheme) {
          updater.downloadUpdate()
        }
      case .downloading, .verifying:
        secondaryButton(Strings.captureCancel, scheme: scheme) {
          updater.cancelActiveWork()
        }
        primaryButton(Strings.updateDownloadButton, scheme: scheme, disabled: true) {}
      case .readyToInstall:
        secondaryButton(Strings.updateLaterButton, scheme: scheme) { onClose() }
        primaryButton(Strings.updateRestartButton, scheme: scheme) {
          updater.installAndRelaunch()
        }
      case .installing:
        primaryButton(Strings.updateRestartButton, scheme: scheme, disabled: true) {}
      case .failed(_, let release):
        secondaryButton(Strings.updateCloseButton, scheme: scheme) { onClose() }
        primaryButton(Strings.updateRetryButton, scheme: scheme) {
          if release != nil {
            updater.downloadUpdate()
          } else {
            updater.checkForUpdates()
          }
        }
      }
    }
  }

  private func secondaryButton(
    _ title: String, scheme: ColorScheme, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12)
        .frame(height: 28)
    }
    .buttonStyle(DevBarSurfaceButtonStyle(scheme: scheme))
  }

  private func primaryButton(
    _ title: String, scheme: ColorScheme, disabled: Bool = false, action: @escaping () -> Void
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: DesignTokens.radiusSmall, style: .continuous)
    return Button(action: action) {
      Text(title)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(DesignTokens.selectionText(scheme))
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background {
          shape.fill(DesignTokens.selectionFill(scheme).opacity(disabled ? 0.35 : 1))
        }
    }
    .buttonStyle(.plain)
    .disabled(disabled)
  }
}
