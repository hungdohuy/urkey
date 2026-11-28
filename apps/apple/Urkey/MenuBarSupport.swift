#if os(macOS)
import AppKit
import Carbon.HIToolbox
import ServiceManagement
import UrkeyAppModel

// The system pieces behind the menu bar extra (docs/ux/menu-bar-quick-access.md). Each sits behind a
// protocol of `UrkeyAppModel`, so the model is tested with fakes.

/// Opens a URL in the default browser. The model has already checked the scheme.
@MainActor
final class WorkspaceURLOpener: URLOpening {
    func open(_ url: URL) { NSWorkspace.shared.open(url) }
}

/// "Open UrKey at login": the main app as a login item. Registering can fail in an ad-hoc signed
/// build; the model shows a short message then.
@MainActor
final class MainAppLoginItem: LoginItemControlling {
    var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    func setEnabled(_ on: Bool) throws {
        if on {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Stands in for the login item in the DEBUG UI-test mode, so a test never changes the Mac's login items.
@MainActor
final class InMemoryLoginItem: LoginItemControlling {
    private(set) var isEnabled = false
    func setEnabled(_ on: Bool) throws { isEnabled = on }
}

/// One global hotkey through Carbon's `RegisterEventHotKey`: works in the sandbox and needs no
/// Accessibility permission. Only the two presets of `QuickAccessHotkey` exist.
@MainActor
final class CarbonHotkeyRegistrar: GlobalHotkeyRegistering {
    private var hotKey: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    fileprivate static var action: (@MainActor () -> Void)?

    struct Refused: Error { let status: OSStatus }

    func register(_ hotkey: QuickAccessHotkey, handler: @escaping @MainActor () -> Void) throws {
        unregister()
        try installHandlerOnce()
        let (code, modifiers): (Int, Int) = switch hotkey {
        case .controlOptionSpace: (kVK_Space, controlKey | optionKey)
        case .commandShiftBackslash: (kVK_ANSI_Backslash, cmdKey | shiftKey)
        }
        let id = EventHotKeyID(signature: OSType(0x55524B59), id: 1)   // 'URKY'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(code), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { throw Refused(status: status) }
        hotKey = ref
        Self.action = handler
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        Self.action = nil
    }

    private func installHandlerOnce() throws {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            // Carbon delivers on the main thread.
            MainActor.assumeIsolated { CarbonHotkeyRegistrar.action?() }
            return noErr
        }, 1, &spec, nil, &handlerRef)
        guard status == noErr else { throw Refused(status: status) }
    }
}

/// Finds the status item SwiftUI's `MenuBarExtra` created, to open its popover from the shortcut
/// (`MenuBarExtra` has no "open" call). Returns `false` if the item is not there (menu bar item off).
@MainActor
enum StatusItemPresenter {
    static func present() -> Bool {
        for window in NSApp.windows where String(describing: type(of: window)).contains("StatusBarWindow") {
            if let button = firstButton(in: window.contentView) {
                button.performClick(nil)
                return true
            }
        }
        return false
    }

    private static func firstButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        for sub in view.subviews { if let found = firstButton(in: sub) { return found } }
        return nil
    }
}

/// Keeps the app running after the main window closes while the menu bar item is shown (quit with
/// "Quit UrKey"). Without the item the usual rule applies: closing the last window quits.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !MenuBarPreference.isEnabled
    }
}

/// The saved "Show UrKey in the menu bar" choice, readable before the models exist.
enum MenuBarPreference {
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: UserDefaultsSettings.menuBarKey) as? Bool ?? true }
}
#endif
