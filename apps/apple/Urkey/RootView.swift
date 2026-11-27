import SwiftUI
import UrkeyAppModel
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Chooses the screen from the app phase (design §5.1, §5.2). The window title never shows
/// decrypted content.
struct RootView: View {
    let app: AppModel
    @State private var onboarding: OnboardingModel
    @State private var lockModel: LockModel
    @State private var toast = ToastCenter()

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
                if let vault = app.vault { VaultView(vault: vault) } else { ProgressView() }
            case .revoked(let pending):
                RevokedView(pending: pending)
            }
        }
        .overlay(alignment: .bottom) { ToastOverlay(center: toast) }
        .animation(.easeInOut(duration: 0.2), value: toast.message)
        .environment(toast)
        .task { await app.launch() }
        // Quitting locks: the models go and the clipboard is cleared if it still holds our copy.
        .onReceive(NotificationCenter.default.publisher(for: Self.willTerminate)) { _ in
            app.lock()
        }
    }

    #if os(macOS)
    private static let willTerminate = NSApplication.willTerminateNotification
    #else
    private static let willTerminate = UIApplication.willTerminateNotification
    #endif
}
