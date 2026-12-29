#if os(macOS)
import AppKit
#endif
import SwiftUI
import UniformTypeIdentifiers
import UrkeyAppModel
import UrkeyKit

#if os(macOS)
/// Settings (screens.md §3.13): General, Security, Devices, Activity, About. Locked, there is nothing to
/// change and nothing decrypted to show. (On iOS the same tabs are the pages of `SettingsList`.)
struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if app.phase == .unlocked {
                TabView {
                    GeneralTab().tabItem { Label("General", icon: .settings) }
                    SecurityTab().tabItem { Label("Security", icon: .security) }
                    SSHTab().tabItem { Label("SSH", icon: .ssh) }
                    // Both list what a server knows; a vault on this Mac only has none.
                    if !app.isDeviceOnly {
                        DevicesTab().tabItem { Label("Devices", icon: .devices) }
                        ActivityTab().tabItem { Label("Activity", icon: .activity) }
                    }
                    AboutTab().tabItem { Label("About", icon: .info) }
                }
            } else {
                VStack(spacing: Theme.space3) {
                    Image(.lock).font(.largeTitle).foregroundStyle(.secondary)
                    Text("Unlock UrKey to change its settings.").foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.locked")
                }
            }
        }
        .frame(width: 560, height: 460)
    }
}
#endif

// MARK: General

struct GeneralTab: View {
    @Environment(AppModel.self) private var app
    @State private var autoIcons = true

    #if os(macOS)
    private static let autoLockTitle = "Lock after"
    #else
    private static let autoLockTitle = "Lock after leaving the app"
    #endif

    #if os(macOS)
    private static var autoLockNote: String { "UrKey also locks when your \(DeviceWord.name) sleeps, the screen locks or you switch users." }
    #else
    private static var autoLockNote: String { "UrKey also locks when the screen locks." }
    #endif

    private static func autoLockLabel(_ minutes: Int) -> String {
        switch minutes {
        case 0: "Immediately"
        case 60: "1 hour"
        default: "\(minutes) minute\(minutes == 1 ? "" : "s")"
        }
    }

    var body: some View {
        Form {
            if let model = SettingsModel(app: app) {
                Picker(Self.autoLockTitle, selection: Binding(get: { model.autoLockMinutes }, set: { model.setAutoLockMinutes($0) })) {
                    ForEach(SettingsModel.autoLockChoices, id: \.self) { minutes in
                        Text(Self.autoLockLabel(minutes)).tag(minutes)
                    }
                }
                .accessibilityIdentifier("settings.autolock")
                Text(Self.autoLockNote)
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Fetch site icons automatically", isOn: $autoIcons)
                    .onChange(of: autoIcons) { _, on in model.setAutoFetchIcons(on) }
                    .onAppear { autoIcons = model.autoFetchIcons }
                    .accessibilityIdentifier("settings.icons.auto")
                Text("While you edit a login, UrKey asks Google once for the icon of the website you typed, about 3 seconds after you stop typing (even if you then cancel). Google sees the website's name and your IP address. If it has no icon, UrKey asks the website itself.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            #if os(macOS)
            if let menuBar = app.menuBar { MenuBarSettings(model: menuBar) }
            #endif
        }
        .formStyle(.grouped)
    }
}

#if os(macOS)
/// Settings › General › Menu bar (menu-bar-quick-access.md §6): the item, the optional global shortcut and
/// "Open UrKey at login".
private struct MenuBarSettings: View {
    @Bindable var model: MenuBarModel

    var body: some View {
        Section("Menu bar") {
            Toggle("Show UrKey in the menu bar", isOn: Binding(get: { model.isEnabled }, set: { model.setEnabled($0) }))
                .accessibilityIdentifier("settings.menubar")
            Picker("Quick Access shortcut", selection: Binding(get: { model.hotkey }, set: { model.setHotkey($0) })) {
                Text("Off").tag(QuickAccessHotkey?.none)
                ForEach(QuickAccessHotkey.allCases, id: \.self) { Text($0.title).tag(QuickAccessHotkey?.some($0)) }
            }
            .disabled(!model.isEnabled)
            .accessibilityIdentifier("settings.menubar.hotkey")
            if let error = model.hotkeyError {
                Text(error).font(.caption).foregroundStyle(Theme.danger).accessibilityIdentifier("settings.menubar.hotkeyError")
            }
            Text("The shortcut opens the menu bar window from any app. It is off until you choose one.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Open UrKey at login", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
                .accessibilityIdentifier("settings.openAtLogin")
            if let error = model.loginItemError {
                Text(error).font(.caption).foregroundStyle(Theme.danger).accessibilityIdentifier("settings.openAtLogin.error")
            }
            Text("While the menu bar item is shown, closing the window keeps UrKey running. Use Quit UrKey to quit.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
#endif

// MARK: Security

/// A dialog that explains the impact first, then asks for the master password.
private struct PasswordPrompt: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let explanation: String
    let action: String
    let run: (String) async -> Void
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text(title).font(.title3.weight(.semibold))
            Text(explanation).font(.callout).foregroundStyle(.secondary)
            FieldGroup {
                SecureField("Master password", text: $password).textFieldStyle(.roundedBorder).secretEntry()
                    .accessibilityIdentifier("prompt.password")
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action) {
                    let typed = password
                    password = ""
                    Task { await run(typed); dismiss() }
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty).accessibilityIdentifier("prompt.confirm")
            }
        }
        .padding(Theme.space6).dialogWidth(440)
    }
}

/// The name to use when the system has not said which biometry this device has.
#if os(macOS)
let fallbackBiometricName = "Touch ID"
#else
private let fallbackBiometricName = "Face ID"
#endif

/// "Enter your master password" for the model's `PasswordConfirmModel` (biometric-unlock.md §4): turning
/// biometric unlock on, and the guarded operations (export, a new Recovery Key, removing a device) that
/// find a biometric session. A wrong password shows the one unlock message and changes nothing.
struct ConfirmPasswordSheet: View {
    @Bindable var prompt: PasswordConfirmModel
    let biometricName: String
    let onCancel: () -> Void

    private var title: String {
        switch prompt.purpose {
        case .enableBiometricUnlock: "Turn on \(biometricName)"
        case .stepUp: "Confirm your master password"
        }
    }

    private var action: String {
        switch prompt.purpose {
        case .enableBiometricUnlock: title
        case .stepUp: "Confirm password"
        }
    }

    private var explanation: String {
        switch prompt.purpose {
        case .enableBiometricUnlock:
            "Confirm with your master password. Anyone whose fingerprint or face is enrolled on this \(DeviceWord.name) will be able to open UrKey. Your master password is still needed every 14 days, after a restart and for security changes."
        case .stepUp:
            "You unlocked with \(biometricName). \(UrkeyError.passwordRequired.message)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text(title).font(.title3.weight(.semibold)).accessibilityIdentifier("confirm.title")
            Text(explanation).font(.callout).foregroundStyle(.secondary)
            FieldGroup {
                SecureField("Master password", text: $prompt.password).textFieldStyle(.roundedBorder).secretEntry()
                    .submitsOnReturn { if !prompt.isBusy { Task { await prompt.confirm() } } }
                    .disabled(prompt.throttle.isThrottled)
                    .accessibilityIdentifier("confirm.password")
            }
            ThrottleNotice(countdown: prompt.throttle, identifier: "confirm.throttle.message")
            if let error = prompt.error { Banner(kind: .error, text: error.message).accessibilityIdentifier("confirm.error") }
            HStack {
                Spacer()
                Button("Cancel") { onCancel() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("confirm.cancel")
                Button(prompt.isBusy ? "Checking…" : action) { Task { await prompt.confirm() } }
                    .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
                    .disabled(prompt.password.isEmpty || prompt.isBusy || prompt.throttle.isThrottled)
                    .accessibilityIdentifier("confirm.submit")
            }
        }
        .padding(Theme.space6).dialogWidth(440)
        .task { await prompt.throttle.refresh() }
        .onDisappear { prompt.throttle.stop() }
    }
}

private struct ChangePasswordSheet: View {
    @Environment(\.dismiss) private var dismiss
    let model: SettingsModel
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var done = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Change master password").font(.title3.weight(.semibold))
            Text(model.isDeviceOnly
                ? "Your items stay as they are; only the key that opens them is re-wrapped. Copies you exported before still open with the old password."
                : "Your items stay as they are; only the key that opens them is re-wrapped. Your other devices learn of it when they next sync.")
                .font(.callout).foregroundStyle(.secondary)
            FieldGroup {
                #if os(macOS)
                SecureField("Current password", text: $current, prompt: Text("Master password"))
                    .textFieldStyle(.roundedBorder).secretEntry()
                SecureField("New password", text: $new, prompt: Text("At least 10 characters"))
                    .textFieldStyle(.roundedBorder).secretEntry()
                SecureField("Repeat password", text: $confirmation, prompt: Text("Same password"))
                    .textFieldStyle(.roundedBorder).secretEntry()
                #else
                SecureField("Current master password", text: $current).textFieldStyle(.roundedBorder).secretEntry()
                SecureField("New master password (at least 10 characters)", text: $new).textFieldStyle(.roundedBorder).secretEntry()
                SecureField("Repeat the new password", text: $confirmation).textFieldStyle(.roundedBorder).secretEntry()
                #endif
            }
            if let problem = model.problem { Banner(kind: .error, text: problem.message) }
            if let error = model.error { Banner(kind: .error, text: error.message) }
            if model.unconfirmedNotice { Banner(kind: .warning, text: UrkeyError.unconfirmed.message) }
            if done { Banner(kind: .ok, text: "Master password changed.") }
            HStack {
                Spacer()
                Button(done ? "Close" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Change password") {
                    let (c, n, r) = (current, new, confirmation)
                    current = ""; new = ""; confirmation = ""
                    Task { done = await model.changePassword(current: c, new: n, confirmation: r) }
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
                .disabled(current.isEmpty || new.isEmpty || model.isBusy)
                .accessibilityIdentifier("password.change")
            }
        }
        .padding(Theme.space6).dialogWidth(460)
    }
}

private struct KitSheet: Identifiable {
    let id = UUID()
    let model: KitModel
}

#if os(macOS)
private struct RestoreSheet: View {
    @Environment(\.dismiss) private var dismiss
    let model: SettingsModel
    let file: String
    @State private var password = ""
    @State private var secretKey = ""
    @State private var restored: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Restore from an export").font(.title3.weight(.semibold))
            Text("Enter the master password and Secret Key the export was made with. Its items are added to this vault as new items.")
                .font(.callout).foregroundStyle(.secondary)
            SecureField("Master password of the export", text: $password).textFieldStyle(.roundedBorder).secretEntry()
            SecureField("Secret Key of the export (UK1-…)", text: $secretKey).textFieldStyle(.roundedBorder).secretEntry()
            if let error = model.error { Banner(kind: .error, text: error.message) }
            if let restored { Banner(kind: .ok, text: "Added \(restored) item\(restored == 1 ? "" : "s").") }
            HStack {
                Spacer()
                Button(restored == nil ? "Cancel" : "Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Restore") {
                    let (p, k) = (password, secretKey)
                    password = ""; secretKey = ""
                    Task { restored = await model.restore(file: file, password: p, secretKeyText: k) }
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty || secretKey.isEmpty || model.isBusy)
            }
        }
        .padding(Theme.space6).frame(width: 460)
    }
}
#endif

struct SecurityTab: View {
    @Environment(AppModel.self) private var app
    @State private var model: SettingsModel?
    @State private var showPassword = false
    @State private var secretKeyPrompt = false
    @State private var recoveryPrompt = false
    @State private var vaultKeyPrompt = false
    @State private var kit: KitSheet?
    @State private var restoreFile: String?
    @State private var confirmRemove = false
    #if os(macOS)
    @State private var deletingVault = false
    #endif
    @State private var note: String?
    @State private var saveFailed = false

    /// `model` is passed only to draw the tab without running its task (screenshots).
    init(model: SettingsModel? = nil) { _model = State(initialValue: model) }

    private static let defaultBiometricName = fallbackBiometricName

    private func biometricName(_ model: SettingsModel) -> String {
        model.biometricStatus.availability.kind?.displayName ?? Self.defaultBiometricName
    }

    /// Why the row is off and disabled, in plain words (biometric-unlock.md §4).
    private func unavailableReason(_ status: BiometricStatus) -> String? {
        switch status.availability {
        case .available: nil
        case .notEnrolled: "Set up \(Self.defaultBiometricName) in System Settings to use it here."
        case .lockedOut: "Biometrics are locked. Unlock your \(DeviceWord.name) with its passcode, then try again."
        case .noPasscode: "Set a passcode on this \(DeviceWord.name) first."
        case .unavailable: "Not available on this \(DeviceWord.name)."
        case .notInThisBuild: "This build of UrKey opens with your master password only. macOS lets an app unlock with \(Self.defaultBiometricName) only if it is signed with an Apple developer account."
        }
    }

    var body: some View {
        Form {
            if let model {
                Section("Unlock") {
                    if model.biometricStatus.offersSwitch {
                        Toggle("Unlock with \(biometricName(model))", isOn: Binding(
                            get: { model.biometricStatus.isOn },
                            set: { on in
                                if on { model.beginEnableBiometricUnlock() } else { Task { await model.disableBiometricUnlock() } }
                            }))
                            .disabled(!model.biometricStatus.isOn && model.biometricStatus.availability.kind == nil)
                            .accessibilityIdentifier("settings.biometric")
                        Text("Anyone whose fingerprint or face is enrolled on this \(DeviceWord.name) can open UrKey. Your master password is still needed every 14 days, after a restart and for security changes.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if model.biometricStatus.isOn {
                        HStack(spacing: Theme.space3) {
                            Illustration(.biometricOn, size: 48)
                            Text("\(biometricName(model)) is on for this \(DeviceWord.name).").font(.callout)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("settings.biometric.on")
                    }
                    if let reason = unavailableReason(model.biometricStatus), !model.biometricStatus.isOn {
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.biometric.status")
                    }
                    if model.isVaultOnly {
                        Banner(kind: .warning, text: "You unlocked with \(biometricName(model)). Changing keys\(model.isDeviceOnly ? " and exporting" : ", exporting and removing devices") ask for your master password.")
                            .accessibilityIdentifier("settings.biometric.vaultOnly")
                    }
                }
                Section("Keys") {
                    Button("Change master password…") { showPassword = true }.accessibilityIdentifier("settings.changePassword")
                    Button("Change Secret Key…") { secretKeyPrompt = true }.accessibilityIdentifier("settings.changeSecretKey")
                    Button("Replace Recovery Key…") { recoveryPrompt = true }.accessibilityIdentifier("settings.replaceRecoveryKey")
                    // It cuts off a removed device; a vault on this Mac only has no other device.
                    if !model.isDeviceOnly {
                        Button("Change vault key…") { vaultKeyPrompt = true }.accessibilityIdentifier("settings.changeVaultKey")
                    }
                    if app.finishSetupNeeded {
                        Banner(kind: .warning, text: "Your Emergency Kit was never confirmed. Replace your Recovery Key and save the new one.")
                    }
                }
                #if os(macOS)
                Section("Backup") {
                    Button("Export an encrypted copy…") { export(model) }.accessibilityIdentifier("settings.export")
                    Button("Restore from an export…") { chooseExport() }.accessibilityIdentifier("settings.restore")
                    Text(model.isDeviceOnly
                        ? "This Mac has the only copy of your vault. Keep an encrypted copy on another disk; it opens with your master password and Secret Key."
                        : "An export holds only what the server already stores, so it is no more sensitive than a backup of it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                #endif
                if model.isDeviceOnly {
                    #if os(macOS)
                    Section("Vault") {
                        Button("Delete this vault…", role: .destructive) { deletingVault = true }
                            .accessibilityIdentifier("settings.deleteVault")
                    }
                    #endif
                } else {
                    Section("Account") {
                        Button(RemoveAccountText.button, role: .destructive) { confirmRemove = true }
                            .accessibilityIdentifier("settings.remove")
                    }
                }
                if let note { Banner(kind: .ok, text: note) }
                if saveFailed { Banner(kind: .error, text: "The export could not be saved there. Choose another place.") }
                if let error = model.error { Banner(kind: .error, text: error.message).accessibilityIdentifier("settings.error") }
                if model.unconfirmedNotice { Banner(kind: .warning, text: UrkeyError.unconfirmed.message) }
            }
        }
        .formStyle(.grouped)
        .task {
            // Shown once it knows what this build and Mac can do, so that no switch appears and goes away again.
            let loaded = SettingsModel(app: app)
            await loaded?.refreshBiometrics()
            model = loaded
        }
        // The password step for biometric unlock and for guarded operations; what the retried operation
        // produced arrives as `promptResult`.
        .sheet(isPresented: Binding(get: { model?.passwordPrompt != nil }, set: { if !$0 { model?.dismissPasswordPrompt() } })) {
            if let model, let prompt = model.passwordPrompt {
                ConfirmPasswordSheet(prompt: prompt, biometricName: biometricName(model)) { model.dismissPasswordPrompt() }
            }
        }
        .onChange(of: model?.promptResult != nil) { _, has in
            guard has, let model, let result = model.takePromptResult() else { return }
            // Let the password sheet finish closing before the next sheet or panel opens.
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                switch result {
                case .kit(let created): kit = KitSheet(model: created)
                case .export(let file):
                    #if os(macOS)
                    save(file, model)
                    #endif
                }
            }
        }
        .sheet(isPresented: $showPassword) { if let model { ChangePasswordSheet(model: model) } }
        .sheet(isPresented: $secretKeyPrompt) {
            if let model {
                PasswordPrompt(
                    title: "Change Secret Key",
                    explanation: model.isDeviceOnly
                        ? "A new Secret Key replaces the old one. Copies you exported before still need the old one."
                        : "A new Secret Key replaces the old one. Your other devices will ask for the new key from your new Emergency Kit.",
                    action: "Change Secret Key"
                ) { password in kit = await model.rotateSecretKey(password: password).map(KitSheet.init) }
            }
        }
        .sheet(isPresented: $recoveryPrompt) {
            if let model {
                PasswordPrompt(
                    title: "Replace Recovery Key",
                    explanation: "A new Recovery Key replaces the old one, which stops working.",
                    action: "Replace Recovery Key"
                ) { password in kit = await model.replaceRecoveryKey(password: password).map(KitSheet.init) }
            }
        }
        .sheet(isPresented: $vaultKeyPrompt) {
            if let model {
                PasswordPrompt(
                    title: "Change vault key",
                    explanation: "Every item is encrypted again under a new key, and you get a new Recovery Key. A device you removed can't read items saved from now on.",
                    action: "Change vault key"
                ) { password in kit = await model.rotateVaultKey(password: password).map(KitSheet.init) }
            }
        }
        .sheet(item: $kit) { sheet in
            #if os(macOS)
            KitSheetView(model: sheet.model).frame(minWidth: 520, minHeight: 520)
            #else
            KitSheetView(model: sheet.model)
            #endif
        }
        #if os(macOS)
        .sheet(isPresented: Binding(get: { restoreFile != nil }, set: { if !$0 { restoreFile = nil } })) {
            if let model, let restoreFile { RestoreSheet(model: model, file: restoreFile) }
        }
        .sheet(isPresented: $deletingVault) {
            if let model { DeleteVaultSheet { typed in await model.deleteVault(typed: typed) } }
        }
        #endif
        .confirmDialog(
            RemoveAccountText.title, isPresented: $confirmRemove, message: RemoveAccountText.message, confirm: RemoveAccountText.confirm
        ) { Task { await model?.removeAccount() } }
    }

    #if os(macOS)
    private func export(_ model: SettingsModel) {
        Task {
            // A biometric session gets `nil` here and the password sheet; the file arrives later as
            // `promptResult` and is saved by `save`.
            guard let file = await model.exportVault() else { return }
            save(file, model)
        }
    }

    private func save(_ file: String, _ model: SettingsModel) {
        saveFailed = false
        switch ExportPanel.save(file) {
        case .cancelled: return
        case .saved:
            note = "Export saved."
            Task { await model.exportSaved() }
        case .failed:
            note = nil
            saveFailed = true
        }
    }

    private func chooseExport() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        restoreFile = text
    }
    #endif
}

/// A replacement secret to save and confirm, shown in a sheet that closes itself when confirmed.
private struct KitSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let model: KitModel

    var body: some View {
        EmergencyKitView(model: model)
            .onChange(of: model.isDiscarded) { _, gone in if gone { dismiss() } }
    }
}

// MARK: SSH

#if os(macOS)

/// The app's SSH agent: the `~/.ssh/config` line and the per-key choices (ADR 0023). Choices are
/// per device. The agent runs only while the vault is unlocked.
struct SSHTab: View {
    @Environment(AppModel.self) private var app
    @State private var model: SSHAgentSettingsModel?
    @State private var isPickingApplication = false

    /// `model` is passed only to draw the tab without running its task (screenshots).
    init(model: SSHAgentSettingsModel? = nil) { _model = State(initialValue: model) }

    var body: some View {
        Form {
            if let model, model.isAvailable {
                if let message = model.errorMessage {
                    Banner(kind: .warning, text: message)
                }
                if let line = model.identityAgentLine {
                    Section("Use UrKey with ssh") {
                        Text("Add this line to the host entries in ~/.ssh/config that should use your UrKey keys:")
                            .font(.callout).foregroundStyle(.secondary)
                        Text(line)
                            .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            .accessibilityIdentifier("ssh.line")
                        Button("Copy line") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(line, forType: .string)
                        }
                        .accessibilityIdentifier("ssh.copyLine")
                    }
                    Section("Keys") {
                        if model.keys.isEmpty {
                            HStack(spacing: Theme.space3) {
                                Illustration(.noSSHKeys)
                                Text("No SSH keys with “Offer to the SSH agent” on. Add one to your vault first.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ForEach(Array(model.keys.enumerated()), id: \.element.id) { index, key in
                            keyRow(model, key, index)
                        }
                    }
                    if model.canApproveApplications { applicationsSection(model) }
                } else {
                    Text("Unlock UrKey to use the SSH agent.").foregroundStyle(.secondary)
                }
            } else {
                Text("The SSH agent is not available in this build.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task {
            let model = SSHAgentSettingsModel(app: app)
            self.model = model
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder
    private func keyRow(_ model: SSHAgentSettingsModel, _ key: SSHKeyInfo, _ index: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            Text(key.title).font(.headline)
            Text(key.fingerprint).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                .textSelection(.enabled)
            Toggle("Ask before each use", isOn: Binding(
                get: { key.settings.confirmEachUse }, set: { model.setConfirmEachUse($0, for: key) }))
                .accessibilityIdentifier("ssh.confirm.\(index)")
            Toggle("Also require Touch ID", isOn: Binding(
                get: { key.settings.requireTouchID }, set: { model.setRequireTouchID($0, for: key) }))
                .disabled(!key.settings.confirmEachUse)
                .accessibilityIdentifier("ssh.touchid.\(index)")
        }
        .padding(.vertical, Theme.space1)
    }

    /// Applications that use keys without a prompt (R-SSH-8, ADR 0028).
    @ViewBuilder
    private func applicationsSection(_ model: SSHAgentSettingsModel) -> some View {
        Section("Pre-approved applications") {
            Text("These applications, and anything you run inside them, can use your SSH keys without asking while UrKey is unlocked. Requests from another machine and keys that require Touch ID still ask. UrKey can check apps in the Applications folders; iTerm with session restoration on keeps asking.")
                .font(.callout).foregroundStyle(.secondary)
            if let message = model.applicationError {
                Banner(kind: .warning, text: message).accessibilityIdentifier("ssh.app.error")
            }
            ForEach(Array(model.applications.enumerated()), id: \.element.id) { index, entry in
                applicationRow(model, entry, index)
            }
            Button("Add application…") { isPickingApplication = true }
                .accessibilityIdentifier("ssh.app.add")
                .fileImporter(isPresented: $isPickingApplication, allowedContentTypes: [.application]) { result in
                    guard case let .success(url) = result else { return }
                    Task {
                        let scoped = url.startAccessingSecurityScopedResource()
                        await model.addApplication(at: url)
                        if scoped { url.stopAccessingSecurityScopedResource() }
                    }
                }
                .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
        }
    }

    @ViewBuilder
    private func applicationRow(_ model: SSHAgentSettingsModel, _ entry: SSHApprovedApplication, _ index: Int) -> some View {
        HStack(spacing: Theme.space3) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.application.path))
                .resizable().frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.application.name).font(.headline).lineLimit(1)
                    .accessibilityIdentifier("ssh.app.name.\(index)")
                Text(entry.application.path).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if entry.id.isSingleBuild {
                    Text("Approved for this version only: after an update, UrKey asks again.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu(model.keysLabel(for: entry)) {
                Toggle("All keys, including new ones", isOn: Binding(
                    get: { entry.keys == nil },
                    set: { model.setKeys($0 ? nil : model.keys.map(\.fingerprint), for: entry) }))
                Divider()
                ForEach(model.keys) { key in
                    Toggle(key.title, isOn: Binding(
                        get: { entry.covers(key.fingerprint) },
                        set: { model.setKey(key.fingerprint, allowed: $0, for: entry) }))
                }
            }
            .fixedSize()
            .accessibilityLabel("Keys \(entry.application.name) may use")
            .accessibilityIdentifier("ssh.app.keys.\(index)")
            Button("Remove", role: .destructive) { model.removeApplication(entry) }
                .accessibilityLabel("Remove \(entry.application.name)")
                .accessibilityIdentifier("ssh.app.remove.\(index)")
        }
        .padding(.vertical, Theme.space1)
    }
}

#endif

// MARK: Devices

struct DevicesTab: View {
    @Environment(AppModel.self) private var app
    @State private var model: DevicesModel?
    @State private var ownId = ""
    @State private var renaming: DeviceRecord?
    @State private var newName = ""
    @State private var removing: DeviceRecord?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            if let model {
                if let error = model.error { Banner(kind: .error, text: error.message) }
                if model.offerVaultKeyChange {
                    Banner(kind: .warning, text: "Device removed. To keep it from reading anything saved from now on, also change your vault key (Security tab).")
                }
                if model.devices.filter({ !$0.isRevoked }).count == 1 {
                    HStack(spacing: Theme.space3) {
                        Illustration(.singleDevice)
                        VStack(alignment: .leading) {
                            Text("This is your only device").font(.headline)
                            Text("Sign in on another device to sync your vault there.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("devices.single")
                }
                List(model.devices) { device in
                    HStack {
                        VStack(alignment: .leading) {
                            HStack {
                                Text(device.name).font(.body.weight(.medium))
                                if device.deviceId == ownId { badge("This \(DeviceWord.name)", Theme.accent) }
                                if device.isRevoked { badge("Removed", Theme.danger) }
                            }
                            Text("\(device.platform) · last active \(Self.date(device.lastSeenAt))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !device.isRevoked {
                            Button("Rename…") { renaming = device; newName = device.name }
                            if model.canRevoke(device) {
                                Button("Remove", role: .destructive) { removing = device }
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("device.\(device.name)")
                }
                .accessibilityIdentifier("devices.list")
            } else {
                ProgressView()
            }
        }
        .padding(Theme.space4)
        .task {
            ownId = await app.currentDeviceId() ?? ""
            guard let created = DevicesModel(app: app, ownDeviceId: ownId) else { return }
            model = created
            await created.load()
        }
        .sheet(isPresented: Binding(get: { model?.passwordPrompt != nil }, set: { if !$0 { model?.dismissPasswordPrompt() } })) {
            if let model, let prompt = model.passwordPrompt {
                ConfirmPasswordSheet(prompt: prompt, biometricName: fallbackBiometricName) { model.dismissPasswordPrompt() }
            }
        }
        .alert("Rename device", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let device = renaming { Task { await model?.rename(device, to: newName) } } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmDialog(
            "Remove \(removing.map { "“\($0.name)”" } ?? "this device")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            message: "It is signed out and can no longer sync. It may still have a copy of your vault, so change the vault key if it was lost.",
            confirm: "Remove device"
        ) { if let device = removing { Task { await model?.revoke(device) } } }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
    }

    private static func date(_ milliseconds: Int64) -> String {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000).formatted(date: .abbreviated, time: .omitted)
    }
}

// MARK: Activity

struct ActivityTab: View {
    @Environment(AppModel.self) private var app
    @State private var events: [SecurityEvent] = []

    var body: some View {
        List(events, id: \.seq) { event in
            VStack(alignment: .leading) {
                Text(Self.title(event.event.kind)).font(.body.weight(.medium))
                Text(Date(timeIntervalSince1970: Double(event.event.createdAt) / 1000).formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .overlay {
            if events.isEmpty {
                VStack(spacing: Theme.space2) {
                    Illustration(.noEvents)
                    Text("No security events yet.").foregroundStyle(.secondary)
                }
            }
        }
        .task { events = await app.vault?.securityEvents() ?? [] }
    }

    private static func title(_ kind: String) -> String {
        switch kind {
        case "device_enrolled": "A device was added"
        case "device_revoked": "A device was removed"
        case "password_changed": "Master password changed"
        case "secret_key_rotated": "Secret Key changed"
        case "recovery_used": "Recovery Key used"
        case "recovery_key_rotated": "Recovery Key replaced"
        case "vmk_rotated": "Vault key changed"
        case "email_changed": "Email changed"
        default: "Security event"
        }
    }
}

// MARK: About

/// The version of this app, as the welcome screen and About show it.
enum AppVersion {
    static var short: String { value("CFBundleShortVersionString") }
    static var build: String { value("CFBundleVersion") }
    private static func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?" }
}

struct AboutTab: View {
    @Environment(AppModel.self) private var app
    @State private var server: String?
    @State private var showLicenses = false

    var body: some View {
        VStack(spacing: Theme.space3) {
            BrandMark(size: 72)
            Wordmark(size: 28)
            Text("Version \(AppVersion.short) (\(AppVersion.build))")
                .foregroundStyle(.secondary).accessibilityIdentifier("about.version")
            Text(app.isDeviceOnly
                ? "Your vault is encrypted and kept on this \(DeviceWord.name) only. It is never sent anywhere."
                : "Your vault is encrypted on this \(DeviceWord.name) before anything is stored or sent. The server holds only ciphertext.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            if !app.isDeviceOnly, let server { Text(verbatim: "Server: \(server)")
                .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("about.server") }
            VStack(spacing: Theme.space1) {
                Text("Icons by Lucide, ISC License.").font(.caption).foregroundStyle(.secondary)
                Button("Open source licenses") { showLicenses = true }
                    .linkButtonStyle().font(.caption).accessibilityIdentifier("about.licenses")
            }
            .padding(.top, Theme.space3)
        }
        .sheet(isPresented: $showLicenses) { LicensesView() }
        .padding(Theme.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { server = await app.ownServerAddress() }
    }
}
