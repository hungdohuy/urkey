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
        case .login: Color.adaptive(light: 0x0F6E6A, dark: 0x3CBFB6)
        case .note: Color.adaptive(light: 0x9A6200, dark: 0xE6B450)
        case .ssh: Color.adaptive(light: 0x6B3FB8, dark: 0xB195EC)
        case .unknown: Color.adaptive(light: 0x6F7A85, dark: 0x8B959E)
        }
    }
}

/// The coloured tile in front of an item's title.
struct TypeTile: View {
    let kind: ItemKind
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: kind.icon)
            .font(.system(size: size * 0.5))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(kind.tint, in: RoundedRectangle(cornerRadius: size * 0.28))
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
