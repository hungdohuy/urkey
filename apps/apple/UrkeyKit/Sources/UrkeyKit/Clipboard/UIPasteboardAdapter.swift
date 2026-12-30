#if os(iOS)
import UIKit
import UniformTypeIdentifiers

/// `UIPasteboard` for a copied secret (ios-app.md §3, R-IOS-6): local only (no Universal Clipboard,
/// so it never leaves the device) and with an expiry date, so it is cleared even while the app is
/// suspended and `ClipboardService`'s timer cannot run. iOS has no concealed type; the copied field says
/// so. `changeCount` does not read the contents, so there is no paste prompt.
@MainActor
public struct UIPasteboardAdapter: SystemPasteboard {
    /// The same 30 s as `ClipboardService.clearDelay`.
    public static let lifetime: TimeInterval = TimeInterval(ClipboardService.clearDelay.components.seconds)

    private let pasteboard: UIPasteboard
    private let now: @Sendable () -> Date

    public init(pasteboard: UIPasteboard = .general, now: @escaping @Sendable () -> Date = { Date() }) {
        self.pasteboard = pasteboard
        self.now = now
    }

    public var changeCount: Int { pasteboard.changeCount }

    /// What `writeConcealed` passes to `setItems` (exposed so a test can check the options).
    static func options(now: Date) -> [UIPasteboard.OptionsKey: Any] {
        [.localOnly: true, .expirationDate: now.addingTimeInterval(lifetime)]
    }

    public func writeConcealed(_ value: String) -> Int {
        pasteboard.setItems([[UTType.plainText.identifier: value]], options: Self.options(now: now()))
        return pasteboard.changeCount
    }

    public func clear() { pasteboard.items = [] }
}
#endif
