import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// ADR 0025 in the models: the countdown ticks on the injected clock, fields wait, messages stay uniform.

@MainActor
private func lockedHarness() async -> Harness {
    let h = Harness(saved: true)
    await h.app.launch()
    h.session.setUnlocked(false)
    return h
}

/// Moves the manual clock second by second and waits for the countdown to follow.
@MainActor
private func tick(_ clock: ManualClock, _ throttle: ThrottleCountdown, _ seconds: Int = 1, session: FakeSession? = nil) async {
    for _ in 0..<seconds {
        if let session { session.throttleSeconds = max(0, session.throttleSeconds - 1) }   // the session's own clock
        let before = throttle.remaining
        await advance(clock, by: .seconds(1))
        await eventually("the countdown did not move") { throttle.remaining != before }
    }
}

@Test @MainActor func aThrottledUnlockShowsTheCountdownAndTicksDown() async {
    let h = await lockedHarness()
    let lock = LockModel(app: h.app)
    h.session.unlockError = .throttled(retryAfterSeconds: 150)
    h.session.throttleSeconds = 150
    lock.password = "x"
    await lock.unlock()
    #expect(lock.throttle.remaining == 150)
    #expect(lock.throttle.message == "Too many attempts. Try again in 2:30.")
    #expect(lock.error == nil)
    #expect(lock.password.isEmpty)
    await tick(h.clock, lock.throttle)
    #expect(lock.throttle.remaining == 149)
    #expect(lock.throttle.message == "Too many attempts. Try again in 2:29.")
}

@Test @MainActor func whileThrottledNoAttemptIsMadeAndTheFieldReEnablesAtZero() async {
    let h = await lockedHarness()
    let lock = LockModel(app: h.app)
    h.session.throttleSeconds = 3
    await lock.throttle.refresh()
    #expect(lock.throttle.isThrottled)
    lock.password = "x"
    await lock.unlock()
    #expect(h.session.count("unlock") == 0)
    await tick(h.clock, lock.throttle, 3, session: h.session)
    #expect(!lock.throttle.isThrottled)
    #expect(lock.throttle.message == nil)
    lock.password = "x"
    await lock.unlock()
    #expect(h.session.count("unlock") == 1)
}

@Test @MainActor func theCountdownAsksTheSessionAgainWhenItReachesZero() async {
    let h = await lockedHarness()
    let lock = LockModel(app: h.app)
    h.session.throttleSeconds = 2
    await lock.throttle.refresh()
    await tick(h.clock, lock.throttle)
    h.session.throttleSeconds = 5   // the real clock says there is more time left
    await advance(h.clock, by: .seconds(1))
    await eventually("the session was not asked again") { lock.throttle.remaining == 5 }
    #expect(lock.throttle.remaining == 5)
}

@Test @MainActor func aWrongPasswordThatTriggersTheWaitShowsOnlyTheWaitWithUniformErrorsBefore() async {
    let h = await lockedHarness()
    let lock = LockModel(app: h.app)
    h.session.unlockError = .couldNotUnlock
    lock.password = "x"
    await lock.unlock()
    #expect(lock.error == .couldNotUnlock)
    #expect(!lock.throttle.isThrottled)
    h.session.throttleSeconds = 30   // the fifth wrong attempt
    lock.password = "x"
    await lock.unlock()
    #expect(lock.throttle.remaining == 30)
    #expect(lock.error == nil)
}

@Test @MainActor func biometricUnlockStaysAvailableDuringTheWait() async {
    let h = await lockedHarness()
    h.session.biometricKind = .touchID
    let lock = LockModel(app: h.app)
    h.session.throttleSeconds = 60
    await lock.throttle.refresh()
    #expect(lock.throttle.isThrottled)
    await lock.refreshBiometrics()
    #expect(lock.biometricOption == .touchID)
    await lock.unlockWithBiometrics()
    #expect(h.session.count("unlockWithBiometrics") >= 1)
    #expect(h.session.throttleSeconds == 60)   // not reset
}

@Test @MainActor func theAnnouncementsAreSparse() async {
    let h = await lockedHarness()
    let lock = LockModel(app: h.app)
    lock.throttle.start(seconds: 125)
    let first = lock.throttle.announcementID
    await tick(h.clock, lock.throttle)   // 124
    #expect(lock.throttle.announcementID == first)
    await tick(h.clock, lock.throttle, 4)   // 120: a minute mark
    #expect(lock.throttle.remaining == 120)
    #expect(lock.throttle.announcementID == first + 1)
    #expect(lock.throttle.announcement == "Try again in 2 minutes.")
}

@Test @MainActor func thePasswordSheetWaitsToo() async {
    let h = await lockedHarness()
    h.session.setUnlocked(true)
    h.session.reauthError = .throttled(retryAfterSeconds: 30)
    h.session.throttleSeconds = 30
    let sheet = PasswordConfirmModel(app: h.app, purpose: .stepUp, perform: { try await h.session.reauthenticate(password: $0) })
    sheet.password = "x"
    await sheet.confirm()
    #expect(sheet.throttle.remaining == 30)
    #expect(!sheet.isDone)
    sheet.password = "y"
    await sheet.confirm()
    #expect(h.session.count("reauthenticate") == 1)   // the second confirm did not call the session
}

// MARK: AutoFillModel

@Test @MainActor func theAutoFillSheetThrottlesWithoutLockingTheRequestAway() async {
    let session = ThrottledAutoFill()
    let completion = NullCompletion()
    let clock = ManualClock()
    let model = AutoFillModel(request: .passwords(services: []), session: session, completion: completion, clock: clock)
    await model.start()
    #expect(model.state == .locked)
    session.failure = .throttled(retryAfterSeconds: 30)
    model.password = "x"
    await model.unlock()
    #expect(model.state == .locked)
    #expect(model.throttle.remaining == 30)
    #expect(model.error == nil)
    model.password = "y"
    await model.unlock()
    #expect(session.unlockCalls == 1)   // disabled while waiting
    session.failure = nil
    await tick(clock, model.throttle, 30)
    #expect(model.throttle.remaining == 0)
}

private final class NullCompletion: AutoFillCompletion {
    func fill(username: String, password: String) {}
    func fill(oneTimeCode: String) {}
    func cancel() {}
}

private final class ThrottledAutoFill: AutoFillProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _failure: UrkeyError?
    private var _calls = 0
    var failure: UrkeyError? {
        get { lock.withLock { _failure } }
        set { lock.withLock { _failure = newValue } }
    }
    var unlockCalls: Int { lock.withLock { _calls } }
    func check() async -> AutoFillRefusal? { nil }
    func biometricOption() async -> BiometricKind? { nil }
    func unlockWithBiometrics() async throws -> BiometricUnlockOutcome { .passwordNeeded }
    func unlock(password: SecretBytes) async throws {
        lock.withLock { _calls += 1 }
        if let failure { throw failure }
    }
    func matches(for services: [AutoFillService], oneTimeCodeOnly: Bool) async throws -> [AutoFillChoice] { [] }
    func allLogins(query: String, oneTimeCodeOnly: Bool) async throws -> [AutoFillChoice] { [] }
    func credential(_ id: String) async throws -> AutoFillCredential { AutoFillCredential(username: "", password: "") }
    func oneTimeCode(_ id: String) async throws -> String { "" }
    func lock() async {}
    func unlockThrottleSeconds() async -> Int { 0 }   // after the wait, the session allows an attempt
}
