import Foundation

/// A `VaultStore` that can only read (ios-app.md §6.2, ADR 0022): the AutoFill extension never writes
/// the cache, because the app is its only writer. Every write throws `invalid: read-only`, so even
/// `CoreActor.lock()` (which saves the sync state with `try?`) is a pure wipe here.
public final class ReadOnlyVaultStore: VaultStore, @unchecked Sendable {
    private let base: any VaultStore

    public init(_ base: any VaultStore) { self.base = base }

    public func readSync() throws -> String? { try base.readSync() }
    public func readProfile() throws -> Profile? { try base.readProfile() }

    public func writeSync(_ json: String) throws { throw UrkeyError.invalid("read-only") }
    public func writeProfile(_ profile: Profile) throws { throw UrkeyError.invalid("read-only") }
    public func deleteAll() throws { throw UrkeyError.invalid("read-only") }
}
