import Foundation

/// Where a vault lives (ADR 0027 §1).
public enum VaultStorage: String, Codable, Sendable, Equatable {
    case server
    /// On this device only: no server, no email (§7).
    case device
}

/// The keys' state of a device-only vault, which a server would otherwise hold: the account state
/// and the recovery envelope. Public data and ciphertext.
public struct LocalKeys: Codable, Sendable, Equatable {
    public var account: JSONValue
    /// Base64url.
    public var recoveryEnv: String

    enum CodingKeys: String, CodingKey {
        case account
        case recoveryEnv = "recovery_env"
    }
}

/// What the app remembers about the signed-in account besides the sync state (design §3).
/// Public data and ciphertext envelopes only: nothing here is a secret, and no item content.
public struct Profile: Codable, Sendable, Equatable {
    public static let currentVersion = 1
    /// The version of a device-only profile: an app that does not know the option refuses it instead
    /// of treating it as an account on a server (ADR 0027 §7).
    public static let deviceOnlyVersion = 2

    public var version: Int
    public var accountId: String
    public var email: String
    public var deviceId: String
    public var deviceName: String
    /// The API origin this account signs in to (signed into login messages).
    public var apiOrigin: String
    /// `AccountState` from `GET /v1/account`, as the server sent it.
    public var account: JSONValue?
    /// A keyset change from another device that waits for the user to unlock again (sync.md §8.4).
    public var pendingAccount: JSONValue?
    /// The user confirmed saving the Emergency Kit.
    public var kitConfirmed: Bool
    /// The Secret Key must be typed again (it was rotated on another device).
    public var needsSecretKey: Bool
    /// This device was removed from the account (`401 device_revoked`). Persisted so the AutoFill
    /// extension can refuse without network (ios-app.md §6.6). Absent in older files: `false`.
    public var revoked: Bool
    /// The user turned biometric unlock on (R-MAC-3, R-IOS-5). The setting outlives an expired wrap.
    /// Absent in older files: `false`.
    public var biometricUnlock: Bool
    /// Non-secret pre-check copy of the wrap's `not_after` and `boot_time` (ADR 0024): lets the app
    /// see that a wrap is dead without a biometric prompt. The values sealed inside the wrap stay
    /// authoritative; editing these can only cause an early password request or an extra prompt.
    /// Absent when there is no wrap and in older files.
    public var biometricNotAfter: UInt64?
    public var biometricBootTime: UInt64?
    /// Where the vault lives. Absent in the file: `server`.
    public var storage: VaultStorage
    /// Device-only: the recovery envelope (ciphertext under the Recovery Key, base64url).
    public var recoveryEnv: String?
    /// Device-only: the state of a key change that creates a new Secret Key, saved before that key is
    /// stored. Present only if the change was interrupted; the next unlock settles which one counts.
    public var nextKeys: LocalKeys?
    /// Device-only: when the last encrypted export was saved (Unix seconds) and what it contained.
    public var exportedAt: Int64?
    public var exportedSeq: UInt64?

    public var isDeviceOnly: Bool { storage == .device }

    /// Device-only: the state in use.
    var currentKeys: LocalKeys? {
        guard isDeviceOnly, let account, let recoveryEnv else { return nil }
        return LocalKeys(account: account, recoveryEnv: recoveryEnv)
    }

    mutating func adopt(_ keys: LocalKeys) {
        account = keys.account
        recoveryEnv = keys.recoveryEnv
        nextKeys = nil
    }

    public init(
        accountId: String, email: String, deviceId: String, deviceName: String, apiOrigin: String,
        account: JSONValue? = nil, pendingAccount: JSONValue? = nil,
        kitConfirmed: Bool = false, needsSecretKey: Bool = false, revoked: Bool = false,
        biometricUnlock: Bool = false, biometricNotAfter: UInt64? = nil, biometricBootTime: UInt64? = nil,
        storage: VaultStorage = .server, recoveryEnv: String? = nil
    ) {
        self.version = storage == .device ? Profile.deviceOnlyVersion : Profile.currentVersion
        self.accountId = accountId
        self.email = email
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.apiOrigin = apiOrigin
        self.account = account
        self.pendingAccount = pendingAccount
        self.kitConfirmed = kitConfirmed
        self.needsSecretKey = needsSecretKey
        self.revoked = revoked
        self.biometricUnlock = biometricUnlock
        self.biometricNotAfter = biometricNotAfter
        self.biometricBootTime = biometricBootTime
        self.storage = storage
        self.recoveryEnv = recoveryEnv
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        accountId = try c.decode(String.self, forKey: .accountId)
        email = try c.decode(String.self, forKey: .email)
        deviceId = try c.decode(String.self, forKey: .deviceId)
        deviceName = try c.decode(String.self, forKey: .deviceName)
        apiOrigin = try c.decode(String.self, forKey: .apiOrigin)
        account = try c.decodeIfPresent(JSONValue.self, forKey: .account)
        pendingAccount = try c.decodeIfPresent(JSONValue.self, forKey: .pendingAccount)
        kitConfirmed = try c.decode(Bool.self, forKey: .kitConfirmed)
        needsSecretKey = try c.decode(Bool.self, forKey: .needsSecretKey)
        revoked = try c.decodeIfPresent(Bool.self, forKey: .revoked) ?? false
        biometricUnlock = try c.decodeIfPresent(Bool.self, forKey: .biometricUnlock) ?? false
        biometricNotAfter = try c.decodeIfPresent(UInt64.self, forKey: .biometricNotAfter)
        biometricBootTime = try c.decodeIfPresent(UInt64.self, forKey: .biometricBootTime)
        storage = try c.decodeIfPresent(VaultStorage.self, forKey: .storage) ?? .server
        recoveryEnv = try c.decodeIfPresent(String.self, forKey: .recoveryEnv)
        nextKeys = try c.decodeIfPresent(LocalKeys.self, forKey: .nextKeys)
        exportedAt = try c.decodeIfPresent(Int64.self, forKey: .exportedAt)
        exportedSeq = try c.decodeIfPresent(UInt64.self, forKey: .exportedSeq)
        // A device-only vault without its envelopes could never be recovered: refuse it as damaged.
        guard (storage == .device) == (version == Self.deviceOnlyVersion), storage == .server || currentKeys != nil else {
            throw DecodingError.dataCorruptedError(forKey: .storage, in: c, debugDescription: "storage")
        }
    }

    enum CodingKeys: String, CodingKey {
        case version, email, account
        case accountId = "account_id"
        case deviceId = "device_id"
        case deviceName = "device_name"
        case apiOrigin = "api_origin"
        case pendingAccount = "pending_account"
        case kitConfirmed = "kit_confirmed"
        case needsSecretKey = "needs_secret_key"
        case revoked
        case biometricUnlock = "biometric_unlock"
        case biometricNotAfter = "biometric_not_after"
        case biometricBootTime = "biometric_boot_time"
        case storage
        case recoveryEnv = "recovery_env"
        case nextKeys = "next_keys"
        case exportedAt = "exported_at"
        case exportedSeq = "exported_seq"
    }

    /// The cached account state as the JSON text the core's `set_account` expects.
    public func accountJSON() throws -> AccountStateJSON? {
        try account.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
    }
}
