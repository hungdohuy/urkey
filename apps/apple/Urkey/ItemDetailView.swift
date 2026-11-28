import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// One open item (screens.md §3.8). Concealed values stay hidden until asked for, hide again after 30
/// seconds and on lock, and copying never shows them.
struct ItemDetailView: View {
    @Environment(ToastCenter.self) private var toast
    @Environment(\.openURL) private var openURL
    @Environment(\.popToList) private var popToList
    @Bindable var detail: ItemDetailModel
    let vault: VaultModel
    @State private var confirmDelete = false
    @State private var confirmPrivateKey = false

    var body: some View {
        ScrollView {
            if let item = detail.item {
                VStack(alignment: .leading, spacing: Theme.space4) {
                    header(item)
                    if let error = detail.error { Banner(kind: .error, text: error.message) }
                    if !item.editable { Banner(kind: .warning, text: "This item was made by a newer version of UrKey. Update to edit it.") }
                    switch ItemKind(item.type) {
                    case .login: loginFields(item)
                    case .ssh: sshFields(item)
                    case .note, .unknown: EmptyView()
                    }
                    if let notes = item.notes, !notes.isEmpty { section("Notes") { Text(notes).textSelection(.enabled) } }
                    if let tags = item.tags, !tags.isEmpty {
                        section("Tags") { Text(tags.joined(separator: ", ")).foregroundStyle(Theme.text2) }
                    }
                }
                .padding(Theme.space6)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityIdentifier("detail.root")
        .confirmationDialog("Delete this item?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await vault.delete(detail.id); popToList() } }
        } message: {
            Text("It is removed from all your devices the next time they sync.")
        }
    }

    // MARK: header

    private func header(_ item: ItemDetail) -> some View {
        HStack(spacing: Theme.space3) {
            TypeTile(kind: ItemKind(item.type), size: 44)
            VStack(alignment: .leading) {
                Text(item.title).font(.title2.weight(.semibold)).accessibilityIdentifier("detail.title")
                Text(ItemKind(item.type).name).font(.caption).foregroundStyle(Theme.text2)
            }
            Spacer()
            Button("Edit") { Task { await vault.edit(detail.id) } }
                .touchTarget()
                .disabled(!item.editable)
                .accessibilityIdentifier("detail.edit")
            Menu {
                Button("Delete", role: .destructive) { confirmDelete = true }.accessibilityIdentifier("detail.delete")
            } label: {
                Image(systemName: "ellipsis.circle").touchTarget()
            }
            #if os(macOS)
            .menuStyle(.borderlessButton).fixedSize()
            #endif
            .accessibilityLabel("More actions")
            .accessibilityIdentifier("detail.more")
        }
    }

    // MARK: login

    @ViewBuilder private func loginFields(_ item: ItemDetail) -> some View {
        let fields = item.fields
        if let username = fields?["username"]?.stringValue, !username.isEmpty {
            row("Username") {
                Text(username).textSelection(.enabled).accessibilityIdentifier("detail.username")
                Spacer()
                copyButton("Copy username", id: "detail.copy.username") { await copy(.username, noun: "Username") }
            }
        }
        if fields?["has_password"] == .bool(true) {
            row("Password") {
                concealed(.password, noun: "Password")
            }
        }
        if case .array(let urls)? = fields?["urls"] {
            ForEach(Array(urls.enumerated()), id: \.offset) { _, entry in
                if let text = entry["url"]?.stringValue, !text.isEmpty {
                    row("Website") {
                        Text(text).textSelection(.enabled).lineLimit(1)
                        Spacer()
                        if let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()) {
                            Button("Open") { openURL(url) }.linkButtonStyle().touchTarget()
                        }
                    }
                }
            }
        }
        if case .object? = fields?["totp"] {
            row("One-time code") { TotpView(detail: detail) }
        }
    }

    // MARK: SSH key

    @ViewBuilder private func sshFields(_ item: ItemDetail) -> some View {
        let fields = item.fields
        if let type = fields?["key_type"]?.stringValue { row("Key type") { Text(type) } }
        if let fingerprint = fields?["fingerprint"]?.stringValue {
            row("Fingerprint") { Text(fingerprint).font(.system(.callout, design: .monospaced)).textSelection(.enabled) }
        }
        if let publicKey = fields?["public_key"]?.stringValue {
            row("Public key") {
                Text(publicKey).font(.system(.caption, design: .monospaced)).lineLimit(2).textSelection(.enabled)
            }
        }
        if fields?["has_private_key"] == .bool(true) {
            row("Private key") {
                if detail.revealed?.field == .privateKey {
                    concealed(.privateKey, noun: "Private key")
                } else {
                    Text("••••••••").font(.system(.body, design: .monospaced)).foregroundStyle(Theme.text2)
                        .accessibilityLabel("Private key, hidden")
                    Spacer()
                    Button("Reveal") { confirmPrivateKey = true }
                        .touchTarget()
                        .accessibilityIdentifier("detail.reveal.privateKey")
                    copyButton("Copy private key", id: "detail.copy.privateKey") { await copy(.privateKey, noun: "Private key") }
                }
            }
            .confirmationDialog("Reveal the private key?", isPresented: $confirmPrivateKey, titleVisibility: .visible) {
                Button("Reveal") { Task { await detail.reveal(.privateKey) } }
            } message: {
                Text("Only reveal this if you need to copy it somewhere safe.")
            }
        }
    }

    // MARK: pieces

    /// A concealed value: dots with Reveal and Copy, or the value with Hide.
    @ViewBuilder private func concealed(_ field: ConcealedField, noun: String) -> some View {
        let key = noun.lowercased().replacingOccurrences(of: " ", with: "")
        if let shown = detail.revealed, shown.field == field {
            Text(shown.value)
                .font(.system(.body, design: .monospaced)).textSelection(.enabled).lineLimit(field == .privateKey ? 6 : 1)
                .accessibilityIdentifier("detail.\(key).value")
            Spacer()
            Button("Hide") { detail.hide() }.touchTarget().accessibilityIdentifier("detail.hide.\(key)")
        } else {
            Text("••••••••").font(.system(.body, design: .monospaced)).foregroundStyle(Theme.text2)
                .accessibilityLabel("\(noun), hidden")
                .accessibilityIdentifier("detail.\(key).dots")
            Spacer()
            Button("Reveal") { Task { await detail.reveal(field) } }.touchTarget().accessibilityIdentifier("detail.reveal.\(key)")
        }
        copyButton("Copy \(noun.lowercased())", id: "detail.copy.\(key)") { await copy(field, noun: noun) }
    }

    private func copy(_ field: ConcealedField, noun: String) async {
        if let receipt = await detail.copy(field) {
            toast.show("\(noun) copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
        }
    }

    private func copyButton(_ label: String, id: String, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: { Image(systemName: "doc.on.doc").touchTarget() }
            .buttonStyle(.borderless)
            .help(label)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(Theme.text2)
            HStack(spacing: Theme.space2) { content() }
                .padding(Theme.space3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface1, in: RoundedRectangle(cornerRadius: Theme.radiusM))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusM).stroke(Theme.border))
        }
    }

    private func section<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        row(label, content: content)
    }
}

/// The current one-time code with a countdown that turns amber in the last 5 seconds (R-ITEM-5).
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
    }

    @ViewBuilder private var rowContent: some View {
        if let code = detail.totp {
            Text(code.code.groupedCode)
                .font(.system(.title3, design: .monospaced).weight(.semibold)).fixedSize()
                .foregroundStyle(code.secondsRemaining <= 5 ? Theme.warn : Theme.text1)
                .accessibilityLabel("One-time code")
                .accessibilityValue(code.code)
                .accessibilityIdentifier("detail.totp.code")
            ProgressView(value: Double(code.secondsRemaining), total: Double(max(code.period, 1)))
                .progressViewStyle(.linear).frame(minWidth: 24, idealWidth: 60, maxWidth: 80)
                .tint(code.secondsRemaining <= 5 ? Theme.warn : Theme.accent)
            Text("\(code.secondsRemaining) s").font(.caption).foregroundStyle(Theme.text2)
        } else {
            Text("––– –––").foregroundStyle(Theme.text3)
        }
        Spacer()
        Button {
            if let receipt = detail.copyTotp() {
                toast.show("One-time code copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
            }
        } label: { Image(systemName: "doc.on.doc").touchTarget() }
            .buttonStyle(.borderless).help("Copy one-time code").accessibilityLabel("Copy one-time code")
            .accessibilityIdentifier("detail.copy.totp")
    }
}
