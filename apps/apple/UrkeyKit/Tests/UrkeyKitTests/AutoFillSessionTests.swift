import Foundation
import Testing
@testable import UrkeyKit

// The AutoFill extension's session (ios-app.md §6, §7.2): a real Rust core with the fast test KDF,
// everything else fake. Test data only.

private struct FakeMemory: MemoryProbe {
    var bytes: UInt64 = 512 * 1024 * 1024
    func availableBytes() -> UInt64 { bytes }
}

private func login(_ title: String, user: String, url: String, totp: Bool = false) -> EditableItem {
    var fields: [String: JSONValue] = [
        "username": .string(user), "password": .string("pw-for-\(title)"),
        "urls": .array([.object(["url": .string(url), "label": .string("website")])]),
    ]
    if totp {
        fields["totp"] = .object([
            "secret": .string("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), "algorithm": .string("SHA1"),
            "digits": .number(8), "period": .number(30),
        ])
    }
    return EditableItem(document: .object(["schema": .number(1), "type": .string("login"), "title": .string(title), "fields": .object(fields)]))
}

private func note(_ title: String) -> EditableItem {
    EditableItem(document: .object(["schema": .number(1), "type": .string("note"), "title": .string(title), "fields": .object([:])]))
}

private struct Fixture {
    let device: Device
    let ids: [String: String]
    var vault: InMemoryVaultStore { device.vault }

    func session(memory: UInt64 = 512 * 1024 * 1024, now: Date = Date(timeIntervalSince1970: 59)) -> AutoFillSession {
        AutoFillSession(
            vault: device.vault, secrets: device.secrets, memory: FakeMemory(bytes: memory), now: { now })
    }
}

/// An account with three logins and a note, locked again, as the app leaves it.
private func fixture() async throws -> Fixture {
    let device = Device(server: FakeAccountServer())
    let (vault, _) = try await create(device)
    try await vault.unlock(password: secret(password))
    var ids: [String: String] = [:]
    for (key, item) in [
        ("exact", login("Example", user: "alice", url: "https://login.example.com/in", totp: true)),
        ("site", login("Example blog", user: "bob", url: "https://blog.example.com")),
        ("other", login("Other", user: "carol", url: "https://github.com")),
        ("note", note("Secret note")),
    ] {
        ids[key] = try await vault.core.save(id: nil, item: item, now: Date())
    }
    await vault.lock()
    return Fixture(device: device, ids: ids)
}

private let example = [AutoFillService(kind: .domain, value: "login.example.com")]

@Test func aFullFillFlowWritesNothing() async throws {
    let f = try await fixture()
    let writesBefore = f.vault.writes
    let session = f.session()

    #expect(await session.check() == nil)
    try await session.unlock(password: secret(password))
    let found = try await session.matches(for: example, oneTimeCodeOnly: false)
    #expect(found.map(\.title) == ["Example", "Example blog"])   // exact host first, then the same site
    #expect(found.allSatisfy { $0.matches })
    let credential = try await session.credential(f.ids["exact"]!)
    #expect(credential.username == "alice" && credential.password == "pw-for-Example")
    await session.lock()

    #expect(f.vault.writes == writesBefore)   // not the sync state, even by a lock
    #expect(try f.vault.readProfile()?.kitConfirmed == false)   // the profile is untouched too
}

@Test func lockingWipesTheSessionAndANewSessionStartsLocked() async throws {
    let f = try await fixture()
    let session = f.session()
    try await session.unlock(password: secret(password))
    await session.lock()
    await #expect(throws: UrkeyError.locked) { try await session.credential(f.ids["exact"]!) }
    await #expect(throws: UrkeyError.locked) { _ = try await session.matches(for: example, oneTimeCodeOnly: false) }
    await session.lock()   // twice is fine

    // A second request builds a fresh session that is locked until it unlocks itself.
    let second = f.session()
    await #expect(throws: UrkeyError.locked) { try await second.credential(f.ids["exact"]!) }
}

@Test func theReadOnlyStoreRefusesEveryWrite() throws {
    let inner = InMemoryVaultStore(sync: "x")
    let store = ReadOnlyVaultStore(inner)
    let profile = Profile(accountId: "A", email: "e", deviceId: "D", deviceName: "n", apiOrigin: "o")
    #expect(throws: UrkeyError.invalid("read-only")) { try store.writeSync("y") }
    #expect(throws: UrkeyError.invalid("read-only")) { try store.writeProfile(profile) }
    #expect(throws: UrkeyError.invalid("read-only")) { try store.deleteAll() }
    #expect(try store.readSync() == "x")   // reads pass through
    #expect(inner.writes == 0)
    #expect(try inner.readSync() == "x")
}

@Test func theSessionKeepsAFileStoreReadOnlyOnDisk() async throws {
    let f = try await fixture()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("urkey-autofill-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let files = FileVaultStore(directory: directory)
    try files.writeProfile(try #require(try f.vault.readProfile()))
    try files.writeSync(try #require(try f.vault.readSync()))
    func snapshot() throws -> [String: Date] {
        try Dictionary(uniqueKeysWithValues: FileManager.default.contentsOfDirectory(atPath: directory.path).map {
            ($0, try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent($0).path)[.modificationDate] as! Date)
        })
    }
    let before = try snapshot()
    let session = AutoFillSession(vault: files, secrets: f.device.secrets, memory: FakeMemory())
    try await session.unlock(password: secret(password))
    _ = try await session.matches(for: example, oneTimeCodeOnly: false)
    await session.lock()
    #expect(try snapshot() == before)
}

// MARK: refusals (ios-app.md §6.6)

@Test func theSessionRefusesWhereItCannotFill() async throws {
    // No profile at all.
    let empty = AutoFillSession(vault: InMemoryVaultStore(), secrets: InMemorySecretStore(), memory: FakeMemory())
    #expect(await empty.check() == .notSetUp)
    await #expect(throws: AutoFillRefusal.notSetUp) { try await empty.unlock(password: secret(password)) }

    let f = try await fixture()
    var profile = try #require(try f.vault.readProfile())
    let original = profile

    profile.revoked = true
    try f.vault.writeProfile(profile)
    #expect(await f.session().check() == .revoked)
    await #expect(throws: AutoFillRefusal.revoked) { try await f.session().unlock(password: secret(password)) }

    profile = original
    profile.needsSecretKey = true
    try f.vault.writeProfile(profile)
    #expect(await f.session().check() == .needsSecretKey)

    profile = original
    profile.pendingAccount = profile.account
    try f.vault.writeProfile(profile)
    #expect(await f.session().check() == .vaultKeyChanged)

    profile = original
    profile.account = nil
    try f.vault.writeProfile(profile)
    #expect(await f.session().check() == .needsFirstSync)

    try f.vault.writeProfile(original)
    #expect(await f.session().check() == nil)
}

@Test func aMissingSecretKeyIsRefusedBeforeAskingForAPassword() async throws {
    let f = try await fixture()
    try f.device.secrets.delete(.accountSecretKey(accountId: try #require(try f.vault.readProfile()).accountId))
    let session = f.session()
    #expect(await session.check() == .needsSecretKey)
    await #expect(throws: AutoFillRefusal.needsSecretKey) { try await session.unlock(password: secret(password)) }
}

@Test func lowMemoryIsRefusedBeforeTheKeyDerivation() async throws {
    let f = try await fixture()
    let low = f.session(memory: 95 * 1024 * 1024)
    #expect(await low.check() == .lowMemory)
    await #expect(throws: AutoFillRefusal.lowMemory) { try await low.unlock(password: secret(password)) }
    #expect(await f.session(memory: 96 * 1024 * 1024).check() == nil)   // the limit itself is enough
}

/// Gives the cached account Argon2id memory cost `mKiB` (13-byte `kdf_params`, crypto §4.2).
private func setKdfMemory(_ f: Fixture, mKiB: UInt32) throws {
    var profile = try #require(try f.vault.readProfile())
    guard case .object(var account)? = profile.account else { Issue.record("no account"); return }
    var bytes = Data([1])
    for v in [mKiB, 2, 1] { withUnsafeBytes(of: v.bigEndian) { bytes.append(contentsOf: $0) } }
    account["kdf_params"] = .string(B64URL.encode(bytes))
    profile.account = .object(account)
    try f.vault.writeProfile(profile)
}

@Test func theMemoryGuardFollowsTheAccountsOwnArgon2Cost() async throws {
    let mib: UInt64 = 1024 * 1024
    let f = try await fixture()
    // (m_kib, bytes required): the 96 MiB minimum, then m_kib + 32 MiB.
    for (kib, required) in [(UInt32(32_768), 96 * mib), (65_536, 96 * mib), (262_144, 288 * mib), (1_048_576, 1056 * mib)] {
        try setKdfMemory(f, mKiB: kib)
        #expect(await f.session(memory: required - 1).check() == .lowMemory, "\(kib) just below")
        #expect(await f.session(memory: required).check() == nil, "\(kib) at the limit")
    }
    // The refusal also stops the unlock itself, before any key derivation.
    let big = f.session(memory: 512 * mib)
    await #expect(throws: AutoFillRefusal.lowMemory) { try await big.unlock(password: secret(password)) }
    #expect(await big.check() == .lowMemory)
}

@Test func aLockDuringTheUnlockLeavesNothingUnlocked() async throws {
    let f = try await fixture()
    let session = f.session()
    let reached = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    await session.setAfterDerivation {
        reached.continuation.yield()
        for await _ in release.stream { break }
    }
    let unlocking = Task { try await session.unlock(password: secret(password)) }
    for await _ in reached.stream { break }   // the derivation is done, the core not stored yet
    await session.lock()                       // the sheet was closed right now
    release.continuation.yield()
    await #expect(throws: UrkeyError.locked) { try await unlocking.value }
    await #expect(throws: UrkeyError.locked) { try await session.credential(f.ids["exact"]!) }
    await #expect(throws: UrkeyError.locked) { _ = try await session.matches(for: example, oneTimeCodeOnly: false) }

    // Without a lock in between the same unlock works.
    await session.setAfterDerivation(nil)
    try await session.unlock(password: secret(password))
    #expect(try await session.credential(f.ids["exact"]!).username == "alice")
}

@Test func theSessionNeverTouchesTheDeviceSeed() async throws {
    let f = try await fixture()
    let secrets = ReadRecorder(f.device.secrets)
    let session = AutoFillSession(vault: f.vault, secrets: secrets, memory: FakeMemory())
    _ = await session.check()
    try await session.unlock(password: secret(password))
    await session.lock()
    #expect(!secrets.names.isEmpty)
    #expect(secrets.names.allSatisfy { if case .accountSecretKey = $0 { true } else { false } })
}

private final class ReadRecorder: SecretStore, @unchecked Sendable {
    private let base: any SecretStore
    private let lock = NSLock()
    private var read: [SecretName] = []
    init(_ base: any SecretStore) { self.base = base }
    var names: [SecretName] { lock.withLock { read } }
    func read(_ name: SecretName) throws -> SecretBytes? {
        lock.withLock { read.append(name) }
        return try base.read(name)
    }
    func write(_ name: SecretName, _ value: SecretBytes) throws { Issue.record("the extension wrote a secret") }
    func delete(_ name: SecretName) throws { Issue.record("the extension deleted a secret") }
}

// MARK: unlock errors

@Test func everyUnlockFailureIsTheSameError() async throws {
    let f = try await fixture()
    let wrong = f.session()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await wrong.unlock(password: secret("not the password")) }
    await #expect(throws: UrkeyError.locked) { try await wrong.credential(f.ids["exact"]!) }   // still locked

    // A different Secret Key (one that parses but is wrong) fails the same way.
    let profile = try #require(try f.vault.readProfile())
    try f.device.secrets.write(.accountSecretKey(accountId: profile.accountId), SecretBytes(Data(repeating: 7, count: 16)))
    let badKey = f.session()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await badKey.unlock(password: secret(password)) }
}

// MARK: lists

@Test func showAllLoginsListsEveryLoginAndNothingElse() async throws {
    let f = try await fixture()
    let session = f.session()
    try await session.unlock(password: secret(password))
    let all = try await session.allLogins(query: "", oneTimeCodeOnly: false)
    #expect(all.map(\.title) == ["Example", "Example blog", "Other"])   // alphabetical, no note
    #expect(all.allSatisfy { !$0.matches })
    #expect(all.first { $0.title == "Other" }?.host == "github.com")
    #expect(try await session.allLogins(query: "othe", oneTimeCodeOnly: false).map(\.title) == ["Other"])
    #expect(try await session.allLogins(query: "", oneTimeCodeOnly: true).map(\.title) == ["Example"])
}

@Test func noMatchesWhenNoLoginIsForTheSite() async throws {
    let f = try await fixture()
    let session = f.session()
    try await session.unlock(password: secret(password))
    #expect(try await session.matches(for: [AutoFillService(kind: .domain, value: "example.net")], oneTimeCodeOnly: false).isEmpty)
    #expect(try await session.matches(for: [], oneTimeCodeOnly: false).isEmpty)
    let url = [AutoFillService(kind: .url, value: "https://github.com/login")]
    #expect(try await session.matches(for: url, oneTimeCodeOnly: false).map(\.title) == ["Other"])
}

@Test func theOneTimeCodePathReturnsOnlyTheCurrentCode() async throws {
    let f = try await fixture()
    let session = f.session(now: Date(timeIntervalSince1970: 59))
    try await session.unlock(password: secret(password))
    let listed = try await session.matches(for: example, oneTimeCodeOnly: true)
    #expect(listed.map(\.title) == ["Example"] && listed.allSatisfy(\.hasTotp))   // only logins with a code
    // RFC 6238 appendix B, SHA-1, 8 digits, T = 59 s.
    #expect(try await session.oneTimeCode(f.ids["exact"]!) == "94287082")
}
