import CryptoKit
import Foundation
@testable import UrkeyKit

/// A fake Worker for the account flows. It keeps real envelopes from the create payload, so the
/// client side runs for real: a wrong password fails because the envelope will not open, not
/// because this fake says so. It verifies the device signature of account creation against the
/// message format of the crypto spec, so that interoperability is checked too. Test data only.
final class FakeAccountServer: @unchecked Sendable {
    private struct Account {
        var state: [String: JSONValue]
        var recoveryEnv: String
        var devices: Set<String> = []
        var revoked: Set<String> = []
        var deviceInfo: [String: [String: JSONValue]] = [:]
    }

    private struct Token {
        var accountId: String
        var deviceId: String
        var scope: String
    }

    private let lock = NSLock()
    private var accounts: [String: Account] = [:]      // by account id
    private var tokens: [String: Token] = [:]
    private var pendingRecoveryDevice: [String: String] = [:]   // recovery token -> device id
    private var issued = 0

    // Knobs.
    var rejectLogins = false
    var rateLimitCreation = false
    /// ADR 0027 §4: when set, account creation needs exactly this setup code (and health says so).
    var requiredSetupCode: String?
    private(set) var receivedSetupCodes: [String?] = []
    /// All requests fail as if offline.
    var down = false
    /// The next N sync pulls answer `410 resync_required`.
    var resyncRequired = 0
    /// Step-up requests are applied but the answer is lost (`500`), or refused with a status.
    var loseStepUpAnswers = false
    var refuseStepUp: Int?
    private(set) var createSignatureChecks: [Bool] = []
    private(set) var stepUpChecks: [String: Bool] = [:]   // operation -> signatures verified
    private(set) var logoutCalls = 0
    private(set) var pulls: [String] = []                 // query strings of GET /v1/sync/changes
    private var feed: [(seq: Int, kind: String, deviceId: String)] = []

    /// Adds a security event to the change feed (sync.md §2).
    func appendEvent(kind: String, deviceId: String) {
        feed.append((seq: feed.count + 1, kind: kind, deviceId: deviceId))
    }

    var transport: FakeTransport { FakeTransport { [self] in handle($0) } }

    func handle(_ request: URLRequest) -> FakeTransport.Reply {
        lock.withLock { down ? .failure(.notConnectedToInternet) : route(request) }
    }

    /// A restored server (review N-2): the same accounts, but no device is known any more.
    func copyAccounts(from other: FakeAccountServer, withoutDevices: Bool) {
        let copied = other.lock.withLock { other.accounts }
        lock.withLock {
            accounts = copied
            if withoutDevices {
                for id in accounts.keys {
                    accounts[id]?.devices = []
                    accounts[id]?.revoked = []
                    accounts[id]?.deviceInfo = [:]
                }
            }
        }
    }

    /// Knobs are set from tests; this keeps them in step with the handler's lock.
    func set(_ change: (FakeAccountServer) -> Void) { lock.withLock { change(self) } }

    // MARK: routing (called with the lock held)

    private func route(_ request: URLRequest) -> FakeTransport.Reply {
        let path = request.url?.path ?? ""
        let body = request.httpBody.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
        let bearer = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "")
        switch (request.httpMethod ?? "", path) {
        case ("POST", "/v1/accounts"): return create(body)
        case ("GET", "/v1/health"):
            return ok(#"{"status":"ok","api":"v1","min_client_version":"0.0.0","account_creation":"\#(requiredSetupCode == nil ? "open" : "setup_code")"}"#)
        case ("POST", "/v1/auth/prelogin"): return prelogin(body)
        case ("POST", "/v1/auth/challenge"):
            return ok(#"{"challenge_id":"\#(B64URL.encode(Data([1, 2, 3, 4])))","nonce":"\#(B64URL.encode(Data(repeating: 7, count: 32)))","expires_at":1}"#)
        case ("POST", "/v1/auth/login"): return login(body)
        case ("POST", "/v1/auth/refresh"): return refresh(body)
        case ("POST", "/v1/auth/recovery"): return recovery(body)
        case ("POST", "/v1/account/recover"): return recover(body, bearer: bearer)
        case ("POST", "/v1/auth/logout"):
            logoutCalls += 1
            return .response(status: 204, body: Data())
        case ("GET", "/v1/account"): return account(bearer: bearer)
        case ("GET", "/v1/sync/changes"): return changes(request, bearer: bearer)
        case ("POST", "/v1/account/unlock-keys"): return stepUp(body, bearer: bearer, operation: "change_unlock_keys")
        case ("POST", "/v1/account/recovery-key"): return stepUp(body, bearer: bearer, operation: "replace_recovery_key")
        case ("POST", "/v1/devices/revoke"): return stepUp(body, bearer: bearer, operation: "revoke_device")
        case ("POST", "/v1/devices/rename"): return rename(body, bearer: bearer)
        default: return error(404, "not_found")
        }
    }

    private func create(_ body: JSONValue?) -> FakeTransport.Reply {
        if rateLimitCreation { return error(429, "rate_limited") }
        receivedSetupCodes.append(body?["setup_code"]?.stringValue)
        if let requiredSetupCode, body?["setup_code"]?.stringValue != requiredSetupCode {
            return error(403, "registration_closed")
        }
        guard let payloadText = body?["payload"]?.stringValue, let payloadBytes = B64URL.decode(payloadText),
            let payload = try? JSONDecoder().decode(JSONValue.self, from: payloadBytes),
            let accountId = payload["account_id"]?.stringValue, let email = payload["email"]?.stringValue,
            let device = payload["device"], let deviceId = device["device_id"]?.stringValue,
            let devicePK = device["device_pk"]?.stringValue.flatMap(B64URL.decode),
            let accountIdBytes = B64URL.decode(accountId),
            let signature = body?["sig_device"]?.stringValue.flatMap(B64URL.decode)
        else { return error(400, "invalid_request") }
        if accounts.values.contains(where: { $0.state["email"]?.stringValue == email }) {
            return error(409, "email_taken")
        }
        // Crypto §7.1: LP("urkey/v1/sig/create") ‖ account_id ‖ SHA-256(payload bytes).
        let message = Data(lengthPrefixed: Data("urkey/v1/sig/create".utf8)) + accountIdBytes + Data(SHA256.hash(data: payloadBytes))
        let valid = (try? Curve25519.Signing.PublicKey(rawRepresentation: devicePK))?
            .isValidSignature(signature, for: message) ?? false
        createSignatureChecks.append(valid)
        if !valid { return error(401, "unauthorized") }

        var state: [String: JSONValue] = [:]
        for key in ["account_id", "email", "kdf_salt", "kdf_params", "auth_pk", "rauth_pk", "unlock_env", "vmk_id"] {
            state[key] = payload[key]
        }
        state["keyset_version"] = .number(1)
        state["vault_seq"] = .number(0)
        state["min_client_version"] = .string("0.0.0")
        var account = Account(state: state, recoveryEnv: payload["recovery_env"]?.stringValue ?? "")
        account.devices.insert(deviceId)
        remember(device: device, in: &account)
        accounts[accountId] = account
        return session(accountId: accountId, deviceId: deviceId, scope: "full")
    }

    private func prelogin(_ body: JSONValue?) -> FakeTransport.Reply {
        let email = body?["email"]?.stringValue ?? ""
        if let found = accounts.values.first(where: { $0.state["email"]?.stringValue == email }) {
            let s = found.state
            return ok(#"{"account_id":"\#(s["account_id"]?.stringValue ?? "")","kdf_salt":"\#(s["kdf_salt"]?.stringValue ?? "")","kdf_params":"\#(s["kdf_params"]?.stringValue ?? "")"}"#)
        }
        // Unknown emails get a deterministic fake answer (api.md).
        return ok(#"{"account_id":"\#(B64URL.encode(Data(repeating: 9, count: 16)))","kdf_salt":"\#(B64URL.encode(Data(repeating: 8, count: 16)))","kdf_params":"\#(B64URL.encode(Data([1, 0, 0, 128, 0, 0, 0, 0, 2, 0, 0, 0, 1])))"}"#)
    }

    private func login(_ body: JSONValue?) -> FakeTransport.Reply {
        guard !rejectLogins, let accountId = body?["account_id"]?.stringValue, accounts[accountId] != nil,
            body?["sig_account"] != nil, body?["sig_device"] != nil,
            let deviceId = body?["device"]?["device_id"]?.stringValue
        else { return error(401, "unauthorized") }
        accounts[accountId]?.devices.insert(deviceId)
        if var found = accounts[accountId], let device = body?["device"] {
            remember(device: device, in: &found)
            accounts[accountId] = found
        }
        return session(accountId: accountId, deviceId: deviceId, scope: "full")
    }

    private func remember(device: JSONValue, in account: inout Account) {
        guard let id = device["device_id"]?.stringValue else { return }
        account.deviceInfo[id] = [
            "device_id": .string(id), "name": device["name"] ?? .string(""), "platform": device["platform"] ?? .string(""),
            "client_version": device["client_version"] ?? .string(""), "created_at": .number(1_700_000_000_000),
            "last_seen_at": .number(1_700_000_000_000),
        ]
    }

    private func refresh(_ body: JSONValue?) -> FakeTransport.Reply {
        guard let accountId = body?["account_id"]?.stringValue, let deviceId = body?["device_id"]?.stringValue,
            let account = accounts[accountId]
        else { return error(401, "unauthorized") }
        if account.revoked.contains(deviceId) { return error(401, "device_revoked") }
        if !account.devices.contains(deviceId) { return error(401, "unauthorized") }
        return session(accountId: accountId, deviceId: deviceId, scope: "full")
    }

    private func recovery(_ body: JSONValue?) -> FakeTransport.Reply {
        guard let accountId = body?["account_id"]?.stringValue, let account = accounts[accountId],
            body?["sig_recovery"] != nil, body?["sig_device"] != nil,
            let deviceId = body?["device"]?["device_id"]?.stringValue
        else { return error(401, "unauthorized") }
        issued += 1
        let token = "recovery-\(issued)"
        tokens[token] = Token(accountId: accountId, deviceId: deviceId, scope: "recovery")
        return ok(
            #"{"session":{"session_token":"\#(token)","expires_at":\#(expiry),"scope":"recovery"},"recovery_env":"\#(account.recoveryEnv)","vmk_id":"\#(account.state["vmk_id"]?.stringValue ?? "")"}"#)
    }

    private func recover(_ body: JSONValue?, bearer: String?) -> FakeTransport.Reply {
        guard let bearer, let token = tokens[bearer], token.scope == "recovery", var account = accounts[token.accountId]
        else { return error(401, "unauthorized") }
        for key in ["kdf_salt", "kdf_params", "auth_pk", "unlock_env", "rauth_pk"] {
            account.state[key] = body?[key]
        }
        account.recoveryEnv = body?["recovery_env"]?.stringValue ?? account.recoveryEnv
        if case .number(let version)? = account.state["keyset_version"] {
            account.state["keyset_version"] = .number(version + 1)
        }
        // Recovery signs every other device out (crypto §7.7).
        account.revoked.formUnion(account.devices)
        account.devices = [token.deviceId]
        account.revoked.remove(token.deviceId)
        accounts[token.accountId] = account
        tokens[bearer] = nil
        return session(accountId: token.accountId, deviceId: token.deviceId, scope: "full")
    }

    private func account(bearer: String?) -> FakeTransport.Reply {
        guard let bearer, let token = tokens[bearer], token.scope == "full", let account = accounts[token.accountId]
        else { return error(401, "unauthorized") }
        if account.revoked.contains(token.deviceId) { return error(401, "device_revoked") }
        return ok(accountJSON(account))
    }

    private func accountJSON(_ account: Account) -> String {
        let state = (try? JSONValue.object(account.state).jsonText()) ?? "{}"
        let devices: [JSONValue] = account.deviceInfo.sorted { $0.key < $1.key }.map { id, info in
            var entry = info
            if account.revoked.contains(id) { entry["revoked_at"] = .number(1_700_000_100_000) }
            return .object(entry)
        }
        let list = (try? JSONValue.array(devices).jsonText()) ?? "[]"
        return #"{"account":\#(state),"devices":\#(list)}"#
    }

    // MARK: sync, step-up, devices

    private func changes(_ request: URLRequest, bearer: String?) -> FakeTransport.Reply {
        guard let bearer, let token = tokens[bearer], token.scope == "full", let account = accounts[token.accountId]
        else { return error(401, "unauthorized") }
        if account.revoked.contains(token.deviceId) { return error(401, "device_revoked") }
        pulls.append(request.url?.query ?? "")
        if resyncRequired > 0 {
            resyncRequired -= 1
            return error(410, "resync_required")
        }
        let state = account.state
        var keyset = 1
        if case .number(let n)? = state["keyset_version"] { keyset = Int(n) }
        let vmkId = state["vmk_id"]?.stringValue ?? ""
        let since = Int(request.url?.query?.components(separatedBy: "&").first { $0.hasPrefix("since=") }?.dropFirst(6) ?? "0") ?? 0
        let due = feed.filter { $0.seq > since }
        let changes = due.map {
            #"{"type":"event","seq":\#($0.seq),"event":{"kind":"\#($0.kind)","device_id":"\#($0.deviceId)","created_at":1}}"#
        }.joined(separator: ",")
        let next = due.last?.seq ?? since
        return ok(#"{"vault_seq":0,"keyset_version":\#(keyset),"vmk_id":"\#(vmkId)","changes":[\#(changes)],"next":\#(next),"has_more":false}"#)
    }

    /// Verifies the account signature over the step-up message of crypto §7.8 and applies the change.
    private func stepUp(_ body: JSONValue?, bearer: String?, operation: String) -> FakeTransport.Reply {
        guard let bearer, let token = tokens[bearer], token.scope == "full", var account = accounts[token.accountId],
            !account.revoked.contains(token.deviceId),
            let payloadBytes = body?["payload"]?.stringValue.flatMap(B64URL.decode),
            let payload = try? JSONDecoder().decode(JSONValue.self, from: payloadBytes),
            let signature = body?["sig_account"]?.stringValue.flatMap(B64URL.decode),
            let authPK = account.state["auth_pk"]?.stringValue.flatMap(B64URL.decode),
            let accountId = account.state["account_id"]?.stringValue.flatMap(B64URL.decode)
        else { return error(401, "unauthorized") }
        if let status = refuseStepUp { return error(status, "refused") }

        let message = Data(lengthPrefixed: Data("urkey/v1/sig/stepup".utf8)) + accountId
            + Data(repeating: 7, count: 32) + Data(lengthPrefixed: Data(operation.utf8)) + Data(SHA256.hash(data: payloadBytes))
        var valid = (try? Curve25519.Signing.PublicKey(rawRepresentation: authPK))?
            .isValidSignature(signature, for: message) ?? false
        if operation == "change_unlock_keys" {
            // Proof of possession of the new key (api.md).
            let newPK = payload["auth_pk"]?.stringValue.flatMap(B64URL.decode)
            let proof = body?["sig_new"]?.stringValue.flatMap(B64URL.decode)
            valid = valid && (newPK.flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }
                .map { key in proof.map { key.isValidSignature($0, for: message) } ?? false } ?? false)
        }
        stepUpChecks[operation] = valid
        if !valid { return error(401, "unauthorized") }

        switch operation {
        case "change_unlock_keys":
            for key in ["kdf_salt", "kdf_params", "auth_pk", "unlock_env"] { account.state[key] = payload[key] }
            bumpKeyset(&account)
        case "replace_recovery_key":
            account.state["rauth_pk"] = payload["rauth_pk"]
            account.recoveryEnv = payload["recovery_env"]?.stringValue ?? account.recoveryEnv
            bumpKeyset(&account)
        case "revoke_device":
            if let id = payload["device_id"]?.stringValue { account.revoked.insert(id) }
        default: return error(400, "invalid_request")
        }
        accounts[token.accountId] = account
        if loseStepUpAnswers { return error(500, "internal_error") }
        return ok(accountJSON(account))
    }

    private func bumpKeyset(_ account: inout Account) {
        if case .number(let version)? = account.state["keyset_version"] {
            account.state["keyset_version"] = .number(version + 1)
        }
    }

    private func rename(_ body: JSONValue?, bearer: String?) -> FakeTransport.Reply {
        guard let bearer, let token = tokens[bearer], var account = accounts[token.accountId],
            let id = body?["device_id"]?.stringValue, account.deviceInfo[id] != nil
        else { return error(404, "not_found") }
        account.deviceInfo[id]?["name"] = body?["name"]
        accounts[token.accountId] = account
        return ok(accountJSON(account))
    }

    // MARK: replies

    private var expiry: Int64 { Int64(Date().timeIntervalSince1970 * 1000) + 3_600_000 }

    private func session(accountId: String, deviceId: String, scope: String) -> FakeTransport.Reply {
        issued += 1
        let token = "token-\(issued)"
        tokens[token] = Token(accountId: accountId, deviceId: deviceId, scope: scope)
        return ok(#"{"session_token":"\#(token)","expires_at":\#(expiry),"scope":"\#(scope)"}"#)
    }

    private func ok(_ json: String) -> FakeTransport.Reply { .response(status: 200, body: Data(json.utf8)) }

    private func error(_ status: Int, _ code: String) -> FakeTransport.Reply {
        .response(status: status, body: Data(#"{"error":"\#(code)"}"#.utf8))
    }
}
