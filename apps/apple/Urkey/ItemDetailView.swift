import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// One open item (screens.md §3.8, native-ui-refresh.md "Item view and editor"): cards of labelled rows, the same on the Mac and
/// the iPhone. Concealed values stay hidden until asked for, hide again after 30 seconds and on lock, and copying never
/// shows them. Edit and More are in the toolbar on iOS and in the header on the Mac. The item's title is on the page,
/// never in the navigation title (§3.8).
struct ItemDetailView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.popToList) private var popToList
    @Bindable var detail: ItemDetailModel
    let vault: VaultModel
    @State private var confirmDelete = false
    @State private var confirmPrivateKey = false
    #if os(macOS)
    @State private var width: CGFloat = 1000
    #endif

    var body: some View {
        ScrollView {
            if let item = detail.item {
                VStack(alignment: .leading, spacing: Theme.space4) {
                    header(item)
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
                    case .login: loginFields(item)
                    case .ssh: sshFields(item)
                    case .note, .unknown: EmptyView()
                    }
                    if let notes = item.notes, !notes.isEmpty {
                        SoftCard {
                            VStack(alignment: .leading, spacing: 2) {
                                FieldLabel("Notes")
                                Text(notes).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, Theme.space4).padding(.vertical, Theme.space3)
                            .accessibilityElement(children: .combine)
                        }
                        .accessibilityIdentifier("detail.notes")
                    }
                    if let tags = item.tags, !tags.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.space2) {
                            FieldLabel("Tags")
                            FlowLayout { ForEach(tags, id: \.self) { TagChip(tag: $0) } }
                        }
                        .padding(.horizontal, Theme.space1)
                        .accessibilityIdentifier("detail.tags")
                    }
                    ItemDatesFooter(createdAt: item.createdAt, updatedAt: item.updatedAt)
                        .padding(.horizontal, Theme.space1)
                }
                .padding(.horizontal, pageMargin)
                .padding(.vertical, Theme.space6)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityIdentifier("detail.root")
        #if os(macOS)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #else
        .dialogPage()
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
    private func subtitle(_ item: ItemDetail) -> String {
        let kind = ItemKind(item.type).name
        return vault.vaults.isEmpty ? kind : "\(kind) · \(vault.vaultName(vault.vaultId(ofItem: detail.id)))"
    }

    private func editButton(_ item: ItemDetail) -> some View {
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

    private var moreMenu: some View {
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

    /// Passwords have coloured digits and symbols; a private key is plain.
    private static func text(of value: String, _ field: ConcealedField) -> AttributedString {
        field == .privateKey ? AttributedString(value) : AttributedString(secret: value)
    }

    /// What to say, or `nil` when nothing was copied; `detail.error` says why. The field itself says it.
    private func copy(_ field: ConcealedField, noun: String) async -> String? {
        guard let receipt = await detail.copy(field) else { return nil }
        return "\(noun) copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s"
    }

    private func header(_ item: ItemDetail) -> some View {
        let tile = TypeTile(kind: ItemKind(item.type), size: 60, iconPNG: item.iconPng, letterTitle: item.title, identifier: "detail.icon")
        let titles = VStack(alignment: .leading, spacing: Theme.space1) {
            Text(item.title)
                #if os(macOS)
                .font(.system(size: 26, weight: .bold))
                #else
                .font(.title.bold())
                #endif
                .foregroundStyle(Theme.text1).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled).accessibilityIdentifier("detail.title")
            Text(verbatim: subtitle(item)).font(.subheadline).foregroundStyle(Theme.text2).accessibilityIdentifier("detail.kind")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(macOS)
        // The actions sit in the header, not the window toolbar: it already holds the list commands and search, and the
        // item's own actions overflowed out of reach in a normal-sized window.
        let actions = HStack(spacing: Theme.space2) {
            editButton(item).buttonStyle(PillButtonStyle())
            moreMenu.labelStyle(.iconOnly).menuStyle(.button).buttonStyle(PillButtonStyle(round: true))
        }
        .fixedSize()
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
        #else
        return HStack(spacing: Theme.space4) {
            tile
            titles
        }
        #endif
    }

    // MARK: login

    @ViewBuilder private func loginFields(_ item: ItemDetail) -> some View {
        let fields = item.fields
        let username = fields?["username"]?.stringValue ?? ""
        let hasPassword = fields?["has_password"] == .bool(true)
        let hasTotp: Bool = { if case .object? = fields?["totp"] { return true } else { return false } }()
        let websites: [String] = {
            guard case .array(let urls)? = fields?["urls"] else { return [] }
            return urls.compactMap { $0["url"]?.stringValue }.filter { !$0.isEmpty }
        }()
        if !username.isEmpty || hasPassword {
            FieldCard {
                if !username.isEmpty {
                    CardRow("Username") {
                        Text(username).font(.title3.weight(.medium)).textSelection(.enabled).accessibilityIdentifier("detail.username")
                    } trailing: {
                        CopyIconButton(label: "Copy username", id: "detail.copy.username") { await copy(.username, noun: "Username") }
                            .foregroundStyle(Theme.text2)
                    }
                }
                if hasPassword {
                    VStack(spacing: 0) {
                        concealed(.password, noun: "Password")
                        if let shown = detail.revealed, shown.field == .password {
                            StrengthLine(password: shown.value)
                                .padding(.horizontal, Theme.space4).padding(.bottom, Theme.space4)
                                .transition(.opacity)
                        }
                    }
                    .motion(Motion.settle, value: detail.revealed != nil)
                }
            }
        }
        // The code sits on the page itself, as tiles.
        if hasTotp { TotpView(detail: detail).padding(.vertical, Theme.space1) }
        if !websites.isEmpty {
            FieldCard { ForEach(Array(websites.enumerated()), id: \.offset) { _, text in websiteRow(text) } }
        }
    }

    private func websiteRow(_ text: String) -> some View {
        let url = URL(string: text).flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil }
        return CardRow("Website") {
            // No `.accessibilityLabel` here: on selectable text (an AppKit control on the Mac) the label
            // lookup recursed until the stack overflowed as soon as an accessibility client read it.
            Text(Self.emphasisedHost(text)).textSelection(.enabled)
                .accessibilityIdentifier("detail.url")
        } trailing: {
            if let url {
                RowIconButton(icon: .openWebsite, label: "Open website", id: "detail.open.url") { openURL(url) }
            }
        }
    }

    /// The address with its host in the accent colour and the rest in the secondary colour.
    static func emphasisedHost(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        out.foregroundColor = Theme.text2
        if let host = URL(string: text)?.host(), !host.isEmpty, let range = out.range(of: host) {
            out[range].foregroundColor = Theme.accent
            out[range].font = .title3.weight(.medium)
        }
        return out
    }

    // MARK: SSH key

    @ViewBuilder private func sshFields(_ item: ItemDetail) -> some View {
        let fields = item.fields
        let type = fields?["key_type"]?.stringValue
        let fingerprint = fields?["fingerprint"]?.stringValue
        let publicKey = fields?["public_key"]?.stringValue
        let hasPrivate = fields?["has_private_key"] == .bool(true)
        FieldCard {
            if let type { CardRow("Key type") { Text(type) } }
            if let fingerprint {
                CardRow("Fingerprint") {
                    Text(fingerprint).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                }
            }
            if let publicKey {
                CardRow("Public key") {
                    Text(publicKey).font(.system(.caption, design: .monospaced)).lineLimit(3).textSelection(.enabled)
                }
            }
            if hasPrivate {
                if detail.revealed?.field == .privateKey {
                    concealed(.privateKey, noun: "Private key")
                } else {
                    CardRow("Private key") {
                        Text("••••••••").font(.system(.body, design: .monospaced)).foregroundStyle(Theme.text2)
                            .accessibilityLabel("Private key, hidden")
                    } trailing: {
                        RowIconButton(icon: .show, label: "Reveal private key", id: "detail.reveal.privateKey") { confirmPrivateKey = true }
                        CopyIconButton(label: "Copy private key", id: "detail.copy.privateKey") { await copy(.privateKey, noun: "Private key") }
                            .foregroundStyle(Theme.text2)
                    }
                }
            }
        }
        .modifier(RevealConfirmation(isPresented: $confirmPrivateKey) { Task { await detail.reveal(.privateKey) } })
    }

    // MARK: concealed values

    /// A concealed value as a card row: dots or the value (mono), Reveal/Hide and Copy as icon buttons, and the
    /// strength estimate only once the password is on screen anyway.
    private func concealed(_ field: ConcealedField, noun: String) -> some View {
        let key = noun.lowercased().replacingOccurrences(of: " ", with: "")
        let shown = detail.revealed.flatMap { $0.field == field ? $0.value : nil }
        return CardRow(noun) {
            if let shown {
                Text(Self.text(of: shown, field)).font(.system(field == .privateKey ? .body : .title3, design: .monospaced)).textSelection(.enabled)
                    .lineLimit(field == .privateKey ? 6 : nil)
                    .accessibilityIdentifier("detail.\(key).value")
            } else {
                Text("••••••••").font(.system(.title3, design: .monospaced)).foregroundStyle(Theme.text2)
                    .accessibilityLabel("\(noun), hidden")
                    .accessibilityIdentifier("detail.\(key).dots")
            }
        } trailing: {
            if shown != nil {
                RowIconButton(icon: .hide, label: "Hide \(noun.lowercased())", id: "detail.hide.\(key)") { detail.hide() }
            } else {
                RowIconButton(icon: .show, label: "Reveal \(noun.lowercased())", id: "detail.reveal.\(key)") {
                    Task { await detail.reveal(field) }
                }
            }
            CopyIconButton(label: "Copy \(noun.lowercased())", id: "detail.copy.\(key)") { await copy(field, noun: noun) }
                .foregroundStyle(Theme.text2)
        }
    }
}

/// The current one-time code with a gauge that turns amber in the last 5 seconds (R-ITEM-5). The gauge
/// is a static element for VoiceOver (it is not announced on each tick).
struct TotpView: View {
    let detail: ItemDetailModel
    @State private var mark = CopyMark()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            // The largest tiles that fit: eight digits on a small iPhone take the last.
            ViewThatFits(in: .horizontal) {
                tiles(width: 42)
                tiles(width: 38)
                tiles(width: 34)
                tiles(width: 30)
                tiles(width: 24)
            }
            .task(id: Int(context.date.timeIntervalSince1970)) { await detail.refreshTotp(at: context.date) }
        }
        .buttonStyle(.borderless)
        .environment(\.copyMark, mark)
    }

    /// The code as large tiles, the time left as a ring with the seconds in it, and Copy.
    private func tiles(width: CGFloat) -> some View {
        let low = (detail.totp?.secondsRemaining ?? 30) <= 5
        return VStack(alignment: .leading, spacing: Theme.space2) {
            CopyLabel(text: "One-time code", mark: mark).padding(.horizontal, Theme.space1)
            HStack(spacing: Theme.space3) {
                CodeTiles(code: detail.totp?.code ?? "––––––", low: low, width: width, marked: mark.text != nil)
                    .copyMotion(mark.text)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityLabel("One-time code")
                    .accessibilityValue(detail.totp?.code ?? "")
                    .accessibilityIdentifier("detail.totp.code")
                Spacer(minLength: 0)
                if let code = detail.totp {
                    ZStack {
                        ProgressRing(fraction: Double(code.secondsRemaining) / Double(max(code.period, 1)), tint: low ? Theme.warn : Theme.accent, size: width + 4, line: width * 0.12)
                        Text("\(code.secondsRemaining)").font(.system(size: width * 0.38, weight: .bold).monospacedDigit())
                            .foregroundStyle(low ? Theme.warn : Theme.text1)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Time left")
                    .accessibilityValue("\(code.secondsRemaining) seconds")
                }
                copyButton.foregroundStyle(Theme.text2).padding(.trailing, Theme.space4 - rowIconInset)   // under the buttons of the card above
            }
        }
    }
    private var copyButton: some View {
        CopyIconButton(label: "Copy one-time code", id: "detail.copy.totp") {
            guard let receipt = detail.copyTotp() else { return nil }
            return "One-time code copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s"
        }
    }
}

/// "Reveal the private key?"
private struct RevealConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    let onReveal: () -> Void

    func body(content: Content) -> some View {
        content.confirmDialog(
            "Reveal the private key?", isPresented: $isPresented, message: "Anyone who can see your screen can read it.",
            confirm: "Reveal private key", destructive: false, action: onReveal)
    }
}

/// "Delete this item?", shared by the item and its row in the list.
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
