import Foundation
import Observation
import UrkeyKit

// The macOS menu bar extra's model (docs/ux/menu-bar-quick-access.md). Platform-neutral Swift so it is
// unit tested with fakes; the app target supplies the system pieces behind the protocols below.

/// The global shortcuts offered for Quick Access. Off is `nil` (the default). Carbon key codes live in
/// the app target's registrar, so this stays free of platform headers.
public enum QuickAccessHotkey: String, CaseIterable, Sendable, Equatable {
    case optionCommandBackslash

    /// The saved choice. The two earlier presets were ⌃⌥Space, which macOS uses to switch the keyboard language, and ⌘⇧\,
    /// Safari's tab overview: whoever chose one has this one now (owner, 2026-12-30).
    init?(saved: String) {
        switch saved {
        case Self.optionCommandBackslash.rawValue, "controlOptionSpace", "commandShiftBackslash": self = .optionCommandBackslash
        default: return nil
        }
    }

    /// What Settings shows and VoiceOver reads.
    public var title: String {
        switch self {
        case .optionCommandBackslash: "⌥⌘\\"
        }
    }
}

/// Registers one system-wide hotkey. The real one uses Carbon's `RegisterEventHotKey` (no Accessibility
/// permission needed, works in the sandbox).
@MainActor
public protocol GlobalHotkeyRegistering: AnyObject {
    /// Registers `hotkey`, replacing any earlier registration. Throws if the system refuses (taken).
    func register(_ hotkey: QuickAccessHotkey, handler: @escaping @MainActor () -> Void) throws
    func unregister()
}

/// Opens a URL in the default browser (`NSWorkspace`).
@MainActor
public protocol URLOpening: AnyObject {
    func open(_ url: URL)
}

/// "Open UrKey at login" (`SMAppService.mainApp`). The system is the source of truth, not our settings.
@MainActor
public protocol LoginItemControlling: AnyObject {
    var isEnabled: Bool { get }
    func setEnabled(_ on: Bool) throws
}

/// One result row: summary data only (title, username or host, flags). It never holds a concealed value.
public struct MenuBarRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// The username if the item has one in its summary, else the host.
    public let detail: String
    /// The website's host, shown where there is room for it beside the username. Empty if `detail` is the host already.
    public var host = ""
    /// What there is to copy: a button each.
    public let hasUsername: Bool
    public let hasPassword: Bool
    public let hasTotp: Bool
    /// The summary has a host, so "Open Website" is worth offering (the URL itself is read on demand).
    public let hasWebsite: Bool
    /// Base64 PNG of the item's icon, if it has one (ADR 0026).
    public var iconPng: String?
}

/// What a row's buttons copy.
public enum MenuBarField: Equatable, Sendable {
    case username, password, oneTimeCode

    var label: String {
        switch self {
        case .username: "Username"
        case .password: "Password"
        case .oneTimeCode: "One-time code"
        }
    }
}

public enum MenuBarState: Equatable, Sendable {
    /// The vault is locked: only the lock prompt is shown, never a search.
    case locked
    case unlocked
    /// No account to open yet (welcome, Emergency Kit, revoked, launching): the popover only offers the app.
    case unavailable
}

/// Why the popover is `.unavailable`, so it can name the next step.
public enum MenuBarSetupState: Equatable, Sendable {
    case notSetUp
    case emergencyKit
    /// This device was removed from the account.
    case removed
    /// Launching, or a saved vault that could not be opened: only the main window can say more.
    case other
}

@MainActor
@Observable
public final class MenuBarModel {
    /// The most matches shown for a query (arrow keys move through them).
    public nonisolated static let maxRows = 8
    /// How long the popover may stay out of focus before its query and results are dropped.
    public nonisolated static let idleClear: Duration = .seconds(30)
    /// How long a confirmation stays in the popover.
    nonisolated static let feedbackDuration: Duration = .seconds(3)

    public var query = ""
    public private(set) var rows: [MenuBarRow] = []
    /// The query `rows` answer. While it differs from `query` the search is still running, and no key may copy from the old rows.
    private var rowsQuery = ""
    /// The highlighted row (Return acts on it), or `nil`.
    public private(set) var selectedIndex: Int?
    /// A short confirmation or failure message, never a value ("Password copied · clears in 30 s").
    public private(set) var feedback: String?
    /// The login `feedback` is about, whose row shows it; `nil` for a failure or the generator.
    public private(set) var copiedRow: String?
    /// Which value of `copiedRow` it was, for the check on its button.
    public private(set) var copiedField: MenuBarField?
    /// `feedback` in short, for the row: the check is on the button of the value, so it need not be named.
    public var copiedNote: String? {
        guard let feedback, let copiedField else { return nil }
        return "Copied" + feedback.dropFirst("\(copiedField.label) copied".count)
    }
    public private(set) var isEnabled: Bool
    public private(set) var hotkey: QuickAccessHotkey?
    /// Why the shortcut or the login item could not be set (short, not secret).
    public private(set) var hotkeyError: String?
    public private(set) var loginItemError: String?
    public private(set) var opensAtLogin = false
    /// The password generator, while the popover shows it instead of the search. The one place a password stays in the
    /// popover: the user is looking at it. It goes with `discard()`.
    public private(set) var generator: GeneratorModel?
    /// The biometric to offer in the locked popover ("Unlock with Touch ID"), or `nil`.
    public var biometricOption: BiometricKind? { state == .locked ? lockModel.biometricOption : nil }

    /// Set by the app: shows the popover, or closes an open one (the hotkey's job). `nil` in tests that do not need it.
    public var presentPopover: (@MainActor () -> Void)?

    private unowned let app: AppModel
    private let opener: any URLOpening
    private let registrar: any GlobalHotkeyRegistering
    private let loginItem: any LoginItemControlling
    private let lockModel: LockModel
    private var generation = 0
    private var idleTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?

    public init(
        app: AppModel, opener: any URLOpening, registrar: any GlobalHotkeyRegistering,
        loginItem: any LoginItemControlling
    ) {
        self.app = app
        self.opener = opener
        self.registrar = registrar
        self.loginItem = loginItem
        self.lockModel = LockModel(app: app, isMenuBar: true)
        isEnabled = app.settings.menuBarEnabled
        hotkey = app.settings.quickAccessHotkey.flatMap(QuickAccessHotkey.init(saved:))
        opensAtLogin = loginItem.isEnabled
    }

    // MARK: state

    public var state: MenuBarState {
        switch app.phase {
        case .unlocked: app.vault == nil ? .unavailable : .unlocked
        case .locked: .locked
        default: .unavailable
        }
    }

    public var setupState: MenuBarSetupState {
        switch app.phase {
        case .welcome: app.launchError == nil ? .notSetUp : .other
        case .emergencyKit: .emergencyKit
        case .revoked: .removed
        default: .other
        }
    }

    // MARK: settings (menu-bar-quick-access.md §6)

    /// Applies the saved hotkey at launch.
    public func start() { applyHotkey() }

    public func setEnabled(_ on: Bool) {
        guard on != isEnabled else { return }
        isEnabled = on
        app.settings.menuBarEnabled = on
        if !on { discard() }
        applyHotkey()
    }

    public func setHotkey(_ choice: QuickAccessHotkey?) {
        hotkey = choice
        app.settings.quickAccessHotkey = choice?.rawValue
        applyHotkey()
    }

    /// The shortcut is registered only while the menu bar item is shown and a choice is saved.
    private func applyHotkey() {
        hotkeyError = nil
        guard isEnabled, let hotkey else { return registrar.unregister() }
        do {
            try registrar.register(hotkey) { [weak self] in self?.hotkeyPressed() }
        } catch {
            registrar.unregister()
            hotkeyError = "\(hotkey.title) is already used by another app or by macOS, so UrKey cannot use it."
        }
    }

    /// The shortcut fired: open the popover (locked, it shows the unlock prompt).
    func hotkeyPressed() {
        guard isEnabled else { return }
        presentPopover?()
    }

    public func setOpensAtLogin(_ on: Bool) {
        loginItemError = nil
        do {
            try loginItem.setEnabled(on)
        } catch {
            loginItemError = "UrKey could not be set to open at login in this build."
        }
        opensAtLogin = loginItem.isEnabled
    }

    // MARK: popover lifecycle

    /// The popover is the key window.
    public private(set) var isOpen = false

    /// The popover became the key window, or the app was locked while it is: stop the idle timer, show the first rows or
    /// wait for the finger. After an unlock the app model calls `refresh()`.
    public func popoverDidOpen() async {
        isOpen = true
        idleTask?.cancel()
        idleTask = nil
        switch state {
        case .unlocked: await refresh()
        case .locked:
            await lockModel.cameToFront()
            if !isOpen { lockModel.stopListening() }   // closed meanwhile
        case .unavailable: break
        }
    }

    /// The popover lost focus or closed: after `idleClear` the query and rows are dropped.
    public func popoverDidClose() {
        isOpen = false
        lockModel.stopListening()
        idleTask?.cancel()
        idleTask = Task { [weak self, clock = app.clock] in
            do { try await clock.sleep(for: Self.idleClear) } catch { return }
            self?.discard()
        }
    }

    /// Forgets the query, the rows and any message (lock, auto-lock, idle, menu bar turned off).
    public func discard() {
        generation += 1
        idleTask?.cancel()
        idleTask = nil
        feedbackTask?.cancel()
        feedbackTask = nil
        query = ""
        rows = []
        rowsQuery = ""
        selectedIndex = nil
        feedback = nil
        copiedRow = nil
        copiedField = nil
        closeGenerator()
    }

    // MARK: search

    /// The vault has no login at all, so there is nothing to search for.
    public var hasNoLogins: Bool { state == .unlocked && app.vault?.items.contains { $0.type == "login" } == false }

    /// The search for what is typed is done and found nothing.
    public var foundNothing: Bool { rows.isEmpty && rowsQuery == query && !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Rows for the current query: matches of the vault search. None before something is typed (owner, 2026-12-30), so no key acts
    /// on a login that is not shown. Logins only, summaries only. Does nothing unless unlocked.
    public func refresh() async {
        generation += 1
        let mine = generation, asked = query
        guard state == .unlocked, let vault = app.vault, let data = app.session?.data else {
            rows = []
            selectedIndex = nil
            return
        }
        guard !asked.trimmingCharacters(in: .whitespaces).isEmpty else {
            rows = []
            rowsQuery = asked
            selectedIndex = nil
            return
        }
        let ids: Set<String>
        do { ids = Set(try await data.search(asked)) } catch {
            guard mine == generation else { return }
            rows = []
            rowsQuery = asked
            selectedIndex = nil
            return
        }
        // Locked, cleared or overtaken while the search ran: its answer is dropped.
        guard mine == generation, state == .unlocked else { return }
        let shown = vault.items.filter { $0.type == "login" && ids.contains($0.id) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            .prefix(Self.maxRows)
        // The list does not say whether a login has a password; the item does, without the value.
        var withoutPassword: Set<String> = []
        for item in shown where (try? await data.item(item.id))?.fields?["has_password"] == .bool(false) { withoutPassword.insert(item.id) }
        guard mine == generation, state == .unlocked else { return }
        rows = shown.map { Self.row($0, hasPassword: !withoutPassword.contains($0.id)) }
        rowsQuery = asked
        selectedIndex = rows.isEmpty ? nil : 0
    }

    private static func row(_ item: ItemSummary, hasPassword: Bool) -> MenuBarRow {
        MenuBarRow(
            id: item.id, title: item.title, detail: item.subtitle.isEmpty ? item.host : item.subtitle, host: item.subtitle.isEmpty ? "" : item.host,
            hasUsername: !item.subtitle.isEmpty, hasPassword: hasPassword, hasTotp: item.hasTotp, hasWebsite: !item.host.isEmpty, iconPng: item.iconPng)
    }

    public func moveSelection(by step: Int) {
        guard !rows.isEmpty else { return selectedIndex = nil }
        let current = selectedIndex ?? (step > 0 ? -1 : rows.count)
        selectedIndex = min(max(current + step, 0), rows.count - 1)
    }

    /// The highlighted row of what is typed now. Return can be faster than the search: the rows still on screen are then for
    /// an older query, and copying from them would copy the password of another login.
    private func highlightedRow() async -> MenuBarRow? {
        // More than once only if the search started by typing overtakes this one.
        for _ in 0..<3 where rowsQuery != query { await refresh() }
        guard rowsQuery == query, let index = selectedIndex, rows.indices.contains(index) else { return nil }
        return rows[index]
    }

    /// The highlighted row as it is on screen, for the list of keys.
    public var highlighted: MenuBarRow? { selectedIndex.flatMap { rows.indices.contains($0) ? rows[$0] : nil } }

    /// Return: copies the password of the highlighted row. Whether it did: the panel then closes, ready to paste.
    @discardableResult
    public func performPrimaryAction() async -> Bool {
        guard let row = await highlightedRow() else { return false }
        return await copyMain(row)
    }

    /// ⌘U and ⌘T: a value of the highlighted row. The panel stays open for the next one.
    public func copyFromHighlighted(_ field: MenuBarField) async {
        guard let row = await highlightedRow() else { return }
        let has = switch field {
        case .username: row.hasUsername
        case .password: row.hasPassword
        case .oneTimeCode: row.hasTotp
        }
        guard has else { return say("\(row.title) has no \(field.label.lowercased()).") }
        await copy(field, of: row.id)
    }

    /// Return or a click on a row: its password, or the username of a login without one. Whether it was copied.
    @discardableResult
    public func copyMain(_ row: MenuBarRow) async -> Bool {
        await copy(row.hasPassword ? .password : .username, of: row.id)
    }

    // MARK: actions on a row (each reveals on demand and drops the value at once)

    @discardableResult
    public func copy(_ field: MenuBarField, of id: String) async -> Bool {
        guard state == .unlocked, let data = app.session?.data else { return false }
        do {
            let value = switch field {
            case .username: try await data.reveal(id, .username)
            case .password: try await data.reveal(id, .password)
            case .oneTimeCode: try await data.totp(id, at: Date()).code
            }
            return finishCopy(value, field.label, row: id, field: field)
        } catch {
            say("\(field.label) could not be copied.")
            return false
        }
    }

    public func copyPassword(_ id: String) async { await copy(.password, of: id) }

    /// The only place a value is used: straight into the clipboard service, never stored here. A lock
    /// that happened while the value was being read wins (the clipboard was already cleared for it).
    @discardableResult
    private func finishCopy(_ value: String, _ label: String, row: String? = nil, field: MenuBarField? = nil) -> Bool {
        guard state == .unlocked else { return false }
        let receipt = app.clipboard.copy(value)
        say("\(label) copied · clears in \(receipt.clearsIn.components.seconds) s", row: row, field: field)
        return true
    }

    // MARK: password generator

    public func openGenerator() {
        guard state == .unlocked, generator == nil, let vault = app.vault else { return }
        let model = vault.generatorModel()
        model.generate()
        generator = model
    }

    public func closeGenerator() {
        generator?.clear()
        generator = nil
    }

    public func copyGenerated() {
        guard let generator, let value = generator.value else { return }
        finishCopy(value, generator.kind == .password ? "Password" : "Passphrase")
    }

    /// Opens the item in the main window through the vault's single open-item slot. The view brings
    /// the window forward. Returns whether there was an item to open.
    @discardableResult
    public func openInApp(_ id: String) async -> Bool {
        guard state == .unlocked, let vault = app.vault else { return false }
        vault.filter = .all
        await vault.select(id)
        return vault.detail?.id == id
    }

    /// Opens the item's stored website. Only an `http` or `https` URL is opened.
    public func openWebsite(_ id: String) async {
        guard state == .unlocked, let data = app.session?.data else { return }
        guard let detail = try? await data.item(id), state == .unlocked else { return say("No website to open.") }
        var raw: String?
        if case .array(let urls)? = detail.fields?["urls"] { raw = urls.first?["url"]?.stringValue }
        guard let url = raw.flatMap(Self.safeWebURL) else { return say("No website to open.") }
        opener.open(url)
    }

    /// `http` and `https` URLs with a host; anything else (`file:`, `javascript:`, app schemes) is refused.
    public nonisolated static func safeWebURL(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }

    public func lockNow() { app.lock() }

    // MARK: locked popover

    /// Whether the locked popover can offer biometrics (the lock screen's own check).
    public func refreshBiometrics() async {
        guard state == .locked else { return }
        await lockModel.refreshBiometrics()
    }

    /// The panel shows the fingerprint; `touchIDSurface` is there while the sensor waits.
    public var asksForTouchID: Bool { lockModel.asksForTouchID }
    public var touchIDSurface: BiometricSurface? { lockModel.surface }

    /// The Mac is locked or asleep: the finger is not for the panel.
    public func stopListening() { lockModel.stopListening() }

    public var needsTouchIDRetry: Bool { lockModel.needsRetry }

    /// "Unlock with Touch ID", after the finger was not recognised. The master password is never typed here.
    public func askForTouchID() {
        guard state == .locked else { return }
        lockModel.askForTouchID()
    }

    /// "Use master password": the main window, which then shows the field and not the fingerprint.
    public func usePassword() {
        guard state == .locked else { return }
        lockModel.usePassword()
    }

    // MARK: feedback

    private func say(_ text: String, row: String? = nil, field: MenuBarField? = nil) {
        feedback = text
        copiedRow = row
        copiedField = field
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self, clock = app.clock] in
            do { try await clock.sleep(for: Self.feedbackDuration) } catch { return }
            self?.feedback = nil
            self?.copiedRow = nil
            self?.copiedField = nil
        }
    }
}
