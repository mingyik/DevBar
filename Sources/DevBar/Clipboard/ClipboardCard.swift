import AppKit
import SwiftUI

@MainActor final class ClipboardCard {
  /// 每次展示后的停留时间；切换条目会重新计时。
  private static let visibleDuration = Duration.milliseconds(2000)
  let panel = NSPanel(
    contentRect: DragCardImage.floatingFrame, styleMask: [.borderless, .nonactivatingPanel],
    backing: .buffered,
    defer: false)
  let temporaryKeys = ClipboardTemporaryKeys()
  var onMove: ((Bool) -> Void)?
  var onDismiss: (() -> Void)?
  var onConfirm: (() -> Void)?
  private let theme: ThemeManager
  private var pointer: NSPoint?
  private var caret: NSRect?
  private var needsPointerPosition = false
  private let chromeView = NSImageView(frame: DragCardImage.floatingFrame)
  private let contentImageView = NSImageView(frame: DragCardImage.floatingFrame)
  private var chromeAppearance: (scheme: ColorScheme, increaseContrast: Bool)?
  private var locationTask: Task<Void, Never>?
  private var locationGeneration = 0
  private var locationTarget: pid_t?
  private var clickMonitor: Any?
  private let focusedProcess: () -> pid_t?
  private let caretBounds: (pid_t) async -> CGRect?
  private let mouseLocation: () -> NSPoint
  private let dismissalSleep: @MainActor (Duration) async throws -> Void
  private var dismissal: Task<Void, Never>?
  private var boundaryFeedback: Task<Void, Never>?
  private(set) var isAuthorizationNoticeVisible = false
  private(set) var lastShowMilliseconds = 0.0
  init(
    theme: ThemeManager,
    focusedProcess: @escaping () -> pid_t? = {
      NSWorkspace.shared.frontmostApplication?.processIdentifier
    },
    caretBounds: @escaping (pid_t) async -> CGRect? = { target in
      await Task.detached(priority: .userInitiated) {
        ClipboardCaretLocator.bounds(for: target)
      }.value
    },
    mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation },
    dismissalSleep: @escaping @MainActor (Duration) async throws -> Void = {
      try await Task.sleep(for: $0)
    }
  ) {
    self.theme = theme
    self.focusedProcess = focusedProcess
    self.caretBounds = caretBounds
    self.mouseLocation = mouseLocation
    self.dismissalSleep = dismissalSleep
    panel.level = .popUpMenu
    panel.hidesOnDeactivate = false
    panel.ignoresMouseEvents = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    installSurface()
    temporaryKeys.onKey = { [weak self] key in
      if key == 36 || key == 76 {
        self?.dismiss(notifying: false)
        self?.onConfirm?()
        self?.onDismiss?()
      } else if key == 53 {
        self?.dismiss()
      } else {
        self?.onMove?(key == 123 || key == 126)
      }
    }
  }
  static func frame(
    pointer: NSPoint, size: NSSize, visible: NSRect, headroom: CGFloat = 0
  ) -> NSRect {
    let gap: CGFloat = 26
    let x = min(max(pointer.x - size.width / 2, visible.minX), visible.maxX - size.width)
    let above = pointer.y + gap
    let below = pointer.y - gap - size.height + headroom
    let rawY = above + size.height <= visible.maxY ? above : below
    let y = min(max(rawY, visible.minY), visible.maxY - size.height)
    return NSRect(x: x, y: y, width: size.width, height: size.height)
  }
  static func caretFrame(
    caret: NSRect, size: NSSize, visible: NSRect, headroom: CGFloat = 0
  ) -> NSRect {
    let gap: CGFloat = 32
    let x = min(max(caret.midX - size.width / 2, visible.minX), visible.maxX - size.width)
    let above = caret.maxY + gap
    let below = caret.minY - gap - size.height + headroom
    let y = above + size.height <= visible.maxY ? above : below
    return NSRect(
      x: x, y: min(max(y, visible.minY), visible.maxY - size.height),
      width: size.width, height: size.height)
  }
  static func fallbackFrame(
    pointer: NSPoint, size: NSSize, visible: NSRect, headroom: CGFloat = 0
  ) -> NSRect {
    guard visible.contains(pointer) else {
      return centeredFrame(
        center: NSPoint(x: visible.midX, y: visible.midY + headroom / 2), size: size,
        visible: visible)
    }
    return frame(pointer: pointer, size: size, visible: visible, headroom: headroom)
  }
  func show(index: Int, count: Int, content: ClipCardContent, boundary: Bool, target: pid_t? = nil)
  {
    show(
      index: index, count: count, title: content.title,
      subtitle: content.floatingSubtitle ?? content.subtitle,
      thumbnail: content.icon, swatch: content.swatch, fileCount: content.stack,
      boundary: boundary, multilineContent: content.multiline,
      tag: content.tag, target: target, isImageThumbnail: content.isImageThumbnail)
  }
  func show(
    index: Int, count: Int, title: String, subtitle: String, thumbnail: NSImage?, swatch: NSColor?,
    fileCount: Int, boundary: Bool, multilineContent: Bool = false,
    tag: String? = nil, target: pid_t? = nil, isImageThumbnail: Bool = false
  ) {
    let started = ContinuousClock.now
    dismissal?.cancel()
    boundaryFeedback?.cancel()
    let first = !panel.isVisible || isAuthorizationNoticeVisible
    isAuthorizationNoticeVisible = false
    if first {
      pointer = mouseLocation()
      caret = nil
      positionCard()
    }
    renderContent(
      title: title, subtitle: subtitle, fileCount: fileCount, thumbnail: thumbnail, swatch: swatch,
      multilineContent: multilineContent, tag: tag, isImageThumbnail: isImageThumbnail)
    if first && !temporaryKeys.register() {
      dismiss()
      return
    }
    restoreOpacity()
    if first {
      panel.orderFrontRegardless()
      trackLocation(target: target)
    }
    let elapsed = started.duration(to: .now).components
    lastShowMilliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
    if boundary { flashBoundary() }
    scheduleDismissal(after: Self.visibleDuration)
  }

  private func positionCard() {
    needsPointerPosition = false
    let size = panel.frame.size
    let headroom = DragCardImage.floatingHeadroom
    let anchor = pointer ?? mouseLocation()
    let targetFrame: NSRect
    if let caret,
      let screen = NSScreen.screens.first(where: {
        $0.frame.contains(NSPoint(x: caret.midX, y: caret.midY))
      })
    {
      targetFrame = Self.caretFrame(
        caret: caret, size: size, visible: screen.visibleFrame, headroom: headroom)
    } else if let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) {
      targetFrame = Self.frame(
        pointer: anchor, size: size, visible: screen.visibleFrame, headroom: headroom)
    } else if let screen = NSScreen.main ?? NSScreen.screens.first {
      targetFrame = Self.fallbackFrame(
        pointer: anchor, size: size, visible: screen.visibleFrame, headroom: headroom)
    } else {
      return
    }
    if panel.frame.origin != targetFrame.origin { panel.setFrameOrigin(targetFrame.origin) }
  }

  private func trackLocation(target: pid_t?) {
    locationTask?.cancel()
    locationGeneration += 1
    locationTarget = target
    guard let target, target != ProcessInfo.processInfo.processIdentifier else { return }
    if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
    clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) {
      [weak self] _ in
      Task { @MainActor in
        guard let self, self.panel.isVisible, !self.isAuthorizationNoticeVisible else { return }
        self.pointer = NSEvent.mouseLocation
        self.needsPointerPosition = true
      }
    }
    locationTask = Task { [weak self] in
      while !Task.isCancelled {
        guard let self, self.panel.isVisible, !self.isAuthorizationNoticeVisible else { return }
        await self.refreshLocation()
        do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
      }
    }
  }

  func refreshLocation() async {
    guard panel.isVisible, !isAuthorizationNoticeVisible,
      let target = locationTarget
    else { return }
    guard focusedProcess() == target else {
      dismiss()
      return
    }
    let generation = locationGeneration
    let bounds = await caretBounds(target)
    guard !Task.isCancelled, locationGeneration == generation,
      panel.isVisible, !isAuthorizationNoticeVisible, focusedProcess() == target
    else { return }
    if let bounds, let primary = NSScreen.screens.first {
      let converted = NSRect(
        x: bounds.minX, y: primary.frame.maxY - bounds.maxY,
        width: bounds.width, height: bounds.height)
      guard
        NSScreen.screens.contains(where: {
          $0.frame.contains(NSPoint(x: converted.midX, y: converted.midY))
        })
      else {
        if caret != nil || needsPointerPosition {
          caret = nil
          positionCard()
        }
        return
      }
      guard caret != converted else { return }
      caret = converted
      positionCard()
    } else if caret != nil || needsPointerPosition {
      caret = nil
      positionCard()
    }
  }

  func showAuthorizationNotice(title: String, subtitle: String) {
    dismissal?.cancel()
    boundaryFeedback?.cancel()
    temporaryKeys.unregister()
    isAuthorizationNoticeVisible = true
    if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
    clickMonitor = nil
    locationTask?.cancel()
    locationGeneration += 1
    renderContent(title: title, subtitle: subtitle)
    let oldFrame = panel.frame
    let screen = NSScreen.screens.first(where: { $0.frame.intersects(oldFrame) }) ?? NSScreen.main
    if let visible = screen?.visibleFrame, !visible.contains(oldFrame) {
      let frame = Self.centeredFrame(
        center: NSPoint(x: oldFrame.midX, y: oldFrame.midY), size: oldFrame.size, visible: visible)
      panel.setFrameOrigin(frame.origin)
    }
    restoreOpacity()
    panel.orderFrontRegardless()
    scheduleDismissal(after: .milliseconds(2300))
  }

  private func scheduleDismissal(after delay: Duration) {
    dismissal = Task { [weak self, dismissalSleep] in
      do { try await dismissalSleep(delay) } catch { return }
      guard !Task.isCancelled, let self else { return }
      NSAnimationContext.runAnimationGroup(
        { context in
          context.duration = 0.2
          self.panel.animator().alphaValue = 0
        }, completionHandler: nil)
      do { try await dismissalSleep(.milliseconds(200)) } catch { return }
      guard !Task.isCancelled else { return }
      self.dismiss()
    }
  }

  func dismiss() {
    dismiss(notifying: true)
  }

  private func dismiss(notifying: Bool) {
    dismissal?.cancel()
    boundaryFeedback?.cancel()
    temporaryKeys.unregister()
    panel.orderOut(nil)
    pointer = nil
    caret = nil
    needsPointerPosition = false
    locationGeneration += 1
    locationTask?.cancel()
    locationTask = nil
    locationTarget = nil
    if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
    clickMonitor = nil
    isAuthorizationNoticeVisible = false
    if notifying { onDismiss?() }
  }

  private func installSurface() {
    let frame = DragCardImage.floatingFrame
    let glass = NSVisualEffectView(frame: DragCardImage.floatingBounds)
    glass.material = .popover
    glass.blendingMode = .behindWindow
    glass.state = .active
    glass.wantsLayer = true
    glass.layer?.cornerRadius = DragCardImage.floatingCornerRadius
    glass.layer?.masksToBounds = true

    let container = NSView(frame: frame)
    container.addSubview(glass)
    container.addSubview(chromeView)
    container.addSubview(contentImageView)
    panel.contentView = container
  }

  private func renderContent(
    title: String, subtitle: String, fileCount: Int = 0, thumbnail: NSImage? = nil,
    swatch: NSColor? = nil, multilineContent: Bool = false, tag: String? = nil,
    isImageThumbnail: Bool = false
  ) {
    let scheme = theme.effective
    let increaseContrast = theme.increaseContrast
    if chromeAppearance?.scheme != scheme || chromeAppearance?.increaseContrast != increaseContrast
    {
      panel.appearance = theme.appearance()
      chromeView.image = DragCardImage.floatingChrome(scheme: scheme)
      chromeAppearance = (scheme, increaseContrast)
    }
    contentImageView.image = DragCardImage.floatingContent(
      title: title, subtitle: subtitle, fileCount: fileCount, thumbnail: thumbnail, swatch: swatch,
      scheme: scheme, multilineContent: multilineContent, tag: tag,
      isImageThumbnail: isImageThumbnail)
  }

  private static func centeredFrame(center: NSPoint, size: NSSize, visible: NSRect) -> NSRect {
    let x = min(max(center.x - size.width / 2, visible.minX), visible.maxX - size.width)
    let y = min(max(center.y - size.height / 2, visible.minY), visible.maxY - size.height)
    return NSRect(x: x, y: y, width: size.width, height: size.height)
  }
  private func restoreOpacity() {
    // Replace any in-flight AppKit fade on the same animator before showing the new content.
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0
      panel.animator().alphaValue = 1
    }
  }

  private func flashBoundary() {
    boundaryFeedback = Task { [weak self] in
      guard !Task.isCancelled, let self else { return }
      self.panel.alphaValue = 0.82
      try? await Task.sleep(for: .milliseconds(120))
      guard !Task.isCancelled else { return }
      self.panel.alphaValue = 1
    }
  }
}
