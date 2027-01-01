#if os(macOS)
import AppKit
import Observation
import UrkeyAppModel

/// UrKey has a Dock icon while one of its windows is open. With all of them closed it lives in the menu bar only: the item, the
/// shortcut and the SSH agent go on (menu-bar-quick-access.md §2). Without the menu bar item the icon stays, or nothing would lead
/// back to UrKey.
@MainActor
final class DockPresence {
    private let model: MenuBarModel
    nonisolated(unsafe) private var tokens: [any NSObjectProtocol] = []

    init(model: MenuBarModel) { self.model = model }

    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }

    func start() {
        let center = NotificationCenter.default
        tokens = [
            // At this point the window still counts as open, so look again right after.
            center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.update() }
            },
            // Opened by whatever way, for example from Finder while UrKey was in the menu bar only.
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.update() }
            },
        ]
        followSetting()
    }

    /// Windows only: the panels of UrKey (menu bar, SSH) do not ask for a Dock icon. A minimised window is in the Dock, so it counts.
    static var hasOpenWindow: Bool {
        NSApp.windows.contains { !($0 is NSPanel) && $0.styleMask.contains(.titled) && ($0.isVisible || $0.isMiniaturized) }
    }

    private func followSetting() {
        withObservationTracking { _ = model.isEnabled } onChange: { [weak self] in
            Task { @MainActor in
                self?.update()
                self?.followSetting()
            }
        }
    }

    private func update() {
        // A hidden app (⌘H) says that its windows are not visible, but they are still open.
        let wanted: NSApplication.ActivationPolicy = !model.isEnabled || NSApp.isHidden || Self.hasOpenWindow ? .regular : .accessory
        if NSApp.activationPolicy() != wanted { NSApp.setActivationPolicy(wanted) }
    }
}
#endif
