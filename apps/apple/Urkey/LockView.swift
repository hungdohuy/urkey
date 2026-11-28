import SwiftUI
import UrkeyAppModel

/// The lock screen (screens.md §3.4).
struct LockView: View {
    @Bindable var model: LockModel
    @State private var confirmForgot = false
    @FocusState private var passwordFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: Theme.space4) {
            BrandMark(size: 64)
            Text("UrKey is locked").font(.title2.weight(.semibold)).accessibilityIdentifier("lock.title")
            if let reason = model.reason {
                Text(reason.message).font(.callout).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
            }
            if model.needsNewSecretKey {
                Banner(kind: .warning, text: "Your Secret Key was changed on another device. Enter the new one from your new Emergency Kit.")
                SecureField("New Secret Key (UK1-…)", text: $model.secretKeyText)
                    .textFieldStyle(.roundedBorder).secretEntry().frame(maxWidth: 320)
                    .accessibilityIdentifier("lock.secretKey")
                Button("Save Secret Key") { Task { await model.submitNewSecretKey() } }
                    .accessibilityIdentifier("lock.saveSecretKey")
            }
            if let kind = model.biometricOption {
                Button {
                    Task { await model.unlockWithBiometrics() }
                } label: {
                    Label("Unlock with \(kind.displayName)", systemImage: kind == .faceID ? "faceid" : "touchid")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(Theme.accent)
                .frame(maxWidth: 320)
                .disabled(model.isBusy)
                .accessibilityIdentifier("lock.biometric")
            }
            if let notice = model.biometricNotice {
                Banner(kind: .warning, text: notice.text).frame(maxWidth: 320).accessibilityIdentifier("lock.biometric.notice")
            }
            SecureField("Master password", text: $model.password)
                .textFieldStyle(.roundedBorder).secretEntry().frame(maxWidth: 320)
                .focused($passwordFocused)
                .submitsOnReturn { if !model.isBusy { Task { await model.unlock() } } }
                .accessibilityIdentifier("lock.password")
            if let error = model.error { Banner(kind: .error, text: error.message).frame(maxWidth: 320).accessibilityIdentifier("lock.error") }
            Button(model.isBusy ? "Unlocking…" : "Unlock") { Task { await model.unlock() } }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: 320)
                .disabled(model.isBusy)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("lock.unlock")
            Button("Forgot your password? Use your Recovery Key") { confirmForgot = true }
                .linkButtonStyle()
                .accessibilityIdentifier("lock.forgot")
        }
        .padding(Theme.space8)
        // Once per lock, when the window or scene is active (the model spends the prompt budget; a
        // cancel or a notice leaves the password field). Never with the app inactive: a system prompt
        // would fail there (biometric-unlock.md §5).
        .task(id: scenePhase) { if scenePhase == .active { await model.appeared() } }
        #if os(iOS)
        .onAppear { passwordFocused = true }
        #endif
        .confirmationDialog(
            "Remove this account from this \(DeviceWord.name)?", isPresented: $confirmForgot, titleVisibility: .visible
        ) {
            Button("Remove and use my Recovery Key", role: .destructive) { Task { await model.forgotPassword() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Changes that were never synced from this \(DeviceWord.name) are lost. Your vault stays safe on the server, and your Recovery Key opens it.")
        }
    }
}
