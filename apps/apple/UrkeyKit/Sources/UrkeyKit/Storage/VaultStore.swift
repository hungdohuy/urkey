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
    /// Removes the profile and the sync state (sign-out). Missing files are not an error.
    func deleteAll() throws
}

/// Keeps the sync state in memory (tests and UI-test mode).
public final class InMemoryVaultStore: VaultStore, @unchecked Sendable {
    private let lock = NSLock()
    private var sync: String?
    private var profile: Profile?
    private var writeCount = 0
    /// How many times `writeSync` was called (tests).
    public var writes: Int { lock.withLock { writeCount } }

    public init(sync: String? = nil) { self.sync = sync }

    public func readSync() throws -> String? { lock.withLock { sync } }

    public func readProfile() throws -> Profile? { lock.withLock { profile } }

    public func writeProfile(_ profile: Profile) throws { lock.withLock { self.profile = profile } }

    public func deleteAll() throws {
        lock.withLock {
            sync = nil
            profile = nil
        }
    }

    public func writeSync(_ json: String) throws {
        lock.withLock {
            sync = json
            writeCount += 1
        }
    }
}
