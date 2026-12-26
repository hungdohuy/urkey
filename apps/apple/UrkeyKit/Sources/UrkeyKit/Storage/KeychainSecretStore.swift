import Foundation
import Security

/// Secrets in the Keychain as generic passwords (design §2.2, crypto §8.4, R-MAC-2).
///
/// Every item is `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, not synchronizable, in the data
/// protection keychain and, when given, an access group (shared with the iOS extension later).
/// Writes are delete-then-add, so the attributes are always these and never an older item's.
///
/// Without a team id (ad-hoc signing, CI, `swift test`) macOS refuses the data protection
/// keychain. A debug build can opt in to `fallbackToLegacyKeychain`, which then uses the login
/// keychain with the same service and account names, exactly like the CLI. Release builds must
/// never pass `true`.
public final class KeychainSecretStore: SecretStore, @unchecked Sendable {
    /// The CLI uses `dev.urkey`; the app is separate on purpose.
    public static let defaultService = "dev.urkey.app"

    private let service: String
    private let accessGroup: String?
    private let fallbackToLegacyKeychain: Bool
    private let lock = NSLock()
    private var useLegacy = false

    public init(
        service: String = KeychainSecretStore.defaultService,
        accessGroup: String? = nil,
        fallbackToLegacyKeychain: Bool = false
    ) {
        self.service = service
        self.accessGroup = accessGroup
        self.fallbackToLegacyKeychain = fallbackToLegacyKeychain
    }

    public func read(_ name: SecretName) throws -> SecretBytes? {
        // A new process starts in the data protection keychain. Without a team id that keychain answers
        // "not found" for an item an earlier run stored in the login keychain, so a debug build that may
        // fall back looks there too (otherwise a relaunched ad-hoc app loses its Secret Key).
        if let found = try readItem(name) { return found }
        guard fallbackToLegacyKeychain, !lock.withLock({ useLegacy }) else { return nil }
        guard let legacyFound = try readItem(name, forceLegacy: true) else { return nil }
        lock.withLock { useLegacy = true }
        return legacyFound
    }

    private func readItem(_ name: SecretName, forceLegacy: Bool = false) throws -> SecretBytes? {
        try withFallback { legacyMode in
            let legacy = legacyMode || forceLegacy
            var query = base(name, legacy: legacy)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, var data = result as? Data else { throw Self.error(status) }
            defer { data.resetBytes(in: 0..<data.count) }
            return SecretBytes(data)
        }
    }

    public func write(_ name: SecretName, _ value: SecretBytes) throws {
        try withFallback { legacy in
            try deleteItem(name, legacy: legacy)
            var attributes = base(name, legacy: legacy)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            attributes[kSecAttrLabel as String] = name.label
            try value.withData { data in
                attributes[kSecValueData as String] = data
                let status = SecItemAdd(attributes as CFDictionary, nil)
                guard status == errSecSuccess else { throw Self.error(status) }
            }
        }
    }

    public func delete(_ name: SecretName) throws {
        try withFallback { legacy in try deleteItem(name, legacy: legacy) }
    }

    /// The stored attributes of an item, for the R-MAC-2 attribute test.
    func attributes(of name: SecretName) throws -> [String: Any]? {
        try withFallback { legacy in
            var query = base(name, legacy: legacy)
            query[kSecReturnAttributes as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let found = result as? [String: Any] else { throw Self.error(status) }
            return found
        }
    }

    // MARK: helpers

    private func base(_ name: SecretName, legacy: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name.account,
            kSecAttrSynchronizable as String: false,
        ]
        if !legacy {
            query[kSecUseDataProtectionKeychain as String] = true
            if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        }
        return query
    }

    private func deleteItem(_ name: SecretName, legacy: Bool) throws {
        var status = SecItemDelete(base(name, legacy: legacy) as CFDictionary)
        #if os(macOS)
        if legacy, status == errSecInvalidOwnerEdit { status = deleteLegacyItemOfAnotherBuild(name) }
        #endif
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status) }
    }

    #if os(macOS)
    /// In the login keychain `SecItemDelete` refuses an item that another build of the app stored
    /// (`errSecInvalidOwnerEdit`), and every ad-hoc build counts as another app. Without this, the vault
    /// of an earlier build could not be removed or replaced after an update. The item is found by its
    /// exact service and account names, and its value is never read.
    private func deleteLegacyItemOfAnotherBuild(_ name: SecretName) -> OSStatus {
        var query = base(name, legacy: true)
        query[kSecReturnRef as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let result, CFGetTypeID(result) == SecKeychainItemGetTypeID() else {
            return status == errSecSuccess ? errSecInvalidOwnerEdit : status
        }
        return SecKeychainItemDelete(unsafeDowncast(result, to: SecKeychainItem.self))
    }
    #endif

    /// Runs `body`; if the data protection keychain is unavailable and the fallback is enabled
    /// (debug builds only), retries once in the legacy keychain and keeps using it.
    private func withFallback<T>(_ body: (Bool) throws -> T) throws -> T {
        let legacy = lock.withLock { useLegacy }
        do {
            do {
                return try body(legacy)
            } catch let e as KeychainFailure
                where e.status == errSecMissingEntitlement && !legacy && fallbackToLegacyKeychain
            {
                lock.withLock { useLegacy = true }
                return try body(true)
            }
        } catch let e as KeychainFailure {
            // Only the OSStatus number leaves this type, never a value (CLAUDE.md, crypto §10).
            throw UrkeyError.invalid("keychain: \(e.status)")
        }
    }

    private struct KeychainFailure: Error { var status: OSStatus }

    private static func error(_ status: OSStatus) -> KeychainFailure { KeychainFailure(status: status) }
}
