import Foundation
import Testing
@testable import UrkeyKit

// Seeds a FAKE demo account with a populated vault on a local Worker, so the owner can sign in to the
// Mac/iOS app and see something (`scripts/apple.sh seed`, `scripts/dev.sh seed`). Runs only when both
// URKEY_E2E_API and URKEY_SEED_OUT are set. Everything is obviously fake: example.test / example.com
// domains, "test-only" passwords, throwaway SSH keys generated here and deleted afterwards. The
// credentials go to the file named by URKEY_SEED_OUT, never to stdout. Never real credentials.

private let seedApi = ProcessInfo.processInfo.environment["URKEY_E2E_API"]
private let seedOut = ProcessInfo.processInfo.environment["URKEY_SEED_OUT"]
private let seedEnabled = seedApi != nil && seedOut != nil

private func text(_ s: String) -> JSONValue { .string(s) }

private func item(
    type: String, title: String, tags: [String] = [], favorite: Bool = false, notes: String = "",
    fields: [String: JSONValue] = [:]
) -> EditableItem {
    EditableItem(document: .object([
        "schema": .number(1), "type": .string(type), "title": .string(title),
        "favorite": .bool(favorite), "tags": .array(tags.map(text)), "notes": .string(notes),
        "fields": .object(fields),
    ]))
}

private func urls(_ list: [(String, String)]) -> JSONValue {
    .array(list.map { .object(["url": .string($0.0), "label": .string($0.1)]) })
}

#if os(macOS)
/// Generates a throwaway key pair with ssh-keygen in a temp dir; returns the private key text. The dir is removed.
private func throwawayKey(type: String, bits: String?, comment: String) throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("urkey-seed-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("key").path
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
    process.arguments = ["-q", "-t", type] + (bits.map { ["-b", $0] } ?? []) + ["-N", "", "-C", comment, "-f", path]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw UrkeyError.invalid("ssh-keygen failed") }
    return try String(contentsOfFile: path, encoding: .utf8)
}
#endif

@Suite(.serialized, .enabled(if: seedEnabled, "set URKEY_E2E_API and URKEY_SEED_OUT (scripts/apple.sh seed)"))
struct SeedDemoAccount {

@Test
func seedAFakeDemoAccount() async throws {
    let origin = try #require(seedApi), out = try #require(seedOut)
    let stamp = Int(Date().timeIntervalSince1970)
    let email = "demo-\(stamp)@example.test"
    let password = "test-only demo password"

    let secrets = InMemorySecretStore()
    let environment = UrkeyEnvironment(
        secrets: secrets, vault: InMemoryVaultStore(), transport: URLSessionTransport(),
        apiOrigin: origin, clientVersion: "0.1.0", fastKDF: true)
    let (session, kit) = try await AccountService(environment: environment).createAccount(
        email: email, password: SecretBytes(utf8: password), deviceName: "Seed device")
    try await session.confirmKit()
    _ = await session.sync()   // the empty vault reaches the server first

    var created: [String] = []
    func add(_ new: EditableItem, _ label: String) async throws {
        _ = try await session.core.save(id: nil, item: new, now: Date())
        created.append(label)
    }

    // Logins: varied on purpose.
    try await add(item(type: "login", title: "Example Bank", tags: ["finance", "demo"], favorite: true,
        notes: "Fake account. Security question answers are made up too.",
        fields: ["username": text("demo.user"), "password": text("test-only bank password 1!"),
                 "urls": urls([("https://bank.example.com/login", "website")])]), "login: Example Bank (favourite, tags finance/demo, URL, notes)")
    try await add(item(type: "login", title: "Example Mail", tags: ["demo"],
        fields: ["username": text("demo@example.test"), "password": text("test-only mail password 2!"),
                 "urls": urls([("https://mail.example.com", "website"), ("https://webmail.example.test/inbox", "webmail")])]), "login: Example Mail (2 URLs)")
    try await add(item(type: "login", title: "Example Cloud Console", tags: ["work", "demo"], favorite: true,
        fields: ["username": text("demo-admin"), "password": text("test-only cloud password 3!"),
                 "urls": urls([("https://console.example.com", "website")]),
                 "totp": .object(["secret": text("JBSWY3DPEHPK3PXP"), "algorithm": text("SHA1"), "digits": .number(6),
                                  "period": .number(30), "issuer": text("Example Cloud"), "account": text("demo-admin@example.test")])]), "login: Example Cloud Console (favourite, TOTP, fake secret JBSWY3DPEHPK3PXP)")
    try await add(item(type: "login", title: "Example Forum (no URL)",
        fields: ["username": text("forum_demo"), "password": text("test-only forum password 4!")]), "login: Example Forum (no URL)")
    try await add(item(type: "login", title: "Example Wi-Fi", notes: "Router at example.test. Fake.",
        fields: ["password": text("test-only wifi password 5!")]), "login: Example Wi-Fi (password only, notes)")
    try await add(item(type: "login", title: "Café Zürich 日本語 Ünïcödé 🔑", tags: ["demo", "unicode"],
        fields: ["username": text("ünï.demo"), "password": text("test-only ünïcödé password 6!"),
                 "urls": urls([("https://cafe.example.com", "website")])]), "login: non-ASCII title")
    try await add(item(type: "login",
        title: "A very long item title that goes on and on to check truncation and wrapping in lists, headers and the editor of the app (example.test)",
        tags: ["demo"], fields: ["username": text("long-title-demo"), "password": text("test-only long password 7!"),
                                 "urls": urls([("https://example.com/a/very/long/path/that/keeps/going/for/a/while/to/test/wrapping?query=1&other=2", "website")])]), "login: very long title")

    // Secure notes.
    try await add(item(type: "note", title: "Example note (short)", tags: ["demo"], notes: "A short fake note."), "note: short")
    try await add(item(type: "note", title: "Example multi-line note", tags: ["demo", "notes"], favorite: true,
        notes: "Line one of a fake note.\nLine two: example.test\n\nA blank line above, then a list:\n- one\n- two\n- three\n\nEnd of the fake note."), "note: multi-line (favourite)")
    try await add(item(type: "note", title: "Fake recovery codes", notes: "AAAA-0000\nBBBB-1111\nCCCC-2222\n(test-only, not real)"), "note: fake recovery codes")

    // SSH keys: throwaway, generated now, deleted right after import.
    #if os(macOS)
    let tools = CoreTools()
    let keys: [(String, String?, String, String)] = [
        ("ed25519", nil, "demo-laptop@example.test", "SSH: demo laptop (ed25519)"),
        ("ed25519", nil, "demo-build@example.test", "SSH: demo build server (ed25519)"),
        ("rsa", "2048", "demo-legacy@example.test", "SSH: demo legacy host (rsa 2048)"),
    ]
    for (type, bits, comment, title) in keys {
        let pem = try throwawayKey(type: type, bits: bits, comment: comment)
        do {
            let imported = try tools.importSSH(pem: SecretBytes(utf8: pem), passphrase: SecretBytes(utf8: ""))
            guard case .object(let fields) = imported else { throw UrkeyError.invalid("ssh import") }
            try await add(item(type: "ssh_key", title: title, tags: ["demo", "ssh"], favorite: type == "rsa",
                fields: fields), "ssh key: \(title)")
        } catch {
            Issue.record("ssh import failed for \(type)")
        }
    }
    #endif

    // Everything must reach the server.
    guard case .synced(let counts, _) = await session.sync() else { Issue.record("sync did not finish"); return }
    #expect(counts.pending == 0 && counts.failed == 0)
    #expect(try await session.core.listItems().count == created.count)

    let file = """
    FAKE TEST ACCOUNT — local dev only
    Made-up data on a local server. Never put real credentials in it. Generated by scripts/apple.sh seed.

    Server:        \(origin)
    Email:         \(email)
    Master password: \(password)
    Secret Key:    \(kit.secretKeyText)
    Recovery Key:  \(kit.recoveryKeyText)

    Items (\(created.count)):
    \(created.map { "  - \($0)" }.joined(separator: "\n"))
    """
    try file.appending("\n").write(toFile: out, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: out)
}

}
