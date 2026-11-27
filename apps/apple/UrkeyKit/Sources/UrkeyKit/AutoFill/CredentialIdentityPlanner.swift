import Foundation

/// One entry for the system Quick fill list (ios-app.md §6.7, R-IOS-4): the site, the username and
/// the item id. The type has no other field, so nothing else can be registered by accident.
public struct PlannedIdentity: Sendable, Equatable, Hashable {
    public let host: String
    public let username: String
    public let recordIdentifier: String

    public init(host: String, username: String, recordIdentifier: String) {
        self.host = host
        self.username = username
        self.recordIdentifier = recordIdentifier
    }
}

/// Builds the Quick fill list from `CredentialIdentity` values (site, username, item id; the core
/// never returns a password, TOTP secret, title, notes or tags there). Pure and platform-neutral.
public enum CredentialIdentityPlanner {
    /// iOS keeps the whole list in a system database; a vault larger than this is truncated (input
    /// order wins) rather than written without bound.
    public static let maxIdentities = 2000

    /// One entry per host of each login. Skipped: an empty host, an empty username (nothing to offer
    /// above the keyboard). Hosts are lowercased; the same host and username twice keeps the first.
    public static func plan(_ identities: [CredentialIdentity], limit: Int = maxIdentities) -> [PlannedIdentity] {
        var seen = Set<String>()
        var result: [PlannedIdentity] = []
        for identity in identities {
            let username = identity.username.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !username.isEmpty else { continue }
            for rawHost in identity.hosts {
                let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !host.isEmpty else { continue }
                guard seen.insert("\(host)\n\(username)").inserted else { continue }
                result.append(PlannedIdentity(host: host, username: username, recordIdentifier: identity.id))
                if result.count >= limit { return result }
            }
        }
        return result
    }
}

/// Whether the system lets UrKey's identities be used (the user turned UrKey on under
/// Settings › Passwords › Password Options).
public enum IdentityStoreState: Sendable, Equatable {
    case enabled
    case disabled
    /// Not asked yet, or the platform has no identity store (macOS, tests).
    case unknown
}

/// The system's identity store. The iOS app target provides the live adapter
/// (`ASCredentialIdentityStore`); only the unlocked app calls it, never the extension.
public protocol CredentialIdentityStoring: Sendable {
    func state() async -> IdentityStoreState
    func replaceAll(_ identities: [PlannedIdentity]) async throws
    func removeAll() async throws
}
