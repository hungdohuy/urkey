import Foundation

// Decoded outputs of the Rust core. The core speaks JSON strings; these are tolerant of extra keys
// (decoded with `convertFromSnakeCase`) and tested against JSON produced by the real core.
// None of them can hold a concealed value: the core withholds those until `reveal` (design §1.3).

/// One row of the item list.
public struct ItemSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var type: String
    public var title: String
    public var subtitle: String
    public var favorite: Bool
    public var tags: [String]
    public var pending: Bool
    public var conflict: Bool
    public var editable: Bool
    public var hasTotp: Bool
    public var host: String
    public var updatedAt: String
    /// Base64 PNG of the item's icon, when it has one (ADR 0026).
    public var iconPng: String?
    /// The vault it is in, `nil` for Personal (ADR 0031).
    public var vaultId: String?
}

/// A vault the user made to group items (ADR 0031). Personal, the default, has no record and is not one of these.
public struct ItemVault: Codable, Sendable, Equatable, Identifiable {
    public static let maxNameLength = 50
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// One item for display. Concealed values are `.null`; the `has_*` flags say whether they exist.
public struct ItemDetail: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var type: String
    public var title: String
    public var editable: Bool
    public var notes: String?
    public var tags: [String]?
    public var favorite: Bool?
    public var fields: JSONValue?
    /// Base64 PNG of the item's icon, when it has one (ADR 0026).
    public var iconPng: String?
    /// RFC 3339 timestamps of the item (plain, non-secret metadata), for the "Last edited" footer.
    public var createdAt: String?
    public var updatedAt: String?
}

/// One item with every value, for the edit form. Kept as the whole document so keys this client
/// does not know survive an edit.
public struct EditableItem: Codable, Sendable, Equatable {
    public var document: JSONValue

    public init(document: JSONValue) { self.document = document }

    public init(from decoder: any Decoder) throws {
        document = try decoder.singleValueContainer().decode(JSONValue.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(document)
    }
}

/// How well a login's site matches the requested one.
public enum AutofillRank: String, Codable, Sendable, Equatable {
    case exact
    case sameSite = "same_site"
}

/// One login offered to AutoFill. No concealed value: the password is released by `reveal`.
public struct AutofillCandidate: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var username: String
    public var rank: AutofillRank
    public var host: String
}

/// One login for the system Quick fill list: where it works and who it is for. No secret.
public struct CredentialIdentity: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var hosts: [String]
    public var username: String
}

/// Counts for the sync indicator.
public struct SyncCounts: Codable, Sendable, Equatable {
    public var pending: Int
    public var conflicts: Int
    public var quarantined: Int
    public var failed: Int
    public var rollback: Bool
    public var unreadEvents: Int
}

public struct PullReport: Codable, Sendable, Equatable {
    public var applied: Int
    public var quarantined: Int
    public var conflicts: Int
    public var deletesOverridden: Int
    public var events: Int
    public var done: Bool
    public var rollback: Bool
    public var cursor: UInt64
}

/// The result of applying one page of changes.
public enum PullResult: Sendable, Equatable {
    case applied(PullReport)
    /// Another device changed the vault key (sync.md §8.4): unlock again and rebase.
    case keysetChanged
}

public struct PushReport: Codable, Sendable, Equatable {
    public var applied: Int
    public var conflicts: Int
    public var invalid: Int
    public var keysetChanged: Bool
}

public struct ConflictSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var reason: String
}

/// A security event from the change feed (`device_enrolled`, `password_changed`, …).
public struct SecurityEvent: Codable, Sendable, Equatable {
    public struct Body: Codable, Sendable, Equatable {
        public var kind: String
        public var deviceId: String?
        public var createdAt: UInt64
    }

    public var seq: UInt64
    public var event: Body
    public var acknowledged: Bool
}

public struct TotpCode: Codable, Sendable, Equatable {
    public var code: String
    public var secondsRemaining: Int
    public var period: Int
}

/// A concealed value the user asked to see or copy: the only path out of the core for these.
public enum ConcealedField: Sendable, Equatable {
    case username
    case password
    case totpSecret
    case privateKey
    case notes
    case passwordHistory(Int)
    case custom(String)

    /// The field name the core's `reveal_field` expects.
    var coreName: String {
        switch self {
        case .username: "username"
        case .password: "password"
        case .totpSecret: "totp_secret"
        case .privateKey: "private_key"
        case .notes: "notes"
        case .passwordHistory(let n): "history:\(n)"
        case .custom(let id): "custom:\(id)"
        }
    }
}

// MARK: account flow material

/// What account creation hands back: the signed request, the bytes the device key must sign, and
/// the secrets to store and show once.
public struct NewAccountMaterial: Sendable {
    public let requestJSON: String
    public let message: Data
    public let accountId: String
    public let secretKey: SecretBytes
    public let kit: EmergencyKit
}

public struct LoginMaterial: Sendable {
    public let requestJSON: String
    public let message: Data
    public let secretKey: SecretBytes
}

public struct RecoveryLoginMaterial: Sendable {
    public let request: JSONValue
    public let message: Data
}

public struct RecoverySetupMaterial: Sendable {
    public let payload: JSONValue
    public let kit: EmergencyKit
}

// MARK: conflicts

/// Both sides of a conflict, with concealed values withheld.
public struct ConflictDetail: Codable, Sendable, Equatable {
    public var server: JSONValue
    public var local: JSONValue
    public var reason: String?
}

/// How to settle a conflict: keep the server's version, this device's, or both as two items.
public enum ConflictChoice: String, Sendable, Equatable {
    case server, local, both
}
