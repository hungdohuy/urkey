import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import UrkeyAppModel

/// The built-in icon collection (ADR 0026): simple symbols on a brand-palette tint, in the style of the
/// type tiles. Picking one draws it once to a PNG that is stored in the item like any icon
/// (`source = "builtin"`, `id` = the id below). The drawing is always the light-mode colours, so a stored
/// icon does not depend on the appearance it was picked in.
struct BuiltinIcon: Identifiable {
    let id: String
    let symbol: String
    let label: String
    let tint: HexPair

    static let all: [BuiltinIcon] = [
        ("globe", "globe", "Website", ThemeHex.typeLogin),
        ("envelope", "envelope.fill", "Mail", ThemeHex.typeLogin),
        ("creditcard", "creditcard.fill", "Card", ThemeHex.typeNote),
        ("building.columns", "building.columns.fill", "Bank", ThemeHex.typeSSH),
        ("cart", "cart.fill", "Shopping", ThemeHex.warn),
        ("gamecontroller", "gamecontroller.fill", "Games", ThemeHex.typeSSH),
        ("cloud", "cloud.fill", "Cloud", ThemeHex.typeLogin),
        ("server.rack", "server.rack", "Server", ThemeHex.typeUnknown),
        ("terminal", "terminal.fill", "Terminal", ThemeHex.typeUnknown),
        ("wifi", "wifi", "Wi-Fi", ThemeHex.accent),
        ("play.tv", "play.tv.fill", "Streaming", ThemeHex.danger),
        ("music.note", "music.note", "Music", ThemeHex.danger),
        ("heart", "heart.fill", "Health", ThemeHex.danger),
        ("briefcase", "briefcase.fill", "Work", ThemeHex.typeNote),
        ("graduationcap", "graduationcap.fill", "School", ThemeHex.accent),
        ("airplane", "airplane", "Travel", ThemeHex.typeLogin),
        ("house", "house.fill", "Home", ThemeHex.ok),
        ("lock", "lock.fill", "Security", ThemeHex.typeSSH),
        ("person.2", "person.2.fill", "Social", ThemeHex.accent),
        ("photo", "photo.fill", "Photos", ThemeHex.typeNote),
        ("book", "book.fill", "Reading", ThemeHex.ok),
        ("bag", "bag.fill", "Store", ThemeHex.warn),
        ("cross.case", "cross.case.fill", "Medical", ThemeHex.danger),
        ("car", "car.fill", "Car", ThemeHex.typeUnknown),
    ].map { BuiltinIcon(id: $0.0, symbol: $0.1, label: $0.2, tint: $0.3) }

    static func named(_ id: String) -> BuiltinIcon? { all.first { $0.id == id } }
}

/// A built-in icon as a tile. `fixedLight` draws the stored (light-mode) colours.
struct BuiltinIconTile: View {
    let icon: BuiltinIcon
    var size: CGFloat = 44
    var fixedLight = false

    var body: some View {
        Image(systemName: icon.symbol)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(fixedLight ? Color.white : Theme.typeGlyph)
            .frame(width: size, height: size)
            .background(
                fixedLight ? Color(rgb: icon.tint.light) : Color.adaptive(icon.tint),
                in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

/// Draws built-in icons with SwiftUI's `ImageRenderer` (128 px; the normaliser brings it to 64).
struct SymbolIconRenderer: BuiltinIconRendering {
    @MainActor func png(forIcon id: String) -> Data? {
        guard let icon = BuiltinIcon.named(id) else { return nil }
        let renderer = ImageRenderer(content: BuiltinIconTile(icon: icon, size: 128, fixedLight: true).environment(\.colorScheme, .light))
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}
