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
        // From the owner's "missing" sheet (2026-11-28).
        case create = "IllustrationCreate"
        case recovery = "IllustrationRecovery"
        case sshPrompt = "IllustrationSSHPrompt"
        // Full-screen pictures from the 2026-11-28 catalog.
        case offline = "IllustrationOffline"
        case deviceRemoved = "IllustrationDeviceRemoved"
        case update = "IllustrationUpdate"
        case kit = "IllustrationKit"
        case allClear = "IllustrationAllClear"
        case conflict = "IllustrationConflict"
        case wait = "IllustrationWait"
        case searchStart = "IllustrationSearchStart"
        case autofillEmpty = "IllustrationAutofillEmpty"
        case selectItem = "IllustrationSelectItem"
        // Spot pictures (default 72 pt).
        case noEvents = "IllustrationNoEvents"
        case noSSHKeys = "IllustrationNoSSHKeys"
        case noKeyImported = "IllustrationNoKeyImported"
        case menubarEmpty = "IllustrationMenubarEmpty"
        case singleDevice = "IllustrationSingleDevice"
        case typeLogin = "IllustrationTypeLogin"
        case typeNote = "IllustrationTypeNote"
        case typeSSH = "IllustrationTypeSSH"
        case biometricOn = "IllustrationBiometricOn"

        var isSpot: Bool {
            switch self {
            case .noEvents, .noSSHKeys, .noKeyImported, .menubarEmpty, .singleDevice, .typeLogin, .typeNote, .typeSSH,
                .biometricOn: true
            default: false
            }
        }
    }

    private let kind: Kind
    private let base: CGFloat
    @ScaledMetric(relativeTo: .body) private var scaled: CGFloat = 168
    @Environment(\.dynamicTypeSize) private var typeSize

    /// `size` defaults to 168 pt for the full-screen pictures and 72 pt for the spot pictures.
    init(_ kind: Kind, size: CGFloat? = nil) {
        self.kind = kind
        let points = size ?? (kind.isSpot ? 72 : 168)
        base = points
        _scaled = ScaledMetric(wrappedValue: points, relativeTo: .body)
    }

    var body: some View {
        // Mild scaling: at most +20 %, and a fixed small size at the accessibility sizes.
        let side = typeSize.isAccessibilitySize ? min(88, base) : min(scaled, 1.2 * base)
        Image(kind.rawValue)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}
