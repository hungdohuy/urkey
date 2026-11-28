#if os(macOS)
import AppKit
#endif
#if os(iOS)
import PhotosUI
#endif
import SwiftUI
import UniformTypeIdentifiers
import UrkeyAppModel
import UrkeyKit

/// The one-time password part of the login editor (screens.md §3.9, R-ITEM-5): an "Add" row when there
/// is none, and the live code with Advanced settings and Remove when there is. The code is computed
/// from the settings being edited, so it can be compared with the service's before saving. The add
/// sheet belongs to the form (`ItemEditorView`): the Add button goes away once a code is set.
struct TotpEditorSection: View {
    @Bindable var editor: ItemEditorModel
    @Binding var adding: Bool

    var body: some View {
        Section {
            if editor.hasTotp {
                TotpEditRow(editor: editor)
            } else {
                Button { adding = true } label: {
                    Label("Add one-time password", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("editor.totp.add")
            }
        } header: {
            Text("One-time password")
        }
    }
}

#if os(macOS)
/// The one-time password block inside the Mac editor's "Add more" card: the add button, or the live
/// code with Advanced settings and Remove.
struct TotpEditorBlock: View {
    @Bindable var editor: ItemEditorModel
    @Binding var adding: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            FieldLabel("one-time password")
            if editor.hasTotp {
                TotpEditRow(editor: editor)
            } else {
                Button { adding = true } label: {
                    Label("Add one-time password", systemImage: "plus.circle").font(.body.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .accessibilityIdentifier("editor.totp.add")
            }
        }
    }
}
#endif

/// The code of the settings being edited, with its Advanced settings and a Remove button.
struct TotpEditRow: View {
    @Bindable var editor: ItemEditorModel
    @State private var showAdvanced = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.space3) { summary }
                VStack(alignment: .leading, spacing: Theme.space2) { summary }
            }
            .task(id: Int(context.date.timeIntervalSince1970)) { editor.refreshTotpPreview(at: context.date) }
        }
        DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
            Picker("Algorithm", selection: $editor.totpAlgorithm) {
                ForEach(ItemEditorModel.totpAlgorithms, id: \.self) { Text($0).tag($0) }
            }
            .accessibilityIdentifier("editor.totp.algorithm")
            Stepper("Digits: \(editor.totpDigits)", value: $editor.totpDigits, in: 6...8)
                .accessibilityIdentifier("editor.totp.digits")
            Stepper("Period: \(editor.totpPeriod) s", value: $editor.totpPeriod, in: 15...120, step: 5)
                .accessibilityIdentifier("editor.totp.period")
            TextField("Issuer", text: $editor.totpIssuer).plainTextEntry()
                .accessibilityIdentifier("editor.totp.issuer")
            TextField("Account", text: $editor.totpAccount).plainTextEntry(email: true)
                .accessibilityIdentifier("editor.totp.account")
        }
        .accessibilityIdentifier("editor.totp.advanced")
    }

    @ViewBuilder private var summary: some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            if let code = editor.totpPreview {
                let low = code.secondsRemaining <= 5
                Text(code.code.groupedCode)
                    .font(.system(.title3, design: .monospaced).weight(.semibold)).fixedSize()
                    .foregroundStyle(low ? Theme.warn : Color.primary)
                    .accessibilityLabel("One-time code")
                    .accessibilityValue(code.code)
                    .accessibilityIdentifier("editor.totp.code")
            } else {
                Text("––– –––").foregroundStyle(.tertiary)
                    .accessibilityLabel("No code yet")
                    .accessibilityIdentifier("editor.totp.code")
            }
            if let caption {
                Text(caption).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("editor.totp.caption")
            }
        }
        Spacer(minLength: 0)
        Button("Remove", role: .destructive) { editor.removeTotp() }
            .buttonStyle(.borderless)
            #if os(macOS)
            .foregroundStyle(Theme.danger)
            #endif
            .accessibilityIdentifier("editor.totp.remove")
    }

    private var caption: String? {
        let parts = [editor.totpIssuer, editor.totpAccount].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Adding a one-time password: paste a setup link or key, or read a QR code (decoded on this device,
/// the image goes nowhere). The Mac has no camera or screen capture here: save or copy the QR image,
/// then choose, paste or drop it. iPhone and iPad can also scan with the camera or pick a photo.
struct TotpAddSheet: View {
    @Environment(\.dismiss) private var dismiss
    let editor: ItemEditorModel
    @State private var input = ""
    @State private var notice: String?
    @FocusState private var fieldFocused: Bool
    #if os(macOS)
    @State private var choosingImage = false
    @State private var dropTargeted = false
    #else
    @State private var scanning = false
    @State private var scanFailure: QRScannerView.Failure?
    @State private var photo: PhotosPickerItem?
    #endif

    private static let noCodeMessage = "No QR code was found in that image."

    var body: some View {
        Form {
            #if os(iOS)
            if scanning { scannerSection }
            #endif
            if let message = notice ?? editor.totpMessage {
                Section { Banner(kind: .error, text: message) }.listRowBackground(Color.clear)
            }
            Section {
                TextField("Setup link or key", text: $input, axis: .vertical)
                    .lineLimit(1...4)
                    .plainTextEntry()
                    .focused($fieldFocused)
                    .onSubmit(submit)
                    .submitsOnReturn(submit)
                    .accessibilityIdentifier("editor.totp.field")
            } header: {
                Text("Paste a setup link or key")
            } footer: {
                Text("An otpauth:// link, or the secret key the service shows. Spaces and capitals do not matter.")
            }
            Section {
                imageActions
            } header: {
                Text("Or use a QR code")
            } footer: {
                Text(Self.imageNote)
            }
            Section {
                HStack {
                    Spacer()
                    Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("editor.totp.cancel")
                    Button("Add") { submit() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("editor.totp.submit")
                }
                .buttonStyle(.borderless)
            }
            .listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
        .dialogWidth(480)
        .accessibilityIdentifier("editor.totp.sheet")
        .onAppear { fieldFocused = true }
        .onDisappear { input = "" }
        #if os(macOS)
        .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.image]) { result in importFile(result) }
        .onPasteCommand(of: [.image, .fileURL]) { providers in _ = read(providers) }
        .onDrop(of: [.image, .fileURL], isTargeted: $dropTargeted) { providers in read(providers) }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: Theme.radiusM).strokeBorder(Theme.accent, lineWidth: 2).padding(Theme.space2)
            }
        }
        #else
        .onChange(of: photo) { _, item in if let item { Task { await load(item) } } }
        #endif
    }

    // MARK: actions

    @ViewBuilder private var imageActions: some View {
        #if os(macOS)
        Button { choosingImage = true } label: { Label("Choose QR image…", systemImage: "photo") }
            .buttonStyle(.borderless).accessibilityIdentifier("editor.totp.choose")
        Button { pasteImage() } label: { Label("Paste QR image", systemImage: "doc.on.clipboard") }
            .buttonStyle(.borderless).accessibilityIdentifier("editor.totp.pasteImage")
        #else
        Button { startScanning() } label: { Label("Scan QR code", systemImage: "qrcode.viewfinder") }
            .buttonStyle(.borderless).accessibilityIdentifier("editor.totp.scan")
        PhotosPicker(selection: $photo, matching: .images) { Label("Choose from Photos", systemImage: "photo") }
            .buttonStyle(.borderless).accessibilityIdentifier("editor.totp.photos")
        Button { pasteImage() } label: { Label("Paste QR image", systemImage: "doc.on.clipboard") }
            .buttonStyle(.borderless).accessibilityIdentifier("editor.totp.pasteImage")
        #endif
    }

    #if os(macOS)
    private static let imageNote = "Save the QR code as an image, or copy it, then choose, paste or drop it here. It is read on this Mac and never uploaded."
    #else
    private static let imageNote = "The camera is used only to read the code. Nothing is saved or sent."
    #endif

    private func submit() {
        notice = nil
        if editor.setTotp(from: input) { close() }
    }

    private func close() {
        input = ""
        dismiss()
    }

    /// Takes decoded QR text. Reports "no code" for an image without one.
    private func accept(_ codes: [String]) {
        notice = nil
        if codes.isEmpty {
            notice = Self.noCodeMessage
        } else if editor.setTotp(fromScanned: codes) {
            close()
        }
    }

    /// Decodes the first image among dropped or pasted items, off the main actor.
    private func read(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) else {
            return false
        }
        let done: @MainActor ([String]) -> Void = { accept($0) }
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            let codes = data.map { QRDecoder.decode(imageData: $0) } ?? []
            Task { @MainActor in done(codes) }
        }
        return true
    }

    #if os(macOS)
    private func pasteImage() {
        let board = NSPasteboard.general
        if let data = board.data(forType: .png) ?? board.data(forType: .tiff) {
            accept(QRDecoder.decode(imageData: data))
        } else {
            notice = "There is no image on the clipboard."
        }
    }

    /// The open panel hands over a security-scoped URL; the image is read once and the access ends.
    private func importFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url) { accept(QRDecoder.decode(imageData: data)) } else { notice = "That file could not be read." }
    }
    #else
    private func pasteImage() {
        if let data = UIPasteboard.general.image?.pngData() {
            accept(QRDecoder.decode(imageData: data))
        } else {
            notice = "There is no image on the clipboard."
        }
    }

    private func load(_ item: PhotosPickerItem) async {
        defer { photo = nil }
        if let data = try? await item.loadTransferable(type: Data.self) {
            accept(QRDecoder.decode(imageData: data))
        } else {
            notice = "That photo could not be read."
        }
    }

    private func startScanning() {
        notice = nil
        scanFailure = nil
        scanning = true
    }

    @ViewBuilder private var scannerSection: some View {
        Section {
            if let scanFailure {
                Banner(kind: .warning, text: scanFailure == .denied
                    ? "Camera access is off for UrKey. Allow it in Settings, or choose a photo or paste the link instead."
                    : "The camera isn't available on this device. Choose a photo or paste the link instead.")
                    .accessibilityIdentifier("editor.totp.scanMessage")
                if scanFailure == .denied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(.borderless)
                }
            } else {
                QRScannerView(
                    onCode: { code in
                        if editor.setTotp(fromScanned: [code]) { scanning = false; close() }
                    },
                    onFailure: { scanFailure = $0 }
                )
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusM))
                .accessibilityLabel("Camera: point it at the QR code")
                .accessibilityIdentifier("editor.totp.camera")
            }
            Button("Stop scanning") { scanning = false }
                .buttonStyle(.borderless).accessibilityIdentifier("editor.totp.stopScan")
        } header: {
            Text("Scan a QR code")
        }
    }
    #endif
}
