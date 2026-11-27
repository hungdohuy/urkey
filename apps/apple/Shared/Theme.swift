import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The design tokens of `docs/ux/design-principles.md` §3.2 as SwiftUI values, with the light and
/// dark variants the web app uses (`apps/web/src/ui/tokens.css`). Palette from the UrKey logo
/// (`docs/ux/brand.md` §3): azure accent in light mode, cyan on navy in dark mode.
enum Theme {
    // Surfaces and text.
    static let surface0 = Color.adaptive(light: 0xF3F6FC, dark: 0x070B22)
    static let surface1 = Color.adaptive(light: 0xFFFFFF, dark: 0x0C1332)
    static let surface2 = Color.adaptive(light: 0xFFFFFF, dark: 0x131B42)
    static let border = Color.adaptive(light: 0xD8DFEE, dark: 0x25305C)
    static let text1 = Color.adaptive(light: 0x0A1130, dark: 0xEEF3FF)
    static let text2 = Color.adaptive(light: 0x434E78, dark: 0xAAB6D8)
    static let text3 = Color.adaptive(light: 0x5C6890, dark: 0x8693BB)

    // Accent and state.
    static let accent = Color.adaptive(light: 0x1756E6, dark: 0x2CC5FF)
    static let accentHover = Color.adaptive(light: 0x1145C4, dark: 0x62D6FF)
    static let accentText = Color.adaptive(light: 0xFFFFFF, dark: 0x03122E)
    static let ok = Color.adaptive(light: 0x12763F, dark: 0x4FD08C)
    static let okBackground = Color.adaptive(light: 0xE3F4EA, dark: 0x0E2D1E)
    static let warn = Color.adaptive(light: 0x8A5700, dark: 0xF2B94B)
    static let warnBackground = Color.adaptive(light: 0xFDF1DA, dark: 0x33270C)
    static let danger = Color.adaptive(light: 0xC1252C, dark: 0xFF8E8A)
    static let dangerBackground = Color.adaptive(light: 0xFDECEC, dark: 0x3A1518)

    // Brand (docs/ux/brand.md §3): the logo's gradient and navy. Decoration only, never text.
    static let brandInk = Color(rgb: 0x070B22)
    static let brandGradient = LinearGradient(
        colors: [Color(rgb: 0x22D3FF), Color(rgb: 0x1A7BFF), Color(rgb: 0x2A3FE0)],
        startPoint: .topLeading, endPoint: .bottomTrailing)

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
    /// A fixed sRGB colour from 0xRRGGBB.
    init(rgb: UInt32) {
        self.init(
            .sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255, opacity: 1)
    }

    /// A colour that follows the system appearance (AppKit and UIKit have different dynamic
    /// colour initialisers; the rest of the app only sees this one).
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let value = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        })
        #endif
    }
}

/// The UrKey mark (shield with keyhole) from the asset catalog, in its navy tile.
struct BrandMark: View {
    var size: CGFloat = 64

    var body: some View {
        Image("BrandMark")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The UrKey wordmark: "Ur" in the primary text colour, "Key" in the accent, like the logo.
/// VoiceOver reads it as one word.
struct Wordmark: View {
    var size: CGFloat = 34

    var body: some View {
        Text("\(Text("Ur").foregroundStyle(Theme.text1))\(Text("Key").foregroundStyle(Theme.accent))")
            .font(.system(size: size, weight: .bold, design: .rounded))
            .accessibilityLabel("UrKey")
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

extension View {
    /// A button that reads as a link: the system link style on macOS, accent-coloured text on iOS
    /// (which has no `.link` button style).
    @ViewBuilder func linkButtonStyle() -> some View {
        #if os(macOS)
        buttonStyle(.link)
        #else
        buttonStyle(.plain).foregroundStyle(Theme.accent)
        #endif
    }
}

extension View {
    /// A fixed width for a dialog on the Mac; on iOS a sheet takes the width it is given.
    @ViewBuilder func dialogWidth(_ width: CGFloat) -> some View {
        #if os(macOS)
        frame(width: width)
        #else
        frame(maxWidth: .infinity)
        #endif
    }

    /// At least 44 pt to hit on iOS (design-principles: touch targets); unchanged on the Mac.
    @ViewBuilder func touchTarget() -> some View {
        #if os(iOS)
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        #else
        self
        #endif
    }

    /// Lowercase, no autocorrection: for emails, user names and addresses.
    @ViewBuilder func plainTextEntry(email: Bool = false) -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(email ? .emailAddress : .default)
        #else
        autocorrectionDisabled()
        #endif
    }
}

extension View {
    /// The keyboard's Go key submits on iOS. On the Mac the default button already does.
    @ViewBuilder func submitsOnReturn(_ action: @escaping () -> Void) -> some View {
        #if os(iOS)
        submitLabel(.go).onSubmit(action)
        #else
        self
        #endif
    }
}

extension View {
    /// A popover on a wide screen becomes a full sheet on iPhone, so its content is not squeezed.
    @ViewBuilder func adaptiveSheet() -> some View {
        #if os(iOS)
        presentationCompactAdaptation(.sheet).presentationDetents([.large])
        #else
        self
        #endif
    }
}

extension View {
    /// A secret typed by hand (master password, Secret Key). On iOS the one-time-code content type
    /// keeps the system from offering a "strong password" or saving the value in another password
    /// manager (ios-app.md §5.2): the password and new-password types are deliberately not used.
    @ViewBuilder func secretEntry() -> some View {
        #if os(iOS)
        textContentType(.oneTimeCode).autocorrectionDisabled().textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}
