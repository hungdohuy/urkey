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

/// The unlocked app (screens.md §3.6 to §3.9): the sidebar, and beside it a page with floating panels: the item list
/// and the open item, the editor or the overview; or the generator. One split view for both, so that the sidebar keeps
/// its highlight and the keyboard when the page changes. (The iOS version is `iOS/VaultTab.swift`.) The window title is
/// the fixed category name and the subtitle the sync state, never decrypted text (native-ui-refresh.md §7).
struct VaultView: View {
    @Environment(AppModel.self) private var app
    @Bindable var vault: VaultModel
    @State private var showConflicts = false
    @State private var selection: String?
    @AppStorage("vault.listWidth") private var listWidth = 300.0

    var body: some View {
        NavigationSplitView {
            SidebarView(vault: vault).navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            Group {
                if vault.showsGenerator {
                    GeneratorPage(vault: vault)
                } else {
                    GeometryReader { items(in: $0.size.width) }
                }
            }
            .background { Theme.surface0.ignoresSafeArea() }
            .navigationTitle(vault.showsGenerator ? "Generator" : vault.filter.fixedTitle)
            .navigationSubtitle(app.syncState.message)
        }
        .accessibilityIdentifier("vault.root")
        .focusedSceneValue(\.showAttention, { if !vault.conflicts.isEmpty { showConflicts = true } })
        // Three glass groups (toolbars.md › Item groupings): New, then Needs attention, then Lock. Sort is in the list's own header.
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

    /// The list is a panel whose width the user can drag; the open item keeps at least 320 pt.
    private func items(in width: CGFloat) -> some View {
        let shown = min(max(listWidth, 230), max(min(width - 336, 400), 230))
        return HStack(spacing: 0) {
            // The query stays in the vault while the generator is shown, so the search field starts with it.
            ItemListView(vault: vault, selection: $selection, initialQuery: vault.query)
                .safeAreaInset(edge: .top, spacing: 0) { BackupReminder() }
                .frame(maxHeight: .infinity)
                .cardSurface()
                .padding([.leading, .vertical], Theme.space3)
                .frame(width: shown + Theme.space3)
            Color.clear.frame(width: Theme.space3).contentShape(Rectangle())
                .pointerStyle(.columnResize)
                .gesture(DragGesture(coordinateSpace: .named("items")).onChanged { listWidth = min(max($0.location.x - Theme.space3, 230), 400) })
                .accessibilityHidden(true)
            DetailPane(vault: vault).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .coordinateSpace(.named("items"))
    }
}

/// The generator on its own page (screens.md §3.11). The value is dropped when the page is left or the app locks.
private struct GeneratorPage: View {
    @State private var model: GeneratorModel

    init(vault: VaultModel) { _model = State(initialValue: vault.generatorModel()) }

    var body: some View {
        ScrollView {
            GeneratorView(model: model)
                .frame(maxWidth: 520)
                .padding(Theme.space8)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("generator.page")
            .onDisappear { model.clear() }
    }
}

/// Sidebar: categories, tags, needs attention, the generator; the sync state and the version sit in a bottom bar (screens.md §3.6).
/// Settings is in the app menu (⌘,), not a button here (native-ui-refresh.md A12).
struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Bindable var vault: VaultModel

    @FocusState private var focused: Bool
    @State private var question: VaultQuestion?
    @State private var hovered: Page?
    @State private var showsAllTags = false
    @Namespace private var glide

    private enum Page: Hashable {
        case items(ItemFilter)
        case generator
    }

    /// More tags than this are behind "Show all". One tag too many is shown: the button would take its place.
    private static let shownTags = 5

    private struct Row { let title: String, icon: AppIcon, page: Page }

    private var page: Page { vault.showsGenerator ? .generator : .items(vault.filter) }

    private var places: [Row] {
        [Row(title: "All items", icon: .allItems, page: .items(.all)), Row(title: "Favorites", icon: .favorite, page: .items(.favorites)),
         Row(title: "Logins", icon: .login, page: .items(.type("login"))), Row(title: "Secure Notes", icon: .note, page: .items(.type("note"))),
         Row(title: "SSH Keys", icon: .ssh, page: .items(.type("ssh_key")))]
    }
    private var hasMoreTags: Bool { vault.tags.count > Self.shownTags + 1 }
    /// The first few, and always the chosen one.
    private var tags: [Row] {
        var names = vault.tags
        if hasMoreTags && !showsAllTags {
            names = Array(names.prefix(Self.shownTags))
            if case .tag(let chosen) = vault.filter, !names.contains(chosen) { names.append(chosen) }
        }
        return names.map { Row(title: $0, icon: .tag, page: .items(.tag($0))) }
    }
    private var attention: [Row] {
        vault.conflicts.isEmpty ? [] : [Row(title: "Needs attention (\(vault.conflicts.count))", icon: .warning, page: .items(.needsAttention))]
    }
    private var tools: [Row] { [Row(title: "Generator", icon: .generate, page: .generator)] }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("UrKey").font(.headline).foregroundStyle(Theme.text1)
                        .padding(.horizontal, Theme.space3).padding(.top, Theme.space2)
                        .accessibilityIdentifier("vault.title")
                    VaultSwitcher(vault: vault, question: $question).padding(.vertical, Theme.space2)
                    ForEach(places, id: \.page) { row($0) }
                    if !attention.isEmpty { Color.clear.frame(height: Theme.space3) }
                    ForEach(attention, id: \.page) { row($0) }
                    heading("Tools")
                    ForEach(tools, id: \.page) { row($0) }
                    // Last: the only part that grows.
                    if !tags.isEmpty { heading("Tags") }
                    ForEach(tags, id: \.page) { row($0) }
                    if hasMoreTags { moreTags }
                }
                .motion(Motion.settle, value: page)
                .motion(Motion.quick, value: hovered)
                .padding(.horizontal, Theme.space3).padding(.bottom, Theme.space3)
            }
            .onChange(of: page) { _, page in proxy.scrollTo(page) }
        }
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.downArrow) { move(1) }
        // The page's own colour through the system's sidebar glass, so that the dark sidebar is navy, not grey.
        .background { Theme.surface1.opacity(0.7).ignoresSafeArea() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
        .vaultQuestions($question, vault: vault)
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
            .padding(.horizontal, Theme.space4 + 2).padding(.vertical, Theme.space3)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.callout.weight(.medium)).foregroundStyle(Theme.text2)
            .padding(.horizontal, Theme.space3).padding(.top, Theme.space4).padding(.bottom, Theme.space1)
            .accessibilityAddTraits(.isHeader)
    }

    private var moreTags: some View {
        Button(showsAllTags ? "Show fewer" : "Show all \(vault.tags.count) tags") { showsAllTags.toggle() }
            .buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(Theme.accent)
            .padding(.leading, Theme.space3 + 18 + Theme.space3).frame(height: 32)
            .accessibilityIdentifier("sidebar.moreTags")
    }

    private func row(_ row: Row) -> some View {
        let selected = row.page == page
        return Button { open(row.page); focused = true } label: {
            HStack(spacing: Theme.space3) {
                Image(row.icon).font(.system(size: 15)).foregroundStyle(selected ? Theme.accent : Theme.text2).frame(width: 18)
                Text(row.title).font(.body.weight(.medium)).foregroundStyle(selected ? Theme.accent : Theme.text1).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.space3).frame(height: 32)
            .glideRow(selected: selected, hovered: hovered == row.page, in: glide)
        }
        .buttonStyle(.plain).focusable(false)
        .onHover { inside in if inside { hovered = row.page } else if hovered == row.page { hovered = nil } }
        .id(row.page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("sidebar.\(row.title)")
        .help(row.icon == .tag ? row.title : "")   // a long tag is cut off
    }

    private func open(_ page: Page) {
        switch page {
        case .items(let filter): vault.filter = filter
        case .generator: vault.showGenerator()
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let all = (places + attention + tools + tags).map(\.page)
        guard let index = all.firstIndex(of: page), all.indices.contains(index + step) else { return .handled }
        open(all[index + step])
        return .handled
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
                Image(.vault).font(.system(size: 15)).foregroundStyle(Theme.accent).frame(width: 18)
                    .padding(.trailing, Theme.space1)
                Text(verbatim: vault.scopeName).fontWeight(.semibold).foregroundStyle(Theme.text1).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Image(.choose).font(.caption).foregroundStyle(Theme.text2)
            }
            .padding(.horizontal, Theme.space3).frame(height: 36)
            .raised(RoundedRectangle(cornerRadius: Theme.radiusS + 2, style: .continuous))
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
    @FocusState private var listFocused: Bool
    @State private var hovered: String?
    @Namespace private var glide
    /// The letters typed to jump to a title, and when the last one came.
    @State private var typed = (text: "", at: Date.distantPast)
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
        list
        .accessibilityIdentifier("item.list")
        #if os(macOS)
        .searchable(text: $query, placement: .toolbar, prompt: "Search")
        .searchFocused($searchFocused)
        .focusedSceneValue(\.findItems, { searchFocused = true })
        .onChange(of: query) { _, text in Task { try? await vault.search(text) } }
        #else
        .listStyle(.insetGrouped).contentMargins(.top, Theme.space2, for: .scrollContent).dialogPage()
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
        #if os(macOS)
        .overlay { emptyState }
        #else
        .overlay { if !showsEmptyRow { emptyState } }
        #endif
    }

    #if os(iOS)
    /// An empty category stands under the type cards; an empty vault has the whole page.
    private var showsEmptyRow: Bool { vault.visibleItems.isEmpty && !vault.items.isEmpty }

    private var list: some View {
        List(selection: $selection) {
            if Header.self != EmptyView.self { header }
            if showsEmptyRow { Section { emptyState.frame(maxWidth: .infinity).padding(.top, Theme.space6) }.listRowBackground(Color.clear) }
            if let groups {
                ForEach(groups, id: \.title) { group in
                    Section(group.title) { ForEach(group.items) { row($0) } }
                }
            } else {
                ForEach(vault.visibleItems) { row($0) }
            }
        }
    }
    #else
    /// A panel of rows with one highlight that glides to the chosen one. The keys are those of a system list: the arrows,
    /// Home and End, and typing the start of a title.
    private var list: some View {
        let items = vault.visibleItems
        let chosen = selection ?? vault.detail?.id ?? vault.editor?.id
        return VStack(spacing: 0) {
            if !items.isEmpty { listHeader(items.count) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(items) { item in
                            Button { selection = item.id; listFocused = true } label: {
                                ItemRow(item: item)
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                    .glideRow(selected: chosen == item.id, hovered: hovered == item.id, in: glide, radius: Theme.radiusM)
                            }
                            .buttonStyle(.plain).focusable(false)
                            .onHover { inside in if inside { hovered = item.id } else if hovered == item.id { hovered = nil } }
                            .accessibilityAddTraits(chosen == item.id ? .isSelected : [])
                            .accessibilityIdentifier("item.\(item.title)")
                            .contextMenu { rowMenu(item) }
                            .id(item.id)
                        }
                    }
                    .motion(Motion.settle, value: chosen)
                    .motion(Motion.quick, value: hovered)
                    .padding(.horizontal, 6).padding(.bottom, 6)
                }
                .onChange(of: selection) { _, id in if let id { proxy.scrollTo(id) } }
            }
            .focusable().focused($listFocused).focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow, .home, .end], phases: [.down, .repeat]) { press in
                guard !items.isEmpty else { return .ignored }
                let now = items.firstIndex { $0.id == chosen }
                let next = switch press.key {
                case .home: 0
                case .end: items.count - 1
                case .upArrow: max((now ?? items.count) - 1, 0)
                default: min((now ?? -1) + 1, items.count - 1)
                }
                selection = items[next].id
                return .handled
            }
            .onKeyPress(characters: .alphanumerics, phases: .down) { press in
                guard press.modifiers.isSubset(of: [.shift, .capsLock]) else { return .ignored }
                typed = (Date().timeIntervalSince(typed.at) < 1 ? typed.text + press.characters : press.characters, Date())
                let start = typed.text
                if let match = items.first(where: { $0.title.range(of: start, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }) {
                    selection = match.id
                }
                return .handled
            }
        }
        .accessibilityElement(children: .contain)
        // The typed letters are the start of a title: do not keep them.
        .onDisappear { typed = ("", .distantPast) }
    }

    /// How many items are listed, and the order.
    private func listHeader(_ count: Int) -> some View {
        HStack {
            Text(count == 1 ? "1 item" : "\(count) items").foregroundStyle(Theme.text2).accessibilityIdentifier("list.count")
            Spacer()
            Menu {
                Picker("Sort by", selection: $vault.sort) {
                    Text("Title").tag(SortOrder.title)
                    Text("Recently edited").tag(SortOrder.recentlyUpdated)
                }
            } label: {
                HStack(spacing: 5) {
                    Image(.sort).font(.caption.weight(.semibold))
                    Text(vault.sort == .title ? "Title" : "Recently edited")
                }
                .foregroundStyle(Theme.text1).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Sort items")
            .accessibilityLabel("Sort")
            .accessibilityIdentifier("toolbar.sort")
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, Theme.space3).frame(height: 32)
        .background(RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous).fill(Theme.track))
        .padding(6)
    }
    #endif

    @ViewBuilder private func rowMenu(_ item: ItemSummary) -> some View {
        Button("Edit", icon: .edit) { Task { await vault.edit(item.id) } }
        if item.editable { MoveToVaultMenu(vault: vault, itemId: item.id) }
        Button("Delete", icon: .delete, role: .destructive) { deleting = item.id }
    }

    #if os(iOS)
    private func row(_ item: ItemSummary) -> some View {
        ItemRow(item: item)
            .tag(item.id)
            .listRowBackground(selection == item.id ? Theme.accentTint : Theme.surface1)
            .contextMenu { rowMenu(item) }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // Not `role: .destructive`: that takes the row away before the question is answered.
                Button("Delete", icon: .delete) { deleting = item.id }.tint(Theme.danger)
                Button("Edit", icon: .edit) { Task { await vault.edit(item.id) } }.tint(Theme.accent)
            }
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
    #endif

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
                    Button("New login") { vault.newItem(type: "login") }.dialogAction()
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
            #if os(macOS)
            if vault.scopedItems.isEmpty { nothingOpen } else { VaultOverview(vault: vault) }
            #else
            nothingOpen.frame(maxWidth: .infinity, maxHeight: .infinity).dialogPage()
            #endif
        }
    }

    private var nothingOpen: some View {
        VStack(spacing: Theme.space2) {
            Illustration(.selectItem, size: 160)
            Text("Select an item").font(.headline).foregroundStyle(.secondary)
            Text("Your vault is unlocked.").font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("detail.empty")
    }
}
