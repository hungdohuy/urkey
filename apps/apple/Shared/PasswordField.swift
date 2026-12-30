import SwiftUI
import UrkeyKit

/// The master-password field of the lock screen: one bordered field with an eye to show or hide what was
/// typed and, when the device offers it, a Touch ID or Face ID button on the trailing side. The icon is
/// chosen from the device's biometric kind, never assumed. The plain text is only on screen while the eye
/// is on and goes back to dots whenever the view appears again (a lock rebuilds it).
struct PasswordField<Tag: Hashable>: View {
    let title: String
    @Binding var text: String
    @FocusState.Binding var focus: Tag?
    let tag: Tag
    var biometric: BiometricKind?
    var isBusy = false
    var onBiometric: () -> Void = {}
    var onSubmit: () -> Void = {}
    @State private var revealed = false

    var body: some View {
        HStack(spacing: Theme.space2) {
            Group {
                if revealed {
                    TextField(title, text: $text)
                } else {
                    SecureField(title, text: $text)
                }
            }
            .textFieldStyle(.plain)
            .secretEntry()
            .focused($focus, equals: tag)
            .submitsOnReturn(onSubmit)
            .accessibilityIdentifier("lock.password")

            Button {
                revealed.toggle()
                focus = tag
            } label: {
                Image(revealed ? .hide : .show).touchTarget()
            }
            .buttonStyle(.borderless)
            .help("\(revealed ? "Hide" : "Show") \(title.lowercased())")
            .accessibilityLabel("\(revealed ? "Hide" : "Show") \(title.lowercased())")
            .accessibilityIdentifier("lock.password.reveal")

            if let biometric {
                Divider().frame(height: 24)
                Button(action: onBiometric) {
                    Image(systemName: biometric == .faceID ? "faceid" : "touchid")
                        .font(.title3)
                        .touchTarget()
                }
                .buttonStyle(.borderless)
                .disabled(isBusy)
                .help("Unlock with \(biometric.displayName)")
                .accessibilityLabel("Unlock with \(biometric.displayName)")
                .accessibilityIdentifier("lock.biometric")
            }
        }
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, Theme.space3)
        .frame(minHeight: 44)
        .background(Color.adaptive(ThemeHex.surface1), in: RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous)
                .strokeBorder(focus == tag ? Theme.accent.opacity(0.55) : Theme.border, lineWidth: focus == tag ? 3 : 1)
        }
    }
}
