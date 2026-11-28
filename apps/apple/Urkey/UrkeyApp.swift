#if os(macOS)
import AppKit
import SwiftUI
import UrkeyAppModel

@main
struct UrkeyApp: App {
    @State private var app = AppBootstrap.makeApp()

    var body: some Scene {
        Window("UrKey", id: "main") {
            RootView(app: app)
                .environment(app)
                .frame(minWidth: 520, minHeight: 560)
        }
        .defaultSize(width: 1000, height: 680)
        .commands {
            CommandMenu("Vault") {
                Button("Lock") { app.lock() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(app.phase != .unlocked)
            }
        }
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(app)
        }
    }
}
#endif
