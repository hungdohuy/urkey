import CryptoKit
import Foundation
import Testing
import UrkeyCore
@testable import UrkeyKit

// A scripted server for the session tests. Test data only.

private let accountId = B64URL.encode(Data(repeating: 0xA1, count: 16))
private let nonce = B64URL.encode(Data(repeating: 0x5C, count: 32))

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_700_000_000)
    var date: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

private final class Script: @unchecked Sendable {
    private let lock = NSLock()
    private let clock: TestClock
    /// Seconds a new session lasts.
    var lifetime: Double = 3600
    private var tokensIssued = 0
    private var refreshStatuses: [Int] = []
    private var callStatuses: [Int] = []

    init(clock: TestClock) { self.clock = clock }

    func failRefresh(with statuses: Int...) { lock.withLock { refreshStatuses = statuses } }
    func answerCalls(with statuses: Int...) { lock.withLock { callStatuses = statuses } }
    var issued: Int { lock.withLock { tokensIssued } }

    func reply(to request: URLRequest) -> FakeTransport.Reply {
        func error(_ status: Int, _ code: String) -> FakeTransport.Reply {
            .response(status: status, body: Data(#"{"error":"\#(code)"}"#.utf8))
        }
        switch request.url?.path {
        case "/v1/auth/challenge":
            return .response(
                status: 200,
                body: Data(#"{"challenge_id":"CID","nonce":"\#(nonce)","expires_at":1}"#.utf8))
        case "/v1/auth/refresh":
            let status = lock.withLock { refreshStatuses.isEmpty ? 200 : refreshStatuses.removeFirst() }
            if status == 401 { return error(401, "unauthorized") }
            if status == 4011 { return error(401, "device_revoked") }
            if status != 200 { return error(status, "failed") }
            let (token, expires) = lock.withLock { () -> (Int, Int64) in
                tokensIssued += 1
                return (tokensIssued, Int64((clock.date.timeIntervalSince1970 + lifetime) * 1000))
            }
            return .response(
                status: 200, body: Data(#"{"session_token":"token-\#(token)","expires_at":\#(expires),"scope":"full"}"#.utf8))
        case "/v1/auth/logout":
            return .response(status: 204, body: Data())
        default:
            let status = lock.withLock { callStatuses.isEmpty ? 200 : callStatuses.removeFirst() }
            switch status {
            case 200: return .response(status: 200, body: Data(#"{"ok":true}"#.utf8))
            case 4011: return error(401, "device_revoked")
            case 401: return error(401, "unauthorized")
            case 426: return error(426, "update_required")
            case 429: return error(429, "rate_limited")
            default: return error(status, "failed")
            }
        }
    }
}

private struct Fixture {
    let clock = TestClock()
    let script: Script
    let transport: FakeTransport
    let identity: DeviceIdentity
    let manager: SessionManager

    init(seedPresent: Bool = true, transport customTransport: (any HTTPTransport)? = nil) throws {
        let store = InMemorySecretStore()
        let identity = try DeviceIdentity.create(in: store)
        if !seedPresent { try identity.delete(from: store) }
        let script = Script(clock: clock)
        let fake = FakeTransport { script.reply(to: $0) }
        self.script = script
        self.transport = fake
        self.identity = identity
        let clock = self.clock
        manager = SessionManager(
            api: APIClient(transport: customTransport ?? fake, origin: "http://localhost:8787", clientVersion: "0.1.0"),
            accountId: accountId, deviceId: identity.deviceId,
            signer: DeviceSigner(store: store, deviceId: identity.deviceId), now: { clock.date })
    }

    var paths: [String] { transport.requests.map { $0.url?.path ?? "" } }
}

private func nextEvent(_ events: AsyncStream<SessionEvent>, within timeout: Duration = .seconds(2)) async -> SessionEvent? {
    await withTaskGroup(of: SessionEvent?.self) { group in
        group.addTask {
            var iterator = events.makeAsyncIterator()
            return await iterator.next()
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

// MARK: refresh

@Test func aRefreshIsSignedWithTheDeviceKeyAndSentWithoutAToken() async throws {
    let f = try Fixture()
    let token = try await f.manager.ensureSession()
    #expect(token == "token-1")
    #expect(f.paths == ["/v1/auth/challenge", "/v1/auth/refresh"])
    #expect(f.transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })

    let challenge = f.transport.requests[0].bodyText
    #expect(challenge.contains(#""purpose":"refresh""#) && challenge.contains(accountId))

    // The signature in the request verifies against the message the core defines.
    let bodyData = try #require(f.transport.requests[1].httpBody)
    let object = try JSONSerialization.jsonObject(with: bodyData) as? [String: String]
    let body = try #require(object)
    #expect(body["account_id"] == accountId && body["device_id"] == f.identity.deviceId && body["challenge_id"] == "CID")
    let message = try refreshMessage(accountId: accountId, nonce: nonce, deviceId: f.identity.deviceId)
    let signatureText = try #require(body["sig_device"])
    let signature = try #require(B64URL.decode(signatureText))
    let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: f.identity.publicKey)
    #expect(publicKey.isValidSignature(signature, for: message))
}

@Test func aSessionIsReusedUntilSixtySecondsBeforeItExpires() async throws {
    let f = try Fixture()
    try await f.manager.ensureSession()
    try await f.manager.ensureSession()
    #expect(f.script.issued == 1)

    f.clock.advance(3600 - 61)
    try await f.manager.ensureSession()
    #expect(f.script.issued == 1)

    f.clock.advance(2)   // 59 s left
    #expect(await f.manager.hasSession == false)
    let token = try await f.manager.ensureSession()
    #expect(token == "token-2" && f.script.issued == 2)
}

@Test func callsAreSentWithTheBearerToken() async throws {
    let f = try Fixture()
    let data = try await f.manager.send("GET", "/v1/account")
    #expect(String(decoding: data, as: UTF8.self) == #"{"ok":true}"#)
    #expect(f.transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
}

@Test func concurrentCallersShareOneRefresh() async throws {
    let f = try Fixture()
    try await withThrowingTaskGroup(of: String.self) { group in
        for _ in 0..<8 { group.addTask { try await f.manager.ensureSession() } }
        for try await token in group { #expect(token == "token-1") }
    }
    #expect(f.script.issued == 1)
    #expect(f.paths.filter { $0 == "/v1/auth/refresh" }.count == 1)
}

// MARK: 401 handling

@Test func anExpiredTokenIsRefreshedAndTheCallRetriedOnce() async throws {
    let f = try Fixture()
    f.script.answerCalls(with: 401, 200)
    _ = try await f.manager.send("GET", "/v1/account")
    #expect(f.paths == [
        "/v1/auth/challenge", "/v1/auth/refresh", "/v1/account",
        "/v1/auth/challenge", "/v1/auth/refresh", "/v1/account",
    ])
    let calls = f.transport.requests.filter { $0.url?.path == "/v1/account" }
    #expect(calls.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer token-1", "Bearer token-2"])
}

@Test func aSecondUnauthorizedIsReportedNotRetriedForever() async throws {
    let f = try Fixture()
    f.script.answerCalls(with: 401, 401, 401)
    await #expect(throws: UrkeyError.server(status: 401, code: "unauthorized")) {
        try await f.manager.send("GET", "/v1/account")
    }
    #expect(f.paths.filter { $0 == "/v1/account" }.count == 2)
}

@Test func aRefreshThatIsRefusedMeansTheServerDoesNotKnowThisDevice() async throws {
    let f = try Fixture()
    f.script.failRefresh(with: 401)
    await #expect(throws: UrkeyError.unknownDevice) { try await f.manager.ensureSession() }
    #expect(await nextEvent(f.manager.events) == .unknownDevice)
    #expect(await f.manager.hasSession == false)
}

@Test func aRevokedDeviceStopsAtOnceWithoutRetrying() async throws {
    let f = try Fixture()
    f.script.answerCalls(with: 4011)
    await #expect(throws: UrkeyError.revoked) { try await f.manager.send("GET", "/v1/account") }
    #expect(await nextEvent(f.manager.events) == .revoked)
    #expect(f.paths.filter { $0 == "/v1/account" }.count == 1)
    #expect(f.script.issued == 1)   // no second refresh
}

@Test func aRefreshAnsweredWithDeviceRevokedIsRevoked() async throws {
    let f = try Fixture()
    f.script.failRefresh(with: 4011)
    await #expect(throws: UrkeyError.revoked) { try await f.manager.ensureSession() }
    #expect(await nextEvent(f.manager.events) == .revoked)
}

@Test func aMissingDeviceKeyIsTheSameAsARevokedDevice() async throws {
    let f = try Fixture(seedPresent: false)
    await #expect(throws: UrkeyError.revoked) { try await f.manager.ensureSession() }
    #expect(await nextEvent(f.manager.events) == .revoked)
    #expect(f.paths.contains("/v1/auth/refresh") == false)   // nothing was sent
}

// MARK: other server answers

@Test func updateRequiredAndRateLimitsAreReported() async throws {
    let f = try Fixture()
    f.script.answerCalls(with: 426, 429)
    await #expect(throws: UrkeyError.updateRequired) { try await f.manager.send("GET", "/v1/sync/changes") }
    #expect(await nextEvent(f.manager.events) == .updateRequired)
    await #expect(throws: UrkeyError.rateLimited) { try await f.manager.send("GET", "/v1/sync/changes") }
}

@Test func aNetworkFailureIsOfflineAndRaisesNoEvent() async throws {
    let f = try Fixture(transport: FakeTransport(handler: { _ in .failure(.notConnectedToInternet) }))
    await #expect(throws: UrkeyError.network) { try await f.manager.ensureSession() }
    #expect(await nextEvent(f.manager.events, within: .milliseconds(150)) == nil)
}

// MARK: lock and logout

@Test func lockingForgetsTheTokenWithoutCallingTheServer() async throws {
    let f = try Fixture()
    try await f.manager.ensureSession()
    let before = f.transport.requests.count
    await f.manager.drop()
    #expect(f.transport.requests.count == before)
    #expect(await f.manager.hasSession == false)
    #expect(try await f.manager.ensureSession() == "token-2")   // a new refresh, not the old token
}

/// A refresh that finishes after the vault was locked must not leave a session behind.
@Test func aRefreshFinishingAfterALockIsDiscarded() async throws {
    let gate = AsyncStream<Void>.makeStream()
    let reached = AsyncStream<Void>.makeStream()
    let script = Script(clock: TestClock())
    let transport = FakeTransport(handler: { script.reply(to: $0) })

    struct Gated: HTTPTransport {
        let inner: FakeTransport
        let reached: AsyncStream<Void>.Continuation
        let gate: AsyncStream<Void>
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let result = try await inner.send(request)
            if request.url?.path == "/v1/auth/refresh" {
                reached.yield()
                for await _ in gate { break }
            }
            return result
        }
    }

    let store = InMemorySecretStore()
    let identity = try DeviceIdentity.create(in: store)
    let manager = SessionManager(
        api: APIClient(
            transport: Gated(inner: transport, reached: reached.continuation, gate: gate.stream),
            origin: "http://localhost:8787", clientVersion: "0.1.0"),
        accountId: accountId, deviceId: identity.deviceId,
        signer: DeviceSigner(store: store, deviceId: identity.deviceId))

    let attempt = Task { try await manager.ensureSession() }
    for await _ in reached.stream { break }   // the server has answered; the client has not used it yet
    await manager.drop()                      // the vault is locked now
    gate.continuation.yield()
    await #expect(throws: (any Error).self) { try await attempt.value }
    #expect(await manager.hasSession == false)
}

@Test func logoutEndsTheSessionOnTheServerAndForgetsIt() async throws {
    let f = try Fixture()
    try await f.manager.ensureSession()
    await f.manager.logout()
    let last = try #require(f.transport.requests.last)
    #expect(last.url?.path == "/v1/auth/logout")
    #expect(last.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
    #expect(await f.manager.hasSession == false)
}

@Test func logoutStillForgetsTheTokenWhenTheServerIsUnreachable() async throws {
    let f = try Fixture()
    try await f.manager.ensureSession()
    let offline = try Fixture(transport: FakeTransport(handler: { _ in .failure(.notConnectedToInternet) }))
    await offline.manager.logout()   // no token and no server: must not hang or throw
    await f.manager.drop()
    #expect(await f.manager.hasSession == false)
}
