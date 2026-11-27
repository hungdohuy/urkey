import AppKit
import SwiftUI
import UrkeyAppModel

/// Chooses the screen from the app phase (design §5.1, §5.2). The window title never shows
/// decrypted content.
struct RootView: View {
    let app: AppModel
    @State private var onboarding: OnboardingModel
    @State private var lockModel: LockModel

    init(app: AppModel) {
        self.app = app
        _onboarding = State(initialValue: OnboardingModel(app: app, deviceName: AppBootstrap.defaultDeviceName))
        _lockModel = State(initialValue: LockModel(app: app))
    }

    var body: some View {
        ZStack {
            Theme.surface0.ignoresSafeArea()
            switch app.phase {
            case .launching:
                ProgressView().controlSize(.large)
            case .welcome:
                WelcomeView(model: onboarding)
            case .emergencyKit(let kit):
                EmergencyKitView(model: kit)
            case .locked:
                LockView(model: lockModel)
            case .unlocked:
                UnlockedView()
            case .revoked(let pending):
                RevokedView(pending: pending)
            }
        }
        .task { await app.launch() }
        // Quitting locks: the models go and the clipboard is cleared if it still holds our copy.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            app.lock()
        }
    }
}
