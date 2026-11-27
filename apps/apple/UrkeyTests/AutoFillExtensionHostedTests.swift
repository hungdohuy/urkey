import Foundation
import Testing
@testable import UrkeyKit

// N4.5 (docs/architecture/ios-app.md §4.2, §6): the AutoFill extension is built into the iOS app and
// reads what the app wrote. The system AutoFill UI cannot be driven headlessly, so these app-hosted
// tests check what a build can: the appex is embedded with the right Info.plist, and the session the
// extension builds reads a profile from the shared App Group container and a Secret Key from the
// shared Keychain group, as separate stores, the way the two processes will.

#if os(iOS)
private func plistValue(_ key: String, in bundle: Bundle = .main) -> String? {
    guard let text = bundle.object(forInfoDictionaryKey: key) as? String, !text.isEmpty, !text.contains("$(") else { return nil }
    return text
}

private let keychainGroup = plistValue("URKEY_KEYCHAIN_GROUP")
private let appGroup = plistValue("URKEY_APP_GROUP")

private func extensionBundle() throws -> Bundle {
    let url = try #require(Bundle.main.builtInPlugInsURL?.appendingPathComponent("UrkeyAutoFill.appex"))
    return try #require(Bundle(url: url), "UrkeyAutoFill.appex is not embedded in the app")
}

@Test func theAutoFillExtensionIsEmbeddedWithTheCredentialProviderKeys() throws {
    let bundle = try extensionBundle()
    #expect(bundle.bundleIdentifier == "dev.urkey.app.autofill")
    #expect(bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "UrKey")
    let ext = try #require(bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any])
    #expect(ext["NSExtensionPointIdentifier"] as? String == "com.apple.authentication-services-credential-provider-ui")
    #expect(ext["NSExtensionPrincipalClass"] as? String == "UrkeyAutoFill.CredentialProviderViewController")
    let attributes = try #require(ext["NSExtensionAttributes"] as? [String: Any])
    let capabilities = try #require(attributes["ASCredentialProviderExtensionCapabilities"] as? [String: Bool])
    #expect(capabilities == ["ProvidesPasswords": true, "ProvidesOneTimeCodes": true, "ShowsConfigurationUI": false])
}

@Test func theExtensionSharesTheAppsGroupsAndHasNoServerSettings() throws {
    let bundle = try extensionBundle()
    #expect(plistValue("URKEY_KEYCHAIN_GROUP", in: bundle) == keychainGroup)
    #expect(plistValue("URKEY_APP_GROUP", in: bundle) == appGroup)
    #expect(bundle.object(forInfoDictionaryKey: "URKEY_API_ORIGIN") == nil)   // it never talks to a server
    #expect(bundle.object(forInfoDictionaryKey: "NSAppTransportSecurity") == nil)
}

private struct EnoughMemory: MemoryProbe { func availableBytes() -> UInt64 { UInt64.max } }

@Test(.enabled(if: keychainGroup != nil && appGroup != nil, "needs the shared groups (iOS simulator, or Local.xcconfig with a team id)"))
func theExtensionSessionReadsTheAppsGroupContainerAndKeychainGroup() async throws {
    let keychain = try #require(keychainGroup)
    let groupId = try #require(appGroup)
    let group = try #require(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupId))
    let directory = group.appendingPathComponent("autofill-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let service = "dev.urkey.tests.autofill.\(UUID().uuidString)"

    // The app's side: a profile in the container and the Secret Key in the shared Keychain group.
    let appSecrets = KeychainSecretStore(service: service, accessGroup: keychain)
    let name = SecretName.accountSecretKey(accountId: "AUTOFILLTEST")
    defer { try? appSecrets.delete(name) }
    var profile = Profile(accountId: "AUTOFILLTEST", email: "a@example.test", deviceId: "DEVICE", deviceName: "iPhone", apiOrigin: "http://localhost:8787")
    try FileVaultStore(directory: directory).writeProfile(profile)

    // The extension's side: fresh store objects, read-only. No Secret Key yet, then no account state, then revoked.
    func session() -> AutoFillSession {
        AutoFillSession(
            vault: FileVaultStore(directory: directory), secrets: KeychainSecretStore(service: service, accessGroup: keychain),
            memory: EnoughMemory())
    }
    #expect(await session().check() == .needsSecretKey)
    try appSecrets.write(name, SecretBytes(Data([1, 2, 3, 4])))
    #expect(await session().check() == .needsFirstSync)   // the profile has no account state yet
    profile.revoked = true
    try FileVaultStore(directory: directory).writeProfile(profile)
    #expect(await session().check() == .revoked)

    // A write through the extension's store is refused and leaves the file as the app wrote it.
    let readOnly = ReadOnlyVaultStore(FileVaultStore(directory: directory))
    #expect(throws: UrkeyError.invalid("read-only")) { try readOnly.writeProfile(profile) }
    #expect(try FileVaultStore(directory: directory).readProfile()?.revoked == true)
}
#endif
