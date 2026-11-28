import Foundation

/// How many wrong master passwords are free and how long each further one makes the user wait
/// (ADR 0025). Non-secret.
public struct ThrottlePolicy: Sendable, Equatable {
    /// Wrong attempts that are not followed by a wait. The wait starts after the failure with this number.
    public var freeAttempts: Int
    /// The waits after failure `freeAttempts`, `freeAttempts + 1`, …; the last one repeats (the cap).
    public var delays: [TimeInterval]

    public init(freeAttempts: Int, delays: [TimeInterval]) {
        self.freeAttempts = max(1, freeAttempts)
        self.delays = delays.isEmpty ? [30] : delays
    }

    /// 5 free attempts, then 30 s, 1 min, 2 min, 5 min, 15 min, and 15 min for every further one.
    public static let standard = ThrottlePolicy(freeAttempts: 5, delays: [30, 60, 120, 300, 900])

    /// The wait that follows the `failures`-th consecutive wrong password (0 while still free).
    public func delay(afterFailures failures: Int) -> TimeInterval {
        guard failures >= freeAttempts else { return 0 }
        return delays[min(failures - freeAttempts, delays.count - 1)]
    }
}

/// The three clocks the throttle reads (ADR 0025 §Clock). Injected so tests control them.
public protocol ThrottleTime: Sendable {
    /// Wall-clock time: can be changed by the user.
    func wall() -> Date
    /// Monotonic seconds since an arbitrary point of this boot, counting sleep. Not user-adjustable.
    func uptime() -> TimeInterval
    /// Identifies this boot of the device (same for the app and the extension), or "" if unknown.
    func bootID() -> String
}

public struct SystemThrottleTime: ThrottleTime {
    public init() {}
    public func wall() -> Date { Date() }

    public func uptime() -> TimeInterval {
        // CLOCK_MONOTONIC_RAW keeps counting while the device sleeps and ignores clock changes.
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    public func bootID() -> String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
    }
}

/// What is persisted: counts and times only, nothing secret (ADR 0025).
public struct ThrottleRecord: Codable, Equatable, Sendable {
    public static let format = "urkey-throttle"
    public static let currentVersion = 1

    public var format = ThrottleRecord.format
    public var version = ThrottleRecord.currentVersion
    /// Consecutive wrong passwords since the last successful password unlock.
    public var failures: Int
    /// The wait that started with the last failure, in seconds (0 = none).
    public var delaySeconds: Double
    /// Wall-clock end of the wait (Unix seconds); used when the device restarted since.
    public var nextAllowedWall: Double
    /// `uptime()` when the wait started; used within the same boot.
    public var startUptime: Double
    public var bootID: String

    public init(failures: Int, delaySeconds: Double, nextAllowedWall: Double, startUptime: Double, bootID: String) {
        self.failures = failures
        self.delaySeconds = delaySeconds
        self.nextAllowedWall = nextAllowedWall
        self.startUptime = startUptime
        self.bootID = bootID
    }
}

/// Where the record is kept. A damaged or unknown-version record throws from `read`.
public protocol ThrottleStore: Sendable {
    func read() throws -> ThrottleRecord?
    func write(_ record: ThrottleRecord) throws
    func clear() throws
}

public final class InMemoryThrottleStore: ThrottleStore, @unchecked Sendable {
    private let lock = NSLock()
    private var record: ThrottleRecord?
    private var failure: UrkeyError?
    private var writeCount = 0

    public init(record: ThrottleRecord? = nil) { self.record = record }

    public var writes: Int { lock.withLock { writeCount } }
    /// Tests: make `read` fail like a damaged file (`nil` = healthy again).
    public func setReadFailure(_ error: UrkeyError?) { lock.withLock { failure = error } }
    public func current() -> ThrottleRecord? { lock.withLock { record } }

    public func read() throws -> ThrottleRecord? {
        try lock.withLock {
            if let failure { throw failure }
            return record
        }
    }

    public func write(_ record: ThrottleRecord) throws {
        lock.withLock {
            self.record = record
            failure = nil
            writeCount += 1
        }
    }

    public func clear() throws { lock.withLock { record = nil; failure = nil } }
}

/// The wait after wrong master passwords (ADR 0025, R-SEC). A UI-level defence: it slows guessing
/// through the app and the AutoFill extension. Argon2id is what stops an offline attack.
///
/// Attempts are counted **before** the key derivation starts (`begin`) and cleared on success, so
/// killing the process mid-derivation does not give a free guess and a throttled attempt never runs
/// Argon2id. Failures that say nothing about the password (network, locked) are `refund`ed.
public actor UnlockThrottle {
    public struct Status: Sendable, Equatable {
        /// Whole seconds still to wait, rounded up; 0 = a guess is allowed.
        public var remainingSeconds: Int
        public var failures: Int
        public var isThrottled: Bool { remainingSeconds > 0 }
    }

    /// What `begin` saw, so `refund` can put it back.
    public struct Ticket: Sendable {
        let previous: ThrottleRecord?
    }

    private let store: any ThrottleStore
    private let time: any ThrottleTime
    private let policy: ThrottlePolicy
    /// Used while the store cannot be read or written: the throttle then runs from memory.
    private var degraded: ThrottleRecord?

    public init(store: any ThrottleStore, time: any ThrottleTime = SystemThrottleTime(), policy: ThrottlePolicy = .standard) {
        self.store = store
        self.time = time
        self.policy = policy
    }

    /// A throttle that keeps its state in memory only (tests, UI-test mode).
    public static func inMemory(time: any ThrottleTime = SystemThrottleTime(), policy: ThrottlePolicy = .standard) -> UnlockThrottle {
        UnlockThrottle(store: InMemoryThrottleStore(), time: time, policy: policy)
    }

    public func status() -> Status {
        let record = load()
        return Status(remainingSeconds: seconds(remaining(of: record)), failures: record?.failures ?? 0)
    }

    /// Counts one password attempt. Throws `UrkeyError.throttled` while a wait is running (nothing is
    /// counted then). Call before the key derivation.
    public func begin() throws -> Ticket {
        let previous = load()
        let wait = remaining(of: previous)
        if wait > 0 { throw UrkeyError.throttled(retryAfterSeconds: seconds(wait)) }
        let failures = (previous?.failures ?? 0) + 1
        let delay = policy.delay(afterFailures: failures)
        save(
            ThrottleRecord(
                failures: failures, delaySeconds: delay, nextAllowedWall: time.wall().timeIntervalSince1970 + delay,
                startUptime: time.uptime(), bootID: time.bootID()))
        return Ticket(previous: previous)
    }

    /// The password was right: the count starts again. A biometric unlock never calls this.
    public func succeed() {
        degraded = nil
        try? store.clear()
    }

    /// The attempt failed for a reason that is not a wrong password: it does not count.
    public func refund(_ ticket: Ticket) {
        if let previous = ticket.previous {
            save(previous)
        } else {
            succeed()
        }
    }

    // MARK: record handling

    /// The stored record, `nil` when there is none. Damaged or unreadable: fail closed to the first
    /// wait, counted from now, so it ends (never a permanent lock) and a repaired file replaces it.
    private func load() -> ThrottleRecord? {
        do {
            let record = try store.read()
            degraded = nil
            return record
        } catch {
            if let degraded { return degraded }
            let record = ThrottleRecord(
                failures: policy.freeAttempts, delaySeconds: policy.delay(afterFailures: policy.freeAttempts),
                nextAllowedWall: time.wall().timeIntervalSince1970 + policy.delay(afterFailures: policy.freeAttempts),
                startUptime: time.uptime(), bootID: time.bootID())
            save(record)
            return record
        }
    }

    private func save(_ record: ThrottleRecord) {
        do {
            try store.write(record)
            degraded = nil
        } catch {
            degraded = record
        }
    }

    /// Seconds left. Same boot: only the monotonic clock counts, so changing the wall clock does not
    /// help. After a restart: the wall clock, never more than the wait itself (no permanent lock).
    private func remaining(of record: ThrottleRecord?) -> TimeInterval {
        guard let record, record.delaySeconds > 0 else { return 0 }
        let id = time.bootID()
        if id == record.bootID {
            let elapsed = time.uptime() - record.startUptime
            guard elapsed >= 0 else { return record.delaySeconds }
            return max(0, record.delaySeconds - elapsed)
        }
        let left = record.nextAllowedWall - time.wall().timeIntervalSince1970
        return min(record.delaySeconds, max(0, left))
    }

    private func seconds(_ interval: TimeInterval) -> Int { interval > 0 ? Int(interval.rounded(.up)) : 0 }
}
