import SwiftUI

/// The icons of the app by meaning (docs/ux/ui-language.md §1). The raw value is a Lucide drawing in `Lucide.xcassets`,
/// a symbol image that takes the font size and tint like Apple's own. Screens name the meaning and never an SF Symbol; the
/// only Apple symbols are Face ID and Touch ID (`BiometricIcon`). The web app has the same list in `apps/web/src/ui/icons.ts`.
enum AppIcon: String, CaseIterable {
    case allItems = "folder"
    case favorite = "star"
    case favoriteOn = "star-fill"
    case login = "key-round"
    case note = "file-text"
    case ssh = "square-terminal"
    case tag = "tag"
    case vault = "layers"
    case move = "arrow-right-left"
    case choose = "chevrons-up-down"
    case add = "plus"
    case edit = "pencil"
    case delete = "trash"
    case remove = "x"
    case more = "ellipsis"
    case copy = "copy"
    /// The three copy buttons side by side in a menu bar row; a copy button that stands alone is `copy`.
    case username = "user-round"
    case oneTimeCode = "timer"
    case pasteImage = "clipboard-paste"
    case done = "check"
    case success = "circle-check"
    case incomplete = "circle-ellipsis"
    case show = "eye"
    case hide = "eye-off"
    case generate = "wand-sparkles"
    case refresh = "refresh-cw"
    case search = "search"
    case sort = "arrow-up-down"
    case openWebsite = "external-link"
    case settings = "settings"
    case security = "shield-check"
    case autofill = "text-cursor-input"
    case devices = "monitor-smartphone"
    case activity = "rotate-ccw-clock"
    case info = "info"
    case backup = "hard-drive"
    case lock = "lock"
    case warning = "triangle-exclamation-point"
    case error = "circle-exclamation-point"
    case synced = "cloud-check"
    case notSynced = "cloud-off"
    case syncError = "cloud-exclamation-point"
    case deviceOnly = "laptop"
    case importFile = "upload"
    case saveFile = "download"
    case print = "printer"
    case chooseImage = "image"
    case scanCode = "scan-qr-code"
    case empty = "inbox"
    case back = "arrow-left"
    case opens = "chevron-right"
    case unfolds = "chevron-down"
    case quit = "power"

    /// The name in the asset catalog, for the system views that take one (`Tab(_:image:value:)`, `Menu(_:image:)`).
    var asset: String { "lucide-\(rawValue)" }
}

extension Image {
    /// Hidden from VoiceOver: the button or text next to it says what it means. Never the icon of a menu entry: use
    /// `Label(_:icon:)` or `Button(_:icon:)` there.
    init(_ icon: AppIcon) { self.init(decorative: icon.asset) }

    /// An icon that stands alone, with the words VoiceOver reads.
    init(_ icon: AppIcon, label: String) { self.init(icon.asset, label: Text(verbatim: label)) }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    /// A button or menu row with its icon in front of the words.
    init(_ title: String, icon: AppIcon, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, icon: icon) }
    }
}

extension Label where Title == Text, Icon == Image {
    /// The icon has an empty label instead of being decorative: iOS hides a whole menu entry from VoiceOver when its
    /// image is decorative, and an icon-only button loses its button trait.
    init(_ title: String, icon: AppIcon) {
        self.init { Text(verbatim: title) } icon: { Image(icon, label: "") }
    }
}
