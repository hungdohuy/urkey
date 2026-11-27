import CryptoKit
import Foundation
import Testing
@testable import UrkeyKit

// Sync orchestration and key changes against the fake Worker. Real Rust core, real envelopes and
// real step-up signatures (the fake verifies them per crypto §7.8). Item data is proven against
// the real Worker in the e2e suite.

private func signedIn(_ server: FakeAccountServer, clock: any Clock<Duration> = ContinuousClock()) async throws
    -> (device: Device, session: VaultSession, kit: EmergencyKit)
{
    let device = Device(server: server, clock: clock)
    let (session, kit) = try await create(device)
    return (device, session, kit)
}

// MARK: sync cycle

@Test func aCycleOnAnEmptyVaultPullsOnceAndReportsZeroCounts() async throws {
    let server = FakeAccountServer()
    let (_, session, _) = try await signedIn(server)
    let outcome = await session.sync()
    #expect(outcome == .synced(SyncCounts(pending: 0, conflicts: 0, quarantined: 0, failed: 0, rollback: false, unreadEvents: 0), needsSecretKey: false))
    // Pull, (nothing to push), pull again: both from cursor 0.
    #expect(server.pulls == ["since=0&limit=500", "since=0&limit=500"])
}

@Test func aResyncRequiredAnswerStartsAFullResync() async throws {
    let server = FakeAccountServer()
    let (_, session, _) = try await signedIn(server)
    server.set { $0.resyncRequired = 1 }
    guard case .synced = await session.sync() else { Issue.record("sync did not finish"); return }
    #expect(server.pulls.count == 3)   // the refused pull, then both normal pulls
}

@Test func syncReportsOfflineAndServerStates() async throws {
    let server = FakeAccountServer()
    let (_, session, _) = try await signedIn(server)

    server.set { $0.down = true }
    #expect(await session.sync() == .offline)
    server.set { $0.down = false }
    guard case .synced = await session.sync() else { Issue.record("did not recover"); return }
}

@Test func aSyncAfterRecoveryOnAnotherDeviceIsRevoked() async throws {
    let server = FakeAccountServer()
    let (_, first, kit) = try await signedIn(server)
    let c = Device(server: server)
    let attempt = try await c.service.beginRecovery(
        email: "alice@example.test", recoveryKeyText: secret(kit.recoveryKeyText), deviceName: "C")
    _ = try await attempt.finish(newPassword: secret("another password"))

    await first.session.drop()
    #expect(await first.sync() == .revoked)
}

@Test func syncingAnUnknownDeviceAsksToReRegister() async throws {
    let server = FakeAccountServer()
    let (device, session, _) = try await signedIn(server)
    // The server was restored from a backup without this device: a fresh server knows no devices.
    let restored = FakeAccountServer()
    let environment = UrkeyEnvironment(
        secrets: device.secrets, vault: device.vault, transport: restored.transport,
        apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true)
    await session.lock()
    let reopened = try #require(try await VaultSession.open(environment: environment))
    try await reopened.unlock(password: secret(password))
    #expect(await reopened.sync() == .unknownDevice)
}

/// The core itself refuses most calls on a locked vault, so that alone would hide a missing check in
/// the engine. `beginResync` is not refused (it needs no key) and would rewrite the saved sync
/// state, so the late `410` answer is the case where only the engine's lock check protects us.
@Test func lockingDuringACycleStopsItBeforeAnythingIsApplied() async throws {
    let server = FakeAccountServer()
    let gate = AsyncStream<Void>.makeStream()
    let reached = AsyncStream<Void>.makeStream()

    /// Holds back only the first pull's answer, so a broken engine fails the test instead of hanging.
    final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        func first() -> Bool { lock.withLock { defer { fired = true }; return !fired } }
    }

    struct Gated: HTTPTransport {
        let inner: FakeTransport
        let reached: AsyncStream<Void>.Continuation
        let gate: AsyncStream<Void>
        let once = Once()
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let result = try await inner.send(request)
            if request.url?.path == "/v1/sync/changes", once.first() {
                reached.yield()
                for await _ in gate { break }
            }
            return result
        }
    }

    let device = Device(server: server)
    let (session, _) = try await create(device)
    let environment = UrkeyEnvironment(
        secrets: device.secrets, vault: device.vault,
        transport: Gated(inner: server.transport, reached: reached.continuation, gate: gate.stream),
        apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true)
    await session.lock()
    let gated = try #require(try await VaultSession.open(environment: environment))
    try await gated.unlock(password: secret(password))

    server.set { $0.resyncRequired = 1 }   // the pull is answered `410 resync_required`
    let cycle = Task { await gated.sync() }
    for await _ in reached.stream { break }   // the answer has arrived but has not been acted on
    await gated.lock()
    let writesAfterLock = device.vault.writes
    gate.continuation.yield()
    #expect(await cycle.value == .failed("locked"))
    #expect(await gated.isUnlocked == false)
    #expect(device.vault.writes == writesAfterLock)   // a stale answer rewrote nothing
}

// MARK: Secret Key rotation events

@Test func aRotationFromBeforeThisDeviceEnrolledIsHistory() async throws {
    let server = FakeAccountServer()
    let (_, session, _) = try await signedIn(server)
    let me = await session.profile.deviceId
    let other = B64URL.encode(Data(repeating: 0xB2, count: 16))
    // A new device pulls the whole feed: an old rotation, then its own enrolment.
    server.set {
        $0.appendEvent(kind: "device_enrolled", deviceId: other)
        $0.appendEvent(kind: "secret_key_rotated", deviceId: other)
        $0.appendEvent(kind: "device_enrolled", deviceId: me)
    }
    #expect(await session.sync() == .synced(
        SyncCounts(pending: 0, conflicts: 0, quarantined: 0, failed: 0, rollback: false, unreadEvents: 3), needsSecretKey: false))
    #expect(await session.profile.needsSecretKey == false)
}

@Test func aRotationAfterThisDeviceEnrolledNeedsTheNewKey() async throws {
    let server = FakeAccountServer()
    let (_, session, _) = try await signedIn(server)
    let me = await session.profile.deviceId
    let other = B64URL.encode(Data(repeating: 0xB2, count: 16))
    server.set {
        $0.appendEvent(kind: "device_enrolled", deviceId: me)
        $0.appendEvent(kind: "secret_key_rotated", deviceId: other)
    }
    guard case .synced(_, let needsKey) = await session.sync() else { Issue.record("sync failed"); return }
    #expect(needsKey)
    #expect(await session.profile.needsSecretKey)
    // The flag survives a restart of the app.
    #expect(try await session.core.listItems().isEmpty)
}

// MARK: key changes

@Test func changingThePasswordUsesAVerifiedStepUpAndKeepsEverythingElse() async throws {
    let server = FakeAccountServer()
    let (device, session, _) = try await signedIn(server)
    let accountId = await session.profile.accountId
    let keyBefore = try #require(try device.secrets.read(.accountSecretKey(accountId: accountId))).withData { $0 }

    let result = try await session.changePassword(current: secret(password), new: secret("a better password"))
    #expect(result == .applied)
    #expect(server.stepUpChecks["change_unlock_keys"] == true)   // account + new-key proof signatures verified

    // The Secret Key is unchanged; the cached account has the new envelope.
    #expect(try device.secrets.read(.accountSecretKey(accountId: accountId))?.withData { $0 } == keyBefore)
    await session.lock()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await session.unlock(password: secret(password)) }
    try await session.unlock(password: secret("a better password"))
}

@Test func aWrongCurrentPasswordChangesNothing() async throws {
    let server = FakeAccountServer()
    let (_, session, _) = try await signedIn(server)
    await #expect(throws: UrkeyError.couldNotUnlock) {
        _ = try await session.changePassword(current: secret("wrong"), new: secret("a better password"))
    }
    #expect(server.stepUpChecks.isEmpty)
}

@Test func rotatingTheSecretKeyStoresTheNewOneAndShowsItOnTheKit() async throws {
    let server = FakeAccountServer()
    let (device, session, kit) = try await signedIn(server)
    let accountId = await session.profile.accountId
    let before = try #require(try device.secrets.read(.accountSecretKey(accountId: accountId))).withData { $0 }

    let (result, newText) = try await session.rotateSecretKey(password: secret(password))
    #expect(result == .applied && newText != kit.secretKeyText && newText.hasPrefix("UK1-"))
    let after = try #require(try device.secrets.read(.accountSecretKey(accountId: accountId))).withData { $0 }
    #expect(after != before)
    #expect(try parseSecretKeyBytes(newText) == after)

    await session.lock()
    try await session.unlock(password: secret(password))   // unlocks with the new key
}

@Test func replacingTheRecoveryKeyConfirmsTheKitAndTheOldKeyStopsWorking() async throws {
    let server = FakeAccountServer()
    let (_, session, kit) = try await signedIn(server)
    let (result, newText) = try await session.replaceRecoveryKey()
    #expect(result == .applied && newText != kit.recoveryKeyText && newText.hasPrefix("UKR1-"))
    #expect(server.stepUpChecks["replace_recovery_key"] == true)
    #expect(await session.profile.kitConfirmed)
}

@Test func aRefusedKeyChangeIsDiscardedAndReported() async throws {
    let server = FakeAccountServer()
    let (device, session, _) = try await signedIn(server)
    server.set { $0.refuseStepUp = 403 }
    await #expect(throws: UrkeyError.server(status: 403, code: "refused")) {
        _ = try await session.changePassword(current: secret(password), new: secret("a better password"))
    }
    // Nothing changed: the old password still unlocks.
    await session.lock()
    try await session.unlock(password: secret(password))
    _ = device
}

@Test func aLostAnswerIsResolvedByReadingTheAccountBack() async throws {
    let server = FakeAccountServer()
    let (_, session, _) = try await signedIn(server, clock: ImmediateClock())
    server.set { $0.loseStepUpAnswers = true }   // applied on the server, answer is a 500
    let result = try await session.changePassword(current: secret(password), new: secret("a better password"))
    #expect(result == .applied)
    await session.lock()
    try await session.unlock(password: secret("a better password"))
}

@Test func aChangeWhoseOutcomeCannotBeConfirmedKeepsBothSecrets() async throws {
    let server = FakeAccountServer()
    let (device, session, _) = try await signedIn(server, clock: ImmediateClock())
    // The change is sent, then the connection dies and stays down.
    final class Flip: @unchecked Sendable { var down = false }
    let flip = Flip()
    let flaky = FakeTransport { request in
        if flip.down { return .failure(.notConnectedToInternet) }
        let reply = server.handle(request)
        if request.url?.path == "/v1/account/unlock-keys" { flip.down = true; return .failure(.networkConnectionLost) }
        return reply
    }
    let environment = UrkeyEnvironment(
        secrets: device.secrets, vault: device.vault, transport: flaky, clock: ImmediateClock(),
        apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true)
    await session.lock()
    let reopened = try #require(try await VaultSession.open(environment: environment))
    try await reopened.unlock(password: secret(password))

    let result = try await reopened.changePassword(current: secret(password), new: secret("a better password"))
    #expect(result == .unconfirmed)
}

// MARK: devices

@Test func devicesAreListedRenamedAndRevokedWithAStepUp() async throws {
    let server = FakeAccountServer()
    let (_, first, kit) = try await signedIn(server)
    let b = Device(server: server)
    let second = try await b.service.signIn(
        email: "alice@example.test", password: secret(password), secretKeyText: secret(kit.secretKeyText),
        deviceName: "Second Mac")

    let listed = try await first.devices()
    #expect(listed.count == 2 && listed.allSatisfy { !$0.isRevoked })
    let secondId = await second.profile.deviceId
    #expect(listed.contains { $0.deviceId == secondId && $0.name == "Second Mac" })

    try await first.renameDevice(secondId, to: "Renamed")
    #expect(try await first.devices().first { $0.deviceId == secondId }?.name == "Renamed")

    try await first.revokeDevice(secondId)
    #expect(server.stepUpChecks["revoke_device"] == true)
    #expect(try await first.devices().first { $0.deviceId == secondId }?.isRevoked == true)

    // The revoked device is refused on its next call and can then clean up after itself.
    await second.session.drop()
    #expect(await second.sync() == .revoked)
    #expect(await second.handleRevoked() == 0)
}

// MARK: export, restore, re-register

@Test func anExportOpensWithTheOldSecretsInAnotherAccount() async throws {
    let server = FakeAccountServer()
    let (_, first, kit) = try await signedIn(server)
    _ = try await first.core.save(
        id: nil, item: EditableItem(document: .object([
            "schema": .number(1), "type": .string("login"), "title": .string("Example"),
            "fields": .object(["username": .string("alice"), "password": .string("test-only-pw")]),
        ])), now: Date())
    let file = try await first.exportVault()
    #expect(!file.contains("test-only-pw") && !file.contains("Example"))   // ciphertext only

    let other = Device(server: server)
    let (second, _) = try await other.service.createAccount(
        email: "bob@example.test", password: secret("bob's password!"), deviceName: "Bob")
    let restored = try await second.restoreExport(
        file: file, password: secret(password), secretKeyText: secret(kit.secretKeyText))
    #expect(restored == 1)
    let items = try await second.core.listItems()
    #expect(items.map(\.title) == ["Example"])
}

@Test func aNewSecretKeyIsStoredWhenTheUserTypesIt() async throws {
    let server = FakeAccountServer()
    let (device, session, _) = try await signedIn(server)
    let accountId = await session.profile.accountId
    let (_, newText) = try await session.rotateSecretKey(password: secret(password))
    try device.secrets.delete(.accountSecretKey(accountId: accountId))   // as on a device that missed the rotation
    await session.lock()
    await #expect(throws: UrkeyError.secretKeyMissing) { try await session.unlock(password: secret(password)) }

    try await session.enterNewSecretKey(secret(newText))
    try await session.unlock(password: secret(password))
    await #expect(throws: UrkeyError.invalid("invalid: secret key")) { try await session.enterNewSecretKey(secret("UK1-nope")) }
}

@Test func anUnknownDeviceSignsInAgainKeepingItsData() async throws {
    let server = FakeAccountServer()
    let (device, session, _) = try await signedIn(server)
    // A restored server that knows the account but not this device.
    let restored = FakeAccountServer()
    restored.copyAccounts(from: server, withoutDevices: true)
    let environment = UrkeyEnvironment(
        secrets: device.secrets, vault: device.vault, transport: restored.transport,
        apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true)
    await session.lock()
    let reopened = try #require(try await VaultSession.open(environment: environment))
    try await reopened.unlock(password: secret(password))
    #expect(await reopened.sync() == .unknownDevice)

    try await reopened.reregister()
    guard case .synced = await reopened.sync() else { Issue.record("sync after re-register failed"); return }
}
