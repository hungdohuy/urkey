#if os(iOS)
import SwiftUI
import UIKit
import UrkeyAppModel
import UrkeyKit

/// The iOS app: one window showing the same `RootView` flow as the Mac (docs/architecture/ios-app.md
/// §5). Leaving the foreground covers the screen, starts the background clock (R-IOS-6), returning
/// checks it at once, and the device lock locks the vault.
@main
struct UrkeyApp: App {
    @State private var app = AppBootstrap.makeApp()
    @AppStorage("theme") private var theme = ThemeChoice.system.rawValue
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
                .environment(app)
                .preferredColorScheme(ThemeChoice(rawValue: theme)?.scheme)
                .onChange(of: scenePhase) { _, phase in
                    // Not active: cover the app switcher snapshot (also over sheets) and hide any
                    // revealed value (design-principles §5).
                    PrivacyCover.set(visible: phase != .active)
                    if phase != .active { app.vault?.detail?.hide() }
                    switch phase {
                    case .background:
                        IOSLockWiring.idle.markBackground()
                        app.checkAutoLockNow()   // "Immediately" locks here
                    case .active:
                        IOSLockWiring.idle.markForeground()
                        app.checkAutoLockNow()   // away longer than the setting: lock before anything shows
                    default:
                        break
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
                    IOSLockWiring.events.send(.screenLocked)
                }
        }
    }
}
#endif
