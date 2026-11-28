#if os(iOS)
import SwiftUI
import UIKit

/// An opaque screen above everything while the app is not active, so the app switcher's snapshot never
/// shows vault content (design-principles §5). It is a window of its own, not a view in `RootView`,
/// so it also covers sheets and dialogs. It is never the key window: the keyboard and focus stay as
/// they are.
@MainActor
enum PrivacyCover {
    private static var window: UIWindow?

    static func set(visible: Bool) {
        if visible {
            guard window == nil,
                let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
            else { return }
            let cover = UIWindow(windowScene: scene)
            cover.windowLevel = .alert + 1
            cover.rootViewController = UIHostingController(rootView: PrivacyCoverView())
            cover.isHidden = false
            window = cover
        } else {
            window?.isHidden = true
            window = nil
        }
    }
}

private struct PrivacyCoverView: View {
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: Theme.space3) {
                Illustration(.locked, size: 140)
                Wordmark(size: 30)
            }
        }
        .accessibilityIdentifier("privacy.cover")
    }
}
#endif
