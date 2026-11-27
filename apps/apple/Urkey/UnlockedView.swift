import SwiftUI
import UrkeyAppModel

/// The unlocked app. A placeholder until task 10 adds the split view, list, detail and editor:
/// it proves the shell end to end (create, lock, unlock, sync state, quit locks).
struct UnlockedView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: Theme.space4) {
            Image(systemName: "checkmark.shield.fill").font(.system(size: 34)).foregroundStyle(Theme.ok)
            Text("Your vault is unlocked").font(.title2.weight(.semibold)).accessibilityIdentifier("unlocked.title")
            Text("\(app.vault?.items.count ?? 0) items · \(app.syncState.message)")
                .font(.callout).foregroundStyle(Theme.text2)
                .accessibilityIdentifier("unlocked.status")
            if app.finishSetupNeeded {
                Banner(kind: .warning, text: "Your Emergency Kit was never confirmed. Create a new Recovery Key in Settings soon.")
            }
            // ⌘L is the Vault menu's shortcut; the button is the same action.
            Button("Lock") { app.lock() }
                .accessibilityIdentifier("unlocked.lock")
            Text("The vault screens arrive in the next step.").font(.caption).foregroundStyle(Theme.text3)
        }
        .padding(Theme.space8)
    }
}
