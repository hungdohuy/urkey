import Foundation
import Testing
@testable import UrkeyKit

// End to end against a real local Worker (design §6.3): real HTTP, real Ed25519 verification by the
// Worker, real envelopes. Runs only when URKEY_E2E_API is set (`scripts/apple.sh e2e`). The Worker's
// local D1 is wiped per run. Test data only.

private let apiOrigin = ProcessInfo.processInfo.environment["URKEY_E2E_API"]
private let enabled = apiOrigin != nil

private struct Device {
    let environment: Environment
    let secrets = InMemorySecretStore()
    let vault = InMemoryVaultStore()

    init(_ name: String) {
        // The Worker's API_ORIGIN is signed into login messages and must match exactly.
        environment = Environment(
            secrets: secrets, vault: vault, transport: URLSessionTransport(),
            apiOrigin: apiOrigin ?? "", clientVersion: "0.1.0", fastKDF: true)
    }

    var service: AccountService { AccountService(environment: environment) }
}

private func secret(_ text: String) -> SecretBytes { SecretBytes(utf8: text) }

@Test(.enabled(if: enabled, "set URKEY_E2E_API (scripts/apple.sh e2e)"))
func createSignInRecoverAndRevokeAgainstTheRealWorker() async throws {
    let email = "e2e-\(UUID().uuidString.lowercased())@example.test"
    let password = "test-only e2e password"

    // 1. Device A creates the account; the Worker verifies CryptoKit's signature over the core's message.
    let a = Device("A")
    let (first, kit) = try await a.service.createAccount(email: email, password: secret(password), deviceName: "E2E A")
    #expect(await first.isUnlocked)
    try await first.confirmKit()
    await first.lock()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await first.unlock(password: secret("wrong password")) }
    try await first.unlock(password: secret(password))

    // 2. A session refresh with the device key is accepted by the Worker (WebCrypto verification).
    await first.session.drop()
    try await first.refreshAccount()
    #expect(await first.session.hasSession)

    // 3. Device B signs in with the Emergency Kit and unlocks.
    let b = Device("B")
    let second = try await b.service.signIn(
        email: email, password: secret(password), secretKeyText: secret(kit.secretKeyText), deviceName: "E2E B")
    #expect(await second.isUnlocked)
    await second.session.drop()
    try await second.refreshAccount()

    // 4. A wrong password and an unknown email are both the one sign-in message.
    let d = Device("D")
    await #expect(throws: UrkeyError.signInFailed) {
        _ = try await d.service.signIn(
            email: email, password: secret("not the password"), secretKeyText: secret(kit.secretKeyText),
            deviceName: "E2E D")
    }
    await #expect(throws: UrkeyError.signInFailed) {
        _ = try await d.service.signIn(
            email: "nobody-\(UUID().uuidString.lowercased())@example.test", password: secret(password),
            secretKeyText: secret(kit.secretKeyText), deviceName: "E2E D")
    }
    #expect(d.secrets.names.isEmpty)   // failed sign-ins leave nothing behind

    // 5. Recovery with the Recovery Key on device C replaces every credential.
    let c = Device("C")
    let attempt = try await c.service.beginRecovery(
        email: email, recoveryKeyText: secret(kit.recoveryKeyText), deviceName: "E2E C")
    let (recovered, newKit) = try await attempt.finish(newPassword: secret("new e2e password"))
    #expect(newKit.secretKeyText != kit.secretKeyText && newKit.recoveryKeyText != kit.recoveryKeyText)
    await recovered.lock()
    await #expect(throws: UrkeyError.couldNotUnlock) { try await recovered.unlock(password: secret(password)) }
    try await recovered.unlock(password: secret("new e2e password"))

    // 6. Recovery signed out A and B: their next calls are `revoked` (real 401 device_revoked).
    await first.session.drop()
    await #expect(throws: UrkeyError.revoked) { try await first.refreshAccount() }
    await second.session.drop()
    await #expect(throws: UrkeyError.revoked) { try await second.refreshAccount() }
    #expect(await first.handleRevoked() == 0)
    try await first.removeLocalAccount()
    #expect(a.secrets.names.isEmpty)

    // 7. Signing out of C removes everything local.
    try await recovered.signOut()
    #expect(c.secrets.names.isEmpty)
}
