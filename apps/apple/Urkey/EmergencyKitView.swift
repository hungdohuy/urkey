#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI
import UniformTypeIdentifiers
import UrkeyAppModel

/// The Emergency Kit, shown once (screens.md §3.2, native-ui-refresh.md §6.6). A grouped form: each key
/// in its own section (monospaced, selectable), then Print and Save, then the confirmation. To continue,
/// the user types the last four characters of the Recovery Key, which proves it was saved.
struct EmergencyKitView: View {
    @Bindable var model: KitModel
    @State private var saved = false
    #if os(iOS)
    @State private var exportingFile = false
    #endif

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    #if os(macOS)
    /// A centred column: the two keys in selectable wells, a save button, the confirmation field and the
    /// one prominent Continue (macOS HIG: layout, forms).
    private var macBody: some View {
        MacColumn(width: 440) {
            VStack(alignment: .leading, spacing: Theme.space4) {
                VStack(spacing: Theme.space2) {
                    Illustration(.kit, size: 112)
                    Text("Your Emergency Kit").font(.title2.weight(.semibold)).accessibilityIdentifier("kit.title")
                    Text("Save these two keys somewhere safe, offline. UrKey can't recover them for you, and anyone who has them can open your vault.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                if !model.secretKeyText.isEmpty {
                    keyWell(
                        title: "Secret Key", detail: model.isDeviceOnly
                            ? "Needed, with your master password, to open a saved copy of your vault on another Mac."
                            : "Needed, with your master password, to sign in on a new device.",
                        value: model.secretKeyText, identifier: "kit.secretKey")
                }
                if !model.recoveryKeyText.isEmpty {
                    keyWell(
                        title: "Recovery Key", detail: "Needed if you forget your master password.",
                        value: model.recoveryKeyText, identifier: "kit.recoveryKey")
                }
                HStack {
                    Button("Save as a text file…") { saveAsText() }.accessibilityIdentifier("kit.save")
                    if saved { Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.ok) }
                }
                Form {
                    TextField("Confirm", text: $model.confirmationInput, prompt: Text("Last 4 characters"))
                        .textFieldStyle(.roundedBorder).plainTextEntry()
                        .accessibilityIdentifier("kit.confirmation")
                }
                .formStyle(.columns)
                Text("Type the last 4 characters of your \(model.confirmsRecoveryKey ? "Recovery" : "Secret") Key to continue.")
                    .font(.caption).foregroundStyle(.secondary)
                if model.confirmationWrong { Banner(kind: .error, text: "Those aren't the last 4 characters. Check your saved kit.") }
                if let error = model.error { Banner(kind: .error, text: error.message) }
                Button("Continue") { Task { await model.confirm() } }
                    .primaryAction()
                    .disabled(model.confirmationInput.isEmpty)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("kit.continue")
            }
        }
    }

    private func keyWell(title: String, detail: String, value: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            Text(title).font(.headline)
            Text(value)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.space3)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: Theme.radiusS))
                .accessibilityLabel(title)
                .accessibilityValue(value)
                .accessibilityIdentifier(identifier)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
    #endif

    #if os(iOS)
    private var iosBody: some View {
        Form {
            Section {
                VStack(spacing: Theme.space2) {
                    Illustration(.kit, size: 80)
                    Text("Your Emergency Kit").font(.title2.weight(.semibold)).accessibilityIdentifier("kit.title")
                    Text("Save these two keys somewhere safe, offline. UrKey can't recover them for you, and anyone who has them can open your vault.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            }
            .listRowBackground(Color.clear)

            if !model.secretKeyText.isEmpty {
                keySection(
                    title: "Secret Key",
                    detail: "Needed, with your master password, to sign in on a new device.",
                    value: model.secretKeyText, identifier: "kit.secretKey")
            }
            if !model.recoveryKeyText.isEmpty {
                keySection(
                    title: "Recovery Key",
                    detail: "Needed if you forget your master password.",
                    value: model.recoveryKeyText, identifier: "kit.recoveryKey")
            }

            Section {
                #if os(macOS)
                Button("Save as a text file…") { saveAsText() }
                    .accessibilityIdentifier("kit.save")
                #else
                // Print and Save to Files, no share sheet (ios-app.md Q-N4-4): the kit stays out of
                // messaging and cloud share targets by default.
                Button { printKit() } label: { Label("Print…", systemImage: "printer") }
                    .accessibilityIdentifier("kit.print")
                Button { exportingFile = true } label: { Label("Save to Files…", systemImage: "folder") }
                    .accessibilityIdentifier("kit.save")
                #endif
                if saved { Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.ok) }
            } header: {
                Text("Keep a copy")
            }

            Section {
                TextField("Last 4 characters", text: $model.confirmationInput)
                    .plainTextEntry()
                    .accessibilityIdentifier("kit.confirmation")
                if model.confirmationWrong { Banner(kind: .error, text: "Those aren't the last 4 characters. Check your saved kit.") }
                if let error = model.error { Banner(kind: .error, text: error.message) }
            } header: {
                Text("Confirm")
            } footer: {
                Text("Type the last 4 characters of your \(model.confirmsRecoveryKey ? "Recovery" : "Secret") Key to continue.")
            }

            Section {
                Button("Continue") { Task { await model.confirm() } }
                    .primaryAction()
                    .disabled(model.confirmationInput.isEmpty)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("kit.continue")
            }
            .listRowBackground(Color.clear)
        }
        .formStyle(.grouped)
        .scrollDismissesKeyboard(.interactively)
        .fileExporter(
            isPresented: $exportingFile, document: KitTextFile(text: kitText), contentType: .plainText,
            defaultFilename: "urkey-emergency-kit"
        ) { result in
            if case .success = result { saved = true }
        }
    }
    #endif

    /// The kit as plain text, for printing or storing offline.
    private var kitText: String {
        var lines = ["UrKey Emergency Kit", ""]
        if !model.secretKeyText.isEmpty { lines += ["Secret Key:   \(model.secretKeyText)"] }
        if !model.recoveryKeyText.isEmpty { lines += ["Recovery Key: \(model.recoveryKeyText)"] }
        if model.isDeviceOnly {
            lines += ["", "This vault is on one Mac only: \(AppBootstrap.defaultDeviceName).", "Opening a saved copy of it needs the master password and the Secret Key."]
        }
        lines += ["", "Keep this offline. Anyone with it can open your vault."]
        return lines.joined(separator: "\n")
    }

    private func keySection(title: String, detail: String, value: String, identifier: String) -> some View {
        Section {
            Text(value)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .accessibilityLabel(title)
                .accessibilityValue(value)
                .accessibilityIdentifier(identifier)
        } header: {
            Text(title)
        } footer: {
            Text(detail)
        }
    }

    #if os(macOS)
    /// The kit as text, for printing or storing offline. The user picks the place.
    private func saveAsText() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "urkey-emergency-kit.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try kitText.write(to: url, atomically: true, encoding: .utf8)
            saved = true
        } catch {
            saved = false
        }
    }
    #endif

    #if os(iOS)
    /// The system print dialog (AirPrint, or "Save as PDF" into Files). The text goes only to it.
    private func printKit() {
        let formatter = UISimpleTextPrintFormatter(text: kitText)
        formatter.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        formatter.perPageContentInsets = UIEdgeInsets(top: 72, left: 72, bottom: 72, right: 72)
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = "UrKey Emergency Kit"
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printFormatter = formatter
        controller.present(animated: true) { _, completed, _ in
            if completed { saved = true }
        }
    }
    #endif
}

#if os(iOS)
/// The kit text as a file for the Files picker (`fileExporter`).
struct KitTextFile: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    let text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
#endif
