#if os(macOS)
import AppKit
#endif
import SwiftUI
import UniformTypeIdentifiers
import UrkeyAppModel
import UrkeyKit

/// Creating or editing an item (screens.md §3.9, native-ui-refresh.md §6.3): a grouped form. Save and
/// Cancel are toolbar items (⌘Return and Esc), so they stay put while the form scrolls. On iOS the
/// back button is hidden: Cancel is the way out, and it discards the editor.
struct ItemEditorView: View {
    @Bindable var editor: ItemEditorModel
    let vault: VaultModel
    @State private var showGenerator = false
    @State private var generator: GeneratorModel
    @State private var showSSHImport = false
    @State private var showTotpAdd = false
    @Environment(\.popToList) private var popToList
    @ScaledMetric(relativeTo: .body) private var notesHeight: CGFloat = 90

    init(editor: ItemEditorModel, vault: VaultModel) {
        self.editor = editor
        self.vault = vault
        _generator = State(initialValue: vault.generatorModel())
    }

    var body: some View {
        Form {
            Section {
                if ItemKind(editor.type) == .login {
                    IconEditorHeader(editor: editor, heading: heading)
                } else {
                    HStack(spacing: Theme.space3) {
                        TypeTile(kind: ItemKind(editor.type), size: 44, iconPNG: editor.iconBase64, letterTitle: editor.title)
                        Text(heading)
                            .font(.title2.weight(.semibold))
                            .accessibilityIdentifier("editor.heading")
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .listRowBackground(Color.clear)

            if let error = editor.error {
                Section { Banner(kind: .error, text: error.message) }.listRowBackground(Color.clear)
            }

            Section {
                TextField("Title", text: $editor.title)
                    .accessibilityIdentifier("editor.title")
                if editor.titleMissing {
                    Label("Give it a title.", systemImage: "exclamationmark.circle.fill")
                        .font(.footnote).foregroundStyle(Theme.danger)
                }
            }

            switch ItemKind(editor.type) {
            case .login:
                loginFields
                TotpEditorSection(editor: editor, adding: $showTotpAdd)
            case .ssh: sshFields
            case .note, .unknown: EmptyView()
            }

            Section("Notes") {
                TextEditor(text: $editor.notes)
                    .font(.body).frame(minHeight: notesHeight)
                    .accessibilityLabel("Notes")
                    .accessibilityIdentifier("editor.notes")
            }
        }
        .formStyle(.grouped)
        .accessibilityIdentifier("editor.root")
        #if os(iOS)
        .navigationBarBackButtonHidden(true)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { vault.closeEditor(); popToList() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("editor.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(editor.isSaving ? "Saving…" : "Save") { Task { await editor.save() } }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(editor.isSaving)
                    .accessibilityIdentifier("editor.save")
            }
        }
        .sheet(isPresented: $showSSHImport) { SshImportView(editor: editor) }
        .sheet(isPresented: $showTotpAdd) { TotpAddSheet(editor: editor) }
    }

    /// Fixed strings only: the type name, never decrypted text.
    private var heading: String {
        "\(editor.id == nil ? "New" : "Edit") \(ItemKind(editor.type).name.lowercased())"
    }

    @ViewBuilder private var loginFields: some View {
        Section {
            TextField("Username or email", text: $editor.username)
                .plainTextEntry(email: true).accessibilityIdentifier("editor.username")
            HStack {
                SecureField("Password", text: $editor.password)
                    .accessibilityIdentifier("editor.password")
                Button { openGenerator() } label: { Image(systemName: "wand.and.stars").touchTarget() }
                    .buttonStyle(.borderless)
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
            TextField("Website (https://example.com)", text: $editor.url)
                .plainTextEntry()
                #if os(iOS)
                .keyboardType(.URL)
                #endif
                .accessibilityIdentifier("editor.url")
        } header: {
            Text("Login")
        }
    }

    @ViewBuilder private var sshFields: some View {
        Section {
            if let details = editor.sshDetails, !details.keyType.isEmpty {
                Text("\(details.keyType) · \(details.fingerprint)")
                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .accessibilityIdentifier("editor.sshDetails")
            } else {
                HStack(spacing: Theme.space3) {
                    Illustration(.noKeyImported)
                    Text("No key imported yet.").foregroundStyle(.secondary)
                }
            }
            Button("Import a private key…") { showSSHImport = true }
                .accessibilityIdentifier("editor.importSSH")
        } header: {
            Text("SSH key")
        } footer: {
            Text(Self.sshNote)
        }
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
        Form {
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
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(pem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("ssh.import")
                }
                .buttonStyle(.borderless)
            }
            .listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
        .dialogWidth(480)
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
