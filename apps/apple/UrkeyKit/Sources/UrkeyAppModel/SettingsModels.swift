import Foundation
import Observation
import UrkeyKit

/// Settings › General and Security (screens.md §3.13). Every action that needs the master password
/// takes it as a `String` from a dialog field and converts it at once, so no password is kept here.
@MainActor
@Observable
public final class SettingsModel {
    /// The idle times offered on the Mac, in minutes (design §4.12).
    public nonisolated static let macAutoLockChoices = [1, 5, 10, 30, 60]
    /// The times offered on iOS, in minutes after the app goes to the background; 0 is "Immediately"
    /// (ios-app.md §5.3, Q-N4-2).
    public nonisolated static let iOSAutoLockChoices = [0, 1, 5, 15, 60]
    #if os(iOS)
    public nonisolated static let autoLockChoices = iOSAutoLockChoices
    public nonisolated static let defaultAutoLockMinutes = 5
    #else
    public nonisolated static let autoLockChoices = macAutoLockChoices
    public nonisolated static let defaultAutoLockMinutes = 10
    #endif

    public private(set) var isBusy = false
    public private(set) var error: UrkeyError?
    public private(set) var problem: FormProblem?
    /// The server could not be asked whether a key change happened: both the old and the new
    /// secret work until the app reconnects (R-REC-3).
    public private(set) var unconfirmedNotice = false
    /// The Settings row for biometric unlock: whether it can be offered and whether it is on.
    public private(set) var biometricStatus = BiometricStatus(availability: .unavailable, isOn: false)
    /// The "Enter your master password" sheet, while one is needed: turning biometric unlock on, or
    /// a guarded operation that found a biometric session (`passwordRequired`).
    public private(set) var passwordPrompt: PasswordConfirmModel?
    /// What the retried operation produced after the password was confirmed. Take it once.
    public private(set) var promptResult: PromptResult?

    private unowned let app: AppModel
    private let session: any VaultSessionProviding

    public init?(app: AppModel) {
        guard let session = app.session else { return nil }
        self.app = app
        self.session = session
    }

    public var autoLockMinutes: Int { app.settings.autoLockMinutes }

    /// Whether a new login's site icon is fetched once when it is first saved (ADR 0026).
    public var autoFetchIcons: Bool { app.settings.autoFetchIcons }
    public func setAutoFetchIcons(_ on: Bool) { app.settings.autoFetchIcons = on }

    public func setAutoLockMinutes(_ minutes: Int) {
        guard Self.autoLockChoices.contains(minutes) else { return }
        app.setAutoLockMinutes(minutes)
    }

    // MARK: biometric unlock (biometric-unlock.md §4)

    /// The vault was opened by biometrics: key changes, export and device revocation ask for the
    /// master password first.
    public var isVaultOnly: Bool { app.isVaultOnly }

    public func refreshBiometrics() async { biometricStatus = await session.biometricStatus() }

    /// Turning the row on: returns the password sheet. Nothing is stored until it is confirmed with
    /// the right password; the field is emptied at once.
    @discardableResult
    public func beginEnableBiometricUnlock() -> PasswordConfirmModel? {
        guard biometricStatus.availability.kind != nil, !biometricStatus.isOn else { return nil }
        let prompt = PasswordConfirmModel(
            app: app, purpose: .enableBiometricUnlock,
            perform: { [session] password in try await session.enableBiometricUnlock(password: password) },
            finished: { [weak self] in
                self?.passwordPrompt = nil
                await self?.refreshBiometrics()
            })
        passwordPrompt = prompt
        return prompt
    }

    /// Turning the row off: at once, no password (Q-N5-1).
    public func disableBiometricUnlock() async {
        do { try await session.disableBiometricUnlock() } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
        await refreshBiometrics()
    }

    public func dismissPasswordPrompt() {
        passwordPrompt?.cancel()
        passwordPrompt = nil
    }

    public func takePromptResult() -> PromptResult? {
        defer { promptResult = nil }
        return promptResult
    }

    /// A guarded operation stopped with `passwordRequired`: ask for the password once, upgrade the
    /// session, then run it again and hand its result over through `promptResult`.
    private func askForPassword(retry: @escaping @MainActor () async -> Void) {
        error = nil
        passwordPrompt = PasswordConfirmModel(
            app: app, purpose: .stepUp,
            perform: { [session] password in try await session.reauthenticate(password: password) },
            finished: { [weak self] in
                self?.passwordPrompt = nil
                await retry()
            })
    }

    // MARK: key changes (design §4.9)

    /// Changes the master password. Returns whether the server applied it.
    public func changePassword(current: String, new: String, confirmation: String) async -> Bool {
        guard !isBusy else { return false }
        problem = nil
        if new.count < OnboardingModel.minimumPasswordLength { problem = .passwordTooShort }
        else if new != confirmation { problem = .passwordsDoNotMatch }
        guard problem == nil else { return false }
        let old = SecretBytes(utf8: current), next = SecretBytes(utf8: new)
        return await run { try await self.session.changePassword(current: old, new: next) == .applied }
    }

    /// Rotates the Secret Key. Returns the new kit to show and confirm, or `nil` on failure.
    public func rotateSecretKey(password: String) async -> KitModel? {
        guard !isBusy else { return nil }
        let secret = SecretBytes(utf8: password)
        return await runKit {
            let change = try await self.session.rotateSecretKey(password: secret)
            self.noteUnconfirmed(change.result)
            return EmergencyKit(secretKeyText: change.secretKeyText, recoveryKeyText: "")
        }
    }

    /// Replaces the Recovery Key. Returns the new kit to show and confirm.
    public func replaceRecoveryKey() async -> KitModel? {
        guard !isBusy else { return nil }
        let kit = await runKit {
            let change = try await self.session.replaceRecoveryKey()
            self.noteUnconfirmed(change.result)
            return EmergencyKit(secretKeyText: "", recoveryKeyText: change.recoveryKeyText)
        }
        if error == .passwordRequired {
            askForPassword { [weak self] in
                if let kit = await self?.replaceRecoveryKey() { self?.promptResult = .kit(kit) }
            }
        }
        return kit
    }

    /// Replaces the Recovery Key from the dialog that asked for the master password. In a biometric
    /// (vault-only) session the password first upgrades it to a password session; a wrong one is
    /// `couldNotUnlock` in `error`, nothing changes.
    public func replaceRecoveryKey(password: String) async -> KitModel? {
        guard !isBusy else { return nil }
        let secret = SecretBytes(utf8: password)
        if app.isVaultOnly {
            error = nil
            do { try await app.reauthenticate(password: secret) } catch let failure as UrkeyError {
                error = failure
                return nil
            } catch {
                self.error = .invalid("unexpected")
                return nil
            }
        }
        return await replaceRecoveryKey()
    }

    /// Rotates the vault key (every item is re-encrypted). Returns the new kit.
    public func rotateVaultKey(password: String) async -> KitModel? {
        guard !isBusy else { return nil }
        let secret = SecretBytes(utf8: password)
        return await runKit {
            let change = try await self.session.rotateVaultKey(password: secret)
            self.noteUnconfirmed(change.result)
            return EmergencyKit(secretKeyText: "", recoveryKeyText: change.recoveryKeyText)
        }
    }

    // MARK: backup (ADR 0017)

    /// The encrypted export file's text, for the save panel.
    public func exportVault() async -> String? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do { return try await session.exportVault() } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
        if error == .passwordRequired {
            askForPassword { [weak self] in
                if let file = await self?.exportVault() { self?.promptResult = .export(file) }
            }
        }
        return nil
    }

    /// Adds the items of an export as new items. Returns how many were added.
    public func restore(file: String, password: String, secretKeyText: String) async -> Int? {
        guard !isBusy else { return nil }
        let pw = SecretBytes(utf8: password), key = SecretBytes(utf8: secretKeyText)
        isBusy = true
        defer { isBusy = false }
        do {
            let count = try await session.restoreExport(file: file, password: pw, secretKeyText: key)
            await app.vault?.reload()
            app.localEditHappened()
            return count
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
        return nil
    }

    /// The export was written to the file the user chose: the backup reminder goes (R-STO-14).
    public func exportSaved() async {
        do { try await session.exportSaved() } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
        await app.refreshBackupAdvice()
    }

    // MARK: account

    /// The vault lives on this device only (ADR 0027 §7).
    public var isDeviceOnly: Bool { session.isDeviceOnly }

    /// Deletes a device-only vault, its only copy, after the user typed the word.
    public func deleteVault(typed: String) async {
        guard isDeviceOnly, VaultDeletion.matches(typed) else { return }
        await removeAccount()
    }

    /// Settings › Remove this account: signs out and removes everything local.
    public func removeAccount() async {
        do { try await app.signOut() } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
    }

    // MARK: helpers

    private func noteUnconfirmed(_ result: KeyChangeResult) { unconfirmedNotice = result == .unconfirmed }

    private func run(_ work: () async throws -> Bool) async -> Bool {
        isBusy = true
        error = nil
        unconfirmedNotice = false
        defer { isBusy = false }
        do { return try await work() } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
        return false
    }

    private func runKit(_ work: () async throws -> EmergencyKit) async -> KitModel? {
        isBusy = true
        error = nil
        unconfirmedNotice = false
        defer { isBusy = false }
        do {
            return KitModel(app: app, session: session, kit: try await work(), startsApp: false)
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
        return nil
    }
}

/// Settings › Devices (R-DEV-1).
@MainActor
@Observable
public final class DevicesModel {
    public private(set) var devices: [DeviceRecord] = []
    public private(set) var isBusy = false
    public private(set) var error: UrkeyError?
    /// After a revocation the screen offers to change the vault key too (threat T-14).
    public private(set) var offerVaultKeyChange = false

    /// The password sheet, when revoking found a biometric session. Confirming it upgrades the
    /// session and revokes the device.
    public private(set) var passwordPrompt: PasswordConfirmModel?

    private unowned let app: AppModel
    private let session: any VaultSessionProviding
    private let ownDeviceId: String

    public init?(app: AppModel, ownDeviceId: String) {
        guard let session = app.session else { return nil }
        self.app = app
        self.session = session
        self.ownDeviceId = ownDeviceId
    }

    public func dismissPasswordPrompt() {
        passwordPrompt?.cancel()
        passwordPrompt = nil
    }

    /// Devices that can still be revoked: not this one and not already revoked.
    public func canRevoke(_ device: DeviceRecord) -> Bool { device.deviceId != ownDeviceId && !device.isRevoked }

    public func load() async { await run { self.devices = try await self.session.devices() } }

    public func rename(_ device: DeviceRecord, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        await run {
            try await self.session.renameDevice(device.deviceId, to: trimmed)
            self.devices = try await self.session.devices()
        }
    }

    public func revoke(_ device: DeviceRecord) async {
        guard canRevoke(device) else { return }
        await run {
            try await self.session.revokeDevice(device.deviceId)
            self.devices = try await self.session.devices()
            self.offerVaultKeyChange = true
        }
        if error == .passwordRequired {
            error = nil
            passwordPrompt = PasswordConfirmModel(
                app: app, purpose: .stepUp,
                perform: { [session] password in try await session.reauthenticate(password: password) },
                finished: { [weak self] in
                    self?.passwordPrompt = nil
                    await self?.revoke(device)
                })
        }
    }

    private func run(_ work: () async throws -> Void) async {
        isBusy = true
        error = nil
        defer { isBusy = false }
        do { try await work() } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
    }
}


/// Settings › SSH: the app's agent, its `~/.ssh/config` line and the per-key choices (ADR 0023).
/// Choices are per device (design `ssh-confirm.md` §6).
@MainActor
@Observable
public final class SSHAgentSettingsModel {
    public private(set) var keys: [SSHKeyInfo] = []
    public private(set) var identityAgentLine: String?
    public private(set) var isRunning = false
    public private(set) var errorMessage: String?
    /// The applications that use keys without a prompt (ADR 0028).
    public private(set) var applications: [SSHApprovedApplication] = []
    /// Why the last picked application was not added.
    public private(set) var applicationError: String?

    private unowned let app: AppModel

    public init(app: AppModel) {
        self.app = app
        refresh()
    }

    /// Whether this build hosts an agent at all.
    public var isAvailable: Bool { app.sshAgentSetup != nil }

    public func refresh() {
        let agent = app.sshAgent
        keys = agent?.keys() ?? []
        applications = agent?.approvedApplications() ?? []
        identityAgentLine = agent?.identityAgentLine
        isRunning = agent?.isRunning ?? false
        errorMessage = app.sshAgentError
    }

    public func setConfirmEachUse(_ on: Bool, for key: SSHKeyInfo) {
        var settings = key.settings
        settings.confirmEachUse = on
        if !on { settings.requireTouchID = false }
        save(settings, for: key)
    }

    public func setRequireTouchID(_ on: Bool, for key: SSHKeyInfo) {
        var settings = key.settings
        settings.requireTouchID = on && settings.confirmEachUse
        // Turning it on means every application asks for the finger, also one that was always allowed before.
        if settings.requireTouchID, !key.settings.requireTouchID,
            !change({ $0.requireTouchIDAgain(for: key.fingerprint) }) { return }
        save(settings, for: key)
    }

    private func save(_ settings: SSHKeySettings, for key: SSHKeyInfo) {
        do {
            try app.sshAgent?.update(settings, forFingerprint: key.fingerprint)
            errorMessage = nil
        } catch {
            errorMessage = "The setting could not be saved."
        }
        keys = app.sshAgent?.keys() ?? keys
    }

    // MARK: pre-approved applications (ADR 0028)

    /// Whether this build can tell applications apart.
    public var canApproveApplications: Bool { app.sshAgentSetup?.applications != nil }

    /// Adds the application the user picked, for every key; the row then narrows it to one key.
    public func addApplication(at url: URL) async {
        applicationError = nil
        guard let identifier = app.sshAgentSetup?.applications else { return }
        // Reading a signature touches the disk: not on the main thread.
        let found = await Task.detached { identifier.application(at: url) }.value
        guard let found else {
            applicationError = "UrKey could not verify the signature of “\(url.deletingPathExtension().lastPathComponent)”, so it cannot be approved."
            return
        }
        change { list in
            list.removeAll { $0.id == found.identity }
            list.append(SSHApprovedApplication(application: found, keys: nil))
        }
    }

    /// `nil` = every key, including keys added later.
    public func setKeys(_ keys: [String]?, for application: SSHApprovedApplication) {
        change { list in
            guard let index = list.firstIndex(where: { $0.id == application.id }) else { return }
            list[index].setKeys(keys)
        }
    }

    /// Allows or refuses one key. Refusing one of "all keys" leaves the keys listed now.
    public func setKey(_ fingerprint: String, allowed: Bool, for application: SSHApprovedApplication) {
        var list = application.keys ?? keys.map(\.fingerprint)
        list.removeAll { $0 == fingerprint }
        if allowed { list.append(fingerprint) }
        setKeys(list, for: application)
    }

    /// The next use by this application asks again.
    public func removeApplication(_ application: SSHApprovedApplication) {
        change { $0.removeAll { $0.id == application.id } }
    }

    /// "All keys", or the titles of the keys the application may use.
    public func keysLabel(for application: SSHApprovedApplication) -> String {
        guard let allowed = application.keys else { return "All keys" }
        let titles = keys.filter { allowed.contains($0.fingerprint) }.map(\.title)
        return titles.isEmpty ? "No key in this vault" : titles.joined(separator: ", ")
    }

    /// The titles of the keys that require Touch ID and that the application still uses without it.
    public func withoutTouchIDLabel(for application: SSHApprovedApplication) -> String? {
        let titles = keys.filter { $0.settings.requireTouchID && application.approves($0.fingerprint, requiresTouchID: true) }.map(\.title)
        return titles.isEmpty ? nil : titles.joined(separator: ", ")
    }

    @discardableResult
    private func change(_ edit: (inout [SSHApprovedApplication]) -> Void) -> Bool {
        defer { applications = app.sshAgent?.approvedApplications() ?? applications }
        do {
            try app.sshAgent?.updateApprovedApplications(edit)
            applicationError = nil
            return true
        } catch {
            applicationError = "The setting could not be saved."
            return false
        }
    }
}

/// Settings › AutoFill on iOS (ios-app.md §6.7): whether iOS lets UrKey fill, and the Quick fill switch.
@MainActor
@Observable
public final class AutoFillSettingsModel {
    public private(set) var providerState: IdentityStoreState = .unknown
    public private(set) var isBusy = false

    private unowned let app: AppModel

    /// `nil` where the platform has no identity store (macOS).
    public init?(app: AppModel) {
        guard app.quickFill != nil else { return nil }
        self.app = app
        providerState = app.quickFill?.providerState ?? .unknown
    }

    /// The text beside the switch: exactly what is registered (ios-app.md §6.7).
    public static let quickFillExplanation =
        "Quick fill shows your usernames above the keyboard. To do that, UrKey gives iOS the website, the username and an internal item id of each login. iOS stores them outside your encrypted vault. Passwords, one-time code secrets, titles and notes are never shared. Turning this off, or signing out, removes them."
    public static let enableGuidance = "Turn on UrKey in iOS Settings > Passwords > Password Options."

    public var quickFillOn: Bool { app.quickFill?.isOn ?? false }
    public var needsSystemSetup: Bool { providerState == .disabled }
    public var statusText: String {
        switch providerState {
        case .enabled: "UrKey is turned on as a password provider."
        case .disabled: "UrKey is not turned on as a password provider."
        case .unknown: "Checking…"
        }
    }
    public var failureNote: String? {
        app.quickFill?.lastOperationFailed == true ? "Quick fill could not update the list iOS keeps." : nil
    }

    public func refresh() async {
        await app.quickFill?.refreshStatus()
        providerState = app.quickFill?.providerState ?? .unknown
    }

    public func setQuickFill(_ on: Bool) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await app.quickFill?.setOn(on)
        providerState = app.quickFill?.providerState ?? providerState
    }
}
