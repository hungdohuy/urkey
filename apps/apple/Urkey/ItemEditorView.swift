#if os(macOS)
import AppKit
#endif
import SwiftUI
import UniformTypeIdentifiers
import UrkeyAppModel
import UrkeyKit

/// Creating or editing an item (screens.md §3.9). Save is ⌘Return, Cancel is Esc.
struct ItemEditorView: View {
    @Bindable var editor: ItemEditorModel
    let vault: VaultModel
    @State private var showGenerator = false
    @State private var generator: GeneratorModel
    @State private var showSSHImport = false
    @Environment(\.popToList) private var popToList

    init(editor: ItemEditorModel, vault: VaultModel) {
        self.editor = editor
        self.vault = vault
        _generator = State(initialValue: vault.generatorModel())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                HStack(spacing: Theme.space3) {
                    TypeTile(kind: ItemKind(editor.type), size: 44)
                    Text(editor.id == nil ? "New \(ItemKind(editor.type).name.lowercased())" : "Edit \(ItemKind(editor.type).name.lowercased())")
                        .font(.title2.weight(.semibold))
                        .accessibilityIdentifier("editor.heading")
                }
                if let error = editor.error { Banner(kind: .error, text: error.message) }

                field("Title") {
                    TextField("Title", text: $editor.title).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("editor.title")
                }
                if editor.titleMissing { Text("Give it a title.").font(.caption).foregroundStyle(Theme.danger) }

                switch ItemKind(editor.type) {
                case .login: loginFields
                case .ssh: sshFields
                case .note, .unknown: EmptyView()
                }

                field("Notes") {
                    TextEditor(text: $editor.notes)
                        .font(.body).frame(minHeight: 90)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusS).stroke(Theme.border))
                        .accessibilityIdentifier("editor.notes")
                }

                HStack {
                    Spacer()
                    Button("Cancel") { vault.closeEditor(); popToList() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("editor.cancel")
                    Button(editor.isSaving ? "Saving…" : "Save") { Task { await editor.save() } }
                        .buttonStyle(.borderedProminent).tint(Theme.accent)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(editor.isSaving)
                        .accessibilityIdentifier("editor.save")
                }
            }
            .padding(Theme.space6)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("editor.root")
        .sheet(isPresented: $showSSHImport) { SshImportView(editor: editor) }
    }

    @ViewBuilder private var loginFields: some View {
        field("Username") {
            TextField("Username or email", text: $editor.username).textFieldStyle(.roundedBorder)
                .plainTextEntry(email: true).accessibilityIdentifier("editor.username")
        }
        field("Password") {
            HStack {
                SecureField("Password", text: $editor.password).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("editor.password")
                Button { openGenerator() } label: { Image(systemName: "wand.and.stars").touchTarget() }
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
        field("Website") {
            TextField("https://example.com", text: $editor.url).textFieldStyle(.roundedBorder)
                .plainTextEntry()
                #if os(iOS)
                .keyboardType(.URL)
                #endif
                .accessibilityIdentifier("editor.url")
        }
    }

    @ViewBuilder private var sshFields: some View {
        field("SSH key") {
            VStack(alignment: .leading, spacing: Theme.space2) {
                if let details = editor.sshDetails, !details.keyType.isEmpty {
                    Text("\(details.keyType) · \(details.fingerprint)")
                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .accessibilityIdentifier("editor.sshDetails")
                } else {
                    Text("No key imported yet.").foregroundStyle(Theme.text2)
                }
                Button("Import a private key…") { showSSHImport = true }
                    .accessibilityIdentifier("editor.importSSH")
                Text(Self.sshNote)
                    .font(.caption).foregroundStyle(Theme.text3)
            }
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

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(Theme.text2)
            content()
        }
    }
}

/// The password generator (screens.md §3.11): Random or Passphrase, with a live preview.
struct GeneratorView: View {
    @Environment(AppModel.self) private var app
    @Environment(ToastCenter.self) private var toast
    @Bindable var model: GeneratorModel
    var onUse: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Picker("Kind", selection: $model.kind) {
                Text("Random").tag(GeneratorModel.Kind.password)
                Text("Passphrase").tag(GeneratorModel.Kind.passphrase)
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("generator.kind")
            .onChange(of: model.kind) { _, _ in model.generate() }

            if model.kind == .password {
                // No fixed label width: at accessibility sizes the label stacks above the slider.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.space1))
                    : AnyLayout(HStackLayout(spacing: Theme.space3))
                layout {
                    Text("Length \(model.passwordOptions.length)").font(.callout).monospacedDigit().fixedSize()
                    Slider(value: lengthBinding, in: 8...64, step: 1).accessibilityLabel("Length")
                        .accessibilityIdentifier("generator.length")
                }
                Toggle("Digits", isOn: $model.passwordOptions.digits)
                Toggle("Symbols", isOn: $model.passwordOptions.symbols)
                Toggle("Avoid look-alike characters", isOn: $model.passwordOptions.avoidLookalikes)
            } else {
                Stepper("Words: \(model.passphraseOptions.words)", value: $model.passphraseOptions.words, in: 4...10)
                Toggle("Capitalize", isOn: $model.passphraseOptions.capitalize)
            }

            if let value = model.value {
                Text(value)
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .padding(Theme.space3).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface0, in: RoundedRectangle(cornerRadius: Theme.radiusS))
                    .accessibilityIdentifier("generator.value")
                if let bits = model.bits { Text("About \(bits.bitsText) of strength").font(.caption).foregroundStyle(Theme.text2) }
            }
            if let error = model.error { Banner(kind: .error, text: error.message) }

            HStack {
                Button("Regenerate") { model.generate() }.accessibilityIdentifier("generator.regenerate")
                Button("Copy") {
                    if let value = model.value {
                        let receipt = app.copyToClipboard(value)
                        toast.show("Password copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
                    }
                }
                .accessibilityIdentifier("generator.copy")
                Spacer()
                if let onUse {
                    Button("Use") { onUse() }.buttonStyle(.borderedProminent).tint(Theme.accent)
                        .accessibilityIdentifier("generator.use")
                }
            }
        }
        .padding(Theme.space4)
        .dialogWidth(320)
        .onChange(of: model.passwordOptions) { _, _ in model.generate() }
        .onChange(of: model.passphraseOptions) { _, _ in model.generate() }
        .onAppear { if model.value == nil { model.generate() } }
    }

    private var lengthBinding: Binding<Double> {
        Binding(get: { Double(model.passwordOptions.length) }, set: { model.passwordOptions.length = Int($0) })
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
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Import an SSH key").font(.title3.weight(.semibold))
            Text("Paste the private key, or choose the file. A key protected by a passphrase needs it once, here.")
                .font(.callout).foregroundStyle(Theme.text2)
            TextEditor(text: $pem)
                .font(.system(.caption, design: .monospaced)).frame(minHeight: 140)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusS).stroke(Theme.border))
                .plainTextEntry()
                .accessibilityIdentifier("ssh.pem")
            HStack {
                #if os(macOS)
                Button("Choose file…") { chooseFile() }.accessibilityIdentifier("ssh.choose")
                #else
                Button("Choose file…") { choosingFile = true }.accessibilityIdentifier("ssh.choose")
                #endif
                SecureField("Passphrase (if any)", text: $passphrase).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("ssh.passphrase")
            }
            if let message { Banner(kind: .error, text: message) }
            HStack {
                Spacer()
                Button("Cancel") { clear(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import") { importKey() }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(pem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("ssh.import")
            }
        }
        .padding(Theme.space6)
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
