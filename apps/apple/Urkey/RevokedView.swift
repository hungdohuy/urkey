import SwiftUI
import UniformTypeIdentifiers
import UrkeyAppModel
import UrkeyKit

/// This device was removed from the account (sync.md §8.3, design §4.8).
struct RevokedView: View {
    @Environment(AppModel.self) private var app
    let pending: Int
    @State private var password = ""
    @State private var message: String?
    @State private var exported = false
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 44

    var body: some View {
        ScrollView {
        VStack(spacing: Theme.space4) {
            Image(systemName: "xmark.shield.fill").font(.system(size: symbolSize)).foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
            Text("This \(DeviceWord.name) was removed from your account").font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("revoked.title")
            if pending > 0 {
                #if os(macOS)
                Banner(kind: .warning, text: "\(pending) change\(pending == 1 ? " was" : "s were") never synced from this \(DeviceWord.name). Save them in an encrypted file before you remove the account from this \(DeviceWord.name).")
                SecureField("Master password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("revoked.password")
                Button("Export unsynced changes…") { Task { await export() } }
                    .accessibilityIdentifier("revoked.export")
                if exported { Label("Saved", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(Theme.ok) }
                #else
                // No export on iOS (R-IOS-1, Q-N4-3): say plainly what removing the account costs.
                Banner(kind: .warning, text: "\(pending) change\(pending == 1 ? " was" : "s were") never synced from this \(DeviceWord.name) and will be lost when you remove the account.")
                #endif
            }
            if let message { Banner(kind: .error, text: message) }
            Button("Remove from this \(DeviceWord.name)") { Task { try? await app.removeLocalAccount() } }
                .primaryAction()
                .accessibilityIdentifier("revoked.remove")
        }
        .frame(maxWidth: 400)
        .padding(Theme.space6)
        .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
    }

    #if os(macOS)
    private func export() async {
        let secret = SecretBytes(utf8: password)
        password = ""
        do {
            let file = try await app.exportUnsynced(password: secret)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "urkey-unsynced.urkey-export"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try file.write(to: url, atomically: true, encoding: .utf8)
            exported = true
            message = nil
        } catch let error as UrkeyError {
            message = error.message
        } catch {
            message = "Could not save the file."
        }
    }
    #endif
}
