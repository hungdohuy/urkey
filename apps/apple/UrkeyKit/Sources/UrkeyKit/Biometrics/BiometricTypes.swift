import Foundation

/// The numbers of the biometric wrap policy (crypto §8.4), repeated here only for the non-secret
/// pre-check copy in `Profile` (ADR 0024). The core enforces the real rules on the sealed values.
public enum BiometricPolicy {
    /// `not_after = password unlock + 14 days`.
    public static let retentionSeconds: UInt64 = 14 * 24 * 60 * 60
    /// A clock earlier than `not_after - retention - skew` is a rolled-back clock (Q-N5-6).
    public static let clockSkewSeconds: UInt64 = 60 * 60
}

public enum BiometricKind: Sendable, Equatable {
    case touchID
    case faceID
}

/// Whether biometric unlock can be offered on this device right now. The app shows the row or the
/// button only for `.available`, and the reason otherwise (biometric-unlock.md §6).
public enum BiometricAvailability: Sendable, Equatable {
    case available(BiometricKind)
    case notEnrolled
    case lockedOut
    case noPasscode
    case unavailable

    public var kind: BiometricKind? {
        if case .available(let kind) = self { kind } else { nil }
    }
}

/// Why a biometric operation did not give a result. Carries no value, only a kind or an `OSStatus`.
public enum BiometricError: Error, Equatable, Sendable {
    /// The user cancelled the prompt or chose "Use Password". Nothing is deleted.
    case cancelled
    /// The system locked biometry after too many failures. Nothing is deleted; the password works.
    case lockedOut
    /// The item is gone or unreadable: enrolment changed, passcode removed, or it was never stored.
    case invalidated
    /// No biometry, not enrolled, no passcode, or a build without a team id (no legacy fallback).
    case unavailable
    case failed(Int)
}

/// What `CoreActor.sealBiometric` returns. `unlockKey` is the only copy of the new biometric unlock
/// key: put it in the `BiometricKeyStore` and let go of the result (`SecretBytes` wipes on release).
public struct BiometricSealResult: Sendable {
    /// Container kind 0x08, ciphertext. Never uploaded.
    public var wrap: Data
    /// The `not_after` (Unix seconds) sealed inside the wrap, for the `Profile` pre-check copy.
    public var notAfter: UInt64
    /// The boot time (Unix seconds) sealed inside the wrap, for the `Profile` pre-check copy.
    public var bootTime: UInt64
    public var unlockKey: SecretBytes
}

// MARK: seams (no UI code here; the app and the tests inject implementations)

/// Asks the system whether biometrics can be used and, for a plain presence check, to confirm.
public protocol BiometricAuthenticating: Sendable {
    func availability() -> BiometricAvailability
    /// Shows the system biometric prompt. Throws `BiometricError` (`cancelled`, `lockedOut`, …).
    func evaluate(reason: String) async throws
}

/// Holds the biometric unlock key (BUK) behind biometrics (biometric-unlock.md §3.1). Separate from
/// `SecretStore`, whose `read` is synchronous and never prompts.
public protocol BiometricKeyStore: Sendable {
    /// Replaces any existing item. Needs no authentication.
    func store(_ key: SecretBytes, accountId: String) throws
    /// Reads the key. This is what shows the system biometric prompt (`reason` is its text).
    func read(accountId: String, reason: String) async throws -> SecretBytes
    /// Whether an item exists, without a prompt.
    func exists(accountId: String) throws -> Bool
    /// Needs no authentication. Deleting a missing item is not an error.
    func delete(accountId: String) throws
}

/// When the device last started, in Unix seconds (crypto §8.4). Injected so tests control it.
public protocol BootTimeSource: Sendable {
    func bootTimeUnixSeconds() throws -> UInt64
}

/// `kern.boottime` (R-4: it can shift when the wall clock is corrected; that only ever fails safe,
/// by asking for the password).
public struct SystemBootTime: BootTimeSource {
    public init() {}

    public func bootTimeUnixSeconds() throws -> UInt64 {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else {
            throw UrkeyError.invalid("boot time")
        }
        return UInt64(boot.tv_sec)
    }
}

/// The defaults of `UrkeyEnvironment`: biometric unlock is off until a platform supplies real parts.
public struct UnavailableBiometrics: BiometricAuthenticating {
    public init() {}
    public func availability() -> BiometricAvailability { .unavailable }
    public func evaluate(reason: String) async throws { throw BiometricError.unavailable }
}

public struct UnavailableBiometricKeyStore: BiometricKeyStore {
    public init() {}
    public func store(_ key: SecretBytes, accountId: String) throws { throw BiometricError.unavailable }
    public func read(accountId: String, reason: String) async throws -> SecretBytes { throw BiometricError.unavailable }
    public func exists(accountId: String) throws -> Bool { false }
    public func delete(accountId: String) throws {}
}
