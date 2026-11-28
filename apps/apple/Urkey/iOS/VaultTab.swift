#if os(iOS)
import SwiftUI
import UrkeyAppModel

/// The Vault tab (native-ui-refresh.md §5.2): a two-column split view, list and item. It collapses to
/// a stack on iPhone. The categories live in the title menu. Titles are fixed strings: the category
/// name, or "Tagged" for any tag, never a tag name or an item title (§3.8).
struct VaultTab: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Bindable var vault: VaultModel
    let isActive: Bool
    @State private var column: NavigationSplitViewColumn = .sidebar
    @State private var showConflicts = false
    @State private var selection: String?

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            VaultList(vault: vault, selection: $selection, showConflicts: $showConflicts)
        } detail: {
            DetailPane(vault: vault)
                .environment(\.popToList, {
                    selection = nil
                    column = .sidebar
                })
        }
        .accessibilityIdentifier("vault.root")
        // Going back from the item (or editor) closes it, so the same row opens it again.
        .onChange(of: column) { _, now in
            if sizeClass == .compact, now != .detail {
                vault.closeEditor()
                vault.closeDetail()
                selection = nil
            }
        }
        // A new or edited item is in the detail column (the list may have been showing).
        .onChange(of: vault.editor != nil) { _, open in if open, isActive { column = .detail } }
        // Another tab opens and closes items through the same model, which would select a row here
        // and push the detail column. Whenever this tab is left or entered, start from the list.
        .onChange(of: isActive) { _, _ in
            selection = nil
            column = .sidebar
        }
        .sheet(isPresented: $showConflicts) {
            AttentionView(model: vault.conflictModel(), items: vault.items)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// The list column: Needs attention and the tag filter above the items, grouped by type (Logins, Secure
/// Notes, SSH Keys; "Group by type" in the Sort menu turns it off); Lock, the sync icon, New and Sort
/// in the toolbar.
private struct VaultList: View {
    @Environment(AppModel.self) private var app
    @Bindable var vault: VaultModel
    @Binding var selection: String?
    @Binding var showConflicts: Bool
    @AppStorage("vault.groupByType") private var groupByType = true

    var body: some View {
        ItemListView(vault: vault, selection: $selection, groupByType: groupByType) {
            if !vault.conflicts.isEmpty {
                Button { showConflicts = true } label: {
                    Label("Needs attention (\(vault.conflicts.count))", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warn)
                }
                .accessibilityIdentifier("toolbar.attention")
            }
            if case .tag(let tag) = vault.filter {
                Button { vault.filter = .all } label: {
                    Label("Tag: \(tag)", systemImage: "xmark.circle.fill")
                }
                .accessibilityHint("Shows all items again")
                .accessibilityIdentifier("vault.tagFilter")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu { categoryMenu }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { app.lock() } label: { Label("Lock", systemImage: "lock.fill") }
                    .accessibilityLabel("Lock UrKey")
                    .accessibilityIdentifier("toolbar.lock")
            }
            ToolbarSpacer(.fixed, placement: .topBarLeading)
            ToolbarItem(placement: .topBarLeading) { SyncStatusButton(state: app.syncState) }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Login") { vault.newItem(type: "login") }
                        .keyboardShortcut("n", modifiers: .command).accessibilityIdentifier("new.login")
                    Button("Secure Note") { vault.newItem(type: "note") }.accessibilityIdentifier("new.note")
                    Button("SSH Key") { vault.newItem(type: "ssh_key") }.accessibilityIdentifier("new.ssh")
                } label: {
                    Label("New", systemImage: "plus")
                }
                .accessibilityIdentifier("toolbar.new")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort by", selection: $vault.sort) {
                        Text("Title").tag(SortOrder.title)
                        Text("Recently edited").tag(SortOrder.recentlyUpdated)
                    }
                    Toggle("Group by type", isOn: $groupByType).accessibilityIdentifier("toolbar.groupByType")
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
                .accessibilityIdentifier("toolbar.sort")
            }
        }
    }

    /// Fixed strings only (native-ui-refresh.md §3.8): "Tagged" for any tag, whatever its name.
    private var title: String { vault.filter.fixedTitle }

    @ViewBuilder private var categoryMenu: some View {
        Picker("Show", selection: $vault.filter) {
            Label("All Items", systemImage: "tray.full").tag(ItemFilter.all)
            Label("Favorites", systemImage: "star").tag(ItemFilter.favorites)
            Label("Logins", systemImage: "person.crop.circle").tag(ItemFilter.type("login"))
            Label("Secure Notes", systemImage: "note.text").tag(ItemFilter.type("note"))
            Label("SSH Keys", systemImage: "terminal").tag(ItemFilter.type("ssh_key"))
        }
        if !vault.tags.isEmpty {
            Menu("Tags", systemImage: "tag") {
                ForEach(vault.tags, id: \.self) { tag in
                    Button(tag) { vault.filter = .tag(tag) }
                }
            }
        }
    }
}
#endif
