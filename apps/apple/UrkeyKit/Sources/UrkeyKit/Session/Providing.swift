import Foundation

// The protocols the app model (UrkeyAppModel) depends on instead of the concrete actors, so the
// state machine and the view models are tested with plain fakes (design §6.2) and a future
// client on another platform can reuse them (design §1.1a). The real types conform below.

/// Reading and writing the unlocked vault. `CoreActor` is the implementation.
public protocol VaultData: Sendable {
    func listItems() async throws -> [ItemSummary]
    func search(_ query: String) async throws -> [String]
    func item(_ id: String) async throws -> ItemDetail
    func itemForEdit(_ id: String) async throws -> EditableItem
    /// The only path out of the core for a concealed value.
    func reveal(_ id: String, _ field: ConcealedField) async throws -> String
    func save(id: String?, item: EditableItem, now: Date) async throws -> String
    func delete(_ id: String) async throws
    // Vaults (ADR 0031). `nil` as a target is Personal; deleting a vault keeps its items, in Personal.
    func listVaults() async throws -> [ItemVault]
    func saveVault(id: String?, name: String, now: Date) async throws -> String
    func deleteVault(_ id: String) async throws
    func move(_ id: String, toVault vault: String?, now: Date) async throws
    func totp(_ id: String, at date: Date) async throws -> TotpCode
    func status() async throws -> SyncCounts
    func conflicts() async throws -> [ConflictSummary]
    func openConflict(_ id: String) async throws -> ConflictDetail
    func resolveConflict(_ id: String, _ choice: ConflictChoice) async throws
    func events() async throws -> [SecurityEvent]
    func acknowledgeEvent(_ seq: UInt64) async throws
    /// Site, username and item id of each login, for Quick fill (never a secret).
    func credentialIdentities() async throws -> [CredentialIdentity]
}

extension CoreActor: VaultData {}

/// One configured account on this device. `VaultSession` is the implementation.
public protocol VaultSessionProviding: Sendable {
    var data: any VaultData { get }
    /// The vault lives on this device only: no server, no account (ADR 0027 §7).
    var isDeviceOnly: Bool { get }
    var profile: Profile { get async }
    var isUnlocked: Bool { get async }

    func unlock(password: SecretBytes) async throws
    func lock() async
    /// Seconds a master-password attempt must still wait (ADR 0025); 0 = allowed.
    func unlockThrottleSeconds() async -> Int

    // Biometric unlock (R-MAC-3, R-IOS-5, biometric-unlock.md). A biometric session holds the vault
    // key only: key changes, export and device revocation throw `passwordRequired` until
    // `reauthenticate(password:)` upgrades it.
    /// True for a password session; false when locked or unlocked by biometrics (vault only).
    var hasPasswordSession: Bool { get async }
    /// Opens a vault-only session after the system prompt. Core failures are `passwordNeeded`.
    func unlockWithBiometrics() async throws -> BiometricUnlockOutcome
    /// The same, with the question shown on `surface` instead of a system window.
    func unlockWithBiometrics(on surface: BiometricSurface) async throws -> BiometricUnlockOutcome
    /// The kind to offer on the lock screen, or `nil`. May delete a dead wrap; never prompts.
    func biometricOption() async -> BiometricKind?
    func biometricStatus() async -> BiometricStatus
    /// Confirms the password, then seals a new biometric unlock key. A wrong password stores nothing.
    func enableBiometricUnlock(password: SecretBytes) async throws
    /// No password needed (Q-N5-1).
    func disableBiometricUnlock() async throws
    /// Confirms the password and upgrades a vault-only session to a full one.
    func reauthenticate(password: SecretBytes) async throws

    func confirmKit() async throws
    func sync() async -> SyncOutcome
    func handleRevoked() async -> Int
    func exportUnsyncedChanges(password: SecretBytes) async throws -> String
    func removeLocalAccount() async throws
    func signOut() async throws
    func enterNewSecretKey(_ text: SecretBytes) async throws
    func reregister() async throws

    func changePassword(current: SecretBytes, new: SecretBytes) async throws -> KeyChangeResult
    func rotateSecretKey(password: SecretBytes) async throws -> (result: KeyChangeResult, secretKeyText: String)
    func replaceRecoveryKey() async throws -> (result: KeyChangeResult, recoveryKeyText: String)
    func rotateVaultKey(password: SecretBytes) async throws -> (result: KeyChangeResult, recoveryKeyText: String)
    func devices() async throws -> [DeviceRecord]
    func revokeDevice(_ deviceId: String) async throws
    func renameDevice(_ deviceId: String, to name: String) async throws
    func exportVault() async throws -> String
    func restoreExport(file: String, password: SecretBytes, secretKeyText: SecretBytes) async throws -> Int

    /// Device-only: whether to ask for an encrypted export now (R-STO-14).
    func backupAdvice() async -> BackupAdvice
    /// The text of the last `exportVault()` was saved to a file.
    func exportSaved() async throws
    /// Device-only, locked: opens the vault's own recovery envelope. Nothing is removed.
    func beginRecoveryHere(recoveryKeyText: SecretBytes) async throws -> any RecoveryAttempting

    /// The SSH agent host for this session (macOS app only; ADR 0023). Fakes return `nil`.
    func sshAgent(_ setup: SSHAgentSetup) -> (any SSHAgentControlling)?
}

extension VaultSessionProviding {
    public func unlockThrottleSeconds() async -> Int { 0 }
    public func unlockWithBiometrics(on surface: BiometricSurface) async throws -> BiometricUnlockOutcome {
        try await unlockWithBiometrics()
    }
    public var isDeviceOnly: Bool { false }
    public func backupAdvice() async -> BackupAdvice { .none }
    public func exportSaved() async throws {}
    public func beginRecoveryHere(recoveryKeyText: SecretBytes) async throws -> any RecoveryAttempting {
        throw UrkeyError.invalid("not a device-only vault")
    }
    public func sshAgent(_ setup: SSHAgentSetup) -> (any SSHAgentControlling)? { nil }
}

extension VaultSession: VaultSessionProviding {
    public nonisolated func sshAgent(_ setup: SSHAgentSetup) -> (any SSHAgentControlling)? {
        SSHAgentHost(core: core, policy: setup.policy, settings: setup.settings, namer: setup.namer,
            applications: setup.applications, unlocker: setup.unlocker, socket: setup.socket)
    }

    public nonisolated var data: any VaultData { core }

    public func beginRecoveryHere(recoveryKeyText: SecretBytes) async throws -> any RecoveryAttempting {
        try await beginDeviceOnlyRecovery(recoveryKeyText: recoveryKeyText)
        return DeviceOnlyRecovery(session: self)
    }
}

/// A recovery waiting for the new master password. `RecoveryAttempt` is wrapped by `LiveAccounts`.
public protocol RecoveryAttempting: Sendable {
    func finish(newPassword: SecretBytes) async throws -> (session: any VaultSessionProviding, kit: EmergencyKit)
    func cancel() async
}

/// The flows that start without a signed-in account. `LiveAccounts` is the implementation.
public protocol AccountProviding: Sendable {
    /// The account saved by a previous run, locked, or `nil`.
    func openSaved() async throws -> (any VaultSessionProviding)?
    func createAccount(
        email: String, password: SecretBytes, deviceName: String, origin: String?, setupCode: SecretBytes?
    ) async throws -> (session: any VaultSessionProviding, kit: EmergencyKit)
    /// Creates a vault on this device only: nothing is sent anywhere (ADR 0027 §7).
    func createDeviceOnlyVault(password: SecretBytes, deviceName: String) async throws
        -> (session: any VaultSessionProviding, kit: EmergencyKit)
    /// Deletes a saved vault that cannot be read, after the user confirmed it.
    func discardUnreadableVault() async throws
    /// How the server creates accounts (ADR 0027 §4); `setupCode` when unknown.
    func accountCreation(origin: String?) async -> AccountCreation
    /// The server used when the user types no address.
    var defaultServer: String { get }
    /// Whether `origin` is an UrKey server, and how it creates accounts.
    func checkServer(origin: String) async throws -> AccountCreation
    func signIn(
        email: String, password: SecretBytes, secretKeyText: SecretBytes, deviceName: String, origin: String?
    ) async throws -> any VaultSessionProviding
    func beginRecovery(email: String, recoveryKeyText: SecretBytes, deviceName: String, origin: String?) async throws
        -> any RecoveryAttempting
}

public struct LiveAccounts: AccountProviding {
    private let environment: UrkeyEnvironment

    public init(environment: UrkeyEnvironment) { self.environment = environment }

    public func openSaved() async throws -> (any VaultSessionProviding)? {
        try await VaultSession.open(environment: environment)
    }

    public func createAccount(
        email: String, password: SecretBytes, deviceName: String, origin: String?, setupCode: SecretBytes?
    ) async throws -> (session: any VaultSessionProviding, kit: EmergencyKit) {
        let created = try await AccountService(environment: environment)
            .createAccount(email: email, password: password, deviceName: deviceName, origin: origin, setupCode: setupCode)
        return (created.session, created.kit)
    }

    public func createDeviceOnlyVault(password: SecretBytes, deviceName: String) async throws
        -> (session: any VaultSessionProviding, kit: EmergencyKit)
    {
        let created = try await AccountService(environment: environment)
            .createDeviceOnlyVault(password: password, deviceName: deviceName)
        return (created.session, created.kit)
    }

    public func discardUnreadableVault() async throws {
        // A vault that opens is removed only through its own session.
        if (try? environment.vault.readProfile()) != nil { throw UrkeyError.vaultExists }
        try environment.vault.deleteAll()
    }

    public func accountCreation(origin: String?) async -> AccountCreation {
        await AccountService(environment: environment).accountCreation(origin: origin)
    }

    public var defaultServer: String { environment.apiOrigin }

    public func checkServer(origin: String) async throws -> AccountCreation {
        try await AccountService(environment: environment).checkServer(origin: origin)
    }

    public func signIn(
        email: String, password: SecretBytes, secretKeyText: SecretBytes, deviceName: String, origin: String?
    ) async throws -> any VaultSessionProviding {
        try await AccountService(environment: environment).signIn(
            email: email, password: password, secretKeyText: secretKeyText, deviceName: deviceName, origin: origin)
    }

    public func beginRecovery(email: String, recoveryKeyText: SecretBytes, deviceName: String, origin: String?)
        async throws -> any RecoveryAttempting
    {
        LiveRecovery(
            attempt: try await AccountService(environment: environment).beginRecovery(
                email: email, recoveryKeyText: recoveryKeyText, deviceName: deviceName, origin: origin))
    }

    private struct LiveRecovery: RecoveryAttempting {
        let attempt: RecoveryAttempt

        func finish(newPassword: SecretBytes) async throws -> (session: any VaultSessionProviding, kit: EmergencyKit) {
            let done = try await attempt.finish(newPassword: newPassword)
            return (done.session, done.kit)
        }

        func cancel() async { await attempt.cancel() }
    }
}
