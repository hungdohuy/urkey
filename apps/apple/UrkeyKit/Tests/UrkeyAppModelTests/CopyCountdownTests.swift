import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

/// Records what the model tells the presenter; it never receives a value or a title.
@MainActor
private final class FakeCountdown: CopyCountdownPresenting {
    enum Event: Equatable { case start(CopiedKind, Duration), end }
    private(set) var events: [Event] = []
    func start(kind: CopiedKind, clearsIn: Duration) { events.append(.start(kind, clearsIn)) }
    func end() { events.append(.end) }
}

@MainActor
private func unlockedWithCountdown() async -> (Harness, FakeCountdown) {
    let h = await Harness.unlocked()
    let countdown = FakeCountdown()
    h.app.copyCountdown = countdown
    h.data.items = [summary("1", "Bank")]
    h.data.setSecret("1", .password, "test-only-secret-9876")
    await h.app.vault?.reload()
    await h.app.vault?.select("1")
    return (h, countdown)
}

@Test @MainActor func copyingStartsTheCountdownWithTheThirtySecondReceipt() async {
    let (h, countdown) = await unlockedWithCountdown()
    let receipt = await h.app.vault?.detail?.copy(.password)
    #expect(receipt == CopyReceipt(clearsIn: .seconds(30)))
    #expect(countdown.events == [.start(.password, .seconds(30))])

    await h.app.vault?.detail?.refreshTotp()
    h.app.vault?.detail?.copyTotp()
    #expect(countdown.events.last == .start(.oneTimeCode, .seconds(30)))

    h.app.copyToClipboard("generated", kind: .password)
    #expect(countdown.events.last == .start(.password, .seconds(30)))
}

@Test @MainActor func aSecondCopyReplacesTheRunningCountdownWithoutEndingIt() async {
    let (h, countdown) = await unlockedWithCountdown()
    await h.app.vault?.detail?.copy(.password)
    await untilTimer(on: h.clock, endsWithin: .seconds(30))
    await h.app.vault?.detail?.refreshTotp()
    h.app.vault?.detail?.copyTotp()
    await settle()
    #expect(countdown.events == [.start(.password, .seconds(30)), .start(.oneTimeCode, .seconds(30))])
}

@Test @MainActor func theCountdownEndsWhenTheClipboardClears() async {
    let (h, countdown) = await unlockedWithCountdown()
    await h.app.vault?.detail?.copy(.password)
    await advance(h.clock, by: .seconds(30))
    await eventually("the countdown did not end") { countdown.events.last == .end }
    #expect(countdown.events == [.start(.password, .seconds(30)), .end])
    #expect(h.board.contents == nil)
}

@Test @MainActor func theCountdownEndsWhenAnotherAppReplacedTheClipboardAndTheTimerRunsOut() async {
    let (h, countdown) = await unlockedWithCountdown()
    await h.app.vault?.detail?.copy(.password)
    h.board.foreignCopy("not ours")
    await advance(h.clock, by: .seconds(30))
    await eventually("the countdown did not end") { countdown.events.last == .end }
    #expect(countdown.events.last == .end)
    #expect(h.board.contents == "not ours")
}

@Test @MainActor func clearNowClearsOnlyOurCopyAndEndsTheCountdown() async {
    let (h, countdown) = await unlockedWithCountdown()
    await h.app.vault?.detail?.copy(.password)
    await untilTimer(on: h.clock, endsWithin: .seconds(30))
    h.app.clearCopiedNow()
    #expect(h.board.contents == nil)
    #expect(countdown.events.last == .end)

    await h.app.vault?.detail?.copy(.password)
    await untilTimer(on: h.clock, endsWithin: .seconds(30))
    h.board.foreignCopy("not ours")
    h.app.clearCopiedNow()
    #expect(h.board.contents == "not ours", "the existing only-if-unchanged rule holds")
    #expect(countdown.events.last == .end)
}

@Test @MainActor func lockingEndsTheCountdown() async {
    let (h, countdown) = await unlockedWithCountdown()
    await h.app.vault?.detail?.copy(.password)
    await untilTimer(on: h.clock, endsWithin: .seconds(30))
    h.app.lock()
    #expect(countdown.events.last == .end)
    #expect(h.board.contents == nil)
}

@Test @MainActor func signingOutEndsTheCountdown() async throws {
    let (h, countdown) = await unlockedWithCountdown()
    await h.app.vault?.detail?.copy(.password)
    await untilTimer(on: h.clock, endsWithin: .seconds(30))
    try await h.app.signOut()
    #expect(countdown.events.last == .end)
}
