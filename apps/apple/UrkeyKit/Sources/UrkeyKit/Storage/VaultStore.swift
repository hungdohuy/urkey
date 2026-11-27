import Foundation

/// Where the profile and the sync state (`Core::export_sync`, ciphertext and public data only) are
/// kept. Nothing decrypted is ever stored here (design §3).
public protocol VaultStore: Sendable {
    /// The last saved sync state, or `nil` if there is none.
    func readSync() throws -> String?
    /// Replaces the saved sync state atomically: a reader sees the old or the new one, never half.
    func writeSync(_ json: String) throws
    func readProfile() throws -> Profile?
    func writeProfile(_ profile: Profile) throws
    /// The biometric VMK wrap (container kind 0x08, ciphertext), or `nil` if there is none. Never
    /// uploaded or synced (biometric-unlock.md §3.2).
    func readBiometricWrap() throws -> Data?
    /// Replaces the wrap atomically.
    func writeBiometricWrap(_ wrap: Data) throws
    /// Missing is not an error.
    func deleteBiometricWrap() throws
    /// Removes the profile, the sync state and the biometric wrap (sign-out). Missing files are not
    /// an error.
    func deleteAll() throws
}

/// Keeps the sync state in memory (tests and UI-test mode).
public final class InMemoryVaultStore: VaultStore, @unchecked Sendable {
    private let lock = NSLock()
    private var sync: String?
    private var profile: Profile?
    private var biometricWrap: Data?
    private var writeCount = 0
    /// How many times `writeSync` was called (tests).
    public var writes: Int { lock.withLock { writeCount } }

    public init(sync: String? = nil) { self.sync = sync }

    public func readSync() throws -> String? { lock.withLock { sync } }

    public func readProfile() throws -> Profile? { lock.withLock { profile } }

    public func writeProfile(_ profile: Profile) throws { lock.withLock { self.profile = profile } }

    public func readBiometricWrap() throws -> Data? { lock.withLock { biometricWrap } }

    public func writeBiometricWrap(_ wrap: Data) throws { lock.withLock { biometricWrap = wrap } }

    public func deleteBiometricWrap() throws { lock.withLock { biometricWrap = nil } }

    public func deleteAll() throws {
        lock.withLock {
            sync = nil
            profile = nil
            biometricWrap = nil
        }
    }

    public func writeSync(_ json: String) throws {
        lock.withLock {
            sync = json
            writeCount += 1
        }
    }
}
