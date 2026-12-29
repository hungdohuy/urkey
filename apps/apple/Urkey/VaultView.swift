import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// The fixed title of a category, for navigation titles, window titles and menus. Never a tag name or
/// an item title: those are decrypted text (native-ui-refresh.md §3.8), so any tag is "Tagged".
extension ItemFilter {
    var fixedTitle: String {
        switch self {
        case .all: "All items"
        case .favorites: "Favorites"
        case .type("login"): "Logins"
        case .type("note"): "Secure Notes"
        case .type("ssh_key"): "SSH Keys"
        case .type: "Items"
        case .tag: "Tagged"
        case .needsAttention: "Needs Attention"
        }
    }
}

extension ItemFilter {
    /// The empty state of a type category (Logins, Secure Notes, SSH Keys): picture and title.
    var typeEmpty: (art: Illustration.Kind, title: String)? {
        switch self {
        case .type("login"): (.typeLogin, "No logins yet")
        case .type("note"): (.typeNote, "No secure notes yet")
        case .type("ssh_key"): (.typeSSH, "No SSH keys yet")
        default: nil
        }
    }
}

#if os(macOS)
/// Menu-bar actions that need the focused window's view state (focus the search field, open Needs
/// attention). Published with `focusedSceneValue`, read by `VaultCommands` (toolbars.md › Desktop:
/// every toolbar command is also a menu command).
extension FocusedValues {
    @Entry var findItems: (() -> Void)?
    @Entry var showAttention: (() -> Void)?
}

/// The unlocked app (screens.md §3.6 to §3.9): sidebar, item list, and the open item or editor.
/// (The iOS version is `iOS/VaultTab.swift`.) The window title is the fixed category name and the
/// subtitle the sync state, never decrypted text (native-ui-refresh.md §7).
struct VaultView: View {
    @Environment(AppModel.self) private var app
    @Bindable var vault: VaultModel
    @State private var showConflicts = false
    @State private var selection: String?
    /// The sidebar is made anew when the page changes: keep the keyboard in it when the change came from there.
    @State private var sidebarKeepsFocus = false

    var body: some View {
        // The generator is one page beside the sidebar, the items are a list and a detail.
        Group {
            if vault.showsGenerator {
                NavigationSplitView {
                    sidebar
                } detail: {
                    GeneratorPage(vault: vault)
                        .navigationTitle("Generator")
                        .navigationSubtitle(app.syncState.message)
                }
            } else {
                items
            }
        }
        .accessibilityIdentifier("vault.root")
        .focusedSceneValue(\.showAttention, { if !vault.conflicts.isEmpty { showConflicts = true } })
        // Three glass groups (toolbars.md › Item groupings): New, then Sort and Needs attention, then Lock.
        // The search field is the list column's `searchable`, at the trailing edge.
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Login", icon: .login) { vault.newItem(type: "login") }.accessibilityIdentifier("new.login")
                    Button("Secure Note", icon: .note) { vault.newItem(type: "note") }.accessibilityIdentifier("new.note")
                    Button("SSH Key", icon: .ssh) { vault.newItem(type: "ssh_key") }.accessibilityIdentifier("new.ssh")
                } label: {
                    Label("New", icon: .add).labelStyle(.titleAndIcon)
                }
                // The one main action of the window: words and the accent colour, as on the web.
                .menuStyle(.button).buttonStyle(.borderedProminent).tint(Theme.accent).menuIndicator(.hidden)
                .help("New item")
                .accessibilityLabel("New item")
                .accessibilityIdentifier("toolbar.new")
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItemGroup(placement: .primaryAction) {
                if !vault.showsGenerator {
                    Menu {
                        Picker("Sort by", selection: $vault.sort) {
                            Text("Title").tag(SortOrder.title)
                            Text("Recently edited").tag(SortOrder.recentlyUpdated)
                        }
                    } label: {
                        Label("Sort", icon: .sort)
                    }
                    .help("Sort items")
                    .accessibilityIdentifier("toolbar.sort")
                }
                if !vault.conflicts.isEmpty {
                    Button { showConflicts = true } label: {
                        Label("Needs attention", icon: .warning)
                    }
                    .help("Needs attention")
                    .accessibilityIdentifier("toolbar.attention")
                }
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button { app.lock() } label: { Label("Lock", icon: .lock) }
                    .help("Lock UrKey (⌘L)")
                    .accessibilityIdentifier("toolbar.lock")
            }
        }
        .sheet(isPresented: $showConflicts) { AttentionView(model: vault.conflictModel(), items: vault.items) }
    }

    private var items: some View {
        NavigationSplitView {
            sidebar
        } content: {
            // The query stays in the vault while the generator is shown, so the search field starts with it.
            ItemListView(vault: vault, selection: $selection, initialQuery: vault.query)
                .safeAreaInset(edge: .top, spacing: 0) { BackupReminder() }
                .navigationTitle(vault.filter.fixedTitle)
                .navigationSubtitle(app.syncState.message)
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 400)
        } detail: {
            DetailPane(vault: vault)
                .navigationSplitViewColumnWidth(min: 320, ideal: 420)
        }
    }

    private var sidebar: some View {
        SidebarView(vault: vault, keepsFocus: $sidebarKeepsFocus)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
    }
}

/// The generator on its own page (screens.md §3.11). The value is dropped when the page is left or the app locks.
private struct GeneratorPage: View {
    @State private var model: GeneratorModel

    init(vault: VaultModel) { _model = State(initialValue: vault.generatorModel()) }

    var body: some View {
        FieldCard { GeneratorView(model: model).padding(Theme.space1) }
            .frame(width: 400)
            .padding(.top, Theme.space6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityIdentifier("generator.page")
            .onDisappear { model.clear() }
    }
}

/// Sidebar: categories, tags, needs attention, the generator; the sync state and the version sit in a bottom bar (screens.md §3.6).
/// Settings is in the app menu (⌘,), not a button here (native-ui-refresh.md A12).
struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Bindable var vault: VaultModel

    @Binding var keepsFocus: Bool
    @FocusState private var focused: Bool
    @State private var question: VaultQuestion?

    private enum Page: Hashable {
        case items(ItemFilter)
        case generator
    }

    /// Clearing the selection keeps the current page.
    private var page: Binding<Page?> {
        Binding(get: { vault.showsGenerator ? .generator : .items(vault.filter) }, set: { page in
            let before = vault.showsGenerator
            switch page {
            case .items(let filter): vault.filter = filter
            case .generator: vault.showGenerator()
            case nil: return
            }
            if vault.showsGenerator != before { keepsFocus = focused }
        })
    }

    var body: some View {
        List(selection: page) {
            Text("UrKey")
                .font(.headline)
                .selectionDisabled()
                .accessibilityIdentifier("vault.title")
            VaultSwitcher(vault: vault, question: $question).selectionDisabled()
            Section {
                row("All items", .allItems, .all)
                row("Favorites", .favorite, .favorites)
                row("Logins", .login, .type("login"))
                row("Secure Notes", .note, .type("note"))
                row("SSH Keys", .ssh, .type("ssh_key"))
            }
            if !vault.tags.isEmpty {
                Section("Tags") {
                    ForEach(vault.tags, id: \.self) { row($0, .tag, .tag($0)) }
                }
            }
            if !vault.conflicts.isEmpty {
                Section {
                    row("Needs attention (\(vault.conflicts.count))", .warning, .needsAttention)
                }
            }
            Section("Tools") {
                Label("Generator", icon: .generate).tag(Page.generator)
                    .accessibilityIdentifier("sidebar.Generator")
            }
        }
        .listStyle(.sidebar)
        .vaultQuestions($question, vault: vault)
        .focused($focused)
        .onAppear {
            if keepsFocus { focused = true }
            keepsFocus = false
        }
        .safeAreaBar(edge: .bottom, alignment: .leading) {
            HStack(spacing: Theme.space2) {
                SyncIndicator(state: app.syncState)
                Spacer(minLength: 0)
                Text(verbatim: "v\(AppVersion.short)").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
                    .help("UrKey \(AppVersion.short) (\(AppVersion.build))")
                    .accessibilityLabel("Version \(AppVersion.short)")
                    .accessibilityIdentifier("sidebar.version")
            }
            .padding(.horizontal, Theme.space3).padding(.vertical, Theme.space2)
        }
    }

    private func row(_ title: String, _ icon: AppIcon, _ filter: ItemFilter) -> some View {
        Label(title, icon: icon).tag(Page.items(filter))
            .accessibilityIdentifier("sidebar.\(title)")
    }
}

/// The chosen vault, as a button that opens the list of them (ADR 0031).
private struct VaultSwitcher: View {
    let vault: VaultModel
    @Binding var question: VaultQuestion?

    var body: some View {
        Menu {
            VaultMenuItems(vault: vault, question: $question)
        } label: {
            HStack(spacing: Theme.space2) {
                // As large as the icons of the rows below, and in one line with them.
                Image(.vault).font(.title3).foregroundStyle(Theme.accent).frame(width: 18)
                Text(verbatim: vault.scopeName).fontWeight(.medium).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Image(.choose).font(.caption).foregroundStyle(Theme.text2)
            }
            .padding(.leading, 4).padding(.trailing, Theme.space2).padding(.vertical, 6)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .help("Choose a vault")
        .accessibilityLabel("Vault: \(vault.scopeName)")
        .accessibilityIdentifier("sidebar.vaults")
    }
}

#endif

/// The sync state as a dot and a few words (R-UX-3): never a spinner that hides the vault.
/// Offline and "update required" are tappable: a small popover explains them with the picture
/// (brand.md §5); the other states stay a plain line.
struct SyncIndicator: View {
    let state: SyncUIState
    @State private var showDetail = false

    var body: some View {
        if state.detail != nil {
            Button { showDetail = true } label: { line }
                .buttonStyle(.plain)
                .accessibilityHint("Shows details")
                .accessibilityIdentifier("sync.indicator")
                .popover(isPresented: $showDetail) { SyncStatusDetail(state: state).presentationCompactAdaptation(.popover) }
        } else {
            line.accessibilityIdentifier("sync.indicator")
        }
    }

    private var line: some View {
        HStack(spacing: Theme.space2) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(state.message).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch state {
        case .synced, .deviceOnly: Theme.ok
        case .syncing: Theme.accent
        case .offline, .needsAttention, .updateRequired, .unknownDevice: Theme.warn
        case .error: Theme.danger
        }
    }
}

/// The sync state as one coloured icon (the iPhone toolbar): green cloud with a check when synced, blue
/// while syncing, amber when offline or something needs attention, red on an error. Tapping it opens a
/// small popover with the words and, for offline and update-required, the picture. VoiceOver reads the
/// state, never colour alone.
struct SyncStatusButton: View {
    let state: SyncUIState
    @State private var showDetail = false

    var body: some View {
        Button { showDetail = true } label: {
            Image(symbol)
                .foregroundStyle(color)
                .symbolEffect(.pulse, isActive: isSyncing)
        }
        .accessibilityLabel("Sync status")
        .accessibilityValue(state.message)
        .accessibilityHint("Shows details")
        .accessibilityIdentifier("sync.indicator")
        .popover(isPresented: $showDetail) {
            Group {
                if state.detail != nil {
                    SyncStatusDetail(state: state)
                } else {
                    Label(state.message, icon: symbol)
                        .foregroundStyle(color)
                        .padding(Theme.space4)
                        .accessibilityIdentifier("sync.detail")
                }
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    private var isSyncing: Bool { if case .syncing = state { true } else { false } }

    private var symbol: AppIcon {
        switch state {
        case .synced: .synced
        case .deviceOnly: .deviceOnly
        case .syncing: .refresh
        case .offline: .notSynced
        case .needsAttention: .syncError
        case .updateRequired: .saveFile
        case .unknownDevice, .error: .syncError
        }
    }

    private var color: Color {
        switch state {
        case .synced, .deviceOnly: Theme.ok
        case .syncing: Theme.accent
        case .offline, .needsAttention, .updateRequired, .unknownDevice: Theme.warn
        case .error: Theme.danger
        }
    }
}

/// What the offline and update-required states mean, with their pictures. Shown in the sync
/// indicator's popover.
struct SyncStatusDetail: View {
    let state: SyncUIState

    var body: some View {
        if let detail = state.detail {
            VStack(spacing: Theme.space2) {
                Illustration(detail.art, size: 120)
                Text(detail.title).font(.headline).multilineTextAlignment(.center)
                Text(detail.text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.space4)
            .frame(width: 280)
            .accessibilityIdentifier("sync.detail")
        }
    }
}

extension SyncUIState {
    /// The explanation for the states that have a picture; `nil` for the others.
    var detail: (art: Illustration.Kind, title: String, text: String)? {
        switch self {
        case .offline(let pending):
            (.offline, "You're offline",
             pending == 0 ? "Changes are safe on this device and will sync later."
                 : "Changes are safe on this device. \(pending) will sync later.")
        case .updateRequired:
            (.update, "Update UrKey to keep syncing",
             "This version can't sync with your account any more. Your items stay on this device.")
        default: nil
        }
    }
}

/// The item list (screens.md §3.7). On the Mac it has the toolbar search field; on iOS search is its
/// own tab, and `header` (sync state, Needs attention, the tag filter) is the first section.
struct ItemListView<Header: View>: View {
    @Bindable var vault: VaultModel
    @Binding var selection: String?
    private let header: Header
    private let groupByType: Bool
    @State private var query: String
    /// The row whose "Delete" waits for an answer.
    @State private var deleting: String?
    #if os(macOS)
    @FocusState private var searchFocused: Bool
    #endif

    /// `initialQuery`: what the search field starts with, for a list that is made anew while a search is on.
    init(
        vault: VaultModel, selection: Binding<String?>, initialQuery: String = "", groupByType: Bool = false,
        @ViewBuilder header: () -> Header
    ) {
        self.vault = vault
        self.groupByType = groupByType
        _query = State(initialValue: initialQuery)
        _selection = selection
        self.header = header()
    }

    var body: some View {
        List(selection: $selection) {
            #if os(iOS)
            if Header.self != EmptyView.self { Section { header } }
            #endif
            #if os(iOS)
            if let groups {
                ForEach(groups, id: \.title) { group in
                    Section(group.title) { ForEach(group.items) { row($0) } }
                }
            } else {
                ForEach(vault.visibleItems) { row($0) }
            }
            #else
            ForEach(vault.visibleItems) { row($0) }
            #endif
        }
        .accessibilityIdentifier("item.list")
        #if os(macOS)
        .searchable(text: $query, placement: .toolbar, prompt: "Search")
        .searchFocused($searchFocused)
        .focusedSceneValue(\.findItems, { searchFocused = true })
        .onChange(of: query) { _, text in Task { try? await vault.search(text) } }
        #else
        .listStyle(.insetGrouped)
        #endif
        .onChange(of: selection) { _, id in
            if let id, id != vault.detail?.id, id != vault.editor?.id { Task { await vault.select(id) } }
        }
        // "Keep editing": the row that was tapped is not the open item, so go back to the one that is.
        .onChange(of: vault.asksToDiscard) { _, asks in if !asks, let editor = vault.editor { selection = editor.id } }
        .modifier(DeleteConfirmation(isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            if let id = deleting { Task { await vault.delete(id) } }
        })
        #if os(macOS)
        // The window was closed and reopened (menu bar "Open in UrKey"): show the open item as selected.
        .onAppear { selection = vault.detail?.id }
        #endif
        .onChange(of: vault.detail?.id) { _, id in
            // On iOS the row stays selected while an edit replaces the open item (clearing it would pop
            // the detail column); the vault view clears it when the user leaves the item.
            #if os(macOS)
            // Mirror the open item into the selection, but ignore the gap while another item is being
            // opened (detail is nil for a moment); clearing the selection then re-opened it in a loop.
            if let id { if id != selection { selection = id } }
            else if !vault.isOpening, vault.editor == nil, selection != nil { selection = nil }
            #else
            if let id, id != selection { selection = id }
            #endif
        }
        .overlay { emptyState }
    }

    private func row(_ item: ItemSummary) -> some View {
        ItemRow(item: item)
            .tag(item.id)
            .contextMenu {
                Button("Edit", icon: .edit) { Task { await vault.edit(item.id) } }
                if item.editable { MoveToVaultMenu(vault: vault, itemId: item.id) }
                Button("Delete", icon: .delete, role: .destructive) { deleting = item.id }
            }
            #if os(iOS)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // Not `role: .destructive`: that takes the row away before the question is answered.
                Button("Delete", icon: .delete) { deleting = item.id }.tint(Theme.danger)
                Button("Edit", icon: .edit) { Task { await vault.edit(item.id) } }.tint(Theme.accent)
            }
            #endif
    }

    /// Items grouped by type (Logins, Secure Notes, SSH Keys) when grouping is on and more than one type
    /// is showing; `nil` means one flat list. Order within a group is the list's own sort order.
    private var groups: [(title: String, items: [ItemSummary])]? {
        guard groupByType else { return nil }
        let items = vault.visibleItems
        let kinds: [(type: String, title: String)] = [("login", "Logins"), ("note", "Secure Notes"), ("ssh_key", "SSH Keys")]
        let grouped = kinds.map { kind in (title: kind.title, items: items.filter { $0.type == kind.type }) }
            .filter { !$0.items.isEmpty }
        let others = items.filter { item in !kinds.contains { $0.type == item.type } }
        let all = others.isEmpty ? grouped : grouped + [(title: "Other", items: others)]
        return all.count > 1 ? all : nil
    }

    @ViewBuilder private var emptyState: some View {
        if vault.visibleItems.isEmpty {
            #if os(iOS)
            if vault.items.isEmpty {
                ContentUnavailableView {
                    VStack(spacing: Theme.space3) {
                        Illustration(.emptyVault)
                        Text("Add your first login").font(.title2.bold())
                            .accessibilityIdentifier("list.empty")
                    }
                } description: {
                    Text("Tap + to add one, or import an SSH key.")
                } actions: {
                    Button("New login") { vault.newItem(type: "login") }
                }
            } else if let empty = vault.filter.typeEmpty {
                ContentUnavailableView {
                    VStack(spacing: Theme.space3) {
                        Illustration(empty.art, size: 96)
                        Text(empty.title).font(.title2.bold()).accessibilityIdentifier("list.emptyType")
                    }
                }
            } else {
                ContentUnavailableView("Nothing here yet", image: AppIcon.empty.asset)
            }
            #else
            VStack(spacing: Theme.space2) {
                if !query.isEmpty {
                    Illustration(.noResults, size: 128)
                    Text("No items match “\(query)”").font(.headline)
                        .accessibilityIdentifier("list.noResults")
                } else if vault.items.isEmpty {
                    Illustration(.emptyVault)
                    Text("Add your first login").font(.headline).accessibilityIdentifier("list.empty")
                    Text("Use + New in the toolbar, or import an SSH key.").font(.callout).foregroundStyle(.secondary)
                } else if let empty = vault.filter.typeEmpty {
                    Illustration(empty.art, size: 96)
                    Text(empty.title).font(.headline).accessibilityIdentifier("list.emptyType")
                } else {
                    Text("Nothing here yet").font(.headline)
                }
            }
            .multilineTextAlignment(.center)
            .padding(Theme.space6)
            .foregroundStyle(.secondary)
            #endif
        }
    }
}

extension ItemListView where Header == EmptyView {
    init(vault: VaultModel, selection: Binding<String?>, initialQuery: String = "") {
        self.init(vault: vault, selection: selection, initialQuery: initialQuery) { EmptyView() }
    }
}

struct ItemRow: View {
    let item: ItemSummary

    var body: some View {
        HStack(spacing: Theme.space3) {
            TypeTile(kind: ItemKind(item.type), iconPNG: item.iconPng, letterTitle: item.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.medium)).lineLimit(2)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if item.conflict {
                Image(.warning, label: "Needs attention").foregroundStyle(Theme.warn)
            } else if item.pending {
                Image(.notSynced, label: "Not synced yet").font(.footnote).foregroundStyle(.secondary)
            }
            if item.favorite { Image(.favoriteOn, label: "Favorite").foregroundStyle(Theme.warn) }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("item.\(item.title)")
    }
}

/// The right pane: the editor, the open item, or an empty state.
struct DetailPane: View {
    @Bindable var vault: VaultModel

    var body: some View {
        if let editor = vault.editor {
            ItemEditorView(editor: editor, vault: vault)
        } else if let detail = vault.detail {
            ItemDetailView(detail: detail, vault: vault)
                .id(detail.id)
        } else {
            VStack(spacing: Theme.space2) {
                Illustration(.selectItem, size: 160)
                Text("Select an item").font(.headline).foregroundStyle(.secondary)
                Text("Your vault is unlocked.").font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("detail.empty")
        }
    }
}
