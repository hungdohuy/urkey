import Foundation
import LocalAuthentication
import Security

/// The biometric unlock key in the Keychain (biometric-unlock.md §3.1, crypto §8.4, ADR 0021).
///
/// One generic-password item per account: service `dev.urkey.app`, account `buk:<account_id>`,
/// `kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly` with `.biometryCurrentSet` (not
/// `.biometryAny`: an added finger or face must not open it; no passcode or watch fallback: the
/// device passcode must not replace the master password), not synchronizable, in the data
/// protection keychain and, when given, the shared access group.
///
/// There is **no legacy-keychain fallback**: biometric access control needs the data protection
/// keychain, which needs a team id. A build without one fails with `BiometricError.unavailable`
/// instead of storing a weaker item (Q-N5-9). Writes are delete-then-add; adding and deleting an
/// item with an access control needs no authentication, only reading shows the system prompt.
public final class KeychainBiometricKeyStore: BiometricKeyStore, @unchecked Sendable {
    public static let defaultService = KeychainSecretStore.defaultService
    static let label = "UrKey biometric unlock key"

    private let service: String
    private let accessGroup: String?

    public init(service: String = KeychainBiometricKeyStore.defaultService, accessGroup: String? = nil) {
        self.service = service
        self.accessGroup = accessGroup
    }

    /// The Keychain account attribute (`SecretName.biometricUnlockKey`, native-apps.md §1.1).
    static func account(_ accountId: String) -> String { "buk:\(accountId)" }

    public func store(_ key: SecretBytes, accountId: String) throws {
        try delete(accountId: accountId)
        var error: Unmanaged<CFError>?
        guard
            let control = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &error)
        else {
            error?.release()
            throw BiometricError.unavailable
        }
        var attributes = base(accountId)
        attributes[kSecAttrAccessControl as String] = control
        attributes[kSecAttrLabel as String] = Self.label
        let status = key.withData { data -> OSStatus in
            attributes[kSecValueData as String] = data
            return SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Self.error(status) }
    }

    /// Runs `SecItemCopyMatching` off the caller's executor: with a biometric item it blocks until
    /// the user answers the system prompt.
    public func read(accountId: String, reason: String) async throws -> SecretBytes {
        try await read(accountId: accountId, reason: reason, context: LAContext())
    }

    public func read(accountId: String, reason: String, on surface: BiometricSurface) async throws -> SecretBytes {
        try await read(accountId: accountId, reason: reason, context: surface.context)
    }

    private func read(accountId: String, reason: String, context: LAContext) async throws -> SecretBytes {
        var query = base(accountId)
        context.localizedReason = reason
        context.localizedFallbackTitle = "Use Password"
        // Ask the system for the biometric first and hand the same, now authenticated, context to the
        // Keychain read, so there is one prompt. The Keychain's access rule (`.biometryCurrentSet`) is
        // still what releases the key on a device; this explicit step also makes a refused face stop
        // here where the Keychain does not enforce the rule (the iOS Simulator). A refusal is never
        // `invalidated`: that deletes the key, and a wrong face is not a changed enrolment.
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
            else { throw BiometricError.cancelled }
        } catch let e as LAError {
            throw Self.evaluateError(e)
        }
        query[kSecUseAuthenticationContext as String] = context
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        // The query is only read, on one background thread, after this point.
        nonisolated(unsafe) let frozen = query
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var result: CFTypeRef?
                let status = SecItemCopyMatching(frozen as CFDictionary, &result)
                guard status == errSecSuccess, var data = result as? Data else {
                    continuation.resume(throwing: Self.readError(status))
                    return
                }
                defer { data.resetBytes(in: 0..<data.count) }
                continuation.resume(returning: SecretBytes(data))
            }
        }
    }

    /// Looks at the item's attributes only, which never needs authentication.
    public func exists(accountId: String) throws -> Bool {
        var query = base(accountId)
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        switch status {
        case errSecSuccess, errSecInteractionNotAllowed: return true
        case errSecItemNotFound: return false
        default: throw Self.error(status)
        }
    }

    public func delete(accountId: String) throws {
        let status = SecItemDelete(base(accountId) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status) }
    }

    /// The stored attributes, for the hosted attribute test.
    func attributes(accountId: String) throws -> [String: Any]? {
        var query = base(accountId)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let found = result as? [String: Any] else { throw Self.error(status) }
        return found
    }

    // MARK: helpers

    private func base(_ accountId: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account(accountId),
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    /// Only the `OSStatus` number leaves this type, never a value (crypto §10).
    static func error(_ status: OSStatus) -> BiometricError {
        switch status {
        case errSecMissingEntitlement, errSecNotAvailable: .unavailable
        default: .failed(Int(status))
        }
    }

    /// Maps a refused or failed biometric evaluation. Cancelling, "Use Password" and a face that did not match
    /// all leave the lock screen as it is and delete nothing; only a lockout or an unavailable sensor differ.
    static func evaluateError(_ error: LAError) -> BiometricError {
        switch error.code {
        case .userCancel, .userFallback, .systemCancel, .appCancel, .authenticationFailed, .notInteractive: .cancelled
        case .biometryLockout: .lockedOut
        case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet: .unavailable
        default: .failed(error.errorCode)
        }
    }

    /// Maps the result of a prompting read. A cancel is not a failure; a system lockout is not one
    /// either; a missing or unreadable item (enrolment changed, passcode removed) is `invalidated`.
    static func readError(_ status: OSStatus) -> BiometricError {
        switch status {
        case errSecUserCanceled: return .cancelled
        case errSecItemNotFound: return .invalidated
        case errSecAuthFailed:
            // A lockout and an invalidated item can both come back as an authentication failure:
            // ask the system whether biometry is locked out.
            return LABiometrics().availability() == .lockedOut ? .lockedOut : .invalidated
        default: return error(status)
        }
    }
}

/// The real `BiometricAuthenticating`, over `LAContext`. No UI code: the system shows the prompt.
public struct LABiometrics: BiometricAuthenticating {
    public init() {}

    public func availability() -> BiometricAvailability {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            switch context.biometryType {
            case .touchID: return .available(.touchID)
            case .faceID: return .available(.faceID)
            default: return .unavailable
            }
        }
        switch (error.map { LAError.Code(rawValue: $0.code) }) ?? nil {
        case .biometryNotEnrolled: return .notEnrolled
        case .biometryLockout: return .lockedOut
        case .passcodeNotSet: return .noPasscode
        default: return .unavailable
        }
    }

    public func evaluate(reason: String) async throws {
        let context = LAContext()
        context.localizedFallbackTitle = "Use Password"
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
            else { throw BiometricError.cancelled }
        } catch let e as LAError {
            switch e.code {
            case .userCancel, .userFallback, .systemCancel, .appCancel: throw BiometricError.cancelled
            case .biometryLockout: throw BiometricError.lockedOut
            case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet: throw BiometricError.unavailable
            default: throw BiometricError.failed(e.errorCode)
            }
        }
    }
}
