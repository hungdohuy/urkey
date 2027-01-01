import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The design tokens of `docs/ux/design-principles.md` §3.2 as SwiftUI values, with the light and
/// dark variants the web app uses (`apps/web/src/ui/tokens.css`). Palette from the UrKey logo
/// (`docs/ux/brand.md` §3): azure accent in light mode, cyan on navy in dark mode.
/// A colour as its light and dark hex values (0xRRGGBB). The hex values are the single source of
/// the tokens, so `ThemeContrastTests` can recompute every text and icon pair.
struct HexPair: Sendable {
    let light: UInt32
    let dark: UInt32
    init(light: UInt32, dark: UInt32) { self.light = light; self.dark = dark }
}

/// The token values (docs/ux/brand.md §3), as hex pairs.
enum ThemeHex {
    static let surface0 = HexPair(light: 0xF3F6FC, dark: 0x070B22)
    static let surface1 = HexPair(light: 0xFFFFFF, dark: 0x0C1332)
    static let surface2 = HexPair(light: 0xFFFFFF, dark: 0x131B42)
    static let border = HexPair(light: 0xD8DFEE, dark: 0x25305C)
    static let text1 = HexPair(light: 0x0A1130, dark: 0xEEF3FF)
    static let text2 = HexPair(light: 0x434E78, dark: 0xAAB6D8)
    static let text3 = HexPair(light: 0x5C6890, dark: 0x8693BB)
    static let accent = HexPair(light: 0x0A6BC7, dark: 0x2CC5FF)
    static let accentHover = HexPair(light: 0x08569F, dark: 0x62D6FF)
    /// The top of an accent button (the accent is its bottom), the tint behind a chosen row, and the soft track of
    /// bars, sliders and table headers (design-principles.md §3.8).
    static let accentTop = HexPair(light: 0x1676D4, dark: 0x62D6FF)
    static let accentTint = HexPair(light: 0xE2F1FF, dark: 0x10305A)
    static let track = HexPair(light: 0xE9ECF3, dark: 0x1C2650)
    static let accentText = HexPair(light: 0xFFFFFF, dark: 0x03122E)
    static let ok = HexPair(light: 0x12763F, dark: 0x4FD08C)
    static let okBackground = HexPair(light: 0xE3F4EA, dark: 0x0E2D1E)
    static let warn = HexPair(light: 0x8A5700, dark: 0xF2B94B)
    static let warnBackground = HexPair(light: 0xFDF1DA, dark: 0x33270C)
    static let danger = HexPair(light: 0xC1252C, dark: 0xFF8E8A)
    static let dangerBackground = HexPair(light: 0xFDECEC, dark: 0x3A1518)
    // Item-type tints and the glyph drawn on them (white on the light tints, navy on the dark ones:
    // a white glyph on the dark-mode tints is below 3:1, native-ui-refresh.md A1).
    static let typeLogin = HexPair(light: 0x0A6BC7, dark: 0x2CC5FF)
    static let typeNote = HexPair(light: 0x9A5F00, dark: 0xF2B94B)
    static let typeSSH = HexPair(light: 0x6A3CC8, dark: 0xB89BFF)
    static let typeUnknown = HexPair(light: 0x6B7795, dark: 0x8D99BE)
    static let typeGlyph = HexPair(light: 0xFFFFFF, dark: 0x03122E)
    /// The tints of the generated letter tile (ADR 0026), picked by a stable hash of the title. The letter
    /// is drawn in `typeGlyph`, so each pair is contrast-checked like the type tints (`ThemeContrastTests`).
    static let letterTints = [typeLogin, typeNote, typeSSH, ok, typeUnknown]   // no red: it would read as an error
}

enum Theme {
    // Surfaces and text. The surfaces are for content cards and the web mirror, not full-screen
    // fills: the system draws window, sheet and bar backgrounds (native-ui-refresh.md §3.2).
    static let surface0 = Color.adaptive(ThemeHex.surface0)
    static let surface1 = Color.adaptive(ThemeHex.surface1)
    static let surface2 = Color.adaptive(ThemeHex.surface2)
    static let border = Color.adaptive(ThemeHex.border)
    static let text1 = Color.adaptive(ThemeHex.text1)
    static let text2 = Color.adaptive(ThemeHex.text2)
    static let text3 = Color.adaptive(ThemeHex.text3)

    // Accent and state.
    static let accent = Color.adaptive(ThemeHex.accent)
    static let accentHover = Color.adaptive(ThemeHex.accentHover)
    static let accentTop = Color.adaptive(ThemeHex.accentTop)
    static let accentTint = Color.adaptive(ThemeHex.accentTint)
    static let track = Color.adaptive(ThemeHex.track)
    static let accentText = Color.adaptive(ThemeHex.accentText)
    static let ok = Color.adaptive(ThemeHex.ok)
    static let okBackground = Color.adaptive(ThemeHex.okBackground)
    static let warn = Color.adaptive(ThemeHex.warn)
    static let warnBackground = Color.adaptive(ThemeHex.warnBackground)
    static let danger = Color.adaptive(ThemeHex.danger)
    static let dangerBackground = Color.adaptive(ThemeHex.dangerBackground)
    static let typeGlyph = Color.adaptive(ThemeHex.typeGlyph)
    /// Behind an item icon (ADR 0026): white in both appearances, because site icons are drawn for light
    /// backgrounds and many are transparent.
    static let iconBackdrop = Color.white
    static let iconStroke = Color.adaptive(ThemeHex.border)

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
    static let radiusS: CGFloat = 10
    static let radiusM: CGFloat = 14
    static let radiusL: CGFloat = 20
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
    static func adaptive(_ pair: HexPair) -> Color { adaptive(light: pair.light, dark: pair.dark) }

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
/// The size scales with Dynamic Type (relative to the large title).
struct Wordmark: View {
    @ScaledMetric private var size: CGFloat

    init(size: CGFloat = 34) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
    }

    var body: some View {
        Text("\(Text("Ur").foregroundStyle(.primary))\(Text("Key").foregroundStyle(Theme.accent))")
            .font(.system(size: size, weight: .bold, design: .rounded))
            .accessibilityLabel("UrKey")
    }
}

extension View {
    /// The one prominent action of a screen, at most one per view: a floating accent pill.
    func primaryAction() -> some View { buttonStyle(PillButtonStyle(kind: .accent, height: mainHeight, wide: true)) }

    /// The other action under it, as wide.
    func secondaryAction() -> some View { buttonStyle(PillButtonStyle(height: mainHeight, wide: true)) }
}

/// The height of the main buttons of a screen.
#if os(macOS)
let mainHeight: CGFloat = 40
#else
let mainHeight: CGFloat = 50
#endif

/// A message under a form: errors in the danger colour, notices in the warning colour. The kind
/// is also a symbol, so colour is never the only cue (`color.md › Inclusive color`). It stays on
/// the content layer, not glass.
struct Banner: View {
    enum Kind { case error, warning, ok }
    let kind: Kind
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.space2) {
            Image(symbol)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .foregroundStyle(foreground)
        .padding(Theme.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var symbol: AppIcon {
        switch kind {
        case .error: .error
        case .warning: .warning
        case .ok: .success
        }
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
    @ViewBuilder func plainTextEntry(email: Bool = false, url: Bool = false) -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(email ? .emailAddress : url ? .URL : .default)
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
        presentationCompactAdaptation(.sheet).presentationDetents([.large]).presentationDragIndicator(.visible)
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

#if os(macOS)
/// The pre-vault screens on the Mac: a centred column of fixed, comfortable width that never stretches
/// with the window, scrolling when the window is short (macOS HIG: layout, windows). No card behind it.
struct MacColumn<Content: View>: View {
    var width: CGFloat = 400
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content
                .frame(width: width)
                .padding(Theme.space6)
                .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
    }
}
#endif

/// Labelled fields of a dialog. On the Mac a columns form (label beside a bordered field, as in a
/// system dialog); on iOS a plain stack of the fields, unchanged.
struct FieldGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        Form { content }.formStyle(.columns)
        #else
        VStack(alignment: .leading, spacing: Theme.space3) { content }
        #endif
    }
}
