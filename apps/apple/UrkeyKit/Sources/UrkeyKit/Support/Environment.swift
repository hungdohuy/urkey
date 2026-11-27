import Foundation

/// Dependencies injected into the services, so tests replace the clock, network and storage.
/// Later tasks add the secret store, vault store and transport here (design §1.1).
public struct Environment: Sendable {
    public var clock: any Clock<Duration>
    /// Wall-clock time, for timestamps written into items.
    public var now: @Sendable () -> Date
    /// The API origin signed into login messages (must equal the server's `API_ORIGIN`).
    public var apiOrigin: String
    public var clientVersion: String
    /// Cheap key derivation for tests and debug builds (never in release builds).
    public var fastKDF: Bool

    public init(
        clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping @Sendable () -> Date = { Date() },
        apiOrigin: String,
        clientVersion: String,
        fastKDF: Bool = false
    ) {
        self.clock = clock
        self.now = now
        self.apiOrigin = apiOrigin
        self.clientVersion = clientVersion
        self.fastKDF = fastKDF
    }
}
