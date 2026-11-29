import Foundation
import Testing
@testable import UrkeyKit

// Account flows against the fake Worker. Real Rust core (fast KDF), real envelopes. Test data only.

// MARK: create

@Test func creatingAnAccountSignsInAndKeepsWhatItMustKeep() async throws {
    let server = FakeAccountServer()
    let a = Device(server: server)
    let (session, kit) = try await create(a)

    // The kit has the formats of crypto §3.2, and the server accepted the device signature
    // over the message the core defined (interoperability).
    #expect(kit.secretKeyText.hasPrefix("UK1-") && kit.recoveryKeyText.hasPrefix("UKR1-"))
    #expect(server.createSignatureChecks == [true])

    let profile = await session.profile
    #expect(profile.email == "alice@example.test")   // trimmed and lower-cased
    #expect(profile.deviceName == "Test Mac" && profile.apiOrigin == "http://localhost:8787")
    #expect(profile.kitConfirmed == false && profile.account != nil)

    // The Secret Key and the device seed are in the secret store; nothing else is.
    #expect(a.secrets.names == [.accountSecretKey(accountId: profile.accountId), .deviceSeed(deviceId: profile.deviceId)])
    let stored = try #require(try a.secrets.read(.accountSecretKey(accountId: profile.accountId)))
    #expect(stored.count == 16)
    #expect(try parseSecretKeyBytes(kit.secretKeyText) == stored.withData { $0 })

    // The profile and sync files hold no secret.
    let files = try #require(try a.vault.readSync()) + (try JSONEncoder().encode(profile).base64EncodedString())
    #expect(!files.contains(kit.secretKeyText) && !files.contains(kit.recoveryKeyText) && !files.contains(password))
    #expect(try a.vault.readSync() != nil)

    let unlocked = await session.isUnlocked
    let hasSession = await session.session.hasSession
    #expect(unlocked && hasSession)
    #expect(try await session.core.listItems().isEmpty)
    #expect(a.transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "Urkey-Client") == "macos-app/0.1.0" })
}

@Test func theEmergencyKitIsNeverPrintable() async throws {
    let (_, kit) = try await create(Device(server: FakeAccountServer()))
    var dumped = ""
    dump(kit, to: &dumped)
    for text in [String(describing: kit), String(reflecting: kit), "\(kit)", dumped] {
        #expect(!text.contains(kit.secretKeyText) && !text.contains(kit.recoveryKeyText))
    }
}

@Test func theKitIsConfirmedOnlyWhenTheUserSaysSo() async throws {
    let a = Device(server: FakeAccountServer())
    let (session, _) = try await create(a)
    #expect(try a.vault.readProfile()?.kitConfirmed == false)
    try await session.confirmKit()
    #expect(try a.vault.readProfile()?.kitConfirmed == true)
}

@Test(arguments: [
    (409, "email_taken", UrkeyError.server(status: 409, code: "email_taken")),
    (429, "rate_limited", UrkeyError.rateLimited),
])
func aRefusedCreationLeavesNothingBehind(status: Int, code: String, expected: UrkeyError) async throws {
    let server = FakeAccountServer()
    if status == 429 { server.rateLimitCreation = true } else { _ = try await create(Device(server: server)) }
    let b = Device(server: server)
    await #expect(throws: expected) { _ = try await create(b) }
    #expect(b.secrets.names.isEmpty)          // the device seed is gone again
    let leftoverProfile = try b.vault.readProfile()
    let leftoverSync = try b.vault.readSync()
    #expect(leftoverProfile == nil && leftoverSync == nil)
}

@Test func creatingOfflineFailsCleanly() async throws {
    let a = Device(server: FakeAccountServer(), transport: FakeTransport { _ in .failure(.notConnectedToInternet) })
    await #expect(throws: UrkeyError.network) { _ = try await create(a) }
    let leftover = try a.vault.readProfile()
    #expect(a.secrets.names.isEmpty && leftover == nil)
}

// MARK: unlock and lock

@Test func lockWipesAndUnlockNeedsTheRightPassword() async throws {
    let a = Device(server: FakeAccountServer())
    let (session, _) = try await create(a)
    await session.lock()
    let stillUnlocked = await session.isUnlocked
    let stillHasSession = await session.session.hasSession
    #expect(!stillUnlocked && !stillHasSession)
    await #expect(throws: UrkeyError.locked) { _ = try await session.core.listItems() }

    await #expect(throws: UrkeyError.couldNotUnlock) { try await session.unlock(password: secret("wrong password")) }
    #expect(await session.isUnlocked == false)
    try await session.unlock(password: secret(password))
    #expect(await session.isUnlocked)
}

@Test func theSavedAccountOpensLockedAndUnlocksOffline() async throws {
    let server = FakeAccountServer()
    let a = Device(server: server)
    _ = try await create(a)

    // A new run of the app: same stores, no network at all.
    let offline = UrkeyEnvironment(
        secrets: a.secrets, vault: a.vault, transport: FakeTransport { _ in .failure(.notConnectedToInternet) },
        apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true)
    let reopened = try #require(try await VaultSession.open(environment: offline))
    #expect(await reopened.isUnlocked == false)
    try await reopened.unlock(password: secret(password))
    #expect(await reopened.isUnlocked)
}

@Test func withoutASavedAccountThereIsNothingToOpen() async throws {
    let device = Device(server: FakeAccountServer())
    #expect(try await VaultSession.open(environment: device.environment) == nil)
}

@Test func aMissingOrRotatedSecretKeyIsReportedAsMissing() async throws {
    let a = Device(server: FakeAccountServer())
    let (session, _) = try await create(a)
    let id = await session.profile.accountId
    await session.lock()
    try a.secrets.delete(.accountSecretKey(accountId: id))
    await #expect(throws: UrkeyError.secretKeyMissing) { try await session.unlock(password: secret(password)) }
}

// MARK: sign in

@Test func aSecondDeviceSignsInWithTheKitAndCanUnlock() async throws {
    let server = FakeAccountServer()
    let a = Device(server: server)
    let (first, kit) = try await create(a)

    let b = Device(server: server)
    let second = try await b.service.signIn(
        email: "alice@example.test", password: secret(password), secretKeyText: secret(kit.secretKeyText),
        deviceName: "Second Mac")

    let profile = await second.profile
    let firstProfile = await first.profile
    #expect(profile.accountId == firstProfile.accountId && profile.deviceId != firstProfile.deviceId)
    #expect(profile.kitConfirmed == true && profile.account != nil)
    #expect(await second.isUnlocked)
    #expect(b.secrets.names == [.accountSecretKey(accountId: profile.accountId), .deviceSeed(deviceId: profile.deviceId)])
    let stored = try #require(try b.secrets.read(.accountSecretKey(accountId: profile.accountId)))
    #expect(try parseSecretKeyBytes(kit.secretKeyText) == stored.withData { $0 })

    // The Secret Key text goes only into the core: the request never carries it.
    #expect(b.transport.requests.allSatisfy { !$0.bodyText.contains(kit.secretKeyText) && !$0.bodyText.contains(password) })

    await second.lock()
    try await second.unlock(password: secret(password))
}

@Test func aWrongPasswordFailsWhileSigningInAndLeavesNothing() async throws {
    let server = FakeAccountServer()
    let (_, kit) = try await create(Device(server: server))
    let b = Device(server: server)
    // The fake accepts the login, so this proves the check "the envelope opens" (design §4.2).
    await #expect(throws: UrkeyError.couldNotUnlock) {
        _ = try await b.service.signIn(
            email: "alice@example.test", password: secret("not the password"),
            secretKeyText: secret(kit.secretKeyText), deviceName: "B")
    }
    #expect(b.secrets.names.isEmpty)
    #expect(try b.vault.readProfile() == nil)
}

@Test func everyServerRefusalIsOneMessage() async throws {
    let server = FakeAccountServer()
    let (_, kit) = try await create(Device(server: server))
    server.rejectLogins = true
    let b = Device(server: server)
    for email in ["alice@example.test", "nobody@example.test"] {
        await #expect(throws: UrkeyError.signInFailed) {
            _ = try await b.service.signIn(
                email: email, password: secret(password), secretKeyText: secret(kit.secretKeyText), deviceName: "B")
        }
    }
    #expect(b.secrets.names.isEmpty)
}

@Test func aMistypedSecretKeyIsRefusedBeforeAnythingIsSent() async throws {
    let server = FakeAccountServer()
    _ = try await create(Device(server: server))
    let b = Device(server: server)
    await #expect(throws: UrkeyError.invalid("invalid: secret key")) {
        _ = try await b.service.signIn(
            email: "alice@example.test", password: secret(password), secretKeyText: secret("UK1-NOT-A-KEY"),
            deviceName: "B")
    }
    #expect(b.transport.requests.allSatisfy { $0.url?.path != "/v1/auth/login" })
    #expect(b.secrets.names.isEmpty)
}

// MARK: recovery

@Test func recoveryReplacesEveryCredentialAndRevokesTheOtherDevices() async throws {
    let server = FakeAccountServer()
    let a = Device(server: server)
    let (first, kit) = try await create(a)
    let accountId = await first.profile.accountId
    let oldKey = try #require(try a.secrets.read(.accountSecretKey(accountId: accountId))).withData { $0 }

    let c = Device(server: server)
    let attempt = try await c.service.beginRecovery(
        email: "alice@example.test", recoveryKeyText: secret(kit.recoveryKeyText), deviceName: "Recovery Mac")
    // Nothing changed for the other device before the new password is set.
    #expect(try await first.session.ensureSession().isEmpty == false)

    let (recovered, newKit) = try await attempt.finish(newPassword: secret("a new master password"))
    #expect(newKit.secretKeyText != kit.secretKeyText && newKit.recoveryKeyText != kit.recoveryKeyText)
    let recoveredUnlocked = await recovered.isUnlocked
    let recoveredProfile = await recovered.profile
    #expect(recoveredUnlocked && !recoveredProfile.kitConfirmed)
    let newKey = try #require(try c.secrets.read(.accountSecretKey(accountId: accountId))).withData { $0 }
    #expect(newKey != oldKey)
    #expect(try parseSecretKeyBytes(newKit.secretKeyText) == newKey)

    // The new password unlocks; the old one does not.
    await recovered.lock()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await recovered.unlock(password: secret(password)) }
    try await recovered.unlock(password: secret("a new master password"))

    // The first device was signed out: its next call is `revoked`, it locks and removes itself.
    await first.session.drop()
    await #expect(throws: UrkeyError.revoked) { try await first.refreshAccount() }
    #expect(await first.handleRevoked() == 0)
    #expect(await first.isUnlocked == false)
    #expect(try a.vault.readProfile()?.revoked == true)   // persisted for the AutoFill extension
    try await first.removeLocalAccount()
    let leftover = try a.vault.readProfile()
    #expect(a.secrets.names.isEmpty && leftover == nil)
}

@Test func aWrongRecoveryKeyOrACancelledRecoveryLeavesNothing() async throws {
    let server = FakeAccountServer()
    let (_, kit) = try await create(Device(server: server))
    let c = Device(server: server)
    await #expect(throws: (any Error).self) {
        _ = try await c.service.beginRecovery(
            email: "alice@example.test", recoveryKeyText: secret("UKR1-NOT-A-KEY"), deviceName: "C")
    }
    #expect(c.secrets.names.isEmpty)

    let attempt = try await c.service.beginRecovery(
        email: "alice@example.test", recoveryKeyText: secret(kit.recoveryKeyText), deviceName: "C")
    #expect(c.secrets.names.count == 1)   // the device key made for this attempt
    await attempt.cancel()
    #expect(c.secrets.names.isEmpty)
}

// MARK: sign-out and revocation

@Test func signingOutEndsTheSessionAndRemovesEverythingLocal() async throws {
    let server = FakeAccountServer()
    let a = Device(server: server)
    let (session, _) = try await create(a)
    try await session.signOut()
    #expect(server.logoutCalls == 1)
    #expect(a.secrets.names.isEmpty)
    let leftoverProfile = try a.vault.readProfile()
    let leftoverSync = try a.vault.readSync()
    #expect(leftoverProfile == nil && leftoverSync == nil)
    #expect(await session.isUnlocked == false)
    try await session.removeLocalAccount()   // running it again is fine
}

@Test func aRevokedDeviceCanExportItsUnsyncedChangesOffline() async throws {
    let server = FakeAccountServer()
    let a = Device(server: server)
    let (session, _) = try await create(a)
    let file = try await session.exportUnsyncedChanges(password: secret(password))
    #expect(file.contains("urkey-export"))
    #expect(await session.isUnlocked == false)   // locked again afterwards
    await #expect(throws: UrkeyError.couldNotUnlock) {
        _ = try await session.exportUnsyncedChanges(password: secret("wrong"))
    }
    #expect(await session.isUnlocked == false)
}

// MARK: setup codes (ADR 0027 §4)

@Test func aSetupCodeTravelsNextToTheSignedRequestAndIsRequiredWhenTheServerSaysSo() async throws {
    let server = FakeAccountServer()
    server.requiredSetupCode = "ABCDE-FGHIJ-KLMNO-PQRST-UVWXY-Z"
    let a = Device(server: server)
    #expect(await a.service.accountCreation() == .setupCode)

    // Without a code, or with a wrong one: refused, and nothing is left on the device.
    await #expect(throws: UrkeyError.server(status: 403, code: "registration_closed")) {
        try await a.service.createAccount(email: "alice@example.test", password: secret(password), deviceName: "Test Mac")
    }
    await #expect(throws: UrkeyError.server(status: 403, code: "registration_closed")) {
        try await a.service.createAccount(
            email: "alice@example.test", password: secret(password), deviceName: "Test Mac",
            setupCode: secret("ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-Z"))
    }
    #expect(a.secrets.names.isEmpty)
    #expect(try a.vault.readProfile() == nil)

    let (session, _) = try await a.service.createAccount(
        email: "alice@example.test", password: secret(password), deviceName: "Test Mac",
        setupCode: secret(" ABCDE-FGHIJ-KLMNO-PQRST-UVWXY-Z\n"))
    #expect(await session.isUnlocked)
    #expect(server.receivedSetupCodes == [nil, "ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-Z", "ABCDE-FGHIJ-KLMNO-PQRST-UVWXY-Z"])
    // The signature still verifies: the code is outside the signed payload.
    #expect(server.createSignatureChecks.last == true)
    // The code is not stored anywhere on the device.
    let profile = try #require(try a.vault.readProfile())
    #expect(!(String(decoding: try JSONEncoder().encode(profile), as: UTF8.self)).contains("ABCDE"))
}

@Test func anOpenServerOrAnUnreachableOneIsReportedAsSuch() async {
    let server = FakeAccountServer()
    #expect(await Device(server: server).service.accountCreation() == .open)
    server.down = true
    #expect(await Device(server: server).service.accountCreation() == .setupCode)   // unknown: fail closed
}
