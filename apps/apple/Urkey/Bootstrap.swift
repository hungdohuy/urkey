import Foundation
import UrkeyAppModel
import UrkeyKit
#if os(macOS)
import AppKit
#endif

/// `UserDefaults`-backed settings that outlive a run.
final class UserDefaultsSettings: SettingsStore {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var autoLockMinutes: Int {
        get { defaults.object(forKey: "autoLockMinutes") as? Int ?? SettingsModel.defaultAutoLockMinutes }
        set { defaults.set(newValue, forKey: "autoLockMinutes") }
    }

    /// iOS Quick fill: off unless the user turned it on (ios-app.md §6.7).
    var autoFillQuickFill: Bool {
        get { defaults.bool(forKey: "autoFillQuickFill") }
        set { defaults.set(newValue, forKey: "autoFillQuickFill") }
    }

    static let menuBarKey = "menuBarEnabled"

    /// macOS menu bar extra: on unless the user turned it off (menu-bar-quick-access.md §6).
    var menuBarEnabled: Bool {
        get { defaults.object(forKey: Self.menuBarKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.menuBarKey) }
    }

    /// Fetch a new login's site icon once at creation (ADR 0026): on unless turned off.
    var autoFetchIcons: Bool {
        get { defaults.object(forKey: "autoFetchIcons") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoFetchIcons") }
    }

    /// The Quick Access shortcut preset (raw value), or `nil` = off, the default.
    var quickAccessHotkey: String? {
        get { defaults.string(forKey: "quickAccessHotkey") }
        set { defaults.set(newValue, forKey: "quickAccessHotkey") }
    }
}

/// Builds the app model with the real services (design §5.1).
@MainActor
enum AppBootstrap {
    static func makeApp() -> AppModel {
        let defaults = UserDefaults.standard
        let info = Bundle.main

        // DEBUG-only launch arguments for the UI tests (design §6.4): in-memory secrets and files,
        // the local API, a short auto-lock. Compiled out of release builds.
        #if DEBUG
        // The app that hosts the unit tests is in test mode too: a team-signed one would open the real vault.
        let testMode = defaults.bool(forKey: "UrkeyTestMode") || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let originOverride = defaults.string(forKey: "UrkeyAPI")
        let autoLockSeconds = defaults.integer(forKey: "UrkeyAutoLockSeconds")
        // `-UrkeyFakeBiometric YES` (test mode only): a scripted fake instead of Touch ID / Face ID, so
        // the UI tests can drive biometric unlock without a sensor (biometric-unlock.md §6).
        let fakeBiometric = testMode && defaults.bool(forKey: "UrkeyFakeBiometric")
        // `-UrkeyThrottleFree 2 -UrkeyThrottleDelay 3` (test mode only): free wrong passwords and the
        // wait in seconds, so a UI test sees the throttle (ADR 0025).
        var throttlePolicy = ThrottlePolicy.standard
        if testMode, defaults.integer(forKey: "UrkeyThrottleFree") > 0, defaults.integer(forKey: "UrkeyThrottleDelay") > 0 {
            throttlePolicy = ThrottlePolicy(
                freeAttempts: defaults.integer(forKey: "UrkeyThrottleFree"),
                delays: [TimeInterval(defaults.integer(forKey: "UrkeyThrottleDelay"))])
        }
        #else
        let testMode = false
        let fakeBiometric = false
        let throttlePolicy = ThrottlePolicy.standard
        let originOverride: String? = nil
        let autoLockSeconds = 0
        #endif

        let origin = originOverride ?? (info.object(forInfoDictionaryKey: "URKEY_API_ORIGIN") as? String) ?? "http://localhost:8787"
        let version = (info.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"

        let secrets: any SecretStore
        let vault: any VaultStore
        let throttleStore: any ThrottleStore
        var biometrics: any BiometricAuthenticating = UnavailableBiometrics()
        var biometricKeys: any BiometricKeyStore = UnavailableBiometricKeyStore()
        #if os(macOS)
        let sshSettings: any SSHSettingsStore
        let sshSocket: URL?
        #endif
        if testMode {
            secrets = InMemorySecretStore()
            vault = InMemoryVaultStore()
            throttleStore = InMemoryThrottleStore()
            if fakeBiometric {
                #if os(iOS)
                biometrics = FakeBiometric(availability: .available(.faceID))
                #else
                biometrics = FakeBiometric(availability: .available(.touchID))
                #endif
                biometricKeys = InMemoryBiometricKeyStore()
            }
            #if os(macOS)
            sshSettings = InMemorySSHSettingsStore()
            sshSocket = try? VaultContainer.agentSocket()
            #endif
        } else {
            // The shared groups exist only in a build signed with a team id (Local.xcconfig, O-18).
            let keychainGroup = Self.nonEmpty(info.object(forInfoDictionaryKey: "URKEY_KEYCHAIN_GROUP"))
            let appGroup = Self.nonEmpty(info.object(forInfoDictionaryKey: "URKEY_APP_GROUP"))
            #if os(iOS)
            let fallback = false  // iOS has no legacy keychain
            #elseif DEBUG
            let fallback = true   // no team id: the login keychain, like the CLI (design §2.2)
            #else
            let fallback = false  // a release build never falls back
            #endif
            // The app for hand testing (`scripts/apple.sh app`) has its own Keychain items as well as its own sandbox.
            let isDevApp = info.bundleIdentifier == "dev.urkey.app.dev"
            let keychain = KeychainSecretStore(
                service: isDevApp ? "dev.urkey.app.dev" : KeychainSecretStore.defaultService,
                accessGroup: keychainGroup, fallbackToLegacyKeychain: fallback)
            let standardDirectory = (try? VaultContainer.defaultDirectory(appGroup: appGroup)) ?? FileManager.default.temporaryDirectory.appendingPathComponent("urkey")
            #if URKEY_DEV_APP && os(macOS)
            let directory = DemoAccount.isRequested ? standardDirectory.deletingLastPathComponent().appendingPathComponent("urkey-demo") : standardDirectory
            secrets = DemoAccount.isRequested ? DemoSecretStore(directory: directory) : keychain
            #else
            let directory = standardDirectory
            secrets = keychain
            #endif
            vault = FileVaultStore(directory: directory)
            throttleStore = FileThrottleStore(directory: directory)   // ADR 0025
            // Biometric unlock (R-MAC-3, R-IOS-5): the biometric Keychain item needs the data protection
            // keychain, which needs a team id. A Mac build without one (ad-hoc, Q-N5-9) reports it as
            // unavailable instead of storing a weaker item; iOS builds always have a team.
            #if os(macOS)
            if keychainGroup != nil {
                biometrics = LABiometrics()
                biometricKeys = KeychainBiometricKeyStore(accessGroup: keychainGroup)
            } else {
                biometrics = UnavailableBiometrics(.notInThisBuild)
            }
            #else
            biometrics = LABiometrics()
            biometricKeys = KeychainBiometricKeyStore(accessGroup: keychainGroup)
            #endif
            #if os(macOS)
            sshSettings = FileSSHSettingsStore(directory: directory)
            sshSocket = try? VaultContainer.agentSocket(appGroup: appGroup)
            #endif
        }

        let environment = UrkeyEnvironment(
            secrets: secrets, vault: vault, transport: URLSessionTransport(), apiOrigin: origin,
            clientVersion: version, platform: Self.clientPlatform, fastKDF: testMode,
            biometrics: biometrics, biometricKeys: biometricKeys, bootTime: SystemBootTime(),
            throttle: UnlockThrottle(store: throttleStore, policy: throttlePolicy))

        #if os(iOS)
        // Test mode must not touch the real system store of the simulator.
        let identityStore: (any CredentialIdentityStoring)? = testMode ? nil : SystemIdentityStore()
        #else
        let identityStore: (any CredentialIdentityStoring)? = nil
        #endif
        let app = AppModel(
            accounts: LiveAccounts(environment: environment),
            clipboard: ClipboardService(pasteboard: Self.makePasteboard(), clock: ContinuousClock()),
            tools: CoreTools(), clock: ContinuousClock(), settings: UserDefaultsSettings(),
            identityStore: identityStore)
        app.builtinIconRenderer = SymbolIconRenderer()
        #if os(macOS)
        // The SSH agent (ADR 0023): the prompt, Touch ID and process lookup are the app's part.
        if let sshSocket {
            app.sshAgentSetup = SSHAgentSetup(
                policy: SSHConfirmPolicy(
                    settings: sshSettings, prompter: PanelSSHPrompter(), clock: ContinuousClock()),
                settings: sshSettings, namer: ProcessInfoNamer(), applications: MacApplicationIdentifier(), socket: sshSocket)
            app.sshUnlock.presenter = PanelSSHUnlockPresenter()
        }
        #endif
        #if os(macOS)
        // The menu bar extra (menu-bar-quick-access.md). Test mode never touches the Mac's login items.
        let loginItem: any LoginItemControlling = testMode ? InMemoryLoginItem() : MainAppLoginItem()
        let menuBar = MenuBarModel(app: app, opener: WorkspaceURLOpener(), registrar: CarbonHotkeyRegistrar(), loginItem: loginItem)
        let menuBarController = MenuBarController(model: menuBar)
        menuBar.presentPopover = { menuBarController.toggle() }
        Task { menuBarController.start() }   // once the app runs: there is no menu bar item before that
        if !testMode { menuBar.start() }   // a test run never takes the shortcut from the UrKey in use
        app.menuBar = menuBar
        let dock = DockPresence(model: menuBar)
        Task { dock.start() }
        // Quitting locks: the models go and the clipboard is cleared if it still holds our copy. Not in a view: the window may be closed.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            withExtendedLifetime(dock) { MainActor.assumeIsolated { app.lock() } }
        }
        #endif
        if autoLockSeconds > 0 { app.autoLockThresholdOverride = .seconds(autoLockSeconds) }
        // The AutoLock lives as long as the app model, which retains it.
        #if os(macOS)
        _ = app.makeAutoLock(
            idle: SystemIdleSource(), events: WorkspaceLockEvents(),
            pollInterval: autoLockSeconds > 0 ? .seconds(1) : .seconds(15))
        #else
        // Background time as idle time, and the device lock (R-IOS-6); the scene forwards both.
        _ = app.makeAutoLock(
            idle: IOSLockWiring.idle, events: IOSLockWiring.events,
            pollInterval: autoLockSeconds > 0 ? .seconds(1) : .seconds(15))
        #endif
        return app
    }

    #if os(macOS)
    /// A name for this Mac to prefill the device name field.
    static var defaultDeviceName: String { Host.current().localizedName ?? "My Mac" }

    private static func makePasteboard() -> any SystemPasteboard { NSPasteboardAdapter() }

    /// The default `macos-app`.
    private static var clientPlatform: String { APIClient.platform }
    #else
    /// "iPhone" or "iPad" (iOS hides the user's device name from apps).
    static var defaultDeviceName: String { DeviceWord.name }

    private static func makePasteboard() -> any SystemPasteboard { UIPasteboardAdapter() }

    /// The `Urkey-Client` platform of this app (the server accepts `[a-z0-9-]{1,32}`).
    private static var clientPlatform: String { "ios-app" }
    #endif

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, !text.contains("$(") else { return nil }
        return text
    }
}
