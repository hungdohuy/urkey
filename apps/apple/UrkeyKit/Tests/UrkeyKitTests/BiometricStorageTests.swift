import Foundation
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif
import Testing
import UrkeyCore
@testable import UrkeyKit

// Biometric unlock storage (N5.4, biometric-unlock.md §3, ADR 0024). Real Rust core with the fast
// test KDF; the biometric prompt, the Keychain item and the boot time are fakes. Test data only.

private let deviceId = "AAAAAAAAAAAAAAAAAAAAAA"
private let deviceJSON = #"{"device_id":"AAAAAAAAAAAAAAAAAAAAAA","device_pk":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","name":"test","platform":"macos-app","client_version":"0.0.0"}"#
private let loginJSON = #"{"schema":1,"type":"login","title":"Example","fields":{"username":"alice","password":"test-only-pw","urls":[{"url":"https://example.com","label":"website"}]}}"#

private let t0: UInt64 = 1_800_000_000
private let boot0: UInt64 = 1_790_000_000
private let day: UInt64 = 86_400

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: UInt64
    init(_ seconds: UInt64) { self.seconds = seconds }
    func set(_ value: UInt64) { lock.withLock { seconds = value } }
    var date: Date { lock.withLock { Date(timeIntervalSince1970: TimeInterval(seconds)) } }
}

/// One signed-in device: a real core holding an account state, with the stores around it.
private struct Rig {
    let actor: CoreActor
    let vault: InMemoryVaultStore
    let keys = InMemoryBiometricKeyStore()
    let boot = FixedBootTime(boot0)
    let clock = Clock(t0)
    let accountId: String

    var storage: BiometricUnlockStorage {
        let clock = clock
        return BiometricUnlockStorage(vault: vault, keys: keys, bootTime: boot, now: { clock.date })
    }

    init(vault: InMemoryVaultStore = InMemoryVaultStore()) throws {
        let core = Core(deviceId: deviceId)
        let created = try core.createAccount(
            email: "bio@example.test", password: Data("test-only password".utf8), deviceJson: deviceJSON,
            fastKdf: true)
        let requestObject = try JSONSerialization.jsonObject(with: Data(created.requestJson.utf8))
        let request = try #require(requestObject as? [String: Any])
        var text = try #require(request["payload"] as? String)
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        let payload = try #require(Data(base64Encoded: text))
        let stateObject = try JSONSerialization.jsonObject(with: payload)
        var state = try #require(stateObject as? [String: Any])
        state["keyset_version"] = 1
        state["vault_seq"] = 0
        state["min_client_version"] = "0.0.0"
        let stateJSON = String(decoding: try JSONSerialization.data(withJSONObject: state), as: UTF8.self)
        try core.setAccount(accountJson: stateJSON)
        accountId = try #require(state["account_id"] as? String)
        self.vault = vault
        actor = CoreActor(core: core, store: vault)
        try vault.writeProfile(
            Profile(accountId: accountId, email: "bio@example.test", deviceId: deviceId, deviceName: "Test Mac",
                    apiOrigin: "http://localhost:8787"))
    }

    /// Password-session seal and store, as "turn on biometric unlock" will do.
    @discardableResult
    func enable() async throws -> BiometricSealResult {
        let seal = try await actor.sealBiometric(now: clock.date, bootTime: boot0)
        try storage.save(seal, accountId: accountId)
        return seal
    }

    func profile() throws -> Profile {
        let found = try vault.readProfile()
        return try #require(found)
    }
    var wrapPresent: Bool { get throws { try vault.readBiometricWrap() != nil } }
    var keyPresent: Bool { get throws { try keys.exists(accountId: accountId) } }
}

private func tempDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("urkey-bio-\(UUID().uuidString)", isDirectory: true)
}

private func permissions(_ url: URL) throws -> Int {
    (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? -1) & 0o777
}

// MARK: files and profile

@Test func theWrapFileIsWrittenAtomicallyWithOwnerOnlyPermissions() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileVaultStore(directory: dir)
    #expect(try store.readBiometricWrap() == nil)
    try store.deleteBiometricWrap()   // nothing to delete is fine

    let first = Data(repeating: 0xAB, count: 4096)
    try store.writeBiometricWrap(first)
    let url = dir.appendingPathComponent("biometric-unlock.bin")
    #expect(try store.readBiometricWrap() == first)
    #expect(try permissions(url) == 0o600)
    #expect(try permissions(dir) == 0o700)

    let second = Data([1, 2, 3])
    try store.writeBiometricWrap(second)   // replaced whole, never a mix of old and new
    #expect(try store.readBiometricWrap() == second)
    #expect(try permissions(url) == 0o600)
    // No temp file is left behind by the atomic replace.
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["biometric-unlock.bin"])

    try store.writeProfile(Profile(accountId: "A", email: "e", deviceId: "D", deviceName: "n", apiOrigin: "o"))
    try store.deleteBiometricWrap()
    #expect(try store.readBiometricWrap() == nil && store.readProfile() != nil)
    try store.writeBiometricWrap(second)
    try store.deleteAll()   // sign-out removes the wrap too
    #expect(try store.readBiometricWrap() == nil && store.readProfile() == nil)
}

@Test func theProfileKeepsTheBiometricFieldsAndDecodesWithoutThem() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileVaultStore(directory: dir)

    // An older file has none of the three fields: off, no copy, version still 1.
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let old = #"{"version":1,"account_id":"A","email":"e","device_id":"D","device_name":"n","api_origin":"o","kit_confirmed":true,"needs_secret_key":false}"#
    try Data(old.utf8).write(to: dir.appendingPathComponent("profile.json"))
    let decoded = try #require(try store.readProfile())
    #expect(decoded.version == 1 && !decoded.biometricUnlock)
    #expect(decoded.biometricNotAfter == nil && decoded.biometricBootTime == nil)

    var profile = decoded
    profile.biometricUnlock = true
    profile.biometricNotAfter = 1_801_209_600
    profile.biometricBootTime = 1_790_000_000
    try store.writeProfile(profile)
    #expect(try store.readProfile() == profile)
    let raw = try String(contentsOf: dir.appendingPathComponent("profile.json"), encoding: .utf8)
    for key in ["\"biometric_unlock\":true", "\"biometric_not_after\":1801209600", "\"biometric_boot_time\":1790000000", "\"version\":1"] {
        #expect(raw.contains(key), "\(key)")
    }
    // Nothing secret is in the profile: only the flag and two public numbers.
    profile.biometricUnlock = false
    profile.biometricNotAfter = nil
    profile.biometricBootTime = nil
    try store.writeProfile(profile)
    let off = try String(contentsOf: dir.appendingPathComponent("profile.json"), encoding: .utf8)
    #expect(off.contains("\"biometric_unlock\":false") && !off.contains("biometric_not_after"))
}

@Test func theAutoFillStoreReadsAndDeletesTheWrapButNeverWritesIt() throws {
    let base = InMemoryVaultStore()
    try base.writeBiometricWrap(Data([9]))
    let readOnly = ReadOnlyVaultStore(base)
    #expect(try readOnly.readBiometricWrap() == Data([9]))
    #expect(throws: UrkeyError.invalid("read-only")) { try readOnly.writeBiometricWrap(Data([1])) }
    #expect(try base.readBiometricWrap() == Data([9]))
    try readOnly.deleteBiometricWrap()   // ADR 0024: the extension may delete
    #expect(try base.readBiometricWrap() == nil)
    #expect(throws: UrkeyError.invalid("read-only")) { try readOnly.deleteAll() }
}

@Test func theFakeKeyStoreStoresReadsAndDeletes() async throws {
    let keys = InMemoryBiometricKeyStore()
    #expect(try !keys.exists(accountId: "A"))
    try keys.store(SecretBytes(Data([1, 2, 3])), accountId: "A")
    #expect(try keys.exists(accountId: "A"))
    #expect(try await keys.read(accountId: "A", reason: "x").withData { $0 } == Data([1, 2, 3]))
    try keys.store(SecretBytes(Data([4])), accountId: "A")   // replaced
    #expect(try await keys.read(accountId: "A", reason: "x").withData { $0 } == Data([4]))
    try keys.delete(accountId: "A")
    try keys.delete(accountId: "A")   // missing is fine
    await #expect(throws: BiometricError.invalidated) { try await keys.read(accountId: "A", reason: "x") }
}

@Test func theSystemBootTimeIsAPlausibleUnixTime() throws {
    let boot = try SystemBootTime().bootTimeUnixSeconds()
    #expect(boot > 1_500_000_000 && boot <= UInt64(Date().timeIntervalSince1970) + 5)
    #expect(try boot == SystemBootTime().bootTimeUnixSeconds(), "stable between two reads")
}

@Test func theBiometricKeychainAccountNameFollowsTheNamingScheme() {
    #expect(KeychainBiometricKeyStore.account("ACCT") == "buk:ACCT")
    #expect(KeychainBiometricKeyStore.defaultService == "dev.urkey.app")
}

// MARK: the core side (CoreActor wrappers)

@Test func sealLockUnlockRoundTripThroughTheActor() async throws {
    let rig = try Rig()
    let id = try await rig.actor.save(
        id: nil, item: try JSONDecoder().decode(EditableItem.self, from: Data(loginJSON.utf8)), now: Date())
    let hadPassword = await rig.actor.hasPasswordSession
    #expect(hadPassword)
    let seal = try await rig.actor.sealBiometric(now: rig.clock.date, bootTime: boot0)
    #expect(seal.unlockKey.count == 32 && !seal.wrap.isEmpty)
    #expect(seal.notAfter == t0 + 14 * day && seal.bootTime == boot0)
    await rig.actor.lock()
    let lockedHasPassword = await rig.actor.hasPasswordSession
    #expect(!lockedHasPassword)

    try await rig.actor.unlockBiometric(
        key: seal.unlockKey, wrap: seal.wrap, now: rig.clock.date.addingTimeInterval(TimeInterval(day)), bootTime: boot0)
    let (unlocked, password) = (await rig.actor.isUnlocked, await rig.actor.hasPasswordSession)
    #expect(unlocked && !password)
    #expect(try await rig.actor.reveal(id, .password) == "test-only-pw")
    // A vault-only session says `passwordRequired` (plain, no secret) for what needs the password.
    await #expect(throws: UrkeyError.passwordRequired) { try await rig.actor.exportVault(now: Date()) }
    await #expect(throws: UrkeyError.passwordRequired) {
        try await rig.actor.sealBiometric(now: rig.clock.date, bootTime: boot0)
    }
    await #expect(throws: UrkeyError.passwordRequired) {
        try await rig.actor.preparePasswordChange(newPassword: SecretBytes(utf8: "x"))
    }
    let stillUnlocked = await rig.actor.isUnlocked
    #expect(stillUnlocked, "a refusal leaves the session as it was")
}

@Test func theSealedExpiryMatchesThePreCheckCopyAndEveryFailureIsOneError() async throws {
    let rig = try Rig()
    let seal = try await rig.actor.sealBiometric(now: rig.clock.date, bootTime: boot0)
    await rig.actor.lock()
    let key = seal.unlockKey, wrap = seal.wrap
    func at(_ seconds: UInt64, boot: UInt64 = boot0, key: SecretBytes = key) async throws {
        try await rig.actor.unlockBiometric(
            key: key, wrap: wrap, now: Date(timeIntervalSince1970: TimeInterval(seconds)), bootTime: boot)
    }
    // The copy's not_after is exactly the sealed one: the last accepted second is the copy.
    await #expect(throws: UrkeyError.couldNotUnlock) { try await at(seal.notAfter + 1) }
    await #expect(throws: UrkeyError.couldNotUnlock) { try await at(t0, boot: boot0 + 1) }
    await #expect(throws: UrkeyError.couldNotUnlock) { try await at(t0, key: SecretBytes(Data(repeating: 1, count: 32))) }
    await #expect(throws: UrkeyError.couldNotUnlock) { try await at(t0, key: SecretBytes(Data(repeating: 1, count: 31))) }
    let stillLocked = await rig.actor.isUnlocked
    #expect(!stillLocked)
    try await at(seal.notAfter)
    let opened = await rig.actor.isUnlocked
    #expect(opened)
}

// MARK: save

@Test func enablingStoresTheWrapTheKeyAndTheProfileCopy() async throws {
    let rig = try Rig()
    let seal = try await rig.enable()
    #expect(try rig.wrapPresent && rig.keyPresent)
    #expect(try rig.vault.readBiometricWrap() == seal.wrap)
    #expect(rig.keys.storedKey(accountId: rig.accountId)?.count == 32)
    let profile = try rig.profile()
    #expect(profile.biometricUnlock && profile.biometricNotAfter == t0 + 14 * day && profile.biometricBootTime == boot0)
}

@Test func aFailedSaveLeavesNothingBehind() async throws {
    struct FailingKeys: BiometricKeyStore {
        func store(_ key: SecretBytes, accountId: String) throws { throw BiometricError.failed(-1) }
        func read(accountId: String, reason: String) async throws -> SecretBytes { throw BiometricError.failed(-1) }
        func exists(accountId: String) throws -> Bool { false }
        func delete(accountId: String) throws {}
    }
    let rig = try Rig()
    let seal = try await rig.actor.sealBiometric(now: rig.clock.date, bootTime: boot0)
    let storage = BiometricUnlockStorage(vault: rig.vault, keys: FailingKeys(), bootTime: rig.boot)
    #expect(throws: BiometricError.failed(-1)) { try storage.save(seal, accountId: rig.accountId) }
    #expect(try !rig.wrapPresent)
    #expect(try !rig.profile().biometricUnlock)
}

// MARK: begin: what is deleted and what is not (ADR 0024, C-3)

@Test func aGoodWrapReadsTheKeyOnceAndUnlocksTheCore() async throws {
    let rig = try Rig()
    try await rig.enable()
    await rig.actor.lock()
    guard case .ready(let key, let wrap) = try await rig.storage.begin(accountId: rig.accountId, reason: "Unlock UrKey")
    else { Issue.record("expected ready"); return }
    #expect(rig.keys.reads == 1)
    try await rig.actor.unlockBiometric(key: key, wrap: wrap, now: rig.clock.date, bootTime: boot0)
    let (unlocked, password) = (await rig.actor.isUnlocked, await rig.actor.hasPasswordSession)
    #expect(unlocked && !password)
    #expect(try rig.wrapPresent && rig.keyPresent && rig.profile().biometricUnlock)
}

@Test func aCancelAndASystemLockoutDeleteNothing() async throws {
    let rig = try Rig()
    try await rig.enable()
    for (error, expected) in [(BiometricError.cancelled, "cancelled"), (.lockedOut, "lockedOut"), (.unavailable, "unavailable")] {
        rig.keys.failNextRead(with: error)
        let attempt = try await rig.storage.begin(accountId: rig.accountId, reason: "x")
        switch (attempt, expected) {
        case (.cancelled, "cancelled"), (.lockedOut, "lockedOut"), (.unavailable, "unavailable"): break
        default: Issue.record("\(expected): got \(attempt)")
        }
        #expect(try rig.wrapPresent && rig.keyPresent, "\(expected) must not delete")
        #expect(try rig.profile().biometricUnlock && rig.profile().biometricNotAfter != nil, "\(expected) keeps the setting")
    }
}

@Test func anUnreadableKeyDeletesBothAndTurnsTheSettingOff() async throws {
    let rig = try Rig()
    try await rig.enable()
    rig.keys.failNextRead(with: .invalidated)   // enrolment changed or passcode removed
    guard case .biometryChanged = try await rig.storage.begin(accountId: rig.accountId, reason: "x")
    else { Issue.record("expected biometryChanged"); return }
    #expect(try !rig.wrapPresent && !rig.keyPresent)
    let profile = try rig.profile()
    #expect(!profile.biometricUnlock && profile.biometricNotAfter == nil && profile.biometricBootTime == nil)
}

@Test func aFailedUnwrapDeletesTheKeyAndTheWrapButKeepsTheSetting() async throws {
    let rig = try Rig()
    try await rig.enable()
    await rig.actor.lock()
    // The pre-check copy is a hint only: tamper with it so a dead wrap still reaches the core.
    var profile = try rig.profile()
    profile.biometricNotAfter = t0 + 28 * day
    try rig.vault.writeProfile(profile)
    rig.clock.set(t0 + 15 * day)   // really expired
    guard case .ready(let key, let wrap) = try await rig.storage.begin(accountId: rig.accountId, reason: "x")
    else { Issue.record("a tampered copy must not block the real check"); return }
    await #expect(throws: UrkeyError.couldNotUnlock) {
        try await rig.actor.unlockBiometric(key: key, wrap: wrap, now: rig.clock.date, bootTime: boot0)
    }
    let unlockedByTamper = await rig.actor.isUnlocked
    #expect(!unlockedByTamper, "the tampered copy never unlocks")
    try rig.storage.failed(accountId: rig.accountId)
    #expect(try !rig.wrapPresent && !rig.keyPresent)
    let after = try rig.profile()
    #expect(after.biometricUnlock, "the setting outlives the wrap: the next password unlock re-seals")
    #expect(after.biometricNotAfter == nil && after.biometricBootTime == nil)
}

// MARK: pre-check (L2)

private func expectPasswordNeeded(_ rig: Rig, _ why: String) async throws {
    let before = rig.keys.reads
    guard case .passwordNeeded = try await rig.storage.begin(accountId: rig.accountId, reason: "x")
    else { Issue.record("\(why): expected passwordNeeded"); return }
    #expect(rig.keys.reads == before, "\(why): no biometric prompt may be shown")
    #expect(try !rig.wrapPresent && !rig.keyPresent, "\(why): both deleted")
    let profile = try rig.profile()
    #expect(profile.biometricUnlock, "\(why): the setting stays on")
    #expect(profile.biometricNotAfter == nil && profile.biometricBootTime == nil, "\(why): copy cleared")
}

@Test func anExpiredCopySkipsThePromptAndDeletesBoth() async throws {
    let rig = try Rig()
    try await rig.enable()
    rig.clock.set(t0 + 14 * day + 1)
    try await expectPasswordNeeded(rig, "expired")
}

@Test func aRestartSkipsThePromptAndDeletesBoth() async throws {
    let rig = try Rig()
    try await rig.enable()
    rig.boot.set(boot0 + 1)
    try await expectPasswordNeeded(rig, "restarted")
}

@Test func aRolledBackClockSkipsThePromptAndDeletesBoth() async throws {
    let rig = try Rig()
    try await rig.enable()
    rig.clock.set(t0 - 3601)   // more than one hour before the seal
    try await expectPasswordNeeded(rig, "rolled back")
}

@Test func aLostWrapFileSkipsThePrompt() async throws {
    let rig = try Rig()
    try await rig.enable()
    try rig.vault.deleteBiometricWrap()
    try await expectPasswordNeeded(rig, "wrap lost")
}

@Test func theBoundariesOfThePreCheckStillPrompt() async throws {
    let rig = try Rig()
    try await rig.enable()
    for now in [t0 + 14 * day, t0, t0 - 3600] {   // last valid second, seal time, allowed skew
        rig.clock.set(now)
        guard case .ready = try await rig.storage.begin(accountId: rig.accountId, reason: "x")
        else { Issue.record("expected ready at \(now)"); return }
    }
    #expect(try rig.wrapPresent && rig.keyPresent)
}

@Test func aSettingThatIsOffAsksForThePasswordAndTouchesNothing() async throws {
    let rig = try Rig()
    guard case .off = try await rig.storage.begin(accountId: rig.accountId, reason: "x") else {
        Issue.record("expected off"); return
    }
    #expect(rig.keys.reads == 0)
}

@Test func anUnreadableBootTimeIsNotAWrapFailure() async throws {
    let rig = try Rig()
    try await rig.enable()
    rig.boot.setFailing(true)
    guard case .passwordNeeded = try await rig.storage.begin(accountId: rig.accountId, reason: "x") else {
        Issue.record("expected passwordNeeded"); return
    }
    #expect(try rig.wrapPresent && rig.keyPresent && rig.keys.reads == 0)
}

@Test func disablingDeletesBothAndClearsTheSetting() async throws {
    let rig = try Rig()
    try await rig.enable()
    try rig.storage.disable(accountId: rig.accountId)
    #expect(try !rig.wrapPresent && !rig.keyPresent && !rig.profile().biometricUnlock)
}

@Test func theExtensionsReadOnlyStoreCanStillDeleteOnAFailure() async throws {
    let rig = try Rig()
    try await rig.enable()
    let extensionStorage = BiometricUnlockStorage(
        vault: ReadOnlyVaultStore(rig.vault), keys: rig.keys, bootTime: rig.boot, now: { rig.clock.date })
    rig.clock.set(t0 + 15 * day)
    guard case .passwordNeeded = try await extensionStorage.begin(accountId: rig.accountId, reason: "x") else {
        Issue.record("expected passwordNeeded"); return
    }
    #expect(try !rig.wrapPresent && !rig.keyPresent, "the extension deleted both")
    #expect(try rig.profile().biometricUnlock, "and wrote nothing")
}

@Test func theFakesDoWhatTheyAreToldAndTheEnvironmentDefaultsToUnavailable() async throws {
    let fake = FakeBiometric(availability: .available(.faceID))
    #expect(fake.availability().kind == .faceID)
    try await fake.evaluate(reason: "x")
    fake.setOutcome(.cancelled)
    await #expect(throws: BiometricError.cancelled) { try await fake.evaluate(reason: "x") }
    #expect(fake.evaluations == 2)
    fake.setAvailability(.lockedOut)
    #expect(fake.availability() == .lockedOut && fake.availability().kind == nil)

    let env = UrkeyEnvironment(
        secrets: InMemorySecretStore(), vault: InMemoryVaultStore(), transport: FakeTransport(),
        apiOrigin: "http://localhost", clientVersion: "0.0.0")
    #expect(env.biometrics.availability() == .unavailable)
    #expect(throws: BiometricError.unavailable) { try env.biometricKeys.store(SecretBytes(Data([1])), accountId: "A") }
    await #expect(throws: BiometricError.unavailable) { try await env.biometricKeys.read(accountId: "A", reason: "x") }
    try env.biometricKeys.delete(accountId: "A")
}

@Test func onlyABuildThatCanNeverUnlockWithBiometricsHidesTheSwitch() {
    #expect(UnavailableBiometrics(.notInThisBuild).availability() == .notInThisBuild)
    #expect(BiometricAvailability.notInThisBuild.kind == nil)
    #expect(!BiometricStatus(availability: .notInThisBuild, isOn: false).offersSwitch)
    for other in [BiometricAvailability.available(.touchID), .notEnrolled, .lockedOut, .noPasscode, .unavailable] {
        #expect(BiometricStatus(availability: other, isOn: false).offersSwitch)
    }
    // Switched on by another build: it can still be turned off.
    #expect(BiometricStatus(availability: .notInThisBuild, isOn: true).offersSwitch)
}

/// A refused face, a cancel and "Use Password" are all one thing to the lock screen: still locked, nothing
/// deleted. Never `invalidated`, which would delete the key on a wrong face.
@Test func aRefusedOrCancelledBiometricNeverInvalidatesTheKey() {
    #if canImport(LocalAuthentication)
    for code: LAError.Code in [.userCancel, .userFallback, .systemCancel, .appCancel, .authenticationFailed] {
        #expect(KeychainBiometricKeyStore.evaluateError(LAError(code)) == .cancelled)
    }
    #expect(KeychainBiometricKeyStore.evaluateError(LAError(.biometryLockout)) == .lockedOut)
    #expect(KeychainBiometricKeyStore.evaluateError(LAError(.biometryNotEnrolled)) == .unavailable)
    #endif
}
