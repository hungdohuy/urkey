import Foundation

/// The storage half of biometric unlock: the wrap file, the `BUK` Keychain item and the `Profile`
/// flag with its non-secret pre-check copy (biometric-unlock.md §3, ADR 0024). The service built in
/// N5.5 drives it; it never touches the core.
///
/// Rules this type enforces:
/// - **Any wrap or policy failure deletes the `BUK` item and the wrap file** (ADR 0024). The next
///   password unlock seals a new pair.
/// - A user **cancel** and the system's **biometric lockout** are not failures: nothing is deleted.
/// - An item that cannot be read although the setting is on (enrolment changed, passcode removed)
///   deletes both and turns the setting off (Q-N5-2).
/// - Before any prompt the pre-check copy in `Profile` is compared with the clock and the boot
///   time; a dead wrap is deleted and the prompt is never shown (L2). The copy is only a hint: the
///   core re-checks the values sealed inside the wrap.
public struct BiometricUnlockStorage: Sendable {
    /// What `begin` found.
    public enum Attempt: Sendable {
        /// The key was read (the prompt was shown) and the wrap file is present: hand both to
        /// `CoreActor.unlockBiometric`. If that fails, call `failed(accountId:)`.
        case ready(key: SecretBytes, wrap: Data)
        /// The setting is off: ask for the password.
        case off
        /// The wrap is dead or missing (expired, restarted, rolled-back clock, lost file). Both
        /// items were deleted; no prompt was shown. Ask for the password.
        case passwordNeeded
        /// The user cancelled the prompt. Nothing deleted.
        case cancelled
        /// The system locked biometry out. Nothing deleted.
        case lockedOut
        /// Biometry is not usable now (no biometry or passcode, no team id). Nothing deleted.
        case unavailable
        /// The key item is unreadable: enrolment changed or the passcode was removed. Both items
        /// were deleted and the setting turned off; tell the user to turn it on again.
        case biometryChanged
    }

    private let vault: any VaultStore
    private let keys: any BiometricKeyStore
    private let bootTime: any BootTimeSource
    private let now: @Sendable () -> Date

    public init(
        vault: any VaultStore, keys: any BiometricKeyStore, bootTime: any BootTimeSource,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.vault = vault
        self.keys = keys
        self.bootTime = bootTime
        self.now = now
    }

    public init(environment: UrkeyEnvironment) {
        self.init(
            vault: environment.vault, keys: environment.biometricKeys, bootTime: environment.bootTime,
            now: environment.now)
    }

    /// Stores a fresh seal: the wrap file, then the key item, then the profile flag and copy. A
    /// failure at any step deletes what was written, so no half state is left.
    public func save(_ seal: BiometricSealResult, accountId: String) throws {
        do {
            try vault.writeBiometricWrap(seal.wrap)
            try keys.store(seal.unlockKey, accountId: accountId)
            guard var profile = try vault.readProfile() else { throw UrkeyError.invalid("no profile") }
            profile.biometricUnlock = true
            profile.biometricNotAfter = seal.notAfter
            profile.biometricBootTime = seal.bootTime
            try vault.writeProfile(profile)
        } catch {
            try? clear(accountId: accountId)
            throw error
        }
    }

    /// Turns biometric unlock off: deletes the item and the wrap and clears the setting.
    public func disable(accountId: String) throws { try clear(accountId: accountId, turnOff: true) }

    /// Deletes the `BUK` item and the wrap file, and the pre-check copy; both deletions are tried
    /// even if the first fails. `turnOff` also clears the user's setting. A read-only store (the
    /// AutoFill extension) cannot write the profile; the copy then stays, which is harmless because
    /// the missing wrap file already says "password".
    public func clear(accountId: String, turnOff: Bool = false) throws {
        var first: (any Error)?
        do { try keys.delete(accountId: accountId) } catch { first = error }
        do { try vault.deleteBiometricWrap() } catch { first = first ?? error }
        if var profile = try? vault.readProfile() {
            profile.biometricNotAfter = nil
            profile.biometricBootTime = nil
            if turnOff { profile.biometricUnlock = false }
            try? vault.writeProfile(profile)
        }
        if let first { throw first }
    }

    /// Whether the wrap is worth a prompt: setting on, wrap present, and the pre-check copy not
    /// dead. A dead wrap is deleted here. Never shows a prompt.
    public func precheck(accountId: String) throws -> Attempt? {
        guard let profile = try vault.readProfile(), profile.biometricUnlock else { return .off }
        let current = (try? bootTime.bootTimeUnixSeconds())
        guard
            try vault.readBiometricWrap() != nil,
            let notAfter = profile.biometricNotAfter, let sealedBoot = profile.biometricBootTime,
            let current
        else {
            // A lost file or copy is a dead wrap. An unreadable boot time is not a wrap failure.
            if current != nil { try clear(accountId: accountId) }
            return .passwordNeeded
        }
        let nowSeconds = UInt64(max(now().timeIntervalSince1970, 0))
        let retention = BiometricPolicy.retentionSeconds + BiometricPolicy.clockSkewSeconds
        let expired = nowSeconds > notAfter
        let restarted = sealedBoot != current
        let rolledBack = notAfter > retention && nowSeconds < notAfter - retention
        if expired || restarted || rolledBack {
            try clear(accountId: accountId)
            return .passwordNeeded
        }
        return nil
    }

    /// Runs the pre-check, then reads the key (the system prompt). See `Attempt` for what each
    /// outcome deleted.
    public func begin(accountId: String, reason: String, on surface: BiometricSurface? = nil) async throws -> Attempt {
        if let early = try precheck(accountId: accountId) { return early }
        guard let wrap = try vault.readBiometricWrap() else { return .passwordNeeded }
        do {
            let key = if let surface {
                try await keys.read(accountId: accountId, reason: reason, on: surface)
            } else {
                try await keys.read(accountId: accountId, reason: reason)
            }
            return .ready(key: key, wrap: wrap)
        } catch let error as BiometricError {
            switch error {
            case .cancelled: return .cancelled
            case .lockedOut: return .lockedOut
            case .unavailable: return .unavailable
            case .invalidated:
                try clear(accountId: accountId, turnOff: true)
                return .biometryChanged
            case .failed: return .unavailable
            }
        }
    }

    /// The wrap or its checks failed in the core (`couldNotUnlock`): delete both (ADR 0024).
    public func failed(accountId: String) throws { try clear(accountId: accountId) }
}
