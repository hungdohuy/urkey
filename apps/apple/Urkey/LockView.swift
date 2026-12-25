import SwiftUI
import UrkeyAppModel

/// The lock screen (screens.md §3.4, native-ui-refresh.md §6.6). A centred column on the system
/// background (it paints nothing full-screen). The mark sits over a soft brand-gradient wash, the one
/// brand moment. One prominent button: Unlock with Face ID when offered, otherwise Unlock. The column
/// scrolls, so every control stays reachable at the largest Dynamic Type sizes.
struct LockView: View {
    private enum Field { case secretKey, password }

    @Bindable var model: LockModel
    @State private var confirmForgot = false
    #if os(macOS)
    @State private var deletingVault = false
    #endif
    @FocusState private var focus: Field?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        #if os(macOS)
        Group {
            if let recovery = model.recovery {
                DeviceRecoveryView(model: recovery) { deletingVault = true }
            } else {
                lockScreen
            }
        }
        .sheet(isPresented: $deletingVault) {
            DeleteVaultSheet(keysAreLost: true) { typed in await model.deleteVault(typed: typed) }
        }
        #else
        lockScreen
        #endif
    }

    private var lockScreen: some View {
        ScrollView {
            VStack(spacing: Theme.space4) {
                // While the password field waits, the throttle notice carries the picture instead.
                if !model.throttle.isThrottled { Illustration(.locked, size: 150) }
                Text("UrKey is locked").font(.title2.weight(.semibold)).accessibilityIdentifier("lock.title")
                if let reason = model.reason {
                    Text(reason.message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                if model.needsNewSecretKey {
                    Banner(kind: .warning, text: model.isDeviceOnly
                        ? "This \(DeviceWord.name) no longer has your Secret Key. Enter it from your Emergency Kit."
                        : "Your Secret Key was changed on another device. Enter the new one from your new Emergency Kit.")
                    SecureField(model.isDeviceOnly ? "Secret Key (UK1-…)" : "New Secret Key (UK1-…)", text: $model.secretKeyText)
                        .textFieldStyle(.roundedBorder).secretEntry()
                        .focused($focus, equals: .secretKey)
                        .accessibilityIdentifier("lock.secretKey")
                    Button("Save Secret Key") { Task { await model.submitNewSecretKey() } }
                        .buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible)
                        .accessibilityIdentifier("lock.saveSecretKey")
                }
                if let notice = model.biometricNotice {
                    Banner(kind: .warning, text: notice.text).accessibilityIdentifier("lock.biometric.notice")
                }
                PasswordField(
                    title: "Master password", text: $model.password, focus: $focus, tag: .password,
                    biometric: model.biometricOption, isBusy: model.isBusy,
                    onBiometric: { Task { await model.unlockWithBiometrics() } },
                    onSubmit: { if !model.isBusy { Task { await model.unlock() } } }
                )
                .disabled(model.throttle.isThrottled)
                ThrottleNotice(countdown: model.throttle, identifier: "lock.throttle.message")
                if let error = model.error { Banner(kind: .error, text: error.message).accessibilityIdentifier("lock.error") }
                unlockButton
                Button("Forgot your password? Use your Recovery Key") {
                    // A device-only vault is recovered here; nothing is removed, so nothing to confirm.
                    if model.isDeviceOnly { model.beginDeviceRecovery() } else { confirmForgot = true }
                }
                    .linkButtonStyle()
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("lock.forgot")
            }
            .frame(maxWidth: 400)
            .padding(Theme.space6)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
        // Once per lock, when the window or scene is active (the model spends the prompt budget; a
        // cancel or a notice leaves the password field). Never with the app inactive: a system prompt
        // would fail there (biometric-unlock.md §5).
        .task(id: scenePhase) { if scenePhase == .active { await model.appeared() } }
        .onAppear { focus = model.needsNewSecretKey ? .secretKey : .password }
        // The wait ended: the field is usable again.
        .onChange(of: model.throttle.isThrottled) { _, waiting in if !waiting { focus = .password } }
        .onDisappear { model.throttle.stop() }
        .confirmationDialog(
            "Remove this account from this \(DeviceWord.name)?", isPresented: $confirmForgot, titleVisibility: .visible
        ) {
            Button("Remove and use my Recovery Key", role: .destructive) { Task { await model.forgotPassword() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Changes that were never synced from this \(DeviceWord.name) are lost. Your vault stays safe on the server, and your Recovery Key opens it.")
        }
    }

    /// The one prominent action; the biometric button lives inside the password field.
    private var unlockButton: some View {
        Button(model.isBusy ? "Unlocking…" : "Unlock") { Task { await model.unlock() } }
            .primaryAction()
            .disabled(model.isBusy || model.throttle.isThrottled)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("lock.unlock")
    }
}
