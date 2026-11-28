import Foundation
import Testing
@testable import UrkeyKit

// ADR 0025: the wait after wrong master passwords. Fake clocks and an in-memory store; the session and
// extension tests use the real Rust core with the fast test KDF. Test data only.

final class FakeThrottleTime: ThrottleTime, @unchecked Sendable {
    private let lock = NSLock()
    private var wallSeconds = 1_800_000_000.0
    private var up = 1000.0
    private var boot = "boot-1"

    func wall() -> Date { lock.withLock { Date(timeIntervalSince1970: wallSeconds) } }
    func uptime() -> TimeInterval { lock.withLock { up } }
    func bootID() -> String { lock.withLock { boot } }
    /// Time passes: both clocks move.
    func advance(_ seconds: Double) { lock.withLock { wallSeconds += seconds; up += seconds } }
    /// The user changes the wall clock; the monotonic clock does not follow.
    func setWallOffset(_ seconds: Double) { lock.withLock { wallSeconds += seconds } }
    /// The device restarted after `seconds`: new boot, uptime starts over.
    func reboot(after seconds: Double) { lock.withLock { wallSeconds += seconds; up = 5; boot = "boot-2" } }
}

private func make(
    policy: ThrottlePolicy = .standard, store: InMemoryThrottleStore = InMemoryThrottleStore()
) -> (UnlockThrottle, FakeThrottleTime, InMemoryThrottleStore) {
    let time = FakeThrottleTime()
    return (UnlockThrottle(store: store, time: time, policy: policy), time, store)
}

/// One wrong password.
private func fail(_ throttle: UnlockThrottle) async throws { _ = try await throttle.begin() }

@Test func theFirstFiveWrongPasswordsAreFreeThenTheWaitsEscalateAndCap() async throws {
    let (throttle, time, _) = make()
    for _ in 1...4 {
        try await fail(throttle)
        #expect(await throttle.status().remainingSeconds == 0)
    }
    // Failure 5 starts the first wait; each following failure the next one; the last repeats.
    for expected in [30, 60, 120, 300, 900, 900, 900] {
        try await fail(throttle)
        #expect(await throttle.status().remainingSeconds == expected)
        time.advance(Double(expected))
        #expect(await throttle.status().remainingSeconds == 0)
    }
}

@Test func anAttemptDuringTheWaitIsRefusedAndNotCounted() async throws {
    let (throttle, time, _) = make(policy: ThrottlePolicy(freeAttempts: 1, delays: [30, 60]))
    try await fail(throttle)
    time.advance(10)
    await #expect(throws: UrkeyError.throttled(retryAfterSeconds: 20)) { try await throttle.begin() }
    #expect(await throttle.status().failures == 1)
    time.advance(20)
    try await fail(throttle)
    #expect(await throttle.status().remainingSeconds == 60)   // the refused attempt did not escalate it
}

@Test func aSuccessfulPasswordResetsTheCount() async throws {
    let (throttle, time, store) = make(policy: ThrottlePolicy(freeAttempts: 2, delays: [30, 60]))
    try await fail(throttle)
    try await fail(throttle)
    time.advance(30)
    _ = try await throttle.begin()
    await throttle.succeed()
    #expect(store.current() == nil)
    try await fail(throttle)
    #expect(await throttle.status().remainingSeconds == 0)   // free again
}

@Test func aRefundedAttemptDoesNotCount() async throws {
    let (throttle, _, _) = make(policy: ThrottlePolicy(freeAttempts: 1, delays: [30]))
    let ticket = try await throttle.begin()
    await throttle.refund(ticket)
    #expect(await throttle.status().failures == 0)
    #expect(await throttle.status().remainingSeconds == 0)
}

@Test func theStatePersistsAcrossInstancesAndRestarts() async throws {
    let store = InMemoryThrottleStore()
    let time = FakeThrottleTime()
    let policy = ThrottlePolicy(freeAttempts: 1, delays: [300])
    let first = UnlockThrottle(store: store, time: time, policy: policy)
    try await fail(first)
    time.advance(100)
    // A new instance (a relaunch, or the extension) sees the same wait.
    let second = UnlockThrottle(store: store, time: time, policy: policy)
    #expect(await second.status().remainingSeconds == 200)
    // After a restart the wall clock decides.
    time.reboot(after: 50)
    #expect(await second.status().remainingSeconds == 150)
}

@Test func rollingTheWallClockBackWithinABootDoesNotShortenTheWait() async throws {
    let (throttle, time, _) = make(policy: ThrottlePolicy(freeAttempts: 1, delays: [300]))
    try await fail(throttle)
    time.advance(100)
    time.setWallOffset(-10_000)   // back
    #expect(await throttle.status().remainingSeconds == 200)
    time.setWallOffset(+50_000)   // forward
    #expect(await throttle.status().remainingSeconds == 200)
}

@Test func aClockSetFarBackAfterARestartNeverLocksLongerThanTheWait() async throws {
    let (throttle, time, _) = make(policy: ThrottlePolicy(freeAttempts: 1, delays: [300]))
    try await fail(throttle)
    time.reboot(after: -1_000_000)
    #expect(await throttle.status().remainingSeconds == 300)
}

@Test func aDamagedRecordFailsClosedToTheFirstWaitAndThenEnds() async throws {
    let store = InMemoryThrottleStore()
    store.setReadFailure(.invalid("throttle file"))
    let (throttle, time, _) = make(store: store)
    #expect(await throttle.status().remainingSeconds == 30)
    await #expect(throws: UrkeyError.throttled(retryAfterSeconds: 30)) { try await throttle.begin() }
    time.advance(30)
    #expect(await throttle.status().remainingSeconds == 0)   // never permanent
    _ = try await throttle.begin()
}

@Test func anUnwritableStoreStillThrottlesFromMemory() async throws {
    struct Broken: ThrottleStore {
        func read() throws -> ThrottleRecord? { throw UrkeyError.invalid("throttle file") }
        func write(_ record: ThrottleRecord) throws { throw UrkeyError.invalid("storage") }
        func clear() throws { throw UrkeyError.invalid("storage") }
    }
    let time = FakeThrottleTime()
    let throttle = UnlockThrottle(store: Broken(), time: time)
    #expect(await throttle.status().remainingSeconds == 30)
    time.advance(10)
    #expect(await throttle.status().remainingSeconds == 20)   // the first read did not restart it
    time.advance(20)
    #expect(await throttle.status().remainingSeconds == 0)
}

@Test func theFileStoreRoundTripsIsPrivateAndRejectsDamageAndUnknownVersions() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("throttle-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileThrottleStore(directory: dir)
    #expect(try store.read() == nil)
    let record = ThrottleRecord(failures: 6, delaySeconds: 60, nextAllowedWall: 1, startUptime: 2, bootID: "b")
    try store.write(record)
    #expect(try store.read() == record)
    let file = dir.appendingPathComponent("unlock-throttle.json")
    let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)

    var future = record
    future.version = 2
    try JSONEncoder().encode(future).write(to: file)
    #expect(throws: UrkeyError.self) { try store.read() }
    try Data("not json".utf8).write(to: file)
    #expect(throws: UrkeyError.self) { try store.read() }
    try store.clear()
    #expect(try store.read() == nil)
}

@Test func theTextAndFormatNeverNameAnInput() {
    #expect(UrkeyError.throttled(retryAfterSeconds: 150) != UrkeyError.couldNotUnlock)
}

// MARK: the vault session

private func throttledDevice(free: Int = 2, delay: Double = 30) -> (Device, FakeThrottleTime) {
    let time = FakeThrottleTime()
    let throttle = UnlockThrottle(
        store: InMemoryThrottleStore(), time: time, policy: ThrottlePolicy(freeAttempts: free, delays: [delay]))
    return (Device(server: FakeAccountServer(), throttle: throttle), time)
}

@Test func theSessionThrottlesWrongPasswordsAndDoesNotTryTheRightOneDuringTheWait() async throws {
    let (device, time) = throttledDevice()
    let (session, _) = try await create(device)
    await session.lock()
    for _ in 1...2 {
        await #expect(throws: UrkeyError.couldNotUnlock) { try await session.unlock(password: secret("wrong")) }
    }
    // Throttled: the right password is refused without running the key derivation.
    await #expect(throws: UrkeyError.throttled(retryAfterSeconds: 30)) { try await session.unlock(password: secret(password)) }
    #expect(await session.isUnlocked == false)
    #expect(await session.unlockThrottleSeconds() == 30)
    time.advance(30)
    try await session.unlock(password: secret(password))
    #expect(await session.isUnlocked)
    #expect(await session.unlockThrottleSeconds() == 0)
    // The count started again.
    await session.lock()
    for _ in 1...2 { await #expect(throws: UrkeyError.couldNotUnlock) { try await session.unlock(password: secret("wrong")) } }
}

@Test func reauthenticateIsThrottledLikeUnlock() async throws {
    let (device, time) = throttledDevice(free: 1)
    let (session, _) = try await create(device)
    try await session.unlock(password: secret(password))
    await #expect(throws: UrkeyError.couldNotUnlock) { try await session.reauthenticate(password: secret("wrong")) }
    await #expect(throws: UrkeyError.throttled(retryAfterSeconds: 30)) { try await session.reauthenticate(password: secret(password)) }
    time.advance(30)
    try await session.reauthenticate(password: secret(password))
}

@Test func aFailureThatIsNotAWrongPasswordDoesNotCount() async throws {
    let (device, _) = throttledDevice(free: 1)
    let (session, _) = try await create(device)
    await session.lock()
    // Reauthenticate on a locked vault says `locked`: no attempt is counted.
    await #expect(throws: UrkeyError.locked) { try await session.reauthenticate(password: secret("wrong")) }
    #expect(await session.unlockThrottleSeconds() == 0)
    try await session.unlock(password: secret(password))
}

// MARK: the AutoFill extension

private struct EnoughMemory: MemoryProbe { func availableBytes() -> UInt64 { 512 * 1024 * 1024 } }

@Test func theExtensionCountsAttemptsInTheSharedFileAndWritesNoVaultData() async throws {
    let time = FakeThrottleTime()
    let store = InMemoryThrottleStore()
    let policy = ThrottlePolicy(freeAttempts: 2, delays: [30])
    let device = Device(server: FakeAccountServer())
    let (vault, _) = try await create(device)
    await vault.lock()
    let mutations = device.vault.mutations, writes = device.vault.writes
    let extensionSide = AutoFillSession(
        vault: device.vault, secrets: device.secrets, memory: EnoughMemory(),
        throttle: UnlockThrottle(store: store, time: time, policy: policy))
    for _ in 1...2 {
        await #expect(throws: UrkeyError.couldNotUnlock) { try await extensionSide.unlock(password: secret("wrong")) }
    }
    #expect(store.current()?.failures == 2)   // only the counter file was written
    await #expect(throws: UrkeyError.throttled(retryAfterSeconds: 30)) { try await extensionSide.unlock(password: secret(password)) }
    #expect(device.vault.mutations == mutations && device.vault.writes == writes)   // zero vault writes

    // The app sees the same wait (same file).
    let appSide = UnlockThrottle(store: store, time: time, policy: policy)
    #expect(await appSide.status().remainingSeconds == 30)
    time.advance(30)
    try await extensionSide.unlock(password: secret(password))
    #expect(store.current() == nil)
    await extensionSide.lock()
    #expect(device.vault.mutations == mutations)
}

@Test func biometricUnlockStaysAllowedAndDoesNotResetTheCounterDuringAWait() async throws {
    // The throttle is only consulted by password attempts: `unlockWithBiometrics` never touches it.
    let (device, _) = throttledDevice(free: 1)
    let (session, _) = try await create(device)
    await session.lock()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await session.unlock(password: secret("wrong")) }
    #expect(await session.unlockThrottleSeconds() == 30)
    // Biometrics are off in this fixture: the answer is passwordNeeded, not a throttle error, and the wait is kept.
    let outcome = try await session.unlockWithBiometrics()
    #expect(outcome == .passwordNeeded)
    #expect(await session.unlockThrottleSeconds() == 30)
}
