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

    public init(
        accountId: String, email: String, deviceId: String, deviceName: String, apiOrigin: String,
        account: JSONValue? = nil, pendingAccount: JSONValue? = nil,
        kitConfirmed: Bool = false, needsSecretKey: Bool = false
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
    }

    /// The cached account state as the JSON text the core's `set_account` expects.
    public func accountJSON() throws -> AccountStateJSON? {
        try account.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
    }
}
