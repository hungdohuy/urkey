import Dispatch
import Foundation
import UrkeyCore

public typealias AccountStateJSON = String

/// Owns the single Rust `Core` (ADR 0020, design §1.2). It runs on its own serial queue, so the
/// slow password hashing stays off the main thread and off the shared thread pool, and exactly one
/// thread ever touches the Rust object.
///
/// Rules:
/// 1. Methods never `await`: each call (Core call, JSON decode, file write) is atomic with respect
///    to every other call, so actor re-entrancy cannot interleave half a step.
/// 2. Orchestrators that `await` the network between calls compare `lockEpoch` afterwards and stop
///    if the vault was locked meanwhile.
/// 3. Mutations save the sync state before returning, unless persistence is suspended.
public actor CoreActor {
    private let queue = DispatchSerialQueue(label: "dev.urkey.core", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let core: Core
    private let store: any VaultStore
    private var persistSuspended = false
    /// Bumped by `lock()`. Orchestrators compare it after every `await`.
    public private(set) var lockEpoch: UInt64 = 0

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    /// `deviceId` is this device's base64url id.
    public init(deviceId: String, store: any VaultStore) {
        self.core = Core(deviceId: deviceId)
        self.store = store
    }

    /// For tests that prepare the core first (for example by creating an account).
    init(core: Core, store: any VaultStore) {
        self.core = core
        self.store = store
    }

    // MARK: state

    /// Loads the cached account state and the saved sync state (the store's, or `sync` if given).
    public func load(account: AccountStateJSON?, sync: String? = nil) throws {
        try call {
            if let account { try core.setAccount(accountJson: account) }
            try core.loadSync(json: try sync ?? store.readSync() ?? "")
        }
    }

    public func setAccount(_ account: AccountStateJSON) throws {
        try call { try core.setAccount(accountJson: account) }
    }

    public var isUnlocked: Bool { core.isUnlocked() }

    /// Hands the unlocked vault's SSH agent keys to `host` (they stay in Rust) and ties them to this
    /// core: locking it empties the agent. Returns how many keys were loaded (ADR 0023).
    func loadAgentKeys(into host: AgentHost) throws -> Int {
        Int(try call { try host.loadKeys(core: core) })
    }

    /// Saves the sync state (unless saving is suspended), then wipes every key from memory
    /// (R-ACC-5). Suspension survives a lock on purpose: while a keyset change waits for the user
    /// to unlock again, nothing may overwrite the saved state (sync.md §8.4); `resumePersistence()`
    /// ends it.
    public func lock() {
        if !persistSuspended { try? persist() }
        core.lock()
        lockEpoch &+= 1
    }

    public func unlock(password: SecretBytes, secretKey: SecretBytes) throws {
        try call {
            try password.withData { pw in
                try secretKey.withData { key in
                    try core.unlock(password: pw, secretKey: key)
                }
            }
        }
    }

    public func unlockWithRotation(
        password: SecretBytes, secretKey: SecretBytes,
        old: AccountStateJSON, new: AccountStateJSON
    ) throws {
        try call {
            try password.withData { pw in
                try secretKey.withData { key in
                    try core.unlockWithRotation(
                        password: pw, secretKey: key, oldAccountJson: old, newAccountJson: new)
                }
            }
        }
    }

    // MARK: biometric unlock (crypto §8.4, biometric-unlock.md §2)

    /// True for a password session; false when locked or unlocked by biometrics (vault only).
    public var hasPasswordSession: Bool { core.hasPasswordSession() }

    /// Seals the vault key under a **new** biometric unlock key (design C-1). Only right after a
    /// password unlock: a vault-only or locked core throws `passwordRequired` or `locked`. The key
    /// in the result is the only copy; store it in the biometry-gated item and drop the result.
    public func sealBiometric(now: Date, bootTime: UInt64) throws -> BiometricSealResult {
        var seal = try call {
            try core.sealBiometric(nowUnix: Self.seconds(now), bootTimeUnix: bootTime)
        }
        defer { seal.unlockKey.resetBytes(in: 0..<seal.unlockKey.count) }
        return BiometricSealResult(
            wrap: seal.wrap, notAfter: Self.seconds(now) + BiometricPolicy.retentionSeconds,
            bootTime: bootTime, unlockKey: SecretBytes(seal.unlockKey))
    }

    /// Unlocks into a vault-only session. Every failure of the key, the wrap or its time and boot
    /// checks is `couldNotUnlock`, so nothing says which check failed (crypto §10).
    public func unlockBiometric(key: SecretBytes, wrap: Data, now: Date, bootTime: UInt64) throws {
        try call {
            try key.withData { buk in
                try core.unlockBiometric(
                    unlockKey: buk, wrap: wrap, nowUnix: Self.seconds(now), bootTimeUnix: bootTime)
            }
        }
    }

    private static func seconds(_ date: Date) -> UInt64 { UInt64(max(date.timeIntervalSince1970, 0)) }

    /// Stops saving the sync state while a keyset change waits for the user to unlock again.
    public func suspendPersistence() { persistSuspended = true }

    // MARK: items (mutations save before returning)

    public func listItems() throws -> [ItemSummary] {
        try decode([ItemSummary].self, try call { try core.listItems() })
    }

    public func search(_ query: String) throws -> [String] {
        try decode([String].self, try call { try core.search(query: query) })
    }

    public func item(_ id: String) throws -> ItemDetail {
        try decode(ItemDetail.self, try call { try core.getItem(id: id) })
    }

    public func itemForEdit(_ id: String) throws -> EditableItem {
        try decode(EditableItem.self, try call { try core.getItemForEdit(id: id) })
    }

    /// Releases one concealed value. The caller must not keep it in a view model (design §1.3).
    public func reveal(_ id: String, _ field: ConcealedField) throws -> String {
        try call { try core.revealField(id: id, field: field.coreName) }
    }

    /// Creates (`id == nil`) or updates an item. Returns the item id.
    public func save(id: String?, item: EditableItem, now: Date) throws -> String {
        let body = try encode(item)
        let saved = try call {
            try core.saveItem(id: id ?? "", itemJson: body, now: now.ISO8601Format())
        }
        try persistAfterMutation()
        return saved
    }

    public func delete(_ id: String) throws {
        try call { try core.deleteItem(id: id) }
        try persistAfterMutation()
    }

    public func listVaults() throws -> [ItemVault] {
        try decode([ItemVault].self, try call { try core.listVaults() })
    }

    public func saveVault(id: String?, name: String, now: Date) throws -> String {
        let saved = try call { try core.saveVault(id: id ?? "", name: name, now: now.ISO8601Format()) }
        try persistAfterMutation()
        return saved
    }

    public func deleteVault(_ id: String) throws {
        try call { try core.deleteVault(id: id) }
        try persistAfterMutation()
    }

    public func move(_ id: String, toVault vault: String?, now: Date) throws {
        try call { try core.moveItem(id: id, vaultId: vault ?? "", now: now.ISO8601Format()) }
        try persistAfterMutation()
    }

    public func totp(_ id: String, at date: Date) throws -> TotpCode {
        let seconds = UInt64(max(date.timeIntervalSince1970, 0))
        return try decode(TotpCode.self, try call { try core.totp(id: id, unixSeconds: seconds) })
    }

    // MARK: AutoFill (ios-app.md §6, ADR 0022)

    /// Ranked logins for the requested sites (exact host first, then same registrable domain).
    /// Never holds a concealed value; `reveal` releases one.
    public func autofillCandidates(_ servicesJson: String) throws -> [AutofillCandidate] {
        try decode([AutofillCandidate].self, try call { try core.autofillCandidates(servicesJson: servicesJson) })
    }

    /// Service and username of each login that qualifies for Quick fill; nothing else.
    public func credentialIdentities() throws -> [CredentialIdentity] {
        try decode([CredentialIdentity].self, try call { try core.credentialIdentities() })
    }

    // MARK: sync

    public func status() throws -> SyncCounts {
        try decode(SyncCounts.self, try call { try core.status() })
    }

    public func conflicts() throws -> [ConflictSummary] {
        try decode([ConflictSummary].self, try call { try core.conflicts() })
    }

    public func events() throws -> [SecurityEvent] {
        try decode([SecurityEvent].self, try call { try core.events() })
    }

    public func cursor() throws -> UInt64 {
        try call { try core.cursor() }
    }

    /// Applies one page of `GET /v1/sync/changes`.
    public func applyChanges(_ page: Data) throws -> PullResult {
        let text = String(decoding: page, as: UTF8.self)
        let out = try call { try core.applyChanges(jsonText: text) }
        try persistAfterMutation()
        struct Outcome: Decodable { var outcome: String }
        if try decode(Outcome.self, out).outcome == "keyset_changed" { return .keysetChanged }
        return .applied(try decode(PullReport.self, out))
    }

    /// The next push request, or `nil` if there is nothing to send.
    public func preparePush() throws -> Data? {
        let request = try call { try core.preparePush() }
        try persistAfterMutation()
        return request.isEmpty ? nil : Data(request.utf8)
    }

    public func applyPush(request: Data, response: Data) throws -> PushReport {
        let out = try call {
            try core.applyPush(
                requestJson: String(decoding: request, as: UTF8.self),
                responseJson: String(decoding: response, as: UTF8.self))
        }
        try persistAfterMutation()
        return try decode(PushReport.self, out)
    }

    public func beginResync() throws {
        try call { try core.beginResync() }
        try persistAfterMutation()
    }

    public func finishRotation() throws {
        try call { try core.finishRotation() }
        try persistAfterMutation()
    }

    public func acceptServerRollback() throws {
        try call { try core.acceptServerRollback() }
        try persistAfterMutation()
    }

    // MARK: account flows (design §4.1, §4.2, §4.11)

    /// Creates an account (crypto §7.1). The core is unlocked afterwards. The caller adds
    /// `sig_device` to `requestJSON` by signing `message` with the device key.
    public func createAccount(
        email: String, password: SecretBytes, deviceJSON: String, fastKDF: Bool
    ) throws -> NewAccountMaterial {
        var created = try call {
            try password.withData { pw in
                try core.createAccount(email: email, password: pw, deviceJson: deviceJSON, fastKdf: fastKDF)
            }
        }
        defer { created.secretKey.resetBytes(in: 0..<created.secretKey.count) }
        return NewAccountMaterial(
            requestJSON: created.requestJson, message: created.message, accountId: created.accountId,
            secretKey: SecretBytes(created.secretKey),
            kit: EmergencyKit(secretKeyText: created.secretKeyText, recoveryKeyText: created.recoveryKeyText))
    }

    /// Prepares a login on this device (crypto §7.4). Does not unlock; `unlock` does, once the
    /// account state is loaded.
    public func prepareLogin(
        preloginJSON: String, password: SecretBytes, secretKeyText: SecretBytes, challengeId: String,
        nonce: String, deviceJSON: String, origin: String
    ) throws -> LoginMaterial {
        var prepared = try call {
            try password.withData { pw in
                try secretKeyText.withData { text in
                    try core.prepareLogin(
                        preloginJson: preloginJSON, password: pw, secretKeyText: text, challengeId: challengeId,
                        nonce: nonce, deviceJson: deviceJSON, origin: origin)
                }
            }
        }
        defer { prepared.secretKey.resetBytes(in: 0..<prepared.secretKey.count) }
        return LoginMaterial(
            requestJSON: prepared.requestJson, message: prepared.message, secretKey: SecretBytes(prepared.secretKey))
    }

    public func prepareRecoveryLogin(
        accountId: String, challengeId: String, nonce: String, recoveryKeyText: SecretBytes,
        deviceJSON: String, origin: String
    ) throws -> RecoveryLoginMaterial {
        let out = try call {
            try recoveryKeyText.withData { text in
                try core.prepareRecoveryLogin(
                    accountId: accountId, challengeId: challengeId, nonce: nonce, recoveryKeyText: text,
                    deviceJson: deviceJSON, origin: origin)
            }
        }
        struct Prepared: Decodable {
            var request: JSONValue
            var message: String
        }
        let prepared = try decode(Prepared.self, out)
        guard let message = B64URL.decode(prepared.message) else { throw UrkeyError.invalid("unexpected core output") }
        return RecoveryLoginMaterial(request: prepared.request, message: message)
    }

    /// Opens the recovery envelope with the Recovery Key (crypto §7.7).
    public func openRecovery(
        accountId: String, vmkId: String, recoveryEnv: String, recoveryKeyText: SecretBytes
    ) throws {
        try call {
            try recoveryKeyText.withData { text in
                try core.openRecovery(
                    accountId: accountId, vmkId: vmkId, recoveryEnv: recoveryEnv, recoveryKeyText: text)
            }
        }
    }

    /// New credentials after recovery (R-REC-2): the payload to post and the new Emergency Kit.
    public func prepareRecoverySetup(newPassword: SecretBytes) throws -> RecoverySetupMaterial {
        let out = try call { try newPassword.withData { try core.prepareRecoverySetup(newPassword: $0) } }
        struct Setup: Decodable {
            var payload: JSONValue
            var secretKeyText: String
            var recoveryKeyText: String
        }
        let setup = try decode(Setup.self, out)
        return RecoverySetupMaterial(
            payload: setup.payload,
            kit: EmergencyKit(secretKeyText: setup.secretKeyText, recoveryKeyText: setup.recoveryKeyText))
    }

    /// Call after the server accepted a prepared change, with the new account state. Returns the
    /// new Secret Key when the change created one (recovery), otherwise `nil`.
    public func commitChange(account: AccountStateJSON) throws -> SecretBytes? {
        var bytes = try call { try core.commitChange(accountJson: account) }
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        return bytes.isEmpty ? nil : SecretBytes(bytes)
    }

    // MARK: this device only (ADR 0027 §7)

    /// Marks the vault as device-only and sets its recovery envelope (base64url).
    func setLocal(recoveryEnv: String) throws {
        try call { try core.setLocal(recoveryEnv: recoveryEnv) }
    }

    /// Creates a device-only vault. The core is unlocked afterwards.
    func createLocalVault(password: SecretBytes, deviceJSON: String, fastKDF: Bool) throws -> NewLocalVault {
        var created = try call {
            try password.withData { try core.createLocalVault(password: $0, deviceJson: deviceJSON, fastKdf: fastKDF) }
        }
        defer { created.secretKey.resetBytes(in: 0..<created.secretKey.count) }
        return NewLocalVault(
            keys: try LocalKeys(created.state), accountId: created.accountId, secretKey: SecretBytes(created.secretKey),
            kit: EmergencyKit(secretKeyText: created.secretKeyText, recoveryKeyText: created.recoveryKeyText))
    }

    /// Opens the vault's own recovery envelope. Next: `prepareRecoverySetup`.
    func openLocalRecovery(_ recoveryKeyText: SecretBytes) throws {
        try call { try recoveryKeyText.withData { try core.openLocalRecovery(recoveryKeyText: $0) } }
    }

    /// What the prepared key change leads to. Changes nothing: store it, then `commitChange`.
    func localChange() throws -> LocalVaultState { try call { try core.localChange() } }

    /// Encrypted export of this device's items (ADR 0017). Needs the vault unlocked.
    public func exportVault(now: Date) throws -> String {
        try call { try core.exportVault(nowMs: Int64(now.timeIntervalSince1970 * 1000)) }
    }

    // MARK: step-up key changes (design §4.5, §4.9)

    /// The signed step-up request for `operation` (crypto §7.8). A pending unlock-key change adds
    /// the new key's proof signature.
    public func stepupRequest(operation: String, payload: String, challengeId: String, nonce: String) throws -> Data {
        Data(
            try call {
                try core.stepupRequest(
                    operation: operation, payloadJson: payload, challengeId: challengeId, nonce: nonce)
            }.utf8)
    }

    /// Prepares a master password change (R-ACC-6). Returns the payload JSON.
    public func preparePasswordChange(newPassword: SecretBytes) throws -> String {
        try call { try newPassword.withData { try core.preparePasswordChange(newPassword: $0) } }
    }

    /// Prepares a Secret Key rotation (R-ACC-7): the payload and the new Secret Key's text.
    public func prepareSecretKeyRotation(password: SecretBytes) throws -> (payload: String, secretKeyText: String) {
        let out = try call { try password.withData { try core.prepareSecretKeyRotation(password: $0) } }
        struct Rotation: Decodable {
            var payload: JSONValue
            var secretKeyText: String
        }
        let r = try decode(Rotation.self, out)
        return (try r.payload.jsonText(), r.secretKeyText)
    }

    /// Prepares a Recovery Key replacement (R-REC-3): the payload and the new Recovery Key's text.
    public func prepareRecoveryKey() throws -> (payload: String, recoveryKeyText: String) {
        let out = try call { try core.prepareRecoveryKey() }
        struct Replacement: Decodable {
            var payload: JSONValue
            var recoveryKeyText: String
        }
        let r = try decode(Replacement.self, out)
        return (try r.payload.jsonText(), r.recoveryKeyText)
    }

    /// Prepares a vault-key rotation (R-DEV-3) over every item this device has. Sync first.
    public func prepareRekey(password: SecretBytes, expectedVaultSeq: UInt64) throws -> (payload: String, recoveryKeyText: String) {
        let out = try call {
            try password.withData { try core.prepareRekey(password: $0, expectedVaultSeq: expectedVaultSeq) }
        }
        struct Rekey: Decodable {
            var payload: JSONValue
            var recoveryKeyText: String
        }
        let r = try decode(Rekey.self, out)
        return (try r.payload.jsonText(), r.recoveryKeyText)
    }

    /// Drops a prepared change the server did not accept.
    public func discardChange() throws { try call { try core.discardChange() } }

    // MARK: more account and item operations

    /// Login request for a device the server no longer knows (review N-2, sync.md §7.1), signed with
    /// the unlocked session's account key. The caller adds `sig_device` by signing `message`.
    public func prepareRelogin(
        preloginJSON: String, challengeId: String, nonce: String, deviceJSON: String, origin: String
    ) throws -> RecoveryLoginMaterial {
        let out = try call {
            try core.prepareRelogin(
                preloginJson: preloginJSON, challengeId: challengeId, nonce: nonce, deviceJson: deviceJSON,
                origin: origin)
        }
        struct Prepared: Decodable {
            var request: JSONValue
            var message: String
        }
        let prepared = try decode(Prepared.self, out)
        guard let message = B64URL.decode(prepared.message) else { throw UrkeyError.invalid("unexpected core output") }
        return RecoveryLoginMaterial(request: prepared.request, message: message)
    }

    /// Opens an encrypted export and adds its items to this vault as new items (ADR 0017).
    public func restoreExport(
        file: String, password: SecretBytes, secretKeyText: SecretBytes, now: Date
    ) throws -> Int {
        let count = try call {
            try password.withData { pw in
                try secretKeyText.withData { text in
                    try core.restoreExport(jsonText: file, password: pw, secretKeyText: text, now: now.ISO8601Format())
                }
            }
        }
        try persistAfterMutation()
        return Int(count)
    }

    /// Both versions of a conflict, concealed values withheld (sync.md §6).
    public func openConflict(_ id: String) throws -> ConflictDetail {
        try decode(ConflictDetail.self, try call { try core.openConflict(id: id) })
    }

    public func resolveConflict(_ id: String, _ choice: ConflictChoice) throws {
        try call { try core.resolveConflict(id: id, choice: choice.rawValue) }
        try persistAfterMutation()
    }

    public func acknowledgeEvent(_ seq: UInt64) throws {
        try call { try core.ackEvent(seq: seq) }
        try persistAfterMutation()
    }

    /// Starts saving the sync state again after a keyset change was finished.
    public func resumePersistence() { persistSuspended = false }

    /// Saves the sync state now (after `load`, so a new account's empty state exists on disk).
    public func saveSyncState() throws { try persist() }

    // MARK: helpers

    private func persistAfterMutation() throws {
        if !persistSuspended { try persist() }
    }

    private func persist() throws {
        try store.writeSync(try call { try core.exportSync() })
    }

    /// Runs a Core call and maps its error code to `UrkeyError`.
    private func call<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let e as CoreError {
            throw UrkeyError(e)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        do {
            return try decoder.decode(type, from: Data(json.utf8))
        } catch {
            throw UrkeyError.invalid("unexpected core output")
        }
    }

    private func encode<T: Encodable>(_ value: T) throws -> String {
        do {
            return String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        } catch {
            throw UrkeyError.invalid("unencodable item")
        }
    }
}

/// A new device-only vault: what to store, and the kit to show once.
struct NewLocalVault: Sendable {
    let keys: LocalKeys
    let accountId: String
    let secretKey: SecretBytes
    let kit: EmergencyKit
}
