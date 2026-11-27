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
        #expect(hex(try parseSecretKey(text: k["text"]!)) == k["bytes"])
    }
    for a in try #require(v["valid_alternate_inputs"] as? [[String: String]]) where a["type"] == "account_secret_key" {
        #expect(hex(try parseSecretKey(text: a["input"]!)) == a["bytes"])
    }
    for bad in try #require(v["invalid_inputs"] as? [[String: String]]) where bad["type"] == "account_secret_key" {
        #expect(throws: CoreError.self) { try parseSecretKey(text: bad["input"]!) }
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
    _ = try core.createAccount(email: "test@example.test", password: "test-only password", deviceJson: device, fastKdf: true)
    #expect(core.isUnlocked())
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
