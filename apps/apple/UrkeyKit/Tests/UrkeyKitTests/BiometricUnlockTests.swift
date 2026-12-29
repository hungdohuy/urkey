import Foundation
import Testing
import UrkeyCore
@testable import UrkeyKit

// N5.5: biometric unlock orchestration in the app (VaultSession) and in the AutoFill extension
// (AutoFillSession) — biometric-unlock.md §3, §5, §6, ADR 0021 and ADR 0024. Real Rust core with the
// fast test KDF and the fake Worker; the biometric prompt, the Keychain item, the boot time and the
// clock are fakes. Test data only.

// MARK: rig

private final class Time: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: Double(UInt64(Date().timeIntervalSince1970)))
    var date: Date { lock.withLock { value } }
    var seconds: UInt64 { UInt64(date.timeIntervalSince1970) }
    func advance(seconds: Double) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

/// Holds the system prompt (the key read) until `open()`; `waitEntered()` returns once it is waiting.
private final class PromptGate: @unchecked Sendable {
    private let entered: AsyncStream<Void>
    private let enteredC: AsyncStream<Void>.Continuation
    private let release: AsyncStream<Void>
    private let releaseC: AsyncStream<Void>.Continuation
    init() {
        (entered, enteredC) = AsyncStream.makeStream()
        (release, releaseC) = AsyncStream.makeStream()
    }
    func pass() async {
        enteredC.yield()
        for await _ in release { break }
    }
    func waitEntered() async { for await _ in entered { break } }
    func open() { releaseC.yield() }
}

/// The in-memory key store, with a gate that can hold the prompt open.
private final class GatedKeys: BiometricKeyStore, @unchecked Sendable {
    let inner = InMemoryBiometricKeyStore()
    private let lock = NSLock()
    private var gate: PromptGate?
    func hold(_ gate: PromptGate?) { lock.withLock { self.gate = gate } }

    func store(_ key: SecretBytes, accountId: String) throws { try inner.store(key, accountId: accountId) }
    func read(accountId: String, reason: String) async throws -> SecretBytes {
        if let gate = lock.withLock({ gate }) { await gate.pass() }
        return try await inner.read(accountId: accountId, reason: reason)
    }
    func exists(accountId: String) throws -> Bool { try inner.exists(accountId: accountId) }
    func delete(accountId: String) throws { try inner.delete(accountId: accountId) }
}

private struct CountingMemory: MemoryProbe {
    final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func bump() { lock.withLock { n += 1 } }
        var value: Int { lock.withLock { n } }
    }
    let count = Count()
    var bytes: UInt64 = 1024   // far too little for the password hashing
    func availableBytes() -> UInt64 { count.bump(); return bytes }
}

private func loginItem(_ title: String, user: String, url: String) -> EditableItem {
    EditableItem(document: .object([
        "schema": .number(1), "type": .string("login"), "title": .string(title),
        "fields": .object([
            "username": .string(user), "password": .string("pw-for-\(title)"),
            "urls": .array([.object(["url": .string(url), "label": .string("website")])]),
        ]),
    ]))
}

private let site = [AutoFillService(kind: .domain, value: "login.example.com")]
private let day = 86_400.0

/// One Mac with biometric parts in its environment and one open (password) session.
private struct Rig {
    let server: FakeAccountServer
    let device: Device
    let keys = GatedKeys()
    let biometric = FakeBiometric(availability: .available(.touchID))
    let boot = FixedBootTime(1_790_000_000)
    let time = Time()
    let environment: UrkeyEnvironment
    let session: VaultSession
    let accountId: String
    let itemId: String

    /// `withItem: false` leaves nothing to push (the fake Worker has no push endpoint).
    init(server: FakeAccountServer = FakeAccountServer(), withItem: Bool = true) async throws {
        self.server = server
        device = Device(server: server)
        let time = time, keys = keys, biometric = biometric, boot = boot
        environment = UrkeyEnvironment(
            secrets: device.secrets, vault: device.vault, transport: device.transport,
            now: { time.date }, apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true,
            biometrics: biometric, biometricKeys: keys, bootTime: boot)
        let created = try await AccountService(environment: environment)
            .createAccount(email: "Alice@Example.test ", password: secret(password), deviceName: "Test Mac")
        session = created.session
        accountId = await session.profile.accountId
        itemId = withItem
            ? try await session.core.save(
                id: nil, item: loginItem("Example", user: "alice", url: "https://login.example.com/in"), now: time.date)
            : ""
    }

    var vault: InMemoryVaultStore { device.vault }
    var storedKey: Data? { keys.inner.storedKey(accountId: accountId) }
    var storedWrap: Data? { get throws { try vault.readBiometricWrap() } }
    func profile() throws -> Profile { try #require(try vault.readProfile()) }
    var itemsOpen: Bool { get async { (try? await session.core.listItems().count) == 1 } }
    var canList: Bool { get async { (try? await session.core.listItems()) != nil } }

    /// Password session → turn the setting on, as Settings does.
    func enable() async throws {
        try await session.enableBiometricUnlock(password: secret(password))
    }

    func reopen() async throws -> VaultSession {
        try #require(try await VaultSession.open(environment: environment))
    }

    func autofill(memory: any MemoryProbe = CountingMemory()) -> AutoFillSession {
        let time = time
        return AutoFillSession(
            vault: vault, secrets: device.secrets, memory: memory, now: { time.date },
            biometrics: biometric, biometricKeys: keys, bootTime: boot)
    }
}

// MARK: enable

@Test func enablingNeedsTheRightPasswordAndStoresKeyWrapAndSetting() async throws {
    let rig = try await Rig()
    await #expect(throws: UrkeyError.couldNotUnlock) {
        try await rig.session.enableBiometricUnlock(password: secret("wrong password"))
    }
    #expect(try rig.storedWrap == nil && rig.storedKey == nil && rig.profile().biometricUnlock == false)

    try await rig.enable()
    let profile = try rig.profile()
    #expect(try rig.storedWrap != nil && rig.storedKey?.count == 32)
    #expect(profile.biometricUnlock)
    #expect(profile.biometricNotAfter == rig.time.seconds + BiometricPolicy.retentionSeconds)
    #expect(profile.biometricBootTime == 1_790_000_000)
    #expect(await rig.session.profile.biometricUnlock)   // the session's own copy agrees
    #expect(await rig.session.biometricStatus() == BiometricStatus(availability: .available(.touchID), isOn: true))
    #expect(await rig.session.hasPasswordSession)
}

@Test func enablingNeedsAnOpenVaultAndUsableBiometrics() async throws {
    let rig = try await Rig()
    rig.biometric.setAvailability(.notEnrolled)
    await #expect(throws: UrkeyError.invalid("biometric unavailable")) {
        try await rig.session.enableBiometricUnlock(password: secret(password))
    }
    #expect(try rig.storedWrap == nil && rig.storedKey == nil)

    rig.biometric.setAvailability(.available(.faceID))
    await rig.session.lock()
    await #expect(throws: UrkeyError.locked) { try await rig.session.enableBiometricUnlock(password: secret(password)) }
    #expect(try rig.storedWrap == nil && rig.storedKey == nil && rig.profile().biometricUnlock == false)
    #expect(await rig.session.isUnlocked == false)   // the confirmation did not unlock anything
}

@Test func theCoreSealsOnlyInAPasswordSession() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    #expect(try await rig.session.unlockWithBiometrics() == .unlocked)
    await #expect(throws: UrkeyError.passwordRequired) {
        _ = try await rig.session.core.sealBiometric(now: rig.time.date, bootTime: 1_790_000_000)
    }
    // Enabling again from a biometric session confirms the password first, which upgrades it.
    try await rig.session.enableBiometricUnlock(password: secret(password))
    #expect(await rig.session.hasPasswordSession)
}

// MARK: unlock

@Test func aBiometricUnlockOpensAVaultOnlySession() async throws {
    let rig = try await Rig()
    try await rig.enable()
    let wrap = try rig.storedWrap, key = rig.storedKey
    await rig.session.lock()
    let lockedNow = await rig.session.isUnlocked
    #expect(!lockedNow)

    #expect(await rig.session.biometricOption() == .touchID)
    #expect(try await rig.session.unlockWithBiometrics() == .unlocked)
    let open = await rig.session.isUnlocked, full = await rig.session.hasPasswordSession
    #expect(open && !full)
    #expect(await rig.itemsOpen)
    #expect(try await rig.session.core.reveal(rig.itemId, .password) == "pw-for-Example")

    // No re-seal: the biometric path never writes the wrap or the key.
    #expect(try rig.storedWrap == wrap && rig.storedKey == key)
    #expect(rig.keys.inner.reads == 1)
}

@Test func aQuestionInsideADialogIsUnlockedOnlyByItsOwnFinger() async throws {
    let rig = try await Rig()
    try await rig.enable()
    // Open already (for example by the password in another window): that is not a finger (ADR 0030).
    #expect(try await rig.session.unlockWithBiometrics(on: BiometricSurface()) == .cancelled)
    await rig.session.lock()
    #expect(try await rig.session.unlockWithBiometrics(on: BiometricSurface()) == .unlocked)
    #expect(await rig.itemsOpen && rig.keys.inner.reads == 1)
}

@Test func syncRunsInAVaultOnlySessionWithoutUpgradingIt() async throws {
    let rig = try await Rig(withItem: false)
    try await rig.enable()
    await rig.session.lock()
    _ = try await rig.session.unlockWithBiometrics()
    // The device key signs the session login; the pulls use the vault key only.
    let outcome = await rig.session.sync()
    guard case .synced = outcome else { Issue.record("sync failed in a vault-only session: \(outcome)"); return }
    let full = await rig.session.hasPasswordSession
    #expect(!full)
    #expect(await rig.canList)
}

@Test func aVaultOnlySessionRefusesKeyChangesExportAndRevocationWithPasswordRequired() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    _ = try await rig.session.unlockWithBiometrics()

    await #expect(throws: UrkeyError.passwordRequired) { _ = try await rig.session.replaceRecoveryKey() }
    await #expect(throws: UrkeyError.passwordRequired) { _ = try await rig.session.exportVault() }
    await #expect(throws: UrkeyError.passwordRequired) { try await rig.session.revokeDevice("AAAAAAAAAAAAAAAAAAAAAA") }
    #expect(rig.server.stepUpChecks.isEmpty)   // nothing reached the server
    #expect(!(await rig.session.hasPasswordSession))
}

@Test func theOperationsThatTakeThePasswordUpgradeTheSessionThemselves() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    _ = try await rig.session.unlockWithBiometrics()
    let (result, _) = try await rig.session.rotateSecretKey(password: secret(password))
    let full221 = await rig.session.hasPasswordSession
    #expect(result == .applied && full221)
}

@Test func reauthenticatingUpgradesTheSessionAndAWrongPasswordLeavesItAlone() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    _ = try await rig.session.unlockWithBiometrics()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await rig.session.reauthenticate(password: secret("wrong")) }
    let open230 = await rig.session.isUnlocked, full230 = await rig.session.hasPasswordSession
    #expect(open230 && !full230)
    try await rig.session.reauthenticate(password: secret(password))
    #expect(await rig.session.hasPasswordSession)
    let (result, _) = try await rig.session.replaceRecoveryKey()
    #expect(result == .applied)

    await rig.session.lock()
    await #expect(throws: UrkeyError.locked) { try await rig.session.reauthenticate(password: secret(password)) }
}

@Test func cancellingKeepsEverythingAndThePasswordStillWorks() async throws {
    let rig = try await Rig()
    try await rig.enable()
    let wrap = try rig.storedWrap, key = rig.storedKey, profile = try rig.profile()
    await rig.session.lock()

    rig.keys.inner.failNextRead(with: .cancelled)
    #expect(try await rig.session.unlockWithBiometrics() == .cancelled)
    #expect(await rig.session.isUnlocked == false)
    #expect(try rig.storedWrap == wrap && rig.storedKey == key && rig.profile() == profile)
    #expect(await rig.session.biometricOption() == .touchID)   // the button stays

    try await rig.session.unlock(password: secret(password))   // falls back to the password
    #expect(await rig.session.hasPasswordSession)
}

@Test func aSystemLockoutKeepsEverythingAndNeverReadsTheKey() async throws {
    let rig = try await Rig()
    try await rig.enable()
    let wrap = try rig.storedWrap, key = rig.storedKey
    await rig.session.lock()

    // The system says "locked out" before any prompt.
    rig.biometric.setAvailability(.lockedOut)
    #expect(try await rig.session.unlockWithBiometrics() == .lockedOut)
    let option265 = await rig.session.biometricOption()
    #expect(rig.keys.inner.reads == 0 && option265 == nil)

    // Or while reading the key.
    rig.biometric.setAvailability(.available(.touchID))
    rig.keys.inner.failNextRead(with: .lockedOut)
    #expect(try await rig.session.unlockWithBiometrics() == .lockedOut)
    #expect(try rig.storedWrap == wrap && rig.storedKey == key && rig.profile().biometricUnlock)
}

@Test func anInvalidatedKeyTurnsTheSettingOffAndDeletesBoth() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()

    rig.keys.inner.failNextRead(with: .invalidated)   // a finger was added, or the passcode removed
    #expect(try await rig.session.unlockWithBiometrics() == .biometryChanged)
    #expect(try rig.storedWrap == nil && rig.storedKey == nil)
    #expect(try rig.profile().biometricUnlock == false && rig.profile().biometricNotAfter == nil)
    #expect(await rig.session.profile.biometricUnlock == false)
    #expect(await rig.session.isUnlocked == false)
    #expect(await rig.session.biometricOption() == nil)
    // The user turns it on again with the password.
    try await rig.session.unlock(password: secret(password))
    try await rig.session.enableBiometricUnlock(password: secret(password))
    #expect(try rig.storedWrap != nil && rig.storedKey != nil)
}

@Test func aDeadWrapIsDeletedBeforeAnyPromptAndTheSettingStaysOn() async throws {
    // Expiry (14 days), a restart, and a clock rolled far back: one outcome, no prompt (ADR 0024, L2).
    let changes: [(Rig) -> Void] = [
        { $0.time.advance(seconds: 14 * day + 1) },
        { $0.boot.set(1_790_000_500) },
        { $0.time.advance(seconds: -(14 * day + 7200)) },
    ]
    for change in changes {
        let rig = try await Rig()
        try await rig.enable()
        await rig.session.lock()
        change(rig)
        #expect(await rig.session.biometricOption() == nil)
        #expect(try rig.storedWrap == nil && rig.storedKey == nil)
        #expect(try rig.profile().biometricUnlock)   // still the user's choice: the next password unlock seals again
        #expect(try await rig.session.unlockWithBiometrics() == .passwordNeeded)
        #expect(rig.keys.inner.reads == 0)   // never prompted
    }
}

@Test func theLastValidSecondStillUnlocks() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    rig.time.advance(seconds: 14 * day)   // now == not_after
    #expect(try await rig.session.unlockWithBiometrics() == .unlocked)
}

@Test func everyFailureOfTheWrapIsOneOutcomeThatDeletesBothAfterThePrompt() async throws {
    // A tampered wrap, a wrong key and a missing wrap file all look the same from outside.
    let breakers: [(Rig) throws -> Void] = [
        { rig in
            var wrap = try #require(try rig.storedWrap)
            wrap[wrap.count - 1] ^= 0x01
            try rig.vault.writeBiometricWrap(wrap)
        },
        { rig in try rig.keys.inner.store(SecretBytes(Data(repeating: 7, count: 32)), accountId: rig.accountId) },
        { rig in try rig.vault.deleteBiometricWrap() },
    ]
    for breaker in breakers {
        let rig = try await Rig()
        try await rig.enable()
        await rig.session.lock()
        try breaker(rig)
        #expect(try await rig.session.unlockWithBiometrics() == .passwordNeeded)
        #expect(try rig.storedWrap == nil && rig.storedKey == nil)
        #expect(await rig.session.isUnlocked == false)
        #expect(try rig.profile().biometricUnlock)
        try await rig.session.unlock(password: secret(password))   // the password still works
    }
}

@Test func aVaultKeyChangeWaitingForThePasswordRefusesBiometricsWithoutDeletingAnything() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    var profile = try rig.profile()
    let account = try #require(profile.account)
    profile.pendingAccount = account
    try rig.vault.writeProfile(profile)
    let reopened = try await rig.reopen()
    #expect(await reopened.biometricOption() == nil)
    #expect(try await reopened.unlockWithBiometrics() == .passwordNeeded)
    #expect(try rig.storedWrap != nil && rig.storedKey != nil && rig.keys.inner.reads == 0)
}

@Test func aLockDuringThePromptWinsAndLeavesTheVaultLocked() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    let gate = PromptGate()
    rig.keys.hold(gate)
    let attempt = Task { try await rig.session.unlockWithBiometrics() }
    await gate.waitEntered()
    await rig.session.lock()   // the lock epoch moves while the system prompt is showing
    gate.open()
    await #expect(throws: UrkeyError.locked) { _ = try await attempt.value }
    #expect(await rig.session.isUnlocked == false)
}

// MARK: re-seal (design C-1)

@Test func everyPasswordUnlockSealsAFreshKeyAndTheOldPairStopsWorking() async throws {
    let rig = try await Rig()
    try await rig.enable()
    let firstKey = try #require(rig.storedKey), firstWrap = try #require(try rig.storedWrap)
    rig.time.advance(seconds: 3 * day)
    await rig.session.lock()

    try await rig.session.unlock(password: secret(password))
    let secondKey = try #require(rig.storedKey), secondWrap = try #require(try rig.storedWrap)
    #expect(secondKey != firstKey && secondWrap != firstWrap)
    #expect(try rig.profile().biometricNotAfter == rig.time.seconds + BiometricPolicy.retentionSeconds)   // 14 days from now

    // The new pair opens; the old key cannot open the new wrap (and the old wrap not the new key).
    await rig.session.lock()
    #expect(try await rig.session.unlockWithBiometrics() == .unlocked)
    await rig.session.lock()
    try rig.keys.inner.store(SecretBytes(firstKey), accountId: rig.accountId)
    #expect(try await rig.session.unlockWithBiometrics() == .passwordNeeded)
    #expect(try rig.storedWrap == nil && rig.storedKey == nil)   // and the failure deleted both
}

@Test func nothingIsSealedWhileTheSettingIsOff() async throws {
    let rig = try await Rig()
    await rig.session.lock()
    try await rig.session.unlock(password: secret(password))
    #expect(try rig.storedWrap == nil && rig.storedKey == nil && rig.profile().biometricUnlock == false)
}

@Test func aPasswordUnlockWithBiometricsGoneForGoodTurnsTheSettingOff() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    rig.biometric.setAvailability(.noPasscode)
    try await rig.session.unlock(password: secret(password))
    #expect(try rig.storedWrap == nil && rig.storedKey == nil && rig.profile().biometricUnlock == false)
}

@Test func upgradingABiometricSessionWithThePasswordReSealsToo() async throws {
    let rig = try await Rig()
    try await rig.enable()
    let before = try #require(rig.storedKey)
    await rig.session.lock()
    _ = try await rig.session.unlockWithBiometrics()
    #expect(rig.storedKey == before)
    try await rig.session.reauthenticate(password: secret(password))
    let wrap419 = try rig.storedWrap
    #expect(rig.storedKey != before && wrap419 != nil)
}

@Test func aBiometricUnlockedCopyOfTheSessionDoesNotClobberTheSettingWhenItWritesTheProfile() async throws {
    let rig = try await Rig()
    try await rig.enable()
    try await rig.session.confirmKit()   // the session writes its own profile copy
    let profile = try rig.profile()
    #expect(profile.biometricUnlock && profile.biometricNotAfter != nil && profile.kitConfirmed)
    try await rig.session.disableBiometricUnlock()
    try await rig.session.confirmKit()
    #expect(try rig.profile().biometricUnlock == false)
}

// MARK: key changes

@Test func keyChangesSealAgainUnderTheNewStateAndTheOldPairIsStale() async throws {
    let rig = try await Rig()
    try await rig.enable()
    var current = password
    var oldKey = try #require(rig.storedKey), oldWrap = try #require(try rig.storedWrap)

    let changes: [() async throws -> Void] = [
        { _ = try await rig.session.changePassword(current: secret(current), new: secret("a better password")); current = "a better password" },
        { _ = try await rig.session.rotateSecretKey(password: secret(current)) },
        { _ = try await rig.session.replaceRecoveryKey() },
    ]
    for change in changes {
        try await change()
        let newKey = try #require(rig.storedKey), newWrap = try #require(try rig.storedWrap)
        #expect(newKey != oldKey && newWrap != oldWrap)
        #expect(try rig.profile().biometricUnlock)

        // The new pair opens a vault-only session on the new state.
        await rig.session.lock()
        #expect(try await rig.session.unlockWithBiometrics() == .unlocked)
        #expect(await rig.itemsOpen)
        try await rig.session.reauthenticate(password: secret(current))   // a full session again (re-seals)
        oldKey = try #require(rig.storedKey)
        oldWrap = try #require(try rig.storedWrap)
    }
}

@Test func aWrapSealedBeforeAPasswordChangeCannotOpenAfterIt() async throws {
    let rig = try await Rig()
    try await rig.enable()
    let staleKey = try #require(rig.storedKey), staleWrap = try #require(try rig.storedWrap)
    _ = try await rig.session.changePassword(current: secret(password), new: secret("a better password"))
    await rig.session.lock()

    // Put the pre-change pair back: the wrap's context (the unlock salt) no longer matches.
    try rig.vault.writeBiometricWrap(staleWrap)
    try rig.keys.inner.store(SecretBytes(staleKey), accountId: rig.accountId)
    var profile = try rig.profile()
    profile.biometricNotAfter = rig.time.seconds + BiometricPolicy.retentionSeconds
    profile.biometricBootTime = 1_790_000_000
    try rig.vault.writeProfile(profile)
    let reopened = try await rig.reopen()
    #expect(try await reopened.unlockWithBiometrics() == .passwordNeeded)
    #expect(try rig.storedWrap == nil && rig.storedKey == nil)
}

@Test func aKeyChangeThatCannotSealDeletesTheStalePair() async throws {
    let rig = try await Rig()
    try await rig.enable()
    rig.biometric.setAvailability(.notEnrolled)   // biometrics vanished before the change
    _ = try await rig.session.changePassword(current: secret(password), new: secret("a better password"))
    #expect(try rig.storedWrap == nil && rig.storedKey == nil && rig.profile().biometricUnlock == false)
}

// MARK: disable, sign-out, revocation, recovery

@Test func turningItOffDeletesBothAtOnceWithoutAPassword() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    try await rig.session.disableBiometricUnlock()   // locked, no password
    #expect(try rig.storedWrap == nil && rig.storedKey == nil && rig.profile().biometricUnlock == false)
    let isOn497 = await rig.session.biometricStatus().isOn, option497 = await rig.session.biometricOption()
    #expect(!isOn497 && option497 == nil)
    try await rig.session.disableBiometricUnlock()   // idempotent
}

@Test func signOutRemovalRevocationAndRecoveryDeleteTheKeyAndTheWrap() async throws {
    // Sign out.
    let a = try await Rig()
    try await a.enable()
    try await a.session.signOut()
    let wrap506 = try a.vault.readBiometricWrap(), profile506 = try a.vault.readProfile()
    #expect(a.keys.inner.accountIds.isEmpty && wrap506 == nil && profile506 == nil)

    // Remove the account (what "Forgot your password?" and the start of a recovery do).
    let b = try await Rig()
    try await b.enable()
    try await b.session.removeLocalAccount()
    let wrap512 = try b.vault.readBiometricWrap()
    #expect(b.keys.inner.accountIds.isEmpty && wrap512 == nil)

    // Revoked by another device: the keys go, the profile says so.
    let c = try await Rig()
    try await c.enable()
    _ = await c.session.handleRevoked()
    let wrap518 = try c.vault.readBiometricWrap()
    #expect(c.keys.inner.accountIds.isEmpty && wrap518 == nil)
    #expect(try c.profile().revoked)
    #expect(await c.session.biometricOption() == nil)

    // Recovery on another device revokes this one.
    let server = FakeAccountServer()
    let d = try await Rig(server: server)
    try await d.enable()
    let kit = Device(server: server)
    let attempt = try await kit.service.beginRecovery(
        email: "alice@example.test", recoveryKeyText: secret(try await emergencyRecoveryKey(d)), deviceName: "Recovery Mac")
    _ = try await attempt.finish(newPassword: secret("a new master password"))
    await d.session.session.drop()
    #expect(await d.session.sync() == .revoked)
    _ = await d.session.handleRevoked()
    let wrap533 = try d.vault.readBiometricWrap()
    #expect(d.keys.inner.accountIds.isEmpty && wrap533 == nil)
}

/// The Recovery Key of the rig's account, from a fresh kit-bearing account creation is not possible
/// (the rig created it); replacing it shows a new one that the fake server accepts.
private func emergencyRecoveryKey(_ rig: Rig) async throws -> String {
    try await rig.session.reauthenticate(password: secret(password))
    return try await rig.session.replaceRecoveryKey().recoveryKeyText
}

// MARK: AutoFill extension

@Test func theExtensionUnlocksWithBiometricsWithoutAnyMemoryGuardOrWrite() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    let wrap = try rig.storedWrap, key = rig.storedKey, profile = try rig.profile()
    let mutations = rig.vault.mutations
    let memory = CountingMemory()   // reports 1 KiB: the password path would refuse
    let extensionSession = rig.autofill(memory: memory)

    #expect(await extensionSession.check() == nil)   // the sheet opens although memory is far too low for Argon2id
    #expect(await extensionSession.biometricOption() == .touchID)
    #expect(try await extensionSession.unlockWithBiometrics() == .unlocked)
    let found = try await extensionSession.matches(for: site, oneTimeCodeOnly: false)
    #expect(found.map(\.title) == ["Example"])
    let credential = try await extensionSession.credential(rig.itemId)
    #expect(credential.username == "alice" && credential.password == "pw-for-Example")
    await extensionSession.lock()

    #expect(memory.count.value == 0)   // the guard was not consulted anywhere on this path
    #expect(rig.vault.mutations == mutations)   // not the sync state, the profile or the wrap
    #expect(try rig.storedWrap == wrap && rig.storedKey == key && rig.profile() == profile)
    await #expect(throws: UrkeyError.locked) { _ = try await extensionSession.credential(rig.itemId) }

    // The password path on the same low memory is still refused by the guard.
    await #expect(throws: AutoFillRefusal.lowMemory) { try await extensionSession.unlock(password: secret(password)) }
}

@Test func withoutTheSettingOrWithAFailedGuardTheSheetKeepsTheMemoryRefusal() async throws {
    let rig = try await Rig()   // setting off
    await rig.session.lock()
    #expect(await rig.autofill(memory: CountingMemory()).check() == .lowMemory)
    #expect(await rig.autofill().biometricOption() == nil)
    #expect(try await rig.autofill().unlockWithBiometrics() == .passwordNeeded)
}

@Test func aSecondRequestStartsLockedAndALockWipesTheBiometricSession() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    let first = rig.autofill()
    _ = try await first.unlockWithBiometrics()
    await first.lock()
    await #expect(throws: UrkeyError.locked) { _ = try await first.matches(for: site, oneTimeCodeOnly: false) }
    let second = rig.autofill()
    await #expect(throws: UrkeyError.locked) { _ = try await second.credential(rig.itemId) }
}

@Test func theExtensionNeverWritesWhateverHappensAndMayOnlyDelete() async throws {
    // Cancel and lockout: nothing deleted, nothing written.
    let kept = try await Rig()
    try await kept.enable()
    await kept.session.lock()
    let mutations = kept.vault.mutations
    kept.keys.inner.failNextRead(with: .cancelled)
    #expect(try await kept.autofill().unlockWithBiometrics() == .cancelled)
    kept.keys.inner.failNextRead(with: .lockedOut)
    #expect(try await kept.autofill().unlockWithBiometrics() == .lockedOut)
    #expect(try kept.storedWrap != nil && kept.storedKey != nil && kept.vault.wrapDeletions == 0)

    // Every wrap failure deletes both and writes nothing; the outcome is the same for all.
    let breakers: [(Rig) throws -> Void] = [
        { rig in
            var wrap = try #require(try rig.storedWrap)
            wrap[wrap.count / 2] ^= 0x80
            try rig.vault.writeBiometricWrap(wrap)
        },
        { rig in try rig.keys.inner.store(SecretBytes(Data(repeating: 9, count: 32)), accountId: rig.accountId) },
    ]
    for breaker in breakers {
        let rig = try await Rig()
        try await rig.enable()
        await rig.session.lock()
        try breaker(rig)
        let before = rig.vault.mutations
        let session = rig.autofill()
        #expect(try await session.unlockWithBiometrics() == .passwordNeeded)
        #expect(try rig.storedWrap == nil && rig.storedKey == nil)
        #expect(rig.vault.mutations == before)   // deletion only: no write of any kind
        await #expect(throws: UrkeyError.locked) { _ = try await session.credential(rig.itemId) }
    }
    _ = mutations
}

@Test func aDeadWrapIsDeletedByTheExtensionBeforeAnyPrompt() async throws {
    let changes: [(Rig) -> Void] = [
        { $0.time.advance(seconds: 14 * day + 1) }, { $0.boot.set(1_790_000_001) },
    ]
    for change in changes {
        let rig = try await Rig()
        try await rig.enable()
        await rig.session.lock()
        change(rig)
        let before = rig.vault.mutations
        let session = rig.autofill()
        #expect(await session.biometricOption() == nil)   // the sheet shows the password field only
        #expect(try rig.storedWrap == nil && rig.storedKey == nil && rig.keys.inner.reads == 0)
        #expect(rig.vault.mutations == before)
        #expect(try await session.unlockWithBiometrics() == .passwordNeeded)
    }
}

@Test func anInvalidatedKeyIsDeletedByTheExtensionToo() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    rig.keys.inner.failNextRead(with: .invalidated)
    let before = rig.vault.mutations
    #expect(try await rig.autofill().unlockWithBiometrics() == .biometryChanged)
    #expect(try rig.storedWrap == nil && rig.storedKey == nil)
    #expect(rig.vault.mutations == before)   // the setting stays on in the profile: only the app writes it
    // The app then sees the missing wrap and asks for the password.
    #expect(await rig.session.biometricOption() == nil)
}

@Test func theExtensionRefusesLikeThePasswordPathWhenTheAppMustActFirst() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    let key = rig.storedKey
    var profile = try rig.profile()
    profile.revoked = true
    try rig.vault.writeProfile(profile)
    await #expect(throws: AutoFillRefusal.revoked) { _ = try await rig.autofill().unlockWithBiometrics() }
    profile.revoked = false
    profile.pendingAccount = profile.account
    try rig.vault.writeProfile(profile)
    await #expect(throws: AutoFillRefusal.vaultKeyChanged) { _ = try await rig.autofill().unlockWithBiometrics() }
    #expect(rig.keys.inner.reads == 0 && rig.storedKey == key)   // refused before any prompt, nothing deleted
}

@Test func closingTheSheetDuringTheBiometricPromptLeavesTheExtensionLocked() async throws {
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    let session = rig.autofill()
    let gate = PromptGate()
    rig.keys.hold(gate)
    let attempt = Task { try await session.unlockWithBiometrics() }
    await gate.waitEntered()
    await session.lock()   // the sheet was dismissed while the system prompt was showing
    gate.open()
    await #expect(throws: UrkeyError.locked) { _ = try await attempt.value }
    await #expect(throws: UrkeyError.locked) { _ = try await session.credential(rig.itemId) }
}

@Test func aLockAfterTheKeyWasOpenedStillWinsInTheExtension() async throws {
    // The same race one step later: the core is open when the sheet is dismissed.
    let rig = try await Rig()
    try await rig.enable()
    await rig.session.lock()
    let session = rig.autofill()
    await session.setAfterDerivation { await session.lock() }
    await #expect(throws: UrkeyError.locked) { _ = try await session.unlockWithBiometrics() }
    await #expect(throws: UrkeyError.locked) { _ = try await session.credential(rig.itemId) }
}

@Test func exportingARevokedDevicesChangesDoesNotSealAgain() async throws {
    let rig = try await Rig()
    try await rig.enable()
    _ = await rig.session.handleRevoked()
    _ = try await rig.session.exportUnsyncedChanges(password: secret(password))
    #expect(rig.keys.inner.accountIds.isEmpty)
    #expect(try rig.storedWrap == nil && rig.profile().biometricUnlock == false)
}
