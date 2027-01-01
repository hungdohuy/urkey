#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing
@testable import UrkeyAppModel
import UrkeyKit
@testable import Urkey

/// The keys of the menu bar panel (menu-bar-quick-access.md §2), sent to its real view: ⌘U and ⌘T copy and leave it open,
/// Return copies the password and closes it. Test data and a pasteboard of its own; the window is outside the screen.
@Test @MainActor func theMenuBarPanelCopiesFromTheKeyboardAndReturnCloses() async throws {
    let environment = UrkeyEnvironment(
        secrets: InMemorySecretStore(), vault: InMemoryVaultStore(), transport: URLSessionTransport(),
        apiOrigin: "http://localhost:9", clientVersion: "0.1.0", fastKDF: true, throttle: .inMemory())
    let app = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(
            pasteboard: NSPasteboardAdapter(pasteboard: .init(name: .init("dev.urkey.test.\(UUID().uuidString)"))), clock: ContinuousClock()))
    await app.completeSignIn(session: StubSession())
    let model = MenuBarModel(app: app, opener: WorkspaceURLOpener(), registrar: CarbonHotkeyRegistrar(), loginItem: InMemoryLoginItem())
    app.menuBar = model

    var closed = 0
    let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 323, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: MenuBarPopover(model: model, actions: MenuBarActions(closePopover: { closed += 1 })).environment(app))
    window.orderBack(nil)
    defer { window.close() }
    try await until { model.isOpen }
    model.query = "git"
    try await until { !model.rows.isEmpty }
    model.moveSelection(by: 1)
    let first = try #require(model.highlighted)
    #expect(first.hasTotp && first.hasUsername, "GitHub")

    #expect(window.performKeyEquivalent(with: try key("u", kVK_ANSI_U, .command, in: window)))
    try await until { model.copiedField == .username }
    #expect(window.performKeyEquivalent(with: try key("t", kVK_ANSI_T, .command, in: window)))
    try await until { model.copiedField == .oneTimeCode }
    #expect(closed == 0, "open for the next value")

    let search = try #require(textField(in: window.contentView))
    #expect(window.makeFirstResponder(search))
    window.firstResponder?.keyDown(with: try key("\r", kVK_Return, [], in: window))
    try await until { closed == 1 }
    #expect(model.copiedField == .password && model.copiedRow == first.id)
}

@MainActor private func until(_ done: () -> Bool) async throws {
    for _ in 0..<60 where !done() { try await Task.sleep(for: .milliseconds(50)) }
    #expect(done())
}

@MainActor private func key(_ text: String, _ code: Int, _ modifiers: NSEvent.ModifierFlags, in window: NSWindow) throws -> NSEvent {
    try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
        characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code)))
}

@MainActor private func textField(in view: NSView?) -> NSTextField? {
    guard let view else { return nil }
    if let field = view as? NSTextField, field.isEditable { return field }
    for sub in view.subviews { if let found = textField(in: sub) { return found } }
    return nil
}
#endif