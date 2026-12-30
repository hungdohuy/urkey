#if os(macOS)
import AppKit
import SwiftUI
import Testing
import UrkeyAppModel
import UrkeyKit
@testable import Urkey

/// Removing the account leaves nothing to set, so Settings closes instead of asking to unlock a vault that is gone.
/// Test data only, in memory; the window is outside the screen.
@Test @MainActor func settingsClosesWhenTheAccountIsRemovedAndNotWhenItLocks() async throws {
    let environment = UrkeyEnvironment(
        secrets: InMemorySecretStore(), vault: InMemoryVaultStore(), transport: URLSessionTransport(),
        apiOrigin: "http://localhost:9", clientVersion: "0.1.0", fastKDF: true, throttle: .inMemory())
    let app = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(
            pasteboard: NSPasteboardAdapter(pasteboard: .init(name: .init("dev.urkey.test.\(UUID().uuidString)"))), clock: ContinuousClock()))
    await app.launch()
    let onboarding = OnboardingModel(app: app)
    onboarding.go(to: .createDeviceOnly)
    onboarding.password = "test-only settings password"
    onboarding.confirmPassword = "test-only settings password"
    await onboarding.createDeviceOnly()
    guard case .emergencyKit(let kit) = app.phase else { Issue.record("no kit on screen"); return }
    kit.confirmationInput = String(kit.recoveryKeyText.suffix(4))
    await kit.confirm()
    #expect(app.phase == .unlocked)

    let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 600, height: 540), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: SettingsView().environment(app))
    window.orderBack(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(300))
    #expect(window.isVisible)

    app.lock()
    await app.waitForLock()
    try await Task.sleep(for: .milliseconds(300))
    #expect(window.isVisible)   // locked: it stays, and asks to unlock

    try await app.removeLocalAccount()
    #expect(app.phase == .welcome)
    for _ in 0..<40 where window.isVisible { try await Task.sleep(for: .milliseconds(50)) }
    #expect(!window.isVisible)
}
#endif
