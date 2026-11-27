import Foundation

/// What the app remembers about the signed-in account besides the sync state (design §3).
/// Public data and ciphertext envelopes only: nothing here is a secret, and no item content.
public struct Profile: Codable, Sendable, Equatable {
    public static let currentVersion = 1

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

    public init(
        accountId: String, email: String, deviceId: String, deviceName: String, apiOrigin: String,
        account: JSONValue? = nil, pendingAccount: JSONValue? = nil,
        kitConfirmed: Bool = false, needsSecretKey: Bool = false, revoked: Bool = false,
        biometricUnlock: Bool = false, biometricNotAfter: UInt64? = nil, biometricBootTime: UInt64? = nil
    ) {
        self.version = Profile.currentVersion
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
    }

    /// The cached account state as the JSON text the core's `set_account` expects.
    public func accountJSON() throws -> AccountStateJSON? {
        try account.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
    }
}
