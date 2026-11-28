import Foundation

/// Dependencies injected into the services, so tests replace the clock, network and storage and a
/// future platform (iOS, Linux, Windows) brings its own (design §1.1, §1.1a).
public struct UrkeyEnvironment: Sendable {
    public var secrets: any SecretStore
    public var vault: any VaultStore
    public var transport: any HTTPTransport
    public var clock: any Clock<Duration>
    /// Wall-clock time, for timestamps written into items.
    public var now: @Sendable () -> Date
    /// The default API origin; an account remembers its own in the profile.
    public var apiOrigin: String
    public var clientVersion: String
    /// The `Urkey-Client` platform; the server accepts `[a-z0-9-]{1,32}`.
    public var platform: String
    /// Cheap key derivation for tests and debug builds (never in release builds).
    public var fastKDF: Bool
    /// Biometric unlock (R-MAC-3, R-IOS-5). The defaults are "unavailable", so existing call sites
    /// and tests are unchanged until a platform supplies real parts.
    public var biometrics: any BiometricAuthenticating
    public var biometricKeys: any BiometricKeyStore
    public var bootTime: any BootTimeSource
    /// The wait after wrong master passwords (ADR 0025). The default keeps its counter in memory.
    public var throttle: UnlockThrottle

    public init(
        secrets: any SecretStore,
        vault: any VaultStore,
        transport: any HTTPTransport,
        clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping @Sendable () -> Date = { Date() },
        apiOrigin: String,
        clientVersion: String,
        platform: String = APIClient.platform,
        fastKDF: Bool = false,
        biometrics: any BiometricAuthenticating = UnavailableBiometrics(),
        biometricKeys: any BiometricKeyStore = UnavailableBiometricKeyStore(),
        bootTime: any BootTimeSource = SystemBootTime(),
        throttle: UnlockThrottle = .inMemory()
    ) {
        self.secrets = secrets
        self.vault = vault
        self.transport = transport
        self.clock = clock
        self.now = now
        self.apiOrigin = apiOrigin
        self.clientVersion = clientVersion
        self.platform = platform
        self.fastKDF = fastKDF
        self.biometrics = biometrics
        self.biometricKeys = biometricKeys
        self.bootTime = bootTime
        self.throttle = throttle
    }

    func api(origin: String? = nil) -> APIClient {
        APIClient(
            transport: transport, origin: origin ?? apiOrigin, clientVersion: clientVersion, platform: platform)
    }
}
