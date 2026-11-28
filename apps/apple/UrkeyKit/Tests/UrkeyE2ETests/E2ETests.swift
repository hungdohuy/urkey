import Foundation
import Testing
@testable import UrkeyKit

// End to end against a real local Worker (design §6.3): real HTTP, real Ed25519 verification by the
// Worker, real envelopes. Runs only when URKEY_E2E_API is set (`scripts/apple.sh e2e`). The Worker's
// local D1 is wiped per run. Test data only.

private let apiOrigin = ProcessInfo.processInfo.environment["URKEY_E2E_API"]
private let enabled = apiOrigin != nil

private struct Device {
    let environment: UrkeyEnvironment
    let secrets = InMemorySecretStore()
    let vault = InMemoryVaultStore()

    init(_ name: String) {
        // The Worker's API_ORIGIN is signed into login messages and must match exactly.
        environment = UrkeyEnvironment(
            secrets: secrets, vault: vault, transport: URLSessionTransport(),
            apiOrigin: apiOrigin ?? "", clientVersion: "0.1.0", fastKDF: true)
    }

    var service: AccountService { AccountService(environment: environment) }
}

/// A device with biometric unlock: scripted prompt and Keychain item, a fixed boot time (N5.7/N5.8).
private struct BiometricDevice {
    let environment: UrkeyEnvironment
    let secrets = InMemorySecretStore()
    let vault = InMemoryVaultStore()
    let keys = InMemoryBiometricKeyStore()
    let prompt = FakeBiometric(availability: .available(.touchID))
    let boot = FixedBootTime(1_790_000_000)

    init() {
        environment = UrkeyEnvironment(
            secrets: secrets, vault: vault, transport: URLSessionTransport(),
            apiOrigin: apiOrigin ?? "", clientVersion: "0.1.0", fastKDF: true,
            biometrics: prompt, biometricKeys: keys, bootTime: boot)
    }

    var service: AccountService { AccountService(environment: environment) }
}

private func secret(_ text: String) -> SecretBytes { SecretBytes(utf8: text) }

@Suite(.serialized, .enabled(if: enabled, "set URKEY_E2E_API (scripts/apple.sh e2e)"))
struct EndToEnd {

@Test
func createSignInRecoverAndRevokeAgainstTheRealWorker() async throws {
    let email = "e2e-\(UUID().uuidString.lowercased())@example.test"
    let password = "test-only e2e password"

    // 1. Device A creates the account; the Worker verifies CryptoKit's signature over the core's message.
    let a = Device("A")
    let (first, kit) = try await a.service.createAccount(email: email, password: secret(password), deviceName: "E2E A")
    #expect(await first.isUnlocked)
    try await first.confirmKit()
    await first.lock()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await first.unlock(password: secret("wrong password")) }
    try await first.unlock(password: secret(password))

    // 2. A session refresh with the device key is accepted by the Worker (WebCrypto verification).
    await first.session.drop()
    try await first.refreshAccount()
    #expect(await first.session.hasSession)

    // 3. Device B signs in with the Emergency Kit and unlocks.
    let b = Device("B")
    let second = try await b.service.signIn(
        email: email, password: secret(password), secretKeyText: secret(kit.secretKeyText), deviceName: "E2E B")
    #expect(await second.isUnlocked)
    await second.session.drop()
    try await second.refreshAccount()

    // 4. A wrong password and an unknown email are both the one sign-in message.
    let d = Device("D")
    await #expect(throws: UrkeyError.signInFailed) {
        _ = try await d.service.signIn(
            email: email, password: secret("not the password"), secretKeyText: secret(kit.secretKeyText),
            deviceName: "E2E D")
    }
    await #expect(throws: UrkeyError.signInFailed) {
        _ = try await d.service.signIn(
            email: "nobody-\(UUID().uuidString.lowercased())@example.test", password: secret(password),
            secretKeyText: secret(kit.secretKeyText), deviceName: "E2E D")
    }
    #expect(d.secrets.names.isEmpty)   // failed sign-ins leave nothing behind

    // 5. Recovery with the Recovery Key on device C replaces every credential.
    let c = Device("C")
    let attempt = try await c.service.beginRecovery(
        email: email, recoveryKeyText: secret(kit.recoveryKeyText), deviceName: "E2E C")
    let (recovered, newKit) = try await attempt.finish(newPassword: secret("new e2e password"))
    #expect(newKit.secretKeyText != kit.secretKeyText && newKit.recoveryKeyText != kit.recoveryKeyText)
    await recovered.lock()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await recovered.unlock(password: secret(password)) }
    try await recovered.unlock(password: secret("new e2e password"))

    // 6. Recovery signed out A and B: their next calls are `revoked` (real 401 device_revoked).
    await first.session.drop()
    await #expect(throws: UrkeyError.revoked) { try await first.refreshAccount() }
    await second.session.drop()
    await #expect(throws: UrkeyError.revoked) { try await second.refreshAccount() }
    #expect(await first.handleRevoked() == 0)
    try await first.removeLocalAccount()
    #expect(a.secrets.names.isEmpty)

    // 7. Signing out of C removes everything local.
    try await recovered.signOut()
    #expect(c.secrets.names.isEmpty)
}

private func login(_ title: String, password: String) -> EditableItem {
    EditableItem(document: .object([
        "schema": .number(1), "type": .string("login"), "title": .string(title),
        "fields": .object(["username": .string("alice"), "password": .string(password)]),
    ]))
}

private func withPassword(_ item: EditableItem, _ password: String) -> EditableItem {
    guard case .object(var document) = item.document, case .object(var fields)? = document["fields"] else { return item }
    fields["password"] = .string(password)
    document["fields"] = .object(fields)
    return EditableItem(document: .object(document))
}

private func synced(_ session: VaultSession, sourceLocation: SourceLocation = #_sourceLocation) async -> SyncCounts? {
    if case .synced(let counts, _) = await session.sync() { return counts }
    Issue.record("sync did not finish", sourceLocation: sourceLocation)
    return nil
}

@Test
func syncConflictsKeyChangesRevocationAndVaultKeyRotationAgainstTheRealWorker() async throws {
    let email = "e2e-sync-\(UUID().uuidString.lowercased())@example.test"
    let password = "test-only e2e password"
    let a = Device("A"), b = Device("B")

    let (first, kit) = try await a.service.createAccount(email: email, password: secret(password), deviceName: "E2E A")
    let second = try await b.service.signIn(
        email: email, password: secret(password), secretKeyText: secret(kit.secretKeyText), deviceName: "E2E B")

    // 1. An item written on A arrives on B, encrypted end to end through the real Worker.
    let bankId = try await first.core.save(id: nil, item: login("Bank", password: "pw-1"), now: Date())
    _ = await synced(first)
    _ = await synced(second)
    #expect(try await second.core.listItems().map(\.title) == ["Bank"])
    #expect(try await second.core.reveal(bankId, .password) == "pw-1")

    // 2. Both edit the same item offline: the second push becomes a conflict, nothing is lost.
    let base = try await first.core.itemForEdit(bankId)
    _ = try await first.core.save(id: bankId, item: withPassword(base, "pw-A"), now: Date())
    _ = try await second.core.save(id: bankId, item: withPassword(base, "pw-B"), now: Date())
    _ = await synced(first)
    let counts = await synced(second)
    #expect(counts?.conflicts == 1)
    let conflicts = try await second.core.conflicts()
    #expect(conflicts.count == 1)
    try await second.core.resolveConflict(try #require(conflicts.first).id, .both)
    _ = await synced(second)
    _ = await synced(first)
    #expect(try await first.core.listItems().count == 2)   // both versions kept
    #expect(try await second.core.listItems().count == 2)

    // 3. Password change on A (verified step-up); B learns of it from the change feed.
    #expect(try await first.changePassword(current: secret(password), new: secret("e2e password two")) == .applied)
    _ = await synced(second)
    await second.lock()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await second.unlock(password: secret(password)) }
    try await second.unlock(password: secret("e2e password two"))

    // 4. Secret Key rotation on A: B must be given the new key from the new Emergency Kit.
    let (rotated, newKeyText) = try await first.rotateSecretKey(password: secret("e2e password two"))
    #expect(rotated == .applied)
    guard case .synced(_, let needsKey) = await second.sync() else { Issue.record("B could not sync"); return }
    #expect(needsKey)
    await second.lock()
    await #expect(throws: UrkeyError.secretKeyMissing) { try await second.unlock(password: secret("e2e password two")) }
    try await second.enterNewSecretKey(secret(newKeyText))
    try await second.unlock(password: secret("e2e password two"))

    // 5. Recovery Key replacement on A.
    #expect(try await first.replaceRecoveryKey().result == .applied)

    // 6. Revoking B from A (step-up): B's next call is refused and it can clean up.
    let devices = try await first.devices()
    #expect(devices.count == 2)
    try await first.revokeDevice(await second.profile.deviceId)
    #expect(await second.sync() == .revoked)
    _ = await second.handleRevoked()
    try await second.removeLocalAccount()
    #expect(b.secrets.names.isEmpty)

    // 7. Vault key rotation: device C holds an unsynced edit while A rotates the key; C must keep
    //    the edit and move onto the new key when it unlocks (sync.md §8.4).
    let c = Device("C")
    let third = try await c.service.signIn(
        email: email, password: secret("e2e password two"), secretKeyText: secret(newKeyText), deviceName: "E2E C")
    _ = await synced(third)
    let items = try await third.core.listItems()
    let target = try #require(items.first { $0.title == "Bank" })
    let before = try await third.core.itemForEdit(target.id)
    _ = try await third.core.save(id: target.id, item: withPassword(before, "pw-from-C-offline"), now: Date())

    let (rekeyed, _) = try await first.rotateVaultKey(password: secret("e2e password two"))
    #expect(rekeyed == .applied)

    #expect(await third.sync() == .keysChanged)           // C is locked until it unlocks onto the new key
    #expect(await third.isUnlocked == false)
    try await third.unlock(password: secret("e2e password two"))
    #expect(try await third.core.listItems().count == 2)   // everything readable under the new key
    _ = await synced(third)
    // C's offline edit survived the rotation and reached the server; A sees it (as an edit or a conflict copy).
    _ = await synced(first)
    var sawEdit = false
    for item in try await first.core.listItems() where item.title.hasPrefix("Bank") {
        if try await first.core.reveal(item.id, .password) == "pw-from-C-offline" { sawEdit = true }
    }
    #expect(sawEdit)

    try await third.signOut()
    try await first.signOut()
}

@Test
func biometricUnlockEditSyncPasswordChangeAndVaultKeyRotationAgainstTheRealWorker() async throws {
    let email = "e2e-bio-\(UUID().uuidString.lowercased())@example.test"
    let password = "test-only e2e password"
    let a = BiometricDevice()
    let b = Device("B")

    let (first, kit) = try await a.service.createAccount(email: email, password: secret(password), deviceName: "E2E A")
    let second = try await b.service.signIn(
        email: email, password: secret(password), secretKeyText: secret(kit.secretKeyText), deviceName: "E2E B")
    let accountId = await first.profile.accountId
    let bankId = try await first.core.save(id: nil, item: login("Bank", password: "pw-1"), now: Date())
    _ = await synced(first)
    _ = await synced(second)

    // 1. Turn it on with the master password: setting, wrap and key exist; nothing else changes.
    try await first.enableBiometricUnlock(password: secret(password))
    #expect(await first.biometricStatus().isOn)
    #expect(try a.keys.exists(accountId: accountId))
    #expect(try a.vault.readBiometricWrap() != nil)

    // 2. Lock; the biometric opens a vault-only session without the password.
    await first.lock()
    #expect(await first.biometricOption() == .touchID)
    #expect(try await first.unlockWithBiometrics() == .unlocked)
    #expect(await first.isUnlocked)
    #expect(await first.hasPasswordSession == false)

    // 3. In that session: edit the item and push it; the second device sees it (device-key sync works).
    let base = try await first.core.itemForEdit(bankId)
    _ = try await first.core.save(id: bankId, item: withPassword(base, "pw-from-biometric-session"), now: Date())
    _ = try await first.core.save(id: nil, item: login("Mail", password: "pw-mail"), now: Date())
    let pushed = await synced(first)
    #expect(pushed?.pending == 0 && pushed?.failed == 0)   // everything reached the server
    _ = await synced(second)
    #expect(try await second.core.reveal(bankId, .password) == "pw-from-biometric-session")
    #expect(try await second.core.listItems().map(\.title).sorted() == ["Bank", "Mail"])
    // ...and it pulls what the other device wrote.
    let notesId = try await second.core.save(id: nil, item: login("Wifi", password: "pw-wifi"), now: Date())
    _ = await synced(second)
    _ = await synced(first)
    #expect(try await first.core.reveal(notesId, .password) == "pw-wifi")

    // 4. Everything that needs the password refuses in this session, with the one non-secret code.
    await #expect(throws: UrkeyError.passwordRequired) { _ = try await first.exportVault() }
    await #expect(throws: UrkeyError.passwordRequired) { _ = try await first.replaceRecoveryKey() }
    #expect(await first.hasPasswordSession == false)

    // 5. A wrong password does not upgrade it; the right one does, and a password change then works.
    await #expect(throws: UrkeyError.couldNotUnlock) { try await first.reauthenticate(password: secret("not the password")) }
    #expect(await first.hasPasswordSession == false)
    #expect(try await first.changePassword(current: secret(password), new: secret("e2e password two")) == .applied)
    #expect(await first.hasPasswordSession)
    _ = await synced(second)

    // 6. The change made the old wrap stale; it was sealed again under the new state, so the biometric
    //    still works after a lock, again vault-only.
    await first.lock()
    #expect(try await first.unlockWithBiometrics() == .unlocked)
    #expect(await first.hasPasswordSession == false)
    #expect(try await first.core.reveal(bankId, .password) == "pw-from-biometric-session")

    // 7. Vault-key rotation from a session upgraded by the password: the wrap is sealed again for the new
    //    key id, and the biometric opens the rotated vault.
    try await first.reauthenticate(password: secret("e2e password two"))
    #expect(await first.hasPasswordSession)
    let (rekeyed, _) = try await first.rotateVaultKey(password: secret("e2e password two"))
    #expect(rekeyed == .applied)
    await first.lock()
    #expect(try await first.unlockWithBiometrics() == .unlocked)
    #expect(try await first.core.reveal(bankId, .password) == "pw-from-biometric-session")
    #expect(try await first.core.listItems().count == 3)
    _ = await synced(first)

    // 8. A change on another device makes this device's wrap stale (new salt in the account state):
    //    the biometric then ends in the one "enter your password" outcome, the wrap and key are deleted,
    //    and the password still opens the vault.
    #expect(await second.sync() == .keysChanged)   // B is locked until it unlocks onto the new key
    try await second.unlock(password: secret("e2e password two"))   // onto the rotated vault key
    #expect(try await second.changePassword(current: secret("e2e password two"), new: secret("e2e password three")) == .applied)
    _ = await synced(first)   // A learns of it while vault-only
    await first.lock()
    #expect(try await first.unlockWithBiometrics() == .passwordNeeded)
    #expect(try a.keys.exists(accountId: accountId) == false)
    #expect(try a.vault.readBiometricWrap() == nil)
    await #expect(throws: UrkeyError.couldNotUnlock) { try await first.unlock(password: secret("e2e password two")) }
    try await first.unlock(password: secret("e2e password three"))

    // 9. Turning it off needs no password and leaves nothing behind; sign-out removes the rest.
    try await first.enableBiometricUnlock(password: secret("e2e password three"))
    try await first.disableBiometricUnlock()
    #expect(try a.keys.exists(accountId: accountId) == false)
    #expect(try a.vault.readBiometricWrap() == nil)
    #expect(await first.biometricStatus().isOn == false)
    try await second.signOut()
    try await first.signOut()
    #expect(a.secrets.names.isEmpty)
}


}
