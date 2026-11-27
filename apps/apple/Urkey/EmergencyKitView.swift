#if os(macOS)
import AppKit
#endif
import SwiftUI
import UrkeyAppModel

/// The Emergency Kit, shown once (screens.md §3.2). To continue, the user types the last four
/// characters of the Recovery Key, which proves it was saved.
struct EmergencyKitView: View {
    @Bindable var model: KitModel
    @State private var saved = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                Text("Your Emergency Kit").font(.title2.weight(.semibold)).accessibilityIdentifier("kit.title")
                Text("Save these two keys somewhere safe, offline. UrKey can't recover them for you, and anyone who has them can open your vault.")
                    .font(.callout).foregroundStyle(Theme.text2)

                if !model.secretKeyText.isEmpty {
                    keyBlock(
                        title: "Secret Key",
                        detail: "Needed, with your master password, to sign in on a new device.",
                        value: model.secretKeyText, identifier: "kit.secretKey")
                }
                if !model.recoveryKeyText.isEmpty {
                    keyBlock(
                        title: "Recovery Key",
                        detail: "Needed if you forget your master password.",
                        value: model.recoveryKeyText, identifier: "kit.recoveryKey")
                }

                HStack {
                    #if os(macOS)
                    Button("Save as a text file…") { saveAsText() }
                        .accessibilityIdentifier("kit.save")
                    #endif
                    if saved { Text("Saved").font(.callout).foregroundStyle(Theme.ok) }
                }

                Divider()
                Text("Type the last 4 characters of your \(model.confirmsRecoveryKey ? "Recovery" : "Secret") Key to continue.")
                    .font(.callout.weight(.medium))
                TextField("Last 4 characters", text: $model.confirmationInput)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 180)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("kit.confirmation")
                if model.confirmationWrong { Banner(kind: .error, text: "Those aren't the last 4 characters. Check your saved kit.") }
                if let error = model.error { Banner(kind: .error, text: error.message) }
                Button("Continue") { Task { await model.confirm() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("kit.continue")
            }
            .padding(Theme.space8)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }

    private func keyBlock(title: String, detail: String, value: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(Theme.text2)
            Text(value)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .padding(Theme.space3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface2, in: RoundedRectangle(cornerRadius: Theme.radiusM))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusM).stroke(Theme.border))
                .accessibilityLabel(title)
                .accessibilityValue(value)
                .accessibilityIdentifier(identifier)
        }
    }

    #if os(macOS)
    /// The kit as text, for printing or storing offline. The user picks the place.
    private func saveAsText() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "urkey-emergency-kit.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var lines = ["UrKey Emergency Kit", ""]
        if !model.secretKeyText.isEmpty { lines += ["Secret Key:   \(model.secretKeyText)"] }
        if !model.recoveryKeyText.isEmpty { lines += ["Recovery Key: \(model.recoveryKeyText)"] }
        lines += ["", "Keep this offline. Anyone with it can open your vault."]
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            saved = true
        } catch {
            saved = false
        }
    }
    #endif
}
