import Foundation
import Security
import Testing
@testable import UrkeyKit

// App-hosted tests (design §6.4). A package test bundle has no keychain entitlement; this bundle runs
// inside the app, so these are the tests of R-MAC-2 (ADR 0006, ADR 0021). The data protection
// keychain with an access group needs a build signed with a team id (apps/apple/Config/
// Local.xcconfig.example, owner step O-18): without one these tests skip, and say so.

private let keychainUsable: Bool = {
    let store = KeychainSecretStore(service: "dev.urkey.tests.probe.\(UUID().uuidString)")
    let name = SecretName.deviceSeed(deviceId: "PROBE")
    defer { try? store.delete(name) }
    return (try? store.write(name, SecretBytes(Data([1])))) != nil
}()

@Test(.enabled(if: keychainUsable, "needs a build signed with a team id (Local.xcconfig, O-18)"))
func hostedKeychainItemsAreThisDeviceOnlyAndNotSynchronizable() throws {
    let store = KeychainSecretStore(service: "dev.urkey.tests.\(UUID().uuidString)")
    let name = SecretName.accountSecretKey(accountId: "TESTACCOUNT")
    defer { try? store.delete(name) }

    try store.write(name, SecretBytes(Data([1, 2, 3, 4])))
    #expect(try store.read(name)?.withData { $0 } == Data([1, 2, 3, 4]))
    let attributes = try #require(try store.attributes(of: name))
    #expect(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    #expect((attributes[kSecAttrSynchronizable as String] as? Bool ?? false) == false)
    #expect(attributes[kSecAttrAccount as String] as? String == "ask:TESTACCOUNT")
}

@Test(.enabled(if: keychainUsable, "needs a build signed with a team id (Local.xcconfig, O-18)"))
func hostedDeviceIdentitySurvivesInTheKeychain() throws {
    let store = KeychainSecretStore(service: "dev.urkey.tests.\(UUID().uuidString)")
    let identity = try DeviceIdentity.create(in: store)
    defer { try? identity.delete(from: store) }
    #expect(try DeviceIdentity.load(deviceId: identity.deviceId, from: store) == identity)
}

/// Without a team id the data protection keychain is refused with one plain error, and a debug
/// build's opt-in fallback uses the login keychain with the same names (design §2.2).
@Test(.enabled(if: !keychainUsable, "only meaningful in a build without a team id"))
func hostedWithoutATeamIdTheDataProtectionKeychainIsRefusedWithOnePlainError() {
    let store = KeychainSecretStore(service: "dev.urkey.tests.\(UUID().uuidString)")
    #expect(throws: UrkeyError.invalid("keychain: -34018")) {
        try store.write(.accountSecretKey(accountId: "TESTACCOUNT"), SecretBytes(Data([1])))
    }
}

@Test(.enabled(if: !keychainUsable, "only meaningful in a build without a team id"))
func hostedDebugFallbackUsesTheLoginKeychainAndCleansUp() throws {
    let store = KeychainSecretStore(service: "dev.urkey.tests.\(UUID().uuidString)", fallbackToLegacyKeychain: true)
    let name = SecretName.deviceSeed(deviceId: "TESTDEVICE")
    defer { try? store.delete(name) }

    try store.write(name, SecretBytes(Data([9, 8, 7])))
    #expect(try store.read(name)?.withData { $0 } == Data([9, 8, 7]))
    try store.write(name, SecretBytes(Data([1])))   // replaced, not duplicated
    #expect(try store.read(name)?.withData { $0 } == Data([1]))
    try store.delete(name)
    #expect(try store.read(name) == nil)
}
