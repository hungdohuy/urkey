import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// One open item (screens.md §3.8, native-ui-refresh.md §6.3): a grouped form, one section per field.
/// Concealed values stay hidden until asked for, hide again after 30 seconds and on lock, and copying
/// never shows them. Every button in a row is `.borderless`, otherwise a tap anywhere in the row would
/// fire the first button (Reveal next to Copy). Edit and More are in the toolbar on iOS and in the header on the Mac. The item's title is
/// in the form, never in the navigation title (§3.8).
struct ItemDetailView: View {
    @Environment(ToastCenter.self) fileprivate var toast
    @Environment(\.openURL) fileprivate var openURL
    @Environment(\.popToList) private var popToList
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable var detail: ItemDetailModel
    let vault: VaultModel
    @State fileprivate var confirmDelete = false
    @State fileprivate var confirmPrivateKey = false
    @State fileprivate var width: CGFloat = 1000

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    private var iosBody: some View {
        Form {
            if let item = detail.item {
                Section { header(item) }.listRowBackground(Color.clear)
                if detail.error != nil || !item.editable {
                    Section {
                        if let error = detail.error { Banner(kind: .error, text: error.message) }
                        if !item.editable {
                            Banner(kind: .warning, text: "This item was made by a newer version of UrKey. Update to edit it.")
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                switch ItemKind(item.type) {
                case .login: loginFields(item)
                case .ssh: sshFields(item)
                case .note, .unknown: EmptyView()
                }
                if let notes = item.notes, !notes.isEmpty {
                    Section("Notes") { Text(notes).textSelection(.enabled) }
                }
                if let tags = item.tags, !tags.isEmpty {
                    Section("Tags") { Text(tags.joined(separator: ", ")).foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
        .accessibilityIdentifier("detail.root")
        #if os(iOS)
        .toolbar {
            if let item = detail.item {
                ToolbarItem(placement: .primaryAction) { editButton(item) }
                ToolbarItem(placement: .primaryAction) { moreMenu }
            }
        }
        #endif
        .modifier(DeleteConfirmation(isPresented: $confirmDelete) { Task { await vault.delete(detail.id); popToList() } })
    }

    // MARK: header

    /// "Login", or "Login · Work" once there are vaults to tell apart.
    fileprivate func subtitle(_ item: ItemDetail) -> String {
        let kind = ItemKind(item.type).name
        return vault.vaults.isEmpty ? kind : "\(kind) · \(vault.vaultName(vault.vaultId(ofItem: detail.id)))"
    }

    fileprivate func header(_ item: ItemDetail) -> some View {
        HStack(spacing: Theme.space3) {
            TypeTile(kind: ItemKind(item.type), size: 44, iconPNG: item.iconPng, letterTitle: item.title, identifier: "detail.icon")
            VStack(alignment: .leading) {
                Text(item.title).font(.title2.weight(.semibold)).accessibilityIdentifier("detail.title")
                Text(verbatim: subtitle(item)).font(.subheadline).foregroundStyle(.secondary)
            }
            #if os(macOS)
            // On the Mac the actions sit in the header, not the window toolbar: the toolbar already holds
            // the list commands and search, and the item's own actions overflowed out of reach in a
            // normal-sized window.
            Spacer(minLength: Theme.space3)
            editButton(item)
            moreMenu
            #endif
        }
    }

    fileprivate func editButton(_ item: ItemDetail) -> some View {
        Button { Task { await vault.edit(detail.id) } } label: {
            #if os(macOS)
            Label("Edit", icon: .edit).labelStyle(.titleAndIcon)
            #else
            Text("Edit")
            #endif
        }
            .disabled(!item.editable)
            .accessibilityIdentifier("detail.edit")
    }

    fileprivate var moreMenu: some View {
        Menu {
            if detail.item?.editable == true { MoveToVaultMenu(vault: vault, itemId: detail.id) }
            Button("Delete", icon: .delete, role: .destructive) { confirmDelete = true }.accessibilityIdentifier("detail.delete")
        } label: {
            Label("More", icon: .more)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More actions")
        .accessibilityIdentifier("detail.more")
    }

    // MARK: login

    @ViewBuilder private func loginFields(_ item: ItemDetail) -> some View {
        let fields = item.fields
        if let username = fields?["username"]?.stringValue, !username.isEmpty {
            Section("Username") {
                fieldRow {
                    Text(username).textSelection(.enabled).accessibilityIdentifier("detail.username")
                } actions: {
                    copyButton("Copy username", id: "detail.copy.username") { await copy(.username, noun: "Username") }
                }
            }
        }
        if fields?["has_password"] == .bool(true) {
            Section("Password") { concealed(.password, noun: "Password") }
        }
        if case .array(let urls)? = fields?["urls"] {
            ForEach(Array(urls.enumerated()), id: \.offset) { _, entry in
                if let text = entry["url"]?.stringValue, !text.isEmpty {
                    Section("Website") {
                        fieldRow {
                            Text(text).textSelection(.enabled)
                        } actions: {
                            if let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()) {
                                Button("Open website") { openURL(url) }.touchTarget().accessibilityIdentifier("detail.open.url")
                            }
                        }
                    }
                }
            }
        }
        if case .object? = fields?["totp"] {
            Section("One-time code") { TotpView(detail: detail) }
        }
    }

    // MARK: SSH key

    @ViewBuilder private func sshFields(_ item: ItemDetail) -> some View {
        let fields = item.fields
        if let type = fields?["key_type"]?.stringValue { Section("Key type") { Text(type) } }
        if let fingerprint = fields?["fingerprint"]?.stringValue {
            Section("Fingerprint") { Text(fingerprint).font(.system(.callout, design: .monospaced)).textSelection(.enabled) }
        }
        if let publicKey = fields?["public_key"]?.stringValue {
            Section("Public key") {
                Text(publicKey).font(.system(.caption, design: .monospaced)).lineLimit(3).textSelection(.enabled)
            }
        }
        if fields?["has_private_key"] == .bool(true) {
            Section("Private key") {
                if detail.revealed?.field == .privateKey {
                    concealed(.privateKey, noun: "Private key")
                } else {
                    fieldRow {
                        Text("••••••••").font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                            .accessibilityLabel("Private key, hidden")
                    } actions: {
                        Button("Reveal") { confirmPrivateKey = true }
                            .touchTarget()
                            .accessibilityIdentifier("detail.reveal.privateKey")
                        copyButton("Copy private key", id: "detail.copy.privateKey") { await copy(.privateKey, noun: "Private key") }
                    }
                }
            }
            .modifier(RevealConfirmation(isPresented: $confirmPrivateKey) { Task { await detail.reveal(.privateKey) } })
        }
    }

    // MARK: pieces

    /// A concealed value: dots with Reveal and Copy, or the value with Hide and Copy.
    @ViewBuilder private func concealed(_ field: ConcealedField, noun: String) -> some View {
        let key = noun.lowercased().replacingOccurrences(of: " ", with: "")
        if let shown = detail.revealed, shown.field == field {
            fieldRow {
                Text(shown.value)
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled).lineLimit(field == .privateKey ? 6 : nil)
                    .accessibilityIdentifier("detail.\(key).value")
            } actions: {
                Button("Hide") { detail.hide() }.touchTarget().accessibilityIdentifier("detail.hide.\(key)")
                copyButton("Copy \(noun.lowercased())", id: "detail.copy.\(key)") { await copy(field, noun: noun) }
            }
        } else {
            fieldRow {
                Text("••••••••").font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                    .accessibilityLabel("\(noun), hidden")
                    .accessibilityIdentifier("detail.\(key).dots")
            } actions: {
                Button("Reveal") { Task { await detail.reveal(field) } }
                    .touchTarget()
                    .accessibilityLabel("Reveal \(noun.lowercased())")
                    .accessibilityIdentifier("detail.reveal.\(key)")
                copyButton("Copy \(noun.lowercased())", id: "detail.copy.\(key)") { await copy(field, noun: noun) }
            }
        }
    }

    fileprivate func copy(_ field: ConcealedField, noun: String) async {
        if let receipt = await detail.copy(field) {
            toast.show("\(noun) copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
        }
    }

    private func copyButton(_ label: String, id: String, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: { Image(.copy).touchTarget() }
            .help(label)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    /// The value and its actions. Side by side when they fit; the actions drop under the value at
    /// accessibility sizes. `.borderless` on the whole row keeps each button's tap to itself.
    private func fieldRow<Value: View, Actions: View>(
        @ViewBuilder _ value: () -> Value, @ViewBuilder actions: () -> Actions
    ) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.space2))
            : AnyLayout(HStackLayout(spacing: Theme.space2))
        return layout {
            value()
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: Theme.space2) }
            HStack(spacing: Theme.space2) { actions() }
        }
        .buttonStyle(.borderless)
    }
}

/// The current one-time code with a gauge that turns amber in the last 5 seconds (R-ITEM-5). The gauge
/// is a static element for VoiceOver (it is not announced on each tick).
struct TotpView: View {
    @Environment(ToastCenter.self) private var toast
    let detail: ItemDetailModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            // Side by side when it fits; stacked at accessibility sizes (no fixed widths).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.space3) { rowContent }
                VStack(alignment: .leading, spacing: Theme.space2) { rowContent }
            }
            .task(id: Int(context.date.timeIntervalSince1970)) { await detail.refreshTotp(at: context.date) }
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var rowContent: some View {
        if let code = detail.totp {
            let low = code.secondsRemaining <= 5
            Text(code.code.groupedCode)
                .font(.system(.title3, design: .monospaced).weight(.semibold)).fixedSize()
                .foregroundStyle(low ? Theme.warn : Color.primary)
                .accessibilityLabel("One-time code")
                .accessibilityValue(code.code)
                .accessibilityIdentifier("detail.totp.code")
            #if os(macOS)
            ZStack {
                ProgressRing(fraction: Double(code.secondsRemaining) / Double(max(code.period, 1)), tint: low ? Theme.warn : Theme.accent, size: 30, line: 3.5)
                Text("\(code.secondsRemaining)").font(.caption2.monospacedDigit()).foregroundStyle(Theme.text2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Time left")
            .accessibilityValue("\(code.secondsRemaining) seconds")
            #else
            Gauge(value: Double(code.secondsRemaining), in: 0...Double(max(code.period, 1))) {
                Text("Time left")
            } currentValueLabel: {
                Text("\(code.secondsRemaining)").monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(low ? Theme.warn : Theme.accent)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Time left")
            .accessibilityValue("\(code.secondsRemaining) seconds")
            #endif
        } else {
            Text("––– –––").foregroundStyle(.tertiary)
        }
        Spacer(minLength: 0)
        Button {
            if let receipt = detail.copyTotp() {
                toast.show("One-time code copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
            }
        } label: { Image(.copy).touchTarget() }
            .help("Copy one-time code").accessibilityLabel("Copy one-time code")
            .accessibilityIdentifier("detail.copy.totp")
    }
}

/// "Reveal the private key?", shared by the iPhone form and the Mac layout.
private struct RevealConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    let onReveal: () -> Void

    func body(content: Content) -> some View {
        content.confirmDialog(
            "Reveal the private key?", isPresented: $isPresented, message: "Anyone who can see your screen can read it.",
            confirm: "Reveal private key", destructive: false, action: onReveal)
    }
}

/// "Delete this item?", shared by the item, its row in the list and both layouts.
struct DeleteConfirmation: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var isPresented: Bool
    let onDelete: () -> Void

    func body(content: Content) -> some View {
        content.confirmDialog(
            "Delete this item?", isPresented: $isPresented,
            message: app.isDeviceOnly
                ? "This \(DeviceWord.name) has the only copy. You can't undo this."
                : "Your other devices delete it at their next sync. You can't undo this.",
            confirm: "Delete item", action: onDelete)
    }
}

#if os(macOS)
// MARK: the Mac layout (native-ui-refresh.md, "Item view and editor on the Mac")

extension ItemDetailView {
    var macBody: some View {
        ScrollView {
            if let item = detail.item {
                VStack(alignment: .leading, spacing: Theme.space4) {
                    macHeader(item)
                        .padding(.bottom, Theme.space2)
                    if detail.error != nil || !item.editable {
                        VStack(spacing: Theme.space2) {
                            if let error = detail.error { Banner(kind: .error, text: error.message) }
                            if !item.editable {
                                Banner(kind: .warning, text: "This item was made by a newer version of UrKey. Update to edit it.")
                            }
                        }
                    }
                    switch ItemKind(item.type) {
                    case .login: macLoginFields(item)
                    case .ssh: macSSHFields(item)
                    case .note, .unknown: EmptyView()
                    }
                    if let notes = item.notes, !notes.isEmpty {
                        SoftCard {
                            VStack(alignment: .leading, spacing: 2) {
                                FieldLabel("notes")
                                Text(notes).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, Theme.space4).padding(.vertical, Theme.space3)
                            .accessibilityElement(children: .combine)
                        }
                        .accessibilityIdentifier("detail.notes")
                    }
                    if let tags = item.tags, !tags.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.space2) {
                            FieldLabel("tags")
                            FlowLayout { ForEach(tags, id: \.self) { TagChip(tag: $0) } }
                        }
                        .padding(.horizontal, Theme.space1)
                        .accessibilityIdentifier("detail.tags")
                    }
                    ItemDatesFooter(createdAt: item.createdAt, updatedAt: item.updatedAt)
                        .padding(.horizontal, Theme.space1)
                }
                .padding(.horizontal, Theme.space6)
                .padding(.vertical, Theme.space6)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityIdentifier("detail.root")
        .environment(\.compactCards, width < 420)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .modifier(DeleteConfirmation(isPresented: $confirmDelete) { Task { await vault.delete(detail.id); popToList() } })
    }

    private func macHeader(_ item: ItemDetail) -> some View {
        let tile = TypeTile(kind: ItemKind(item.type), size: 60, iconPNG: item.iconPng, letterTitle: item.title, identifier: "detail.icon")
        let actions = HStack(spacing: Theme.space2) {
            editButton(item)
            moreMenu
        }
        .fixedSize()
        let titles = VStack(alignment: .leading, spacing: Theme.space1) {
            Text(item.title).font(.title.bold()).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled).accessibilityIdentifier("detail.title")
            Text(verbatim: subtitle(item)).font(.subheadline).foregroundStyle(Theme.text2).accessibilityIdentifier("detail.kind")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // About the narrowest column: the actions share the icon's row so the title keeps the full width.
        return Group {
            if width < 420 {
                VStack(alignment: .leading, spacing: Theme.space3) {
                    HStack(alignment: .top) { tile; Spacer(minLength: Theme.space2); actions }
                    titles
                }
            } else {
                HStack(alignment: .top, spacing: Theme.space4) {
                    tile
                    titles.padding(.top, Theme.space1)
                    actions.padding(.top, Theme.space1)
                }
            }
        }
    }

    // MARK: login

    @ViewBuilder private func macLoginFields(_ item: ItemDetail) -> some View {
        let fields = item.fields
        let username = fields?["username"]?.stringValue ?? ""
        let hasPassword = fields?["has_password"] == .bool(true)
        let hasTotp: Bool = { if case .object? = fields?["totp"] { return true } else { return false } }()
        if !username.isEmpty || hasPassword || hasTotp {
            FieldCard {
                if !username.isEmpty {
                    CardRow("username") {
                        Text(username).textSelection(.enabled).accessibilityIdentifier("detail.username")
                    } trailing: {
                        RowIconButton(icon: .copy, label: "Copy username", id: "detail.copy.username", revealOnHover: true) {
                            Task { await copy(.username, noun: "Username") }
                        }
                    }
                }
                if hasPassword { macConcealed(.password, noun: "Password") }
                if hasTotp {
                    CardRow("one-time code") { TotpView(detail: detail) }
                }
            }
        }
        if case .array(let urls)? = fields?["urls"] {
            ForEach(Array(urls.enumerated()), id: \.offset) { _, entry in
                if let text = entry["url"]?.stringValue, !text.isEmpty { websiteRow(text) }
            }
        }
    }

    private func websiteRow(_ text: String) -> some View {
        let url = URL(string: text).flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil }
        return HStack(alignment: .firstTextBaseline, spacing: Theme.space2) {
            VStack(alignment: .leading, spacing: 2) {
                FieldLabel("website")
                // No `.accessibilityLabel` here: on selectable text (an AppKit control on the Mac) the label
                // lookup recursed until the stack overflowed as soon as an accessibility client read it.
                Text(Self.emphasisedHost(text)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("detail.url")
            }
            if let url {
                Button { openURL(url) } label: { Label("Open website", icon: .openWebsite) }
                    .buttonStyle(.borderless).foregroundStyle(Theme.accent)
                    .help("Open \(url.host() ?? text) in your browser")
                    .accessibilityIdentifier("detail.open.url")
            }
        }
        .padding(.horizontal, Theme.space1)
    }

    /// The address with its host in the accent colour and the rest in the secondary colour.
    static func emphasisedHost(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        out.foregroundColor = Theme.text2
        if let host = URL(string: text)?.host(), !host.isEmpty, let range = out.range(of: host) {
            out[range].foregroundColor = Theme.accent
            out[range].font = .body.weight(.medium)
        }
        return out
    }

    // MARK: SSH key

    @ViewBuilder private func macSSHFields(_ item: ItemDetail) -> some View {
        let fields = item.fields
        let type = fields?["key_type"]?.stringValue
        let fingerprint = fields?["fingerprint"]?.stringValue
        let publicKey = fields?["public_key"]?.stringValue
        let hasPrivate = fields?["has_private_key"] == .bool(true)
        FieldCard {
            if let type { CardRow("key type") { Text(type) } }
            if let fingerprint {
                CardRow("fingerprint") {
                    Text(fingerprint).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                }
            }
            if let publicKey {
                CardRow("public key") {
                    Text(publicKey).font(.system(.caption, design: .monospaced)).lineLimit(3).textSelection(.enabled)
                }
            }
            if hasPrivate {
                if detail.revealed?.field == .privateKey {
                    macConcealed(.privateKey, noun: "Private key")
                } else {
                    CardRow("private key") {
                        Text("••••••••").font(.system(.body, design: .monospaced)).foregroundStyle(Theme.text2)
                            .accessibilityLabel("Private key, hidden")
                    } trailing: {
                        RowIconButton(icon: .show, label: "Reveal private key", id: "detail.reveal.privateKey") { confirmPrivateKey = true }
                        RowIconButton(icon: .copy, label: "Copy private key", id: "detail.copy.privateKey") {
                            Task { await copy(.privateKey, noun: "Private key") }
                        }
                    }
                }
            }
        }
        .modifier(RevealConfirmation(isPresented: $confirmPrivateKey) { Task { await detail.reveal(.privateKey) } })
    }

    // MARK: concealed values

    /// A concealed value as a card row: dots or the value (mono), Reveal/Hide and Copy as icon buttons, and the
    /// strength estimate only once the password is on screen anyway.
    private func macConcealed(_ field: ConcealedField, noun: String) -> some View {
        let key = noun.lowercased().replacingOccurrences(of: " ", with: "")
        let shown = detail.revealed.flatMap { $0.field == field ? $0.value : nil }
        return CardRow(noun.lowercased()) {
            if let shown {
                Text(shown).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .lineLimit(field == .privateKey ? 6 : nil)
                    .accessibilityIdentifier("detail.\(key).value")
            } else {
                Text("••••••••").font(.system(.body, design: .monospaced)).foregroundStyle(Theme.text2)
                    .accessibilityLabel("\(noun), hidden")
                    .accessibilityIdentifier("detail.\(key).dots")
            }
        } trailing: {
            if let shown, field == .password { StrengthBadge(password: shown).padding(.trailing, Theme.space1) }
            if shown != nil {
                RowIconButton(icon: .hide, label: "Hide \(noun.lowercased())", id: "detail.hide.\(key)") { detail.hide() }
            } else {
                RowIconButton(icon: .show, label: "Reveal \(noun.lowercased())", id: "detail.reveal.\(key)") {
                    Task { await detail.reveal(field) }
                }
            }
            RowIconButton(icon: .copy, label: "Copy \(noun.lowercased())", id: "detail.copy.\(key)") {
                Task { await copy(field, noun: noun) }
            }
        }
    }
}

/// "Last edited <date>", expanding to "Added <date>". System date style (not hard-coded).
struct ItemDatesFooter: View {
    let createdAt: String?
    let updatedAt: String?
    @State private var expanded = false

    var body: some View {
        let edited = ItemTimestamp.date(updatedAt)
        let added = ItemTimestamp.date(createdAt)
        if let edited, let added {
            VStack(alignment: .leading, spacing: Theme.space2) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: Theme.space2) {
                        Image(.opens).font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 12)
                        Text("Last edited \(Self.format(edited))")
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("detail.dates.toggle")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if expanded {
                    Text("Added \(Self.format(added))")
                        .foregroundStyle(Theme.text3)
                        .padding(.leading, Theme.space3)
                        .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 2) }
                        .padding(.leading, Theme.space1 + 2)
                        .accessibilityIdentifier("detail.dates.added")
                }
            }
            .font(.callout).foregroundStyle(Theme.text2)
        } else if let only = edited ?? added {
            Text("\(edited != nil ? "Last edited" : "Added") \(Self.format(only))")
                .font(.callout).foregroundStyle(Theme.text2)
        }
    }

    static func format(_ date: Date) -> String { date.formatted(date: .complete, time: .shortened) }
}
#endif
