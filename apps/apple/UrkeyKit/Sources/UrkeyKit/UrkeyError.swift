import UrkeyCore

/// The one error type that reaches the UI. It carries only Core codes and HTTP codes, never values
/// (CLAUDE.md security rules, crypto §10).
public enum UrkeyError: Error, Equatable, Sendable {
    case locked
    /// One message for a wrong password, a wrong Secret Key and a damaged envelope.
    case couldNotUnlock
    case secretKeyMissing
    case network
    case rateLimited
    case updateRequired
    case revoked
    case server(status: Int, code: String)
    case invalid(String)
    /// A key change whose outcome could not be confirmed.
    case unconfirmed

    /// Maps a Core error code: `locked`, `decrypt`, `read_only`, `invalid: …`.
    init(_ error: CoreError) {
        switch error.code {
        case "locked": self = .locked
        case "decrypt": self = .couldNotUnlock
        default: self = .invalid(error.code)
        }
    }
}
