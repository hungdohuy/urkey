import Foundation
import Security
import Testing
@testable import UrkeyKit

// N4.1 (docs/architecture/ios-app.md §4.3): the AutoFill extension will share a Keychain access group
// and an App Group container with the app. The design assumes the iOS simulator honours both
// entitlements of an ad-hoc build, with no team id. These app-hosted tests check that assumption:
// they write a Keychain item with the group and a file in the group container, and read both back.
// The groups come from the app's Info.plist (Config/Base.xcconfig); where the build has none (macOS
// without a team id) the tests are skipped and say so.

private func plistValue(_ key: String) -> String? {
    guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String, !text.isEmpty, !text.contains("$(") else {
        return nil
    }
    return text
}

private let keychainGroup = plistValue("URKEY_KEYCHAIN_GROUP")
private let appGroup = plistValue("URKEY_APP_GROUP")

@Test(.enabled(if: keychainGroup != nil, "needs the shared Keychain access group (iOS simulator, or Local.xcconfig with a team id)"))
func hostedKeychainAccessGroupRoundTripWithoutATeamId() throws {
    let group = try #require(keychainGroup)
    let store = KeychainSecretStore(service: "dev.urkey.tests.group.\(UUID().uuidString)", accessGroup: group)
    let name = SecretName.accountSecretKey(accountId: "GROUPTEST")
    defer { try? store.delete(name) }

    try store.write(name, SecretBytes(Data([4, 3, 2, 1])))
    #expect(try store.read(name)?.withData { $0 } == Data([4, 3, 2, 1]))
    let attributes = try #require(try store.attributes(of: name))
    #expect(attributes[kSecAttrAccessGroup as String] as? String == group)
    #expect(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    #expect((attributes[kSecAttrSynchronizable as String] as? Bool ?? false) == false)

    // A group the app is not entitled to is refused: the entitlement, not the name, grants access.
    let foreign = KeychainSecretStore(service: "dev.urkey.tests.group.\(UUID().uuidString)", accessGroup: "ZZZZZZZZZZ.dev.urkey.not.ours")
    #expect(throws: (any Error).self) { try foreign.write(name, SecretBytes(Data([1]))) }
}

@Test(.enabled(if: appGroup != nil, "needs the App Group (iOS simulator, or Local.xcconfig with a team id)"))
func hostedAppGroupContainerRoundTripWithoutATeamId() throws {
    let group = try #require(appGroup)
    let container = try #require(
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
        "the simulator gave no container for \(group)")

    // A plain file.
    let file = container.appendingPathComponent("urkey-hosted-test-\(UUID().uuidString).txt")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("shared".utf8).write(to: file, options: .atomic)
    #expect(try Data(contentsOf: file) == Data("shared".utf8))

    // The directory the app really uses, with the real store.
    let directory = try VaultContainer.defaultDirectory(appGroup: group)
    #expect(directory.path.hasPrefix(container.path))
    let store = FileVaultStore(directory: directory.deletingLastPathComponent().appendingPathComponent("urkey-hosted-test-\(UUID().uuidString)"))
    defer { try? store.deleteAll() }
    try store.writeSync("{\"test\":true}")
    #expect(try store.readSync() == "{\"test\":true}")
}
