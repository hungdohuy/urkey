import Foundation

/// iOS has no system-wide idle time, so "idle" means "in the background" (ios-app.md §5.3, R-IOS-6).
///
/// The app calls `markBackground()` when its scene leaves the foreground and `markForeground()`
/// when it returns, then `AutoLock.checkNow()` in both cases. The time away is measured on the
/// injected clock (a `ContinuousClock` counts device sleep). While the app is in the foreground the
/// source reports a negative value, so even a zero threshold ("Immediately") never locks an app
/// the user is looking at. When the app returns, the time it spent away is reported once, so the
/// check that follows locks at once instead of waiting for the next poll.
///
/// No UIKit: the scene-phase forwarding lives in app code, so UrkeyKit stays extension-safe.
public final class BackgroundIdleSource: IdleSource, @unchecked Sendable {
    private enum State {
        case active
        case away(since: Duration)
        case justReturned(away: Duration)
    }

    private let lock = NSLock()
    private let elapsed: @Sendable () -> Duration
    private var state = State.active

    /// `clock` supplies the time; only differences are used.
    public init<C: Clock>(clock: C) where C.Duration == Duration {
        let origin = clock.now
        elapsed = { origin.duration(to: clock.now) }
    }

    public convenience init() { self.init(clock: ContinuousClock()) }

    /// The scene left the foreground.
    @MainActor public func markBackground() {
        lock.withLock {
            if case .away = state { return }
            state = .away(since: elapsed())
        }
    }

    /// The scene is back. The time spent away is kept for the next reading.
    @MainActor public func markForeground() {
        lock.withLock {
            if case .away(let since) = state { state = .justReturned(away: elapsed() - since) }
        }
    }

    public func secondsSinceLastInput() -> TimeInterval {
        lock.withLock {
            switch state {
            case .active: return -1
            case .away(let since): return Self.seconds(elapsed() - since)
            case .justReturned(let away):
                state = .active
                return Self.seconds(away)
            }
        }
    }

    public func lockReason(minutes: Int) -> LockReason { .background(minutes: minutes) }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

/// Lock events the app forwards (iOS: `protectedDataWillBecomeUnavailable` as `.screenLocked`).
/// Any number of watchers may be subscribed; an event sent while nobody watches (the vault is
/// already locked) is dropped.
public final class ForwardedLockEvents: LockEventSource, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UInt64: AsyncStream<LockEvent>.Continuation] = [:]
    private var nextID: UInt64 = 0

    public init() {}

    public var events: AsyncStream<LockEvent> {
        AsyncStream { continuation in
            let id = lock.withLock { () -> UInt64 in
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

    /// Called by the app when the system says so.
    public func send(_ event: LockEvent) {
        let all = lock.withLock { Array(continuations.values) }
        for continuation in all { continuation.yield(event) }
    }
}
