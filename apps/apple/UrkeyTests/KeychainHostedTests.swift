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

// MARK: biometric unlock key item (N5.4, biometric-unlock.md §3.1, crypto §8.4)

private let biometricGroup = (Bundle.main.object(forInfoDictionaryKey: "URKEY_KEYCHAIN_GROUP") as? String)
    .flatMap { $0.isEmpty || $0.contains("$(") ? nil : $0 }

/// Whether this host accepts a `WhenPasscodeSetThisDeviceOnly` + `.biometryCurrentSet` item at all.
/// A build without a team id (macOS ad hoc) or a simulator without a passcode may refuse it; then
/// the attribute test below is skipped with this reason and the check stays an owner/device row
/// (biometric-unlock.md §6). A skipped test is not a pass.
private let biometricItemsUsable: Bool = {
    let store = KeychainBiometricKeyStore(
        service: "dev.urkey.tests.probe.\(UUID().uuidString)", accessGroup: biometricGroup)
    defer { try? store.delete(accountId: "PROBE") }
    return (try? store.store(SecretBytes(Data([1])), accountId: "PROBE")) != nil
}()

@Test(.enabled(
    if: biometricItemsUsable,
    "this host refuses biometric access-control items (no team id, or no passcode set): owner/device-only check"))
func hostedBiometricKeyItemIsBiometryBoundThisDeviceOnlyAndNotSynchronizable() async throws {
    let store = KeychainBiometricKeyStore(
        service: "dev.urkey.tests.biometric.\(UUID().uuidString)", accessGroup: biometricGroup)
    defer { try? store.delete(accountId: "TESTACCOUNT") }

    try store.store(SecretBytes(Data(repeating: 7, count: 32)), accountId: "TESTACCOUNT")
    #expect(try store.exists(accountId: "TESTACCOUNT"), "a non-prompting existence check sees it")
    let attributes = try #require(try store.attributes(accountId: "TESTACCOUNT"))
    #expect(attributes[kSecAttrAccount as String] as? String == "buk:TESTACCOUNT")
    #expect(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly as String)
    #expect(attributes[kSecAttrAccessControl as String] != nil, "biometric access control is set")
    #expect((attributes[kSecAttrSynchronizable as String] as? Bool ?? false) == false)
    if let biometricGroup {
        #expect(attributes[kSecAttrAccessGroup as String] as? String == biometricGroup)
    }
    // Replaced, not duplicated; deleting needs no authentication.
    try store.store(SecretBytes(Data(repeating: 8, count: 32)), accountId: "TESTACCOUNT")
    try store.delete(accountId: "TESTACCOUNT")
    #expect(try !store.exists(accountId: "TESTACCOUNT"))
}

/// Without a team id there is no legacy-keychain fallback: the store says "unavailable" and stores
/// nothing (Q-N5-9).
@Test(.enabled(if: !keychainUsable, "only meaningful in a build without a team id"))
func hostedBiometricKeyStoreWithoutATeamIdReportsUnavailableAndStoresNothing() throws {
    let store = KeychainBiometricKeyStore(service: "dev.urkey.tests.biometric.\(UUID().uuidString)")
    #expect(throws: BiometricError.unavailable) {
        try store.store(SecretBytes(Data(repeating: 1, count: 32)), accountId: "TESTACCOUNT")
    }
    #expect(try !store.exists(accountId: "TESTACCOUNT"))
}
