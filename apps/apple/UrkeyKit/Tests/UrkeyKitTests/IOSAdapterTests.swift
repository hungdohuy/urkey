import Foundation
import Testing
@testable import UrkeyKit
#if os(iOS)
import UIKit
import UniformTypeIdentifiers
#endif

// iOS adapters (ios-app.md §3, §7.2): background idle time, forwarded lock events, the platform
// string, Profile.revoked and the AutoFill models. Fakes and ManualClock; no real time passes.

@MainActor
private final class Locks {
    private(set) var reasons: [LockReason] = []
    func record(_ reason: LockReason) { reasons.append(reason) }
}

@MainActor
private func makeAutoLock(
    _ idle: BackgroundIdleSource, events: ForwardedLockEvents = ForwardedLockEvents(), clock: ManualClock,
    threshold: Duration, locks: Locks
) -> AutoLock {
    AutoLock(idle: idle, events: events, clock: clock, threshold: threshold) { locks.record($0) }
}

// MARK: BackgroundIdleSource

@Test @MainActor func theBackgroundIdleSourceCountsOnlyTimeSpentAway() {
    let clock = ManualClock()
    let idle = BackgroundIdleSource(clock: clock)
    #expect(idle.secondsSinceLastInput() < 0)   // in the foreground: never idle

    clock.advance(by: .seconds(100))
    #expect(idle.secondsSinceLastInput() < 0)   // foreground time does not count

    idle.markBackground()
    #expect(idle.secondsSinceLastInput() == 0)
    clock.advance(by: .seconds(90))
    #expect(idle.secondsSinceLastInput() == 90)
    idle.markBackground()   // a repeated mark does not restart the count
    clock.advance(by: .seconds(30))
    #expect(idle.secondsSinceLastInput() == 120)

    idle.markForeground()
    #expect(idle.secondsSinceLastInput() == 120)   // the time away, reported once
    #expect(idle.secondsSinceLastInput() < 0)      // then the user is present again
    clock.advance(by: .seconds(500))
    #expect(idle.secondsSinceLastInput() < 0)
}

@Test func theBackgroundIdleSourceExplainsItselfAsTheBackground() {
    #expect(BackgroundIdleSource().lockReason(minutes: 5) == .background(minutes: 5))
    #expect(NoIdleSource().lockReason(minutes: 5) == .idle(minutes: 5))
}

// MARK: AutoLock.checkNow

@Test @MainActor func returningAfterTheThresholdLocksAtOnce() async {
    let clock = ManualClock(), idle = BackgroundIdleSource(clock: clock), locks = Locks()
    let autoLock = makeAutoLock(idle, clock: clock, threshold: .seconds(5 * 60), locks: locks)
    autoLock.start()
    await untilSleeping(on: clock)

    idle.markBackground()
    autoLock.checkNow()
    #expect(locks.reasons.isEmpty)
    clock.advance(by: .seconds(5 * 60))   // the app was suspended: no poll ran
    idle.markForeground()
    autoLock.checkNow()
    #expect(locks.reasons == [.background(minutes: 5)])   // no poll interval in between
    #expect(autoLock.isRunning == false)
}

@Test @MainActor func returningBeforeTheThresholdDoesNotLock() async {
    let clock = ManualClock(), idle = BackgroundIdleSource(clock: clock), locks = Locks()
    let autoLock = makeAutoLock(idle, clock: clock, threshold: .seconds(5 * 60), locks: locks)
    autoLock.start()
    await untilSleeping(on: clock)

    idle.markBackground()
    clock.advance(by: .seconds(5 * 60 - 1))
    idle.markForeground()
    autoLock.checkNow()
    #expect(locks.reasons.isEmpty && autoLock.isRunning)
    clock.advance(by: .seconds(15))   // the poll keeps seeing a present user
    await untilSleeping(on: clock)
    #expect(locks.reasons.isEmpty)
}

@Test @MainActor func aPollInTheBackgroundLocksWithTheBackgroundReason() async throws {
    let clock = ManualClock(), idle = BackgroundIdleSource(clock: clock), locks = Locks()
    let autoLock = makeAutoLock(idle, clock: clock, threshold: .seconds(60), locks: locks)
    autoLock.start()
    let poll = try #require(autoLock.idleTask)
    await untilSleeping(on: clock)
    idle.markBackground()
    clock.advance(by: .seconds(60))
    await poll.value
    #expect(locks.reasons == [.background(minutes: 1)])
}

@Test @MainActor func immediatelyLocksWhenTheAppLeavesButNeverWhileItIsInUse() async {
    let clock = ManualClock(), idle = BackgroundIdleSource(clock: clock), locks = Locks()
    let autoLock = makeAutoLock(idle, clock: clock, threshold: .zero, locks: locks)
    autoLock.start()
    await untilSleeping(on: clock)

    autoLock.checkNow()
    clock.advance(by: .seconds(45))   // three polls while the app is in the foreground
    await untilSleeping(on: clock)
    #expect(locks.reasons.isEmpty)

    idle.markBackground()
    autoLock.checkNow()
    #expect(locks.reasons == [.background(minutes: 0)])
}

@Test @MainActor func checkNowDoesNothingWhenNotWatching() {
    let clock = ManualClock(), idle = BackgroundIdleSource(clock: clock), locks = Locks()
    let autoLock = makeAutoLock(idle, clock: clock, threshold: .zero, locks: locks)
    idle.markBackground()
    autoLock.checkNow()   // never started (the vault is locked)
    #expect(locks.reasons.isEmpty)
}

// MARK: ForwardedLockEvents

@Test @MainActor func aForwardedDeviceLockLocksTheVault() async {
    let clock = ManualClock(), idle = BackgroundIdleSource(clock: clock), events = ForwardedLockEvents(), locks = Locks()
    let autoLock = makeAutoLock(idle, events: events, clock: clock, threshold: .seconds(300), locks: locks)
    events.send(.sleep)   // nobody watches yet: dropped (it would lock with its own reason)
    autoLock.start()
    events.send(.screenLocked)
    await eventually("the event did not lock") { !locks.reasons.isEmpty }
    #expect(locks.reasons == [.screenLocked])

    autoLock.start()   // unlocked again: a new subscription works
    events.send(.screenLocked)
    await eventually("the event did not lock again") { locks.reasons.count > 1 }
    #expect(locks.reasons == [.screenLocked, .screenLocked])
}

@Test func forwardedEventsReachEveryWatcher() async {
    let events = ForwardedLockEvents()
    var a = events.events.makeAsyncIterator(), b = events.events.makeAsyncIterator()
    events.send(.sleep)
    #expect(await a.next() == .sleep)
    #expect(await b.next() == .sleep)
}

// MARK: platform and Profile.revoked

@Test func theIOSPlatformReachesTheRequestHeaderAndTheDeviceRecord() async throws {
    let server = FakeAccountServer()
    let device = Device(server: server, platform: "ios-app")
    _ = try await create(device)
    let requests = device.transport.requests
    #expect(!requests.isEmpty)
    for request in requests { #expect(request.value(forHTTPHeaderField: "Urkey-Client") == "ios-app/0.1.0") }
    // The account-creation payload (base64url JSON) registers the device with the same platform.
    let body = try #require(requests.compactMap { try? JSONDecoder().decode(JSONValue.self, from: $0.httpBody ?? Data()) }
        .first { $0["payload"] != nil })
    let payloadText = try #require(body["payload"]?.stringValue)
    let payload = try #require(B64URL.decode(payloadText))
    #expect(try JSONDecoder().decode(JSONValue.self, from: payload)["device"]?["platform"]?.stringValue == "ios-app")
    #expect("ios-app".range(of: "^[a-z0-9-]{1,32}$", options: .regularExpression) != nil)
}

@Test func theMacPlatformStaysTheDefault() async throws {
    let server = FakeAccountServer()
    let device = Device(server: server)
    _ = try await create(device)
    #expect(device.transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "Urkey-Client") == "macos-app/0.1.0" })
}

private let oldProfileJSON = """
{"version":1,"account_id":"ACCT","email":"a@example.test","device_id":"DEV","device_name":"My iPhone",\
"api_origin":"http://localhost:8787","kit_confirmed":true,"needs_secret_key":false}
"""

@Test func aProfileWithoutTheRevokedFlagIsNotRevoked() throws {
    let profile = try JSONDecoder().decode(Profile.self, from: Data(oldProfileJSON.utf8))
    #expect(profile.revoked == false && profile.version == 1)
    #expect(Profile(accountId: "A", email: "e", deviceId: "D", deviceName: "n", apiOrigin: "o").revoked == false)
}

@Test func theRevokedFlagRoundTripsAndTheVersionStaysOne() throws {
    var profile = try JSONDecoder().decode(Profile.self, from: Data(oldProfileJSON.utf8))
    profile.revoked = true
    let data = try JSONEncoder().encode(profile)
    let back = try JSONDecoder().decode(Profile.self, from: data)
    #expect(back == profile && back.revoked && back.version == Profile.currentVersion)
    #expect(String(decoding: data, as: UTF8.self).contains(#""revoked":true"#))
}

// MARK: AutoFill models (N4.4 wrappers)

@Test func autofillCandidatesDecodeTheCoreShape() throws {
    let json = """
    [{"id":"I1","title":"Example","username":"alice","rank":"exact","host":"example.com"},
     {"id":"I2","title":"Shop","username":"","rank":"same_site","host":"shop.example.com"}]
    """
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let hits = try decoder.decode([AutofillCandidate].self, from: Data(json.utf8))
    #expect(hits[0] == AutofillCandidate(id: "I1", title: "Example", username: "alice", rank: .exact, host: "example.com"))
    #expect(hits[1].rank == .sameSite && hits[1].username.isEmpty)
}

@Test func credentialIdentitiesDecodeTheCoreShape() throws {
    let json = #"[{"id":"I1","hosts":["example.com","www.example.com"],"username":"alice"}]"#
    let ids = try JSONDecoder().decode([CredentialIdentity].self, from: Data(json.utf8))
    #expect(ids == [CredentialIdentity(id: "I1", hosts: ["example.com", "www.example.com"], username: "alice")])
}

// MARK: UIPasteboardAdapter (simulator only)

#if os(iOS)
@Test @MainActor func theIOSPasteboardIsLocalOnlyAndExpiresAfterThirtySeconds() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let options = UIPasteboardAdapter.options(now: now)
    #expect(options[.localOnly] as? Bool == true)
    #expect(options[.expirationDate] as? Date == now.addingTimeInterval(30))
    #expect(UIPasteboardAdapter.lifetime == 30)
}

@Test @MainActor func theIOSPasteboardWritesTextReturnsTheChangeCountAndClears() throws {
    let board = try #require(UIPasteboard(name: UIPasteboard.Name("dev.urkey.tests.\(UUID().uuidString)"), create: true))
    defer { UIPasteboard.remove(withName: board.name) }
    let adapter = UIPasteboardAdapter(pasteboard: board)

    let count = adapter.writeConcealed("test-only-secret")
    #expect(count == adapter.changeCount)
    #expect(board.string == "test-only-secret")
    #expect(board.items.count == 1)

    adapter.clear()
    #expect(adapter.changeCount != count)
    #expect(board.string == nil)
}
#endif
