import SwiftUI

/// The owner's illustrations (docs/ux/brand.md §5): a decorative picture for an empty or setup state.
/// One per screen, never next to the brand-mark header. Hidden from VoiceOver; the title and text
/// beside it carry the meaning. The size follows Dynamic Type only mildly and shrinks at the
/// accessibility sizes so the text keeps the room.
struct Illustration: View {
    enum Kind: String {
        case emptyVault = "IllustrationEmptyVault"
        case noResults = "IllustrationNoResults"
        case welcome = "IllustrationWelcome"
        case sync = "IllustrationSync"
        case locked = "IllustrationLocked"
        case generate = "IllustrationGenerate"
        case `import` = "IllustrationImport"
    }

    private let kind: Kind
    private let base: CGFloat
    @ScaledMetric(relativeTo: .body) private var scaled: CGFloat = 168
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ kind: Kind, size: CGFloat = 168) {
        self.kind = kind
        base = size
        _scaled = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        // Mild scaling: at most +20 %, and a fixed small size at the accessibility sizes.
        let side = typeSize.isAccessibilitySize ? 88 : min(scaled, 1.2 * base)
        Image(kind.rawValue)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}
