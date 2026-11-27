#if os(iOS)
import SwiftUI
import UrkeyAppModel

/// The iOS app shell (N4.1): one window showing the same `RootView` flow as the Mac. The iOS
/// navigation, privacy cover and auto-lock wiring are N4.3 (docs/architecture/ios-app.md §5).
@main
struct UrkeyApp: App {
    @State private var app = AppBootstrap.makeApp()
    @AppStorage("theme") private var theme = ThemeChoice.system.rawValue

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
                .environment(app)
                .preferredColorScheme(ThemeChoice(rawValue: theme)?.scheme)
        }
    }
}
#endif
