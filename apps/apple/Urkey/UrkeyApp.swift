#if os(macOS)
import AppKit
import SwiftUI
import UrkeyAppModel
import UrkeyKit

@main
struct UrkeyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppBootstrap.makeApp()

    var body: some Scene {
        Window("UrKey", id: "main") {
            RootView(app: app)
                .environment(app)
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 1000, height: 680)
        .commands { VaultCommands(app: app) }
        .windowResizability(.contentMinSize)

        // The menu bar extra (docs/ux/menu-bar-quick-access.md): quick search and copy without opening the
        // window. A template glyph, so macOS tints it for the menu bar. Turned off in Settings › General.
        MenuBarExtra(
            "UrKey", image: "MenuBarGlyph",
            isInserted: Binding(get: { app.menuBar?.isEnabled ?? false }, set: { app.menuBar?.setEnabled($0) })
        ) {
            if let model = app.menuBar { MenuBarContent(model: model) }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(app)
        }
    }
}

/// The menu bar (toolbars.md › Desktop: every toolbar command is also a menu command). New items go in
/// File, the rest in the Vault menu. Settings (⌘,) comes from the `Settings` scene. All are disabled
/// unless the vault is unlocked, so nothing here can run on the lock screen.
struct VaultCommands: Commands {
    let app: AppModel
    @FocusedValue(\.findItems) private var findItems
    @FocusedValue(\.showAttention) private var showAttention

    private var unlocked: Bool { app.phase == .unlocked }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Login", icon: .login) { app.vault?.newItem(type: "login") }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!unlocked)
            Button("New Secure Note", icon: .note) { app.vault?.newItem(type: "note") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!unlocked)
            Button("New SSH Key", icon: .ssh) { app.vault?.newItem(type: "ssh_key") }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(!unlocked)
        }
        CommandGroup(after: .textEditing) {
            Button("Find Items", icon: .search) { findItems?() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(!unlocked || findItems == nil)
        }
        CommandMenu("Vault") {
            Menu("Sort By") {
                Picker("Sort By", selection: Binding(get: { app.vault?.sort ?? .title }, set: { app.vault?.sort = $0 })) {
                    Text("Title").tag(SortOrder.title)
                    Text("Recently Edited").tag(SortOrder.recentlyUpdated)
                }
                .pickerStyle(.inline)
            }
            .disabled(!unlocked)
            Button("Needs Attention", icon: .warning) { showAttention?() }
                .disabled(!unlocked || app.vault?.conflicts.isEmpty != false)
            Button("Password Generator", icon: .generate) { app.vault?.showGenerator() }
                .disabled(!unlocked)
            Divider()
            Button("Sync Now", icon: .refresh) { Task { await app.syncNow() } }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!unlocked || app.isDeviceOnly)
            Divider()
            Button("Lock", icon: .lock) { app.lock() }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(!unlocked)
        }
    }
}
#endif
