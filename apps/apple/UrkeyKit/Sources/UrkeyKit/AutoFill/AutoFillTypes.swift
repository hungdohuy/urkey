import Foundation

/// A site the system asks AutoFill about: a domain, or a full URL (ios-app.md §6.1). App identifiers
/// are not passed on: a login is matched through the domains the system derives for an app.
public struct AutoFillService: Sendable, Equatable {
    public enum Kind: String, Sendable { case domain, url }

    public var kind: Kind
    public var value: String

    public init(kind: Kind, value: String) {
        self.kind = kind
        self.value = value
    }

    /// The host this request is about as a person should read it (normalised by the Rust core:
    /// lower case, punycode, no userinfo or port). Falls back to the raw text when it has no host.
    public var host: String {
        let shown = HostDisplay.host(value)
        return shown.isEmpty ? value.lowercased() : shown
    }
}

/// One login shown in the AutoFill list. No concealed value.
public struct AutoFillChoice: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var username: String
    /// The login's own site, empty if it has none.
    public var host: String
    /// It matches the requested site (exact host or same registrable domain), as opposed to a login
    /// found through "Show all logins".
    public var matches: Bool
    public var hasTotp: Bool

    public init(id: String, title: String, username: String, host: String, matches: Bool, hasTotp: Bool = false) {
        self.id = id
        self.title = title
        self.username = username
        self.host = host
        self.matches = matches
        self.hasTotp = hasTotp
    }
}

/// The user name and password handed to the system. Like `SecretBytes` it has an empty mirror, so
/// `print` and `dump` never show it; the `String`s themselves cannot be wiped (ios-app.md §6.3).
public struct AutoFillCredential: Sendable, CustomReflectable {
    public let username: String
    public let password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// Why the extension cannot fill and what the user has to do instead (ios-app.md §6.6). A credential
/// provider cannot open its app, so each case is a text with a Cancel button.
public enum AutoFillRefusal: Error, Sendable, Equatable {
    /// No profile in the shared container.
    case notSetUp
    case revoked
    /// The Secret Key is missing from the shared Keychain group, or must be typed again.
    case needsSecretKey
    /// The vault key changed on another device and the app has not unlocked onto it yet.
    case vaultKeyChanged
    /// The account state was never fetched.
    case needsFirstSync
    /// Too little memory for the password hashing.
    case lowMemory
}

/// What `AutoFillModel` needs from the extension's session. `AutoFillSession` is the implementation;
/// tests use a fake.
public protocol AutoFillProviding: Sendable {
    /// `nil` when filling can be tried, else why not. Never needs the password.
    func check() async -> AutoFillRefusal?
    /// The kind of biometric unlock to offer on the sheet, or `nil` (off, expired, not usable). May
    /// delete a dead wrap; never shows a prompt.
    func biometricOption() async -> BiometricKind?
    /// Shows the system prompt and opens a vault-only session. Throws `AutoFillRefusal` when a §6.6
    /// condition holds. Every failure of the wrap is `passwordNeeded`; cancel and lockout are
    /// outcomes of their own and delete nothing.
    func unlockWithBiometrics() async throws -> BiometricUnlockOutcome
    /// Unlocks with the master password. Throws `AutoFillRefusal` when a §6.6 condition holds, and
    /// `UrkeyError.couldNotUnlock` for every other failure, so nothing says which input was wrong.
    func unlock(password: SecretBytes) async throws
    /// The logins for the requested sites, best match first.
    func matches(for services: [AutoFillService], oneTimeCodeOnly: Bool) async throws -> [AutoFillChoice]
    /// Every login (or every login with a one-time code) whose title matches `query`, for "Show all logins".
    func allLogins(query: String, oneTimeCodeOnly: Bool) async throws -> [AutoFillChoice]
    func credential(_ id: String) async throws -> AutoFillCredential
    /// The current one-time code of a login; the secret stays in the core.
    func oneTimeCode(_ id: String) async throws -> String
    /// Wipes every key. Safe to call at any time and more than once.
    func lock() async
    /// Seconds a master-password attempt must still wait (ADR 0025); 0 = allowed.
    func unlockThrottleSeconds() async -> Int
}

extension AutoFillProviding {
    public func unlockThrottleSeconds() async -> Int { 0 }
}
