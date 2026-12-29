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
    /// This build cannot keep the unlock key: macOS allows it only in an app signed with an Apple team (Q-N5-9).
    case notInThisBuild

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

/// What a biometric unlock attempt came to, in the terms the screens need (biometric-unlock.md §3.4).
/// A failure of the wrap or its checks is `passwordNeeded` whatever the cause, so nothing says which
/// check failed (crypto §10).
public enum BiometricUnlockOutcome: Sendable, Equatable {
    /// The vault is open in a vault-only session (no step-up, no export, no Secret Key).
    case unlocked
    /// Ask for the master password: the setting is off, the wrap is dead or failed (expired,
    /// restarted, stale, tampered). Wrap and key were deleted where there was something to delete.
    case passwordNeeded
    /// The user cancelled the prompt or chose "Use Password". Nothing was deleted.
    case cancelled
    /// The system locked biometry out. Nothing was deleted; the password works.
    case lockedOut
    /// Biometrics cannot be used now (not enrolled, no passcode, a build without a team id).
    case unavailable
    /// Enrolment changed or the passcode was removed: the setting was turned off and both items
    /// deleted (Q-N5-2). Tell the user to unlock with the password and turn it on again.
    case biometryChanged
}

/// The biometric row of Settings: whether it can be offered and whether it is on.
public struct BiometricStatus: Sendable, Equatable {
    public var availability: BiometricAvailability
    public var isOn: Bool

    public init(availability: BiometricAvailability, isOn: Bool) {
        self.availability = availability
        self.isOn = isOn
    }

    /// Whether Settings shows the switch at all. A build that can never do it says so in words instead.
    public var offersSwitch: Bool { isOn || availability != .notInThisBuild }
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
    /// The same, with the prompt shown on `surface`.
    func read(accountId: String, reason: String, on surface: BiometricSurface) async throws -> SecretBytes
    /// Whether an item exists, without a prompt.
    func exists(accountId: String) throws -> Bool
    /// Needs no authentication. Deleting a missing item is not an error.
    func delete(accountId: String) throws
}

extension BiometricKeyStore {
    public func read(accountId: String, reason: String, on surface: BiometricSurface) async throws -> SecretBytes {
        try await read(accountId: accountId, reason: reason)
    }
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
    private let reason: BiometricAvailability
    public init(_ reason: BiometricAvailability = .unavailable) { self.reason = reason }
    public func availability() -> BiometricAvailability { reason }
    public func evaluate(reason: String) async throws { throw BiometricError.unavailable }
}

public struct UnavailableBiometricKeyStore: BiometricKeyStore {
    public init() {}
    public func store(_ key: SecretBytes, accountId: String) throws { throw BiometricError.unavailable }
    public func read(accountId: String, reason: String) async throws -> SecretBytes { throw BiometricError.unavailable }
    public func exists(accountId: String) throws -> Bool { false }
    public func delete(accountId: String) throws {}
}
