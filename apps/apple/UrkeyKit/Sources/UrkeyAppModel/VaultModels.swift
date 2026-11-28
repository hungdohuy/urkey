import Foundation
import Observation
import UrkeyKit

public enum SortOrder: Sendable, Equatable {
    case title
    case recentlyUpdated
}

public enum ItemFilter: Sendable, Equatable, Hashable {
    case all
    case favorites
    case type(String)
    case tag(String)
    case needsAttention
}

/// The unlocked vault: the item list with search, sort and filter, and the detail or editor that
/// is open (screens.md §3.6 to §3.9). It exists only while the app is unlocked; `discard()` runs
/// on lock and drops every model that could reference decrypted content.
@MainActor
@Observable
public final class VaultModel {
    public private(set) var items: [ItemSummary] = []
    public private(set) var conflicts: [ConflictSummary] = []
    public var sort: SortOrder = .title
    public var filter: ItemFilter = .all
    public private(set) var query = ""
    public private(set) var detail: ItemDetailModel?
    public private(set) var editor: ItemEditorModel?
    public private(set) var error: UrkeyError?

    /// Ids matching the current query, or `nil` when there is no query.
    private var matching: Set<String>?
    private unowned let app: AppModel
    private let data: any VaultData
    private var cachedSearchModel: SearchModel?

    init(app: AppModel, session: any VaultSessionProviding) {
        self.app = app
        self.data = session.data
    }

    /// The list as the screen shows it: filtered, searched and sorted.
    public var visibleItems: [ItemSummary] {
        let filtered = items.filter { item in
            if let matching, !matching.contains(item.id) { return false }
            switch filter {
            case .all: return true
            case .favorites: return item.favorite
            case .type(let type): return item.type == type
            case .tag(let tag): return item.tags.contains(tag)
            case .needsAttention: return item.conflict
            }
        }
        switch sort {
        case .title:
            return filtered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .recentlyUpdated:
            return filtered.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    public var tags: [String] { Array(Set(items.flatMap(\.tags))).sorted() }

    public func reload() async {
        do {
            items = try await data.listItems()
            conflicts = try await data.conflicts()
            if !query.isEmpty { try await search(query) }
            error = nil
            // An open item that no longer exists (deleted on another device) closes.
            if let open = detail, !items.contains(where: { $0.id == open.id }) { closeDetail() }
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    public func search(_ text: String) async throws {
        query = text
        matching = text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : Set(try await data.search(text))
    }

    // MARK: opening items

    /// True while an item is being opened (the old one is closed, the new one is not shown yet), so a view
    /// that mirrors `detail` into a selection does not treat the gap as "nothing is open".
    public private(set) var isOpening = false

    public func select(_ id: String) async {
        // Already showing this item: nothing to do (a selection that mirrors the open item would
        // otherwise re-open it again and again, which made the screen flicker).
        if detail?.id == id, editor == nil { return }
        isOpening = true
        defer { isOpening = false }
        closeDetail()
        editor = nil
        do {
            let model = ItemDetailModel(app: app, data: data, id: id)
            try await model.load()
            detail = model
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    public func closeDetail() {
        detail?.discard()
        detail = nil
    }

    public func newItem(type: String) {
        closeDetail()
        editor = ItemEditorModel(app: app, data: data, id: nil, type: type) { [weak self] in await self?.itemSaved($0) }
    }

    public func edit(_ id: String) async {
        closeDetail()
        let model = ItemEditorModel(app: app, data: data, id: id, type: nil) { [weak self] in await self?.itemSaved($0) }
        do {
            try await model.load()
            editor = model
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    public func closeEditor() {
        editor?.discard()
        editor = nil
    }

    public func delete(_ id: String) async {
        do {
            try await data.delete(id)
            if detail?.id == id { closeDetail() }
            await reload()
            app.localEditHappened()
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    private func itemSaved(_ id: String) async {
        closeEditor()
        await reload()
        app.localEditHappened()
        await select(id)
    }

    public func conflictModel() -> ConflictModel { ConflictModel(app: app, data: data) }

    /// The security events from the change feed (Settings › Activity), newest first.
    public func securityEvents() async -> [SecurityEvent] {
        ((try? await data.events()) ?? []).sorted { $0.seq > $1.seq }
    }

    public func generatorModel() -> GeneratorModel { GeneratorModel(tools: app.tools) }

    /// The model of the Search tab (iOS): one per unlocked session, so a view that is rebuilt finds
    /// the same query. The vault drops it when it locks.
    public func searchModel() -> SearchModel {
        if let cachedSearchModel { return cachedSearchModel }
        let model = SearchModel(vault: self, data: data)
        cachedSearchModel = model
        return model
    }

    /// Drops everything that could hold decrypted content (called when the app locks).
    func discard() {
        detail?.discard()
        editor?.discard()
        detail = nil
        editor = nil
        items = []
        conflicts = []
        matching = nil
        query = ""
        cachedSearchModel?.discard()
        cachedSearchModel = nil
    }
}

/// One open item (screens.md §3.8). Concealed values stay hidden until asked for, re-hide after 30
/// seconds and on lock; copying goes through the clipboard service without keeping the value.
@MainActor
@Observable
public final class ItemDetailModel {
    public let id: String
    public private(set) var item: ItemDetail?
    /// The one value currently shown, and which field it is. `nil` when everything is hidden.
    public private(set) var revealed: (field: ConcealedField, value: String)?
    public private(set) var totp: TotpCode?
    public private(set) var error: UrkeyError?

    /// How long a revealed value stays visible (design §5.3).
    static let revealDuration: Duration = .seconds(30)

    private unowned let app: AppModel
    private let data: any VaultData
    private var hideTask: Task<Void, Never>?

    init(app: AppModel, data: any VaultData, id: String) {
        self.app = app
        self.data = data
        self.id = id
    }

    func load() async throws { item = try await data.item(id) }

    public func reveal(_ field: ConcealedField) async {
        do {
            let value = try await data.reveal(id, field)
            revealed = (field, value)
            error = nil
            scheduleHide()
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    public func hide() {
        hideTask?.cancel()
        hideTask = nil
        revealed = nil
    }

    /// Copies a concealed value. The value passes through here and is not stored.
    @discardableResult
    public func copy(_ field: ConcealedField) async -> CopyReceipt? {
        do {
            return app.clipboard.copy(try await data.reveal(id, field))
        } catch let failure as UrkeyError {
            error = failure
            return nil
        } catch {
            self.error = .invalid("unexpected")
            return nil
        }
    }

    /// The current one-time code (R-ITEM-5). Call every second while it is on screen.
    public func refreshTotp(at date: Date = Date()) async {
        do { totp = try await data.totp(id, at: date) } catch { totp = nil }
    }

    @discardableResult
    public func copyTotp() -> CopyReceipt? { totp.map { app.clipboard.copy($0.code) } }

    func discard() {
        hide()
        item = nil
        totp = nil
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { [weak self, clock = app.clock] in
            do { try await clock.sleep(for: Self.revealDuration) } catch { return }
            self?.hide()
        }
    }
}

/// Creating or editing an item (screens.md §3.9, §3.10). The document is the whole item JSON, so
/// fields this client does not know survive an edit. The values being edited are `String`s while
/// the form is open and are dropped by `discard()`.
@MainActor
@Observable
public final class ItemEditorModel {
    public private(set) var document: JSONValue
    public private(set) var isSaving = false
    public private(set) var error: UrkeyError?
    public private(set) var titleMissing = false

    public let id: String?
    private unowned let app: AppModel
    private let data: any VaultData
    private let onSaved: @MainActor (String) async -> Void

    init(
        app: AppModel, data: any VaultData, id: String?, type: String?,
        onSaved: @escaping @MainActor (String) async -> Void
    ) {
        self.app = app
        self.data = data
        self.id = id
        self.onSaved = onSaved
        self.document = Self.template(type: type ?? "login")
    }

    func load() async throws {
        guard let id else { return }
        document = try await data.itemForEdit(id).document
    }

    public var type: String { document["type"]?.stringValue ?? "login" }
    public var title: String {
        get { document["title"]?.stringValue ?? "" }
        set { set("title", .string(newValue)) }
    }
    public var username: String {
        get { field("username") }
        set { setField("username", newValue) }
    }
    public var password: String {
        get { field("password") }
        set { setField("password", newValue) }
    }
    public var notes: String {
        get { document["notes"]?.stringValue ?? "" }
        set { set("notes", .string(newValue)) }
    }
    /// The first website of a login; saving writes it as the only one.
    public var url: String {
        get {
            if case .array(let urls)? = document["fields"]?["urls"], let first = urls.first { return first["url"]?.stringValue ?? "" }
            return ""
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespaces)
            setFieldValue("urls", trimmed.isEmpty ? .array([]) : .array([.object(["url": .string(trimmed), "label": .string("website")])]))
        }
    }
    public var isSSHKey: Bool { type == "ssh_key" }
    /// Read-only details of an imported SSH key, for the editor.
    public var sshDetails: (keyType: String, fingerprint: String)? {
        guard isSSHKey, let fields = document["fields"] else { return nil }
        return (fields["key_type"]?.stringValue ?? "", fields["fingerprint"]?.stringValue ?? "")
    }

    /// Fills the password from the generator and clears it from there.
    public func usePassword(from generator: GeneratorModel) {
        if let generated = generator.take() { password = generated }
    }

    /// Replaces the fields with an imported SSH key (R-SSH-1). The passphrase is for the import only.
    public func importSSHKey(pem: SecretBytes, passphrase: SecretBytes) throws {
        let imported = try app.tools.importSSH(pem: pem, passphrase: passphrase)
        guard case .object(var doc) = document else { return }
        doc["type"] = .string("ssh_key")
        doc["fields"] = imported
        document = .object(doc)
    }

    public func save() async {
        guard !isSaving else { return }
        titleMissing = title.trimmingCharacters(in: .whitespaces).isEmpty
        guard !titleMissing else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let saved = try await data.save(id: id, item: EditableItem(document: document), now: Date())
            error = nil
            await onSaved(saved)
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    func discard() { document = .null }

    // MARK: document helpers

    private func set(_ key: String, _ value: JSONValue) {
        guard case .object(var doc) = document else { return }
        doc[key] = value
        document = .object(doc)
    }

    private func field(_ key: String) -> String { document["fields"]?[key]?.stringValue ?? "" }

    private func setFieldValue(_ key: String, _ value: JSONValue) {
        guard case .object(var doc) = document else { return }
        var fields: [String: JSONValue] = [:]
        if case .object(let existing)? = doc["fields"] { fields = existing }
        fields[key] = value
        doc["fields"] = .object(fields)
        document = .object(doc)
    }

    private func setField(_ key: String, _ value: String) {
        guard case .object(var doc) = document else { return }
        var fields: [String: JSONValue] = [:]
        if case .object(let existing)? = doc["fields"] { fields = existing }
        fields[key] = .string(value)
        doc["fields"] = .object(fields)
        document = .object(doc)
    }

    static func template(type: String) -> JSONValue {
        let fields: [String: JSONValue] = type == "login"
            ? ["username": .string(""), "password": .string(""), "urls": .array([])] : [:]
        return .object(["schema": .number(1), "type": .string(type), "title": .string(""), "fields": .object(fields)])
    }
}

/// The password generator (screens.md §3.11).
@MainActor
@Observable
public final class GeneratorModel {
    public enum Kind: Sendable, Equatable { case password, passphrase }

    public var kind: Kind = .password
    public var passwordOptions = PasswordOptions()
    public var passphraseOptions = PassphraseOptions()
    public private(set) var value: String?
    public private(set) var bits: Double?
    public private(set) var error: UrkeyError?

    private let tools: any VaultTools

    init(tools: any VaultTools) { self.tools = tools }

    public func generate() {
        do {
            let result = kind == .password
                ? try tools.generatePassword(passwordOptions) : try tools.generatePassphrase(passphraseOptions)
            value = result.value
            bits = result.bits
            error = nil
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    /// A word for `bits`, shown next to the meter (never by colour alone).
    public enum Strength: Sendable, Equatable, CaseIterable {
        case weak, fair, strong, excellent

        public var label: String {
            switch self {
            case .weak: "Weak"
            case .fair: "Fair"
            case .strong: "Strong"
            case .excellent: "Excellent"
            }
        }
    }

    public var strength: Strength? {
        guard let bits else { return nil }
        switch bits {
        case ..<40: return .weak
        case ..<60: return .fair
        case ..<90: return .strong
        default: return .excellent
        }
    }

    /// Forgets the value (the Generator tab was left).
    public func clear() {
        value = nil
        bits = nil
    }

    /// Hands the generated value over once and forgets it.
    func take() -> String? {
        defer { value = nil; bits = nil }
        return value
    }
}

/// Items that need attention (screens.md §3.12): both sides of each conflict.
@MainActor
@Observable
public final class ConflictModel {
    public private(set) var conflicts: [ConflictSummary] = []
    public private(set) var selected: (id: String, detail: ConflictDetail)?
    public private(set) var error: UrkeyError?

    private unowned let app: AppModel
    private let data: any VaultData

    init(app: AppModel, data: any VaultData) {
        self.app = app
        self.data = data
    }

    public func load() async {
        do { conflicts = try await data.conflicts() } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
    }

    public func open(_ id: String) async {
        do { selected = (id, try await data.openConflict(id)) } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
    }

    public func resolve(_ choice: ConflictChoice) async {
        guard let selected else { return }
        do {
            try await data.resolveConflict(selected.id, choice)
            self.selected = nil
            await load()
            await app.vault?.reload()
            app.localEditHappened()
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }
}
