import Foundation

/// Why the vault was locked, for the lock screen (design §4.12).
public enum LockReason: Sendable, Equatable {
    case manual
    case idle(minutes: Int)
    case sleep
    case screenLocked
    case userSwitch
    /// Another device rotated the vault key: unlock to continue (sync.md §8.4). Not an auto-lock
    /// trigger; the app model uses it for the lock screen.
    case keysChanged
}

/// Something the system did that always locks the vault.
public enum LockEvent: Sendable, Equatable {
    case sleep
    case screenLocked
    case userSwitch
}

/// How long the user has been away from the keyboard and mouse, system-wide.
public protocol IdleSource: Sendable {
    func secondsSinceLastInput() -> TimeInterval
}

/// A stream of system events that lock the vault (sleep, screen lock, fast user switching).
public protocol LockEventSource: Sendable {
    var events: AsyncStream<LockEvent> { get }
}

/// Locks the vault when the user is idle or the system says so (R-ACC-5, R-MAC-4).
///
/// Idle time is polled on the injected clock (every 15 s by default) against a threshold; sleep,
/// screen lock and user switching always lock and are not optional. One lock per `start()`: after
/// it fires, the vault is locked, and the owner calls `start()` again on the next unlock. All
/// timing goes through the injected clock and sources, so every trigger is unit-tested with fakes.
@MainActor
public final class AutoLock {
    public typealias Handler = @MainActor (LockReason) -> Void

    private let idle: any IdleSource
    private let events: any LockEventSource
    private let clock: any Clock<Duration>
    private let pollInterval: Duration
    private let onLock: Handler
    private var threshold: Duration
    private var idleTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?

    public init(
        idle: any IdleSource, events: any LockEventSource, clock: any Clock<Duration>,
        threshold: Duration = .seconds(600), pollInterval: Duration = .seconds(15), onLock: @escaping Handler
    ) {
        self.idle = idle
        self.events = events
        self.clock = clock
        self.threshold = threshold
        self.pollInterval = pollInterval
        self.onLock = onLock
    }

    public var isRunning: Bool { idleTask != nil }

    /// Starts watching (call after unlocking).
    public func start() {
        stop()
        idleTask = Task { [weak self, clock, pollInterval] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: pollInterval) } catch { return }
                guard let self else { return }
                if self.idleThresholdReached() { return self.fire(.idle(minutes: self.thresholdMinutes)) }
            }
        }
        eventsTask = Task { [weak self, events] in
            for await event in events.events {
                guard let self else { return }
                switch event {
                case .sleep: self.fire(.sleep)
                case .screenLocked: self.fire(.screenLocked)
                case .userSwitch: self.fire(.userSwitch)
                }
                return
            }
        }
    }

    /// Stops watching (call when locking for any other reason).
    public func stop() {
        idleTask?.cancel()
        eventsTask?.cancel()
        idleTask = nil
        eventsTask = nil
    }

    /// Changes the idle threshold; takes effect at the next poll.
    public func setThreshold(_ threshold: Duration) { self.threshold = threshold }

    private var thresholdMinutes: Int { Int(threshold.components.seconds / 60) }

    private func idleThresholdReached() -> Bool {
        Duration.seconds(idle.secondsSinceLastInput()) >= threshold
    }

    private func fire(_ reason: LockReason) {
        stop()
        onLock(reason)
    }
}
