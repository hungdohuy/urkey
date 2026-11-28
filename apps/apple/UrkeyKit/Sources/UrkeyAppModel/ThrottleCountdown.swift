import Foundation
import Observation
import UrkeyKit

/// The live "Too many attempts. Try again in 2:30." state of a screen with a master-password field
/// (ADR 0025). The session owns the truth (`status`); this counts the seconds down on the injected
/// clock and asks the session again when it reaches zero, so a clock that ran differently cannot
/// leave the field enabled early or disabled for good.
@MainActor
@Observable
public final class ThrottleCountdown {
    /// Whole seconds left; 0 = a password may be tried.
    public private(set) var remaining = 0
    /// Bumped whenever VoiceOver should hear `announcement` (not every second).
    public private(set) var announcementID = 0
    public private(set) var announcement = ""

    private let clock: any Clock<Duration>
    private let status: @MainActor () async -> Int
    private var ticker: Task<Void, Never>?

    public init(clock: any Clock<Duration>, status: @escaping @MainActor () async -> Int) {
        self.clock = clock
        self.status = status
    }

    public var isThrottled: Bool { remaining > 0 }

    /// "Too many attempts. Try again in 2:30.", or `nil` when nothing is waiting.
    public var message: String? { isThrottled ? "Too many attempts. Try again in \(Self.format(remaining))." : nil }

    /// `2:30` for 150 seconds, `0:30` for 30.
    public static func format(_ seconds: Int) -> String {
        "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }

    /// Asks the session how long is left and (re)starts the ticking.
    public func refresh() async { start(seconds: await status()) }

    /// The session said to wait this long (a `throttled` error).
    public func start(seconds: Int) {
        ticker?.cancel()
        ticker = nil
        let previous = remaining
        remaining = max(0, seconds)
        guard remaining > 0 else {
            if previous > 0 { announce("You can try your master password again.") }
            return
        }
        announce("Too many attempts. Try again in \(Self.spoken(remaining)).")
        ticker = Task { [weak self, clock] in
            while let self, !Task.isCancelled {
                if self.remaining > 0 {
                    do { try await clock.sleep(for: .seconds(1)) } catch { return }
                    await self.tick()
                } else {
                    return
                }
            }
        }
    }

    /// The screen went away.
    public func stop() {
        ticker?.cancel()
        ticker = nil
    }

    private func tick() async {
        guard remaining > 0 else { return }
        remaining -= 1
        if remaining == 0 {
            // Confirm with the session: it may still see time left.
            let fresh = await status()
            if fresh > 0 {
                remaining = fresh
                return
            }
            announce("You can try your master password again.")
        } else if remaining % 60 == 0 || remaining == 30 || remaining == 10 {
            announce("Try again in \(Self.spoken(remaining)).")
        }
    }

    private func announce(_ text: String) {
        announcement = text
        announcementID += 1
    }

    static func spoken(_ seconds: Int) -> String {
        let minutes = seconds / 60, rest = seconds % 60
        switch (minutes, rest) {
        case (0, _): return "\(rest) seconds"
        case (_, 0): return minutes == 1 ? "1 minute" : "\(minutes) minutes"
        default: return "\(minutes) min \(rest) seconds"
        }
    }
}
