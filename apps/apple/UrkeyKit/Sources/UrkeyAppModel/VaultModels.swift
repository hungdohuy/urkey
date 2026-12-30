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

/// Which vault the screens show (ADR 0031).
public enum VaultScope: Sendable, Equatable, Hashable {
    case all
    case personal
    case vault(String)
}

/// The unlocked vault: the item list with search, sort and filter, and the detail or editor that
/// is open (screens.md §3.6 to §3.9). It exists only while the app is unlocked; `discard()` runs
/// on lock and drops every model that could reference decrypted content.
@MainActor
@Observable
public final class VaultModel {
    public private(set) var items: [ItemSummary] = []
    public private(set) var conflicts: [ConflictSummary] = []
    /// The vaults the user made, by name (ADR 0031).
    public private(set) var vaults: [ItemVault] = []
    /// The chosen vault. Categories, tags and new items follow it; it is remembered over a lock.
    public var scope: VaultScope = .all {
        didSet {
            guard scope != oldValue else { return }
            app.lastVaultScope = scope
            if case .tag(let tag) = filter, !tags.contains(tag) { filter = .all }
        }
    }
    public var sort: SortOrder = .title
    /// Choosing a category also leaves the Generator page.
    public var filter: ItemFilter = .all { didSet { showsGenerator = false } }
    /// The Mac window shows the Generator page instead of the items. An open item or editor stays as it is behind it.
    public private(set) var showsGenerator = false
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
        self.scope = app.lastVaultScope
    }

    /// The items of the chosen vault.
    public var scopedItems: [ItemSummary] {
        switch scope {
        case .all: items
        case .personal: items.filter { $0.vaultId == nil }
        case .vault(let id): items.filter { $0.vaultId == id }
        }
    }

    /// The list as the screen shows it: filtered, searched and sorted.
    public var visibleItems: [ItemSummary] {
        // A conflict is shown whatever vault it is in.
        let filtered = (filter == .needsAttention ? items : scopedItems).filter { item in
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

    public var tags: [String] { Array(Set(scopedItems.flatMap(\.tags))).sorted() }

    public func reload() async {
        do {
            items = try await data.listItems()
            vaults = try await data.listVaults()
            if case .vault(let id) = scope, !vaults.contains(where: { $0.id == id }) { scope = .all }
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
        showsGenerator = false
        // Already showing this item: nothing to do (a selection that mirrors the open item would
        // otherwise re-open it again and again, which made the screen flicker).
        if detail?.id == id, editor == nil { return }
        guard mayLeaveEditor(for: { [weak self] in await self?.select(id) }) else { return }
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
        showsGenerator = false   // before the question about unsaved changes, which the editor asks
        guard mayLeaveEditor(for: { [weak self] in self?.newItem(type: type) }) else { return }
        closeDetail()
        editor = ItemEditorModel(app: app, data: data, id: nil, type: type, vaultId: currentVault?.id) { [weak self] in await self?.itemSaved($0) }
    }

    public func edit(_ id: String) async {
        showsGenerator = false
        if editor?.id == id { return }
        guard mayLeaveEditor(for: { [weak self] in await self?.edit(id) }) else { return }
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

    /// Closes the editor at once, whatever is in it (after a save, on leaving the screen, on a lock).
    public func closeEditor() {
        editor?.discard()
        editor = nil
        afterDiscard = nil
    }

    // MARK: unsaved changes (ui-language.md §3: edits are never thrown away without asking)

    /// What to do once the user has said "Discard changes".
    private var afterDiscard: (@MainActor () async -> Void)?
    /// The editor has changes and something wants to replace it: show "Discard your changes?".
    public var asksToDiscard: Bool { afterDiscard != nil }

    /// Closes the editor and runs `next`, or asks first when that would lose changes.
    public func leaveEditor(then next: @escaping @MainActor () -> Void = {}) {
        guard mayLeaveEditor(for: next) else { return }
        closeEditor()
        next()
    }

    public func keepEditing() { afterDiscard = nil }

    @discardableResult
    public func discardChanges() -> Task<Void, Never> {
        let next = afterDiscard   // taken now: the dialog clears it when it closes
        closeEditor()
        return Task { await next?() }
    }

    private func mayLeaveEditor(for next: @escaping @MainActor () async -> Void) -> Bool {
        guard editor?.hasChanges == true else { return true }
        afterDiscard = next
        return false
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

    // MARK: vaults (ADR 0031)

    public nonisolated static let personalName = "Personal"

    /// The chosen vault when it is one the user made.
    public var currentVault: ItemVault? {
        guard case .vault(let id) = scope else { return nil }
        return vaults.first { $0.id == id }
    }

    public var scopeName: String {
        switch scope {
        case .all: "All vaults"
        case .personal: Self.personalName
        case .vault: currentVault?.name ?? Self.personalName
        }
    }

    /// The vault of an item, `nil` for Personal.
    public func vaultId(ofItem id: String) -> String? { items.first { $0.id == id }?.vaultId }

    /// The name of a vault by id; a vault that is gone is Personal.
    public func vaultName(_ id: String?) -> String { vaults.first { $0.id == id }?.name ?? Self.personalName }

    public func itemCount(inVault id: String) -> Int { items.count { $0.vaultId == id } }

    /// Why a name cannot be used, or `nil`. An empty name gives no message: the button is off then.
    public func vaultNameProblem(_ name: String, id: String?) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count > ItemVault.maxNameLength { return "Use at most \(ItemVault.maxNameLength) characters." }
        let taken = [Self.personalName] + vaults.filter { $0.id != id }.map(\.name)
        return taken.contains { $0.lowercased() == name.lowercased() } ? "A vault with this name already exists." : nil
    }

    /// Makes (`id == nil`) or renames a vault. A new one is chosen at once. Returns whether it worked.
    @discardableResult
    public func saveVault(id: String?, name: String) async -> Bool {
        await changeVaults {
            let saved = try await self.data.saveVault(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), now: Date())
            return id == nil ? .vault(saved) : nil
        }
    }

    /// Deletes a vault; its items stay, in Personal.
    public func deleteVault(_ id: String) async {
        await changeVaults {
            try await self.data.deleteVault(id)
            return nil
        }
    }

    public func move(_ id: String, toVault vault: String?) async {
        guard vaultId(ofItem: id) != vault else { return }
        await changeVaults {
            try await self.data.move(id, toVault: vault, now: Date())
            return nil
        }
        if let open = detail, open.id == id { try? await open.load() }
    }

    /// Runs a change, reloads, then shows the vault it returns.
    @discardableResult
    private func changeVaults(_ change: () async throws -> VaultScope?) async -> Bool {
        do {
            let show = try await change()
            await reload()
            if let show { scope = show }
            app.localEditHappened()
            return true
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
        return false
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

    public func showGenerator() { showsGenerator = true }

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
        afterDiscard = nil
        items = []
        vaults = []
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
            let receipt = app.copySecret(try await data.reveal(id, field), kind: field.copiedKind)
            app.used(id)
            return receipt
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
    public func copyTotp() -> CopyReceipt? {
        guard let totp else { return nil }
        app.used(id)
        return app.copySecret(totp.code, kind: .oneTimeCode)
    }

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
        app: AppModel, data: any VaultData, id: String?, type: String?, vaultId: String? = nil,
        onSaved: @escaping @MainActor (String) async -> Void
    ) {
        self.app = app
        self.data = data
        self.id = id
        self.onSaved = onSaved
        let empty = Self.template(type: type ?? "login")
        self.document = empty
        self.original = empty
        if let vaultId {
            self.vaultId = vaultId
            self.original = document
        }
    }

    func load() async throws {
        guard let id else { return }
        document = try await data.itemForEdit(id).document
        original = document
    }

    /// The item as it was opened, to tell whether closing the editor would lose anything.
    @ObservationIgnored private var original: JSONValue
    /// The user chose or removed the icon. One that was fetched by itself is not a change to ask about.
    @ObservationIgnored private var iconEdited = false

    /// Whether the user changed something that is not saved.
    public var hasChanges: Bool { iconEdited || Self.comparable(document) != Self.comparable(original) }

    /// The parts the form can change. Fields write an empty text or list where there was none, which is no change.
    private static func comparable(_ document: JSONValue) -> [String: JSONValue] {
        guard case .object(var parts) = document else { return [:] }
        parts["icon"] = nil
        if case .object(var fields)? = parts.removeValue(forKey: "fields") {
            if case .array(let urls)? = fields["urls"] { fields["urls"] = .array(urls.compactMap { $0["url"] }) }
            for (key, value) in fields { parts["fields.\(key)"] = value }
        }
        return parts.filter { $0.value != .null && $0.value != .string("") && $0.value != .array([]) }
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
    /// The vault the item is saved in, `nil` for Personal (ADR 0031).
    public var vaultId: String? {
        get { document["vault_id"]?.stringValue }
        set {
            guard case .object(var doc) = document else { return }
            doc["vault_id"] = newValue.map(JSONValue.string)
            document = .object(doc)
        }
    }
    /// The item's tags (plain strings, vault-core: at most 20 of 1 to 50 characters).
    public var tags: [String] {
        if case .array(let list)? = document["tags"] { return list.compactMap(\.stringValue) }
        return []
    }
    public static let maxTags = 20
    public static let maxTagLength = 50

    /// Adds a tag: trimmed, not empty, not a duplicate (case-insensitive), within the limits. Returns
    /// whether it was added.
    @discardableResult
    public func addTag(_ raw: String) -> Bool {
        let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = tags
        guard !tag.isEmpty, tag.count <= Self.maxTagLength, current.count < Self.maxTags,
              !current.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else { return false }
        set("tags", .array((current + [tag]).map(JSONValue.string)))
        return true
    }

    public func removeTag(_ tag: String) {
        set("tags", .array(tags.filter { $0 != tag }.map(JSONValue.string)))
    }

    /// The first website of a login; saving writes it as the only one.
    public var url: String {
        get {
            if case .array(let urls)? = document["fields"]?["urls"], let first = urls.first { return first["url"]?.stringValue ?? "" }
            return ""
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespaces)
            let changed = trimmed != url
            setFieldValue("urls", trimmed.isEmpty ? .array([]) : .array([.object(["url": .string(trimmed), "label": .string("website")])]))
            if changed { websiteChanged() }
        }
    }
    // MARK: one-time password (screens.md §3.9, R-ITEM-5)

    /// The one message shown for any one-time password input that cannot be used. It never contains
    /// the input, and it does not say which part was wrong.
    public static let totpInvalidMessage = "That isn't a valid one-time password link or secret."
    public static let totpAlgorithms = ["SHA1", "SHA256", "SHA512"]

    /// The current code of the configuration being edited, so the user can check it before saving.
    /// Refreshed by `refreshTotpPreview(at:)` (the view calls it every second).
    public private(set) var totpPreview: TotpCode?
    /// Set when the last attempt to add a one-time password failed; cleared by the next attempt.
    public private(set) var totpMessage: String?

    private var totpConfig: [String: JSONValue]? {
        if case .object(let config)? = document["fields"]?["totp"] { return config }
        return nil
    }
    public var hasTotp: Bool { totpConfig != nil }
    /// The base32 secret (concealed in the detail view; the editor needs it only for the preview).
    public var totpSecret: String { totpConfig?["secret"]?.stringValue ?? "" }
    public var totpAlgorithm: String {
        get { totpConfig?["algorithm"]?.stringValue ?? "SHA1" }
        set { if Self.totpAlgorithms.contains(newValue) { setTotpValue("algorithm", .string(newValue)) } }
    }
    public var totpDigits: Int {
        get { totpConfig?["digits"]?.intValue ?? 6 }
        set { setTotpValue("digits", .number(Double(min(max(newValue, 6), 8)))) }
    }
    public var totpPeriod: Int {
        get { totpConfig?["period"]?.intValue ?? 30 }
        set { setTotpValue("period", .number(Double(min(max(newValue, 15), 120)))) }
    }
    public var totpIssuer: String {
        get { totpConfig?["issuer"]?.stringValue ?? "" }
        set { setTotpValue("issuer", newValue.isEmpty ? nil : .string(newValue)) }
    }
    public var totpAccount: String {
        get { totpConfig?["account"]?.stringValue ?? "" }
        set { setTotpValue("account", newValue.isEmpty ? nil : .string(newValue)) }
    }

    /// Adds a one-time password from text that is either an `otpauth://` link or a base32 secret.
    @discardableResult
    public func setTotp(from input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased().hasPrefix("otpauth://") ? setTotp(fromUri: trimmed) : setTotp(secretText: trimmed)
    }

    /// Adds a one-time password from an `otpauth://totp/` link (the core parses and validates it).
    @discardableResult
    public func setTotp(fromUri uri: String) -> Bool {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = try? app.tools.parseOtpauth(trimmed), case .object(var config) = parsed,
            config["secret"]?.stringValue?.isEmpty == false
        else { return failTotp() }
        config = config.filter { $0.value != .null }
        return adopt(config)
    }

    /// Adds a one-time password from a typed secret: spaces, dashes and case do not matter.
    @discardableResult
    public func setTotp(secretText: String) -> Bool {
        var secret = String(secretText.uppercased().filter { !$0.isWhitespace && $0 != "-" })
        while secret.hasSuffix("=") { secret.removeLast() }
        let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        guard secret.count >= 8, secret.allSatisfy({ alphabet.contains($0) }) else { return failTotp() }
        return adopt([
            "secret": .string(secret), "algorithm": .string("SHA1"), "digits": .number(6), "period": .number(30),
        ])
    }

    /// Takes decoded QR codes: the first one that is a usable otpauth link wins.
    @discardableResult
    public func setTotp(fromScanned codes: [String]) -> Bool {
        for code in codes where code.lowercased().hasPrefix("otpauth://") {
            if setTotp(fromUri: code) { return true }
        }
        return failTotp()
    }

    public func removeTotp() {
        guard case .object(var doc) = document, case .object(var fields)? = doc["fields"] else { return }
        fields["totp"] = nil
        doc["fields"] = .object(fields)
        document = .object(doc)
        totpPreview = nil
        totpMessage = nil
    }

    /// Recomputes the code shown while editing; `nil` when the settings are not usable.
    public func refreshTotpPreview(at date: Date = Date()) {
        guard let config = totpConfig, let text = try? JSONValue.object(config).jsonText() else {
            totpPreview = nil
            return
        }
        totpPreview = try? app.tools.totpPreview(configJSON: text, at: date)
    }

    private func adopt(_ config: [String: JSONValue]) -> Bool {
        guard let text = try? JSONValue.object(config).jsonText(), (try? app.tools.totpPreview(configJSON: text, at: Date())) != nil
        else { return failTotp() }
        setFieldValue("totp", .object(config))
        totpMessage = nil
        refreshTotpPreview()
        return true
    }

    private func failTotp() -> Bool {
        totpMessage = Self.totpInvalidMessage
        return false
    }

    private func setTotpValue(_ key: String, _ value: JSONValue?) {
        guard var config = totpConfig else { return }
        config[key] = value
        setFieldValue("totp", .object(config))
        refreshTotpPreview()
    }

    // MARK: icon (screens.md §3.9, ADR 0026)

    public enum IconState: Sendable, Equatable {
        case idle
        case fetching
        case failed(String)
    }

    public private(set) var iconState: IconState = .idle
    public static let iconNoWebsiteMessage = "Enter a website address first."
    public static let iconNotFoundMessage = "No icon found for this website."
    public static let iconUnreachableMessage = "Couldn't reach the website."
    public static let iconTooLargeMessage = "That website's icon is too large."
    public static let iconNotAnImageMessage = "That file isn't an image UrKey can use."

    /// The item's icon as PNG, if it has one.
    public var iconPNG: Data? {
        guard case .object(let icon)? = document["icon"], let text = icon["png"]?.stringValue else { return nil }
        return Data(base64Encoded: text)
    }
    /// The icon as base64, for display.
    public var iconBase64: String? { document["icon"]?["png"]?.stringValue }
    /// Whether the icon was fetched from a site or chosen by the user.
    public var iconSource: String? { document["icon"]?["source"]?.stringValue }
    /// "Fetch icon" needs a website that can be fetched.
    public var canFetchIcon: Bool { IconFetcher.websiteURL(from: url) != nil && iconState != .fetching }

    /// Fetches the icon of the first website. The only network access of the editor, and only when
    /// the user asks. Changing the website later never refetches.
    public func fetchIcon() async {
        guard iconState != .fetching else { return }
        guard IconFetcher.websiteURL(from: url) != nil else { return iconState = .failed(Self.iconNoWebsiteMessage) }
        iconState = .fetching
        attemptedWebsites.insert(url)   // the automatic fetch does not repeat what the user asked for
        do {
            let icon = try await app.iconFetcher.fetchIcon(forWebsite: url)
            guard case .object = document else { return }  // discarded meanwhile
            setIcon(png: icon.png, source: "fetched", from: icon.origin)
            iconState = .idle
        } catch let failure as IconFetchError {
            iconState = .failed(Self.message(for: failure))
        } catch {
            iconState = .failed(Self.iconUnreachableMessage)
        }
    }

    /// Uses an image the user picked: decoded and normalised on this device. Rejects non-images.
    @discardableResult
    public func setCustomIcon(imageData: Data) -> Bool {
        guard let png = IconNormalizer.normalize(imageData) else {
            iconState = .failed(Self.iconNotAnImageMessage)
            return false
        }
        setIcon(png: png, source: "custom", from: nil)
        iconEdited = true
        iconState = .idle
        return true
    }

    public func removeIcon() {
        guard case .object(var doc) = document else { return }
        doc["icon"] = nil
        document = .object(doc)
        iconState = .idle
        iconRemoved = true
        iconEdited = true
    }

    private func setIcon(png: Data, source: String, from origin: String?, id: String? = nil) {
        var icon: [String: JSONValue] = ["png": .string(png.base64EncodedString()), "source": .string(source)]
        if let origin { icon["fetched_from"] = .string(origin) }
        if let id { icon["id"] = .string(id) }
        set("icon", .object(icon))
        iconRemoved = false
    }

    /// Whether `id` is a well-formed built-in icon id (at most 40 characters of a-z, 0-9, `.` and `-`).
    public nonisolated static func isValidBuiltinIconId(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 40 && id.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 46 || $0 == 45 }
    }

    /// Uses a built-in icon: drawn once on this device, normalised like any image, stored with
    /// `source = "builtin"` and its id. No network.
    @discardableResult
    public func setBuiltinIcon(id: String) -> Bool {
        guard Self.isValidBuiltinIconId(id), let drawn = app.builtinIconRenderer?.png(forIcon: id),
            let png = IconNormalizer.normalize(drawn)
        else {
            iconState = .failed(Self.iconNotAnImageMessage)
            return false
        }
        setIcon(png: png, source: "builtin", from: nil, id: id)
        iconEdited = true
        iconState = .idle
        return true
    }

    /// The icon was fetched before, so the menu says "Refresh from website".
    public var iconWasFetched: Bool { iconSource == "fetched" }
    /// True once the user removed the icon in this editing session (no automatic fetch then).
    public private(set) var iconRemoved = false

    private static func message(for error: IconFetchError) -> String {
        switch error {
        case .noWebsite: iconNoWebsiteMessage
        case .unreachable: iconUnreachableMessage
        case .noIconFound: iconNotFoundMessage
        case .tooLarge: iconTooLargeMessage
        }
    }

    // MARK: automatic icon while editing (ADR 0026)

    /// How long the website field must stay unchanged before the automatic fetch runs.
    public nonisolated static let autoIconDelay: Duration = .seconds(3)

    /// The debounce timer and the fetch it leads to; tests await it.
    public private(set) var iconWork: Task<Void, Never>?
    private var attemptedWebsites: Set<String> = []
    private var iconWorkFinished = false

    /// Called whenever the website changes (the `url` setter). Every change restarts a 3 s timer; when it
    /// runs out, one fetch attempt is made for that value, and the result goes to the editor's in-memory
    /// icon only. Nothing is written to the vault by it: Save keeps the icon, Cancel drops it.
    func websiteChanged() {
        iconWork?.cancel()
        guard !iconWorkFinished, app.settings.autoFetchIcons, type == "login" else { return }
        let website = url
        iconWork = Task { [weak self] in
            guard let self else { return }
            do { try await app.clock.sleep(for: Self.autoIconDelay) } catch { return }
            await runAutoFetch(website: website)
        }
    }

    private func runAutoFetch(website: String) async {
        guard !iconWorkFinished, !Task.isCancelled, url == website, IconFetcher.websiteURL(from: website) != nil,
            app.settings.autoFetchIcons, iconState != .fetching, !iconRemoved,
            iconSource == nil || iconSource == "fetched",
            attemptedWebsites.insert(website).inserted
        else { return }
        iconState = .fetching
        let result = try? await app.iconFetcher.fetchIcon(forWebsite: website)
        // Stale results are dropped: the website changed again, the editor was saved or closed, or the
        // user chose or removed an icon while the site was being asked.
        guard !iconWorkFinished, !Task.isCancelled, url == website, !iconRemoved,
            iconSource == nil || iconSource == "fetched", case .object = document
        else {
            if iconState == .fetching { iconState = .idle }
            return
        }
        if let result { setIcon(png: result.png, source: "fetched", from: result.origin) }
        iconState = .idle   // a failure is silent; the letter tile stays
    }

    /// Stops pending and running automatic work (saved or discarded).
    func finishIconWork() {
        iconWorkFinished = true
        iconWork?.cancel()
        iconWork = nil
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
            finishIconWork()
            await onSaved(saved)
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    func discard() {
        finishIconWork()
        document = .null
        totpPreview = nil
        totpMessage = nil
    }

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


extension ConcealedField {
    /// What a lock screen may say about a copy of this field.
    var copiedKind: CopiedKind {
        switch self {
        case .password, .passwordHistory: .password
        default: .other
        }
    }
}
