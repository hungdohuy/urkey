import AppKit
import SwiftUI
import Testing
@testable import Urkey
@testable import UrkeyAppModel
@testable import UrkeyKit

// Renders each screen offscreen to a PNG (light and dark) so the UI can be looked at without Screen
// Recording or UI-automation permission. Runs only when URKEY_SCREENSHOT_DIR is set; the hosted app
// is sandboxed, so the images land in its container (the path is printed in the test's issue
// message). Test data only: the kit shown is made up.

private let outputDirectory = ProcessInfo.processInfo.environment["URKEY_SCREENSHOT_DIR"]

/// Enough of a session for the models to be built; the screens under test never call it.
private final class StubSession: VaultSessionProviding, @unchecked Sendable {
    var data: any VaultData { fatalError("not used by screenshots") }
    var profile: Profile { get async { Profile(accountId: "A", email: "alice@example.test", deviceId: "D", deviceName: "Mac", apiOrigin: "http://localhost:8787") } }
    var isUnlocked: Bool { get async { false } }
    func unlock(password: SecretBytes) async throws {}
    func lock() async {}
    func confirmKit() async throws {}
    func sync() async -> SyncOutcome { .coalesced }
    func handleRevoked() async -> Int { 0 }
    func exportUnsyncedChanges(password: SecretBytes) async throws -> String { "" }
    func removeLocalAccount() async throws {}
    func signOut() async throws {}
    func enterNewSecretKey(_ text: SecretBytes) async throws {}
    func reregister() async throws {}
    func changePassword(current: SecretBytes, new: SecretBytes) async throws -> KeyChangeResult { .applied }
    func rotateSecretKey(password: SecretBytes) async throws -> (result: KeyChangeResult, secretKeyText: String) { (.applied, "") }
    func replaceRecoveryKey() async throws -> (result: KeyChangeResult, recoveryKeyText: String) { (.applied, "") }
    func rotateVaultKey(password: SecretBytes) async throws -> (result: KeyChangeResult, recoveryKeyText: String) { (.applied, "") }
    func devices() async throws -> [DeviceRecord] { [] }
    func revokeDevice(_ deviceId: String) async throws {}
    func renameDevice(_ deviceId: String, to name: String) async throws {}
    func exportVault() async throws -> String { "" }
    func restoreExport(file: String, password: SecretBytes, secretKeyText: SecretBytes) async throws -> Int { 0 }
}

/// Draws the view with AppKit's own view hierarchy (an offscreen window), so text fields, secure
/// fields and buttons render as real controls; `ImageRenderer` would draw placeholders for them.
@MainActor
private func render<V: View>(_ view: V, named name: String, appearance: NSAppearance.Name, into directory: URL) throws {
    let dark = appearance == .darkAqua
    let framed = ZStack {
        Theme.surface0
        view
    }
    .environment(\.colorScheme, dark ? .dark : .light)

    let size = NSSize(width: 560, height: 700)
    let host = NSHostingView(rootView: framed)
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: appearance)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    host.display()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
    host.cacheDisplay(in: host.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
}

@Test(.enabled(if: outputDirectory != nil, "set URKEY_SCREENSHOT_DIR"))
@MainActor func everyScreenRendersInLightAndDark() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("urkey-screens", isDirectory: true)
    try? FileManager.default.removeItem(at: directory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    let environment = UrkeyEnvironment(
        secrets: InMemorySecretStore(), vault: InMemoryVaultStore(), transport: FakeTransport(),
        apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true)
    let app = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(pasteboard: NSPasteboardAdapter(pasteboard: NSPasteboard(name: .init("dev.urkey.shots.\(UUID().uuidString)"))), clock: ContinuousClock()))

    let onboarding = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    let create = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    create.go(to: .create)
    create.email = "alice@example.test"
    let signIn = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    signIn.go(to: .signIn)
    signIn.secretKeyText = "UK1-TYPING"
    let recoverKey = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    recoverKey.go(to: .recoverKey)
    let lock = LockModel(app: app)
    let kit = KitModel(
        app: app, session: StubSession(),
        kit: EmergencyKit(secretKeyText: "UK1-000G40-R40M3-0E209-185GR-38E1W6", recoveryKeyText: "UKR1-000G-40R4-0M30-E209-185G-R38E-1W81-24GK-2GAH-C5RR-34D1-P70X-3RFG2"))

    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        try render(WelcomeView(model: onboarding), named: "1-welcome", appearance: appearance, into: directory)
        try render(WelcomeView(model: create), named: "2-create", appearance: appearance, into: directory)
        try render(WelcomeView(model: signIn), named: "3-signin", appearance: appearance, into: directory)
        try render(WelcomeView(model: recoverKey), named: "4-recover", appearance: appearance, into: directory)
        try render(EmergencyKitView(model: kit), named: "5-kit", appearance: appearance, into: directory)
        try render(LockView(model: lock), named: "6-lock", appearance: appearance, into: directory)
        try render(RevokedView(pending: 3).environment(app), named: "7-revoked", appearance: appearance, into: directory)
        try render(UnlockedView().environment(app), named: "8-unlocked", appearance: appearance, into: directory)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 16)
    Issue.record("screens written to \(directory.path)", severity: .warning)
}
