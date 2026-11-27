import Foundation

/// The names under which secrets are stored (design §2.2). Scoped by account and device, so a
/// sign-out removes exactly what belongs to it.
public enum SecretName: Sendable, Hashable {
    case accountSecretKey(accountId: String)
    case deviceSeed(deviceId: String)

    /// The Keychain account attribute: `ask:<account_id>` or `device-seed:<device_id>`.
    var account: String {
        switch self {
        case .accountSecretKey(let id): "ask:\(id)"
        case .deviceSeed(let id): "device-seed:\(id)"
        }
    }

    /// A non-secret label shown in Keychain Access.
    var label: String {
        switch self {
        case .accountSecretKey: "urkey Secret Key"
        case .deviceSeed: "urkey device key"
        }
    }
}

/// Where the Secret Key and the device key seed live. The real store is the Keychain.
public protocol SecretStore: Sendable {
    func read(_ name: SecretName) throws -> SecretBytes?
    /// Replaces any existing value.
    func write(_ name: SecretName, _ value: SecretBytes) throws
    /// Deleting a value that does not exist is not an error.
    func delete(_ name: SecretName) throws
}

/// Keeps secrets in memory (tests and UI-test mode). Nothing is written to disk.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [SecretName: SecretBytes] = [:]

    public init() {}

    public func read(_ name: SecretName) throws -> SecretBytes? { lock.withLock { values[name] } }

    public func write(_ name: SecretName, _ value: SecretBytes) throws {
        lock.withLock { values[name] = value }
    }

    public func delete(_ name: SecretName) throws {
        _ = lock.withLock { values.removeValue(forKey: name) }
    }

    /// The names currently stored (tests).
    public var names: Set<SecretName> { lock.withLock { Set(values.keys) } }
}
