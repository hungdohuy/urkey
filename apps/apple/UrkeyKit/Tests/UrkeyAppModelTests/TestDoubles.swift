import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// Plain fakes for the app model's dependencies. No crypto, no network, no real time. Test data only.

func text(_ secret: SecretBytes) -> String { secret.withData { String(decoding: $0, as: UTF8.self) } }

let zeroCounts = SyncCounts(pending: 0, conflicts: 0, quarantined: 0, failed: 0, rollback: false, unreadEvents: 0)

func summary(
    _ id: String, _ title: String, type: String = "login", favorite: Bool = false, tags: [String] = [],
    conflict: Bool = false, updatedAt: String = "2026-11-27T10:00:00Z"
) -> ItemSummary {
    ItemSummary(
        id: id, type: type, title: title, subtitle: "", favorite: favorite, tags: tags, pending: false,
        conflict: conflict, editable: true, hasTotp: false, host: "", updatedAt: updatedAt)
}

/// A locked-down stand-in for the unlocked vault.
final class FakeData: VaultData, @unchecked Sendable {
    private let lock = NSLock()
    private var state = State()

    private struct State {
        var items: [ItemSummary] = []
        var secrets: [String: String] = [:]          // "<id>|<field name>" -> value
        var searchIds: [String] = []
        var conflicts: [ConflictSummary] = []
        var vaults: [ItemVault] = []
        var saved: [(id: String?, item: EditableItem)] = []
        var deleted: [String] = []
        var resolved: [(String, ConflictChoice)] = []
        var totpCode = "123456"
        var identities: [CredentialIdentity] = []
        var itemFields: [String: JSONValue] = [:]
        var editDocuments: [String: JSONValue] = [:]
    }

    var items: [ItemSummary] {
        get { lock.withLock { state.items } }
        set { lock.withLock { state.items = newValue } }
    }
    /// The non-concealed fields `item(_:)` returns for an id (for example `urls`).
    func setFields(_ id: String, _ fields: JSONValue) { lock.withLock { state.itemFields[id] = fields } }
    var vaults: [ItemVault] {
        get { lock.withLock { state.vaults } }
        set { lock.withLock { state.vaults = newValue } }
    }
    func listVaults() async throws -> [ItemVault] { vaults.sorted { $0.name < $1.name } }
    func saveVault(id: String?, name: String, now: Date) async throws -> String {
        let id = id ?? "vault-\(vaults.count + 1)"
        vaults = vaults.filter { $0.id != id } + [ItemVault(id: id, name: name)]
        return id
    }
    func deleteVault(_ id: String) async throws {
        vaults.removeAll { $0.id == id }
        items = items.map { var item = $0; if item.vaultId == id { item.vaultId = nil }; return item }
    }
    func move(_ id: String, toVault vault: String?, now: Date) async throws {
        items = items.map { var item = $0; if item.id == id { item.vaultId = vault }; return item }
    }
    var searchIds: [String] {
        get { lock.withLock { state.searchIds } }
        set { lock.withLock { state.searchIds = newValue } }
    }
    var conflictList: [ConflictSummary] {
        get { lock.withLock { state.conflicts } }
        set { lock.withLock { state.conflicts = newValue } }
    }
    /// A whole document `itemForEdit` returns for an id (default: a small login).
    var editDocuments: [String: JSONValue] {
        get { lock.withLock { state.editDocuments } }
        set { lock.withLock { state.editDocuments = newValue } }
    }
    var saved: [(id: String?, item: EditableItem)] { lock.withLock { state.saved } }
    var deleted: [String] { lock.withLock { state.deleted } }
    var resolved: [(String, ConflictChoice)] { lock.withLock { state.resolved } }
    func setSecret(_ id: String, _ field: ConcealedField, _ value: String) {
        lock.withLock { state.secrets["\(id)|\(field.coreName)"] = value }
    }

    func listItems() async throws -> [ItemSummary] { items }
    func search(_ query: String) async throws -> [String] { searchIds }
    func item(_ id: String) async throws -> ItemDetail {
        guard let found = items.first(where: { $0.id == id }) else { throw UrkeyError.invalid("invalid: unknown item") }
        return ItemDetail(id: id, type: found.type, title: found.title, editable: true, notes: nil, tags: nil, favorite: nil, fields: lock.withLock { state.itemFields[id] })
    }
    func itemForEdit(_ id: String) async throws -> EditableItem {
        if let document = lock.withLock({ state.editDocuments[id] }) { return EditableItem(document: document) }
        guard let found = items.first(where: { $0.id == id }) else { throw UrkeyError.invalid("invalid: unknown item") }
        if let document = lock.withLock({ state.editDocuments[id] }) { return EditableItem(document: document) }
        return EditableItem(document: .object([
            "schema": .number(1), "type": .string(found.type), "title": .string(found.title),
            "fields": .object(["username": .string("alice"), "password": .string("old-secret")]),
        ]))
    }
    func reveal(_ id: String, _ field: ConcealedField) async throws -> String {
        guard let value = lock.withLock({ state.secrets["\(id)|\(field.coreName)"] }) else { throw UrkeyError.invalid("invalid: field") }
        return value
    }
    func save(id: String?, item: EditableItem, now: Date) async throws -> String {
        let saved = id ?? "new-id"
        lock.withLock {
            state.saved.append((id, item))
            state.editDocuments[saved] = item.document
        }
        return saved
    }
    func delete(_ id: String) async throws {
        lock.withLock {
            state.deleted.append(id)
            state.items.removeAll { $0.id == id }
        }
    }
    func totp(_ id: String, at date: Date) async throws -> TotpCode {
        TotpCode(code: lock.withLock { state.totpCode }, secondsRemaining: 17, period: 30)
    }
    func status() async throws -> SyncCounts { zeroCounts }
    func conflicts() async throws -> [ConflictSummary] { conflictList }
    func openConflict(_ id: String) async throws -> ConflictDetail {
        ConflictDetail(server: .object(["title": .string("server")]), local: .object(["title": .string("local")]), reason: "edited_elsewhere")
    }
    func resolveConflict(_ id: String, _ choice: ConflictChoice) async throws {
        lock.withLock {
            state.resolved.append((id, choice))
            state.conflicts.removeAll { $0.id == id }
        }
    }
    func events() async throws -> [SecurityEvent] { [] }
    func acknowledgeEvent(_ seq: UInt64) async throws {}
    var identities: [CredentialIdentity] {
        get { lock.withLock { state.identities } }
        set { lock.withLock { state.identities = newValue } }
    }
    func credentialIdentities() async throws -> [CredentialIdentity] { identities }
}

/// A scripted account session that records what the app model asked of it.
final class FakeSession: VaultSessionProviding, @unchecked Sendable {
    let data: any VaultData
    private let lock = NSLock()
    private var state = State()

    private struct State {
        var profile = Profile(accountId: "ACC", email: "alice@example.test", deviceId: "DEV", deviceName: "Mac", apiOrigin: "http://localhost:8787", kitConfirmed: true)
        var unlocked = true
        var unlockError: UrkeyError?
        var throttleSeconds = 0
        var syncOutcomes: [SyncOutcome] = []
        var pendingOnRevoke = 0
        var passwords: [String] = []
        var secretKeysEntered: [String] = []
        var calls: [String] = []
        var keyChangeResult: KeyChangeResult = .applied
        var changeError: UrkeyError?
        var deviceList: [DeviceRecord] = []
        var passwordSession = true
        var biometricKind: BiometricKind?
        var biometricOn = false
        var biometricOutcomes: [BiometricUnlockOutcome] = []
        var biometricError: UrkeyError?
        var reauthError: UrkeyError?
        var enableError: UrkeyError?
        /// Operations that throw `passwordRequired` while the session is vault-only.
        var guardedCalls: Set<String> = ["exportVault", "replaceRecoveryKey", "revokeDevice"]
        var syncGate: AsyncStream<Void>?
        var syncReached: AsyncStream<Void>.Continuation?
    }

    init(data: FakeData = FakeData()) { self.data = data }

    // This device only (ADR 0027 §7).
    var isDeviceOnly = false
    var advice: BackupAdvice = .none
    lazy var recoveryHere = FakeRecovery(session: self)
    func backupAdvice() async -> BackupAdvice { advice }
    func exportSaved() async throws { record("exportSaved") }
    func beginRecoveryHere(recoveryKeyText: SecretBytes) async throws -> any RecoveryAttempting {
        record("beginRecoveryHere"); remember(recoveryKeyText)
        return recoveryHere
    }

    /// The agent this session hands out (nil = the session has none).
    var agent: (any SSHAgentControlling)?
    /// The setup the app model gave the agent.
    private(set) var agentSetups: [SSHAgentSetup] = []
    func sshAgent(_ setup: SSHAgentSetup) -> (any SSHAgentControlling)? {
        agentSetups.append(setup)
        return agent
    }

    /// The sensor inside a dialog waits until the test touches it or the dialog stops it.
    private var touches: [BiometricUnlockOutcome] = []
    func touch(_ outcome: BiometricUnlockOutcome) { lock.withLock { touches.append(outcome) } }
    func unlockWithBiometrics(on surface: BiometricSurface) async throws -> BiometricUnlockOutcome {
        record("askOnSurface")
        while !surface.isCancelled {
            let touched = lock.withLock { touches.isEmpty ? nil : touches.removeFirst() }
            if let touched {
                queueBiometric(touched)
                return try await unlockWithBiometrics()
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        record("surfaceCancelled")
        return .cancelled
    }

    // Script.
    var profileValue: Profile {
        get { lock.withLock { state.profile } }
        set { lock.withLock { state.profile = newValue } }
    }
    var unlockError: UrkeyError? {
        get { lock.withLock { state.unlockError } }
        set { lock.withLock { state.unlockError = newValue } }
    }
    var pendingOnRevoke: Int {
        get { lock.withLock { state.pendingOnRevoke } }
        set { lock.withLock { state.pendingOnRevoke = newValue } }
    }
    var keyChangeResult: KeyChangeResult {
        get { lock.withLock { state.keyChangeResult } }
        set { lock.withLock { state.keyChangeResult = newValue } }
    }
    var changeError: UrkeyError? {
        get { lock.withLock { state.changeError } }
        set { lock.withLock { state.changeError = newValue } }
    }
    var deviceList: [DeviceRecord] {
        get { lock.withLock { state.deviceList } }
        set { lock.withLock { state.deviceList = newValue } }
    }
    var biometricKind: BiometricKind? {
        get { lock.withLock { state.biometricKind } }
        set { lock.withLock { state.biometricKind = newValue } }
    }
    var biometricError: UrkeyError? {
        get { lock.withLock { state.biometricError } }
        set { lock.withLock { state.biometricError = newValue } }
    }
    var reauthError: UrkeyError? {
        get { lock.withLock { state.reauthError } }
        set { lock.withLock { state.reauthError = newValue } }
    }
    var enableError: UrkeyError? {
        get { lock.withLock { state.enableError } }
        set { lock.withLock { state.enableError = newValue } }
    }
    func queueBiometric(_ outcomes: BiometricUnlockOutcome...) { lock.withLock { state.biometricOutcomes.append(contentsOf: outcomes) } }
    var passwordSession: Bool { lock.withLock { state.passwordSession } }
    private func requirePassword(_ call: String) throws {
        if lock.withLock({ !state.passwordSession && state.guardedCalls.contains(call) }) { throw UrkeyError.passwordRequired }
    }

    /// Makes the next `sync()` wait: `reached` fires when it has started, the test releases it.
    func holdNextSync() -> (reached: AsyncStream<Void>, release: AsyncStream<Void>.Continuation) {
        let reached = AsyncStream<Void>.makeStream()
        let gate = AsyncStream<Void>.makeStream()
        lock.withLock {
            state.syncGate = gate.stream
            state.syncReached = reached.continuation
        }
        return (reached.stream, gate.continuation)
    }
    func queue(_ outcomes: SyncOutcome...) { lock.withLock { state.syncOutcomes.append(contentsOf: outcomes) } }
    func setUnlocked(_ value: Bool) { lock.withLock { state.unlocked = value } }

    // Record.
    var calls: [String] { lock.withLock { state.calls } }
    var passwords: [String] { lock.withLock { state.passwords } }
    var secretKeysEntered: [String] { lock.withLock { state.secretKeysEntered } }
    func count(_ call: String) -> Int { calls.filter { $0 == call }.count }
    private func record(_ call: String) { lock.withLock { state.calls.append(call) } }
    private func remember(_ secret: SecretBytes) { let value = text(secret); lock.withLock { state.passwords.append(value) } }

    var profile: Profile { get async { profileValue } }
    var isUnlocked: Bool { get async { lock.withLock { state.unlocked } } }

    /// What `unlockThrottleSeconds()` answers (ADR 0025); tests change it as time passes.
    var throttleSeconds: Int {
        get { lock.withLock { state.throttleSeconds } }
        set { lock.withLock { state.throttleSeconds = newValue } }
    }
    func unlockThrottleSeconds() async -> Int { throttleSeconds }

    func unlock(password: SecretBytes) async throws {
        record("unlock")
        remember(password)
        if let error = unlockError { throw error }
        setUnlocked(true)
        lock.withLock { state.passwordSession = true }
    }
    var hasPasswordSession: Bool { get async { passwordSession } }
    func unlockWithBiometrics() async throws -> BiometricUnlockOutcome {
        record("unlockWithBiometrics")
        if let error = biometricError { throw error }
        let outcome = lock.withLock { state.biometricOutcomes.isEmpty ? BiometricUnlockOutcome.unlocked : state.biometricOutcomes.removeFirst() }
        if outcome == .unlocked {
            setUnlocked(true)
            lock.withLock { state.passwordSession = false }
        }
        return outcome
    }
    func biometricOption() async -> BiometricKind? { record("biometricOption"); return biometricKind }
    func biometricStatus() async -> BiometricStatus {
        lock.withLock { BiometricStatus(availability: state.biometricKind.map { .available($0) } ?? .unavailable, isOn: state.biometricOn) }
    }
    func enableBiometricUnlock(password: SecretBytes) async throws {
        record("enableBiometricUnlock"); remember(password)
        if let error = enableError { throw error }
        lock.withLock { state.biometricOn = true; state.passwordSession = true }
    }
    func disableBiometricUnlock() async throws { record("disableBiometricUnlock"); lock.withLock { state.biometricOn = false } }
    func reauthenticate(password: SecretBytes) async throws {
        record("reauthenticate"); remember(password)
        if let error = reauthError { throw error }
        lock.withLock { state.passwordSession = true }
    }
    func lock() async { record("lock"); setUnlocked(false) }
    func confirmKit() async throws {
        record("confirmKit")
        lock.withLock { state.profile.kitConfirmed = true }
    }
    func sync() async -> SyncOutcome {
        record("sync")
        let held = lock.withLock { () -> (AsyncStream<Void>, AsyncStream<Void>.Continuation)? in
            guard let gate = state.syncGate, let reached = state.syncReached else { return nil }
            state.syncGate = nil
            state.syncReached = nil
            return (gate, reached)
        }
        if let (gate, reached) = held {
            reached.yield()
            for await _ in gate { break }
        }
        return lock.withLock { state.syncOutcomes.isEmpty ? .synced(zeroCounts, needsSecretKey: false) : state.syncOutcomes.removeFirst() }
    }
    func handleRevoked() async -> Int { record("handleRevoked"); setUnlocked(false); return pendingOnRevoke }
    func exportUnsyncedChanges(password: SecretBytes) async throws -> String { record("exportUnsynced"); remember(password); return "{\"export\":true}" }
    func removeLocalAccount() async throws { record("removeLocalAccount"); setUnlocked(false) }
    func signOut() async throws { record("signOut"); setUnlocked(false) }
    func enterNewSecretKey(_ key: SecretBytes) async throws {
        record("enterNewSecretKey")
        let value = text(key)
        lock.withLock { state.secretKeysEntered.append(value); state.profile.needsSecretKey = false }
    }
    func reregister() async throws { record("reregister") }

    func changePassword(current: SecretBytes, new: SecretBytes) async throws -> KeyChangeResult {
        record("changePassword"); remember(current); remember(new)
        if let error = changeError { throw error }
        return keyChangeResult
    }
    func rotateSecretKey(password: SecretBytes) async throws -> (result: KeyChangeResult, secretKeyText: String) {
        record("rotateSecretKey"); remember(password)
        if let error = changeError { throw error }
        return (keyChangeResult, "UK1-NEW-SECRET-KEY")
    }
    func replaceRecoveryKey() async throws -> (result: KeyChangeResult, recoveryKeyText: String) {
        record("replaceRecoveryKey")
        try requirePassword("replaceRecoveryKey")
        if let error = changeError { throw error }
        return (keyChangeResult, "UKR1-NEW-RECOVERY-KEY-WXYZ")
    }
    func rotateVaultKey(password: SecretBytes) async throws -> (result: KeyChangeResult, recoveryKeyText: String) {
        record("rotateVaultKey"); remember(password)
        if let error = changeError { throw error }
        return (keyChangeResult, "UKR1-ROTATED-KEY-ABCD")
    }
    func devices() async throws -> [DeviceRecord] { record("devices"); return deviceList }
    func revokeDevice(_ deviceId: String) async throws {
        record("revokeDevice:\(deviceId)")
        try requirePassword("revokeDevice")
        lock.withLock { state.deviceList = state.deviceList.map { var d = $0; if d.deviceId == deviceId { d.revokedAt = 1 }; return d } }
    }
    func renameDevice(_ deviceId: String, to name: String) async throws {
        record("renameDevice:\(deviceId):\(name)")
        lock.withLock { state.deviceList = state.deviceList.map { var d = $0; if d.deviceId == deviceId { d.name = name }; return d } }
    }
    func exportVault() async throws -> String {
        record("exportVault")
        try requirePassword("exportVault")
        return "{\"export\":\"all\"}"
    }
    func restoreExport(file: String, password: SecretBytes, secretKeyText: SecretBytes) async throws -> Int {
        record("restoreExport"); remember(password); remember(secretKeyText)
        return 3
    }
}

/// Account flows with scripted results.
final class FakeAccounts: AccountProviding, @unchecked Sendable {
    private let lock = NSLock()
    var saved: (any VaultSessionProviding)?
    var openError: UrkeyError?
    var createError: UrkeyError?
    var signInError: UrkeyError?
    var beginRecoveryError: UrkeyError?
    let newSession: FakeSession
    let recovery: FakeRecovery
    private(set) var created: [(email: String, password: String, device: String, origin: String?, setupCode: String?)] = []
    var creation: AccountCreation = .open
    private(set) var signIns: [(email: String, password: String, key: String, origin: String?)] = []
    private(set) var recoveries: [(email: String, key: String)] = []

    init(newSession: FakeSession = FakeSession()) {
        self.newSession = newSession
        self.recovery = FakeRecovery(session: newSession)
    }

    func openSaved() async throws -> (any VaultSessionProviding)? {
        if let openError { throw openError }
        return saved
    }
    func accountCreation(origin: String?) async -> AccountCreation { creation }
    let defaultServer = "http://localhost:8787"
    var serverError: UrkeyError?
    private(set) var checkedServers: [String] = []
    func checkServer(origin: String) async throws -> AccountCreation {
        lock.withLock { checkedServers.append(origin) }
        if let serverError { throw serverError }
        return creation
    }
    func createAccount(
        email: String, password: SecretBytes, deviceName: String, origin: String?, setupCode: SecretBytes?
    ) async throws -> (session: any VaultSessionProviding, kit: EmergencyKit) {
        lock.withLock { created.append((email, text(password), deviceName, origin, setupCode.map(text))) }
        if let createError { throw createError }
        return (newSession, EmergencyKit(secretKeyText: "UK1-AAAAAA-BBBBB", recoveryKeyText: "UKR1-AAAA-BBBB-CCCC-D3F9"))
    }
    private(set) var createdHere: [String] = []
    private(set) var discarded = 0
    func createDeviceOnlyVault(password: SecretBytes, deviceName: String) async throws
        -> (session: any VaultSessionProviding, kit: EmergencyKit)
    {
        lock.withLock { createdHere.append(text(password)) }
        if let createError { throw createError }
        return (newSession, EmergencyKit(secretKeyText: "UK1-AAAAAA-BBBBB", recoveryKeyText: "UKR1-AAAA-BBBB-CCCC-D3F9"))
    }
    func discardUnreadableVault() async throws {
        lock.withLock { discarded += 1 }
        openError = nil
    }
    func signIn(email: String, password: SecretBytes, secretKeyText: SecretBytes, deviceName: String, origin: String?) async throws
        -> any VaultSessionProviding
    {
        lock.withLock { signIns.append((email, text(password), text(secretKeyText), origin)) }
        if let signInError { throw signInError }
        return newSession
    }
    func beginRecovery(email: String, recoveryKeyText: SecretBytes, deviceName: String, origin: String?) async throws
        -> any RecoveryAttempting
    {
        lock.withLock { recoveries.append((email, text(recoveryKeyText))) }
        if let beginRecoveryError { throw beginRecoveryError }
        return recovery
    }
}

final class FakeRecovery: RecoveryAttempting, @unchecked Sendable {
    private let lock = NSLock()
    let session: FakeSession
    var finishError: UrkeyError?
    private(set) var newPasswords: [String] = []
    private(set) var cancelled = false

    init(session: FakeSession) { self.session = session }

    func finish(newPassword: SecretBytes) async throws -> (session: any VaultSessionProviding, kit: EmergencyKit) {
        lock.withLock { newPasswords.append(text(newPassword)) }
        if let finishError { throw finishError }
        return (session, EmergencyKit(secretKeyText: "UK1-NEWKEY-CCCCC", recoveryKeyText: "UKR1-NEW-RECOVERY-9999"))
    }
    func cancel() async { lock.withLock { cancelled = true } }
}

struct FakeTools: VaultTools {
    var validKey = "UK1-VALID-KEY"
    func generatePassword(_ options: PasswordOptions) throws -> GeneratedSecret { GeneratedSecret(value: "generated-pw-\(options.length)", bits: 120) }
    func generatePassphrase(_ options: PassphraseOptions) throws -> GeneratedSecret { GeneratedSecret(value: "correct-horse-\(options.words)", bits: 77) }
    /// Echoes the period and digit count of the configuration, so tests can see what the editor sent.
    func totpPreview(configJSON: String, at date: Date) throws -> TotpCode {
        let config = try JSONDecoder().decode(JSONValue.self, from: Data(configJSON.utf8))
        guard config["secret"]?.stringValue?.isEmpty == false else { throw UrkeyError.invalid("invalid: totp") }
        let period = config["period"]?.intValue ?? 30
        return TotpCode(code: String(repeating: "7", count: config["digits"]?.intValue ?? 6), secondsRemaining: 1, period: period)
    }
    /// A small stand-in for the core's parser: `otpauth://totp/<label>?secret=…` with the usual options.
    func parseOtpauth(_ uri: String) throws -> JSONValue {
        guard uri.hasPrefix("otpauth://totp/"), let parts = URLComponents(string: uri),
            let secret = parts.queryItems?.first(where: { $0.name == "secret" })?.value, !secret.isEmpty
        else { throw UrkeyError.invalid("invalid: otpauth") }
        func query(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        var config: [String: JSONValue] = [
            "secret": .string(secret.uppercased()), "algorithm": .string(query("algorithm")?.uppercased() ?? "SHA1"),
            "digits": .number(Double(query("digits") ?? "6") ?? 6), "period": .number(Double(query("period") ?? "30") ?? 30),
        ]
        let label = String(parts.path.dropFirst())
        if let colon = label.firstIndex(of: ":") {
            config["issuer"] = .string(String(label[..<colon]))
            config["account"] = .string(String(label[label.index(after: colon)...]))
        } else if !label.isEmpty {
            config["account"] = .string(label)
        }
        if let issuer = query("issuer") { config["issuer"] = .string(issuer) }
        return .object(config)
    }
    func importSSH(pem: SecretBytes, passphrase: SecretBytes) throws -> JSONValue {
        guard text(pem).contains("PRIVATE KEY") else { throw UrkeyError.invalid("invalid: ssh key") }
        return .object(["key_type": .string("ed25519"), "private_key": .string("imported")])
    }
    func isValidSecretKey(_ text: String) -> Bool { text == validKey }
}

@MainActor
final class FakeBoard: SystemPasteboard {
    private(set) var changeCount = 0
    private(set) var contents: String?
    /// Off for tests that dump object graphs, so the fake clipboard's copy is not mistaken for a leak.
    var retainsContents = true
    func writeConcealed(_ value: String) -> Int { changeCount += 1; contents = retainsContents ? value : nil; return changeCount }
    func clear() { changeCount += 1; contents = nil }
    func foreignCopy(_ value: String) { changeCount += 1; contents = value }
}

final class FakeIdle: IdleSource, @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: TimeInterval = 0
    func set(_ value: TimeInterval) { lock.withLock { seconds = value } }
    func secondsSinceLastInput() -> TimeInterval { lock.withLock { seconds } }
}

final class FakeLockEvents: LockEventSource, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [AsyncStream<LockEvent>.Continuation] = []
    var events: AsyncStream<LockEvent> { AsyncStream { c in lock.withLock { continuations.append(c) } } }
    func send(_ event: LockEvent) { for c in lock.withLock({ continuations }) { c.yield(event) } }
}

/// Gives something that must NOT happen a moment to happen, before the test checks that it did not. Never use it
/// to wait for something that must happen: on a busy simulator 40 ms is not enough (use the helpers below).
func settle() async { try? await Task.sleep(for: .milliseconds(40)) }

/// Waits until `condition` holds, and records a failure if it never does. A test that passes never waits for the limit.
@MainActor
func eventually(
    _ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ condition: @MainActor () -> Bool
) async {
    let limit = ContinuousClock.now.advanced(by: .seconds(10))
    while !condition() {
        guard ContinuousClock.now < limit else {
            Issue.record(what, sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(2))
    }
}

/// Waits until a timer that ends within `duration` runs on `clock`. Time that moves before a timer has started
/// does not count for it, and the test would wait for it forever.
@MainActor
func untilTimer(
    on clock: ManualClock, endsWithin duration: Duration, count: Int = 1, sourceLocation: SourceLocation = #_sourceLocation
) async {
    await eventually("no such timer runs on the clock", sourceLocation: sourceLocation) {
        clock.sleeperCount(dueWithin: duration) >= count
    }
}

/// Moves time forward once there are `count` timers for it to end.
@MainActor
func advance(
    _ clock: ManualClock, by duration: Duration, ending count: Int = 1, sourceLocation: SourceLocation = #_sourceLocation
) async {
    await untilTimer(on: clock, endsWithin: duration, count: count, sourceLocation: sourceLocation)
    clock.advance(by: duration)
}

/// Waits until the sync that follows an unlock is over: the sync loop then sleeps for its interval.
@MainActor
func untilSynced(_ h: Harness, sourceLocation: SourceLocation = #_sourceLocation) async {
    await untilTimer(on: h.clock, endsWithin: AppModel.syncInterval, sourceLocation: sourceLocation)
}

/// The app model wired to fakes.
@MainActor
struct Harness {
    let app: AppModel
    let accounts: FakeAccounts
    let session: FakeSession
    let data: FakeData
    let board: FakeBoard
    let clock: ManualClock
    let settings: InMemorySettings
    let idle = FakeIdle()
    let events = FakeLockEvents()

    let icons = FakeIconFetcher()

    init(saved: Bool = false, profile: Profile? = nil, identityStore: (any CredentialIdentityStoring)? = nil) {
        data = FakeData()
        session = FakeSession(data: data)
        accounts = FakeAccounts(newSession: session)
        if saved { accounts.saved = session }
        if let profile { session.profileValue = profile }
        board = FakeBoard()
        clock = ManualClock()
        settings = InMemorySettings()
        app = AppModel(
            accounts: accounts, clipboard: ClipboardService(pasteboard: board, clock: clock), tools: FakeTools(),
            clock: clock, settings: settings, identityStore: identityStore, iconFetcher: icons)
        app.builtinIconRenderer = FakeIconRenderer()
    }

    /// Launches and unlocks a saved account, leaving the app in `.unlocked`.
    static func unlocked(identityStore: (any CredentialIdentityStoring)? = nil) async -> Harness {
        let h = Harness(saved: true, identityStore: identityStore)
        await h.app.launch()
        h.session.setUnlocked(false)
        let lock = LockModel(app: h.app)
        lock.password = "test-only password"
        await lock.unlock()
        await untilSynced(h)
        return h
    }
}

/// Every `String` reachable from a model's own state. Dependencies (the app model, the data source,
/// the clock, the tools) are skipped: they legitimately hold test data, and the question is whether
/// the model itself kept a secret.
func retainedStrings(in subject: Any, skipping skipped: Set<String> = ["app", "data", "session", "clock", "tools"]) -> [String] {
    var found: [String] = []
    func walk(_ value: Any, depth: Int) {
        guard depth < 12 else { return }
        if let string = value as? String { found.append(string); return }
        for child in Mirror(reflecting: value).children {
            if let label = child.label, skipped.contains(label) { continue }
            walk(child.value, depth: depth + 1)
        }
    }
    walk(subject, depth: 0)
    return found
}


/// An SSH agent that records what the app model asked of it.
final class FakeSSHAgent: SSHAgentControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var counts = (starts: 0, stops: 0, reloads: 0, listens: 0, suspends: 0)
    private var running = false
    private var store: [String: SSHKeySettings] = [:]
    var startError: (any Error)?
    var failSaving = false
    let loaded: [(title: String, fingerprint: String)]

    init(keys: [(String, String)] = [("deploy", "SHA256:aaa"), ("laptop", "SHA256:bbb")]) {
        loaded = keys.map { (title: $0.0, fingerprint: $0.1) }
    }

    var identityAgentLine: String { "IdentityAgent \"/tmp/test.sock\"" }
    var isRunning: Bool { lock.withLock { running } }
    var starts: Int { lock.withLock { counts.starts } }
    var stops: Int { lock.withLock { counts.stops } }
    var reloads: Int { lock.withLock { counts.reloads } }
    var listens: Int { lock.withLock { counts.listens } }
    var suspends: Int { lock.withLock { counts.suspends } }
    func listen() throws { lock.withLock { counts.listens += 1; running = true } }
    func suspend() async { lock.withLock { counts.suspends += 1 } }

    func start() async throws -> Int {
        if let startError { throw startError }
        lock.withLock { counts.starts += 1; running = true }
        return loaded.count
    }
    func reloadKeys() async throws -> Int {
        lock.withLock { counts.reloads += 1 }
        return loaded.count
    }
    func stop() async { lock.withLock { counts.stops += 1; running = false } }
    func keys() -> [SSHKeyInfo] {
        lock.withLock {
            loaded.map { SSHKeyInfo(title: $0.title, fingerprint: $0.fingerprint, settings: store[$0.fingerprint] ?? .default) }
        }
    }
    func update(_ settings: SSHKeySettings, forFingerprint fingerprint: String) throws {
        if failSaving { throw UrkeyError.invalid("save") }
        lock.withLock { store[fingerprint] = settings }
    }
    private var approved: [SSHApprovedApplication] = []
    func approvedApplications() -> [SSHApprovedApplication] { lock.withLock { approved } }
    func updateApprovedApplications(_ change: (inout [SSHApprovedApplication]) -> Void) throws {
        if failSaving { throw UrkeyError.invalid("save") }
        lock.withLock { change(&approved) }
    }
}

/// Knows the applications in `known` by file name; everything else fails its signature check.
struct FakeApplicationIdentifier: ApplicationIdentifying {
    var known: [String: SSHApplication] = [:]
    func application(startingProcess pid: UInt32) -> SSHApplication? { nil }
    func application(at url: URL) -> SSHApplication? { known[url.lastPathComponent] }
}

private struct NoPrompt: SSHPrompter {
    func ask(_ request: SSHRequest) async -> SSHReply { .deny }
}

extension SSHAgentSetup {
    /// A setup whose services are never called by the app-model tests.
    static func forTests(applications: (any ApplicationIdentifying)? = nil) -> SSHAgentSetup {
        let settings = InMemorySSHSettingsStore()
        return SSHAgentSetup(
            policy: SSHConfirmPolicy(settings: settings, prompter: NoPrompt(), clock: ManualClock()),
            settings: settings, namer: nil, applications: applications, socket: URL(fileURLWithPath: "/tmp/test.sock"))
    }
}


/// A fetcher that never touches the network: returns a preset result and remembers what it was asked.
final class FakeIconFetcher: IconFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var _result: Result<FetchedIcon, IconFetchError> = .failure(.noIconFound)
    private var _asked: [String] = []
    var result: Result<FetchedIcon, IconFetchError> {
        get { lock.withLock { _result } }
        set { lock.withLock { _result = newValue } }
    }
    var asked: [String] { lock.withLock { _asked } }
    /// Runs while a fetch is "on the network" (to change the world under it).
    nonisolated(unsafe) var onFetch: (@Sendable () -> Void)?

    func fetchIcon(forWebsite website: String) async throws -> FetchedIcon {
        lock.withLock { _asked.append(website) }
        onFetch?()
        return try lock.withLock { _result }.get()
    }
}


/// Draws any known id as a plain 100 px square (test data only); unknown ids give nothing.
struct FakeIconRenderer: BuiltinIconRendering {
    static let known: Set<String> = ["globe", "building.columns"]
    @MainActor func png(forIcon id: String) -> Data? {
        guard Self.known.contains(id) else { return nil }
        return testSquarePNG(side: 100)
    }
}

import CoreGraphics
import ImageIO

func testSquarePNG(side: Int) -> Data {
    let context = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return out as Data
}
