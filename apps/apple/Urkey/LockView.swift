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
    @FocusState private var focus: Field?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.space4) {
                // While the password field waits, the throttle notice carries the picture instead.
                if !model.throttle.isThrottled { BrandHeader(markSize: 64) }
                Text("UrKey is locked").font(.title2.weight(.semibold)).accessibilityIdentifier("lock.title")
                if let reason = model.reason {
                    Text(reason.message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                if model.needsNewSecretKey {
                    Banner(kind: .warning, text: "Your Secret Key was changed on another device. Enter the new one from your new Emergency Kit.")
                    SecureField("New Secret Key (UK1-…)", text: $model.secretKeyText)
                        .textFieldStyle(.roundedBorder).secretEntry()
                        .focused($focus, equals: .secretKey)
                        .accessibilityIdentifier("lock.secretKey")
                    Button("Save Secret Key") { Task { await model.submitNewSecretKey() } }
                        .buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible)
                        .accessibilityIdentifier("lock.saveSecretKey")
                }
                if let kind = model.biometricOption {
                    Button {
                        Task { await model.unlockWithBiometrics() }
                    } label: {
                        Label("Unlock with \(kind.displayName)", systemImage: kind == .faceID ? "faceid" : "touchid")
                    }
                    .primaryAction()
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("lock.biometric")
                }
                if let notice = model.biometricNotice {
                    Banner(kind: .warning, text: notice.text).accessibilityIdentifier("lock.biometric.notice")
                }
                SecureField("Master password", text: $model.password)
                    .textFieldStyle(.roundedBorder).secretEntry()
                    .focused($focus, equals: .password)
                    .submitsOnReturn { if !model.isBusy { Task { await model.unlock() } } }
                    .disabled(model.throttle.isThrottled)
                    .accessibilityIdentifier("lock.password")
                ThrottleNotice(countdown: model.throttle, identifier: "lock.throttle.message")
                if let error = model.error { Banner(kind: .error, text: error.message).accessibilityIdentifier("lock.error") }
                unlockButton
                Button("Forgot your password? Use your Recovery Key") { confirmForgot = true }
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

    /// Prominent only when there is no biometric button: one prominent action per screen.
    @ViewBuilder private var unlockButton: some View {
        let title = model.isBusy ? "Unlocking…" : "Unlock"
        if model.biometricOption == nil {
            Button(title) { Task { await model.unlock() } }
                .primaryAction()
                .disabled(model.isBusy || model.throttle.isThrottled)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("lock.unlock")
        } else {
            Button(title) { Task { await model.unlock() } }
                .buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible)
                .disabled(model.isBusy || model.throttle.isThrottled)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("lock.unlock")
        }
    }
}

/// The mark over a soft brand-gradient wash: the one brand moment of the lock and onboarding screens
/// (brand.md §4). Content layer, not glass; decoration only, hidden from VoiceOver.
struct BrandHeader: View {
    var markSize: CGFloat = 64

    var body: some View {
        BrandMark(size: markSize)
            .background {
                Circle()
                    .fill(Theme.brandGradient)
                    .opacity(0.15)
                    .frame(width: markSize * 2.4, height: markSize * 2.4)
                    .blur(radius: markSize * 0.25)
            }
            // On the Mac the wash must not run under the title below it.
            #if os(macOS)
            .padding(.vertical, markSize * 0.7)
            #else
            .padding(.vertical, markSize * 0.3)
            #endif
    }
}
