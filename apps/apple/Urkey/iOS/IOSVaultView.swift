#if os(iOS)
import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// The unlocked app on iPhone and iPad (ios-app.md §5.1): one `NavigationSplitView` that shows the
/// sidebar, the list and the item side by side on iPad and collapses to a stack on iPhone, which
/// opens on the list with search pinned.
struct VaultView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Bindable var vault: VaultModel
    @State private var column: NavigationSplitViewColumn = .content
    @State private var showConflicts = false
    @State private var showSettings = false
    @State private var selection: String?

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            IOSSidebar(vault: vault, column: $column, showSettings: $showSettings)
        } content: {
            IOSItemList(
                vault: vault, selection: $selection, showConflicts: $showConflicts, showSettings: $showSettings)
        } detail: {
            DetailPane(vault: vault)
                .environment(\.popToList, {
                    selection = nil
                    column = .content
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
        .onChange(of: vault.editor != nil) { _, open in if open { column = .detail } }
        .sheet(isPresented: $showConflicts) { AttentionView(model: vault.conflictModel(), items: vault.items) }
        .sheet(isPresented: $showSettings) { SettingsList() }
    }
}

/// The sidebar: categories, tags, needs attention, then Settings and the sync state (screens.md §3.6).
/// Rows are buttons, not a selection, so choosing the filter that is already chosen still opens the list.
private struct IOSSidebar: View {
    @Environment(AppModel.self) private var app
    @Bindable var vault: VaultModel
    @Binding var column: NavigationSplitViewColumn
    @Binding var showSettings: Bool

    var body: some View {
        List {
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
            Section {
                Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                    .accessibilityIdentifier("sidebar.settings")
                SyncIndicator(state: app.syncState)
            }
        }
        .navigationTitle("UrKey")
        .accessibilityIdentifier("sidebar.list")
    }

    private func row(_ title: String, _ icon: String, _ filter: ItemFilter) -> some View {
        let selected = vault.filter == filter
        return Button {
            vault.filter = filter
            column = .content
        } label: {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent).accessibilityHidden(true) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("sidebar.\(title)")
    }
}

/// The list column: the item list plus Lock, Sort, Needs attention, Settings and New (a toolbar button
/// on iPad, a floating button on iPhone).
private struct IOSItemList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Bindable var vault: VaultModel
    @Binding var selection: String?
    @Binding var showConflicts: Bool
    @Binding var showSettings: Bool

    var body: some View {
        ItemListView(vault: vault, selection: $selection)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { app.lock() } label: { Label("Lock", systemImage: "lock.fill") }
                        .keyboardShortcut("l", modifiers: .command)
                        .accessibilityLabel("Lock UrKey")
                        .accessibilityIdentifier("toolbar.lock")
                }
                if !vault.conflicts.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showConflicts = true } label: {
                            Label("Needs attention", systemImage: "exclamationmark.triangle.fill")
                        }
                        .accessibilityIdentifier("toolbar.attention")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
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
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                        .accessibilityIdentifier("toolbar.settings")
                }
                if sizeClass != .compact {
                    ToolbarItem(placement: .topBarTrailing) { newMenu(label: { Label("New", systemImage: "plus") }) }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if sizeClass == .compact {
                    newMenu {
                        Image(systemName: "plus")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(width: 56, height: 56)
                            .background(Theme.accent, in: Circle())
                            .shadow(radius: 3, y: 2)
                            .accessibilityLabel("New")
                    }
                    .padding(Theme.space4)
                }
            }
    }

    private var title: String {
        switch vault.filter {
        case .all: "All items"
        case .favorites: "Favorites"
        case .type("login"): "Logins"
        case .type("note"): "Secure Notes"
        case .type("ssh_key"): "SSH Keys"
        case .type: "Items"
        case .tag(let tag): tag
        case .needsAttention: "Needs attention"
        }
    }

    private func newMenu<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        Menu {
            Button("Login") { vault.newItem(type: "login") }.keyboardShortcut("n", modifiers: .command).accessibilityIdentifier("new.login")
            Button("Secure Note") { vault.newItem(type: "note") }.accessibilityIdentifier("new.note")
            Button("SSH Key") { vault.newItem(type: "ssh_key") }.accessibilityIdentifier("new.ssh")
        } label: {
            label()
        }
        .accessibilityIdentifier("toolbar.new")
    }
}
#endif
