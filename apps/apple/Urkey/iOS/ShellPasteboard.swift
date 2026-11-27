#if os(iOS)
import UIKit
import UrkeyKit

/// Placeholder pasteboard for the N4.1 shell: the real `UIPasteboardAdapter` (local only, expiring,
/// no Universal Clipboard) arrives in UrkeyKit with N4.2 and replaces this file.
@MainActor
struct ShellPasteboard: SystemPasteboard {
    var changeCount: Int { UIPasteboard.general.changeCount }

    func writeConcealed(_ value: String) -> Int {
        UIPasteboard.general.setItems(
            [["public.utf8-plain-text": value]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(90)])
        return UIPasteboard.general.changeCount
    }

    func clear() { UIPasteboard.general.items = [] }
}
#endif
