import Foundation

/// The system clipboard, as much of it as the service needs. The macOS adapter writes the
/// "concealed" marker that clipboard managers respect.
@MainActor
public protocol SystemPasteboard {
    /// Increments on every write by any app.
    var changeCount: Int { get }
    /// Replaces the contents with `value`, marked as sensitive. Returns the new `changeCount`.
    func writeConcealed(_ value: String) -> Int
    func clear()
}

/// What a copy tells the UI: that it will clear, and when. Never the value.
public struct CopyReceipt: Sendable, Equatable {
    public let clearsIn: Duration
}

/// Copies a secret to the clipboard and clears it again (R-MAC-5, R-ITEM-7).
///
/// - After `clearAfter` (`clearDelay`, 30 s) the clipboard is cleared only if nothing else has written to it
///   since: a copy from another app is left alone.
/// - The value is never kept here and the pasteboard is never read, which also avoids macOS's
///   paste-privacy prompt. Only the `changeCount` of our own write is remembered.
/// - A newer copy replaces the pending clear; `clearIfOwned()` clears at once (lock, quit).
@MainActor
public final class ClipboardService {
    /// R-ITEM-7: a copied secret is cleared after 30 s (owner decision 2026-11-28). A fixed value,
    /// not a setting; every native clipboard path reads this one constant.
    public static let clearDelay: Duration = .seconds(30)

    private let pasteboard: any SystemPasteboard
    private let clock: any Clock<Duration>
    private let clearAfter: Duration
    private var ownedChangeCount: Int?
    private(set) var pending: Task<Void, Never>?   // readable by the tests, which wait for it to end
    /// Called when the pending clear is over: the timer ran out (cleared, or left alone because another
    /// app copied since) or `clearIfOwned()` ran. Not called for a copy that a newer copy replaced.
    public var onFinished: (@MainActor () -> Void)?

    public init(pasteboard: any SystemPasteboard, clock: any Clock<Duration>, clearAfter: Duration = ClipboardService.clearDelay) {
        self.pasteboard = pasteboard
        self.clock = clock
        self.clearAfter = clearAfter
    }

    @discardableResult
    public func copy(_ value: String) -> CopyReceipt {
        pending?.cancel()
        let count = pasteboard.writeConcealed(value)
        ownedChangeCount = count
        pending = Task { [weak self, clock, clearAfter] in
            do { try await clock.sleep(for: clearAfter) } catch { return }
            self?.clearIfOwned(expected: count)
        }
        return CopyReceipt(clearsIn: clearAfter)
    }

    /// Clears the clipboard if it still holds what this service put there.
    public func clearIfOwned() { clearIfOwned(expected: ownedChangeCount) }

    private func clearIfOwned(expected: Int?) {
        defer {
            if expected == ownedChangeCount {
                ownedChangeCount = nil
                pending?.cancel()
                pending = nil
                onFinished?()
            }
        }
        guard let expected, expected == ownedChangeCount, pasteboard.changeCount == expected else { return }
        pasteboard.clear()
    }
}
