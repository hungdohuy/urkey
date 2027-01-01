#if os(macOS)
import AppKit
#endif
import SwiftUI
import UniformTypeIdentifiers
import UrkeyAppModel
import UrkeyKit

/// Creating or editing an item (screens.md §3.9, native-ui-refresh.md "Item view and editor"): the cards of the item page with
/// their values as fields. Save and
/// Cancel (⌘Return and Esc) stay put while the form scrolls: in the toolbar on iOS, and on the Mac in a bar
/// above the item, where Edit and More are when it is shown (owner, 2026-12-28: the window toolbar holds the
/// list's buttons). On iOS the back button is hidden: Cancel is the way out.
struct ItemEditorView: View {
    @Bindable var editor: ItemEditorModel
    let vault: VaultModel
    #if os(macOS)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif
    @State private var showGenerator = false
    @State private var generator: GeneratorModel
    @State private var showSSHImport = false
    @State private var showTotpAdd = false
    @Environment(\.popToList) private var popToList
    #if os(macOS)
    @State private var moreExpanded = false
    #endif
    @State private var showPassword = false
    @ScaledMetric(relativeTo: .body) private var notesHeight: CGFloat = 90

    init(editor: ItemEditorModel, vault: VaultModel) {
        self.editor = editor
        self.vault = vault
        _generator = State(initialValue: vault.generatorModel())
    }

    var body: some View {
        content
            .accessibilityIdentifier("editor.root")
            #if os(iOS)
            .navigationBarBackButtonHidden(true)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .dialogPage()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { cancelButton }
                ToolbarItem(placement: .confirmationAction) { saveButton }
            }
            #endif
            .confirmDialog(
                "Discard your changes?", isPresented: Binding(get: { vault.asksToDiscard }, set: { if !$0 { vault.keepEditing() } }),
                message: "What you changed here is not saved and will be lost.",
                confirm: "Discard changes", cancel: "Keep editing"
            ) { vault.discardChanges() }
            .sheet(isPresented: $showSSHImport) { SshImportView(editor: editor) }
            .sheet(isPresented: $showTotpAdd) { TotpAddSheet(editor: editor) }
    }

    private var cancelButton: some View {
        Button("Cancel") { vault.leaveEditor { popToList() } }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("editor.cancel")
    }

    private var saveButton: some View {
        Button(editor.isSaving ? "Saving…" : "Save") { Task { await editor.save() } }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(editor.isSaving)
            .accessibilityIdentifier("editor.save")
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                header
                if let error = editor.error { Banner(kind: .error, text: error.message) }
                switch ItemKind(editor.type) {
                case .login: loginFields
                case .ssh: sshFields
                case .note, .unknown: EmptyView()
                }
                notes(minHeight: ItemKind(editor.type) == .login ? notesHeight : notesHeight * 2.4)
                if !vault.vaults.isEmpty {
                    HStack(spacing: Theme.space2) {
                        FieldLabel("Vault")
                        vaultPicker.labelsHidden().fixedSize()
                    }
                    .padding(.horizontal, Theme.space1)
                }
                TagsEditor(editor: editor).padding(.horizontal, Theme.space1)
            }
            .padding(.horizontal, pageMargin)
            .padding(.top, Theme.space2).padding(.bottom, Theme.space6)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        #if os(macOS)
        .safeAreaBar(edge: .top) { bar }
        #endif
        // One container, so that `editor.root` names it and not each button of the bar.
        .accessibilityElement(children: .contain)
        #if os(macOS)
        .onChange(of: editor.hasTotp, initial: true) { _, has in if has { moreExpanded = true } }
        #endif
    }

    /// A vault that is gone counts as Personal, as everywhere (ADR 0031).
    private var vaultPicker: some View {
        Picker("Vault", selection: Binding(
            get: { editor.vaultId.flatMap { id in vault.vaults.contains { $0.id == id } ? id : nil } },
            set: { editor.vaultId = $0 })
        ) { VaultChoices(vaults: vault.vaults) }
        .accessibilityIdentifier("editor.vault")
    }

    /// Fixed strings only: the type name, never decrypted text.
    private var heading: String {
        let kind = ItemKind(editor.type)
        // Secure Note and SSH Key are names (ui-language.md §2); "login" is a plain word.
        return "\(editor.id == nil ? "New" : "Edit") \(kind == .login ? "login" : kind.name)"
    }

    #if os(macOS)
    private static let sshNote = "Ed25519 and ECDSA P-256 keys can be used by the SSH agent. Other types are stored but not used."
    #else
    private static let sshNote = "The key is stored encrypted and syncs to your other devices. The SSH agent runs on your Mac."
    #endif

    private func openGenerator() {
        generator.generate()
        showGenerator = true
    }

    #if os(macOS)
    /// "Edit login", Cancel and Save: stays while the form scrolls.
    private var bar: some View {
        HStack(spacing: Theme.space2) {
            Text(heading).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text2).lineLimit(1)
                .accessibilityIdentifier("editor.heading")
            Spacer(minLength: Theme.space3)
            cancelButton.buttonStyle(PillButtonStyle())
            saveButton.buttonStyle(PillButtonStyle(kind: .accent))
        }
        .padding(.horizontal, Theme.space6).padding(.top, Theme.space6).padding(.bottom, Theme.space2)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
    }
    #endif

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            #if os(macOS)
            // Changing the icon by hand is off on the Mac for the alpha (owner, 2026-12-25): the tile only
            // shows it. To bring it back, use `IconEditorHeader` here for logins, as the iPhone does.
            titleLine
            if ItemKind(editor.type) == .login {
                Text(IconEditorHeader.note)
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("editor.icon.caption")
            }
            #else
            if ItemKind(editor.type) == .login {
                IconEditorHeader(editor: editor, heading: heading)
            } else {
                Text(heading).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text2).accessibilityIdentifier("editor.heading")
                titleLine
            }
            #endif
            if editor.titleMissing {
                Label("Give it a title.", icon: .error)
                    .font(.footnote).foregroundStyle(Theme.danger)
            }
        }
    }

    private var titleLine: some View {
        HStack(spacing: Theme.space3) {
            TypeTile(kind: ItemKind(editor.type), size: 60, iconPNG: editor.iconBase64, letterTitle: editor.title)
            EditorTitleField(title: $editor.title)
        }
    }

    @ViewBuilder private var loginFields: some View {
        FieldCard {
            CardRow("Username") {
                CardInput(label: "Username", prompt: "username or email", text: $editor.username)
                    .plainTextEntry(email: true).accessibilityIdentifier("editor.username")
            }
            CardRow("Password") {
                Group {
                    if showPassword {
                        CardInput(label: "Password", prompt: "password", text: $editor.password)
                            .font(.system(.body, design: .monospaced))
                    } else {
                        SecureField("Password", text: $editor.password, prompt: Text("password"))
                            .textFieldStyle(.plain).labelsHidden()
                    }
                }
                .accessibilityIdentifier("editor.password")
            } trailing: {
                RowIconButton(icon: showPassword ? .hide : .show, label: showPassword ? "Hide password" : "Show password", id: "editor.password.toggle") {
                    showPassword.toggle()
                }
                Button { openGenerator() } label: { Image(.generate).imageScale(.medium).frame(width: rowIconSize, height: rowIconSize) }
                    .buttonStyle(IconPressStyle()).foregroundStyle(Theme.accent)
                    .help("Generate a password").accessibilityLabel("Generate a password")
                    .accessibilityIdentifier("editor.generate")
                    .popover(isPresented: $showGenerator, arrowEdge: .bottom) {
                        GeneratorView(model: generator, onUse: {
                            editor.usePassword(from: generator)
                            showGenerator = false
                        })
                        .adaptiveSheet()
                    }
            }
        }
        // One website: the model keeps a single address (`url`), so there is no "add another website" row.
        FieldCard {
            CardRow("Website") {
                CardInput(label: "Website", prompt: "https://example.com", text: $editor.url)
                    .plainTextEntry(url: true).accessibilityIdentifier("editor.url")
            }
        }
        #if os(macOS)
        SoftCard {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(reduceMotion ? nil : Motion.quick) { moreExpanded.toggle() }
                } label: {
                    HStack(spacing: Theme.space2) {
                        Image(.add)
                        Text("Add more")
                        Spacer(minLength: 0)
                        Image(.unfolds).font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(moreExpanded ? 180 : 0))
                    }
                    .font(.body.weight(.medium))
                    .padding(.horizontal, Theme.space4).padding(.vertical, Theme.space3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                // One accessibility element with one label, not one per symbol and text inside the button.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Add more")
                .accessibilityValue(moreExpanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("editor.addMore")
                if moreExpanded {
                    Rectangle().fill(Theme.border.opacity(0.6)).frame(height: 1)
                    TotpEditorBlock(editor: editor, adding: $showTotpAdd)
                        .padding(.horizontal, Theme.space4).padding(.vertical, Theme.space3)
                }
            }
        }
        #else
        SoftCard {
            TotpEditorBlock(editor: editor, adding: $showTotpAdd).padding(.horizontal, Theme.space4).padding(.vertical, Theme.space3)
        }
        #endif
    }

    @ViewBuilder private var sshFields: some View {
        FieldCard {
            CardRow("SSH key") {
                if let details = editor.sshDetails, !details.keyType.isEmpty {
                    Text("\(details.keyType) · \(details.fingerprint)")
                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .accessibilityIdentifier("editor.sshDetails")
                } else {
                    HStack(spacing: Theme.space3) {
                        Illustration(.noKeyImported)
                        Text("No key imported yet.").foregroundStyle(Theme.text2)
                    }
                }
            }
            Button { showSSHImport = true } label: {
                Label("Import a private key…", icon: .importFile)
                    .font(.body.weight(.medium))
                    .padding(.horizontal, Theme.space4).padding(.vertical, Theme.space3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .accessibilityIdentifier("editor.importSSH")
        }
        Text(Self.sshNote).font(.footnote).foregroundStyle(Theme.text2).padding(.horizontal, Theme.space1)
    }

    private func notes(minHeight: CGFloat) -> some View {
        SoftCard {
            VStack(alignment: .leading, spacing: 2) {
                FieldLabel("Notes")
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $editor.notes)
                        .font(.body).scrollContentBackground(.hidden)
                        .frame(minHeight: minHeight)
                        .padding(.horizontal, -5).padding(.vertical, -4)
                        .accessibilityLabel("Notes")
                        .accessibilityIdentifier("editor.notes")
                    if editor.notes.isEmpty {
                        Text("Add any notes about this item here.").foregroundStyle(Theme.text3)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            }
            .padding(.horizontal, Theme.space4).padding(.vertical, Theme.space3)
        }
    }
}

/// The tags row of the editor: chips with a remove button, and an "Add tag" pill that turns into a field.
struct TagsEditor: View {
    @Bindable var editor: ItemEditorModel
    @State private var adding = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            FieldLabel("Tags")
            FlowLayout {
                ForEach(editor.tags, id: \.self) { tag in
                    TagChip(tag: tag) { editor.removeTag(tag) }
                }
                if adding {
                    TextField("Tag", text: $draft, prompt: Text("new tag"))
                        .textFieldStyle(.plain).font(.callout).frame(width: 110)
                        .focused($focused)
                        .onSubmit(commit)
                        #if os(macOS)
                        .onExitCommand { draft = ""; adding = false }
                        #else
                        .textInputAutocapitalization(.never).submitLabel(.done).frame(minHeight: 30)
                        #endif
                        .onChange(of: focused) { _, now in if !now { commit() } }
                        .padding(.horizontal, Theme.space3).padding(.vertical, Theme.space1 + 1)
                        .background(Capsule().fill(Theme.surface0))
                        .overlay(Capsule().strokeBorder(Theme.accent, lineWidth: 1.5))
                        .accessibilityIdentifier("editor.tags.field")
                } else if editor.tags.count < ItemEditorModel.maxTags {
                    AddPill(title: "Add tag", id: "editor.tags.add") { adding = true; focused = true }
                }
            }
        }
    }

    private func commit() {
        editor.addTag(draft)
        draft = ""
        adding = false
    }
}

/// Importing an OpenSSH private key (screens.md §3.10). The key text and passphrase exist as
/// `String`s only while this sheet is open; they are emptied when it closes.
struct SshImportView: View {
    @Environment(\.dismiss) private var dismiss
    let editor: ItemEditorModel
    @State private var pem = ""
    @State private var passphrase = ""
    @State private var message: String?
    #if os(iOS)
    @State private var choosingFile = false
    #endif

    var body: some View {
        CardForm {
            Section {
                TextEditor(text: $pem)
                    .font(.system(.caption, design: .monospaced)).frame(minHeight: 140)
                    .plainTextEntry()
                    .accessibilityLabel("Private key")
                    .accessibilityIdentifier("ssh.pem")
                #if os(macOS)
                Button("Choose file…") { chooseFile() }.accessibilityIdentifier("ssh.choose")
                #else
                Button("Choose file…") { choosingFile = true }.accessibilityIdentifier("ssh.choose")
                #endif
            } header: {
                Text("Import an SSH key")
            } footer: {
                Text("Paste the private key, or choose the file. A key protected by a passphrase needs it once, here.")
            }
            Section {
                SecureField("Passphrase (if any)", text: $passphrase)
                    .accessibilityIdentifier("ssh.passphrase")
                if let message { Banner(kind: .error, text: message) }
            }
            Section {
                HStack {
                    Spacer()
                    Button("Cancel") { clear(); dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Import") { importKey() }
                        .dialogAction()
                        .keyboardShortcut(.defaultAction)
                        .disabled(pem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("ssh.import")
                }
                .dialogButton().buttonStyle(.borderless)
            }
            .listRowBackground(Color.clear)
        }
        .dialogWidth(480).dialogPage()
        #if os(iOS)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data, .plainText]) { result in readFile(result) }
        #endif
    }

    #if os(macOS)
    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        pem = text
    }
    #else
    /// The Files picker hands over a security-scoped URL; the text is read once and the access ends.
    private func readFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            pem = text
            message = nil
        } else {
            message = "That file could not be read as text."
        }
    }
    #endif

    private func importKey() {
        do {
            try editor.importSSHKey(pem: SecretBytes(utf8: pem), passphrase: SecretBytes(utf8: passphrase))
            clear()
            dismiss()
        } catch let error as UrkeyError {
            message = error.message
        } catch {
            message = "That key could not be read."
        }
    }

    private func clear() {
        pem = ""
        passphrase = ""
    }
}
