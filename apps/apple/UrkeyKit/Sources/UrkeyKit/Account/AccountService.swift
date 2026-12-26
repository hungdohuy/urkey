import Foundation

/// The flows that start without a signed-in account on this device: create, sign in, recover
/// (design §4.1, §4.2, §4.11). Each returns a `VaultSession`.
///
/// Ordering rules shared by all three:
/// - The device identity (key seed in the secret store) is created first and deleted again if the
///   flow fails before the server accepted anything, so a failed attempt leaves nothing behind.
/// - After the server accepted, the Secret Key and the profile are stored before anything that can
///   fail on the network, so a lost connection cannot lose the Secret Key.
/// How a server creates accounts (ADR 0027 §4). `setupCode`: no sign-up; the server's administrator
/// issues one-time setup codes. `open`: anyone may create an account (local development only).
public enum AccountCreation: Sendable, Equatable {
    case setupCode, open
}

public actor AccountService {
    private let environment: UrkeyEnvironment

    public init(environment: UrkeyEnvironment) {
        self.environment = environment
    }

    /// Each flow below starts an empty device: it writes a new profile, and removes the files again if
    /// it fails. So none may start while a vault is saved here, readable or not: a device-only vault
    /// has no other copy (ADR 0027 §7).
    private func requireNoSavedVault() throws {
        let saved: Profile?
        do { saved = try environment.vault.readProfile() } catch { throw UrkeyError.vaultExists }
        guard saved == nil else { throw UrkeyError.vaultExists }
    }

    // MARK: create on this device only (ADR 0027 §7)

    /// Creates a vault that lives on this device only: no email, no server, nothing sent. The kit is
    /// shown once, as for an account.
    public func createDeviceOnlyVault(
        password: SecretBytes, deviceName: String
    ) async throws -> (session: VaultSession, kit: EmergencyKit) {
        try requireNoSavedVault()
        let identity = try DeviceIdentity.create(in: environment.secrets)
        var accountId: String?
        do {
            let core = CoreActor(deviceId: identity.deviceId, store: environment.vault)
            let device = try identity.infoJSON(
                name: deviceName, platform: environment.platform, clientVersion: environment.clientVersion)
            let made = try await core.createLocalVault(password: password, deviceJSON: device, fastKDF: environment.fastKDF)
            accountId = made.accountId
            try environment.secrets.write(.accountSecretKey(accountId: made.accountId), made.secretKey)
            try await core.saveSyncState()
            // The profile comes last: once it exists, the vault is complete.
            let profile = Profile(
                accountId: made.accountId, email: "", deviceId: identity.deviceId, deviceName: deviceName, apiOrigin: "",
                account: made.keys.account, kitConfirmed: false, storage: .device, recoveryEnv: made.keys.recoveryEnv)
            try environment.vault.writeProfile(profile)
            let session = VaultSession(
                profile: profile, environment: environment, core: core,
                session: VaultSession.makeManager(profile: profile, environment: environment))
            return (session, made.kit)
        } catch {
            if let accountId { try? environment.secrets.delete(.accountSecretKey(accountId: accountId)) }
            try? identity.delete(from: environment.secrets)
            try? environment.vault.deleteAll()
            throw error
        }
    }

    // MARK: create (R-ACC-1/2)

    /// Creates an account on `origin` (default: the environment's) and signs in on this device.
    /// The returned kit is shown once; until `confirmKit()` the profile says it was not confirmed.
    public func createAccount(
        email: String, password: SecretBytes, deviceName: String, origin: String? = nil, setupCode: SecretBytes? = nil
    ) async throws -> (session: VaultSession, kit: EmergencyKit) {
        try requireNoSavedVault()
        let origin = origin ?? environment.apiOrigin
        let api = environment.api(origin: origin)
        let email = Self.normalized(email)
        let identity = try DeviceIdentity.create(in: environment.secrets)
        do {
            let core = CoreActor(deviceId: identity.deviceId, store: environment.vault)
            let device = try identity.infoJSON(
                name: deviceName, platform: environment.platform, clientVersion: environment.clientVersion)
            let material = try await core.createAccount(
                email: email, password: password, deviceJSON: device, fastKDF: environment.fastKDF)
            let signature = try DeviceSigner(store: environment.secrets, deviceId: identity.deviceId)
                .sign(material.message)
            let body = try Self.adding(signature: signature, to: material.requestJSON, setupCode: setupCode)
            let accepted: SessionResponse = try await Self.post(api, "/v1/accounts", body)

            // The account exists on the server now. Keep the Secret Key before anything else.
            let accountId = material.accountId
            try environment.secrets.write(.accountSecretKey(accountId: accountId), material.secretKey)
            var profile = Profile(
                accountId: accountId, email: email, deviceId: identity.deviceId, deviceName: deviceName,
                apiOrigin: origin, kitConfirmed: false)
            try environment.vault.writeProfile(profile)
            try await core.load(account: nil, sync: "")
            try await core.saveSyncState()

            let session = Self.makeSession(
                environment: environment, profile: profile, identity: identity, origin: origin)
            await session.adopt(accepted)
            // Best effort: offline now means the first unlock fetches it.
            if let account = try? await VaultSession.fetchAccount(session) {
                try await core.setAccount(try account.jsonText())
                profile.account = account
                try environment.vault.writeProfile(profile)
            }
            let vault = VaultSession(profile: profile, environment: environment, core: core, session: session)
            return (vault, material.kit)
        } catch {
            if !(await Self.serverAccepted(email: email, environment: environment)) {
                try? identity.delete(from: environment.secrets)
                try? environment.vault.deleteAll()
            }
            throw Self.mapped(error)
        }
    }

    // MARK: sign in (crypto §7.4)

    /// Signs in on a new device with the three secrets of the Emergency Kit: email, master
    /// password, Secret Key. One error, `signInFailed`, for every refusal.
    public func signIn(
        email: String, password: SecretBytes, secretKeyText: SecretBytes, deviceName: String,
        origin: String? = nil
    ) async throws -> VaultSession {
        try requireNoSavedVault()
        let origin = origin ?? environment.apiOrigin
        let api = environment.api(origin: origin)
        let email = Self.normalized(email)
        let identity = try DeviceIdentity.create(in: environment.secrets)
        do {
            let prelogin = try await api.send("POST", "/v1/auth/prelogin", body: try Self.json(["email": email]))
            guard let accountId = (try? JSONDecoder().decode(JSONValue.self, from: prelogin))?["account_id"]?.stringValue
            else { throw UrkeyError.invalid("unexpected prelogin response") }
            let challenge = try await api.challenge(accountId: accountId, purpose: "login")

            let core = CoreActor(deviceId: identity.deviceId, store: environment.vault)
            let device = try identity.infoJSON(
                name: deviceName, platform: environment.platform, clientVersion: environment.clientVersion)
            let material = try await core.prepareLogin(
                preloginJSON: String(decoding: prelogin, as: UTF8.self), password: password,
                secretKeyText: secretKeyText, challengeId: challenge.challengeId, nonce: challenge.nonce,
                deviceJSON: device, origin: origin)
            let signature = try DeviceSigner(store: environment.secrets, deviceId: identity.deviceId)
                .sign(material.message)
            let body = try Self.adding(signature: signature, to: material.requestJSON)
            let session: SessionResponse
            do {
                session = try await Self.post(api, "/v1/auth/login", body)
            } catch let error as APIError where error.status == 401 && error.code != "device_revoked" {
                // Unknown email, wrong password and wrong Secret Key look the same (crypto §10).
                throw UrkeyError.signInFailed
            }

            var profile = Profile(
                accountId: accountId, email: email, deviceId: identity.deviceId, deviceName: deviceName,
                apiOrigin: origin, kitConfirmed: true)
            let manager = Self.makeSession(environment: environment, profile: profile, identity: identity, origin: origin)
            await manager.adopt(session)
            let account = try await VaultSession.fetchAccount(manager)
            try await core.load(account: try account.jsonText(), sync: "")
            // Proves the envelope opens before we report success (Argon2id runs again, like the web).
            try await core.unlock(password: password, secretKey: material.secretKey)

            try environment.secrets.write(.accountSecretKey(accountId: accountId), material.secretKey)
            profile.account = account
            try environment.vault.writeProfile(profile)
            try await core.saveSyncState()
            return VaultSession(profile: profile, environment: environment, core: core, session: manager)
        } catch {
            // If the server already accepted this device, it now lists one this Mac no longer has;
            // the user can remove it in Devices. Either way nothing may stay behind here.
            try? identity.delete(from: environment.secrets)
            try? environment.vault.deleteAll()
            throw Self.mapped(error)
        }
    }

    // MARK: recovery (R-REC-1/2, crypto §7.7)

    /// Step 1 of recovery: proves the Recovery Key to the server and opens the recovery envelope.
    /// Nothing changes on the server's other devices until `RecoveryAttempt.finish`.
    public func beginRecovery(
        email: String, recoveryKeyText: SecretBytes, deviceName: String, origin: String? = nil
    ) async throws -> RecoveryAttempt {
        try requireNoSavedVault()
        let origin = origin ?? environment.apiOrigin
        let api = environment.api(origin: origin)
        let email = Self.normalized(email)
        let identity = try DeviceIdentity.create(in: environment.secrets)
        do {
            let prelogin = try await api.send("POST", "/v1/auth/prelogin", body: try Self.json(["email": email]))
            guard let accountId = (try? JSONDecoder().decode(JSONValue.self, from: prelogin))?["account_id"]?.stringValue
            else { throw UrkeyError.invalid("unexpected prelogin response") }
            let challenge = try await api.challenge(accountId: accountId, purpose: "recovery")

            let core = CoreActor(deviceId: identity.deviceId, store: environment.vault)
            let device = try identity.infoJSON(
                name: deviceName, platform: environment.platform, clientVersion: environment.clientVersion)
            let prepared = try await core.prepareRecoveryLogin(
                accountId: accountId, challengeId: challenge.challengeId, nonce: challenge.nonce,
                recoveryKeyText: recoveryKeyText, deviceJSON: device, origin: origin)
            let signature = try DeviceSigner(store: environment.secrets, deviceId: identity.deviceId)
                .sign(prepared.message)
            guard case .object(var request) = prepared.request else { throw UrkeyError.invalid("unexpected core output") }
            request["sig_device"] = .string(B64URL.encode(signature))
            let response = try await api.send("POST", "/v1/auth/recovery", body: try JSONEncoder().encode(JSONValue.object(request)))
            struct Answer: Decodable {
                var session: SessionResponse
                var recoveryEnv: String
                var vmkId: String
            }
            let answer = try api.decode(Answer.self, from: response)
            try await core.openRecovery(
                accountId: accountId, vmkId: answer.vmkId, recoveryEnv: answer.recoveryEnv,
                recoveryKeyText: recoveryKeyText)
            return RecoveryAttempt(
                environment: environment, origin: origin, email: email, accountId: accountId,
                deviceName: deviceName, identity: identity, core: core, recoveryToken: answer.session.sessionToken)
        } catch {
            try? identity.delete(from: environment.secrets)
            throw Self.mapped(error)
        }
    }

    // MARK: helpers

    static func normalized(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func makeSession(
        environment: UrkeyEnvironment, profile: Profile, identity: DeviceIdentity, origin: String
    ) -> SessionManager {
        SessionManager(
            api: environment.api(origin: origin), accountId: profile.accountId, deviceId: identity.deviceId,
            signer: DeviceSigner(store: environment.secrets, deviceId: identity.deviceId), now: environment.now)
    }

    /// What `GET /v1/health` says about account creation. Anything unclear (offline, an older
    /// server) counts as `setupCode`: that path also works on an open server.
    public func accountCreation(origin: String? = nil) async -> AccountCreation {
        let api = environment.api(origin: origin ?? environment.apiOrigin)
        guard let data = try? await api.send("GET", "/v1/health"),
            let health = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { return .setupCode }
        return health["account_creation"]?.stringValue == "open" ? .open : .setupCode
    }

    /// Asks an address the user typed whether it is an UrKey server, before an email or a setup code
    /// goes there, and how it creates accounts. Throws `network` or `notAnUrkeyServer`.
    public func checkServer(origin: String) async throws -> AccountCreation {
        let data: Data
        do {
            data = try await environment.api(origin: origin).send("GET", "/v1/health")
        } catch let error as APIError {
            if case .server = UrkeyError(error) { throw UrkeyError.notAnUrkeyServer }
            throw UrkeyError(error)
        }
        guard let health = try? JSONDecoder().decode(JSONValue.self, from: data), health["api"]?.stringValue == "v1"
        else { throw UrkeyError.notAnUrkeyServer }
        return health["account_creation"]?.stringValue == "open" ? .open : .setupCode
    }

    /// The core's request plus `sig_device` (and the setup code, next to the signed request, ADR 0027
    /// §4), as JSON bytes.
    static func adding(signature: Data, to requestJSON: String, setupCode: SecretBytes? = nil) throws -> Data {
        guard case .object(var object)? = try? JSONDecoder().decode(JSONValue.self, from: Data(requestJSON.utf8)) else {
            throw UrkeyError.invalid("unexpected core output")
        }
        object["sig_device"] = .string(B64URL.encode(signature))
        if let setupCode {
            let text = setupCode.withData { String(decoding: $0, as: UTF8.self) }
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { object["setup_code"] = .string(text) }
        }
        return try JSONEncoder().encode(JSONValue.object(object))
    }

    static func json(_ object: [String: String]) throws -> Data { try JSONEncoder().encode(object) }

    static func post<T: Decodable>(_ api: APIClient, _ path: String, _ body: Data) async throws -> T {
        try api.decode(T.self, from: try await api.send("POST", path, body: body))
    }

    /// HTTP failures become the errors the UI shows; everything else passes through.
    static func mapped(_ error: any Error) -> any Error {
        if let api = error as? APIError { return UrkeyError(api) }
        return error
    }

    /// Whether this device's profile already exists (the server accepted the account).
    private static func serverAccepted(email: String, environment: UrkeyEnvironment) async -> Bool {
        ((try? environment.vault.readProfile()) ?? nil) != nil
    }
}

/// A recovery that has proven the Recovery Key and opened the envelope, waiting for the new
/// master password (design §4.11 steps 3 to 6). Finishing signs every other device out.
public actor RecoveryAttempt {
    private let environment: UrkeyEnvironment
    private let origin: String
    private let email: String
    private let accountId: String
    private let deviceName: String
    private let identity: DeviceIdentity
    private let core: CoreActor
    private let recoveryToken: String

    init(
        environment: UrkeyEnvironment, origin: String, email: String, accountId: String, deviceName: String,
        identity: DeviceIdentity, core: CoreActor, recoveryToken: String
    ) {
        self.environment = environment
        self.origin = origin
        self.email = email
        self.accountId = accountId
        self.deviceName = deviceName
        self.identity = identity
        self.core = core
        self.recoveryToken = recoveryToken
    }

    /// Sets the new master password. Returns the signed-in session and the new Emergency Kit
    /// (new Secret Key and Recovery Key, shown once).
    public func finish(newPassword: SecretBytes) async throws -> (session: VaultSession, kit: EmergencyKit) {
        let api = environment.api(origin: origin)
        do {
            let setup = try await core.prepareRecoverySetup(newPassword: newPassword)
            let accepted: SessionResponse = try await {
                let body = try JSONEncoder().encode(setup.payload)
                let data = try await api.send("POST", "/v1/account/recover", body: body, token: recoveryToken)
                return try api.decode(SessionResponse.self, from: data)
            }()

            var profile = Profile(
                accountId: accountId, email: email, deviceId: identity.deviceId, deviceName: deviceName,
                apiOrigin: origin, kitConfirmed: false)
            let session = AccountService.makeSession(
                environment: environment, profile: profile, identity: identity, origin: origin)
            await session.adopt(accepted)
            let account = try await VaultSession.fetchAccount(session)
            // The new Secret Key is stored before anything else can fail.
            if let secretKey = try await core.commitChange(account: try account.jsonText()) {
                try environment.secrets.write(.accountSecretKey(accountId: accountId), secretKey)
            }
            try await core.load(account: nil, sync: "")
            profile.account = account
            try environment.vault.writeProfile(profile)
            try await core.saveSyncState()
            return (VaultSession(profile: profile, environment: environment, core: core, session: session), setup.kit)
        } catch {
            throw AccountService.mapped(error)
        }
    }

    /// Gives up: removes the device identity created for this attempt. The server is unchanged.
    public func cancel() async {
        try? identity.delete(from: environment.secrets)
        try? environment.vault.deleteAll()
    }
}
