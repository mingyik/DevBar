// 自动生成，勿手改。来源：design/tokens.json
import AppKit
import SwiftUI

enum DesignTokens {
  static let radiusSmall: CGFloat = 8
  static let radiusMedium: CGFloat = 14
  static let radiusLarge: CGFloat = 16
  static let radiusInline: CGFloat = 4
  static let strokeHairline: CGFloat = 0.7
  static let strokeStrong: CGFloat = 1
  static let fontBody: CGFloat = 14
  static let fontBodyLarge: CGFloat = 15
  static let fontLineHeight: CGFloat = 1.65

  struct SyntaxStyle: Sendable {
    let weight: Int?
    let italic: Bool
    let tabular: Bool
  }

  static func panelBase(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.68)
    case .dark:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.42)
    @unknown default:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.68)
    }
  }

  static func panelCard(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.38)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.055)
    @unknown default:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.38)
    }
  }

  static func panelControl(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.055)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.085)
    @unknown default:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.055)
    }
  }

  static func panelRaised(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.88)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.14)
    @unknown default:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.88)
    }
  }

  static func panelGlassTint(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.08)
    case .dark:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.08)
    @unknown default:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.08)
    }
  }

  @MainActor
  static func lineBorder(_ scheme: ColorScheme) -> Color {
    let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    switch scheme {
    case .light:
      return increaseContrast
        ? Color(red: 0, green: 0, blue: 0, opacity: 0.24)
        : Color(red: 0, green: 0, blue: 0, opacity: 0.09)
    case .dark:
      return increaseContrast
        ? Color(red: 1, green: 1, blue: 1, opacity: 0.28)
        : Color(red: 1, green: 1, blue: 1, opacity: 0.11)
    @unknown default:
      return increaseContrast
        ? Color(red: 0, green: 0, blue: 0, opacity: 0.24)
        : Color(red: 0, green: 0, blue: 0, opacity: 0.09)
    }
  }

  static func lineDivider(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.12)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.12)
    @unknown default:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.12)
    }
  }

  static func textPrimary(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 0, blue: 0, opacity: 1)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 0, blue: 0, opacity: 1)
    }
  }

  static func selectionBorder(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.6)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.6)
    @unknown default:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.6)
    }
  }

  static func textSecondary(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.75)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.75)
    @unknown default:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.75)
    }
  }

  static func textTertiary(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.6)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.6)
    @unknown default:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.6)
    }
  }

  static func documentStatusDraft(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 98.0 / 255, green: 98.0 / 255, blue: 98.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 170.0 / 255, green: 170.0 / 255, blue: 170.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 98.0 / 255, green: 98.0 / 255, blue: 98.0 / 255, opacity: 1)
    }
  }

  static func documentStatusEdited(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 138.0 / 255, green: 89.0 / 255, blue: 0, opacity: 1)
    case .dark:
      return Color(red: 244.0 / 255, green: 192.0 / 255, blue: 79.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 138.0 / 255, green: 89.0 / 255, blue: 0, opacity: 1)
    }
  }

  static func documentStatusSaved(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 25.0 / 255, green: 113.0 / 255, blue: 60.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 118.0 / 255, green: 214.0 / 255, blue: 155.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 25.0 / 255, green: 113.0 / 255, blue: 60.0 / 255, opacity: 1)
    }
  }

  static func clipboardIndex(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 96.0 / 255, green: 119.0 / 255, blue: 140.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 135.0 / 255, green: 153.0 / 255, blue: 170.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 96.0 / 255, green: 119.0 / 255, blue: 140.0 / 255, opacity: 1)
    }
  }

  static func syntaxKeyword(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return textPrimary(scheme)
    case .dark:
      return textPrimary(scheme)
    @unknown default:
      return textPrimary(scheme)
    }
  }

  static func syntaxKeywordStyle(_ scheme: ColorScheme) -> SyntaxStyle {
    switch scheme {
    case .light:
      return SyntaxStyle(weight: 600, italic: false, tabular: false)
    case .dark:
      return SyntaxStyle(weight: 600, italic: false, tabular: false)
    @unknown default:
      return SyntaxStyle(weight: 600, italic: false, tabular: false)
    }
  }

  static func syntaxString(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return textSecondary(scheme)
    case .dark:
      return textSecondary(scheme)
    @unknown default:
      return textSecondary(scheme)
    }
  }

  static func syntaxStringStyle(_ scheme: ColorScheme) -> SyntaxStyle {
    switch scheme {
    case .light:
      return SyntaxStyle(weight: nil, italic: false, tabular: false)
    case .dark:
      return SyntaxStyle(weight: nil, italic: false, tabular: false)
    @unknown default:
      return SyntaxStyle(weight: nil, italic: false, tabular: false)
    }
  }

  static func syntaxNumber(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return textPrimary(scheme)
    case .dark:
      return textPrimary(scheme)
    @unknown default:
      return textPrimary(scheme)
    }
  }

  static func syntaxNumberStyle(_ scheme: ColorScheme) -> SyntaxStyle {
    switch scheme {
    case .light:
      return SyntaxStyle(weight: nil, italic: false, tabular: true)
    case .dark:
      return SyntaxStyle(weight: nil, italic: false, tabular: true)
    @unknown default:
      return SyntaxStyle(weight: nil, italic: false, tabular: true)
    }
  }

  static func syntaxConstant(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return textPrimary(scheme)
    case .dark:
      return textPrimary(scheme)
    @unknown default:
      return textPrimary(scheme)
    }
  }

  static func syntaxConstantStyle(_ scheme: ColorScheme) -> SyntaxStyle {
    switch scheme {
    case .light:
      return SyntaxStyle(weight: nil, italic: true, tabular: false)
    case .dark:
      return SyntaxStyle(weight: nil, italic: true, tabular: false)
    @unknown default:
      return SyntaxStyle(weight: nil, italic: true, tabular: false)
    }
  }

  static func syntaxComment(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return textTertiary(scheme)
    case .dark:
      return textTertiary(scheme)
    @unknown default:
      return textTertiary(scheme)
    }
  }

  static func syntaxCommentStyle(_ scheme: ColorScheme) -> SyntaxStyle {
    switch scheme {
    case .light:
      return SyntaxStyle(weight: nil, italic: true, tabular: false)
    case .dark:
      return SyntaxStyle(weight: nil, italic: true, tabular: false)
    @unknown default:
      return SyntaxStyle(weight: nil, italic: true, tabular: false)
    }
  }

  static func syntaxPunct(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return textTertiary(scheme)
    case .dark:
      return textTertiary(scheme)
    @unknown default:
      return textTertiary(scheme)
    }
  }

  static func syntaxPunctStyle(_ scheme: ColorScheme) -> SyntaxStyle {
    switch scheme {
    case .light:
      return SyntaxStyle(weight: nil, italic: false, tabular: false)
    case .dark:
      return SyntaxStyle(weight: nil, italic: false, tabular: false)
    @unknown default:
      return SyntaxStyle(weight: nil, italic: false, tabular: false)
    }
  }

  static func selectionFill(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return textPrimary(scheme)
    case .dark:
      return textPrimary(scheme)
    @unknown default:
      return textPrimary(scheme)
    }
  }

  static func selectionFillStyle(_ scheme: ColorScheme) -> SyntaxStyle {
    switch scheme {
    case .light:
      return SyntaxStyle(weight: nil, italic: false, tabular: false)
    case .dark:
      return SyntaxStyle(weight: nil, italic: false, tabular: false)
    @unknown default:
      return SyntaxStyle(weight: nil, italic: false, tabular: false)
    }
  }

  static func selectionText(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 1, green: 1, blue: 1, opacity: 1)
    case .dark:
      return Color(red: 0, green: 0, blue: 0, opacity: 1)
    @unknown default:
      return Color(red: 1, green: 1, blue: 1, opacity: 1)
    }
  }

  static func scrollThumb(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.22)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.22)
    @unknown default:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.22)
    }
  }

  static func panelInset(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.035)
    case .dark:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.18)
    @unknown default:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.035)
    }
  }

  static func qrBackground(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 1, green: 1, blue: 1, opacity: 1)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 1)
    @unknown default:
      return Color(red: 1, green: 1, blue: 1, opacity: 1)
    }
  }

  static func iconPrimary(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 51.0 / 255, green: 51.0 / 255, blue: 51.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 217.0 / 255, green: 217.0 / 255, blue: 217.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 51.0 / 255, green: 51.0 / 255, blue: 51.0 / 255, opacity: 1)
    }
  }

  static func iconDisabled(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 153.0 / 255, green: 153.0 / 255, blue: 153.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 119.0 / 255, green: 119.0 / 255, blue: 119.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 153.0 / 255, green: 153.0 / 255, blue: 153.0 / 255, opacity: 1)
    }
  }

  static func captureToolbarTint(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.72)
    case .dark:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.18)
    @unknown default:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.72)
    }
  }

  static func captureToolbarBorder(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.22)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 0.24)
    @unknown default:
      return Color(red: 0, green: 0, blue: 0, opacity: 0.22)
    }
  }

  static func captureToolbarIcon(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 0, blue: 0, opacity: 1)
    case .dark:
      return Color(red: 1, green: 1, blue: 1, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 0, blue: 0, opacity: 1)
    }
  }

  static func markdownTextBody(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 35.0 / 255, green: 35.0 / 255, blue: 35.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 215.0 / 255, green: 219.0 / 255, blue: 217.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 35.0 / 255, green: 35.0 / 255, blue: 35.0 / 255, opacity: 1)
    }
  }

  static func markdownTextHeading(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 155.0 / 255, blue: 201.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 100.0 / 255, green: 203.0 / 255, blue: 205.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 155.0 / 255, blue: 201.0 / 255, opacity: 1)
    }
  }

  static func markdownTextLink(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 145.0 / 255, blue: 85.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 142.0 / 255, green: 196.0 / 255, blue: 145.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 145.0 / 255, blue: 85.0 / 255, opacity: 1)
    }
  }

  static func markdownTextQuote(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 115.0 / 255, blue: 168.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 231.0 / 255, green: 115.0 / 255, blue: 115.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 115.0 / 255, blue: 168.0 / 255, opacity: 1)
    }
  }

  static func markdownPreviewQuote(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 92.0 / 255, green: 96.0 / 255, blue: 102.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 147.0 / 255, green: 148.0 / 255, blue: 150.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 92.0 / 255, green: 96.0 / 255, blue: 102.0 / 255, opacity: 1)
    }
  }

  static func markdownTextStrong(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 204.0 / 255, green: 128.0 / 255, blue: 56.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 242.0 / 255, green: 162.0 / 255, blue: 107.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 204.0 / 255, green: 128.0 / 255, blue: 56.0 / 255, opacity: 1)
    }
  }

  static func markdownTextEmphasis(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 194.0 / 255, green: 49.0 / 255, blue: 132.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 190.0 / 255, green: 205.0 / 255, blue: 121.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 194.0 / 255, green: 49.0 / 255, blue: 132.0 / 255, opacity: 1)
    }
  }

  static func markdownTextInlineCode(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 145.0 / 255, blue: 85.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 215.0 / 255, green: 219.0 / 255, blue: 217.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 145.0 / 255, blue: 85.0 / 255, opacity: 1)
    }
  }

  static func markdownEditorBody(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 35.0 / 255, green: 35.0 / 255, blue: 35.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 215.0 / 255, green: 219.0 / 255, blue: 217.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 35.0 / 255, green: 35.0 / 255, blue: 35.0 / 255, opacity: 1)
    }
  }

  static func markdownEditorHeading(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 155.0 / 255, blue: 201.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 100.0 / 255, green: 203.0 / 255, blue: 205.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 155.0 / 255, blue: 201.0 / 255, opacity: 1)
    }
  }

  static func markdownEditorLink(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 145.0 / 255, blue: 85.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 142.0 / 255, green: 196.0 / 255, blue: 145.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 145.0 / 255, blue: 85.0 / 255, opacity: 1)
    }
  }

  static func markdownEditorStrong(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 204.0 / 255, green: 128.0 / 255, blue: 56.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 242.0 / 255, green: 162.0 / 255, blue: 107.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 204.0 / 255, green: 128.0 / 255, blue: 56.0 / 255, opacity: 1)
    }
  }

  static func markdownEditorEmphasis(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 194.0 / 255, green: 49.0 / 255, blue: 132.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 190.0 / 255, green: 205.0 / 255, blue: 121.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 194.0 / 255, green: 49.0 / 255, blue: 132.0 / 255, opacity: 1)
    }
  }

  static func markdownEditorInlineCode(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 145.0 / 255, blue: 85.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 215.0 / 255, green: 219.0 / 255, blue: 217.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 145.0 / 255, blue: 85.0 / 255, opacity: 1)
    }
  }

  static func markdownEditorMarker(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 196.0 / 255, green: 56.0 / 255, blue: 54.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 166.0 / 255, green: 169.0 / 255, blue: 168.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 196.0 / 255, green: 56.0 / 255, blue: 54.0 / 255, opacity: 1)
    }
  }

  static func markdownSurfaceCode(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 235.0 / 255, green: 235.0 / 255, blue: 235.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 46.0 / 255, green: 49.0 / 255, blue: 53.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 235.0 / 255, green: 235.0 / 255, blue: 235.0 / 255, opacity: 1)
    }
  }

  static func markdownSurfaceInlineCode(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 223.0 / 255, green: 223.0 / 255, blue: 223.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 54.0 / 255, green: 57.0 / 255, blue: 61.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 223.0 / 255, green: 223.0 / 255, blue: 223.0 / 255, opacity: 1)
    }
  }

  static func markdownSurfaceTableHeader(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 235.0 / 255, green: 235.0 / 255, blue: 235.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 46.0 / 255, green: 49.0 / 255, blue: 53.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 235.0 / 255, green: 235.0 / 255, blue: 235.0 / 255, opacity: 1)
    }
  }

  static func markdownTableLine(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 176.0 / 255, green: 176.0 / 255, blue: 176.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 106.0 / 255, green: 106.0 / 255, blue: 106.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 176.0 / 255, green: 176.0 / 255, blue: 176.0 / 255, opacity: 1)
    }
  }

  static func markdownLine(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 159.0 / 255, green: 162.0 / 255, blue: 159.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 71.0 / 255, green: 76.0 / 255, blue: 83.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 159.0 / 255, green: 162.0 / 255, blue: 159.0 / 255, opacity: 1)
    }
  }

  static func markdownQuoteBorder(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 155.0 / 255, blue: 201.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 231.0 / 255, green: 115.0 / 255, blue: 115.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 155.0 / 255, blue: 201.0 / 255, opacity: 1)
    }
  }

  static func markdownSyntaxKey(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 115.0 / 255, blue: 168.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 140.0 / 255, green: 178.0 / 255, blue: 204.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 115.0 / 255, blue: 168.0 / 255, opacity: 1)
    }
  }

  static func markdownSyntaxKeyword(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 194.0 / 255, green: 49.0 / 255, blue: 132.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 200.0 / 255, green: 163.0 / 255, blue: 200.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 194.0 / 255, green: 49.0 / 255, blue: 132.0 / 255, opacity: 1)
    }
  }

  static func markdownSyntaxString(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 145.0 / 255, blue: 85.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 190.0 / 255, green: 205.0 / 255, blue: 121.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 145.0 / 255, blue: 85.0 / 255, opacity: 1)
    }
  }

  static func markdownSyntaxNumber(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 204.0 / 255, green: 128.0 / 255, blue: 56.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 242.0 / 255, green: 162.0 / 255, blue: 107.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 204.0 / 255, green: 128.0 / 255, blue: 56.0 / 255, opacity: 1)
    }
  }

  static func markdownSyntaxConstant(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 196.0 / 255, green: 56.0 / 255, blue: 54.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 231.0 / 255, green: 115.0 / 255, blue: 115.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 196.0 / 255, green: 56.0 / 255, blue: 54.0 / 255, opacity: 1)
    }
  }

  static func markdownSyntaxComment(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 159.0 / 255, green: 142.0 / 255, blue: 67.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 166.0 / 255, green: 169.0 / 255, blue: 168.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 159.0 / 255, green: 142.0 / 255, blue: 67.0 / 255, opacity: 1)
    }
  }

  static func markdownSyntaxPunct(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 96.0 / 255, green: 97.0 / 255, blue: 94.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 215.0 / 255, green: 219.0 / 255, blue: 217.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 96.0 / 255, green: 97.0 / 255, blue: 94.0 / 255, opacity: 1)
    }
  }

  static func markdownSyntaxFunction(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 155.0 / 255, blue: 201.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 140.0 / 255, green: 205.0 / 255, blue: 198.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 155.0 / 255, blue: 201.0 / 255, opacity: 1)
    }
  }

  static func markdownSyntaxType(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 0, green: 115.0 / 255, blue: 168.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 200.0 / 255, green: 163.0 / 255, blue: 200.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 0, green: 115.0 / 255, blue: 168.0 / 255, opacity: 1)
    }
  }

  static func opaqueBackdrop(_ scheme: ColorScheme) -> Color {
    switch scheme {
    case .light:
      return Color(red: 242.0 / 255, green: 242.0 / 255, blue: 242.0 / 255, opacity: 1)
    case .dark:
      return Color(red: 24.0 / 255, green: 24.0 / 255, blue: 26.0 / 255, opacity: 1)
    @unknown default:
      return Color(red: 242.0 / 255, green: 242.0 / 255, blue: 242.0 / 255, opacity: 1)
    }
  }
}
