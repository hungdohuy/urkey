import Foundation
import Security
import Testing
@testable import UrkeyKit

// MARK: FileVaultStore

private func tempDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("urkey-test-\(UUID().uuidString)", isDirectory: true)
}

private func permissions(_ url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes[.posixPermissions] as? Int ?? -1) & 0o777
}

private let sampleProfile = Profile(
    accountId: "ACCT", email: "test@example.test", deviceId: "DEV", deviceName: "My Mac",
    apiOrigin: "http://localhost:8787",
    account: .object(["keyset_version": .number(3), "unlock_env": .string("ENV")]),
    pendingAccount: .object(["keyset_version": .number(4)]), kitConfirmed: true, needsSecretKey: false)

@Test func missingFilesReadAsNothing() throws {
    let store = FileVaultStore(directory: tempDirectory())
    #expect(try store.readSync() == nil)
    #expect(try store.readProfile() == nil)
    try store.deleteAll()   // nothing to delete is fine
}

@Test func syncStateRoundTripsThroughTheHeaderedFile() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileVaultStore(directory: dir)
    let json = #"{"cursor":7,"note":"line one\nline two"}"#
    try store.writeSync(json)
    #expect(try store.readSync() == json)
    let raw = try String(contentsOf: dir.appendingPathComponent("sync.json"), encoding: .utf8)
    #expect(raw.hasPrefix("{\"format\":\"urkey-sync\",\"version\":1}\n"))
    try store.writeSync("{}")
    #expect(try store.readSync() == "{}")
}

@Test func profileRoundTripsWithSnakeCaseKeys() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileVaultStore(directory: dir)
    try store.writeProfile(sampleProfile)
    #expect(try store.readProfile() == sampleProfile)
    let raw = try String(contentsOf: dir.appendingPathComponent("profile.json"), encoding: .utf8)
    for key in ["\"account_id\"", "\"device_name\"", "\"api_origin\"", "\"pending_account\"", "\"kit_confirmed\"",
                "\"needs_secret_key\"", "\"version\":1"] {
        #expect(raw.contains(key))
    }
    #expect(try sampleProfile.accountJSON()?.contains("\"unlock_env\"") == true)
}

@Test func unknownVersionsAndDamagedFilesAreRefused() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let store = FileVaultStore(directory: dir)
    func put(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: dir.appendingPathComponent(name))
    }

    try put("profile.json", #"{"version":3,"account_id":"A"}"#)
    #expect(throws: UrkeyError.invalid("profile version")) { try store.readProfile() }
    try put("profile.json", "not json")
    #expect(throws: UrkeyError.invalid("profile file")) { try store.readProfile() }
    try put("profile.json", #"{"version":1}"#)   // right version, missing fields
    #expect(throws: UrkeyError.invalid("profile file")) { try store.readProfile() }

    try put("sync.json", "{\"format\":\"urkey-sync\",\"version\":2}\n{}")
    #expect(throws: UrkeyError.invalid("sync version")) { try store.readSync() }
    try put("sync.json", "{\"format\":\"something-else\",\"version\":1}\n{}")
    #expect(throws: UrkeyError.invalid("sync file")) { try store.readSync() }
    try put("sync.json", "{}")   // no header line
    #expect(throws: UrkeyError.invalid("sync file")) { try store.readSync() }
}

@Test func writesAreAtomicAndPrivate() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileVaultStore(directory: dir)
    try store.writeProfile(sampleProfile)
    try store.writeSync("{}")
    try store.writeSync(#"{"again":true}"#)
    // Only the two files remain: no temp files are left behind by the rename.
    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    #expect(names == ["profile.json", "sync.json"])
    #expect(try permissions(dir) == 0o700)
    #expect(try permissions(dir.appendingPathComponent("profile.json")) == 0o600)
    #expect(try permissions(dir.appendingPathComponent("sync.json")) == 0o600)
}

@Test func deleteAllRemovesBothFiles() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileVaultStore(directory: dir)
    try store.writeProfile(sampleProfile)
    try store.writeSync("{}")
    try store.deleteAll()
    #expect(try store.readProfile() == nil && store.readSync() == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
}

@Test func theDefaultDirectoryIsUrkeyUnderApplicationSupport() throws {
    let url = try VaultContainer.defaultDirectory(appGroup: nil)
    #expect(url.lastPathComponent == "urkey")
    #expect(url.deletingLastPathComponent().lastPathComponent == "Application Support")
    // With an App Group the directory moves into that group's container.
    let grouped = try VaultContainer.defaultDirectory(appGroup: "group.dev.urkey.shared")
    #expect(grouped.lastPathComponent == "urkey")
}

@Test func inMemoryVaultStoreMatchesTheFileStoreContract() throws {
    let store = InMemoryVaultStore()
    #expect(try store.readProfile() == nil)
    try store.writeProfile(sampleProfile)
    try store.writeSync("{}")
    #expect(try store.readProfile() == sampleProfile && store.readSync() == "{}")
    try store.deleteAll()
    #expect(try store.readProfile() == nil && store.readSync() == nil)
}

// MARK: KeychainSecretStore (R-MAC-2 evidence)
//
// The Keychain needs a host with a keychain entitlement (an application identifier). A bare
// `swift test` or `xcodebuild test` bundle has none (errSecMissingEntitlement, -34018), on macOS
// and on the iOS simulator alike. These tests therefore run only where the host has one, which
// the probe below detects, and are reported as skipped otherwise. The app-hosted test target of
// the Xcode project (design §6.4, task 9) is where they run, so the R-MAC-2 attribute evidence is
// NOT produced by the package tests alone.

private let keychainUsable: Bool = {
    let store = KeychainSecretStore(service: "dev.urkey.tests.probe.\(UUID().uuidString)")
    let name = SecretName.deviceSeed(deviceId: "PROBE")
    defer { try? store.delete(name) }
    return (try? store.write(name, SecretBytes(Data([1])))) != nil
}()

@Test(.enabled(if: keychainUsable, "needs a host with a keychain entitlement"))
func keychainItemsAreThisDeviceOnlyAndNotSynchronizable() throws {
    let store = KeychainSecretStore(service: "dev.urkey.tests.\(UUID().uuidString)")
    let name = SecretName.accountSecretKey(accountId: "TESTACCOUNT")
    defer { try? store.delete(name) }

    #expect(try store.read(name) == nil)
    try store.write(name, SecretBytes(Data([1, 2, 3, 4])))
    #expect(try store.read(name)?.withData { $0 } == Data([1, 2, 3, 4]))

    let attributes = try #require(try store.attributes(of: name))
    #expect(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    #expect((attributes[kSecAttrSynchronizable as String] as? Bool ?? false) == false)
    #expect(attributes[kSecAttrAccount as String] as? String == "ask:TESTACCOUNT")
    #expect(attributes[kSecAttrLabel as String] as? String == "UrKey Secret Key")
}

@Test(.enabled(if: keychainUsable, "needs a host with a keychain entitlement"))
func keychainWritesReplaceAndDeleteIsIdempotent() throws {
    let store = KeychainSecretStore(service: "dev.urkey.tests.\(UUID().uuidString)")
    let name = SecretName.deviceSeed(deviceId: "TESTDEVICE")
    defer { try? store.delete(name) }

    try store.write(name, SecretBytes(Data([1])))
    try store.write(name, SecretBytes(Data([9, 9])))
    #expect(try store.read(name)?.withData { $0 } == Data([9, 9]))
    try store.delete(name)
    try store.delete(name)
    #expect(try store.read(name) == nil)
}

@Test(.enabled(if: keychainUsable, "needs a host with a keychain entitlement"))
func aDeviceIdentitySurvivesInTheKeychain() throws {
    let store = KeychainSecretStore(service: "dev.urkey.tests.\(UUID().uuidString)")
    let identity = try DeviceIdentity.create(in: store)
    defer { try? identity.delete(from: store) }
    #expect(try DeviceIdentity.load(deviceId: identity.deviceId, from: store) == identity)
}

/// The opposite case, so something about the Keychain store is always checked: without an
/// entitlement the failure is one plain error carrying only the status number.
@Test(.enabled(if: !keychainUsable, "only meaningful on a host without a keychain entitlement"))
func keychainFailuresCarryOnlyTheStatus() {
    let store = KeychainSecretStore(service: "dev.urkey.tests.\(UUID().uuidString)")
    let name = SecretName.accountSecretKey(accountId: "TESTACCOUNT")
    #expect(throws: UrkeyError.invalid("keychain: -34018")) {
        try store.write(name, SecretBytes(Data([1, 2, 3])))
    }
}

private let legacyKeychainUsable: Bool = {
    let store = KeychainSecretStore(service: "dev.urkey.tests.probe.\(UUID().uuidString)", fallbackToLegacyKeychain: true)
    let name = SecretName.deviceSeed(deviceId: "PROBE")
    defer { try? store.delete(name) }
    return (try? store.write(name, SecretBytes(Data([1])))) != nil
}()

/// A debug build without a team id stores items in the login keychain. A relaunched app (a new store, so
/// no memory of the earlier fallback) must still find them: the data protection keychain answers "not
/// found" for them, which once made a signed-in ad-hoc Mac app ask for its Secret Key after every restart.
@Test(.enabled(if: !keychainUsable && legacyKeychainUsable, "needs a host without a team id but with a login keychain"))
func aRelaunchedAdHocAppStillFindsItsSecretKey() throws {
    let service = "dev.urkey.tests.\(UUID().uuidString)"
    let name = SecretName.accountSecretKey(accountId: "TESTACCOUNT")
    let first = KeychainSecretStore(service: service, fallbackToLegacyKeychain: true)
    defer { try? first.delete(name) }
    try first.write(name, SecretBytes(Data([4, 5, 6])))

    let relaunched = KeychainSecretStore(service: service, fallbackToLegacyKeychain: true)
    #expect(try relaunched.read(name)?.withData { $0 } == Data([4, 5, 6]))
    // Without the fallback (a release build) it must not look in the login keychain.
    let release = KeychainSecretStore(service: service)
    #expect((try? release.read(name)) == nil)
}

#if os(macOS)
/// Every ad-hoc build counts as another app to the login keychain, which then refuses `SecItemDelete`
/// (-25244). `/usr/bin/security` plays the earlier build here. Once, a Mac with a vault from an earlier
/// build could not remove it: "Something went wrong" on the lock screen, with no way out.
@Test(.enabled(if: !keychainUsable && legacyKeychainUsable, "needs a host without a team id but with a login keychain"))
func itemsOfAnEarlierBuildCanBeDeletedAndReplaced() throws {
    let service = "dev.urkey.tests.\(UUID().uuidString)"
    let name = SecretName.deviceSeed(deviceId: "TESTDEVICE")
    func storeAsAnotherApp() throws {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        tool.arguments = ["add-generic-password", "-s", service, "-a", name.account, "-w", "test-only"]
        try tool.run()
        tool.waitUntilExit()
        try #require(tool.terminationStatus == 0)
    }
    let store = KeychainSecretStore(service: service, fallbackToLegacyKeychain: true)
    defer { try? store.delete(name) }

    try storeAsAnotherApp()
    try store.delete(name)
    #expect(try store.attributes(of: name) == nil)

    try storeAsAnotherApp()
    try store.write(name, SecretBytes(Data([7, 8])))
    #expect(try store.read(name)?.withData { $0 } == Data([7, 8]))
}
#endif
