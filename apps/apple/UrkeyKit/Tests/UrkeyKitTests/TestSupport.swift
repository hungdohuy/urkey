import Foundation
@testable import UrkeyKit

// Shared helpers for the flow tests. Test data only.

let password = "test-only master password"

/// One simulated Mac: its own secret store, vault files and transport.
struct Device {
    let environment: UrkeyEnvironment
    let secrets: InMemorySecretStore
    let vault: InMemoryVaultStore
    let transport: FakeTransport

    init(server: FakeAccountServer, transport custom: FakeTransport? = nil, clock: any Clock<Duration> = ContinuousClock(), platform: String = APIClient.platform,
         throttle: UnlockThrottle = .inMemory()) {
        secrets = InMemorySecretStore()
        vault = InMemoryVaultStore()
        transport = custom ?? server.transport
        environment = UrkeyEnvironment(
            secrets: secrets, vault: vault, transport: transport, clock: clock,
            apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", platform: platform, fastKDF: true, throttle: throttle)
    }

    var service: AccountService { AccountService(environment: environment) }
}

func secret(_ text: String) -> SecretBytes { SecretBytes(utf8: text) }

func create(_ device: Device, email: String = "Alice@Example.test ") async throws
    -> (session: VaultSession, kit: EmergencyKit)
{
    try await device.service.createAccount(email: email, password: secret(password), deviceName: "Test Mac")
}

func parseSecretKeyBytes(_ text: String) throws -> Data { try UrkeyCoreParse.secretKey(text) }

/// A clock whose sleeps return at once, so retry delays do not slow the tests down.
struct ImmediateClock: Clock {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (a: Instant, b: Instant) -> Bool { a.offset < b.offset }
    }

    var now: Instant { Instant(offset: .zero) }
    var minimumResolution: Duration { .nanoseconds(1) }
    func sleep(until deadline: Instant, tolerance: Duration?) async throws {}
}
