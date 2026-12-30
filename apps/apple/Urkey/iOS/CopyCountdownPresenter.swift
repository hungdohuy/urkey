#if os(iOS)
import ActivityKit
import UIKit
import UrkeyAppModel

/// Shows the copy countdown as a Live Activity (docs/ux/live-activity.md). It is told only the kind
/// of copy and the delay; it never sees a value, a title or a site name. Every failure is silent:
/// the lit field is the baseline feedback.
@MainActor
final class IOSCopyCountdown: CopyCountdownPresenting {
    private var activity: Activity<CopyCountdownAttributes>?
    private var endDate: Date?
    private var background = UIBackgroundTaskIdentifier.invalid

    /// Wires the presenter and the "Clear now" intent to `app`, and ends any activity a previous run
    /// left behind (an activity never outlives its clipboard copy).
    @discardableResult
    static func install(on app: AppModel) -> AppModel {
        let presenter = IOSCopyCountdown()
        app.copyCountdown = presenter
        CopyCountdownBridge.clearNow = { [weak app] in app?.clearCopiedNow() }
        shared = presenter
        presenter.endAllActivities()
        return app
    }

    /// For the scene: `endIfExpired()` when the app returns to the foreground.
    static var shared: IOSCopyCountdown?

    func start(kind: CopiedKind, clearsIn: Duration) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let seconds = Double(clearsIn.components.seconds)
        let now = Date()
        let end = now.addingTimeInterval(seconds)
        let state = CopyCountdownAttributes.ContentState(kind: Self.kind(kind), startDate: now, endDate: end)
        let content = ActivityContent(state: state, staleDate: end)
        endDate = end
        beginBackgroundTime()
        if let current = activity, current.activityState == .active {
            nonisolated(unsafe) let running = current
            Task { await running.update(content) }   // a new copy replaces the running one
            return
        }
        activity = try? Activity.request(attributes: CopyCountdownAttributes(), content: content, pushType: nil)
    }

    func end() {
        let finished = activity
        activity = nil
        endDate = nil
        endBackgroundTime()
        guard let finished else { return }
        nonisolated(unsafe) let ending = finished
        Task { await ending.end(nil, dismissalPolicy: .immediate) }
    }

    /// The timer cannot run while the app is suspended; on return the stale activity goes.
    func endIfExpired() {
        if let endDate, endDate <= Date() { end() }
    }

    private func endAllActivities() {
        for stale in Activity<CopyCountdownAttributes>.activities {
            nonisolated(unsafe) let ending = stale
            Task { await ending.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// A few seconds of background time so the clear and the end still happen when the user leaves
    /// the app right after copying. The pasteboard expiry (UIPasteboardAdapter) does not depend on it.
    private func beginBackgroundTime() {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "copy-countdown") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTime() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    private static func kind(_ kind: CopiedKind) -> CopyCountdownKind {
        switch kind {
        case .password: .password
        case .oneTimeCode: .oneTimeCode
        case .other: .other
        }
    }
}
#endif
