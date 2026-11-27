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

    /// Saves the sync state, then wipes every key from memory (R-ACC-5).
    public func lock() {
        if !persistSuspended { try? persist() }
        core.lock()
        persistSuspended = false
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

    public func totp(_ id: String, at date: Date) throws -> TotpCode {
        let seconds = UInt64(max(date.timeIntervalSince1970, 0))
        return try decode(TotpCode.self, try call { try core.totp(id: id, unixSeconds: seconds) })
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
