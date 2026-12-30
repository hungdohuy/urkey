import Foundation
import Observation
import UrkeyKit

/// Where the app is (design §5.2). The vault being usable while syncing, offline or in conflict is
/// a `SyncUIState`, not a phase (R-SYNC-2).
public enum AppPhase {
    case launching
    case welcome
    /// The Emergency Kit is shown once, right after creating an account or recovering.
    case emergencyKit(KitModel)
    case locked(LockReason?)
    case unlocked
    /// `device_revoked`: this device was removed. `pending` unsynced changes can be exported.
    case revoked(pending: Int)
}

extension AppPhase: Equatable {
    public static func == (lhs: AppPhase, rhs: AppPhase) -> Bool {
        switch (lhs, rhs) {
        case (.launching, .launching), (.welcome, .welcome), (.unlocked, .unlocked): true
        case (.emergencyKit(let a), .emergencyKit(let b)): a === b
        case (.locked(let a), .locked(let b)): a == b
        case (.revoked(let a), .revoked(let b)): a == b
        default: false
        }
    }
}

/// Draws a built-in icon (ADR 0026) as PNG, once, when the user picks it. The app implements it with
/// SwiftUI; tests use a fake.
public protocol BuiltinIconRendering {
    /// PNG data for the built-in icon `id`, or `nil` if there is no such icon.
    @MainActor func png(forIcon id: String) -> Data?
}

/// The sync indicator of the sidebar footer (R-UX-3).
public enum SyncUIState: Sendable, Equatable {
    case synced
    case syncing
    case offline(pending: Int)
    case needsAttention(Int)
    case error
    case updateRequired
    case unknownDevice
    /// The vault lives on this device only: there is nothing to sync (ADR 0027 §7).
    case deviceOnly
}

/// User settings that outlive a run. The app uses `UserDefaults`; tests use memory.
public protocol SettingsStore: AnyObject {
    var autoLockMinutes: Int { get set }
    /// iOS Quick fill (ios-app.md §6.7): off by default.
    var autoFillQuickFill: Bool { get set }
    /// macOS menu bar item (menu-bar-quick-access.md §6): on unless the user turned it off.
    var menuBarEnabled: Bool { get set }
    /// Fetch a new login's site icon once, when it is first saved (ADR 0026): on unless turned off.
    var autoFetchIcons: Bool { get set }
    /// The raw value of the chosen `QuickAccessHotkey`, or `nil` = off (the default).
    var quickAccessHotkey: String? { get set }
}

public final class InMemorySettings: SettingsStore {
    public var autoLockMinutes = SettingsModel.defaultAutoLockMinutes
    public var autoFillQuickFill = false
    public var menuBarEnabled = true
    public var autoFetchIcons = true
    public var quickAccessHotkey: String?
    public init() {}
}

/// The app's state machine and the owner of everything that exists only while unlocked
/// (design §5.2). Locking discards the vault model, so no decrypted title or value stays
/// referenced (R-ACC-5); the clipboard is cleared if it still holds what we copied.
@MainActor
@Observable
public final class AppModel {
    public private(set) var phase: AppPhase = .launching
    public private(set) var syncState: SyncUIState = .synced
    /// Exists only while the vault is unlocked.
    public private(set) var vault: VaultModel?
    /// The chosen vault (an id, never a name), so that a lock does not change it (ADR 0031).
    @ObservationIgnored var lastVaultScope: VaultScope = .all
    /// The last counts a sync cycle reported.
    public private(set) var counts: SyncCounts?
    /// Another device rotated the Secret Key: the next unlock asks for the new one.
    public private(set) var needsNewSecretKey = false
    /// The Emergency Kit was never confirmed (the app quit during setup): offer a new Recovery Key.
    public private(set) var finishSetupNeeded = false
    /// Why the saved account could not be opened at launch, if it could not.
    public private(set) var launchError: UrkeyError?
    /// The vault was opened by biometrics: key changes, export, device revocation and the Secret Key
    /// need the master password first (`passwordRequired` → `PasswordConfirmModel`).
    public private(set) var isVaultOnly = false
    /// Device-only: whether to ask for an encrypted export (R-STO-14). `none` once the user said "not now",
    /// until the next unlock.
    public private(set) var backupAdvice: BackupAdvice = .none
    private var backupAdviceDismissed = false
    /// Auto-prompt budget of the lock screen: one per lock (biometric-unlock.md §5, Q-N5-8).
    private var autoPromptAvailable = false

    let accounts: any AccountProviding
    let clipboard: ClipboardService
    let tools: any VaultTools
    let clock: any Clock<Duration>
    let settings: any SettingsStore
    /// Fetches a site's icon, only when the user asks in the login editor (ADR 0026).
    let iconFetcher: any IconFetching
    /// Renders a built-in icon (ADR 0026); supplied by the app, `nil` where there is none.
    public var builtinIconRenderer: (any BuiltinIconRendering)?
    /// Quick fill's writer to the system identity store; `nil` where there is none (macOS).
    public private(set) var quickFill: QuickFillCoordinator?
    private(set) var session: (any VaultSessionProviding)?

    /// The vault lives on this device only: no server, no account (ADR 0027 §7).
    public var isDeviceOnly: Bool { session?.isDeviceOnly ?? false }

    /// The services for the SSH agent; set once by the macOS app (ADR 0023). `nil` = no agent.
    public var sshAgentSetup: SSHAgentSetup?
    /// The running agent while the vault is unlocked.
    public private(set) var sshAgent: (any SSHAgentControlling)?
    /// The same agent, kept while the vault is locked: it listens without keys (ADR 0030).
    private var sshHost: (any SSHAgentControlling)?
    /// Unlocks for a program that wants an SSH key while the vault is locked.
    @ObservationIgnored public private(set) lazy var sshUnlock = SSHUnlockCoordinator(app: self)
    /// Why the agent could not start (a short, non-secret message), if it could not.
    public private(set) var sshAgentError: String?
    private var agentStop: Task<Void, Never>?

    private var autoLock: AutoLock?
    private var syncLoop: Task<Void, Never>?
    private var debounced: Task<Void, Never>?
    private var lockTask: Task<Void, Never>?

    /// Shows the copy countdown outside the app (iOS Live Activity); a no-op elsewhere. Set once by the app.
    public var copyCountdown: any CopyCountdownPresenting = NoCopyCountdown()

    /// The macOS menu bar extra's model; set once by the macOS app. `nil` elsewhere.
    public var menuBar: MenuBarModel?

    /// The period of the background sync (design §4.6).
    static let syncInterval: Duration = .seconds(60)
    /// A local edit syncs after this quiet period.
    static let editDebounce: Duration = .seconds(2)

    public init(
        accounts: any AccountProviding, clipboard: ClipboardService, tools: any VaultTools = CoreTools(),
        clock: any Clock<Duration> = ContinuousClock(), settings: any SettingsStore = InMemorySettings(),
        identityStore: (any CredentialIdentityStoring)? = nil, iconFetcher: any IconFetching = IconFetcher()
    ) {
        self.iconFetcher = iconFetcher
        self.accounts = accounts
        self.clipboard = clipboard
        self.tools = tools
        self.clock = clock
        self.settings = settings
        if let identityStore {
            quickFill = QuickFillCoordinator(store: identityStore, settings: settings) { [weak self] in
                guard let session = await self?.session else { return [] }
                return try await session.data.credentialIdentities()
            }
        }
        clipboard.onFinished = { [weak self] in self?.copyCountdown.end() }
    }

    // MARK: launch

    /// Opens the saved account, if any: locked (or `welcome` when there is none).
    public func launch() async {
        guard case .launching = phase else { return }
        do {
            guard let saved = try await accounts.openSaved() else { return phase = .welcome }
            session = saved
            let profile = await saved.profile
            finishSetupNeeded = !profile.kitConfirmed
            needsNewSecretKey = profile.needsSecretKey
            enterLocked(profile.pendingAccount != nil ? .keysChanged : nil)
            // An agent that cannot listen says so after the unlock, in Settings.
            try? sshAgentHost()?.listen()
        } catch let error as UrkeyError {
            launchError = error
            phase = .welcome
        } catch {
            launchError = .invalid("launch")
            phase = .welcome
        }
    }

    /// The saved vault could not be read: look again (for example after an update).
    public func retryLaunch() async {
        guard case .welcome = phase, launchError != nil else { return }
        launchError = nil
        phase = .launching
        await launch()
    }

    /// Deletes the saved vault that cannot be read, after the user confirmed it.
    public func discardUnreadableVault() async throws {
        guard case .welcome = phase, launchError != nil else { return }
        try await accounts.discardUnreadableVault()
        launchError = nil
    }

    // MARK: entering the app

    /// Account creation or recovery succeeded: show the kit once, then continue unlocked.
    func completeSetup(session: any VaultSessionProviding, kit: EmergencyKit) {
        self.session = session
        phase = .emergencyKit(KitModel(app: self, session: session, kit: kit))
    }

    /// Sign-in succeeded: the vault is already unlocked.
    func completeSignIn(session: any VaultSessionProviding) async {
        self.session = session
        await enterUnlocked()
    }

    /// The new Secret Key was stored: the next unlock can proceed.
    func secretKeyEntered() async { needsNewSecretKey = false }

    /// The kit was confirmed: continue into the unlocked app.
    func kitConfirmed() async {
        finishSetupNeeded = false
        needsNewSecretKey = false
        await enterUnlocked()
    }

    /// Unlocks the saved account (the lock screen's action). Throws `couldNotUnlock`,
    /// `secretKeyMissing` or a network error; the phase changes only on success.
    /// `forSSH`: typed into the dialog of a waiting SSH request, which it then also allows.
    func unlock(password: SecretBytes, forSSH: Bool = false) async throws {
        guard let session else { throw UrkeyError.locked }
        await lockTask?.value   // a lock still wiping keys finishes first
        do {
            try await session.unlock(password: password)
        } catch UrkeyError.secretKeyMissing {
            // This device has lost its Secret Key (for example the Keychain item is gone): the lock screen
            // must offer the field to enter it again, not only an error nobody can act on.
            needsNewSecretKey = true
            throw UrkeyError.secretKeyMissing
        }
        let profile = await session.profile
        finishSetupNeeded = !profile.kitConfirmed
        needsNewSecretKey = false
        await enterUnlocked(sshProof: forSSH ? .password : .none)
    }

    /// Seconds a master-password attempt must still wait (ADR 0025); 0 = allowed.
    func unlockThrottleSeconds() async -> Int { await session?.unlockThrottleSeconds() ?? 0 }

    /// Unlocks with biometrics (the lock screen's button or auto-prompt). The phase changes only on
    /// `.unlocked`; every other outcome leaves the lock screen as it is. `surface`: asked inside our own window.
    /// `forSSH`: that window is the dialog of a waiting SSH request, which the finger then also allows.
    func unlockWithBiometrics(on surface: BiometricSurface? = nil, forSSH: Bool = false) async throws -> BiometricUnlockOutcome {
        guard let session else { throw UrkeyError.locked }
        await lockTask?.value
        let outcome = if let surface {
            try await session.unlockWithBiometrics(on: surface)
        } else {
            try await session.unlockWithBiometrics()
        }
        guard outcome == .unlocked else { return outcome }
        let profile = await session.profile
        finishSetupNeeded = !profile.kitConfirmed
        needsNewSecretKey = false
        await enterUnlocked(sshProof: forSSH ? .touchID : .none)
        return outcome
    }

    /// The lock screen's question: which biometric to offer, if any.
    func biometricOption() async -> BiometricKind? {
        guard case .locked = phase, let session else { return nil }
        return await session.biometricOption()
    }

    // Mac: the sensor waits in one of our windows at a time.
    private weak var listener: LockModel?

    func startsListening(_ model: LockModel) {
        if listener !== model { listener?.stopListening() }
        listener = model
    }

    func stopListening() {
        listener?.stopListening()
        listener = nil
    }

    /// Mac: "Use master password" was chosen for this lock, here or in the menu bar panel.
    var unlocksWithPassword = false

    /// True once per lock: the lock screen auto-prompts only the first time it appears for a lock.
    func consumeAutoPrompt() -> Bool {
        guard autoPromptAvailable else { return false }
        autoPromptAvailable = false
        return true
    }

    /// The password is confirmed in a biometric session: it becomes a password session.
    func reauthenticate(password: SecretBytes) async throws {
        guard let session else { throw UrkeyError.locked }
        try await session.reauthenticate(password: password)
        await refreshSessionKind()
    }

    /// Reads whether the open vault is a biometric (vault-only) session.
    func refreshSessionKind() async {
        guard case .unlocked = phase, let session else { return }
        isVaultOnly = !(await session.hasPasswordSession)
    }

    private func enterLocked(_ reason: LockReason?) {
        phase = .locked(reason)
        isVaultOnly = false
        unlocksWithPassword = false
        // The vault key changed elsewhere: the password path rotates the envelope, so no prompt. After the
        // user pressed Lock themselves there is none either: a prompt right then would unlock a vault they
        // just locked (Face ID sees the same face); the biometric button is still there.
        autoPromptAvailable = reason != .keysChanged && reason != .manual
    }

    private func enterUnlocked(sshProof: SSHUnlockProof = .none) async {
        stopListening()
        guard let session else { return }
        isVaultOnly = !(await session.hasPasswordSession)
        vault = VaultModel(app: self, session: session)
        phase = .unlocked
        syncState = isDeviceOnly ? .deviceOnly : .synced
        backupAdviceDismissed = false
        applyAutoLockSettings()
        autoLock?.start()
        startSyncLoop()
        await vault?.reload()
        if let menuBar, menuBar.isOpen { await menuBar.refresh() }   // unlocked from the open panel
        await refreshBackupAdvice()
        await startSSHAgent()
        sshUnlock.finish(sshProof)   // the agent has its keys: a waiting request goes on
        await quickFill?.refresh()
    }

    /// This account's agent, made once and kept until the account leaves this Mac.
    private func sshAgentHost() -> (any SSHAgentControlling)? {
        if let sshHost { return sshHost }
        guard var setup = sshAgentSetup, let session else { return nil }
        setup.unlocker = sshUnlock
        sshHost = session.sshAgent(setup)
        return sshHost
    }

    private func startSSHAgent() async {
        guard case .unlocked = phase else { return }
        await agentStop?.value
        guard let agent = sshAgentHost() else { return }
        sshAgent = agent
        sshAgentError = nil
        do {
            _ = try await agent.start()
        } catch {
            sshAgentError = "The SSH agent could not start."
        }
        // Locked while it was starting: do not leave keys behind.
        if case .unlocked = phase {} else { await agent.suspend() }
    }

    /// An item was added, changed or removed: the agent serves the new key set.
    private func reloadSSHKeys() {
        guard let agent = sshAgent else { return }
        Task { _ = try? await agent.reloadKeys() }
    }

    // MARK: locking

    /// Locks at once: the models are gone and the clipboard cleared before this returns; the core
    /// then wipes its keys (`waitForLock()` waits for that).
    public func lock(reason: LockReason = .manual) {
        switch phase {
        case .unlocked, .emergencyKit: break
        default: return
        }
        discardUnlockedState(keepsAgent: true)
        enterLocked(reason)
        let session = session
        lockTask = Task { await session?.lock() }
    }

    public func waitForLock() async {
        await lockTask?.value
        await agentStop?.value
    }

    /// `keepsAgent`: the vault is only locked, so the agent stays, without keys, and can ask for an unlock.
    private func discardUnlockedState(keepsAgent: Bool = false) {
        syncLoop?.cancel()
        debounced?.cancel()
        syncLoop = nil
        debounced = nil
        autoLock?.stop()
        sshUnlock.finish(.none)
        sshAgent = nil
        sshAgentError = nil
        if let agent = sshHost {
            if !keepsAgent { sshHost = nil }
            let previous = agentStop
            agentStop = Task {
                await previous?.value
                if keepsAgent { await agent.suspend() } else { await agent.stop() }
            }
        }
        backupAdvice = .none
        clipboard.clearIfOwned()
        copyCountdown.end()
        menuBar?.discard()
        vault?.discard()
        vault = nil
    }

    /// When each item was last used here: something of it was copied, or its website opened. Ids only, in memory: it outlives
    /// a lock but not a quit, so that nothing on disk says what was used.
    private(set) var lastUsed: [String: Date] = [:]

    func used(_ id: String) { lastUsed[id] = Date() }

    // MARK: revocation and removal

    /// `device_revoked`: wipe the keys and show the revoked screen.
    public func deviceWasRevoked() async {
        discardUnlockedState()
        quickFill?.removeAll()
        let pending = await session?.handleRevoked() ?? 0
        isVaultOnly = false
        phase = .revoked(pending: pending)
    }

    /// Removes this account from this Mac (revoked screen, "Forgot password?", Settings) and
    /// returns to the welcome screen. Unsynced changes are lost.
    public func removeLocalAccount() async throws {
        discardUnlockedState()
        quickFill?.removeAll()
        try await session?.removeLocalAccount()
        session = nil
        lastUsed = [:]
        finishSetupNeeded = false
        needsNewSecretKey = false
        phase = .welcome
        try sshAgentSetup?.settings.removeAll()
    }

    /// Signs out on the server (best effort), then removes the local account.
    public func signOut() async throws {
        discardUnlockedState()
        quickFill?.removeAll()
        try await session?.signOut()
        session = nil
        lastUsed = [:]
        phase = .welcome
        try sshAgentSetup?.settings.removeAll()   // the next account on this Mac approves for itself
    }

    /// Copies a value the user can already see (a generated password, a one-time code) to the
    /// clipboard: concealed, cleared after 30 s if unchanged.
    @discardableResult
    public func copyToClipboard(_ value: String, kind: CopiedKind = .other) -> CopyReceipt {
        copySecret(value, kind: kind)
    }

    /// The one path every secret copy takes: the clipboard service, then the countdown outside the app.
    /// Only the kind and the delay reach the presenter.
    @discardableResult
    func copySecret(_ value: String, kind: CopiedKind) -> CopyReceipt {
        let receipt = clipboard.copy(value)
        copyCountdown.start(kind: kind, clearsIn: receipt.clearsIn)
        return receipt
    }

    /// "Clear now" from the Live Activity: clears the clipboard if it still holds our copy.
    public func clearCopiedNow() {
        clipboard.clearIfOwned()
        copyCountdown.end()
    }

    /// This device's id, for the Devices screen ("This Mac").
    /// The server of the open account when it is the user's own, not the one this app was built for.
    public func ownServerAddress() async -> String? {
        guard let origin = await session?.profile.apiOrigin, origin != accounts.defaultServer else { return nil }
        return origin
    }

    public func currentDeviceId() async -> String? { await session?.profile.deviceId }

    public func accountEmail() async -> String? { await session?.profile.email }

    /// Writes unsynced changes of a revoked device into an encrypted export (design §4.8).
    public func exportUnsynced(password: SecretBytes) async throws -> String {
        guard let session else { throw UrkeyError.locked }
        return try await session.exportUnsyncedChanges(password: password)
    }

    // MARK: auto-lock

    /// A fixed idle threshold that replaces the minutes setting. For UI tests only: the app sets it
    /// from a DEBUG-only launch argument and it is never set in a release build.
    public var autoLockThresholdOverride: Duration? {
        didSet { applyAutoLockSettings() }
    }

    /// Wires an `AutoLock` to this model: it locks the app, and starts and stops with it.
    public func makeAutoLock(
        idle: any IdleSource, events: any LockEventSource, pollInterval: Duration = .seconds(15)
    ) -> AutoLock {
        let autoLock = AutoLock(
            idle: idle, events: events, clock: clock, threshold: autoLockThreshold, pollInterval: pollInterval
        ) { [weak self] reason in self?.lock(reason: reason) }
        self.autoLock = autoLock
        return autoLock
    }

    /// Runs one idle check at once (iOS: the scene went to the background or came back).
    public func checkAutoLockNow() { autoLock?.checkNow() }

    private var autoLockThreshold: Duration { autoLockThresholdOverride ?? .seconds(settings.autoLockMinutes * 60) }

    /// Settings › General: the idle time before locking (1, 5, 10, 30 or 60 minutes).
    public func setAutoLockMinutes(_ minutes: Int) {
        settings.autoLockMinutes = minutes
        applyAutoLockSettings()
    }

    private func applyAutoLockSettings() {
        autoLock?.setThreshold(autoLockThreshold)
    }

    // MARK: sync (design §4.6)

    /// Runs one sync cycle now. Triggers: unlock, every 60 s, a local edit, the network coming
    /// back, the app becoming active.
    public func syncNow() async {
        guard case .unlocked = phase, let session else { return }
        guard !isDeviceOnly else { return await refreshDeviceOnly() }
        syncState = .syncing
        let outcome = await session.sync()
        // Locked or revoked while the cycle ran: its answer no longer matters.
        guard case .unlocked = phase else { return }
        await apply(outcome)
    }

    /// A device-only vault has nothing to sync: every edit is already final. Only what is shown is refreshed.
    private func refreshDeviceOnly() async {
        await vault?.reload()
        await refreshBackupAdvice()
    }

    /// Asks again whether a backup is due (after unlocking, an edit or a saved export).
    func refreshBackupAdvice() async {
        guard isDeviceOnly, !backupAdviceDismissed, let session else { return backupAdvice = .none }
        let advice = await session.backupAdvice()
        guard case .unlocked = phase, !backupAdviceDismissed else { return }
        backupAdvice = advice
    }

    /// "Not now": quiet until the next unlock.
    public func dismissBackupAdvice() {
        backupAdviceDismissed = true
        backupAdvice = .none
    }

    /// An item was saved or deleted: sync soon, after a short quiet period.
    func localEditHappened() {
        reloadSSHKeys()
        debounced?.cancel()
        debounced = Task { [weak self, clock] in
            do { try await clock.sleep(for: Self.editDebounce) } catch { return }
            await self?.syncNow()
            await self?.quickFill?.refresh()
        }
    }

    private func startSyncLoop() {
        syncLoop?.cancel()
        guard !isDeviceOnly else { return }
        syncLoop = Task { [weak self, clock] in
            while !Task.isCancelled {
                await self?.syncNow()
                do { try await clock.sleep(for: Self.syncInterval) } catch { return }
            }
        }
    }

    private func apply(_ outcome: SyncOutcome) async {
        switch outcome {
        case .synced(let counts, let needsSecretKey):
            self.counts = counts
            needsNewSecretKey = needsSecretKey
            let attention = counts.conflicts + counts.quarantined + counts.failed
            syncState = attention > 0 ? .needsAttention(attention) : .synced
            await vault?.reload()
            reloadSSHKeys()
            await quickFill?.refresh()
        case .coalesced:
            break
        case .keysChanged:
            // The session already locked the core; show the lock screen with its reason.
            discardUnlockedState(keepsAgent: true)
            enterLocked(.keysChanged)
        case .revoked:
            await deviceWasRevoked()
        case .offline:
            syncState = .offline(pending: counts?.pending ?? 0)
        case .updateRequired: syncState = .updateRequired
        case .unknownDevice: syncState = .unknownDevice
        case .rateLimited, .failed: syncState = .error
        }
    }

    /// The server did not know this device: sign in again with the unlocked session's key.
    public func reregister() async throws {
        guard let session else { throw UrkeyError.locked }
        try await session.reregister()
        await syncNow()
    }
}
