#if os(macOS)
import AppKit
import Carbon.HIToolbox
import Testing
@testable import UrkeyAppModel
import UrkeyKit
@testable import Urkey

/// From the shortcut to a panel that takes the keyboard, with the real menu bar item and panel (menu-bar-quick-access.md §4). The
/// key press itself is a made-up event of the kind macOS sends for it. Test data only; the panel is on screen for a moment.
@Suite(.serialized) @MainActor struct QuickAccessShortcutTests {
    @Test func theShortcutOpensThePanelWithTheKeyboardAndClosesItAgain() async throws {
        let (model, controller, registrar) = try await setUp()
        defer { registrar.unregister(); model.setEnabled(false) }

        try pressShortcut()
        try await until { controller.isOpen && controller.panel?.isKeyWindow == true && model.isOpen }
        let panel = try #require(controller.panel)
        try await until { panel.firstResponder is NSTextView }   // the search field has the cursor
        #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid(), "the app the user was in stays the active one")
        let screen = try #require(panel.screen)
        let area = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        #expect(area.contains(panel.frame) && abs(area.midX - panel.frame.midX) <= 1, "in the middle")
        #expect(abs(area.maxY - area.height * 0.2 - panel.frame.maxY) <= 1, "where Spotlight opens")
        #expect(panel.frame.width == 540 && panel.frame.height == QuickAccessLayout.barHeight, "only the search bar")
        #expect(model.rows.isEmpty, "nothing until something is typed")
        let top = panel.frame.maxY, height = panel.frame.height
        model.query = "al"   // results: higher, the same top edge
        try await until { panel.frame.height > height && !model.rows.isEmpty }
        #expect(panel.frame.maxY == top)

        try pressShortcut()
        try await until { !controller.isOpen }

        // Again: what was typed is selected, so that typing replaces it.
        try pressShortcut()
        try await until { (panel.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 0, length: 2) }
        controller.close()

        // Locked there is nothing to search: small, in the same place.
        try pressShortcut()
        try await until { panel.frame.width == 540 }
        Self.apps.last?.lock()
        try await until { panel.frame.width == 323 }
        #expect(abs(area.midX - panel.frame.midX) <= 1 && panel.frame.maxY == top)
        // Unlocked while it is open: ready to type.
        await Self.apps.last?.completeSignIn(session: StubSession())
        try await until { panel.frame.width == 540 && panel.firstResponder is NSTextView }
        controller.close()

        // The menu bar item opens the small one below itself.
        controller.open(wide: false)
        try await until { panel.frame.width == 323 }
        #expect(area.contains(panel.frame))
        try await Task.sleep(for: .milliseconds(200))
        #expect(panel.frame.width == 323 && area.maxY - panel.frame.maxY < 10, "it stays there")
        controller.close()
    }

    @Test func returnCopiesAndClosesTheRealPanel() async throws {
        let (model, controller, registrar) = try await setUp()
        defer { registrar.unregister(); model.setEnabled(false) }
        try pressShortcut()
        try await until { controller.panel?.firstResponder is NSTextView && model.isOpen }
        model.query = "al"
        try await until { !model.rows.isEmpty }
        let panel = try #require(controller.panel)
        panel.firstResponder?.keyDown(with: try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: UInt16(kVK_Return))))
        try await until { !controller.isOpen }
        #expect(model.copiedField == .password)
        #expect(!panel.isKeyWindow && !model.isOpen, "the app the user was in has the keyboard again")
    }

    @Test func macOSsOwnShortcutsAreSeen() {
        #expect(!CarbonHotkeyRegistrar.isUsedByMacOS(code: kVK_ANSI_Backslash, modifiers: optionKey | cmdKey))
        #expect(CarbonHotkeyRegistrar.isUsedByMacOS(code: kVK_Tab, modifiers: cmdKey) || CarbonHotkeyRegistrar.isUsedByMacOS(code: kVK_ANSI_4, modifiers: cmdKey | shiftKey))
    }

    @Test func closingTheMainWindowLeavesTheDockAndOpeningItComesBack() async throws {
        let main = { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible } }
        try await until { main() != nil && NSApp.activationPolicy() == .regular }
        for reopen in [{ AppScenes.showMainWindow() }, { _ = AppDelegate().applicationShouldHandleReopen(NSApp, hasVisibleWindows: false) }] {
            main()?.close()
            try await until { main() == nil && NSApp.activationPolicy() == .accessory }
            #expect(NSApp.windows.contains { String(describing: type(of: $0)).contains("StatusBarWindow") && $0.isVisible }, "the menu bar item stays")
            reopen()
            try await until { main() != nil && NSApp.activationPolicy() == .regular }
        }
    }

    private func setUp() async throws -> (MenuBarModel, MenuBarController, CarbonHotkeyRegistrar) {
        let environment = UrkeyEnvironment(
            secrets: InMemorySecretStore(), vault: InMemoryVaultStore(), transport: URLSessionTransport(),
            apiOrigin: "http://localhost:9", clientVersion: "0.1.0", fastKDF: true, throttle: .inMemory())
        let app = AppModel(
            accounts: LiveAccounts(environment: environment),
            clipboard: ClipboardService(
                pasteboard: NSPasteboardAdapter(pasteboard: .init(name: .init("dev.urkey.test.\(UUID().uuidString)"))), clock: ContinuousClock()))
        await app.completeSignIn(session: StubSession())
        let registrar = CarbonHotkeyRegistrar()
        let model = MenuBarModel(app: app, opener: WorkspaceURLOpener(), registrar: registrar, loginItem: InMemoryLoginItem())
        app.menuBar = model
        let controller = MenuBarController(model: model)
        model.presentPopover = { controller.toggle() }
        controller.start()
        model.setHotkey(.optionCommandBackslash)
        #expect(model.hotkeyError == nil)
        Self.apps.append(app)   // the model does not keep it
        // The app starts beside the tests and comes to the front meanwhile: its main window would take the keyboard from the panel.
        for _ in 0..<40 where !NSApp.isActive { try await Task.sleep(for: .milliseconds(50)) }
        NSApp.hide(nil)
        try await until { !NSApp.isActive }
        NSApp.unhideWithoutActivation()
        try await Task.sleep(for: .milliseconds(300))
        return (model, controller, registrar)
    }

    private static var apps: [AppModel] = []

    private func pressShortcut() throws {
        var event: EventRef?
        #expect(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event) == noErr)
        #expect(SendEventToEventTarget(try #require(event), GetApplicationEventTarget()) == noErr)
    }

    private func until(_ done: () -> Bool, line: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<60 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        try #require(done(), sourceLocation: line)
    }
}
#endif
