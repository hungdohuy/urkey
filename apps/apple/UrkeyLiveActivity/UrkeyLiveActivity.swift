import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The copy countdown (docs/ux/live-activity.md): Dynamic Island and lock screen. This extension
/// links no vault code and knows no secret: it draws a kind, a countdown and a button.
@main
struct UrkeyLiveActivityBundle: WidgetBundle {
    var body: some Widget { CopyCountdownLiveActivity() }
}

/// The brand accent (`ThemeHex.accent`: azure in light mode, cyan in dark mode).
private extension Color {
    static let urkeyAccent = Color(uiColor: UIColor { traits in
        let hex: UInt32 = traits.userInterfaceStyle == .dark ? 0x2CC5FF : 0x1756E6
        return UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    })
}

struct CopyCountdownLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CopyCountdownAttributes.self) { context in
            LockScreenCopyView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color(.secondarySystemBackground))
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "doc.on.doc.fill").foregroundStyle(Color.urkeyAccent).font(.title3)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CountdownRing(state: state, isStale: context.isStale).frame(width: 30, height: 30)
                }
                DynamicIslandExpandedRegion(.center) {
                    CopyCaption(state: state, isStale: context.isStale)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !context.isStale { ClearNowButton() }
                }
            } compactLeading: {
                Image(systemName: "doc.on.doc.fill").foregroundStyle(Color.urkeyAccent)
            } compactTrailing: {
                if context.isStale {
                    Image(systemName: "checkmark").foregroundStyle(Color.urkeyAccent)
                } else {
                    Text(timerInterval: state.interval, pauseTime: nil, countsDown: true, showsHours: false)
                        .monospacedDigit().frame(width: 38).foregroundStyle(Color.urkeyAccent)
                }
            } minimal: {
                CountdownRing(state: state, isStale: context.isStale)
            }
            .keylineTint(Color.urkeyAccent)
        }
    }
}

/// "Password copied" and, underneath, the self-counting "Clears in 0:29".
private struct CopyCaption: View {
    let state: CopyCountdownAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(isStale ? "Clipboard cleared" : state.kind.headline).font(.headline)
            if !isStale {
                (Text("Clears in ") + Text(timerInterval: state.interval, pauseTime: nil, countsDown: true, showsHours: false))
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
    }
}

/// A thin ring that drains by itself.
private struct CountdownRing: View {
    let state: CopyCountdownAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if isStale {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.urkeyAccent)
        } else {
            ProgressView(timerInterval: state.interval, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.circular)
                .tint(Color.urkeyAccent)
        }
    }
}

private struct ClearNowButton: View {
    var body: some View {
        Button(intent: ClearCopiedIntent()) {
            Label("Clear now", systemImage: "xmark.circle").frame(maxWidth: .infinity)
        }
        .tint(Color.urkeyAccent)
    }
}

/// The lock-screen banner: the same content as the expanded island.
private struct LockScreenCopyView: View {
    let state: CopyCountdownAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "doc.on.doc.fill").foregroundStyle(Color.urkeyAccent).font(.title2)
                CopyCaption(state: state, isStale: isStale).frame(maxWidth: .infinity, alignment: .leading)
                CountdownRing(state: state, isStale: isStale).frame(width: 34, height: 34)
            }
            if !isStale { ClearNowButton() }
        }
        .padding(16)
    }
}
