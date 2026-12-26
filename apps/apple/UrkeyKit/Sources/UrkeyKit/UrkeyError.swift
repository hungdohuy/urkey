import UrkeyCore

/// The one error type that reaches the UI. It carries only Core codes and HTTP codes, never values
/// (CLAUDE.md security rules, crypto §10).
public enum UrkeyError: Error, Equatable, Sendable {
    case locked
    /// One message for a wrong password, a wrong Secret Key and a damaged envelope.
    case couldNotUnlock
    case secretKeyMissing
    /// A biometric (vault-only) session was asked for something that needs the master password:
    /// a key change, export or the Secret Key. Not secret; the app asks for the password once.
    case passwordRequired
    /// One message for every reason a sign-in was refused (wrong email, Secret Key or password).
    case signInFailed
    case network
    case rateLimited
    /// Too many wrong master passwords (ADR 0025): wait this many seconds. Says nothing about the inputs.
    case throttled(retryAfterSeconds: Int)
    case updateRequired
    case revoked
    /// The server does not know this device (for example after a server restore): sign in again
    /// without losing local data (review N-2).
    case unknownDevice
    case server(status: Int, code: String)
    case invalid(String)
    /// A key change whose outcome could not be confirmed.
    case unconfirmed
    /// The vault lives on this device only (ADR 0027 §7): there is no server to ask.
    case noServer
    /// Creating, signing in or recovering would replace a vault already saved on this device.
    case vaultExists

    /// Something answered at the address the user typed, but it is not an UrKey server.
    public static let notAnUrkeyServer = UrkeyError.server(status: 0, code: "not_an_urkey_server")

    /// Maps an HTTP failure: `426` needs an update, `429` is a rate limit, `401 device_revoked`
    /// means this device was removed, status 0 is a network failure.
    init(_ error: APIError) {
        switch (error.status, error.code) {
        case (0, _): self = .network
        case (401, "device_revoked"): self = .revoked
        case (426, _): self = .updateRequired
        case (429, _): self = .rateLimited
        default: self = .server(status: error.status, code: error.code)
        }
    }

    /// Maps a Core error code: `locked`, `decrypt`, `read_only`, `invalid: …`.
    init(_ error: CoreError) {
        switch error.code {
        case "locked": self = .locked
        case "decrypt": self = .couldNotUnlock
        case "password_required": self = .passwordRequired
        default: self = .invalid(error.code)
        }
    }
}
