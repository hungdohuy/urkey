import SwiftUI
import UniformTypeIdentifiers
import UrkeyAppModel
import UrkeyKit

/// This Mac was removed from the account (sync.md §8.3, design §4.8).
struct RevokedView: View {
    @Environment(AppModel.self) private var app
    let pending: Int
    @State private var password = ""
    @State private var message: String?
    @State private var exported = false

    var body: some View {
        VStack(spacing: Theme.space4) {
            Image(systemName: "xmark.shield.fill").font(.system(size: 34)).foregroundStyle(Theme.danger)
            Text("This Mac was removed from your account").font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("revoked.title")
            if pending > 0 {
                Banner(kind: .warning, text: "\(pending) change\(pending == 1 ? " was" : "s were") never synced from this Mac. Save them in an encrypted file before you remove the account from this Mac.")
                SecureField("Master password", text: $password)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                    .accessibilityIdentifier("revoked.password")
                Button("Export unsynced changes…") { Task { await export() } }
                    .accessibilityIdentifier("revoked.export")
                if exported { Text("Saved").font(.callout).foregroundStyle(Theme.ok) }
            }
            if let message { Banner(kind: .error, text: message).frame(maxWidth: 320) }
            Button("Remove from this Mac") { Task { try? await app.removeLocalAccount() } }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: 320)
                .accessibilityIdentifier("revoked.remove")
        }
        .padding(Theme.space8)
    }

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
}
