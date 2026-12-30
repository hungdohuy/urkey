// Only in UrKey Dev (`scripts/apple.sh app` sets the flag). Not `#if DEBUG`: the public download is a Debug build too.
#if URKEY_DEV_APP && os(macOS)
import Foundation
import UrkeyAppModel
import UrkeyKit

/// `scripts/dev.sh mac --demo`: opens UrKey Dev signed in and unlocked with the FAKE account that `scripts/dev.sh seed`
/// wrote to target/test-account.txt. The path comes as `-UrkeyDemoAccount <path>`; nothing else is accepted than a seeded
/// account on the local API.
struct DemoAccount {
    let email: String, password: String, secretKey: String

    init?(text: String) {
        func value(_ name: String) -> String? {
            text.split(separator: "\n").first { $0.hasPrefix(name + ":") }
                .map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
        }
        guard value("Server") == "http://localhost:8787", let email = value("Email"), Self.isSeeded(email),
              let password = value("Master password"), let secretKey = value("Secret Key") else { return nil }
        (self.email, self.password, self.secretKey) = (email, password, secretKey)
    }

    static func isSeeded(_ email: String) -> Bool { email.hasPrefix("demo-") && email.hasSuffix("@example.test") }

    private static var path: String? {
        guard Bundle.main.bundleIdentifier == "dev.urkey.app.dev" else { return nil }
        return UserDefaults.standard.string(forKey: "UrkeyDemoAccount")
    }

    /// This start is for the demo account: it has its own files, beside those of an account signed in to by hand.
    static var isRequested: Bool { path != nil }

    @MainActor private static var isUsed = false

    /// The account of this start of the app, once: a lock later stays a lock.
    @MainActor static func takeFromLaunchArguments() -> DemoAccount? {
        guard !isUsed, let path else { return nil }
        isUsed = true
        return (try? String(contentsOfFile: path, encoding: .utf8)).flatMap(DemoAccount.init(text:))
    }

    /// Unlocks the saved account if it is this one. An older seeded account makes room for this one; any other stays locked.
    @MainActor func open(in app: AppModel) async {
        if case .locked = app.phase, let saved = await app.accountEmail(), saved != email {
            guard Self.isSeeded(saved) else { return }
            try? await app.removeLocalAccount()
        }
        switch app.phase {
        case .locked:
            let lock = LockModel(app: app)
            lock.password = password
            await lock.unlock()
        case .welcome:
            let form = OnboardingModel(app: app, deviceName: "UrKey Dev")
            form.go(to: .signIn)
            (form.email, form.password, form.secretKeyText) = (email, password, secretKey)
            await form.signIn()
        default: break
        }
    }
}

/// The keys of the FAKE account, in plain files of the test app's sandbox. Not the Keychain: every ad-hoc build counts as
/// another app there, so macOS would ask for the login password after each build. Never for anything but `DemoAccount`.
struct DemoSecretStore: SecretStore {
    let directory: URL

    private func url(_ name: SecretName) -> URL {
        switch name {
        case .accountSecretKey(let id): directory.appendingPathComponent("fake-secret-key-\(id)")
        case .deviceSeed(let id): directory.appendingPathComponent("fake-device-key-\(id)")
        }
    }

    func read(_ name: SecretName) throws -> SecretBytes? {
        FileManager.default.fileExists(atPath: url(name).path) ? SecretBytes(try Data(contentsOf: url(name))) : nil
    }

    func write(_ name: SecretName, _ value: SecretBytes) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try value.withData { try $0.write(to: url(name), options: .atomic) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(name).path)
    }

    func delete(_ name: SecretName) throws {
        if FileManager.default.fileExists(atPath: url(name).path) { try FileManager.default.removeItem(at: url(name)) }
    }
}
#endif
