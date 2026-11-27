import AppKit
import SwiftUI

/// The design tokens of `docs/ux/design-principles.md` §3.2 as SwiftUI values, with the light and
/// dark variants the web app uses (`apps/web/src/ui/tokens.css`). One accent colour, calm neutral
/// surfaces. Original design: no third-party product assets, names or copy (R-UX-4).
enum Theme {
    // Surfaces and text.
    static let surface0 = Color.adaptive(light: 0xF6F7F8, dark: 0x0F1215)
    static let surface1 = Color.adaptive(light: 0xFFFFFF, dark: 0x161A1E)
    static let surface2 = Color.adaptive(light: 0xFFFFFF, dark: 0x1D2227)
    static let border = Color.adaptive(light: 0xDDE1E5, dark: 0x2B3238)
    static let text1 = Color.adaptive(light: 0x15191D, dark: 0xEEF1F3)
    static let text2 = Color.adaptive(light: 0x4B5560, dark: 0xB3BCC4)
    static let text3 = Color.adaptive(light: 0x646E79, dark: 0x8B959E)

    // Accent and state.
    static let accent = Color.adaptive(light: 0x0F6E6A, dark: 0x3CBFB6)
    static let accentText = Color.adaptive(light: 0xFFFFFF, dark: 0x06201E)
    static let ok = Color.adaptive(light: 0x1D7A3E, dark: 0x5CC98A)
    static let okBackground = Color.adaptive(light: 0xE5F4EA, dark: 0x12301F)
    static let warn = Color.adaptive(light: 0x8A5A00, dark: 0xE6B450)
    static let warnBackground = Color.adaptive(light: 0xFDF1DC, dark: 0x33270F)
    static let danger = Color.adaptive(light: 0xB42318, dark: 0xF2877D)
    static let dangerBackground = Color.adaptive(light: 0xFDECEA, dark: 0x3A1714)

    // Spacing (4 pt scale) and radii.
    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space6: CGFloat = 24
    static let space8: CGFloat = 32
    static let radiusS: CGFloat = 6
    static let radiusM: CGFloat = 10
    static let radiusL: CGFloat = 14
}

extension Color {
    /// A colour that follows the system appearance.
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(rgb: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

/// The primary action of a screen: filled with the accent colour.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, Theme.space4)
            .padding(.vertical, Theme.space2)
            .frame(maxWidth: .infinity)
            .background(Theme.accent.opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4), in: RoundedRectangle(cornerRadius: Theme.radiusM))
    }
}

/// A message under a form: errors in the danger colour, notices in the warning colour.
struct Banner: View {
    enum Kind { case error, warning, ok }
    let kind: Kind
    let text: String

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(foreground)
            .padding(Theme.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: Theme.radiusS))
            .accessibilityElement(children: .combine)
    }

    private var foreground: Color {
        switch kind {
        case .error: Theme.danger
        case .warning: Theme.warn
        case .ok: Theme.ok
        }
    }

    private var background: Color {
        switch kind {
        case .error: Theme.dangerBackground
        case .warning: Theme.warnBackground
        case .ok: Theme.okBackground
        }
    }
}
