import Foundation

/// Platforms without these sources (iOS for now) lock on their own terms: never idle, no events.
public struct NoIdleSource: IdleSource {
    public init() {}
    public func secondsSinceLastInput() -> TimeInterval { 0 }
}

public struct NoLockEvents: LockEventSource {
    public init() {}
    public var events: AsyncStream<LockEvent> { AsyncStream { $0.finish() } }
}

#if os(macOS)
import AppKit
import CoreGraphics

/// System-wide input idle time: any keyboard or mouse event, in any app.
public struct SystemIdleSource: IdleSource {
    public init() {}

    public func secondsSinceLastInput() -> TimeInterval {
        // kCGAnyInputEventType is ~0 (all bits set).
        guard let anyInput = CGEventType(rawValue: UInt32.max) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }
}

/// Sleep, screen lock and fast user switching, from the workspace and the distributed
/// notification centers.
public struct WorkspaceLockEvents: LockEventSource {
    public init() {}

    public var events: AsyncStream<LockEvent> {
        AsyncStream { continuation in
            let workspace = NSWorkspace.shared.notificationCenter
            let distributed = DistributedNotificationCenter.default()
            let watched: [(NotificationCenter, Notification.Name, LockEvent)] = [
                (workspace, NSWorkspace.willSleepNotification, .sleep),
                (workspace, NSWorkspace.screensDidSleepNotification, .screenLocked),
                (workspace, NSWorkspace.sessionDidResignActiveNotification, .userSwitch),
                (distributed, Notification.Name("com.apple.screenIsLocked"), .screenLocked),
            ]
            let tokens = Tokens(
                watched.map { center, name, event in
                    (center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                        continuation.yield(event)
                    })
                })
            continuation.onTermination = { _ in tokens.removeAll() }
        }
    }

    /// Holds the observer tokens so they can be removed when the stream ends.
    private final class Tokens: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [(NotificationCenter, any NSObjectProtocol)]

        init(_ entries: [(NotificationCenter, any NSObjectProtocol)]) { self.entries = entries }

        func removeAll() {
            let taken = lock.withLock { () -> [(NotificationCenter, any NSObjectProtocol)] in
                defer { entries = [] }
                return entries
            }
            for (center, token) in taken { center.removeObserver(token) }
        }
    }
}
#endif
