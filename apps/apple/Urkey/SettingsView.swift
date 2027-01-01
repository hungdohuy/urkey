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
    @Environment(\.openWindow) private var openWindow
    @State private var window: NSWindow?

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
                    Illustration(.locked, size: 120)
                    Text(app.phase == .welcome ? "Set up UrKey to change its settings." : "Unlock UrKey to change its settings.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.locked")
                }
            }
        }
        .frame(width: 600, height: 540)
        .background { Theme.surface0.ignoresSafeArea() }
        .background(WindowReader(window: $window))
        .onChange(of: app.phase) { _, phase in
            // The account or vault was removed, probably from here: there are no settings left, and the way on is the main window.
            guard phase == .welcome, let window, window.isVisible else { return }
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            openWindow(id: "main")
            window.close()
        }
    }
}

/// Finds the window its view is in.
private struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in window = view?.window }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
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
        SettingsForm {
            if let model = SettingsModel(app: app) {
                SettingsSection {
                    SettingsPicker(Self.autoLockTitle, selection: Binding(get: { model.autoLockMinutes }, set: { model.setAutoLockMinutes($0) })) {
                        ForEach(SettingsModel.autoLockChoices, id: \.self) { minutes in
                            Text(Self.autoLockLabel(minutes)).tag(minutes)
                        }
                    }
                    .accessibilityIdentifier("settings.autolock")
                    SettingsNote(Self.autoLockNote)
                    SettingsDivider()
                    Toggle("Fetch site icons automatically", isOn: $autoIcons)
                        .onChange(of: autoIcons) { _, on in model.setAutoFetchIcons(on) }
                        .onAppear { autoIcons = model.autoFetchIcons }
                        .accessibilityIdentifier("settings.icons.auto")
                    SettingsNote("While you edit a login, UrKey asks Google once for the icon of the website you typed, about 3 seconds after you stop typing (even if you then cancel). Google sees the website's name and your IP address. If it has no icon, UrKey asks the website itself.")
                }
            }
            #if os(macOS)
            if let menuBar = app.menuBar { MenuBarSettings(model: menuBar) }
            #endif
        }
    }
}

#if os(macOS)
/// Settings › General › Menu bar (menu-bar-quick-access.md §6): the item, the optional global shortcut and
/// "Open UrKey at login".
private struct MenuBarSettings: View {
    @Bindable var model: MenuBarModel

    var body: some View {
        SettingsSection("Menu bar") {
            Toggle("Show UrKey in the menu bar", isOn: Binding(get: { model.isEnabled }, set: { model.setEnabled($0) }))
                .accessibilityIdentifier("settings.menubar")
            SettingsDivider()
            SettingsPicker("Quick Access shortcut", selection: Binding(get: { model.hotkey }, set: { model.setHotkey($0) })) {
                Text("Off").tag(QuickAccessHotkey?.none)
                ForEach(QuickAccessHotkey.allCases, id: \.self) { Text($0.title).tag(QuickAccessHotkey?.some($0)) }
            }
            .disabled(!model.isEnabled)
            .accessibilityIdentifier("settings.menubar.hotkey")
            if let error = model.hotkeyError {
                Text(error).font(.caption).foregroundStyle(Theme.danger).accessibilityIdentifier("settings.menubar.hotkeyError")
            }
            SettingsNote("The shortcut opens the menu bar window from any app. It is off until you choose one. There, Return copies the password and closes the window, ⌘U copies the username and ⌘T the one-time code.")
            SettingsDivider()
            Toggle("Open UrKey at login", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
                .accessibilityIdentifier("settings.openAtLogin")
            if let error = model.loginItemError {
                Text(error).font(.caption).foregroundStyle(Theme.danger).accessibilityIdentifier("settings.openAtLogin.error")
            }
            SettingsNote("While the menu bar item is shown, closing the window keeps UrKey running there, without a Dock icon. Use Quit UrKey to quit.")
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
                SecureField("Master password", text: $password).secretEntry()
                    .accessibilityIdentifier("prompt.password")
                    .fieldBox("Master password")
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.dialogButton().keyboardShortcut(.cancelAction)
                Button(action) {
                    let typed = password
                    password = ""
                    Task { await run(typed); dismiss() }
                }
                .dialogAction().keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty).accessibilityIdentifier("prompt.confirm")
            }
        }
        .padding(Theme.space6).dialogWidth(440).dialogPage()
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
                SecureField("Master password", text: $prompt.password).secretEntry()
                    .submitsOnReturn { if !prompt.isBusy { Task { await prompt.confirm() } } }
                    .disabled(prompt.throttle.isThrottled)
                    .accessibilityIdentifier("confirm.password")
                    .fieldBox("Master password")
            }
            ThrottleNotice(countdown: prompt.throttle, identifier: "confirm.throttle.message")
            if let error = prompt.error { Banner(kind: .error, text: error.message).accessibilityIdentifier("confirm.error") }
            HStack {
                Spacer()
                Button("Cancel") { onCancel() }.dialogButton().keyboardShortcut(.cancelAction).accessibilityIdentifier("confirm.cancel")
                Button(prompt.isBusy ? "Checking…" : action) { Task { await prompt.confirm() } }
                    .dialogAction().keyboardShortcut(.defaultAction)
                    .disabled(prompt.password.isEmpty || prompt.isBusy || prompt.throttle.isThrottled)
                    .accessibilityIdentifier("confirm.submit")
            }
        }
        .padding(Theme.space6).dialogWidth(440).dialogPage()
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
                    .secretEntry()
                    .fieldBox("Current password")
                SecureField("New password", text: $new, prompt: Text("At least 10 characters"))
                    .secretEntry()
                    .fieldBox("New password")
                SecureField("Repeat password", text: $confirmation, prompt: Text("Same password"))
                    .secretEntry()
                    .fieldBox("Repeat password")
                #else
                SecureField("Current master password", text: $current).secretEntry().fieldBox("Current master password")
                SecureField("New master password (at least 10 characters)", text: $new).secretEntry().fieldBox("New master password (at least 10 characters)")
                SecureField("Repeat the new password", text: $confirmation).secretEntry().fieldBox("Repeat the new password")
                #endif
            }
            if let problem = model.problem { Banner(kind: .error, text: problem.message) }
            if let error = model.error { Banner(kind: .error, text: error.message) }
            if model.unconfirmedNotice { Banner(kind: .warning, text: UrkeyError.unconfirmed.message) }
            if done { Banner(kind: .ok, text: "Master password changed.") }
            HStack {
                Spacer()
                Button(done ? "Close" : "Cancel") { dismiss() }.dialogButton().keyboardShortcut(.cancelAction)
                Button("Change password") {
                    let (c, n, r) = (current, new, confirmation)
                    current = ""; new = ""; confirmation = ""
                    Task { done = await model.changePassword(current: c, new: n, confirmation: r) }
                }
                .dialogAction().keyboardShortcut(.defaultAction)
                .disabled(current.isEmpty || new.isEmpty || model.isBusy)
                .accessibilityIdentifier("password.change")
            }
        }
        .padding(Theme.space6).dialogWidth(460).dialogPage()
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
            SecureField("Master password of the export", text: $password).secretEntry().fieldBox()
            SecureField("Secret Key of the export (UK1-…)", text: $secretKey).secretEntry().fieldBox()
            if let error = model.error { Banner(kind: .error, text: error.message) }
            if let restored { Banner(kind: .ok, text: "Added \(restored) item\(restored == 1 ? "" : "s").") }
            HStack {
                Spacer()
                Button(restored == nil ? "Cancel" : "Close") { dismiss() }.dialogButton().keyboardShortcut(.cancelAction)
                Button("Restore") {
                    let (p, k) = (password, secretKey)
                    password = ""; secretKey = ""
                    Task { restored = await model.restore(file: file, password: p, secretKeyText: k) }
                }
                .dialogAction().keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty || secretKey.isEmpty || model.isBusy)
            }
        }
        .padding(Theme.space6).frame(width: 460).dialogPage()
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
        SettingsForm {
            if let model {
                SettingsSection("Unlock") {
                    if model.biometricStatus.offersSwitch {
                        Toggle("Unlock with \(biometricName(model))", isOn: Binding(
                            get: { model.biometricStatus.isOn },
                            set: { on in
                                if on { model.beginEnableBiometricUnlock() } else { Task { await model.disableBiometricUnlock() } }
                            }))
                            .disabled(!model.biometricStatus.isOn && model.biometricStatus.availability.kind == nil)
                            .accessibilityIdentifier("settings.biometric")
                        SettingsNote("Anyone whose fingerprint or face is enrolled on this \(DeviceWord.name) can open UrKey. Your master password is still needed every 14 days, after a restart and for security changes.")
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
                        SettingsNote(reason)
                            .accessibilityIdentifier("settings.biometric.status")
                    }
                    if model.isVaultOnly {
                        Banner(kind: .warning, text: "You unlocked with \(biometricName(model)). Changing keys\(model.isDeviceOnly ? " and exporting" : ", exporting and removing devices") ask for your master password.")
                            .accessibilityIdentifier("settings.biometric.vaultOnly")
                    }
                }
                SettingsSection("Keys") {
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
                SettingsSection("Backup") {
                    Button("Export an encrypted copy…") { export(model) }.accessibilityIdentifier("settings.export")
                    Button("Restore from an export…") { chooseExport() }.accessibilityIdentifier("settings.restore")
                    SettingsNote(model.isDeviceOnly
                        ? "This Mac has the only copy of your vault. Keep an encrypted copy on another disk; it opens with your master password and Secret Key."
                        : "An export holds only what the server already stores, so it is no more sensitive than a backup of it.")
                }
                #endif
                if model.isDeviceOnly {
                    #if os(macOS)
                    SettingsSection("Vault") {
                        Button("Delete this vault…", role: .destructive) { deletingVault = true }
                            .accessibilityIdentifier("settings.deleteVault")
                    }
                    #endif
                } else {
                    SettingsSection("Account") {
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
            KitSheetView(model: sheet.model).frame(minWidth: 520, minHeight: 520).dialogPage()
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
    @State private var lineMark = CopyMark()

    /// `model` is passed only to draw the tab without running its task (screenshots).
    init(model: SSHAgentSettingsModel? = nil) { _model = State(initialValue: model) }

    var body: some View {
        SettingsForm {
            if let model, model.isAvailable {
                if let message = model.errorMessage {
                    Banner(kind: .warning, text: message)
                }
                if let line = model.identityAgentLine {
                    SettingsSection("Use UrKey with ssh") {
                        SettingsNote("Add this line to the host entries in ~/.ssh/config that should use your UrKey keys:")
                        HStack(spacing: Theme.space2) {
                            VStack(alignment: .leading, spacing: 2) {
                                CopyLabel(text: "Line for ~/.ssh/config", mark: lineMark)
                                Text(line)
                                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("ssh.line")
                            }
                            Spacer(minLength: 0)
                            CopyIconButton(label: "Copy line", id: "ssh.copyLine") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(line, forType: .string)
                                return "Line copied"
                            }
                        }
                        .padding(Theme.space3)
                        .copyLit(lineMark.text != nil)
                        .background(Theme.surface0, in: RoundedRectangle(cornerRadius: Theme.radiusS, style: .continuous))
                        .copyMotion(lineMark.text)
                        .environment(\.copyMark, lineMark)
                    }
                    SettingsSection("Keys") {
                        if model.keys.isEmpty {
                            HStack(spacing: Theme.space3) {
                                Illustration(.noSSHKeys)
                                Text("No SSH keys with “Offer to the SSH agent” on. Add one to your vault first.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ForEach(Array(model.keys.enumerated()), id: \.element.id) { index, key in
                            if index > 0 { SettingsDivider() }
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
        VStack(alignment: .leading, spacing: Theme.space2) {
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
        SettingsSection("Pre-approved applications") {
            SettingsNote("These applications, and anything you run inside them, can use your SSH keys without asking while UrKey is unlocked. Requests from another machine still ask. So do keys that require Touch ID, unless you chose “Always allow” in the question and touched the sensor. UrKey can check apps in the Applications folders; iTerm with session restoration on keeps asking.")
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
                if let titles = model.withoutTouchIDLabel(for: entry) {
                    Text("Without Touch ID: \(titles)")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("ssh.app.withoutTouchID.\(index)")
                }
            }
            Spacer()
            Menu(model.keysLabel(for: entry)) {
                Toggle("All keys, including new ones", isOn: Binding(
                    get: { entry.keys == nil },
                    set: { model.setKeys($0 ? nil : model.keys.map(\.fingerprint), for: entry) }))
                    .toggleStyle(.automatic)
                Divider()
                ForEach(model.keys) { key in
                    Toggle(key.title, isOn: Binding(
                        get: { entry.covers(key.fingerprint) },
                        set: { model.setKey(key.fingerprint, allowed: $0, for: entry) }))
                        .toggleStyle(.automatic)
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("Keys \(entry.application.name) may use")
            .accessibilityIdentifier("ssh.app.keys.\(index)")
            Button("Remove", role: .destructive) { model.removeApplication(entry) }
                .buttonStyle(PillButtonStyle(height: 28))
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
                #if os(macOS)
                notices(model)
                ScrollView {
                    VStack(spacing: Theme.space3) {
                        ForEach(model.devices) { device in
                            deviceRow(device, model).padding(Theme.space4).cardSurface()
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier("device.\(device.name)")
                        }
                    }
                    .padding(.horizontal, Theme.space6).padding(.bottom, Theme.space6)
                }
                .padding(.horizontal, -Theme.space6)   // room for the shadows of the cards
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityIdentifier("devices.list")
                #else
                List {
                    Section { notices(model) }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                    Section {
                        ForEach(model.devices) { device in
                            deviceRow(device, model).listRowBackground(Theme.surface1)
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier("device.\(device.name)")
                        }
                    }
                }
                .accessibilityIdentifier("devices.list")
                #endif
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        #if os(macOS)
        .padding([.horizontal, .top], Theme.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { Theme.surface0.ignoresSafeArea() }
        #else
        .dialogPage()
        #endif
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

    @ViewBuilder private func notices(_ model: DevicesModel) -> some View {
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
    }

    private func deviceRow(_ device: DeviceRecord, _ model: DevicesModel) -> some View {
        HStack(spacing: Theme.space3) {
            #if os(macOS)
            Image(.devices).font(.title3).foregroundStyle(Theme.accent).frame(width: 38, height: 38)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.radiusS, style: .continuous))
                .accessibilityHidden(true)
            #endif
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
        #if os(macOS)
        .buttonStyle(PillButtonStyle(height: 28))
        #endif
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
        Group {
            #if os(macOS)
            SettingsForm {
                if !events.isEmpty {
                    SettingsSection {
                        ForEach(events, id: \.seq) { event in
                            if event.seq != events.first?.seq { SettingsDivider() }
                            row(event)
                        }
                    }
                }
            }
            #else
            List(events, id: \.seq) { row($0).listRowBackground(Theme.surface1) }.dialogPage()
            #endif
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

    private func row(_ event: SecurityEvent) -> some View {
        VStack(alignment: .leading) {
            Text(Self.title(event.event.kind)).font(.body.weight(.medium))
            Text(Date(timeIntervalSince1970: Double(event.event.createdAt) / 1000).formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
        }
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
        .dialogPage()
        .task { server = await app.ownServerAddress() }
    }
}
