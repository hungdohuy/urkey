import SwiftUI
import UrkeyKit

/// How an item type looks (design-principles §3.3): a name, an icon and a tint.
enum ItemKind {
    case login, note, ssh, unknown

    init(_ type: String) {
        switch type {
        case "login": self = .login
        case "note": self = .note
        case "ssh_key": self = .ssh
        default: self = .unknown
        }
    }

    var name: String {
        switch self {
        case .login: "Login"
        case .note: "Secure Note"
        case .ssh: "SSH Key"
        case .unknown: "Item"
        }
    }

    var icon: String {
        switch self {
        case .login: "person.crop.circle.fill"
        case .note: "note.text"
        case .ssh: "terminal.fill"
        case .unknown: "questionmark.square.fill"
        }
    }

    var tint: Color {
        switch self {
        case .login: Color.adaptive(ThemeHex.typeLogin)
        case .note: Color.adaptive(ThemeHex.typeNote)
        case .ssh: Color.adaptive(ThemeHex.typeSSH)
        case .unknown: Color.adaptive(ThemeHex.typeUnknown)
        }
    }
}

/// The coloured tile in front of an item's title. It scales with Dynamic Type; the glyph is white on
/// the light-mode tints and navy on the dark-mode ones, so it keeps 3:1 or more in both appearances
/// (`ThemeContrastTests`).
struct TypeTile: View {
    let kind: ItemKind
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 32

    init(kind: ItemKind, size: CGFloat = 32) {
        self.kind = kind
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Image(systemName: kind.icon)
            .font(.system(size: size * 0.5))
            .foregroundStyle(Theme.typeGlyph)
            .frame(width: size, height: size)
            .background(kind.tint, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension Double {
    /// Entropy in bits, for the generator's strength line.
    var bitsText: String { "\(Int(self.rounded())) bits" }
}

extension String {
    /// A one-time code grouped for reading: `123 456`.
    var groupedCode: String {
        guard count == 6 else { return self }
        return "\(prefix(3)) \(suffix(3))"
    }
}
