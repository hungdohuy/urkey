import Foundation

/// One configured account on this device (design §1.1): unlock and lock, the Emergency Kit
/// confirmation, sign-out, and what to do when this device is revoked. Sync, key changes and
/// devices are added by task 6.
public actor VaultSession {
    public internal(set) var profile: Profile
    public nonisolated let core: CoreActor
    public nonisolated let session: SessionManager
    /// The sync loop (design §4.6). Use `sync()` rather than this directly.
    nonisolated let syncEngine: SyncEngine
    let environment: UrkeyEnvironment
    /// The vault lives on this device only (ADR 0027 §7); fixed for the life of the session.
    public nonisolated let isDeviceOnly: Bool
    /// Device-only: when the last export was made and what it contained, until it is saved.
    var lastExport: (at: Int64, seq: UInt64)?

    init(profile: Profile, environment: UrkeyEnvironment, core: CoreActor, session: SessionManager) {
        self.profile = profile
        self.environment = environment
        self.isDeviceOnly = profile.isDeviceOnly
        self.core = core
        self.session = session
        self.syncEngine = SyncEngine(core: core, session: session, deviceId: profile.deviceId)
    }

    /// Opens the account saved by a previous run, or `nil` if there is none. The vault stays
    /// locked; `unlock` opens it.
    public static func open(environment: UrkeyEnvironment) async throws -> VaultSession? {
        guard let profile = try environment.vault.readProfile() else { return nil }
        return try await assemble(profile: profile, environment: environment)
    }

    static func assemble(profile: Profile, environment: UrkeyEnvironment) async throws -> VaultSession {
        let core = CoreActor(deviceId: profile.deviceId, store: environment.vault)
        try await core.load(account: try profile.accountJSON())
        if let keys = profile.currentKeys { try await core.setLocal(recoveryEnv: keys.recoveryEnv) }
        // A keyset change from another device is waiting: keep the saved state untouched until the
        // user unlocks onto the new vault key (design §4.7).
        if profile.pendingAccount != nil { await core.suspendPersistence() }
        return VaultSession(
            profile: profile, environment: environment, core: core,
            session: makeManager(profile: profile, environment: environment))
    }

    public var isUnlocked: Bool { get async { await core.isUnlocked } }

    // MARK: unlock and lock

    /// Unlocks with the master password and the Secret Key kept on this device (crypto §7.3). Works
    /// offline. One error for a wrong password and a damaged envelope: `couldNotUnlock`.
    public func unlock(password: SecretBytes) async throws {
        try await throttledAttempt { try await self.unlockUnthrottled(password: password) }
    }

    /// Seconds a master-password attempt must still wait (ADR 0025); 0 = allowed.
    public func unlockThrottleSeconds() async -> Int { await environment.throttle.status().remainingSeconds }

    /// Runs one master-password check under the throttle (ADR 0025): a throttled attempt throws
    /// `throttled` before any key derivation; a wrong password stays counted; a failure that says
    /// nothing about the password is refunded; a right one clears the count.
    func throttledAttempt<T>(_ work: () async throws -> T) async throws -> T {
        let throttle = environment.throttle
        let ticket = try await throttle.begin()
        do {
            let value = try await work()
            await throttle.succeed()
            return value
        } catch let failure as UrkeyError where failure == .couldNotUnlock {
            throw failure
        } catch {
            await throttle.refund(ticket)
            throw error
        }
    }

    private func unlockUnthrottled(password: SecretBytes) async throws {
        guard !profile.needsSecretKey,
            let secretKey = try environment.secrets.read(.accountSecretKey(accountId: profile.accountId))
        else { throw UrkeyError.secretKeyMissing }
        if isDeviceOnly {
            try await unlockDeviceOnly(password: password, secretKey: secretKey)
            return await resealAfterPasswordUnlock()
        }
        // A freshly created account whose first account fetch was offline has no cached state yet.
        if profile.account == nil { try await refreshAccount() }
        if let pending = profile.pendingAccount, let old = profile.account {
            try await unlockOntoNewVaultKey(password: password, secretKey: secretKey, old: old, new: pending)
        } else {
            try await core.unlock(password: password, secretKey: secretKey)
        }
        await resealAfterPasswordUnlock()
    }

    /// Design §4.7: another device rotated the vault key. Opens the old envelope to keep unsynced
    /// edits, switches to the new one, pulls everything under the new key and rebases the edits.
    private func unlockOntoNewVaultKey(
        password: SecretBytes, secretKey: SecretBytes, old: JSONValue, new: JSONValue
    ) async throws {
        try await core.unlockWithRotation(
            password: password, secretKey: secretKey, old: try old.jsonText(), new: try new.jsonText())
        _ = try await syncEngine.pullOnly()
        try await core.finishRotation()
        profile.account = new
        profile.pendingAccount = nil
        try environment.vault.writeProfile(profile)
        await core.resumePersistence()
        try await core.saveSyncState()
    }

    /// Saves the sync state, wipes every key and drops the session token (R-ACC-5). No server call.
    public func lock() async {
        await core.lock()
        await session.drop()
    }

    // MARK: setup

    /// The user saved the Emergency Kit and typed the check characters (design §4.1 step 7).
    public func confirmKit() throws {
        profile.kitConfirmed = true
        try environment.vault.writeProfile(profile)
    }

    /// Fetches the account state (`GET /v1/account`) and caches it in the core and the profile.
    public func refreshAccount() async throws {
        try requireServer()
        let account = try await Self.fetchAccount(session)
        try await core.setAccount(try account.jsonText())
        profile.account = account
        try environment.vault.writeProfile(profile)
    }

    static func fetchAccount(_ session: SessionManager) async throws -> JSONValue {
        let data = try await session.send("GET", "/v1/account")
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: data), let account = value["account"] else {
            throw UrkeyError.invalid("unexpected account response")
        }
        return account
    }

    // MARK: sign-out and revocation

    /// Signs out of this Mac: ends the session on the server (best effort), then removes the
    /// Secret Key, the device key and every local file (design §4.8).
    public func signOut() async throws {
        if !isDeviceOnly { await session.logout() }
        try await removeLocalAccount()
    }

    /// Everything on this device that belongs to the account. Idempotent.
    public func removeLocalAccount() async throws {
        await core.lock()
        await session.drop()
        // The biometric key goes first, while the account id is known (ADR 0021: sign-out, removal
        // and the start of a recovery delete it). A failure does not stop the rest.
        let biometricFailure = deleteBiometricItems()
        try environment.secrets.delete(.accountSecretKey(accountId: profile.accountId))
        try environment.secrets.delete(.deviceSeed(deviceId: profile.deviceId))
        try environment.vault.deleteAll()
        await environment.throttle.succeed()   // a new account starts with a clean count
        if let biometricFailure { throw biometricFailure }
    }

    /// `401 device_revoked`: wipes the keys and drops the token. Returns how many local changes were
    /// never synced, so the screen can offer an export first (sync.md §8.3).
    public func handleRevoked() async -> Int {
        await core.lock()
        await session.drop()
        // A revoked device keeps no biometric key (ADR 0021); best effort, the screen shows anyway.
        _ = deleteBiometricItems(turnOff: true)
        // Persisted for the AutoFill extension (ios-app.md §6.6); best effort, the screen shows anyway.
        profile.revoked = true
        try? environment.vault.writeProfile(profile)
        return (try? await core.status().pending) ?? 0
    }

    /// Writes the unsynced changes of a revoked device into an encrypted export: unlocks from the
    /// cached envelope (offline), exports, locks again (design §4.8 step 2).
    public func exportUnsyncedChanges(password: SecretBytes) async throws -> String {
        try await unlock(password: password)
        do {
            let file = try await core.exportVault(now: environment.now())
            await lock()
            return file
        } catch {
            await lock()
            throw error
        }
    }
}
