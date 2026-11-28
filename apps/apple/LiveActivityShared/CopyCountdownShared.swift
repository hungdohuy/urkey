#if os(iOS)
import ActivityKit
import AppIntents
import Foundation

// Compiled into the iOS app and into the UrkeyLiveActivity extension (docs/ux/live-activity.md).
// Nothing here can carry a secret: the kind of copy and two dates, nothing else.

/// What was copied, in words safe for a lock screen. Never a value, a title or a site name.
enum CopyCountdownKind: String, Codable, Hashable, Sendable {
    case password
    case oneTimeCode
    case other

    var headline: String {
        switch self {
        case .password: "Password copied"
        case .oneTimeCode: "One-time code copied"
        case .other: "Copied"
        }
    }
}

struct CopyCountdownAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var kind: CopyCountdownKind
        var startDate: Date
        /// When the clipboard clears. The views count down to it with `Text(timerInterval:)`, so
        /// the app sends no updates while it runs.
        var endDate: Date

        var interval: ClosedRange<Date> { startDate...max(startDate, endDate) }
    }
}

/// How the intent reaches the app's clipboard service: the app sets this once at launch. In the
/// extension process it stays `nil`; `LiveActivityIntent` runs in the app process.
@MainActor
enum CopyCountdownBridge {
    static var clearNow: (@MainActor () -> Void)?
}

/// The "Clear now" button of the Live Activity.
struct ClearCopiedIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Clear now"
    static let description = IntentDescription("Clears the clipboard if it still holds what UrKey copied.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { CopyCountdownBridge.clearNow?() }
        return .result()
    }
}
#endif
