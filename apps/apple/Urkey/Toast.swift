import Observation
import SwiftUI

/// A short message that confirms an action ("Password copied · Clears in 90 s"). Never shows a
/// value, only what happened. Every action has visible feedback (design-principles §3.5).
@MainActor
@Observable
final class ToastCenter {
    private(set) var message: String?
    private var hideTask: Task<Void, Never>?

    func show(_ text: String, for duration: Duration = .seconds(3)) {
        message = text
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            if !Task.isCancelled { self?.message = nil }
        }
    }
}

struct ToastOverlay: View {
    let center: ToastCenter

    var body: some View {
        if let message = center.message {
            Text(message)
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.accentText)
                .padding(.horizontal, Theme.space4)
                .padding(.vertical, Theme.space2)
                .background(Theme.text1, in: Capsule())
                .padding(Theme.space6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityIdentifier("toast")
                .accessibilityLabel(message)
        }
    }
}
