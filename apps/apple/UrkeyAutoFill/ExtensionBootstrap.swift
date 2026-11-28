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
        // Biometric unlock (biometric-unlock.md §5, ADR 0024): the extension reads the wrap and the biometric
        // key and may delete them on a policy failure, never write. `AutoFillSession` wraps the store
        // read-only; no Argon2id runs on this path. The biometric Keychain item lives in the shared group.
        return AutoFillSession(
            vault: FileVaultStore(directory: directory), secrets: secrets,
            biometrics: LABiometrics(), biometricKeys: KeychainBiometricKeyStore(accessGroup: keychainGroup),
            bootTime: SystemBootTime(),
            // ADR 0025: the extension writes this one counter file, nothing else, even though its vault
            // store is read-only. The app reads the same file, so the wait is shared.
            throttle: UnlockThrottle(store: FileThrottleStore(directory: directory)))
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }
}
