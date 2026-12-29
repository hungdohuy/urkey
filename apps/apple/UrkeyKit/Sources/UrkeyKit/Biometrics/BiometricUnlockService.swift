import Foundation

/// Orchestrates biometric unlock for one account: enable, re-seal, unlock, disable (R-MAC-3, R-IOS-5,
/// biometric-unlock.md §3). The only place that joins the core (`CoreActor`), the storage rules
/// (`BiometricUnlockStorage`) and the platform seams. `VaultSession` (app) and `AutoFillSession`
/// (extension, over a read-only store) both use it; it never decides what the screens say.
///
/// Rules it keeps:
/// - Sealing needs a **password** session (the core refuses otherwise) and draws a **new** `BUK`
///   every time (design C-1); the key goes straight into the biometry-gated store and is wiped.
/// - A failure of the wrap or its checks deletes `BUK` and the wrap (ADR 0024) and is reported as
///   one outcome, `passwordNeeded`, whatever the cause (crypto §10).
/// - A user cancel and the system lockout delete nothing.
struct BiometricUnlockService: Sendable {
    /// The text of the system prompt.
    static let promptReason = "Unlock UrKey"

    let accountId: String
    let core: CoreActor
    let storage: BiometricUnlockStorage
    let biometrics: any BiometricAuthenticating
    let bootTime: any BootTimeSource
    let now: @Sendable () -> Date

    init(accountId: String, core: CoreActor, vault: any VaultStore, environment: UrkeyEnvironment) {
        self.init(
            accountId: accountId, core: core, vault: vault, keys: environment.biometricKeys,
            biometrics: environment.biometrics, bootTime: environment.bootTime, now: environment.now)
    }

    init(
        accountId: String, core: CoreActor, vault: any VaultStore, keys: any BiometricKeyStore,
        biometrics: any BiometricAuthenticating, bootTime: any BootTimeSource,
        now: @escaping @Sendable () -> Date
    ) {
        self.accountId = accountId
        self.core = core
        self.storage = BiometricUnlockStorage(vault: vault, keys: keys, bootTime: bootTime, now: now)
        self.biometrics = biometrics
        self.bootTime = bootTime
        self.now = now
    }

    func availability() -> BiometricAvailability { biometrics.availability() }

    // MARK: sealing (password session only)

    /// Seals the open vault under a fresh `BUK` and stores wrap, key and setting. Throws
    /// `passwordRequired` in a vault-only session and `locked` when nothing is open.
    func seal() async throws {
        let boot: UInt64
        do { boot = try bootTime.bootTimeUnixSeconds() } catch { throw UrkeyError.invalid("boot time") }
        let sealed = try await core.sealBiometric(now: now(), bootTime: boot)
        try storage.save(sealed, accountId: accountId)
    }

    /// Turns the setting on: biometrics must be usable and the session a password session.
    func enable() async throws {
        guard availability().kind != nil else { throw UrkeyError.invalid("biometric unavailable") }
        try await seal()
    }

    /// After a password unlock or a key change with the setting on: a new `BUK`, wrap and
    /// `not_after`. Never fails the caller: a seal that cannot happen (vault-only session, no usable
    /// biometrics) deletes the old pair, so a stale wrap does not linger; the next password unlock
    /// seals again. Biometrics that are gone for good turn the setting off.
    func reseal() async {
        switch availability() {
        case .available, .lockedOut:
            do { try await seal() } catch { try? storage.clear(accountId: accountId) }
        case .notEnrolled, .noPasscode, .unavailable, .notInThisBuild:
            try? storage.disable(accountId: accountId)
        }
    }

    /// Turns the setting off and deletes `BUK` and the wrap. No password needed (Q-N5-1).
    func disable() throws { try storage.disable(accountId: accountId) }

    /// Deletes both without touching the setting (sign-out, removal, revocation, recovery).
    func deleteAll() throws { try storage.clear(accountId: accountId) }

    // MARK: unlocking

    /// Whether biometric unlock is worth offering now: the setting is on, biometrics are usable and
    /// the pre-check says the wrap is alive. A dead wrap is deleted here and no prompt is shown.
    func option() -> BiometricKind? {
        guard let kind = availability().kind else { return nil }
        do { return try storage.precheck(accountId: accountId) == nil ? kind : nil } catch { return nil }
    }

    /// Reads `BUK` (this shows the system prompt) and opens the wrap into a vault-only session.
    /// `epoch` is the core's lock epoch taken before the prompt: a lock that ran meanwhile stops the
    /// unlock (`locked`) and leaves the core locked.
    func unlock(into target: CoreActor, epoch: UInt64, on surface: BiometricSurface? = nil) async throws -> BiometricUnlockOutcome {
        switch availability() {
        case .available: break
        case .lockedOut: return .lockedOut
        case .notEnrolled, .noPasscode, .unavailable, .notInThisBuild: return .unavailable
        }
        let attempt = try await storage.begin(accountId: accountId, reason: Self.promptReason, on: surface)
        guard await target.lockEpoch == epoch else { throw UrkeyError.locked }
        switch attempt {
        case .off, .passwordNeeded: return .passwordNeeded
        case .cancelled: return .cancelled
        case .lockedOut: return .lockedOut
        case .unavailable: return .unavailable
        case .biometryChanged: return .biometryChanged
        case .ready(let key, let wrap):
            // An unreadable boot time is not a wrap failure: nothing is deleted.
            guard let boot = try? bootTime.bootTimeUnixSeconds() else { return .passwordNeeded }
            do {
                try await target.unlockBiometric(key: key, wrap: wrap, now: now(), bootTime: boot)
            } catch {
                try? storage.failed(accountId: accountId)
                return .passwordNeeded
            }
            // Locked between the check and the call: the core must not stay open.
            guard await target.lockEpoch == epoch else {
                await target.lock()
                throw UrkeyError.locked
            }
            return .unlocked
        }
    }
}
