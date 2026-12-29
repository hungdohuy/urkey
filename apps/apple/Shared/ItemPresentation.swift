import ImageIO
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

    var icon: AppIcon {
        switch self {
        case .login: .login
        case .note: .note
        case .ssh: .ssh
        case .unknown: .error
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

/// Decoded item icons, shared by every row (list scrolling must not decode a PNG per frame).
@MainActor
enum IconCache {
    private static let cache: NSCache<NSString, CGImageBox> = {
        let c = NSCache<NSString, CGImageBox>()
        c.countLimit = 256
        return c
    }()

    final class CGImageBox {
        let image: CGImage?
        /// The picture reaches into its corners (a square, not a logo on nothing).
        let fillsCorners: Bool
        init(_ image: CGImage?) {
            self.image = image
            fillsCorners = image.map(IconCache.fillsCorners) ?? false
        }
    }

    static func image(_ base64: String) -> CGImage? { box(base64).image }
    static func fillsCorners(_ base64: String) -> Bool { box(base64).fillsCorners }

    /// Whether three or more corners are painted, looked at a little inside so that slightly rounded squares count.
    nonisolated private static func fillsCorners(_ image: CGImage) -> Bool {
        let n = 16
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return false }
        let near = 1, far = n - 2
        return [(near, near), (far, near), (near, far), (far, far)].filter { pixels[($0.1 * n + $0.0) * 4 + 3] > 200 }.count >= 3
    }

    private static func box(_ base64: String) -> CGImageBox {
        let key = base64 as NSString
        if let hit = cache.object(forKey: key) { return hit }
        var image: CGImage?
        if let data = Data(base64Encoded: base64), let source = CGImageSourceCreateWithData(data as CFData, nil) {
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        let box = CGImageBox(image)
        cache.setObject(box, forKey: key)
        return box
    }
}

/// The tile in front of an item's title: its icon when it has one (ADR 0026), else the coloured type
/// glyph. It scales with Dynamic Type; the glyph is white on the light-mode tints and navy on the
/// dark-mode ones, so it keeps 3:1 or more in both appearances (`ThemeContrastTests`). The tile is
/// hidden from accessibility unless an `identifier` is given (UI tests and the editor preview).
struct TypeTile: View {
    let kind: ItemKind
    let iconPNG: String?
    /// For a login without an icon: its title, whose first letter is drawn instead of the glyph.
    let letterTitle: String?
    let identifier: String?
    let decorative: Bool
    let accessibilityText: String
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 32

    init(kind: ItemKind, size: CGFloat = 32, iconPNG: String? = nil, letterTitle: String? = nil, identifier: String? = nil, decorative: Bool = true, accessibilityText: String = "Site icon") {
        self.kind = kind
        self.iconPNG = iconPNG
        self.letterTitle = letterTitle
        self.identifier = identifier
        self.decorative = decorative
        self.accessibilityText = accessibilityText
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        tile
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .modifier(TileAccessibility(identifier: identifier, hasIcon: icon != nil, decorative: decorative, text: accessibilityText))
    }

    private var icon: CGImage? { iconPNG.flatMap { IconCache.image($0) } }

    @ViewBuilder private var tile: some View {
        if let icon {
            // A square picture fills the tile, so the tile's round corners cut it; a logo keeps a margin.
            let margin = iconPNG.map(IconCache.fillsCorners) == true ? 0 : size * 0.08
            Image(decorative: icon, scale: 1)
                .resizable().interpolation(.high).scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: size * 0.28 - margin, style: .continuous))
                .padding(margin)
                .frame(width: size, height: size)
                .background(Theme.iconBackdrop)
                .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(Theme.iconStroke, lineWidth: 0.5))
        } else if kind == .login, let letterTitle, let letter = LetterIcon.letter(forTitle: letterTitle) {
            Text(letter)
                .font(.system(size: size * 0.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.typeGlyph)
                .frame(width: size, height: size)
                .background(Color.adaptive(ThemeHex.letterTints[LetterIcon.tintIndex(forTitle: letterTitle, count: ThemeHex.letterTints.count)]))
        } else {
            Image(kind.icon)
                .font(.system(size: size * 0.5))
                .foregroundStyle(Theme.typeGlyph)
                .frame(width: size, height: size)
                .background(kind.tint)
        }
    }
}

private struct TileAccessibility: ViewModifier {
    let identifier: String?
    let hasIcon: Bool
    let decorative: Bool
    let text: String

    func body(content: Content) -> some View {
        if !decorative && !hasIcon {
            content.accessibilityLabel(text)
        } else if let identifier, hasIcon {
            content.accessibilityElement().accessibilityLabel(text).accessibilityIdentifier(identifier)
        } else {
            content.accessibilityHidden(true)
        }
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
