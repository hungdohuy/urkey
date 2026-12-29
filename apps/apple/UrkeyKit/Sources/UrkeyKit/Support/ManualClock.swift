import Foundation

/// A clock that only moves when a test calls `advance(by:)`. Used for auto-lock, clipboard
/// clearing and session timing tests, so none of them wait in real time.
public final class ManualClock: Clock, @unchecked Sendable {
    public struct Instant: InstantProtocol {
        public var offset: Duration
        public init(offset: Duration) { self.offset = offset }
        public func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        public func duration(to other: Instant) -> Duration { other.offset - offset }
        public static func < (a: Instant, b: Instant) -> Bool { a.offset < b.offset }
    }

    private struct Waiter {
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private let lock = NSLock()
    private var current = Instant(offset: .zero)
    private var waiters: [UInt64: Waiter] = [:]
    private var nextID: UInt64 = 0

    public init() {}

    public var now: Instant { lock.withLock { current } }
    public var minimumResolution: Duration { .nanoseconds(1) }

    /// How many tasks sleep on this clock now, so a test can wait for a sleep instead of guessing a time.
    public var sleeperCount: Int { lock.withLock { waiters.count } }

    /// How many of them `advance(by: duration)` would wake.
    public func sleeperCount(dueWithin duration: Duration) -> Int {
        lock.withLock { waiters.values.count { $0.deadline <= current.advanced(by: duration) } }
    }

    public func sleep(until deadline: Instant, tolerance: Duration? = nil) async throws {
        try Task.checkCancellation()
        let id = lock.withLock { () -> UInt64 in
            nextID += 1
            return nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                // A task cancelled after `checkCancellation` but before it got here already ran
                // `onCancel` (which found no waiter): resume it ourselves or the sleep never ends.
                let outcome = lock.withLock { () -> Result<Void, any Error>? in
                    if Task.isCancelled { return .failure(CancellationError()) }
                    if deadline <= current { return .success(()) }
                    waiters[id] = Waiter(deadline: deadline, continuation: c)
                    return nil
                }
                if let outcome { c.resume(with: outcome) }
            }
        } onCancel: {
            let waiter = lock.withLock { waiters.removeValue(forKey: id) }
            waiter?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves time forward and wakes every sleeper whose deadline has passed, earliest first.
    public func advance(by duration: Duration) {
        let due = lock.withLock { () -> [Waiter] in
            current = current.advanced(by: duration)
            let ready = waiters.filter { $0.value.deadline <= current }
            for key in ready.keys { waiters.removeValue(forKey: key) }
            return ready.values.sorted { $0.deadline < $1.deadline }
        }
        for waiter in due { waiter.continuation.resume() }
    }
}
