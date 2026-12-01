import AppKit
import SwiftUI

@MainActor enum FloatingClipboardDog {
  private static let width: CGFloat = 62
  // Both cutouts are 236 px wide, with the original card rim 99.5 px below their top.
  private static let rimOffset = width * 99.5 / 236
  private static let lightImage = loadImage(named: "light")
  private static let darkImage = loadImage(named: "dark")

  static func draw(on card: NSRect, scheme: ColorScheme) {
    guard let image = scheme == .dark ? darkImage : lightImage else { return }
    let height = image.size.height * width / image.size.width
    let frame = NSRect(
      x: card.minX + 19, y: card.maxY + rimOffset - height, width: width, height: height)
    image.draw(
      in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
      hints: [.interpolation: NSImageInterpolation.high.rawValue])
  }

  private static func loadImage(named name: String) -> NSImage? {
    let installed = Bundle.main.resourceURL?.appending(path: "DevBar_DevBar.bundle")
    let resources = installed.flatMap(Bundle.init(url:)) ?? Bundle.module
    let url = resources.url(
      forResource: name, withExtension: "png",
      subdirectory: "Assets.xcassets/FloatingClipboardDog.imageset")
    return url.flatMap { NSImage(contentsOf: $0) }
  }
}
