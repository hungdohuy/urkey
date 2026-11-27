import AppKit
import SwiftUI
import UrkeyAppModel

@main
struct UrkeyApp: App {
    @State private var app = AppBootstrap.makeApp()

    var body: some Scene {
        Window("urkey", id: "main") {
            RootView(app: app)
                .environment(app)
                .frame(minWidth: 520, minHeight: 560)
        }
        .commands {
            CommandMenu("Vault") {
                Button("Lock") { app.lock() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(app.phase != .unlocked)
            }
        }
        .windowResizability(.contentMinSize)
    }
}
