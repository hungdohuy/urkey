import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// Quick fill (ios-app.md §6.7, Q-N4-1): the app writes site, username and item id only while the
// user has it on, and empties the system store on every exit. Fakes only.

final class FakeIdentityStore: CredentialIdentityStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _state = IdentityStoreState.enabled
    private var _current: [PlannedIdentity] = []
    private var _calls: [String] = []
    private var _failing = false
    /// When set, `replaceAll` waits for this to be released (to force a race).
    private var gate: AsyncStream<Void>?
    private var reached: AsyncStream<Void>.Continuation?

    var stateValue: IdentityStoreState { get { lock.withLock { _state } } set { lock.withLock { _state = newValue } } }
    var failing: Bool { get { lock.withLock { _failing } } set { lock.withLock { _failing = newValue } } }
    var current: [PlannedIdentity] { lock.withLock { _current } }
    var calls: [String] { lock.withLock { _calls } }

    func state() async -> IdentityStoreState { stateValue }
    func replaceAll(_ identities: [PlannedIdentity]) async throws {
        let wait = lock.withLock { () -> AsyncStream<Void>? in _calls.append("replace"); return gate }
        _ = lock.withLock { reached?.yield() }
        if let wait { for await _ in wait { break } }
        if failing { throw UrkeyError.invalid("store") }
        lock.withLock { _current = identities }
    }
    func removeAll() async throws {
        lock.withLock { _calls.append("remove") }
        if failing { throw UrkeyError.invalid("store") }
        lock.withLock { _current = [] }
    }

    /// Blocks the next `replaceAll`; returns a stream that yields when it is reached and a release.
    func blockWrites() -> (reached: AsyncStream<Void>, release: () -> Void) {
        let (gateStream, gateCont) = AsyncStream<Void>.makeStream()
        let (reachedStream, reachedCont) = AsyncStream<Void>.makeStream()
        lock.withLock { gate = gateStream; reached = reachedCont }
        return (reachedStream, { self.lock.withLock { self.gate = nil }; gateCont.yield() })
    }
}

private func login(_ id: String, _ host: String, _ user: String) -> CredentialIdentity {
    CredentialIdentity(id: id, hosts: [host], username: user)
}

@MainActor
@Suite struct QuickFillTests {
    private func setup(on: Bool, items: [CredentialIdentity] = [login("a", "example.com", "alice")]) async -> (Harness, FakeIdentityStore) {
        let store = FakeIdentityStore()
        let h = Harness(saved: true, identityStore: store)
        h.settings.autoFillQuickFill = on
        h.data.identities = items
        await h.app.launch()
        h.session.setUnlocked(false)
        let lock = LockModel(app: h.app)
        lock.password = "test-only password"
        await lock.unlock()
        await h.app.quickFill?.waitForIdle()
        return (h, store)
    }

    @Test func offByDefault() {
        #expect(InMemorySettings().autoFillQuickFill == false)
    }

    @Test func unlockDoesNothingWhileOff() async {
        let (h, store) = await setup(on: false)
        #expect(store.current.isEmpty)
        #expect(!store.calls.contains("replace"))
        #expect(h.app.phase == .unlocked)
    }

    @Test func turningOnRegistersSiteUsernameAndItemId() async throws {
        let (h, store) = await setup(on: false)
        let model = try #require(AutoFillSettingsModel(app: h.app))
        await model.setQuickFill(true)
        #expect(h.settings.autoFillQuickFill)
        #expect(store.current == [PlannedIdentity(host: "example.com", username: "alice", recordIdentifier: "a")])
        #expect(model.quickFillOn)
    }

    @Test func unlockRegistersWhileOnAndSyncRefreshes() async {
        let (h, store) = await setup(on: true)
        #expect(store.current.count == 1)
        h.data.identities.append(login("b", "other.org", "bob"))
        await h.app.syncNow()
        await h.app.quickFill?.waitForIdle()
        #expect(store.current.map(\.recordIdentifier) == ["a", "b"])
    }

    @Test func unchangedListIsNotRewritten() async {
        let (h, store) = await setup(on: true)
        await h.app.quickFill?.refresh()
        #expect(store.calls.filter { $0 == "replace" }.count == 1)
    }

    @Test func turningOffRemovesAll() async throws {
        let (h, store) = await setup(on: true)
        let model = try #require(AutoFillSettingsModel(app: h.app))
        await model.setQuickFill(false)
        #expect(store.current.isEmpty)
        #expect(!h.settings.autoFillQuickFill)
    }

    @Test func signOutRemovesAll() async throws {
        let (h, store) = await setup(on: true)
        try await h.app.signOut()
        await h.app.quickFill?.waitForIdle()
        #expect(store.current.isEmpty)
    }

    @Test func removeAccountRemovesAllEvenWhenOff() async throws {
        let (h, store) = await setup(on: false)
        try await h.app.removeLocalAccount()
        await h.app.quickFill?.waitForIdle()
        #expect(store.calls.contains("remove"))
    }

    @Test func revocationRemovesAll() async {
        let (h, store) = await setup(on: true)
        await h.app.deviceWasRevoked()
        await h.app.quickFill?.waitForIdle()
        #expect(store.current.isEmpty)
    }

    @Test func recoveryStartRemovesAll() async {
        let store = FakeIdentityStore()
        let h = Harness(identityStore: store)
        h.settings.autoFillQuickFill = true
        await h.app.launch()
        let onboarding = OnboardingModel(app: h.app)
        await onboarding.beginRecovery()
        await h.app.quickFill?.waitForIdle()
        #expect(store.calls.contains("remove"))
    }

    @Test func removalWinsOverAWriteInFlight() async {
        let (h, store) = await setup(on: true)
        h.data.identities = [login("z", "late.example", "zed")]
        let blocked = store.blockWrites()
        let refresh = Task { await h.app.quickFill?.refresh() }
        var it = blocked.reached.makeAsyncIterator()
        _ = await it.next()           // the write is in flight
        h.app.quickFill?.removeAll()  // sign-out arrives now
        blocked.release()
        await refresh.value
        await h.app.quickFill?.waitForIdle()
        #expect(store.current.isEmpty)
        #expect(store.calls.last == "remove")
    }

    @Test func offThenOnRaceEndsWithTheCurrentSetting() async {
        let (h, store) = await setup(on: true)
        await h.app.quickFill?.setOn(false)
        await h.app.quickFill?.setOn(true)
        #expect(store.current.count == 1)
        h.app.quickFill?.removeAll()
        await h.app.quickFill?.waitForIdle()
        #expect(store.current.isEmpty)
    }

    @Test func disabledSystemStateRemovesAllAndShowsStatus() async throws {
        let (h, store) = await setup(on: true)
        store.stateValue = .disabled
        let model = try #require(AutoFillSettingsModel(app: h.app))
        await model.refresh()
        await h.app.quickFill?.waitForIdle()
        #expect(store.current.isEmpty)
        #expect(model.needsSystemSetup)
        #expect(model.statusText == "UrKey is not turned on as a password provider.")
        store.stateValue = .enabled
        await model.refresh()
        #expect(model.statusText == "UrKey is turned on as a password provider.")
    }

    @Test func storeFailureDoesNotBreakUnlockAndRetries() async throws {
        let store = FakeIdentityStore()
        store.failing = true
        let h = Harness(saved: true, identityStore: store)
        h.settings.autoFillQuickFill = true
        h.data.identities = [login("a", "example.com", "alice")]
        await h.app.launch()
        h.session.setUnlocked(false)
        let lock = LockModel(app: h.app)
        lock.password = "test-only password"
        await lock.unlock()
        await h.app.quickFill?.waitForIdle()
        #expect(h.app.phase == .unlocked)
        let model = try #require(AutoFillSettingsModel(app: h.app))
        #expect(model.failureNote != nil)
        store.failing = false
        await h.app.syncNow()
        await h.app.quickFill?.waitForIdle()
        #expect(store.current.count == 1)
        #expect(model.failureNote == nil)
    }

    @Test func failedRemovalIsRetried() async {
        let (h, store) = await setup(on: true)
        store.failing = true
        h.app.quickFill?.removeAll()
        await h.app.quickFill?.waitForIdle()
        #expect(!store.current.isEmpty)   // the removal failed, so the old list is still there
        store.failing = false
        await h.app.quickFill?.refresh()
        // Still on: the pending removal is retried first, then the list is written again.
        #expect(Array(store.calls.suffix(2)) == ["remove", "replace"])
        #expect(store.current.count == 1)
    }

    @Test func noModelWithoutAStore() {
        let h = Harness()
        #expect(AutoFillSettingsModel(app: h.app) == nil)
    }
}
