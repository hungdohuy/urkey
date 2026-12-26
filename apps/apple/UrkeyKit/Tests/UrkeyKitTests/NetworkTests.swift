import Foundation
import Testing
@testable import UrkeyKit

private func client(_ transport: FakeTransport, origin: String = "http://localhost:8787") -> APIClient {
    APIClient(transport: transport, origin: origin, clientVersion: "0.1.0")
}

@Test func requestsCarryTheClientHeaderAndTheTokenOnlyWhenGiven() async throws {
    let transport = FakeTransport()
    transport.enqueue(status: 200, json: #"{"ok":true}"#)
    transport.enqueue(status: 200)
    let api = client(transport)

    _ = try await api.send("GET", "/v1/account", token: "tok-1")
    _ = try await api.send("POST", "/v1/auth/challenge", body: Data(#"{"a":1}"#.utf8))

    let first = transport.requests[0], second = transport.requests[1]
    #expect(first.url?.absoluteString == "http://localhost:8787/v1/account")
    #expect(first.httpMethod == "GET")
    #expect(first.value(forHTTPHeaderField: "Urkey-Client") == "macos-app/0.1.0")
    #expect(first.value(forHTTPHeaderField: "Authorization") == "Bearer tok-1")
    #expect(first.value(forHTTPHeaderField: "Content-Type") == nil)
    #expect(second.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(second.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(second.bodyText == #"{"a":1}"#)
}

@Test func theClientPlatformCanBeChosenByTheCaller() async throws {
    let transport = FakeTransport()
    transport.enqueue(status: 200)
    let api = APIClient(transport: transport, origin: "http://localhost:8787", clientVersion: "2.0.0", platform: "ios")
    _ = try await api.send("GET", "/v1/health")
    #expect(transport.requests[0].value(forHTTPHeaderField: "Urkey-Client") == "ios/2.0.0")
}

@Test func theClientPlatformIsAcceptedByTheServer() {
    // cloud/workers/api/src/validate.ts accepts [a-z0-9-]{1,32}.
    #expect(APIClient.platform.range(of: "^[a-z0-9-]{1,32}$", options: .regularExpression) != nil)
}

@Test func aTrailingSlashOnTheOriginIsIgnored() async throws {
    let transport = FakeTransport()
    transport.enqueue(status: 200)
    _ = try await client(transport, origin: "https://api.example.test/").send("GET", "/v1/health")
    #expect(transport.requests[0].url?.absoluteString == "https://api.example.test/v1/health")
}

@Test func failuresCarryOnlyTheStatusAndTheServersCode() async {
    let transport = FakeTransport()
    transport.enqueue(status: 429, json: #"{"error":"rate_limited"}"#)
    transport.enqueue(status: 500, json: "<html>boom</html>")
    transport.enqueueFailure(.timedOut)
    let api = client(transport)

    await #expect(throws: APIError(status: 429, code: "rate_limited")) { try await api.send("GET", "/x") }
    await #expect(throws: APIError(status: 500, code: "unknown")) { try await api.send("GET", "/x") }
    await #expect(throws: APIError(status: 0, code: "network")) { try await api.send("GET", "/x") }
}

@Test func anInvalidOriginIsRejectedBeforeAnyRequest() async {
    let transport = FakeTransport()
    for origin in ["not a url", "", "localhost:8787", "ftp://example.test", "https://", "file:///tmp",
        // Plain http only to this machine, like the CLI: a session token must not cross a network in clear.
        "http://api.example.test", "http://192.168.1.10:8787", "http://localhost.example.test", "http://localhost@example.test"] {
        await #expect(throws: APIError(status: 0, code: "bad_origin")) {
            try await client(transport, origin: origin).send("GET", "/v1/health")
        }
    }
    #expect(transport.requests.isEmpty)
}

@Test func plainHttpIsAllowedForThisMachineOnly() async throws {
    for origin in ["http://localhost:8787", "http://127.0.0.1:8787", "http://[::1]:8787", "HTTP://LOCALHOST"] {
        let transport = FakeTransport()
        transport.enqueue(status: 200)
        _ = try await client(transport, origin: origin).send("GET", "/v1/health")
        #expect(transport.requests.count == 1)
    }
}

@Test func authEndpointsDecodeTheServersAnswers() async throws {
    let transport = FakeTransport()
    transport.enqueue(status: 200, json: #"{"challenge_id":"CID","nonce":"NONCE","expires_at":1700000000000}"#)
    transport.enqueue(status: 200, json: #"{"session_token":"TOK","expires_at":1700000060000,"scope":"full"}"#)
    transport.enqueue(status: 204, json: "")
    let api = client(transport)

    #expect(try await api.challenge(accountId: "ACC", purpose: "refresh")
        == Challenge(challengeId: "CID", nonce: "NONCE", expiresAt: 1_700_000_000_000))
    #expect(transport.requests[0].bodyText.contains(#""account_id":"ACC""#))
    #expect(transport.requests[0].bodyText.contains(#""purpose":"refresh""#))

    let session = try await api.refresh(accountId: "ACC", deviceId: "DEV", challengeId: "CID", signature: Data([0xfb, 0xff]))
    #expect(session == SessionResponse(sessionToken: "TOK", expiresAt: 1_700_000_060_000, scope: "full"))
    let body = transport.requests[1].bodyText
    for part in [#""account_id":"ACC""#, #""device_id":"DEV""#, #""challenge_id":"CID""#, #""sig_device":"-_8""#] {
        #expect(body.contains(part))
    }

    try await api.logout(token: "TOK")
    #expect(transport.requests[2].url?.path == "/v1/auth/logout")
    #expect(transport.requests[2].value(forHTTPHeaderField: "Authorization") == "Bearer TOK")
}

@Test func anUnreadableAuthAnswerIsABadResponseNotACrash() async {
    let transport = FakeTransport()
    transport.enqueue(status: 200, json: #"{"unexpected":true}"#)
    await #expect(throws: APIError(status: 0, code: "bad_response")) {
        try await client(transport).challenge(accountId: "ACC", purpose: "refresh")
    }
}

@Test func httpFailuresMapToTheErrorsTheUIShows() {
    #expect(UrkeyError(APIError(status: 0, code: "network")) == .network)
    #expect(UrkeyError(APIError(status: 401, code: "device_revoked")) == .revoked)
    #expect(UrkeyError(APIError(status: 426, code: "update_required")) == .updateRequired)
    #expect(UrkeyError(APIError(status: 429, code: "rate_limited")) == .rateLimited)
    #expect(UrkeyError(APIError(status: 409, code: "email_taken")) == .server(status: 409, code: "email_taken"))
    #expect(UrkeyError(APIError(status: 401, code: "unauthorized")) == .server(status: 401, code: "unauthorized"))
}

@Test func theRealTransportKeepsNothingOnDisk() {
    let configuration = URLSessionTransport.makeConfiguration(timeout: 60)
    #expect(configuration.urlCache == nil)
    #expect(configuration.httpCookieStorage == nil)
    #expect(configuration.httpShouldSetCookies == false)
    #expect(configuration.urlCredentialStorage == nil)
    #expect(configuration.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
    #expect(configuration.timeoutIntervalForRequest == 60)
}

@Test func theFakeTransportRecordsAndFailsClosedWhenItsScriptRunsOut() async {
    let transport = FakeTransport()
    transport.enqueue(status: 200)
    _ = try? await client(transport).send("GET", "/one")
    await #expect(throws: APIError(status: 0, code: "network")) { try await client(transport).send("GET", "/two") }
    #expect(transport.requests.map { $0.url?.path } == ["/one", "/two"])
}

// MARK: the server address a user types

@Test(arguments: [
    ("https://vault.example.test", "https://vault.example.test"),
    ("  Vault.Example.test/ ", "https://vault.example.test"),
    ("HTTPS://vault.example.test:443/", "https://vault.example.test"),
    ("vault.example.test:8443", "https://vault.example.test:8443"),
    ("localhost:8787", "http://localhost:8787"),
    ("http://127.0.0.1:8787/", "http://127.0.0.1:8787"),
    ("https://localhost:8787", "https://localhost:8787"),
])
func aServerAddressBecomesOneOrigin(_ typed: String, _ origin: String) {
    #expect(ServerAddress.normalized(typed) == origin)
}

@Test(arguments: [
    "", "  ", "http://vault.example.test", "ftp://vault.example.test", "https://", "my server",
    "https://user:pass@vault.example.test", "https://vault.example.test/v1", "https://vault.example.test?x=1",
    "https://vault.example.test#x", "javascript:alert(1)", "vault.example.test:99999",
])
func whatIsNoServerAddressIsRefused(_ typed: String) {
    #expect(ServerAddress.normalized(typed) == nil)
}

@Test func onlyAnUrkeyServerPassesTheCheck() async throws {
    func check(_ reply: (FakeTransport) -> Void) async throws -> AccountCreation {
        let transport = FakeTransport()
        reply(transport)
        let environment = UrkeyEnvironment(
            secrets: InMemorySecretStore(), vault: InMemoryVaultStore(), transport: transport,
            apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true, throttle: .inMemory())
        let creation = try await AccountService(environment: environment).checkServer(origin: "https://vault.example.test")
        #expect(transport.requests.map(\.url?.absoluteString) == ["https://vault.example.test/v1/health"])
        return creation
    }
    #expect(try await check { $0.enqueue(status: 200, json: #"{"status":"ok","api":"v1","account_creation":"setup_code"}"#) } == .setupCode)
    #expect(try await check { $0.enqueue(status: 200, json: #"{"status":"ok","api":"v1","account_creation":"open"}"#) } == .open)
    await #expect(throws: UrkeyError.notAnUrkeyServer) { try await check { $0.enqueue(status: 200, json: "<html>") } }
    await #expect(throws: UrkeyError.notAnUrkeyServer) { try await check { $0.enqueue(status: 404) } }
}
