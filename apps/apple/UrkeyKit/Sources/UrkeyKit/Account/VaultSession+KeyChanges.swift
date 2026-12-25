import Foundation
import UrkeyCore

/// Whether the server applied a key change.
public enum KeyChangeResult: Sendable, Equatable {
    case applied
    /// The answer was lost and the server could not be reached to ask. Keep both the old and the
    /// new secret; the change may or may not have happened (R-REC-3, design §4.5).
    case unconfirmed
}

/// One device of the account, as `GET /v1/account` lists it (revoked ones included).
public struct DeviceRecord: Codable, Sendable, Equatable, Identifiable {
    public var deviceId: String
    public var name: String
    public var platform: String
    public var clientVersion: String
    public var createdAt: Int64
    public var lastSeenAt: Int64
    public var revokedAt: Int64?

    public var id: String { deviceId }
    public var isRevoked: Bool { revokedAt != nil }
}

extension VaultSession {
    // MARK: step-up (crypto §7.8, design §4.5)

    /// Sends a step-up operation: a fresh `stepup` challenge for the full session, the core signs
    /// it with the account key, the signed request goes to `path`. Returns the new account state.
    func stepUp(path: String, operation: String, payload: String) async throws -> JSONValue {
        try requireServer()
        let challengeBody = try AccountService.json(["account_id": profile.accountId, "purpose": "stepup"])
        let challengeData = try await session.send("POST", "/v1/auth/challenge", body: challengeBody)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let challenge = try? decoder.decode(Challenge.self, from: challengeData) else {
            throw UrkeyError.invalid("unexpected challenge response")
        }
        let request = try await core.stepupRequest(
            operation: operation, payload: payload, challengeId: challenge.challengeId, nonce: challenge.nonce)
        let response = try await session.send("POST", path, body: request)
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: response), let account = value["account"] else {
            throw UrkeyError.invalid("unexpected account response")
        }
        return account
    }

    /// A step-up key change whose outcome must never be lost (R-REC-3: there is never a moment when
    /// neither the old nor the new secret works).
    ///
    /// A 4xx is a definite refusal: nothing changed. A network error or 5xx is ambiguous, because
    /// the server may have applied the change before the answer was lost; the account is then
    /// re-read after 0, 1 and 3 s and `applied` compares it with the payload. `.unconfirmed` only
    /// if the server cannot be reached at all.
    func keyChange(
        path: String, operation: String, payload: String, applied: (JSONValue) -> Bool
    ) async throws -> (result: KeyChangeResult, account: JSONValue?) {
        do {
            return (.applied, try await stepUp(path: path, operation: operation, payload: payload))
        } catch let error as UrkeyError where error.isAmbiguousOutcome {
            var reached = false
            for wait in [0, 1, 3] as [Int] {
                try? await environment.clock.sleep(for: .seconds(wait))
                if let account = try? await VaultSession.fetchAccount(session) {
                    reached = true
                    if applied(account) { return (.applied, account) }
                }
            }
            if reached { throw error }   // the server answered and does not have the change
            return (.unconfirmed, nil)
        }
    }

    // MARK: the four key changes (design §4.9)

    /// Changes the master password (R-ACC-6): only the unlock envelope is re-wrapped, no item.
    public func changePassword(current: SecretBytes, new: SecretBytes) async throws -> KeyChangeResult {
        try await verifyPassword(current)
        let payload = try await core.preparePasswordChange(newPassword: new)
        return try await finishUnlockKeysChange(payload: payload).result
    }

    /// Rotates the Secret Key (R-ACC-7). Returns the new Secret Key's text for the new kit.
    public func rotateSecretKey(password: SecretBytes) async throws -> (result: KeyChangeResult, secretKeyText: String) {
        try await requirePasswordSession(password)
        let prepared = try await core.prepareSecretKeyRotation(password: password)
        let outcome = try await finishUnlockKeysChange(
            payload: prepared.payload, newSecretKeyText: prepared.secretKeyText)
        return (outcome.result, prepared.secretKeyText)
    }

    /// Replaces the Recovery Key (R-REC-3). Returns the new Recovery Key's text for the new kit.
    public func replaceRecoveryKey() async throws -> (result: KeyChangeResult, recoveryKeyText: String) {
        let prepared = try await core.prepareRecoveryKey()
        let wanted = Self.field("rauth_pk", in: prepared.payload)
        let outcome = try await commit(
            path: "/v1/account/recovery-key", operation: "replace_recovery_key", payload: prepared.payload
        ) { $0["rauth_pk"]?.stringValue == wanted }
        if outcome.result == .applied { profile.kitConfirmed = true; try environment.vault.writeProfile(profile) }
        return (outcome.result, prepared.recoveryKeyText)
    }

    /// Rotates the vault key (R-DEV-3): every item is re-encrypted. Syncs first so the server's
    /// sequence number is current, and again afterwards. Returns the new Recovery Key's text.
    public func rotateVaultKey(password: SecretBytes) async throws -> (result: KeyChangeResult, recoveryKeyText: String) {
        try requireServer()   // it cuts off a removed device; a device-only vault has none (ADR 0027 §7)
        try await requirePasswordSession(password)
        guard case .synced = await sync() else { throw UrkeyError.invalid("sync before changing the vault key") }
        guard let seq = Self.number("vault_seq", in: try await Self.fetchAccount(session)) else {
            throw UrkeyError.invalid("unexpected account response")
        }
        let prepared = try await core.prepareRekey(password: password, expectedVaultSeq: seq)
        let wanted = Self.field("vmk_id", in: prepared.payload)
        let outcome = try await commit(path: "/v1/account/rekey", operation: "rekey", payload: prepared.payload) {
            $0["vmk_id"]?.stringValue == wanted
        }
        if outcome.result == .applied { _ = await sync() }   // every record changed key: pull it all
        return (outcome.result, prepared.recoveryKeyText)
    }

    // MARK: helpers

    private func finishUnlockKeysChange(
        payload: String, newSecretKeyText: String? = nil
    ) async throws -> (result: KeyChangeResult, account: JSONValue?) {
        let wanted = Self.field("unlock_env", in: payload)
        return try await commit(
            path: "/v1/account/unlock-keys", operation: "change_unlock_keys", payload: payload,
            newSecretKeyText: newSecretKeyText
        ) {
            $0["unlock_env"]?.stringValue == wanted
        }
    }

    /// Sends a prepared change and, once the server has it, makes it this device's state: the core
    /// commits (a new Secret Key is stored first), then the account state is cached. A refusal
    /// discards the prepared change.
    private func commit(
        path: String, operation: String, payload: String, newSecretKeyText: String? = nil,
        applied: (JSONValue) -> Bool
    ) async throws -> (result: KeyChangeResult, account: JSONValue?) {
        if isDeviceOnly {
            let account = try await commitDeviceOnly(newSecretKeyText: newSecretKeyText)
            await resealAfterKeyChange()
            return (.applied, account)
        }
        let outcome: (result: KeyChangeResult, account: JSONValue?)
        do {
            outcome = try await keyChange(path: path, operation: operation, payload: payload, applied: applied)
        } catch {
            try? await core.discardChange()
            throw error
        }
        guard outcome.result == .applied, let account = outcome.account else { return outcome }
        if let newSecretKey = try await core.commitChange(account: try account.jsonText()) {
            try environment.secrets.write(.accountSecretKey(accountId: profile.accountId), newSecretKey)
        }
        profile.account = account
        try environment.vault.writeProfile(profile)
        // The wrap's context changed (password, Secret Key, vault key): seal again or delete it.
        await resealAfterKeyChange()
        return outcome
    }

    static func field(_ name: String, in payloadJSON: String) -> String? {
        (try? JSONDecoder().decode(JSONValue.self, from: Data(payloadJSON.utf8)))?[name]?.stringValue
    }

    static func number(_ name: String, in account: JSONValue) -> UInt64? {
        if case .number(let n)? = account[name] { return UInt64(n) }
        return nil
    }

    // MARK: devices (R-DEV-1)

    /// All devices of the account, revoked ones included.
    public func devices() async throws -> [DeviceRecord] {
        try requireServer()
        let data = try await session.send("GET", "/v1/account")
        struct Body: Decodable { var devices: [DeviceRecord] }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let body = try? decoder.decode(Body.self, from: data) else {
            throw UrkeyError.invalid("unexpected account response")
        }
        return body.devices
    }

    /// Removes a device from the account (step-up). Its next call is refused. Changing the vault
    /// key afterwards makes later items unreadable to it (threat T-14).
    public func revokeDevice(_ deviceId: String) async throws {
        _ = try await stepUp(
            path: "/v1/devices/revoke", operation: "revoke_device",
            payload: try JSONValue.object(["device_id": .string(deviceId)]).jsonText())
    }

    public func renameDevice(_ deviceId: String, to name: String) async throws {
        try requireServer()
        let body = try AccountService.json(["device_id": deviceId, "name": name])
        _ = try await session.send("POST", "/v1/devices/rename", body: body)
    }
}

extension UrkeyError {
    /// A failure after which the server may or may not have applied the request.
    var isAmbiguousOutcome: Bool {
        switch self {
        case .network: true
        case .server(let status, _): status >= 500
        default: false
        }
    }
}
