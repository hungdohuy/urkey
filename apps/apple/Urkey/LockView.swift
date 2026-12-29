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
    #if os(macOS)
    /// Whether this window is the key window.
    @Environment(\.controlActiveState) private var activeState
    #else
    @Environment(\.scenePhase) private var scenePhase
    #endif

    var body: some View {
        #if os(macOS)
        Group {
            if let recovery = model.recovery {
                DeviceRecoveryView(model: recovery) { deletingVault = true }
            } else {
                lockScreen
                    .opacity(model.isPrepared ? 1 : 0)
                    // The sensor waits while this window is in front (biometric-unlock.md §5).
                    .task { await model.prepare() }
                    .onChange(of: activeState, initial: true) { _, _ in updateListening() }
                    // The window can stay the key window while the Mac is locked or asleep, which ends the question.
                    .onChange(of: MacScreen.shared.isInUse) { _, _ in updateListening() }
                    .onChange(of: model.asksForTouchID) { _, asks in if !asks { focus = .password } }
                    .onDisappear { model.disappeared() }
            }
        }
        .sheet(isPresented: $deletingVault) {
            DeleteVaultSheet(keysAreLost: true) { typed in await model.deleteVault(typed: typed) }
        }
        #else
        lockScreen
        #endif
    }

    #if os(macOS)
    private func updateListening() {
        if activeState == .key, MacScreen.shared.isInUse { Task { await model.cameToFront() } } else { model.stopListening() }
    }

    /// Touch ID is on: in place of the field and "Unlock", in the same sizes. The finger unlocks without a click.
    @ViewBuilder private var touchIDControls: some View {
        Button { model.askForTouchID() } label: {
            HStack(spacing: Theme.space2) {
                Group {
                    if let surface = model.surface {
                        TouchIDView(surface: surface).id(ObjectIdentifier(surface))
                    } else {
                        Image(systemName: "touchid").font(.title).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
                Text(model.needsRetry ? "Try Touch ID again" : "Touch ID to unlock")
                    .foregroundStyle(model.needsRetry ? Theme.accent : Theme.text1)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            // All of it behind: Apple's fingerprint fades when anything is drawn over it.
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.adaptive(ThemeHex.surface1))
                    .strokeBorder(Theme.border)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(model.needsRetry)
        .accessibilityIdentifier("lock.touchid")
        if let error = model.error { Banner(kind: .error, text: error.message).accessibilityIdentifier("lock.error") }
        Button("Use master password") { model.usePassword() }
            .buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible)
            .accessibilityIdentifier("lock.usePassword")
            // Return works too. Not on the button itself: a default button is drawn prominent, and the finger comes first.
            .background {
                Button("") { model.usePassword() }.keyboardShortcut(.defaultAction).opacity(0).accessibilityHidden(true)
            }
    }
    #endif

    private var lockScreen: some View {
        ScrollView {
            VStack(spacing: Theme.space4) {
                // While the password field waits, the throttle notice carries the picture instead.
                if !model.throttle.isThrottled || showsTouchID { Illustration(.locked, size: 150) }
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
                #if os(macOS)
                if showsTouchID { touchIDControls } else { passwordControls }
                #else
                passwordControls
                #endif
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
        #if os(iOS)
        // Once per lock, when the scene is active (the model spends the prompt budget; a
        // cancel or a notice leaves the password field). Never with the app inactive: a system prompt
        // would fail there (biometric-unlock.md §5).
        .task(id: scenePhase) { if scenePhase == .active { await model.appeared() } }
        .onDisappear { model.throttle.stop() }
        #endif
        .onAppear { focus = model.needsNewSecretKey ? .secretKey : .password }
        // The wait ended: the field is usable again.
        .onChange(of: model.throttle.isThrottled) { _, waiting in if !waiting, !showsTouchID { focus = .password } }
        .confirmDialog(
            RemoveAccountText.title, isPresented: $confirmForgot,
            message: RemoveAccountText.message + " Then sign in again with your Recovery Key.",
            confirm: "Remove and use Recovery Key"
        ) { Task { await model.forgotPassword() } }
    }

    /// Never on iPhone and iPad: Face ID and Touch ID ask in a system window there.
    private var showsTouchID: Bool { model.asksForTouchID && !model.needsNewSecretKey }

    @ViewBuilder private var passwordControls: some View {
        PasswordField(
            title: "Master password", text: $model.password, focus: $focus, tag: .password,
            biometric: model.biometricOption, isBusy: model.isBusy,
            onBiometric: {
                #if os(macOS)
                model.askForTouchID()
                #else
                Task { await model.unlockWithBiometrics() }
                #endif
            },
            onSubmit: { if !model.isBusy { Task { await model.unlock() } } }
        )
        .disabled(model.throttle.isThrottled)
        ThrottleNotice(countdown: model.throttle, identifier: "lock.throttle.message")
        if let error = model.error { Banner(kind: .error, text: error.message).accessibilityIdentifier("lock.error") }
        unlockButton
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
