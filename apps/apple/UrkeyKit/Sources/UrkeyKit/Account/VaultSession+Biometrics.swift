import Foundation

/// Biometric unlock in the app (R-MAC-3, R-IOS-5, biometric-unlock.md §3): turn it on and off, unlock
/// with it, and keep the wrap in step with password unlocks and key changes. A biometric session
/// holds the vault key only: everything that needs the password asks for it (`passwordRequired`).
extension VaultSession {
    var biometricService: BiometricUnlockService {
        BiometricUnlockService(
            accountId: profile.accountId, core: core, vault: environment.vault, environment: environment)
    }

    /// The storage rules write the profile themselves; take over the biometric fields so a later
    /// `writeProfile(profile)` of this session does not bring back old values.
    func refreshBiometricFields() {
        guard let stored = try? environment.vault.readProfile() else { return }
        profile.biometricUnlock = stored.biometricUnlock
        profile.biometricNotAfter = stored.biometricNotAfter
        profile.biometricBootTime = stored.biometricBootTime
    }

    /// True for a password session; false when locked or unlocked by biometrics (vault only).
    public var hasPasswordSession: Bool { get async { await core.hasPasswordSession } }

    // MARK: settings

    public func biometricStatus() -> BiometricStatus {
        BiometricStatus(availability: biometricService.availability(), isOn: profile.biometricUnlock)
    }

    /// The lock screen's question: can the button be offered now? Preconditions first (a vault-key
    /// change or a new Secret Key waiting means the password), then the storage pre-check, which
    /// deletes a dead wrap without ever showing a prompt.
    public func biometricOption() -> BiometricKind? {
        guard biometricPreconditions else { return nil }
        let kind = biometricService.option()
        refreshBiometricFields()
        return kind
    }

    private var biometricPreconditions: Bool {
        profile.biometricUnlock && !profile.needsSecretKey && profile.pendingAccount == nil
            && profile.account != nil && !profile.revoked
            && profile.nextKeys == nil   // an interrupted key change: the password settles it
    }

    /// Turns the setting on. The master password is confirmed first (it unlocks the vault again, so
    /// the session is a password session), then a new `BUK` is sealed and stored. A wrong password
    /// stores nothing (`couldNotUnlock`).
    public func enableBiometricUnlock(password: SecretBytes) async throws {
        guard biometricService.availability().kind != nil, !profile.needsSecretKey, profile.pendingAccount == nil,
            profile.account != nil, !profile.revoked
        else { throw UrkeyError.invalid("biometric unavailable") }
        try await verifyPassword(password)
        try await biometricService.enable()
        refreshBiometricFields()
    }

    /// Turns the setting off and deletes `BUK` and the wrap. No password needed (Q-N5-1).
    public func disableBiometricUnlock() throws {
        defer { refreshBiometricFields() }
        try biometricService.disable()
    }

    // MARK: unlock

    /// Unlocks with biometrics into a vault-only session (crypto §8.4). Mirrors `unlock(password:)`
    /// for the preconditions and the lock handling; a lock that runs during the system prompt wins.
    /// Core failures are not thrown: they are `passwordNeeded` (one outcome for every cause).
    public func unlockWithBiometrics() async throws -> BiometricUnlockOutcome {
        guard biometricPreconditions else { return .passwordNeeded }
        if await core.isUnlocked { return .unlocked }
        let epoch = await core.lockEpoch
        defer { refreshBiometricFields() }
        return try await biometricService.unlock(into: core, epoch: epoch)
    }

    /// The same, asked on `surface`. `unlocked` means that this very question was answered with a finger:
    /// a vault that was opened another way meanwhile is reported as `cancelled` (ADR 0030).
    public func unlockWithBiometrics(on surface: BiometricSurface) async throws -> BiometricUnlockOutcome {
        guard biometricPreconditions else { return .passwordNeeded }
        if await core.isUnlocked { return .cancelled }
        let epoch = await core.lockEpoch
        defer { refreshBiometricFields() }
        return try await biometricService.unlock(into: core, epoch: epoch, on: surface)
    }

    // MARK: password session

    /// Confirms the master password and upgrades a vault-only session to a full one, so a step-up
    /// operation can run (crypto §7.8). The wrap is re-sealed like after any password unlock.
    public func reauthenticate(password: SecretBytes) async throws {
        guard await core.isUnlocked else { throw UrkeyError.locked }
        try await verifyPassword(password)
        await resealAfterPasswordUnlock()
    }

    /// Unlocks the open core again with the password and the Secret Key kept on this device; a wrong
    /// password fails as `couldNotUnlock` and leaves the session as it was.
    /// A master-password attempt like any other: it is throttled and counted (ADR 0025).
    func verifyPassword(_ password: SecretBytes) async throws {
        guard await core.isUnlocked else { throw UrkeyError.locked }
        try await throttledAttempt {
            guard let key = try environment.secrets.read(.accountSecretKey(accountId: profile.accountId)) else {
                throw UrkeyError.secretKeyMissing
            }
            try await core.unlock(password: password, secretKey: key)
        }
    }

    /// For an operation that takes the password itself: a vault-only session becomes a full one.
    func requirePasswordSession(_ password: SecretBytes) async throws {
        if await !core.hasPasswordSession { try await reauthenticate(password: password) }
    }

    // MARK: keeping the wrap current

    /// Design C-1: every password unlock re-seals under a fresh `BUK` when the setting is on.
    func resealAfterPasswordUnlock() async {
        // A revoked device (its unsynced changes can still be exported) keeps no biometric key.
        guard profile.biometricUnlock, !profile.revoked else { return }
        await biometricService.reseal()
        refreshBiometricFields()
    }

    /// The password, the Secret Key or the vault key changed on this device: the old wrap is stale by
    /// construction (new salt or `vmk_id`). Re-seal under the new state, or delete it if that cannot
    /// be done.
    func resealAfterKeyChange() async { await resealAfterPasswordUnlock() }

    /// Deletes `BUK` and the wrap (sign-out, removal, revocation, recovery). Never throws: the
    /// account's files go on being removed; the first error is returned for the caller to raise.
    func deleteBiometricItems(turnOff: Bool = false) -> (any Error)? {
        defer { refreshBiometricFields() }
        do {
            if turnOff { try biometricService.disable() } else { try biometricService.deleteAll() }
        } catch {
            return error
        }
        return nil
    }
}
