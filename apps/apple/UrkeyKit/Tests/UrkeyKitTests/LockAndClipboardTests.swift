import Foundation
import Testing
@testable import UrkeyKit

// Fakes for the system: idle time, lock events and the pasteboard. No real time passes.

private final class FakeIdle: IdleSource, @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: TimeInterval = 0
    func set(_ value: TimeInterval) { lock.withLock { seconds = value } }
    func secondsSinceLastInput() -> TimeInterval { lock.withLock { seconds } }
}

private final class FakeLockEvents: LockEventSource, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [Int: AsyncStream<LockEvent>.Continuation] = [:]
    private var nextID = 0
    var watcherCount: Int { lock.withLock { continuations.count } }
    var events: AsyncStream<LockEvent> {
        AsyncStream { continuation in
            let id = lock.withLock { () -> Int in
                nextID += 1
                continuations[nextID] = continuation
                return nextID
            }
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                _ = self.lock.withLock { self.continuations.removeValue(forKey: id) }
            }
        }
    }
    func send(_ event: LockEvent) {
        let all = lock.withLock { Array(continuations.values) }
        for continuation in all { continuation.yield(event) }
    }
}

@MainActor
private final class FakePasteboard: SystemPasteboard {
    private(set) var changeCount = 0
    private(set) var contents: String?
    private(set) var isConcealed = false

    func writeConcealed(_ value: String) -> Int {
        changeCount += 1
        contents = value
        isConcealed = true
        return changeCount
    }

    func clear() {
        changeCount += 1
        contents = nil
        isConcealed = false
    }

    /// Another app copies something.
    func foreignCopy(_ value: String) {
        changeCount += 1
        contents = value
        isConcealed = false
    }
}

@MainActor
private final class Locks {
    private(set) var reasons: [LockReason] = []
    func record(_ reason: LockReason) { reasons.append(reason) }
}

@MainActor
private func makeAutoLock(
    idle: FakeIdle = FakeIdle(), events: FakeLockEvents = FakeLockEvents(), clock: ManualClock = ManualClock(),
    threshold: Duration = .seconds(600), locks: Locks
) -> AutoLock {
    AutoLock(idle: idle, events: events, clock: clock, threshold: threshold) { locks.record($0) }
}

// MARK: AutoLock

@Test @MainActor func idleLocksOnlyOnceTheThresholdIsReached() async throws {
    let idle = FakeIdle(), clock = ManualClock(), locks = Locks()
    let autoLock = makeAutoLock(idle: idle, clock: clock, locks: locks)
    autoLock.start()
    let poll = try #require(autoLock.idleTask)
    await untilSleeping(on: clock)

    for seconds in [30.0, 300, 599] {
        idle.set(seconds)
        clock.advance(by: .seconds(15))
        await untilSleeping(on: clock)
        #expect(locks.reasons.isEmpty)
    }
    idle.set(600)
    clock.advance(by: .seconds(15))
    await poll.value
    #expect(locks.reasons == [.idle(minutes: 10)])
}

@Test @MainActor func activityStartsTheCountAgain() async throws {
    let idle = FakeIdle(), clock = ManualClock(), locks = Locks()
    let autoLock = makeAutoLock(idle: idle, clock: clock, locks: locks)
    autoLock.start()
    await untilSleeping(on: clock)

    for seconds in [590.0, 2, 30] {   // 2: the user moved the mouse
        idle.set(seconds)
        clock.advance(by: .seconds(15))
        await untilSleeping(on: clock)
    }
    #expect(locks.reasons.isEmpty)
}

@Test @MainActor func theThresholdCanBeChanged() async throws {
    let idle = FakeIdle(), clock = ManualClock(), locks = Locks()
    let autoLock = makeAutoLock(idle: idle, clock: clock, locks: locks)
    autoLock.setThreshold(.seconds(5 * 60))
    autoLock.start()
    let poll = try #require(autoLock.idleTask)
    await untilSleeping(on: clock)
    idle.set(300)
    clock.advance(by: .seconds(15))
    await poll.value
    #expect(locks.reasons == [.idle(minutes: 5)])
}

@Test(arguments: [
    (LockEvent.sleep, LockReason.sleep),
    (LockEvent.screenLocked, LockReason.screenLocked),
    (LockEvent.userSwitch, LockReason.userSwitch),
])
@MainActor func everySystemEventLocksWithItsOwnReason(event: LockEvent, reason: LockReason) async throws {
    let events = FakeLockEvents(), locks = Locks()
    let autoLock = makeAutoLock(events: events, locks: locks)
    autoLock.start()
    await eventually("nobody watches the events") { events.watcherCount == 1 }
    events.send(event)
    await eventually("the event did not lock") { !locks.reasons.isEmpty }
    #expect(locks.reasons == [reason])
    #expect(autoLock.isRunning == false)   // watching stops once the vault is locked
}

@Test @MainActor func anEventRightAfterTheStartLocks() async throws {
    let events = FakeLockEvents(), locks = Locks()
    let autoLock = makeAutoLock(events: events, locks: locks)
    autoLock.start()
    events.send(.screenLocked)   // before any task of the watcher could run
    await eventually("the event was lost") { !locks.reasons.isEmpty }
    #expect(locks.reasons == [.screenLocked])
}

@Test @MainActor func itLocksOncePerStartAndWatchesAgainAfterARestart() async throws {
    let idle = FakeIdle(), events = FakeLockEvents(), clock = ManualClock(), locks = Locks()
    let autoLock = makeAutoLock(idle: idle, events: events, clock: clock, locks: locks)
    autoLock.start()
    let poll = try #require(autoLock.idleTask)
    await untilSleeping(on: clock)
    await eventually("nobody watches the events") { events.watcherCount == 1 }
    events.send(.sleep)
    await eventually("the event did not lock") { !locks.reasons.isEmpty }
    events.send(.screenLocked)   // already locked: nothing more happens
    idle.set(9999)
    clock.advance(by: .seconds(15))
    await poll.value
    #expect(locks.reasons == [.sleep])

    idle.set(0)
    autoLock.start()   // the user unlocked again
    await eventually("nobody watches the events again") { events.watcherCount == 1 }
    events.send(.userSwitch)
    await eventually("the event did not lock again") { locks.reasons.count > 1 }
    #expect(locks.reasons == [.sleep, .userSwitch])
}

@Test @MainActor func aStoppedWatcherNeverLocks() async throws {
    let idle = FakeIdle(), events = FakeLockEvents(), clock = ManualClock(), locks = Locks()
    let autoLock = makeAutoLock(idle: idle, events: events, clock: clock, locks: locks)
    autoLock.start()
    let poll = try #require(autoLock.idleTask), watch = try #require(autoLock.eventsTask)
    await untilSleeping(on: clock)
    autoLock.stop()
    idle.set(9999)
    clock.advance(by: .seconds(15))
    events.send(.sleep)
    await poll.value
    await watch.value
    #expect(locks.reasons.isEmpty && autoLock.isRunning == false)
}

// `stop()` can come when a trigger has already woken its task, which then runs only after the stop. It must
// not lock: the app may have locked and unlocked again in between.

@Test @MainActor func aPollThatEndsJustBeforeTheStopNeverLocks() async throws {
    let idle = FakeIdle(), clock = ManualClock(), locks = Locks()
    let autoLock = makeAutoLock(idle: idle, clock: clock, locks: locks)
    autoLock.start()
    let poll = try #require(autoLock.idleTask)
    await untilSleeping(on: clock)
    idle.set(9999)
    clock.advance(by: .seconds(15))   // wakes the poll; it cannot run before this test suspends
    autoLock.start()                  // stops the old watcher and starts a new one
    await poll.value
    #expect(locks.reasons.isEmpty && autoLock.isRunning)
}

@Test @MainActor func anEventJustBeforeTheStopNeverLocks() async throws {
    let events = FakeLockEvents(), locks = Locks()
    let autoLock = makeAutoLock(events: events, locks: locks)
    autoLock.start()
    let watch = try #require(autoLock.eventsTask)
    await eventually("nobody watches the events") { events.watcherCount == 1 }
    events.send(.sleep)
    autoLock.start()
    await watch.value
    #expect(locks.reasons.isEmpty && autoLock.isRunning)
}

@Test func platformsWithoutSourcesNeverIdleAndNeverSendEvents() async {
    #expect(NoIdleSource().secondsSinceLastInput() == 0)
    var iterator = NoLockEvents().events.makeAsyncIterator()
    #expect(await iterator.next() == nil)   // the stream ends at once
}

// MARK: ClipboardService

@Test @MainActor func aCopyIsConcealedAndClearsAfterThirtySecondsIfUnchanged() async throws {
    let board = FakePasteboard(), clock = ManualClock()
    let service = ClipboardService(pasteboard: board, clock: clock)
    let receipt = service.copy("test-only-secret")
    let timer = try #require(service.pending)
    await untilSleeping(on: clock)
    #expect(receipt == CopyReceipt(clearsIn: .seconds(30)))
    #expect(board.contents == "test-only-secret" && board.isConcealed)

    clock.advance(by: .seconds(29))
    #expect(clock.sleeperCount == 1)   // the timer still waits
    #expect(board.contents == "test-only-secret")
    clock.advance(by: .seconds(1))
    await timer.value
    #expect(board.contents == nil && board.isConcealed == false)
}

@Test @MainActor func anotherAppsCopyIsLeftAlone() async throws {
    let board = FakePasteboard(), clock = ManualClock()
    let service = ClipboardService(pasteboard: board, clock: clock)
    service.copy("test-only-secret")
    let timer = try #require(service.pending)
    await untilSleeping(on: clock)
    board.foreignCopy("something the user copied later")
    clock.advance(by: .seconds(30))
    await timer.value
    #expect(board.contents == "something the user copied later")
}

@Test @MainActor func aSecondCopyRestartsTheTimer() async throws {
    let board = FakePasteboard(), clock = ManualClock()
    let service = ClipboardService(pasteboard: board, clock: clock)
    service.copy("first")
    let first = try #require(service.pending)
    await untilSleeping(on: clock)
    clock.advance(by: .seconds(20))
    service.copy("second")
    let second = try #require(service.pending)
    await first.value
    await untilSleeping(on: clock)
    clock.advance(by: .seconds(10))   // 30 s after the first copy: it must not clear the second
    #expect(clock.sleeperCount == 1 && board.contents == "second")
    clock.advance(by: .seconds(20))   // 30 s after the second
    await second.value
    #expect(board.contents == nil)
}

@Test @MainActor func lockingClearsAtOnceButOnlyWhatWeCopied() async throws {
    let board = FakePasteboard(), clock = ManualClock()
    let service = ClipboardService(pasteboard: board, clock: clock)
    service.copy("test-only-secret")
    await untilSleeping(on: clock)
    service.clearIfOwned()
    #expect(board.contents == nil)

    // After a foreign copy there is nothing of ours to clear.
    service.copy("again")
    let timer = try #require(service.pending)
    await untilSleeping(on: clock)
    board.foreignCopy("not ours")
    service.clearIfOwned()
    #expect(board.contents == "not ours")

    // And a clear leaves no timer behind that could wipe a later copy by another app.
    board.foreignCopy("also not ours")
    clock.advance(by: .seconds(120))
    await timer.value
    #expect(board.contents == "also not ours")
}

/// A pasteboard that stores nothing, so any copy of the value found in the service is the service's.
@MainActor
private final class SinkPasteboard: SystemPasteboard {
    private(set) var changeCount = 0
    func writeConcealed(_ value: String) -> Int { changeCount += 1; return changeCount }
    func clear() { changeCount += 1 }
}

@Test @MainActor func theServiceNeverKeepsTheValue() async throws {
    let service = ClipboardService(pasteboard: SinkPasteboard(), clock: ManualClock())
    service.copy("test-only-secret")
    var dumped = ""
    dump(service, to: &dumped)
    #expect(!dumped.contains("test-only-secret"))
}

#if os(macOS)
import AppKit

// The real adapter, on a private named pasteboard so the user's clipboard is never touched.
@Test @MainActor func theMacPasteboardAdapterMarksTheValueAsConcealed() throws {
    let name = NSPasteboard.Name("dev.urkey.tests.\(UUID().uuidString)")
    let native = NSPasteboard(name: name)
    defer { native.releaseGlobally() }
    let adapter = NSPasteboardAdapter(pasteboard: native)

    let before = adapter.changeCount
    let count = adapter.writeConcealed("test-only-secret")
    #expect(count == adapter.changeCount && count > before)
    #expect(native.string(forType: .string) == "test-only-secret")
    #expect(native.types?.contains(NSPasteboardAdapter.concealedType) == true)
    #expect(NSPasteboardAdapter.concealedType.rawValue == "org.nspasteboard.ConcealedType")

    adapter.clear()
    #expect(native.string(forType: .string) == nil)
    #expect(adapter.changeCount > count)
}

@Test @MainActor func theServiceClearsARealPasteboardOnlyIfUnchanged() async throws {
    let native = NSPasteboard(name: NSPasteboard.Name("dev.urkey.tests.\(UUID().uuidString)"))
    defer { native.releaseGlobally() }
    let clock = ManualClock()
    let service = ClipboardService(pasteboard: NSPasteboardAdapter(pasteboard: native), clock: clock)

    service.copy("test-only-secret")
    var timer = try #require(service.pending)
    await untilSleeping(on: clock)
    clock.advance(by: .seconds(30))
    await timer.value
    #expect(native.string(forType: .string) == nil)

    service.copy("test-only-secret")
    timer = try #require(service.pending)
    await untilSleeping(on: clock)
    native.clearContents()
    native.setString("copied by another app", forType: .string)
    clock.advance(by: .seconds(30))
    await timer.value
    #expect(native.string(forType: .string) == "copied by another app")
}
#endif

#if os(macOS)
import AppKit

// The macOS system sources. NSWorkspace's notification center is per process, so posting to it
// here reaches only this test's observers and never locks anything real.

@Test func systemIdleTimeIsAPlausibleNumberOfSeconds() {
    let seconds = SystemIdleSource().secondsSinceLastInput()
    #expect(seconds.isFinite && seconds >= 0)
}

@Test @MainActor func workspaceNotificationsBecomeLockEvents() async throws {
    var iterator = WorkspaceLockEvents().events.makeAsyncIterator()
    let center = NSWorkspace.shared.notificationCenter
    center.post(name: NSWorkspace.willSleepNotification, object: nil)
    #expect(await iterator.next() == .sleep)
    center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    #expect(await iterator.next() == .screenLocked)
    center.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    #expect(await iterator.next() == .userSwitch)
}

@Test @MainActor func theWorkspaceSourceStopsObservingWhenItsStreamEnds() async throws {
    let stream = WorkspaceLockEvents().events   // observes from here on
    let task = Task { for await _ in stream {} }
    task.cancel()
    await task.value   // the loop ends on cancellation, which removes the observers

    // A notification after that reaches nobody: a fresh stream sees only what is posted to it.
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
    var iterator = WorkspaceLockEvents().events.makeAsyncIterator()
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    #expect(await iterator.next() == .userSwitch)
}
#endif
