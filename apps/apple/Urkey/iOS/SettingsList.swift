#if os(iOS)
import SwiftUI
import UrkeyAppModel

/// Settings on iOS (screens.md §3.13, ios-app.md §5.2): a list whose rows push the same pages the Mac
/// shows as tabs. No SSH page (the agent is a Mac feature) and no export or restore (R-IOS-1).
/// Locked, there is nothing to change and nothing decrypted to show.
struct SettingsList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if app.phase == .unlocked {
                    List {
                        link("General", "gearshape", id: "settings.general") { GeneralTab() }
                        link("Security", "lock.shield", id: "settings.security") { SecurityTab() }
                        link("Devices", "iphone.and.ipad", id: "settings.devices") { DevicesTab() }
                        link("Activity", "clock.arrow.circlepath", id: "settings.activity") { ActivityTab() }
                        link("About", "info.circle", id: "settings.about") { AboutTab() }
                    }
                } else {
                    VStack(spacing: Theme.space3) {
                        Image(systemName: "lock.fill").font(.system(size: 28)).foregroundStyle(Theme.text3)
                        Text("Unlock UrKey to change its settings.").foregroundStyle(Theme.text2)
                            .accessibilityIdentifier("settings.locked")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("settings.done")
                }
            }
        }
        .accessibilityIdentifier("settings.root")
    }

    private func link<Destination: View>(
        _ title: String, _ icon: String, id: String, @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        } label: {
            Label(title, systemImage: icon)
        }
        .accessibilityIdentifier(id)
    }
}
#endif
