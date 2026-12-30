#if os(iOS)
import SwiftUI
import UrkeyAppModel

/// The sections of the unlocked app (native-ui-refresh.md §5.1). Needs attention is a badge and a
/// list row, not a tab; Lock is a toolbar action in the Vault tab.
enum AppTab: Hashable {
    case vault, generator, settings, search
}

/// The unlocked app on iPhone and iPad: the system tab bar (Liquid Glass, minimised on scroll), a
/// sidebar on iPad (`.sidebarAdaptable`). A lock replaces the whole view, so the selected tab, every
/// navigation stack and the search query are torn down with it and each unlock opens on Vault.
struct UnlockedTabs: View {
    @Bindable var vault: VaultModel
    @State private var tab: AppTab = .vault

    /// Leaving a tab closes its editor, so unsaved changes are asked about first.
    private var selection: Binding<AppTab> {
        Binding(get: { tab }, set: { new in if new != tab { vault.leaveEditor { tab = new } } })
    }

    var body: some View {
        // Read so that the view updates when the question comes up: only then does the tab bar go back to `tab`. Without
        // it the bar stays on the tapped tab, and the editor with its question is out of sight.
        let _ = vault.asksToDiscard
        TabView(selection: selection) {
            Tab("Vault", image: AppIcon.login.asset, value: AppTab.vault) {
                VaultTab(vault: vault, isActive: tab == .vault)
            }
            .badge(vault.conflicts.count)
            Tab("Generator", image: AppIcon.generate.asset, value: AppTab.generator) {
                GeneratorTab(vault: vault)
            }
            Tab("Settings", image: AppIcon.settings.asset, value: AppTab.settings) {
                SettingsList()
            }
            Tab(value: AppTab.search, role: .search) {
                SearchTab(vault: vault)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewSearchActivation(.searchTabSelection)
        .accessibilityIdentifier("tabs.root")
        // One decrypted item at a time, and none left open on a tab the user is not looking at.
        .onChange(of: tab) { _, _ in
            vault.closeEditor()
            vault.closeDetail()
        }
    }
}
#endif
