#if os(iOS)
import SwiftUI
import AuthenticationServices
import UrkeyAppModel
import UrkeyKit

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
                        link("AutoFill", "key.viewfinder", id: "settings.autofill") { AutoFillTab() }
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

#if os(iOS)
/// Settings › AutoFill (ios-app.md §6.7): the provider's system status, a shortcut to the system
/// settings, and the Quick fill switch with what exactly it registers.
struct AutoFillTab: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AutoFillSettingsModel?

    var body: some View {
        Form {
            if let model {
                Section("Password provider") {
                    Label(model.statusText, systemImage: model.needsSystemSetup ? "exclamationmark.triangle" : "checkmark.circle")
                        .accessibilityIdentifier("settings.autofill.status")
                    if model.needsSystemSetup {
                        Text(AutoFillSettingsModel.enableGuidance).font(.caption).foregroundStyle(Theme.text2)
                            .accessibilityIdentifier("settings.autofill.guidance")
                    }
                    Button("Open AutoFill settings") {
                        Task { try? await ASSettingsHelper.openCredentialProviderAppSettings() }
                    }
                    .accessibilityIdentifier("settings.autofill.openSettings")
                }
                Section("Quick fill") {
                    Toggle("Show usernames above the keyboard", isOn: Binding(
                        get: { model.quickFillOn }, set: { on in Task { await model.setQuickFill(on) } }))
                        .disabled(model.isBusy)
                        .accessibilityIdentifier("settings.autofill.quickfill")
                    Text(AutoFillSettingsModel.quickFillExplanation).font(.caption).foregroundStyle(Theme.text2)
                        .accessibilityIdentifier("settings.autofill.explanation")
                    if let note = model.failureNote {
                        Text(note).font(.caption).foregroundStyle(Theme.text2)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { model = AutoFillSettingsModel(app: app); await model?.refresh() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await model?.refresh() } } }
    }
}
#endif
