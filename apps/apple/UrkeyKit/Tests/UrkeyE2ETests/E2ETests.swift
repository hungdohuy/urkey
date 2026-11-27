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

}
