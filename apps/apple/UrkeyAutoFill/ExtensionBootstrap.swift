import Foundation
import UrkeyKit

/// Builds the extension's session (ios-app.md §6.2): the profile and sync state read from the App
/// Group container, the Secret Key read from the shared Keychain group. Nothing else, and nothing
/// is written: the session wraps the store read-only. A request gets its own session, never a shared one.
enum ExtensionBootstrap {
    static func makeSession() -> AutoFillSession {
        let info = Bundle.main
        let keychainGroup = nonEmpty(info.object(forInfoDictionaryKey: "URKEY_KEYCHAIN_GROUP"))
        let appGroup = nonEmpty(info.object(forInfoDictionaryKey: "URKEY_APP_GROUP"))
        // iOS has no legacy keychain, so there is no fallback (and no network client at all).
        let secrets = KeychainSecretStore(accessGroup: keychainGroup, fallbackToLegacyKeychain: false)
        let directory =
            (try? VaultContainer.defaultDirectory(appGroup: appGroup))
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("urkey")
        return AutoFillSession(vault: FileVaultStore(directory: directory), secrets: secrets)
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }
}
