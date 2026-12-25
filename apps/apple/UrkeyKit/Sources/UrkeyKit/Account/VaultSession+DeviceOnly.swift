import Foundation
import UrkeyCore

// A vault that lives on this device only ("this device only", ADR 0027 §7): no server, no email.
// The keys and the Emergency Kit are the same as for an account; what a server would do (accept
// edits, keep the recovery envelope, apply a key change) happens here. Its files are the only copy
// of the vault, so nothing in this file removes them.

/// Whether a device-only vault should be backed up now (R-STO-14).
public enum BackupAdvice: Sendable, Equatable {
    case none
    /// There are items and they were never exported.
    case neverBackedUp
    /// The vault changed since the last export, which is old.
    case outOfDate
}

/// The transport of a vault without a server: every request fails before it leaves the app.
struct NoServerTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw UrkeyError.noServer
    }
}

extension VaultSession {
    /// An export older than this is out of date once the vault has changed.
    static let backupInterval: TimeInterval = 30 * 24 * 60 * 60

    /// The session manager for `profile`. A device-only vault gets one that cannot send anything.
    static func makeManager(profile: Profile, environment: UrkeyEnvironment) -> SessionManager {
        let api = profile.isDeviceOnly
            ? APIClient(
                transport: NoServerTransport(), origin: "", clientVersion: environment.clientVersion,
                platform: environment.platform)
            : environment.api(origin: profile.apiOrigin)
        return SessionManager(
            api: api, accountId: profile.accountId, deviceId: profile.deviceId,
            signer: DeviceSigner(store: environment.secrets, deviceId: profile.deviceId), now: environment.now)
    }

    /// For the operations that only exist with a server.
    func requireServer() throws {
        if isDeviceOnly { throw UrkeyError.noServer }
    }

    // MARK: unlock

    /// Unlocks with the current keys. If a key change was interrupted, the Secret Key in the Keychain
    /// may already be the new one: then the envelope saved for it (`nextKeys`) opens the vault and
    /// takes over. Whichever opens, the other one is dropped.
    func unlockDeviceOnly(password: SecretBytes, secretKey: SecretBytes) async throws {
        do {
            try await core.unlock(password: password, secretKey: secretKey)
        } catch UrkeyError.couldNotUnlock {
            guard let current = profile.currentKeys, let next = profile.nextKeys else { throw UrkeyError.couldNotUnlock }
            try await use(next)
            do {
                try await core.unlock(password: password, secretKey: secretKey)
            } catch {
                try await use(current)
                throw error
            }
            profile.adopt(next)
            profile.kitConfirmed = false   // the app stopped before the new kit could be saved
            try? environment.vault.writeProfile(profile)
            return
        }
        guard profile.nextKeys != nil else { return }
        profile.nextKeys = nil
        try? environment.vault.writeProfile(profile)
    }

    private func use(_ keys: LocalKeys) async throws {
        try await core.setAccount(try keys.account.jsonText())
        try await core.setLocal(recoveryEnv: keys.recoveryEnv)
    }

    // MARK: key changes

    /// Applies the prepared key change on this device. The Secret Key (Keychain) and its envelope
    /// (a file) cannot be written in one step, so the new envelope is saved next to the old one
    /// first; whatever happens in between, one of the two opens with the stored Secret Key.
    func commitDeviceOnly(newSecretKeyText: String? = nil, kitConfirmed: Bool? = nil) async throws -> JSONValue {
        do {
            let next = try LocalKeys(try await core.localChange())
            var changed = profile
            changed.adopt(next)
            if let kitConfirmed { changed.kitConfirmed = kitConfirmed }
            if let newSecretKeyText {
                changed.needsSecretKey = false
                var waiting = profile
                waiting.nextKeys = next
                try environment.vault.writeProfile(waiting)
                do {
                    try replaceSecretKey(SecretBytes(utf8: newSecretKeyText))
                } catch {
                    try? environment.vault.writeProfile(profile)
                    throw error
                }
                // From here the change has happened: `waiting` on disk opens with the new Secret Key.
                try? environment.vault.writeProfile(changed)
            } else {
                try environment.vault.writeProfile(changed)
            }
            profile = changed
            do {
                _ = try await core.commitChange(account: try next.account.jsonText())
            } catch {
                try await use(next)   // locked meanwhile: the next unlock needs the new state
            }
            return next.account
        } catch {
            try? await core.discardChange()
            throw error
        }
    }

    /// Stores a new Secret Key; if that fails, puts the old one back.
    private func replaceSecretKey(_ text: SecretBytes) throws {
        let name = SecretName.accountSecretKey(accountId: profile.accountId)
        let old = try environment.secrets.read(name)
        do {
            try storeSecretKey(text)
        } catch {
            if let old { try? environment.secrets.write(name, old) }
            throw error
        }
    }

    // MARK: recovery

    /// "Forgot your password?" of a device-only vault: opens the vault's own recovery envelope.
    /// Nothing is changed or removed until `finishDeviceOnlyRecovery`.
    public func beginDeviceOnlyRecovery(recoveryKeyText: SecretBytes) async throws {
        guard isDeviceOnly, let current = profile.currentKeys else { throw UrkeyError.invalid("not a device-only vault") }
        guard !(await core.isUnlocked) else { throw UrkeyError.invalid("already unlocked") }
        do {
            do {
                try await core.openLocalRecovery(recoveryKeyText)
            } catch UrkeyError.couldNotUnlock {
                // The kit may be the one of a key change that was interrupted.
                guard let next = profile.nextKeys else { throw UrkeyError.couldNotUnlock }
                try await use(next)
                do { try await core.openLocalRecovery(recoveryKeyText) } catch {
                    try await use(current)
                    throw error
                }
                profile.adopt(next)
            }
        } catch UrkeyError.couldNotUnlock {
            throw UrkeyError.invalid("recovery key")
        }
    }

    /// Sets the new master password and makes a new Secret Key and Recovery Key. Every item stays.
    public func finishDeviceOnlyRecovery(newPassword: SecretBytes) async throws -> EmergencyKit {
        let setup = try await core.prepareRecoverySetup(newPassword: newPassword)
        _ = try await commitDeviceOnly(newSecretKeyText: setup.kit.secretKeyText, kitConfirmed: false)
        _ = deleteBiometricItems(turnOff: true)   // recovery ends biometric unlock (ADR 0021)
        await environment.throttle.succeed()
        return setup.kit
    }

    /// Gives up a recovery; the vault is as it was.
    public func cancelDeviceOnlyRecovery() async {
        await core.lock()
        if let saved = (try? environment.vault.readProfile()) ?? nil, let keys = saved.currentKeys {
            profile = saved
            try? await use(keys)
        }
    }

    // MARK: backup (R-STO-14)

    /// Whether to ask for an encrypted export now. Always `none` for a vault on a server.
    public func backupAdvice() async -> BackupAdvice {
        guard isDeviceOnly, let items = try? await core.listItems(), !items.isEmpty else { return .none }
        guard let at = profile.exportedAt, let exported = profile.exportedSeq else { return .neverBackedUp }
        let changed = ((try? await core.cursor()) ?? 0) > exported
        let age = environment.now().timeIntervalSince1970 - TimeInterval(at)
        return changed && age >= Self.backupInterval ? .outOfDate : .none
    }

    /// The last export was written to a file the user chose. (`async`, or the protocol's empty default
    /// would be chosen over it.)
    public func exportSaved() async throws {
        guard isDeviceOnly, let export = lastExport else { return }
        profile.exportedAt = export.at
        profile.exportedSeq = export.seq
        try environment.vault.writeProfile(profile)
    }
}

/// A recovery of a device-only vault that has opened the envelope and waits for the new password.
struct DeviceOnlyRecovery: RecoveryAttempting {
    let session: VaultSession

    func finish(newPassword: SecretBytes) async throws -> (session: any VaultSessionProviding, kit: EmergencyKit) {
        (session, try await session.finishDeviceOnlyRecovery(newPassword: newPassword))
    }

    func cancel() async { await session.cancelDeviceOnlyRecovery() }
}

extension LocalKeys {
    init(_ state: LocalVaultState) throws {
        guard let account = try? JSONDecoder().decode(JSONValue.self, from: Data(state.accountJson.utf8)) else {
            throw UrkeyError.invalid("unexpected core output")
        }
        self.init(account: account, recoveryEnv: state.recoveryEnv)
    }
}
