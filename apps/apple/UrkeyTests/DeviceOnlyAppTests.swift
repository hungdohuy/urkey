#if os(macOS)
import Foundation
import Testing
import UrkeyAppModel
import UrkeyKit

// A vault on this Mac only (ADR 0027 §7), inside the signed app: the app's models over the real files, the
// real Keychain (if it can be used) and the full key derivation, with "restarts" in between. Test data only; its Keychain
// items and files are removed at the end.

/// Counts what tried to leave the app. Nothing may.
private final class NoNetwork: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var seen = 0
    var count: Int { lock.withLock { seen } }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { seen += 1 }
        throw URLError(.notConnectedToInternet)
    }
}

@MainActor private func launchedApp(_ environment: UrkeyEnvironment) async -> AppModel {
    let app = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(pasteboard: NSPasteboardAdapter(pasteboard: .init(name: .init("dev.urkey.test.\(UUID().uuidString)"))), clock: ContinuousClock()))
    await app.launch()
    return app
}

@MainActor private func confirmKit(_ app: AppModel) async throws -> (secretKey: String, recoveryKey: String) {
    guard case .emergencyKit(let kit) = app.phase else { throw UrkeyError.invalid("no kit on screen") }
    let texts = (kit.secretKeyText, kit.recoveryKeyText)
    kit.confirmationInput = String(texts.1.suffix(4))
    await kit.confirm()
    return texts
}

@MainActor private func unlock(_ app: AppModel, _ password: String) async -> UrkeyError? {
    let lock = LockModel(app: app)
    lock.password = password
    await lock.unlock()
    return lock.error
}

enum KeyStore: CaseIterable { case memory, keychain }

@Test(arguments: KeyStore.allCases)
@MainActor func aVaultOnThisMacOnlyLivesThroughRestartsRecoveryAndDeletion(_ keyStore: KeyStore) async throws {
    // A service name of its own: the entries of a real vault on this Mac are never touched.
    let secrets: any SecretStore = switch keyStore {
    case .memory: InMemorySecretStore()
    case .keychain: KeychainSecretStore(service: "dev.urkey.tests.\(UUID().uuidString)")
    }
    do {
        try secrets.write(.deviceSeed(deviceId: "probe"), SecretBytes(utf8: "probe"))
        try secrets.delete(.deviceSeed(deviceId: "probe"))
    } catch {
        try Test.cancel("the Keychain can't be used: the screen is locked, or the build has no Team ID (\(error))")
    }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("device-only-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let network = NoNetwork()
    let environment = UrkeyEnvironment(
        secrets: secrets, vault: FileVaultStore(directory: directory), transport: network,
        apiOrigin: "http://localhost:9", clientVersion: "0.1.0", throttle: .inMemory())

    // Set up, save the kit, add an item.
    var app = await launchedApp(environment)
    #expect(app.phase == .welcome)
    let onboarding = OnboardingModel(app: app)
    onboarding.go(to: .createDeviceOnly)
    onboarding.password = "test-only app password"
    onboarding.confirmPassword = "test-only app password"
    await onboarding.createDeviceOnly()
    #expect(onboarding.error == nil)
    let kit = try await confirmKit(app)
    #expect(app.phase == .unlocked && app.isDeviceOnly && app.backupAdvice == .none)
    app.vault?.newItem(type: "note")
    let editor = try #require(app.vault?.editor)
    editor.title = "Wi-Fi"
    await editor.save()
    #expect(app.vault?.items.map(\.title) == ["Wi-Fi"])
    let settings = try #require(SettingsModel(app: app))
    let file = try #require(await settings.exportVault())
    await settings.exportSaved()
    #expect(app.backupAdvice == .none)

    // Restart: locked, then the password opens it.
    app.lock()
    await app.waitForLock()
    app = await launchedApp(environment)
    #expect(app.phase == .locked(nil) && app.isDeviceOnly)
    #expect(await unlock(app, "not the password") == .couldNotUnlock)
    #expect(await unlock(app, "test-only app password") == nil)
    #expect(app.vault?.items.map(\.title) == ["Wi-Fi"])
    app.lock()
    await app.waitForLock()

    // Restart with a forgotten password: the Recovery Key opens it here and every item stays.
    app = await launchedApp(environment)
    let lock = LockModel(app: app)
    lock.beginDeviceRecovery()
    let recovery = try #require(lock.recovery)
    recovery.recoveryKeyText = kit.recoveryKey
    await recovery.submitRecoveryKey()
    #expect(recovery.step == .newPassword && recovery.error == nil)
    recovery.newPassword = "second test app password"
    recovery.confirmNewPassword = "second test app password"
    await recovery.finish()
    let newKit = try await confirmKit(app)
    #expect(newKit.secretKey != kit.secretKey && newKit.recoveryKey != kit.recoveryKey)
    #expect(app.vault?.items.map(\.title) == ["Wi-Fi"])
    app.lock()
    await app.waitForLock()

    app = await launchedApp(environment)
    #expect(await unlock(app, "test-only app password") == .couldNotUnlock)
    #expect(await unlock(app, "second test app password") == nil)

    // Delete it, start again, and get the item back from the export with the secrets it was made with.
    let before = try #require(SettingsModel(app: app))
    await before.deleteVault(typed: "delete")
    #expect(app.phase == .welcome)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".json") }.isEmpty)
    let again = OnboardingModel(app: app)
    again.go(to: .createDeviceOnly)
    again.password = "third test app password"
    again.confirmPassword = "third test app password"
    await again.createDeviceOnly()
    _ = try await confirmKit(app)
    let fresh = try #require(SettingsModel(app: app))
    #expect(await fresh.restore(file: file, password: "test-only app password", secretKeyText: kit.secretKey) == 1)
    #expect(app.vault?.items.map(\.title) == ["Wi-Fi"])
    await fresh.deleteVault(typed: "delete")   // removes the Keychain items of this test
    #expect(app.phase == .welcome && network.count == 0)
}
#endif
