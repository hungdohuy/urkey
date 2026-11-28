import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// One open item (screens.md §3.8, native-ui-refresh.md §6.3): a grouped form, one section per field.
/// Concealed values stay hidden until asked for, hide again after 30 seconds and on lock, and copying
/// never shows them. Every button in a row is `.borderless`, otherwise a tap anywhere in the row would
/// fire the first button (Reveal next to Copy). Edit and More are in the toolbar on iOS and in the header on the Mac. The item's title is
/// in the form, never in the navigation title (§3.8).
struct ItemDetailView: View {
    @Environment(ToastCenter.self) private var toast
    @Environment(\.openURL) private var openURL
    @Environment(\.popToList) private var popToList
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable var detail: ItemDetailModel
    let vault: VaultModel
    @State private var confirmDelete = false
    @State private var confirmPrivateKey = false

    var body: some View {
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
        .confirmationDialog("Delete this item?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await vault.delete(detail.id); popToList() } }
        } message: {
            Text("It is removed from all your devices the next time they sync.")
        }
    }

    // MARK: header

    private func header(_ item: ItemDetail) -> some View {
        HStack(spacing: Theme.space3) {
            TypeTile(kind: ItemKind(item.type), size: 44, iconPNG: item.iconPng, letterTitle: item.title, identifier: "detail.icon")
            VStack(alignment: .leading) {
                Text(item.title).font(.title2.weight(.semibold)).accessibilityIdentifier("detail.title")
                Text(ItemKind(item.type).name).font(.subheadline).foregroundStyle(.secondary)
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

    private func editButton(_ item: ItemDetail) -> some View {
        Button("Edit") { Task { await vault.edit(detail.id) } }
            .disabled(!item.editable)
            .accessibilityIdentifier("detail.edit")
    }

    private var moreMenu: some View {
        Menu {
            Button("Delete", role: .destructive) { confirmDelete = true }.accessibilityIdentifier("detail.delete")
        } label: {
            Label("More", systemImage: "ellipsis")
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
                                Button("Open") { openURL(url) }.touchTarget().accessibilityIdentifier("detail.open.url")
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
            .confirmationDialog("Reveal the private key?", isPresented: $confirmPrivateKey, titleVisibility: .visible) {
                Button("Reveal") { Task { await detail.reveal(.privateKey) } }
            } message: {
                Text("Only reveal this if you need to copy it somewhere safe.")
            }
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

    private func copy(_ field: ConcealedField, noun: String) async {
        if let receipt = await detail.copy(field) {
            toast.show("\(noun) copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
        }
    }

    private func copyButton(_ label: String, id: String, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: { Image(systemName: "doc.on.doc").touchTarget() }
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
        } else {
            Text("––– –––").foregroundStyle(.tertiary)
        }
        Spacer(minLength: 0)
        Button {
            if let receipt = detail.copyTotp() {
                toast.show("One-time code copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
            }
        } label: { Image(systemName: "doc.on.doc").touchTarget() }
            .help("Copy one-time code").accessibilityLabel("Copy one-time code")
            .accessibilityIdentifier("detail.copy.totp")
    }
}
