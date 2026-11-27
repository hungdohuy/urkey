import Foundation

// Deterministic stand-ins for the system's biometrics, used by UrkeyKit, UrkeyAppModel and the UI
// tests (no real prompt in automated tests, biometric-unlock.md §6). Public like the other fakes.

/// Scriptable `BiometricAuthenticating`.
public final class FakeBiometric: BiometricAuthenticating, @unchecked Sendable {
    private let lock = NSLock()
    private var state: BiometricAvailability
    private var outcome: BiometricError?
    private var count = 0

    public init(availability: BiometricAvailability = .available(.touchID)) { state = availability }

    public func availability() -> BiometricAvailability { lock.withLock { state } }

    public func evaluate(reason: String) async throws {
        let failure = lock.withLock { () -> BiometricError? in
            count += 1
            return outcome
        }
        if let failure { throw failure }
    }

    public func setAvailability(_ value: BiometricAvailability) { lock.withLock { state = value } }
    /// `nil` makes `evaluate` succeed.
    public func setOutcome(_ value: BiometricError?) { lock.withLock { outcome = value } }
    /// How many times `evaluate` showed its (fake) prompt.
    public var evaluations: Int { lock.withLock { count } }
}

/// A `BootTimeSource` with a settable value ("restart" = set a new one).
public final class FixedBootTime: BootTimeSource, @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64
    private var failing = false

    public init(_ value: UInt64 = 1_790_000_000) { self.value = value }

    public func bootTimeUnixSeconds() throws -> UInt64 {
        try lock.withLock {
            if failing { throw UrkeyError.invalid("boot time") }
            return value
        }
    }

    public func set(_ new: UInt64) { lock.withLock { value = new } }
    public func setFailing(_ on: Bool) { lock.withLock { failing = on } }
}

/// Keeps the biometric unlock keys in memory. `read` is scripted like the real prompt: it succeeds
/// unless an outcome was queued (`cancelled`, `lockedOut`, `invalidated`).
public final class InMemoryBiometricKeyStore: BiometricKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private var script: [BiometricError] = []
    private var readCount = 0

    public init() {}

    public func store(_ key: SecretBytes, accountId: String) throws {
        let copy = key.withData { Data($0) }
        lock.withLock { items[accountId] = copy }
    }

    public func read(accountId: String, reason: String) async throws -> SecretBytes {
        let result = lock.withLock { () -> Result<Data, BiometricError> in
            readCount += 1
            if !script.isEmpty { return .failure(script.removeFirst()) }
            guard let data = items[accountId] else { return .failure(.invalidated) }
            return .success(data)
        }
        return SecretBytes(try result.get())
    }

    public func exists(accountId: String) throws -> Bool { lock.withLock { items[accountId] != nil } }

    public func delete(accountId: String) throws { _ = lock.withLock { items.removeValue(forKey: accountId) } }

    /// The next `read` fails with `error` (queued in order); the item stays.
    public func failNextRead(with error: BiometricError) { lock.withLock { script.append(error) } }
    /// How many times `read` was called, that is, how often the system prompt would have shown.
    public var reads: Int { lock.withLock { readCount } }
    /// The stored key's bytes, for tests that compare keys. Test use only.
    public func storedKey(accountId: String) -> Data? { lock.withLock { items[accountId] } }
    public var accountIds: Set<String> { lock.withLock { Set(items.keys) } }
}
