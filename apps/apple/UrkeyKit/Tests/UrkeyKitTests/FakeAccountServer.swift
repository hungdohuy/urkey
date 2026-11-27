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
    private(set) var createSignatureChecks: [Bool] = []
    private(set) var logoutCalls = 0

    var transport: FakeTransport { FakeTransport { [self] in handle($0) } }

    func handle(_ request: URLRequest) -> FakeTransport.Reply {
        lock.withLock { route(request) }
    }

    // MARK: routing (called with the lock held)

    private func route(_ request: URLRequest) -> FakeTransport.Reply {
        let path = request.url?.path ?? ""
        let body = request.httpBody.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
        let bearer = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "")
        switch (request.httpMethod ?? "", path) {
        case ("POST", "/v1/accounts"): return create(body)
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
        default: return error(404, "not_found")
        }
    }

    private func create(_ body: JSONValue?) -> FakeTransport.Reply {
        if rateLimitCreation { return error(429, "rate_limited") }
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
        return session(accountId: accountId, deviceId: deviceId, scope: "full")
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
        let state = (try? JSONValue.object(account.state).jsonText()) ?? "{}"
        return ok(#"{"account":\#(state),"devices":[]}"#)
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
