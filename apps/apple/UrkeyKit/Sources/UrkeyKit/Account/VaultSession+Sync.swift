import Foundation
import UrkeyCore

/// What a sync cycle came to, in the terms the UI shows (design §5.2).
public enum SyncOutcome: Sendable, Equatable {
    case synced(SyncCounts, needsSecretKey: Bool)
    /// A cycle was already running; it will run once more.
    case coalesced
    /// Another device rotated the vault key: the vault is locked, unlock to continue (§4.7).
    case keysChanged
    case offline
    case updateRequired
    /// `device_revoked`: call `handleRevoked()` (§4.8).
    case revoked
    /// The server does not know this device (review N-2): call `reregister()`.
    case unknownDevice
    case rateLimited
    case failed(String)
}

extension VaultSession {
    // MARK: sync

    /// Runs one sync cycle and applies what it found. Never throws: the outcome says what happened.
    /// A device-only vault has nothing to exchange: it only reports its counts.
    public func sync() async -> SyncOutcome {
        if isDeviceOnly {
            guard await core.isUnlocked, let counts = try? await core.status() else { return .failed("locked") }
            return .synced(counts, needsSecretKey: false)
        }
        do {
            guard let report = try await syncEngine.run() else { return .coalesced }
            if let pending = report.keysetChange {
                try await beginKeysetChange(pending)
                return .keysChanged
            }
            if let account = report.refreshedAccount { try await cache(account: account) }
            if report.secretKeyRotated && !profile.needsSecretKey {
                profile.needsSecretKey = true
                try environment.vault.writeProfile(profile)
            }
            return .synced(report.counts, needsSecretKey: profile.needsSecretKey)
        } catch let error as UrkeyError {
            switch error {
            case .network: return .offline
            case .updateRequired: return .updateRequired
            case .revoked: return .revoked
            case .unknownDevice: return .unknownDevice
            case .rateLimited: return .rateLimited
            case .locked: return .failed("locked")
            default: return .failed(String(describing: error))
            }
        } catch {
            return .failed("error")
        }
    }

    /// Caches a fresh account state in the core and the profile.
    func cache(account: JSONValue) async throws {
        try await core.setAccount(try account.jsonText())
        profile.account = account
        try environment.vault.writeProfile(profile)
    }

    /// Stores the new account state and locks: the next unlock switches vault keys (design §4.7).
    private func beginKeysetChange(_ pending: JSONValue) async throws {
        profile.pendingAccount = pending
        try environment.vault.writeProfile(profile)
        await core.suspendPersistence()
        await core.lock()
        await session.drop()
    }

    // MARK: Secret Key given by the user

    /// After the Secret Key was rotated on another device, the user types the new one from the new
    /// Emergency Kit. Stored only; the next unlock proves it.
    public func enterNewSecretKey(_ text: SecretBytes) throws {
        try storeSecretKey(text)
        profile.needsSecretKey = false
        try environment.vault.writeProfile(profile)
    }

    func storeSecretKey(_ text: SecretBytes) throws {
        let bytes: Data
        do {
            bytes = try text.withData { try parseSecretKey(text: $0) }
        } catch let error as CoreError {
            throw UrkeyError(error)
        }
        var copy = bytes
        defer { copy.resetBytes(in: 0..<copy.count) }
        try environment.secrets.write(.accountSecretKey(accountId: profile.accountId), SecretBytes(bytes))
    }

    // MARK: unknown device (review N-2, sync.md §7.1)

    /// The server no longer knows this device (for example after a restore from an older backup).
    /// Signs in again with the unlocked session's account key, so neither the password nor the
    /// Secret Key is needed, and offers the device's own data back to the server.
    public func reregister() async throws {
        try requireServer()
        guard await core.isUnlocked else { throw UrkeyError.locked }
        guard let identity = try DeviceIdentity.load(deviceId: profile.deviceId, from: environment.secrets) else {
            throw UrkeyError.revoked
        }
        let api = environment.api(origin: profile.apiOrigin)
        do {
            let prelogin = try await api.send("POST", "/v1/auth/prelogin", body: try AccountService.json(["email": profile.email]))
            let challenge = try await api.challenge(accountId: profile.accountId, purpose: "login")
            let device = try identity.infoJSON(
                name: profile.deviceName, platform: environment.platform, clientVersion: environment.clientVersion)
            let prepared = try await core.prepareRelogin(
                preloginJSON: String(decoding: prelogin, as: UTF8.self), challengeId: challenge.challengeId,
                nonce: challenge.nonce, deviceJSON: device, origin: profile.apiOrigin)
            let signature = try DeviceSigner(store: environment.secrets, deviceId: profile.deviceId).sign(prepared.message)
            guard case .object(var request) = prepared.request else { throw UrkeyError.invalid("unexpected core output") }
            request["sig_device"] = .string(B64URL.encode(signature))
            let answer = try await api.send("POST", "/v1/auth/login", body: try JSONEncoder().encode(JSONValue.object(request)))
            await session.adopt(try api.decode(SessionResponse.self, from: answer))
            try await core.acceptServerRollback()
        } catch let error as APIError {
            throw UrkeyError(error)
        }
    }

    // MARK: export and restore (ADR 0017)

    /// Encrypted export of this device's items: the account's own ciphertext (R-SSH, P7).
    public func exportVault() async throws -> String {
        let now = environment.now()
        let seq = try await core.cursor()
        let file = try await core.exportVault(now: now)
        lastExport = (Int64(now.timeIntervalSince1970), seq)
        return file
    }

    /// Adds the items of an export as new items. The export is opened with the password and Secret
    /// Key it was made with, which may differ from the current ones.
    public func restoreExport(file: String, password: SecretBytes, secretKeyText: SecretBytes) async throws -> Int {
        try await core.restoreExport(file: file, password: password, secretKeyText: secretKeyText, now: environment.now())
    }
}
