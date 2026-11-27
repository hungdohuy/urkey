import Foundation

/// Where the sync state (`Core::export_sync`, ciphertext and public data only) is kept. Task 3
/// adds the profile file and `FileVaultStore`; this is the part `CoreActor` needs.
public protocol VaultStore: Sendable {
    /// The last saved sync state, or `nil` if there is none.
    func readSync() throws -> String?
    /// Replaces the saved sync state atomically: a reader sees the old or the new one, never half.
    func writeSync(_ json: String) throws
}

/// Keeps the sync state in memory (tests and UI-test mode).
public final class InMemoryVaultStore: VaultStore, @unchecked Sendable {
    private let lock = NSLock()
    private var sync: String?
    private var writeCount = 0
    /// How many times `writeSync` was called (tests).
    public var writes: Int { lock.withLock { writeCount } }

    public init(sync: String? = nil) { self.sync = sync }

    public func readSync() throws -> String? { lock.withLock { sync } }

    public func writeSync(_ json: String) throws {
        lock.withLock {
            sync = json
            writeCount += 1
        }
    }
}
