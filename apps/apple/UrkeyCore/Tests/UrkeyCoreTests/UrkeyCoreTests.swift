// Swift-side checks of the Rust core (R-NAT-1…3). Test data only.
import Foundation
import Testing
import UrkeyCore

/// Repository root, from this file's path (works on macOS and the iOS simulator).
private let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private func fixture(_ name: String) throws -> [String: Any] {
    let data = try Data(contentsOf: root.appendingPathComponent("tests/fixtures/crypto-v1/\(name)"))
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

private func json(_ s: String) throws -> Any {
    try JSONSerialization.jsonObject(with: Data(s.utf8))
}

@Test func reportsVersion() {
    #expect(!coreVersion().isEmpty)
}

/// Cross-platform vectors (R-SEC-4, R-NAT-3): Secret Key text ↔ bytes.
@Test func secretKeyVectors() throws {
    let v = try fixture("encoding.json")
    let keys = try #require(v["account_secret_keys"] as? [[String: String]])
    #expect(!keys.isEmpty)
    for k in keys {
        #expect(hex(try parseSecretKey(text: Data(k["text"]!.utf8))) == k["bytes"])
    }
    for a in try #require(v["valid_alternate_inputs"] as? [[String: String]]) where a["type"] == "account_secret_key" {
        #expect(hex(try parseSecretKey(text: Data(a["input"]!.utf8))) == a["bytes"])
    }
    for bad in try #require(v["invalid_inputs"] as? [[String: String]]) where bad["type"] == "account_secret_key" {
        #expect(throws: CoreError.self) { try parseSecretKey(text: Data(bad["input"]!.utf8)) }
    }
}

/// RFC 6238 appendix B (SHA-1, 8 digits).
@Test func totpRfc6238() throws {
    let config = #"{"secret":"GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ","algorithm":"SHA1","digits":8,"period":30}"#
    for (t, code) in [(UInt64(59), "94287082"), (1_111_111_109, "07081804"), (1_234_567_890, "89005924")] {
        let out = try #require(try json(try totpPreview(configJson: config, unixSeconds: t)) as? [String: Any])
        #expect(out["code"] as? String == code)
    }
}

/// Create (fast test KDF), write, list with concealed values, reveal one field, lock.
@Test func createWriteRevealLock() throws {
    let device = #"{"device_id":"AAAAAAAAAAAAAAAAAAAAAA","device_pk":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","name":"test","platform":"macos-app","client_version":"0.0.0"}"#
    let core = Core(deviceId: "AAAAAAAAAAAAAAAAAAAAAA")
    let created = try core.createAccount(
        email: "test@example.test", password: Data("test-only password".utf8),
        deviceJson: device, fastKdf: true)
    #expect(core.isUnlocked())
    // The new Secret Key comes back as bytes that match the Emergency Kit text (R-NAT-2).
    #expect(created.secretKey.count == 16)
    #expect(try parseSecretKey(text: Data(created.secretKeyText.utf8)) == created.secretKey)
    #expect(!created.requestJson.contains(created.secretKeyText))
    #expect(created.recoveryKeyText.hasPrefix("UKR1-"))
    let item = #"{"schema":1,"type":"login","title":"Example","fields":{"username":"alice","password":"test-only-pw","urls":[{"url":"https://example.com","label":"website"}]}}"#
    let id = try core.saveItem(id: "", itemJson: item, now: "2026-11-27T10:00:00Z")
    let list = try core.listItems()
    #expect(list.contains("Example"))
    #expect(!list.contains("test-only-pw"))
    #expect(!(try core.getItem(id: id)).contains("test-only-pw"))
    #expect(try core.revealField(id: id, field: "password") == "test-only-pw")
    core.lock()
    #expect(!core.isUnlocked())
    do {
        _ = try core.revealField(id: id, field: "password")
        Issue.record("a locked core revealed a field")
    } catch let e as CoreError {
        #expect(e.code == "locked")
    }
}

/// Secret inputs are bytes; ones that are not UTF-8 are refused with a plain code (no secret in it).
@Test func nonUtf8SecretsAreRefused() {
    let core = Core(deviceId: "AAAAAAAAAAAAAAAAAAAAAA")
    do {
        try core.unlock(password: Data([0xff, 0xfe]), secretKey: Data(repeating: 0, count: 16))
        Issue.record("invalid UTF-8 was accepted")
    } catch let e as CoreError {
        #expect(e.code == "invalid: utf8")
    } catch {
        Issue.record("unexpected error type")
    }
}

// MARK: biometric unlock (crypto §8.4, design §2.3)

private func unhex(_ s: String) -> Data {
    var out = Data()
    var index = s.startIndex
    while index < s.endIndex {
        let next = s.index(index, offsetBy: 2)
        out.append(UInt8(s[index..<next], radix: 16)!)
        index = next
    }
    return out
}

private func b64url(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

private let bioDevice = #"{"device_id":"AAAAAAAAAAAAAAAAAAAAAA","device_pk":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","name":"test","platform":"macos-app","client_version":"0.0.0"}"#

/// A password-unlocked core with the account state a signed-in app has cached. `edit` changes the
/// state's ids first (the vector test uses it to match the fixture's context).
private func passwordCore(deviceId: String = "AAAAAAAAAAAAAAAAAAAAAA", edit: ([String: Any]) -> [String: Any] = { $0 })
    throws -> Core
{
    let core = Core(deviceId: deviceId)
    let created = try core.createAccount(
        email: "bio@example.test", password: Data("test-only password".utf8), deviceJson: bioDevice, fastKdf: true)
    let request = try #require(try json(created.requestJson) as? [String: Any])
    var payload = Data()
    var text = try #require(request["payload"] as? String).replacingOccurrences(of: "-", with: "+")
        .replacingOccurrences(of: "_", with: "/")
    while text.count % 4 != 0 { text += "=" }
    payload = try #require(Data(base64Encoded: text))
    var state = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
    state["keyset_version"] = 1
    state["vault_seq"] = 0
    state["min_client_version"] = "0.0.0"
    let edited = edit(state)
    try core.setAccount(accountJson: String(decoding: try JSONSerialization.data(withJSONObject: edited), as: UTF8.self))
    return core
}

private let bioNow: UInt64 = 1_800_000_000
private let bioBoot: UInt64 = 1_790_000_000

/// Seal, lock, unlock through the binding, and the uniform refusals (R-NAT-2: the only key that
/// leaves the core is the one-time unlock key).
@Test func biometricSealLockUnlockRoundTrip() throws {
    let core = try passwordCore()
    let item = #"{"schema":1,"type":"login","title":"Example","fields":{"username":"alice","password":"test-only-pw","urls":[{"url":"https://example.com","label":"website"}]}}"#
    let id = try core.saveItem(id: "", itemJson: item, now: "2026-11-28T10:00:00Z")
    #expect(core.hasPasswordSession())
    let seal = try core.sealBiometric(nowUnix: bioNow, bootTimeUnix: bioBoot)
    #expect(seal.unlockKey.count == 32 && !seal.wrap.isEmpty)
    core.lock()
    #expect(!core.hasPasswordSession() && !core.isUnlocked())

    func expectCode(_ code: String, _ body: () throws -> Void) {
        do {
            try body()
            Issue.record("expected \(code)")
        } catch let e as CoreError {
            #expect(e.code == code)
        } catch {
            Issue.record("unexpected error type")
        }
    }
    expectCode("decrypt") {   // wrong key length
        try core.unlockBiometric(unlockKey: Data(repeating: 7, count: 31), wrap: seal.wrap, nowUnix: bioNow, bootTimeUnix: bioBoot)
    }
    expectCode("decrypt") {   // wrong key
        try core.unlockBiometric(unlockKey: Data(repeating: 7, count: 32), wrap: seal.wrap, nowUnix: bioNow, bootTimeUnix: bioBoot)
    }
    expectCode("decrypt") {   // expired
        try core.unlockBiometric(unlockKey: seal.unlockKey, wrap: seal.wrap, nowUnix: bioNow + 15 * 86_400, bootTimeUnix: bioBoot)
    }
    expectCode("decrypt") {   // restarted
        try core.unlockBiometric(unlockKey: seal.unlockKey, wrap: seal.wrap, nowUnix: bioNow, bootTimeUnix: bioBoot + 1)
    }
    #expect(!core.isUnlocked())

    try core.unlockBiometric(unlockKey: seal.unlockKey, wrap: seal.wrap, nowUnix: bioNow + 86_400, bootTimeUnix: bioBoot)
    #expect(core.isUnlocked() && !core.hasPasswordSession())
    #expect(try core.revealField(id: id, field: "password") == "test-only-pw")
    // A vault-only session refuses everything that needs the password-derived keys.
    expectCode("password_required") { _ = try core.secretKeyText() }
    expectCode("password_required") { _ = try core.exportVault(nowMs: 0) }
    expectCode("password_required") { _ = try core.sealBiometric(nowUnix: bioNow, bootTimeUnix: bioBoot) }
    expectCode("password_required") {
        _ = try core.stepupRequest(operation: "x", payloadJson: "{}", challengeId: "", nonce: "")
    }
    #expect(core.isUnlocked(), "a refusal leaves the session as it was")
    core.lock()
    expectCode("locked") { _ = try core.sealBiometric(nowUnix: bioNow, bootTimeUnix: bioBoot) }
}

/// The kind 0x08 vector opens through the Swift binding exactly as the Rust and Python checks say
/// (R-NAT-3): the crypto cases and the time/boot policy cases of `biometric-unlock.json`.
@Test func biometricVectorsThroughTheBinding() throws {
    let v = try fixture("biometric-unlock.json")
    let ctx = try #require(v["context"] as? [String: String])
    let key = unhex(try #require(v["key"] as? String))
    let sealTime = try #require(v["seal_time"] as? UInt64)
    let boot = try #require(v["boot_time"] as? UInt64)

    func core() throws -> Core {
        try passwordCore(deviceId: b64url(unhex(ctx["device_id"]!))) { state in
            var s = state
            s["account_id"] = b64url(unhex(ctx["account_id"]!))
            s["vmk_id"] = b64url(unhex(ctx["vmk_id"]!))
            s["kdf_salt"] = b64url(unhex(ctx["kdf_salt"]!))
            return s
        }
    }
    func opens(_ container: String, now: UInt64, boot: UInt64) throws -> Bool {
        let c = try core()
        c.lock()
        do {
            try c.unlockBiometric(unlockKey: key, wrap: unhex(container), nowUnix: now, bootTimeUnix: boot)
            return c.isUnlocked()
        } catch let e as CoreError {
            #expect(e.code == "decrypt")
            #expect(!c.isUnlocked())
            return false
        }
    }

    let cases = try #require(v["crypto_cases"] as? [[String: Any]])
    let valid = try #require(cases.first { ($0["expect_crypto"] as? String) == "ok" }?["container"] as? String)
    for c in cases {
        let ok = (c["expect_crypto"] as? String) == "ok"
        #expect(try opens(try #require(c["container"] as? String), now: sealTime, boot: boot) == ok, "\(c["description"] ?? "")")
    }
    let policy = try #require(v["policy"] as? [[String: Any]])
    #expect(!policy.isEmpty)
    for p in policy {
        let ok = (p["expect"] as? String) == "ok"
        let now = try #require(p["now"] as? UInt64), pboot = try #require(p["boot_time"] as? UInt64)
        #expect(try opens(valid, now: now, boot: pboot) == ok, "\(p["description"] ?? "")")
    }
}

#if os(macOS)
import Darwin

/// Answers the agent's confirmation callback from Swift and records what it was asked (ADR 0023).
private final class RecordingConfirmer: SshConfirmer, @unchecked Sendable {
    private let lock = NSLock()
    private var allowed = false
    private var seen: [SshRequestInfo] = []
    func setAllowed(_ value: Bool) { lock.withLock { allowed = value } }
    func requests() -> [SshRequestInfo] { lock.withLock { seen } }
    func confirm(request: SshRequestInfo) -> Bool {
        lock.withLock { seen.append(request); return allowed }
    }
    func keysNeeded(request: SshKeysRequest) -> SshUnlock { .none }
}

/// One agent request over the Unix socket (4-byte length frame), as `ssh` would send it.
private func agentRequest(_ path: String, _ payload: [UInt8]) throws -> [UInt8] {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    try #require(fd >= 0)
    defer { close(fd) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &addr.sun_path) { buffer in
        _ = path.withCString { strncpy(buffer.baseAddress!.assumingMemoryBound(to: CChar.self), $0, buffer.count - 1) }
    }
    let connected = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    try #require(connected == 0)
    let n = UInt32(payload.count).bigEndian
    let frame = withUnsafeBytes(of: n) { Array($0) } + payload
    try #require(write(fd, frame, frame.count) == frame.count)
    func readExactly(_ count: Int) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: count), got = 0
        while got < count {
            let r = out.withUnsafeMutableBytes { read(fd, $0.baseAddress! + got, count - got) }
            try #require(r > 0)
            got += r
        }
        return out
    }
    let length = try readExactly(4).reduce(0) { ($0 << 8) | Int($1) }
    return try readExactly(length)
}

/// The app's agent: keys come from the unlocked core, the Swift confirmer decides each signature,
/// clients cannot change keys, and locking the core empties the agent (R-SSH-5, R-SSH-7).
@Test func hostedAgentAsksSwiftBeforeSigningAndEmptiesOnLock() throws {
    let dir = "/tmp/urkey-swift-\(getpid())"
    defer { try? FileManager.default.removeItem(atPath: dir) }
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let keygen = Process()
    keygen.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
    keygen.arguments = ["-q", "-t", "ed25519", "-N", "", "-C", "", "-f", "\(dir)/k"]
    try keygen.run()
    keygen.waitUntilExit()
    let pem = try Data(contentsOf: URL(fileURLWithPath: "\(dir)/k"))

    let device = #"{"device_id":"AAAAAAAAAAAAAAAAAAAAAA","device_pk":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","name":"test","platform":"macos-app","client_version":"0.0.0"}"#
    let core = Core(deviceId: "AAAAAAAAAAAAAAAAAAAAAA")
    _ = try core.createAccount(email: "agent@example.test", password: Data("test-only password".utf8), deviceJson: device, fastKdf: true)
    let fields = try importSsh(pem: pem, passphrase: Data())
    _ = try core.saveItem(id: "", itemJson: #"{"schema":1,"type":"ssh_key","title":"deploy","fields":\#(fields)}"#, now: "2026-11-28T10:00:00Z")

    let confirmer = RecordingConfirmer()
    let host = AgentHost(confirmer: confirmer)
    #expect(try host.loadKeys(core: core) == 1)
    let sock = "\(dir)/agent.sock"
    try host.start(socketPath: sock)
    defer { host.stop() }

    let list = try agentRequest(sock, [11])
    #expect(list[0] == 12 && list[1...4].elementsEqual([0, 0, 0, 1]))
    #expect(confirmer.requests().isEmpty, "listing never asks")
    let blobLength = list[5...8].reduce(0) { ($0 << 8) | Int($1) }
    let blob = Array(list[9..<(9 + blobLength)])
    var sign: [UInt8] = [13]
    sign += withUnsafeBytes(of: UInt32(blob.count).bigEndian) { Array($0) } + blob
    sign += withUnsafeBytes(of: UInt32(4).bigEndian) { Array($0) } + Array("data".utf8)
    sign += [0, 0, 0, 0]

    #expect(try agentRequest(sock, sign) == [5], "denied by the Swift confirmer")
    confirmer.setAllowed(true)
    #expect(try agentRequest(sock, sign)[0] == 14, "allowed")
    #expect(try agentRequest(sock, [19]) == [5], "a client cannot clear the keys")
    let asked = try #require(confirmer.requests().last)
    #expect(asked.title == "deploy" && asked.fingerprint.hasPrefix("SHA256:") && asked.pid == UInt32(getpid()))
    #expect(asked.forwarded == nil)

    core.lock()
    #expect(host.keyCount() == 0)
    #expect(try agentRequest(sock, sign) == [5], "nothing signs after a lock")
}
#endif
