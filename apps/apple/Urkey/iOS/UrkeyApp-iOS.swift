#if os(iOS)
import SwiftUI
import UIKit
import UrkeyAppModel
import UrkeyKit

/// The iOS app shell (N4.1): one window showing the same `RootView` flow as the Mac. The iOS
/// navigation and privacy cover are N4.3 (docs/architecture/ios-app.md §5); the auto-lock
/// forwarding (R-IOS-6) is here: leaving the foreground starts the background clock, returning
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
