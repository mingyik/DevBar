import AppKit
import SwiftUI

@MainActor enum FloatingClipboardDog {
  static func draw(on card: NSRect, scheme: ColorScheme) {
    // The local baseline is the top edge of the card. Only the hanging paw crosses it.
    let origin = NSPoint(x: card.minX + 19, y: card.maxY)
    let scale: CGFloat = 0.9
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
      NSPoint(x: origin.x + x * scale, y: origin.y - y * scale)
    }

    let isDark = scheme == .dark
    let pearl = NSColor(DesignTokens.opaqueBackdrop(.light))
    let white = NSColor(DesignTokens.textPrimary(.dark))
    let ink = NSColor(DesignTokens.textPrimary(.light))
    let silhouette = isDark ? white : NSColor(DesignTokens.opaqueBackdrop(.dark))
    let outline = ink.withAlphaComponent(0.52)
    let edge = isDark ? outline : nil
    let detail = isDark ? outline : pearl.withAlphaComponent(0.88)
    let softDetail = ink.withAlphaComponent(0.10)

    func paint(
      _ path: NSBezierPath, fill: NSColor? = nil, stroke: NSColor? = nil, width: CGFloat = 0.8
    ) {
      if let fill {
        fill.setFill()
        path.fill()
      }
      if let stroke {
        stroke.setStroke()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
      }
    }

    let farEar = NSBezierPath()
    farEar.move(to: point(5, -12))
    farEar.curve(to: point(6, -23), controlPoint1: point(3, -17), controlPoint2: point(4, -23))
    farEar.curve(to: point(13, -16), controlPoint1: point(8, -24), controlPoint2: point(11, -21))
    farEar.close()
    paint(farEar, fill: isDark ? pearl : silhouette, stroke: edge)

    let tail = NSBezierPath()
    tail.move(to: point(43, -12))
    tail.curve(to: point(48, -13), controlPoint1: point(43, -16), controlPoint2: point(48, -16))
    tail.curve(to: point(47, -10), controlPoint1: point(49, -12), controlPoint2: point(48, -11))
    tail.close()
    paint(tail, fill: isDark ? pearl : silhouette, stroke: edge)

    let body = NSBezierPath()
    body.move(to: point(0, -5))
    body.curve(to: point(2, -11), controlPoint1: point(-0.2, -8), controlPoint2: point(0.8, -9))
    body.curve(to: point(14, -17), controlPoint1: point(4, -16), controlPoint2: point(9, -18))
    body.curve(to: point(21, -25), controlPoint1: point(16, -21), controlPoint2: point(19, -25))
    body.curve(to: point(23, -15), controlPoint1: point(24, -25), controlPoint2: point(24, -20))
    body.curve(to: point(42, -15), controlPoint1: point(29, -15), controlPoint2: point(35, -19))
    body.curve(to: point(50, -5), controlPoint1: point(47, -13), controlPoint2: point(49, -9))
    body.curve(to: point(57, -1), controlPoint1: point(52, -5), controlPoint2: point(57, -3.5))
    body.curve(to: point(40, -0.5), controlPoint1: point(57, 2), controlPoint2: point(49, -1.5))
    body.line(to: point(31, -0.5))
    body.curve(to: point(31, 5), controlPoint1: point(30, 2), controlPoint2: point(31, 3.5))
    body.curve(to: point(27, 8), controlPoint1: point(32, 7), controlPoint2: point(30, 9.5))
    body.curve(to: point(23, 0), controlPoint1: point(24.5, 6.5), controlPoint2: point(24.5, 2))
    body.line(to: point(13, 0))
    body.curve(to: point(0, -5), controlPoint1: point(7, 1), controlPoint2: point(-0.5, 0))
    body.close()
    paint(body, fill: silhouette, stroke: edge)

    let innerEar = NSBezierPath()
    innerEar.move(to: point(17, -17))
    innerEar.curve(
      to: point(20.8, -22.5), controlPoint1: point(17, -19), controlPoint2: point(19, -22))
    innerEar.curve(
      to: point(21.3, -15), controlPoint1: point(22.5, -23), controlPoint2: point(22.5, -18))
    innerEar.curve(to: point(17, -17), controlPoint1: point(19, -15), controlPoint2: point(17, -16))
    innerEar.close()
    if isDark {
      paint(innerEar, fill: softDetail)
    } else {
      paint(innerEar, stroke: pearl.withAlphaComponent(0.68), width: 0.65)
    }

    let muzzle = NSBezierPath()
    muzzle.move(to: point(1, -3.5))
    muzzle.curve(to: point(8, -8), controlPoint1: point(1, -7), controlPoint2: point(4.5, -8.5))
    muzzle.curve(to: point(13, -2.5), controlPoint1: point(10, -7.5), controlPoint2: point(13, -5))
    muzzle.curve(to: point(7, -0.4), controlPoint1: point(13, 0), controlPoint2: point(9, -0.4))
    muzzle.curve(to: point(1, -3.5), controlPoint1: point(3.2, 0), controlPoint2: point(1, -1.3))
    muzzle.close()
    if isDark { paint(muzzle, fill: softDetail) }

    let nose = NSBezierPath(
      ovalIn: NSRect(
        x: point(2.5, -5.3).x, y: point(2.5, -5.3).y,
        width: 3.9 * scale, height: 2.5 * scale))
    paint(nose, fill: detail)

    let details = NSBezierPath()
    details.move(to: point(9, -9.5))
    let eyeCurveY: CGFloat = isDark ? -8 : -8.4
    details.curve(
      to: point(13.5, -9.5), controlPoint1: point(10.3, eyeCurveY),
      controlPoint2: point(12.1, eyeCurveY))
    if !isDark {
      details.move(to: point(1.7, -4.5))
      details.curve(
        to: point(10.5, -5.0), controlPoint1: point(2.5, -8), controlPoint2: point(7, -8))
    }
    details.move(to: point(4.5, -4.8))
    details.curve(
      to: point(7.5, -1), controlPoint1: point(4.2, -2.8), controlPoint2: point(5.5, -1.5))
    details.move(to: point(22, -4))
    details.curve(to: point(24.5, 3), controlPoint1: point(23.5, -2.5), controlPoint2: point(24, 0))
    details.move(to: point(37, -4.5))
    details.curve(
      to: point(41, -0.55), controlPoint1: point(38, -2), controlPoint2: point(39.2, -1))
    paint(details, stroke: detail, width: 0.75)
  }
}
