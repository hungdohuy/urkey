import Observation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A short message that confirms an action ("Password copied · Clears in 30 s"). Never shows a
/// value, only what happened. Every action has visible feedback (design-principles §3.5). It stays
/// 3 s, or 6 s while VoiceOver runs, and is also announced (native-ui-refresh.md §6.5, Q-U9).
@MainActor
@Observable
final class ToastCenter {
    private(set) var message: String?
    private var hideTask: Task<Void, Never>?

    private static var voiceOverRunning: Bool {
        #if os(macOS)
        NSWorkspace.shared.isVoiceOverEnabled
        #else
        UIAccessibility.isVoiceOverRunning
        #endif
    }

    func show(_ text: String, for duration: Duration? = nil) {
        message = text
        AccessibilityNotification.Announcement(text).post()
        let shown = duration ?? (Self.voiceOverRunning ? .seconds(6) : .seconds(3))
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: shown)
            if !Task.isCancelled { self?.message = nil }
        }
    }
}

/// The one custom Liquid Glass element: a transient capsule that floats over content. With Reduce
/// Transparency on it is an opaque material instead (liquid-glass.md › Review checklist).
private struct ToastSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(.regularMaterial, in: .capsule)
        } else {
            content.glassEffect(.regular, in: .capsule)
        }
    }
}

struct ToastOverlay: View {
    let center: ToastCenter

    var body: some View {
        if let message = center.message {
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, Theme.space4)
                .padding(.vertical, Theme.space2)
                .modifier(ToastSurface())
                .padding(Theme.space6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(message)
                .accessibilityIdentifier("toast")
        }
    }
}

extension View {
    /// Shows the toast over this view, inside its safe area: on iOS each tab uses it, so the toast
    /// sits above the tab bar. On the Mac the root view hosts it.
    func toastHost() -> some View { modifier(ToastHost()) }
}

private struct ToastHost: ViewModifier {
    @Environment(ToastCenter.self) private var toast

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { ToastOverlay(center: toast) }
            .animation(.easeInOut(duration: 0.2), value: toast.message)
    }
}
