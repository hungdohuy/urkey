import Foundation
import Testing
@testable import UrkeyKit
#if os(macOS)
import AppKit
#endif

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
    vault: String? = nil, icon: JSONValue? = nil, custom: [(label: String, kind: String, value: String)] = [],
    fields: [String: JSONValue] = [:]
) -> EditableItem {
    var document: [String: JSONValue] = [
        "schema": .number(1), "type": .string(type), "title": .string(title),
        "favorite": .bool(favorite), "tags": .array(tags.map(text)), "notes": .string(notes),
        "fields": .object(fields),
    ]
    if let vault { document["vault_id"] = text(vault) }
    if let icon { document["icon"] = icon }
    if !custom.isEmpty {
        document["custom_fields"] = .array(custom.enumerated().map { index, field in
            .object(["id": text("seedfield\(index)"), "label": text(field.label), "kind": text(field.kind), "value": text(field.value)])
        })
    }
    return EditableItem(document: .object(document))
}

/// An authenticator setup with the well-known example secret of RFC 6238 tools; never a real one.
private func otp(_ issuer: String, _ account: String, algorithm: String = "SHA1", digits: Double = 6, period: Double = 30) -> JSONValue {
    .object(["secret": text("JBSWY3DPEHPK3PXP"), "algorithm": text(algorithm), "digits": .number(digits),
             "period": .number(period), "issuer": text(issuer), "account": text(account)])
}

/// A built-in icon as the app stores it: the id (ADR 0026) and a small PNG, drawn here.
private func icon(_ id: String, _ red: Double, _ green: Double, _ blue: Double) -> JSONValue? {
    #if os(macOS)
    let size = 64
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let symbol = NSImage(systemSymbolName: id, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 30, weight: .medium).applying(.init(paletteColors: [.white])))
    else { return nil }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor(red: red, green: green, blue: blue, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: size, height: size).fill()
    let drawn = symbol.size
    symbol.draw(in: NSRect(x: (64 - drawn.width) / 2, y: (64 - drawn.height) / 2, width: drawn.width, height: drawn.height))
    guard let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
    return .object(["png": text(png.base64EncodedString()), "source": text("builtin"), "id": text(id)])
    #else
    return nil
    #endif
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
    let firstPassword = "test-only first password", password = "test-only demo password"

    func environment(platform: String) -> UrkeyEnvironment {
        UrkeyEnvironment(
            secrets: InMemorySecretStore(), vault: InMemoryVaultStore(), transport: URLSessionTransport(),
            apiOrigin: origin, clientVersion: "0.1.0", platform: platform, fastKDF: true)
    }
    let (session, _) = try await AccountService(environment: environment(platform: "macos-app")).createAccount(
        email: email, password: SecretBytes(utf8: firstPassword), deviceName: "Demo MacBook")
    try await session.confirmKit()
    _ = await session.sync()   // the empty vault reaches the server first

    // Settings › Activity: every key changed once. The file gets the last ones.
    #expect(try await session.changePassword(current: SecretBytes(utf8: firstPassword), new: SecretBytes(utf8: password)) == .applied)
    let (newSecret, secretKeyText) = try await session.rotateSecretKey(password: SecretBytes(utf8: password))
    #expect(newSecret == .applied)
    let (newRecovery, recoveryKeyText) = try await session.replaceRecoveryKey()
    #expect(newRecovery == .applied)

    var created: [(section: String, label: String)] = []
    /// `days`: how long ago it was last changed. `before`: older passwords, oldest first, which become its history.
    func add(_ new: EditableItem, days: Double, before: [String] = [], in section: String, _ label: String) async throws {
        var id: String?
        for (index, value) in (before.map(Optional.some) + [nil]).enumerated() {
            var next = new
            if case .object(var document) = new.document {
                if let value, case .object(var fields)? = document["fields"] {
                    fields["password"] = text(value)
                    document["fields"] = .object(fields)
                }
                // Like the editor: the history so far goes back in, and the core adds the password that is replaced.
                if let id, case .object(let stored) = try await session.core.itemForEdit(id).document {
                    document["password_history"] = stored["password_history"]
                }
                next = EditableItem(document: .object(document))
            }
            let when = Date(timeIntervalSinceNow: -(days + Double(before.count - index) * 90) * 86_400)
            id = try await session.core.save(id: id, item: next, now: when)
        }
        created.append((section, label))
    }

    // Vaults. Personal is always there and has no record.
    let work = try await session.core.saveVault(id: nil, name: "Work", now: Date())
    let family = try await session.core.saveVault(id: nil, name: "Family", now: Date())
    let travel = try await session.core.saveVault(id: nil, name: "Travel", now: Date())
    _ = try await session.core.saveVault(id: nil, name: "Empty vault", now: Date())

    // Personal: one login per thing to look at.
    var section = "Personal: logins"
    try await add(item(type: "login", title: "Example Bank", tags: ["finance"], favorite: true,
        notes: "Fake account. The answers to the security questions are made up too.",
        icon: icon("building.columns", 0.42, 0.25, 0.80),
        custom: [("PIN", "concealed", "0000"), ("Customer number", "text", "DEMO-12345"),
                 ("Help page", "url", "https://bank.example.com/help"), ("Contact", "email", "help@bank.example.com")],
        fields: ["username": text("demo.user"), "password": text("tEst-0nly#Bank!Il1O0o|7"),
                 "urls": urls([("https://bank.example.com/login", "website")]), "totp": otp("Example Bank", "demo.user")]),
        days: 0.01, before: ["test-only bank 1", "test-only bank 2", "test-only bank 3"], in: section,
        "Example Bank: favourite, icon, one-time code, look-alike characters (reveal it), notes; web only: 4 own fields, 3 old passwords")
    try await add(item(type: "login", title: "Example Mail", tags: ["personal"], icon: icon("envelope", 0.09, 0.42, 0.78),
        fields: ["username": text("demo@example.test"), "password": text("quiet-harbor-violet-lantern-orbit"),
                 "urls": urls([("https://mail.example.com", "website"), ("https://webmail.example.test/inbox", "webmail"), ("https://calendar.example.com", "calendar")])]),
        days: 0.2, in: section, "Example Mail: icon, 3 websites, passphrase")
    try await add(item(type: "login", title: "Example Shop", tags: ["shopping"], icon: icon("cart", 0.66, 0.40, 0.02),
        fields: ["username": text("demo@example.test"), "password": text("123456"), "urls": urls([("https://shop.example.com", "website")])]),
        days: 400, in: section, "Example Shop: weak password (reveal it), changed over a year ago")
    try await add(item(type: "login", title: "Example Books", tags: ["shopping", "reading"],
        fields: ["username": text("demo_reader"), "password": text("reading2024"), "urls": urls([("https://books.example.com", "website")])]),
        days: 45, in: section, "Example Books: easy to guess password (reveal it)")
    try await add(item(type: "login", title: "Example Music", tags: ["fun"], favorite: true, icon: icon("music.note", 0.78, 0.16, 0.20),
        fields: ["username": text("demo.listener"), "password": text("test-only:Music/88 keys"), "urls": urls([("https://music.example.com", "website")])]),
        days: 3, in: section, "Example Music: favourite, icon")
    try await add(item(type: "login", title: "Example Forum", fields: ["username": text("forum_demo"), "password": text("test-only forum password 4!")]),
        days: 12, in: section, "Example Forum: no website")
    try await add(item(type: "login", title: "Username only", fields: ["username": text("just-a-name")]),
        days: 20, in: section, "Username only: no password")
    try await add(item(type: "login", title: "Two accounts, one site (first)", tags: ["personal"],
        fields: ["username": text("demo-first"), "password": text("test-only first account"), "urls": urls([("https://accounts.example.com", "website")])]),
        days: 6, in: section, "Two accounts, one site (first)")
    try await add(item(type: "login", title: "Two accounts, one site (second)", tags: ["personal"],
        fields: ["username": text("demo-second"), "password": text("test-only second account"), "urls": urls([("https://accounts.example.com", "website")])]),
        days: 5, in: section, "Two accounts, one site (second)")
    try await add(item(type: "login", title: "Café Zürich 日本語 Ünïcödé 🔑", tags: ["unicode", "日本語"],
        fields: ["username": text("ünï.demo"), "password": text("test-only ünïcödé password 6!"), "urls": urls([("https://cafe.example.com", "website")])]),
        days: 30, in: section, "Café Zürich…: other alphabets and an emoji")
    try await add(item(type: "login",
        title: "A very long item title that goes on and on to check truncation and wrapping in lists, headers and the editor of the app (example.test)",
        tags: ["one", "two", "three", "four", "five", "six", "seven", "a longer tag to see it wrap"],
        fields: ["username": text("a.very.long.username.that.does.not.fit.on.one.line.of.the.window@long-subdomain.example.test"),
                 "password": text("test-only-very-long-password-" + String(repeating: "aB3$", count: 24)),
                 "urls": urls([("https://example.com/a/very/long/path/that/keeps/going/for/a/while/to/test/wrapping?query=1&other=2", "website")])]),
        days: 60, in: section, "A very long item title…: long title, username, password and address, 8 tags")

    // One-time codes: every kind the app can make.
    section = "Personal: one-time codes"
    for (title, algorithm, digits, period, what) in [
        ("Code: standard", "SHA1", 6.0, 30.0, "6 digits, 30 s"), ("Code: 8 digits", "SHA256", 8, 30, "8 digits, SHA-256"),
        ("Code: one minute", "SHA512", 6, 60, "60 s, SHA-512"), ("Code: fast", "SHA1", 7, 15, "7 digits, new every 15 s"),
    ] {
        try await add(item(type: "login", title: title, tags: ["codes"],
            fields: ["username": text("demo-otp"), "password": text("test-only \(title)"), "urls": urls([("https://otp.example.com", "website")]),
                     "totp": otp(title, "demo-otp", algorithm: algorithm, digits: digits, period: period)]),
            days: 8, in: section, "\(title): \(what)")
    }

    section = "Personal: secure notes"
    try await add(item(type: "note", title: "Short note", tags: ["personal"], notes: "A short fake note."), days: 2, in: section, "Short note")
    try await add(item(type: "note", title: "Shopping list", tags: ["personal", "shopping"], favorite: true,
        notes: "Line one of a fake note.\nLine two: example.test\n\nA blank line above, then a list:\n- one\n- two\n- three\n\nEnd of the fake note."),
        days: 1, in: section, "Shopping list: favourite, several lines")
    try await add(item(type: "note", title: "Long note", notes: (1...80).map { "Line \($0) of a long fake note, to see how it scrolls." }.joined(separator: "\n")),
        days: 90, in: section, "Long note: 80 lines")
    try await add(item(type: "note", title: "Fake recovery codes", tags: ["codes"], notes: "AAAA-0000\nBBBB-1111\nCCCC-2222\n(test-only, not real)"),
        days: 15, in: section, "Fake recovery codes")

    section = "Work"
    try await add(item(type: "login", title: "Example Cloud Console", tags: ["cloud", "admin"], favorite: true, vault: work, icon: icon("cloud", 0.09, 0.42, 0.78),
        fields: ["username": text("demo-admin"), "password": text("test-only cloud password 3!"), "urls": urls([("https://console.example.com", "website")]),
                 "totp": otp("Example Cloud", "demo-admin@example.test")]),
        days: 0.5, before: ["test-only cloud 1"], in: section, "Example Cloud Console: favourite, icon, one-time code")
    try await add(item(type: "login", title: "Staging server panel", tags: ["admin", "servers"], vault: work, icon: icon("server.rack", 0.35, 0.40, 0.50),
        fields: ["username": text("root-demo"), "password": text("test-only staging"), "urls": urls([("http://192.0.2.10:8080/admin", "website")])]),
        days: 7, in: section, "Staging server panel: http address with a port")
    try await add(item(type: "login", title: "Team Chat", tags: ["team"], vault: work,
        fields: ["username": text("demo@work.example.com"), "password": text("test-only chat"), "urls": urls([("https://chat.work.example.com", "website")])]),
        days: 4, in: section, "Team Chat")
    try await add(item(type: "login", title: "Payroll", tags: ["finance"], vault: work, icon: icon("briefcase", 0.55, 0.36, 0.05),
        fields: ["username": text("E-00042"), "password": text("test-only payroll"), "urls": urls([("https://payroll.work.example.com", "website")])]),
        days: 200, in: section, "Payroll: icon")
    try await add(item(type: "note", title: "On-call checklist", tags: ["team", "servers"], notes: "1. Breathe.\n2. Read the (fake) alert.\n3. Call nobody: this is a demo.", vault: work),
        days: 9, in: section, "On-call checklist: note")

    section = "Family"
    try await add(item(type: "login", title: "Home Wi-Fi", tags: ["home"], favorite: true, notes: "Router at http://192.0.2.1. Fake.", vault: family, icon: icon("wifi", 0.05, 0.42, 0.76),
        fields: ["password": text("test-only wifi password 5!")]), days: 100, in: section, "Home Wi-Fi: favourite, icon, password without a username")
    try await add(item(type: "login", title: "Example Streaming", tags: ["fun", "home"], vault: family, icon: icon("play.tv", 0.78, 0.16, 0.20),
        fields: ["username": text("family@example.test"), "password": text("test-only streaming"), "urls": urls([("https://stream.example.com", "website")])]),
        days: 11, in: section, "Example Streaming: icon")
    try await add(item(type: "note", title: "Alarm instructions", tags: ["home"], notes: "Fake code: 0000. The panel is behind the imaginary door.", vault: family),
        days: 150, in: section, "Alarm instructions: note")

    section = "Travel"
    try await add(item(type: "login", title: "Example Airline", tags: ["travel"], vault: travel, icon: icon("airplane", 0.09, 0.42, 0.78),
        custom: [("Frequent flyer", "text", "DEMO 000 111")],
        fields: ["username": text("DEMO/USER"), "password": text("test-only airline"), "urls": urls([("https://air.example.com", "website")])]),
        days: 25, in: section, "Example Airline: icon")
    try await add(item(type: "note", title: "Packing list", tags: ["travel"], notes: "Socks\nCharger\nA test-only passport (not real)", vault: travel),
        days: 26, in: section, "Packing list: note")

    // SSH keys: throwaway, generated now, deleted right after import.
    #if os(macOS)
    let tools = CoreTools()
    let keys: [(type: String, bits: String?, title: String, vault: String?, offered: Bool)] = [
        ("ed25519", nil, "Demo laptop", nil, true), ("ed25519", nil, "Demo build server", work, true),
        ("ed25519", nil, "Not offered to ssh", nil, false), ("rsa", "2048", "Demo legacy host", work, false),
    ]
    for key in keys {
        let pem = try throwawayKey(type: key.type, bits: key.bits, comment: "demo@example.test")
        guard case .object(var fields) = try tools.importSSH(pem: SecretBytes(utf8: pem), passphrase: SecretBytes(utf8: "")) else {
            throw UrkeyError.invalid("ssh import")
        }
        fields["agent"] = .object(["enabled": .bool(key.offered)])
        try await add(item(type: "ssh_key", title: key.title, tags: ["ssh"], vault: key.vault, fields: fields), days: 14, in: "SSH keys",
            "\(key.title): \(key.type)\(key.vault == nil ? "" : ", in Work")\(key.offered ? ", offered to ssh" : "")")
    }
    #endif

    // Everything must reach the server.
    guard case .synced(let counts, _) = await session.sync() else { Issue.record("sync did not finish"); return }
    #expect(counts.pending == 0 && counts.failed == 0)
    #expect(try await session.core.listItems().count == created.count)
    #expect(try await session.core.listVaults().count == 4)

    // Settings › Devices: two more that are signed in, and one that was removed.
    func signIn(_ name: String, _ platform: String) async throws -> VaultSession {
        try await AccountService(environment: environment(platform: platform)).signIn(
            email: email, password: SecretBytes(utf8: password), secretKeyText: SecretBytes(utf8: secretKeyText), deviceName: name)
    }
    let phone = try await signIn("Demo iPhone", "ios-app")
    _ = try await signIn("Demo iPad", "ios-app")
    try await session.revokeDevice(try await signIn("Old laptop", "macos-app").profile.deviceId)
    #expect(try await session.devices().count == 4)

    // What someone who signs in now gets: everything above, readable.
    _ = await phone.sync()
    let seen = try await phone.core.listItems()
    #expect(seen.count == created.count)
    #if os(macOS)
    #expect(seen.filter { $0.iconPng != nil }.count == 10)
    #endif
    #expect(Set(seen.map(\.vaultId)).count == 4)   // Personal (none), Work, Family, Travel
    var codes = 0
    for entry in seen where entry.hasTotp { _ = try await phone.core.totp(entry.id, at: Date()); codes += 1 }
    #expect(codes == 6)
    let bank = try #require(seen.first { $0.title == "Example Bank" })
    #expect(try await phone.core.reveal(bank.id, .passwordHistory(2)) == "test-only bank 1")
    let kinds = Set(try await phone.core.events().map(\.event.kind))
    #expect(kinds.isSuperset(of: ["device_enrolled", "device_revoked", "password_changed", "secret_key_rotated", "recovery_key_rotated"]))

    var list = ""
    for (index, entry) in created.enumerated() {
        if index == 0 || created[index - 1].section != entry.section { list += "\n\(entry.section)\n" }
        list += "  - \(entry.label)\n"
    }
    let file = """
    FAKE TEST ACCOUNT — local dev only
    Made-up data on a local server. Never put real credentials in it. Generated by scripts/apple.sh seed.

    Server:        \(origin)
    Email:         \(email)
    Master password: \(password)
    Secret Key:    \(secretKeyText)
    Recovery Key:  \(recoveryKeyText)

    \(created.count) items in 5 vaults: Personal, Work, Family, Travel and Empty vault.
    \(list)
    Settings
      - Devices: Demo MacBook, Demo iPhone, Demo iPad, Old laptop (removed), and yours
      - Activity: password, Secret Key and Recovery Key changed, devices added and removed

    Not in the data, because it happens on your own device: "Needs attention" (two versions of one item)
      1. Sign in with UrKey Dev and wait until it has synced. Stop the server.
      2. Change an item in UrKey Dev, save, and quit UrKey Dev.
      3. scripts/dev.sh dev, sign in at http://localhost:5173 and change the same item there.
      4. Open UrKey Dev again and unlock it.
    """
    try file.appending("\n").write(toFile: out, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: out)
}

}
