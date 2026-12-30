import Foundation

/// What was copied, in words that are safe to show on a lock screen: the kind only, never a value,
/// a title or a site name (docs/ux/live-activity.md §3).
public enum CopiedKind: Sendable, Equatable {
    case password
    case oneTimeCode
    case other
}

/// Shows "copied, clears in N s" outside the app (the iOS Live Activity). The model tells it when a
/// secret was copied and when the clipboard is done; what it draws is the app's business. It must
/// never be given a value, a title or a site name, and a failure to show anything is silent: the
/// field that was copied stays the baseline feedback.
@MainActor
public protocol CopyCountdownPresenting: AnyObject {
    /// A secret of `kind` was copied; it clears after `clearsIn`. A second call replaces the first.
    func start(kind: CopiedKind, clearsIn: Duration)
    /// The clipboard was cleared or replaced, the vault locked, or the user signed out.
    func end()
}

/// The default where there is nothing to show (macOS, tests).
@MainActor
public final class NoCopyCountdown: CopyCountdownPresenting {
    public init() {}
    public func start(kind: CopiedKind, clearsIn: Duration) {}
    public func end() {}
}
