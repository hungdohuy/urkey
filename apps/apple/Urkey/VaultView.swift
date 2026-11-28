import SwiftUI
import UrkeyAppModel
import UrkeyKit

#if os(macOS)
/// The unlocked app (screens.md §3.6 to §3.9): sidebar, item list, and the open item or editor.
/// (The iOS version is `iOS/IOSVaultView.swift`.)
struct VaultView: View {
    @Environment(AppModel.self) private var app
    @Bindable var vault: VaultModel
    @State private var showConflicts = false
    @State private var selection: String?

    var body: some View {
        NavigationSplitView {
            SidebarView(vault: vault)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } content: {
            ItemListView(vault: vault, selection: $selection)
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 400)
        } detail: {
            DetailPane(vault: vault)
        }
        .accessibilityIdentifier("vault.root")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Login") { vault.newItem(type: "login") }.accessibilityIdentifier("new.login")
                    Button("Secure Note") { vault.newItem(type: "note") }.accessibilityIdentifier("new.note")
                    Button("SSH Key") { vault.newItem(type: "ssh_key") }.accessibilityIdentifier("new.ssh")
                } label: {
                    Label("New", systemImage: "plus")
                }
                .accessibilityIdentifier("toolbar.new")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Sort by", selection: $vault.sort) {
                        Text("Title").tag(SortOrder.title)
                        Text("Recently edited").tag(SortOrder.recentlyUpdated)
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
                .accessibilityIdentifier("toolbar.sort")
            }
            if !vault.conflicts.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button { showConflicts = true } label: {
                        Label("Needs attention", systemImage: "exclamationmark.triangle.fill")
                    }
                    .accessibilityIdentifier("toolbar.attention")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { app.lock() } label: { Label("Lock", systemImage: "lock.fill") }
                    .help("Lock UrKey (⌘L)")
                    .accessibilityIdentifier("toolbar.lock")
            }
        }
        .sheet(isPresented: $showConflicts) { AttentionView(model: vault.conflictModel(), items: vault.items) }
    }
}

/// Sidebar: categories, tags, needs attention, then the sync state and Settings (screens.md §3.6).
struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Bindable var vault: VaultModel

    /// An optional selection (the only form iOS has); clearing it keeps the current filter.
    private var filterSelection: Binding<ItemFilter?> {
        Binding(get: { vault.filter }, set: { if let filter = $0 { vault.filter = filter } })
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: filterSelection) {
                HStack(spacing: Theme.space2) {
                    BrandMark(size: 20)
                    Text("UrKey")
                        .font(.headline).foregroundStyle(Theme.text1)
                        .accessibilityIdentifier("vault.title")
                }
                .selectionDisabled()
                Section {
                    row("All items", "tray.full", .all)
                    row("Favorites", "star", .favorites)
                    row("Logins", "person.crop.circle", .type("login"))
                    row("Secure Notes", "note.text", .type("note"))
                    row("SSH Keys", "terminal", .type("ssh_key"))
                }
                if !vault.tags.isEmpty {
                    Section("Tags") {
                        ForEach(vault.tags, id: \.self) { row($0, "tag", .tag($0)) }
                    }
                }
                if !vault.conflicts.isEmpty {
                    Section {
                        row("Needs attention (\(vault.conflicts.count))", "exclamationmark.triangle", .needsAttention)
                    }
                }
            }
            Divider()
            HStack {
                SyncIndicator(state: app.syncState)
                Spacer()
                #if os(macOS)
                SettingsLink { Image(systemName: "gearshape") }
                    .buttonStyle(.plain)
                    .help("Settings")
                    .accessibilityLabel("Settings")
                    .accessibilityIdentifier("sidebar.settings")
                #endif
            }
            .padding(Theme.space3)
        }
    }

    private func row(_ title: String, _ icon: String, _ filter: ItemFilter) -> some View {
        Label(title, systemImage: icon).tag(filter)
            .accessibilityIdentifier("sidebar.\(title)")
    }
}

#endif

/// The sync state as a dot and a few words (R-UX-3): never a spinner that hides the vault.
struct SyncIndicator: View {
    let state: SyncUIState

    var body: some View {
        HStack(spacing: Theme.space2) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(state.message).font(.caption).foregroundStyle(Theme.text2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sync.indicator")
    }

    private var color: Color {
        switch state {
        case .synced: Theme.ok
        case .syncing: Theme.accent
        case .offline, .needsAttention, .updateRequired, .unknownDevice: Theme.warn
        case .error: Theme.danger
        }
    }
}

/// The item list (screens.md §3.7). On the Mac it has the toolbar search field; on iOS search is its
/// own tab, and `header` (sync state, Needs attention, the tag filter) is the first section.
struct ItemListView<Header: View>: View {
    @Bindable var vault: VaultModel
    @Binding var selection: String?
    private let header: Header
    @State private var query = ""

    init(vault: VaultModel, selection: Binding<String?>, @ViewBuilder header: () -> Header) {
        self.vault = vault
        _selection = selection
        self.header = header()
    }

    var body: some View {
        List(selection: $selection) {
            #if os(iOS)
            if Header.self != EmptyView.self { Section { header } }
            #endif
            ForEach(vault.visibleItems) { item in
                ItemRow(item: item)
                    .tag(item.id)
                    .contextMenu {
                        Button("Edit") { Task { await vault.edit(item.id) } }
                        Button("Delete", role: .destructive) { Task { await vault.delete(item.id) } }
                    }
                    #if os(iOS)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", role: .destructive) { Task { await vault.delete(item.id) } }
                        Button("Edit") { Task { await vault.edit(item.id) } }.tint(Theme.accent)
                    }
                    #endif
            }
        }
        .accessibilityIdentifier("item.list")
        #if os(macOS)
        .searchable(text: $query, placement: .toolbar, prompt: "Search")
        .onChange(of: query) { _, text in Task { try? await vault.search(text) } }
        #else
        .listStyle(.insetGrouped)
        #endif
        .onChange(of: selection) { _, id in if let id { Task { await vault.select(id) } } }
        .onChange(of: vault.detail?.id) { _, id in
            // On iOS the row stays selected while an edit replaces the open item (clearing it would pop
            // the detail column); the vault view clears it when the user leaves the item.
            #if os(macOS)
            if id != selection { selection = id }
            #else
            if let id, id != selection { selection = id }
            #endif
        }
        .overlay { emptyState }
    }

    @ViewBuilder private var emptyState: some View {
        if vault.visibleItems.isEmpty {
            #if os(iOS)
            if vault.items.isEmpty {
                ContentUnavailableView {
                    Label("Add your first login", systemImage: "key")
                        .accessibilityIdentifier("list.empty")
                } description: {
                    Text("Tap + to add one, or import an SSH key.")
                } actions: {
                    Button("New Login") { vault.newItem(type: "login") }
                }
            } else {
                ContentUnavailableView("Nothing here yet", systemImage: "tray")
            }
            #else
            VStack(spacing: Theme.space2) {
                if !query.isEmpty {
                    Text("No items match “\(query)”").font(.headline)
                        .accessibilityIdentifier("list.noResults")
                } else if vault.items.isEmpty {
                    Text("Add your first login").font(.headline).accessibilityIdentifier("list.empty")
                    Text("Use + New in the toolbar, or import an SSH key.").font(.callout).foregroundStyle(.secondary)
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
    init(vault: VaultModel, selection: Binding<String?>) {
        self.init(vault: vault, selection: selection) { EmptyView() }
    }
}

struct ItemRow: View {
    let item: ItemSummary

    var body: some View {
        HStack(spacing: Theme.space3) {
            TypeTile(kind: ItemKind(item.type))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.medium)).lineLimit(2)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if item.conflict {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
                    .accessibilityLabel("Needs attention")
            } else if item.pending {
                Image(systemName: "icloud.slash").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityLabel("Not synced yet")
            }
            if item.favorite { Image(systemName: "star.fill").foregroundStyle(Theme.warn).accessibilityLabel("Favorite") }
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
                Image(systemName: "key.fill").font(.largeTitle).foregroundStyle(.tertiary)
                Text("Select an item").font(.headline).foregroundStyle(Theme.text2)
                Text("Your vault is unlocked.").font(.caption).foregroundStyle(Theme.text3)
            }
            .accessibilityIdentifier("detail.empty")
        }
    }
}
