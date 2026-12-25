import Foundation
import Testing
@testable import UrkeyKit

// A vault on this device only (ADR 0027 §7). Real Rust core (fast KDF). Test data only. The fake server is
// connected in every test and must never be asked anything.

/// Records every write of the two stores in order, so a test can stop "the app" after any of them.
private final class Journal: @unchecked Sendable {
    enum Entry { case profile(Profile), secret(SecretName, Data) }
    private let lock = NSLock()
    private var list: [Entry] = []
    func add(_ e: Entry) { lock.withLock { list.append(e) } }
    var entries: [Entry] { lock.withLock { list } }
}

private final class JournaledVault: VaultStore, @unchecked Sendable {
    let base = InMemoryVaultStore()
    let journal: Journal
    /// Fails the write whose turn has come (0 = the next one).
    var failWrite: Int?
    init(_ journal: Journal) { self.journal = journal }

    func readSync() throws -> String? { try base.readSync() }
    func writeSync(_ json: String) throws { try base.writeSync(json) }
    func readProfile() throws -> Profile? { try base.readProfile() }
    func writeProfile(_ profile: Profile) throws {
        if let n = failWrite {
            failWrite = n == 0 ? nil : n - 1
            if n == 0 { throw UrkeyError.invalid("storage") }
        }
        try base.writeProfile(profile)
        journal.add(.profile(profile))
    }
    func readBiometricWrap() throws -> Data? { try base.readBiometricWrap() }
    func writeBiometricWrap(_ wrap: Data) throws { try base.writeBiometricWrap(wrap) }
    func deleteBiometricWrap() throws { try base.deleteBiometricWrap() }
    func deleteAll() throws { try base.deleteAll() }
}

private final class JournaledSecrets: SecretStore, @unchecked Sendable {
    let base = InMemorySecretStore()
    let journal: Journal
    var failNext = false
    init(_ journal: Journal) { self.journal = journal }

    func read(_ name: SecretName) throws -> SecretBytes? { try base.read(name) }
    func write(_ name: SecretName, _ value: SecretBytes) throws {
        if failNext {
            failNext = false
            try base.delete(name)   // the Keychain store deletes first, so a failed write loses the old value
            throw UrkeyError.invalid("storage")
        }
        try base.write(name, value)
        journal.add(.secret(name, value.withData { Data(Array($0)) }))   // a copy: the original is wiped
    }
    func delete(_ name: SecretName) throws { try base.delete(name) }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_798_200_000)
    var now: Date { lock.withLock { value } }
    func advance(days: Double) { lock.withLock { value += days * 86_400 } }
}

private struct Mac {
    let journal = Journal()
    let vault: JournaledVault
    let secrets: JournaledSecrets
    let transport = FakeAccountServer().transport
    let time = TestClock()
    let environment: UrkeyEnvironment

    init() {
        vault = JournaledVault(journal)
        secrets = JournaledSecrets(journal)
        let time = time
        environment = UrkeyEnvironment(
            secrets: secrets, vault: vault, transport: transport, now: { time.now },
            apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true, throttle: .inMemory())
    }

    var service: AccountService { AccountService(environment: environment) }

    /// A new vault with one item, "Example".
    func create() async throws -> (session: VaultSession, kit: EmergencyKit) {
        let made = try await service.createDeviceOnlyVault(password: secret(password), deviceName: "Test Mac")
        _ = try await made.session.core.save(id: nil, item: item("Example"), now: time.now)
        return made
    }

    /// Opens the saved vault as after a restart.
    func reopen() async throws -> VaultSession { try #require(try await VaultSession.open(environment: environment)) }
}

private func item(_ title: String) -> EditableItem {
    EditableItem(document: .object([
        "schema": .number(1), "type": .string("login"), "title": .string(title),
        "fields": .object(["username": .string("alice"), "password": .string("test-only-pw")]),
    ]))
}

private func titles(_ session: VaultSession) async throws -> [String] {
    try await session.core.listItems().map(\.title).sorted()
}

private let newPassword = "a new test-only password"

@Test func aDeviceOnlyVaultWorksWithoutEverContactingAServer() async throws {
    let mac = Mac()
    let (session, kit) = try await mac.create()
    #expect(kit.secretKeyText.hasPrefix("UK1-") && kit.recoveryKeyText.hasPrefix("UKR1-"))
    let profile = await session.profile
    #expect(profile.isDeviceOnly && profile.version == Profile.deviceOnlyVersion)
    #expect(profile.email.isEmpty && profile.apiOrigin.isEmpty && !profile.kitConfirmed)

    guard case .synced(let counts, needsSecretKey: false) = await session.sync() else { Issue.record("sync"); return }
    #expect(counts.pending == 0)
    try await session.confirmKit()
    #expect(try await session.changePassword(current: secret(password), new: secret(newPassword)) == .applied)
    _ = try await session.rotateSecretKey(password: secret(newPassword))
    _ = try await session.replaceRecoveryKey()
    _ = try await session.exportVault()

    // What only a server can do is refused, not attempted.
    await #expect(throws: UrkeyError.noServer) { _ = try await session.devices() }
    await #expect(throws: UrkeyError.noServer) { try await session.revokeDevice("X") }
    await #expect(throws: UrkeyError.noServer) { try await session.renameDevice("X", to: "Y") }
    await #expect(throws: UrkeyError.noServer) { try await session.refreshAccount() }
    await #expect(throws: UrkeyError.noServer) { try await session.reregister() }
    await #expect(throws: UrkeyError.noServer) { _ = try await session.rotateVaultKey(password: secret(newPassword)) }
    await #expect(throws: (any Error).self) { _ = try await session.session.send("GET", "/v1/account") }
    await session.lock()

    let again = try await mac.reopen()
    #expect(again.isDeviceOnly)
    await #expect(throws: UrkeyError.couldNotUnlock) { try await again.unlock(password: secret(password)) }
    try await again.unlock(password: secret(newPassword))
    #expect(try await titles(again) == ["Example"])
    try await again.signOut()
    #expect(try mac.vault.readProfile() == nil && mac.secrets.base.names.isEmpty)
    #expect(mac.transport.requests.isEmpty)
}

@Test func theFilesOfADeviceOnlyVaultHoldNoSecret() async throws {
    let mac = Mac()
    let (_, kit) = try await mac.create()
    let profile = String(decoding: try JSONEncoder().encode(try #require(try mac.vault.readProfile())), as: UTF8.self)
    let files = profile + (try #require(try mac.vault.readSync()))
    let stored = mac.journal.entries.compactMap { if case .secret(_, let d) = $0 { B64URL.encode(d) } else { nil } }
    for text in [kit.secretKeyText, kit.recoveryKeyText, password, "Example", "test-only-pw"] + stored {
        #expect(!files.contains(text))
    }
}

@Test func aDeviceOnlyProfileRoundTripsAndAnOlderAppRefusesIt() throws {
    let profile = Profile(
        accountId: "A", email: "", deviceId: "D", deviceName: "Mac", apiOrigin: "", account: .object([:]),
        storage: .device, recoveryEnv: "ENV")
    let data = try JSONEncoder().encode(profile)
    #expect(try JSONDecoder().decode(Profile.self, from: data) == profile)
    #expect(String(decoding: data, as: UTF8.self).contains("\"version\":2"))
    // Damaged: marked as one kind with the version of the other, or without its recovery envelope.
    let text = String(decoding: data, as: UTF8.self)
    for bad in [text.replacingOccurrences(of: "\"version\":2", with: "\"version\":1"),
                text.replacingOccurrences(of: "\"recovery_env\":\"ENV\"", with: "\"x\":1")] {
        #expect(bad != text)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Profile.self, from: Data(bad.utf8)) }
    }
}

// MARK: nothing replaces or removes the only copy

@Test func noOtherSetupStartsWhileAVaultIsSaved() async throws {
    let mac = Mac()
    _ = try await mac.create()
    let before = try mac.vault.readProfile()
    let s = mac.service
    await #expect(throws: UrkeyError.vaultExists) { _ = try await s.createDeviceOnlyVault(password: secret(password), deviceName: "M") }
    await #expect(throws: UrkeyError.vaultExists) { _ = try await s.createAccount(email: "a@example.test", password: secret(password), deviceName: "M") }
    await #expect(throws: UrkeyError.vaultExists) {
        _ = try await s.signIn(email: "a@example.test", password: secret(password), secretKeyText: secret("UK1-X"), deviceName: "M")
    }
    await #expect(throws: UrkeyError.vaultExists) {
        _ = try await s.beginRecovery(email: "a@example.test", recoveryKeyText: secret("UKR1-X"), deviceName: "M")
    }
    await #expect(throws: UrkeyError.vaultExists) { try await LiveAccounts(environment: mac.environment).discardUnreadableVault() }
    #expect(try mac.vault.readProfile() == before && mac.transport.requests.isEmpty)
    let again = try await mac.reopen()
    try await again.unlock(password: secret(password))
    #expect(try await titles(again) == ["Example"])
}

@Test func anUnreadableVaultIsNotReplacedEither() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("profile.json")
    try Data(#"{"version":99}"#.utf8).write(to: file)
    let environment = UrkeyEnvironment(
        secrets: InMemorySecretStore(), vault: FileVaultStore(directory: directory), transport: FakeAccountServer().transport,
        apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true, throttle: .inMemory())
    await #expect(throws: UrkeyError.vaultExists) {
        _ = try await AccountService(environment: environment).createDeviceOnlyVault(password: secret(password), deviceName: "M")
    }
    #expect(FileManager.default.fileExists(atPath: file.path))
    try await LiveAccounts(environment: environment).discardUnreadableVault()   // only when the user asks
    #expect(!FileManager.default.fileExists(atPath: file.path))
}

@Test func aFailedSetupLeavesNothingBehind() async throws {
    let mac = Mac()
    mac.vault.failWrite = 0
    await #expect(throws: UrkeyError.invalid("storage")) {
        _ = try await mac.service.createDeviceOnlyVault(password: secret(password), deviceName: "M")
    }
    #expect(mac.secrets.base.names.isEmpty)
    #expect(try mac.vault.readSync() == nil)
}

// MARK: recovery

@Test func aForgottenPasswordIsRecoveredOnTheDeviceWithEveryItem() async throws {
    let mac = Mac()
    let (first, kit) = try await mac.create()
    await first.lock()
    let session = try await mac.reopen()
    let before = try mac.vault.readProfile()

    await #expect(throws: UrkeyError.invalid("recovery key")) {   // a well-formed key of another vault
        let (_, other) = try await Mac().create()
        try await session.beginDeviceOnlyRecovery(recoveryKeyText: secret(other.recoveryKeyText))
    }
    // Giving up changes nothing.
    let given = try await session.beginRecoveryHere(recoveryKeyText: secret(kit.recoveryKeyText))
    await given.cancel()
    #expect(try mac.vault.readProfile() == before)
    try await session.unlock(password: secret(password))
    await session.lock()

    let attempt = try await session.beginRecoveryHere(recoveryKeyText: secret(kit.recoveryKeyText))
    let done = try await attempt.finish(newPassword: secret(newPassword))
    #expect(done.kit.secretKeyText != kit.secretKeyText && done.kit.recoveryKeyText != kit.recoveryKeyText)
    #expect(try await titles(session) == ["Example"])
    await session.lock()

    let again = try await mac.reopen()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await again.unlock(password: secret(password)) }
    await #expect(throws: UrkeyError.invalid("recovery key")) {
        try await again.beginDeviceOnlyRecovery(recoveryKeyText: secret(kit.recoveryKeyText))
    }
    try await again.unlock(password: secret(newPassword))
    #expect(try await titles(again) == ["Example"])
    #expect(mac.transport.requests.isEmpty)
}

// MARK: interrupted key changes

/// Stops the app after every single write of a key change and starts it again from what was stored: the
/// vault must open with the old or the new password, and a Recovery Key the user holds must work.
@Test(arguments: [false, true]) func aKeyChangeInterruptedAnywhereStillOpens(recovery: Bool) async throws {
    let mac = Mac()
    let (session, kit) = try await mac.create()
    try await session.confirmKit()
    let start = mac.journal.entries.count
    if recovery {
        await session.lock()
        _ = try await session.beginRecoveryHere(recoveryKeyText: secret(kit.recoveryKeyText)).finish(newPassword: secret(newPassword))
    } else {
        _ = try await session.rotateSecretKey(password: secret(password))
    }
    let sync = try #require(try mac.vault.readSync())
    let entries = mac.journal.entries
    #expect(entries.count >= start + 3)   // waiting, Secret Key, promoted

    for stop in start...entries.count {
        let after = Mac()
        try after.vault.base.writeSync(sync)
        for entry in entries.prefix(stop) {
            switch entry {
            case .profile(let p): try after.vault.base.writeProfile(p)
            case .secret(let name, let data): try after.secrets.base.write(name, SecretBytes(data))
            }
        }
        let opened = try await after.reopen()
        do {
            try await opened.unlock(password: secret(password))
        } catch UrkeyError.couldNotUnlock {
            try await opened.unlock(password: secret(newPassword))
        }
        #expect(try await titles(opened) == ["Example"], "stopped after write \(stop)")
        let settled = try #require(try after.vault.readProfile())
        #expect(settled.nextKeys == nil)
        // Settled for good: a further restart opens the same way, and a new kit can be made.
        _ = try await opened.replaceRecoveryKey()
    }

    // Stopped between the two stores, the old Recovery Key still recovers the vault.
    let between = Mac()
    try between.vault.base.writeSync(sync)
    for entry in entries.prefix(start + 2) {
        switch entry {
        case .profile(let p): try between.vault.base.writeProfile(p)
        case .secret(let name, let data): try between.secrets.base.write(name, SecretBytes(data))
        }
    }
    let lost = try await between.reopen()
    _ = try await lost.beginRecoveryHere(recoveryKeyText: secret(kit.recoveryKeyText)).finish(newPassword: secret("third test password"))
    #expect(try await titles(lost) == ["Example"])
}

@Test func aFailedKeychainWriteKeepsTheOldSecretKey() async throws {
    let mac = Mac()
    let (session, _) = try await mac.create()
    let before = try mac.vault.readProfile()
    mac.secrets.failNext = true
    await #expect(throws: UrkeyError.invalid("storage")) { _ = try await session.rotateSecretKey(password: secret(password)) }
    #expect(try mac.vault.readProfile() == before)
    await session.lock()
    let again = try await mac.reopen()
    try await again.unlock(password: secret(password))
    #expect(try await titles(again) == ["Example"])
}

@Test func aFailedLastWriteStillCountsTheNewSecretKeyAndItsRecoveryKey() async throws {
    let mac = Mac()
    let (session, kit) = try await mac.create()
    await session.lock()
    let attempt = try await session.beginRecoveryHere(recoveryKeyText: secret(kit.recoveryKeyText))
    mac.vault.failWrite = 1   // the first write (both envelopes) succeeds, the last one fails
    let done = try await attempt.finish(newPassword: secret(newPassword))
    let stored = try mac.vault.readProfile()
    #expect(stored?.nextKeys != nil)

    // The Recovery Key the user was shown works after a restart, although it is only in `nextKeys`.
    let again = try await mac.reopen()
    let second = try await again.beginRecoveryHere(recoveryKeyText: secret(done.kit.recoveryKeyText))
    await second.cancel()
    try await again.unlock(password: secret(newPassword))
    #expect(try mac.vault.readProfile()?.nextKeys == nil)
    #expect(try await titles(again) == ["Example"])
}

// MARK: backup reminder (R-STO-14)

@Test func aBackupIsAskedForOnceThereIsSomethingToLoseAndWhenItIsOld() async throws {
    let mac = Mac()
    let made = try await mac.service.createDeviceOnlyVault(password: secret(password), deviceName: "Test Mac")
    let session = made.session
    #expect(await session.backupAdvice() == .none)   // nothing to lose yet
    _ = try await session.core.save(id: nil, item: item("One"), now: mac.time.now)
    #expect(await session.backupAdvice() == .neverBackedUp)

    _ = try await session.exportVault()
    #expect(await session.backupAdvice() == .neverBackedUp)   // made, but not saved to a file
    try await session.exportSaved()
    #expect(await session.backupAdvice() == .none)
    mac.time.advance(days: 60)
    #expect(await session.backupAdvice() == .none)   // nothing changed since
    _ = try await session.core.save(id: nil, item: item("Two"), now: mac.time.now)
    #expect(await session.backupAdvice() == .outOfDate)
    _ = try await session.exportVault()
    try await session.exportSaved()
    _ = try await session.core.save(id: nil, item: item("Three"), now: mac.time.now)
    #expect(await session.backupAdvice() == .none)   // changed, but the export is recent
    await session.lock()
    let again = try await mac.reopen()   // remembered across a restart
    try await again.unlock(password: secret(password))
    #expect(await again.backupAdvice() == .none)
}
