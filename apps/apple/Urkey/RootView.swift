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

    init(app: AppModel) {
        self.app = app
        _onboarding = State(initialValue: OnboardingModel(app: app, deviceName: AppBootstrap.defaultDeviceName))
        _lockModel = State(initialValue: LockModel(app: app))
    }

    var body: some View {
        ZStack {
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
                if let vault = app.vault { unlocked(vault) } else { ProgressView() }
            case .revoked(let pending):
                RevokedView(pending: pending)
            }
        }
        // One soft page behind every screen, so that the white panels and pills stand out (design-principles.md §3.8).
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Theme.surface0.ignoresSafeArea() }
        .tint(Theme.accent)
        .task {
            await app.launch()
            #if URKEY_DEV_APP && os(macOS)
            await DemoAccount.takeFromLaunchArguments()?.open(in: app)
            #endif
        }
        // Quitting locks: the models go and the clipboard is cleared if it still holds our copy.
        .onReceive(NotificationCenter.default.publisher(for: Self.willTerminate)) { _ in
            app.lock()
        }
    }

    @ViewBuilder private func unlocked(_ vault: VaultModel) -> some View {
        #if os(macOS)
        VaultView(vault: vault)
        #else
        UnlockedTabs(vault: vault)
        #endif
    }

    #if os(macOS)
    private static let willTerminate = NSApplication.willTerminateNotification
    #else
    private static let willTerminate = UIApplication.willTerminateNotification
    #endif
}
