#if os(macOS)
import AppKit
import SwiftUI
import UrkeyAppModel
import UrkeyKit

// The screens of a vault on this Mac only (ADR 0027 §7, screens.md §3.15): recovery on the Mac, the
// backup reminder and deleting the only copy. Setting one up is `CreateDeviceOnlyForm`.

/// The Recovery Key steps in place of the lock screen. No email and no server: the vault is here.
struct DeviceRecoveryView: View {
    private enum Field { case key, password }

    @Bindable var model: DeviceRecoveryModel
    let onDelete: () -> Void
    @FocusState private var focus: Field?

    var body: some View {
        MacColumn {
            VStack(alignment: .leading, spacing: Theme.space4) {
                VStack(spacing: Theme.space2) {
                    Illustration(.recovery, size: 112)
                    Text(model.step == .recoveryKey ? "Use your Recovery Key" : "Choose a new master password")
                        .font(.title2.weight(.semibold)).accessibilityIdentifier("device.recovery.title")
                    Text(model.step == .recoveryKey
                        ? "Enter the Recovery Key from your Emergency Kit. It opens the vault on this Mac; nothing is removed."
                        : "Every item stays. You get a new Secret Key and Recovery Key, and the old ones stop working.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                Form {
                    switch model.step {
                    case .recoveryKey:
                        SecureField("Recovery Key", text: $model.recoveryKeyText, prompt: Text("UKR1-…"))
                            .focused($focus, equals: .key)
                            .accessibilityIdentifier("device.recovery.key")
                            .fieldBox("Recovery Key")
                    case .newPassword:
                        SecureField("New password", text: $model.newPassword, prompt: Text("At least 10 characters"))
                            .focused($focus, equals: .password)
                            .accessibilityIdentifier("device.recovery.newPassword")
                            .fieldBox("New password")
                        SecureField("Repeat password", text: $model.confirmNewPassword, prompt: Text("Same password"))
                            .accessibilityIdentifier("device.recovery.confirm")
                            .fieldBox("Repeat password")
                    }
                }
                .formStyle(.columns)
                if let problem = model.problem { Banner(kind: .error, text: problem.message).accessibilityIdentifier("form.problem") }
                if let error = model.error { Banner(kind: .error, text: error.message).accessibilityIdentifier("form.error") }
                VStack(spacing: Theme.space3) {
                    Button(title) { Task { model.step == .recoveryKey ? await model.submitRecoveryKey() : await model.finish() } }
                        .primaryAction()
                        .disabled(model.isBusy)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("device.recovery.continue")
                    Button("Back to unlock") { Task { await model.cancel() } }
                        .linkButtonStyle().disabled(model.isBusy).accessibilityIdentifier("device.recovery.cancel")
                    if model.step == .recoveryKey {
                        Button("I lost my Recovery Key too") { onDelete() }
                            .linkButtonStyle().disabled(model.isBusy).accessibilityIdentifier("device.recovery.lost")
                    }
                }
            }
        }
        .onAppear { focus = .key }
        .onChange(of: model.step) { _, _ in focus = .password }
    }

    private var title: String {
        switch model.step {
        case .recoveryKey: model.isBusy ? "Checking…" : "Continue"
        case .newPassword: model.isBusy ? "Creating new keys…" : "Replace my keys"
        }
    }
}

/// Deleting the vault on this Mac: its only copy, so the word has to be typed.
struct DeleteVaultSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// Shown when both the password and the Recovery Key are lost: then nothing can open the vault.
    var keysAreLost = false
    let delete: (String) async -> Void
    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Delete this vault?").font(.title3.weight(.semibold)).accessibilityIdentifier("delete.title")
            Banner(kind: .warning, text: "This Mac has the only copy. Deleting it can't be undone.")
            Text(keysAreLost
                ? "Without your master password or your Recovery Key, nobody can open this vault, and neither can we. Delete it only to start again with an empty one. If you find either of them later, a vault you kept still opens."
                : "To keep your items, export an encrypted copy first, and keep your master password and Secret Key: they open it.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Type \(VaultDeletion.word)", text: $typed)
                    .plainTextEntry()
                    .accessibilityIdentifier("delete.word")
                    .fieldBox("Type \(VaultDeletion.word)")
            }
            .formStyle(.columns)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.dialogButton().keyboardShortcut(.cancelAction).accessibilityIdentifier("delete.cancel")
                Button("Delete vault", role: .destructive) {
                    Task {
                        await delete(typed)
                        dismiss()
                    }
                }
                .dialogAction(destructive: true)
                .disabled(!VaultDeletion.matches(typed))
                .accessibilityIdentifier("delete.confirm")
            }
        }
        .padding(Theme.space6).dialogWidth(460).dialogPage()
    }
}

/// Asks for an encrypted copy of a vault that only this Mac has (R-STO-14), above the item list.
struct BackupReminder: View {
    @Environment(AppModel.self) private var app
    @State private var model: SettingsModel?

    var body: some View {
        if app.backupAdvice != .none {
            VStack(alignment: .leading, spacing: Theme.space2) {
                Label(app.backupAdvice == .neverBackedUp ? "Only this Mac has your vault" : "Your backup is out of date",
                    icon: .backup)
                    .font(.callout.weight(.semibold)).foregroundStyle(Theme.warn)
                Text("Save an encrypted copy somewhere else, so losing this Mac doesn't lose your passwords.")
                    // No fixedSize here: measured at the column's minimum width it makes the split view taller than
                    // the window, which pushes the whole vault up out of sight.
                    .font(.caption).foregroundStyle(.secondary)
                if let error = model?.error, error != .passwordRequired {
                    Banner(kind: .error, text: error.message)
                }
                HStack {
                    Button("Save a copy…") { save() }.accessibilityIdentifier("backup.save")
                    Button("Not now") { app.dismissBackupAdvice() }.linkButtonStyle().accessibilityIdentifier("backup.later")
                }
            }
            .padding(Theme.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.warnBackground, in: RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous))
            .padding([.horizontal, .top], 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("backup.reminder")
            // Unlocked with Touch ID: the export asks for the master password first.
            .sheet(isPresented: Binding(get: { model?.passwordPrompt != nil }, set: { if !$0 { model?.dismissPasswordPrompt() } })) {
                if let model, let prompt = model.passwordPrompt {
                    ConfirmPasswordSheet(prompt: prompt, biometricName: fallbackBiometricName) { model.dismissPasswordPrompt() }
                }
            }
            .onChange(of: model?.promptResult != nil) { _, has in
                guard has, let model, case .export(let file)? = model.takePromptResult() else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(400))   // let the password sheet close first
                    if ExportPanel.save(file) == .saved { await model.exportSaved() }
                }
            }
        }
    }

    private func save() {
        let model = model ?? SettingsModel(app: app)
        self.model = model
        Task {
            guard let model, let file = await model.exportVault() else { return }
            if ExportPanel.save(file) == .saved { await model.exportSaved() }
        }
    }
}

/// The save panel of an encrypted export. The user picks the place.
@MainActor
enum ExportPanel {
    enum Outcome { case saved, cancelled, failed }

    static func save(_ file: String) -> Outcome {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "urkey-backup.urkey-export"
        guard panel.runModal() == .OK, let url = panel.url else { return .cancelled }
        do {
            try file.write(to: url, atomically: true, encoding: .utf8)
            return .saved
        } catch {
            return .failed
        }
    }
}
#endif
