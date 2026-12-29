import Testing
@testable import UrkeyKit

/// Waits until `condition` holds, and records a failure if it never does. The limit is generous because the
/// tests share a busy simulator (Argon2 runs next to them); a test that passes never waits for it.
@MainActor
func eventually(
    _ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ condition: @MainActor () -> Bool
) async {
    let limit = ContinuousClock.now.advanced(by: .seconds(10))
    while !condition() {
        guard ContinuousClock.now < limit else {
            Issue.record(what, sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(2))
    }
}

/// Waits until one task sleeps on `clock`: a timer has started, or a poll has looked and gone back to sleep
/// (`advance(by:)` removes the sleepers it wakes, so the count drops first).
@MainActor
func untilSleeping(on clock: ManualClock, sourceLocation: SourceLocation = #_sourceLocation) async {
    await eventually("nothing sleeps on the clock", sourceLocation: sourceLocation) { clock.sleeperCount == 1 }
}
