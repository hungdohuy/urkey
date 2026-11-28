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

    var body: some View {
        TabView(selection: $tab) {
            Tab("Vault", systemImage: "key.fill", value: AppTab.vault) {
                VaultTab(vault: vault, isActive: tab == .vault).toastHost()
            }
            .badge(vault.conflicts.count)
            Tab("Generator", systemImage: "wand.and.stars", value: AppTab.generator) {
                GeneratorTab(vault: vault).toastHost()
            }
            Tab("Settings", systemImage: "gearshape.fill", value: AppTab.settings) {
                SettingsList().toastHost()
            }
            Tab(value: AppTab.search, role: .search) {
                SearchTab(vault: vault).toastHost()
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
