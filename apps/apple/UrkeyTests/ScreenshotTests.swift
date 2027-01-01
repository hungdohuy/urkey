#if os(macOS)
import AppKit
import LocalAuthenticationEmbeddedUI
import SwiftUI
import Testing
@testable import Urkey
@testable import UrkeyAppModel
@testable import UrkeyKit

// Renders each screen offscreen to a PNG (light and dark) so the UI can be looked at without Screen
// Recording or UI-automation permission. Runs only when URKEY_SCREENSHOT_DIR is set; the hosted app
// is sandboxed, so the images land in its container (the path is printed in the test's issue
// message). Test data only: the kit shown is made up.

private let outputDirectory = ProcessInfo.processInfo.environment["URKEY_SCREENSHOT_DIR"]

/// Enough of a session for the models to be built; the screens under test never call it.
final class StubSession: VaultSessionProviding, @unchecked Sendable {
    let stubData: any VaultData
    private let onlyDevice: Bool
    let isDeviceOnly: Bool
    init(data: any VaultData = StubData(), onlyDevice: Bool = false, isDeviceOnly: Bool = false) {
        stubData = data
        self.onlyDevice = onlyDevice
        self.isDeviceOnly = isDeviceOnly
    }
    func backupAdvice() async -> BackupAdvice { isDeviceOnly ? .neverBackedUp : .none }
    var data: any VaultData { stubData }
    var profile: Profile { get async { Profile(accountId: "A", email: "alice@example.test", deviceId: "D", deviceName: "Mac", apiOrigin: "http://localhost:8787") } }
    var isUnlocked: Bool { get async { false } }
    func unlock(password: SecretBytes) async throws {}
    func lock() async {}
    var hasPasswordSession: Bool { get async { false } }
    func unlockWithBiometrics() async throws -> BiometricUnlockOutcome { .passwordNeeded }
    /// Offers Touch ID; the sensor then waits until the dialog closes.
    var hasWaitingSensor = false
    func biometricOption() async -> BiometricKind? { hasWaitingSensor ? .touchID : nil }
    func unlockWithBiometrics(on surface: BiometricSurface) async throws -> BiometricUnlockOutcome {
        while !surface.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
        return .cancelled
    }
    func biometricStatus() async -> BiometricStatus { BiometricStatus(availability: .notInThisBuild, isOn: false) }
    func enableBiometricUnlock(password: SecretBytes) async throws {}
    func disableBiometricUnlock() async throws {}
    func reauthenticate(password: SecretBytes) async throws {}
    func confirmKit() async throws {}
    func sync() async -> SyncOutcome { .coalesced }
    func handleRevoked() async -> Int { 0 }
    func exportUnsyncedChanges(password: SecretBytes) async throws -> String { "" }
    func removeLocalAccount() async throws {}
    func signOut() async throws {}
    func enterNewSecretKey(_ text: SecretBytes) async throws {}
    func reregister() async throws {}
    func changePassword(current: SecretBytes, new: SecretBytes) async throws -> KeyChangeResult { .applied }
    func rotateSecretKey(password: SecretBytes) async throws -> (result: KeyChangeResult, secretKeyText: String) { (.applied, "") }
    func replaceRecoveryKey() async throws -> (result: KeyChangeResult, recoveryKeyText: String) { (.applied, "") }
    func rotateVaultKey(password: SecretBytes) async throws -> (result: KeyChangeResult, recoveryKeyText: String) { (.applied, "") }
    func devices() async throws -> [DeviceRecord] {
        if onlyDevice {
            return [DeviceRecord(deviceId: "D", name: "Alice's MacBook", platform: "macos-app", clientVersion: "0.1.0", createdAt: 1_700_000_000_000, lastSeenAt: 1_795_000_000_000, revokedAt: nil)]
        }
        return [DeviceRecord(deviceId: "D", name: "Alice's MacBook", platform: "macos-app", clientVersion: "0.1.0", createdAt: 1_700_000_000_000, lastSeenAt: 1_795_000_000_000, revokedAt: nil),
         DeviceRecord(deviceId: "W", name: "Chrome on Windows", platform: "web", clientVersion: "0.1.0", createdAt: 1_700_000_000_000, lastSeenAt: 1_790_000_000_000, revokedAt: nil),
         DeviceRecord(deviceId: "O", name: "Old iPad", platform: "web", clientVersion: "0.1.0", createdAt: 1_690_000_000_000, lastSeenAt: 1_700_000_000_000, revokedAt: 1_710_000_000_000)]
    }
    func revokeDevice(_ deviceId: String) async throws {}
    func renameDevice(_ deviceId: String, to name: String) async throws {}
    func exportVault() async throws -> String { "" }
    func restoreExport(file: String, password: SecretBytes, secretKeyText: SecretBytes) async throws -> Int { 0 }
    func sshAgent(_ setup: SSHAgentSetup) -> (any SSHAgentControlling)? { StubAgent() }
}

private struct StubAgent: SSHAgentControlling {
    var identityAgentLine: String { "IdentityAgent \"/Users/alice/Library/Containers/dev.urkey.app/Data/Library/urkey-agent.sock\"" }
    var isRunning: Bool { true }
    func start() async throws -> Int { 2 }
    func reloadKeys() async throws -> Int { 2 }
    func stop() async {}
    func keys() -> [SSHKeyInfo] {
        [SSHKeyInfo(title: "Build server", fingerprint: "SHA256:D+NRn8Pd/laiBPIXh/dquJAKj4yVvBakWzw69fF4Tk4", settings: .default)]
    }
    func update(_ settings: SSHKeySettings, forFingerprint fingerprint: String) throws {}
    func listen() throws {}
    func suspend() async {}
    func approvedApplications() -> [SSHApprovedApplication] {
        [SSHApprovedApplication(application: stubTerminal, keys: nil)]
    }
    func updateApprovedApplications(_ change: (inout [SSHApprovedApplication]) -> Void) throws {}
}

private let stubTerminal = SSHApplication(
    name: "Terminal", path: "/System/Applications/Utilities/Terminal.app", identity: .apple("com.apple.Terminal"))

private struct StubPrompt: SSHPrompter {
    func ask(_ request: SSHRequest) async -> SSHReply { .deny }
}

/// The sensor just waits: no real Touch ID question in a test.
private struct WaitingSensor: PresenceCheck {
    func verify(reason: String, on surface: BiometricSurface) async -> PresenceResult {
        try? await Task.sleep(for: .seconds(600))
        return .notPassed
    }
}

/// Keeps the model of the unlock dialog, which the test draws itself.
@MainActor
private final class HeldUnlock: SSHUnlockPresenting {
    var model: SSHUnlockModel?
    let canPresent = true
    func present(_ model: SSHUnlockModel) { self.model = model }
    func dismiss() { model = nil }
}

/// Draws the view with AppKit's own view hierarchy (an offscreen window), so text fields, secure
/// fields and buttons render as real controls; `ImageRenderer` would draw placeholders for them.
/// A small made-up vault for the screenshots.
final class StubData: VaultData, @unchecked Sendable {
    private let isEmpty: Bool
    private let loginsOnly: Bool
    init(empty: Bool = false, loginsOnly: Bool = false) { isEmpty = empty; self.loginsOnly = loginsOnly }
    /// More tags than the sidebar shows.
    var hasManyTags = false
    private var items: [ItemSummary] {
        var items = isEmpty ? [] : loginsOnly ? Self.items.filter { $0.type == "login" } : Self.items
        if hasManyTags { items[0].tags = (1...16).map { "tag \($0)" } + ["a longer tag that does not fit"] }
        return items
    }
    private static let items: [ItemSummary] = [
        ItemSummary(id: "1", type: "login", title: "Bank of Example", subtitle: "alice", favorite: true, tags: ["finance"], pending: false, conflict: false, editable: true, hasTotp: false, host: "bank.example.com", updatedAt: "2026-11-20T10:00:00Z"),
        ItemSummary(id: "2", type: "login", title: "GitHub", subtitle: "alice@example.test", favorite: false, tags: ["work"], pending: true, conflict: false, editable: true, hasTotp: true, host: "github.com", updatedAt: "2026-11-21T10:00:00Z", vaultId: "work"),
        ItemSummary(id: "3", type: "note", title: "Wi-Fi at home", subtitle: "Router admin and guest network", favorite: false, tags: [], pending: false, conflict: false, editable: true, hasTotp: false, host: "", updatedAt: "2026-11-10T10:00:00Z"),
        ItemSummary(id: "4", type: "ssh_key", title: "Build server", subtitle: "ssh-ed25519 · SHA256:D+NRn8Pd/laiBPIXh", favorite: false, tags: ["work"], pending: false, conflict: false, editable: true, hasTotp: false, host: "", updatedAt: "2026-11-05T10:00:00Z", vaultId: "work"),
        ItemSummary(id: "5", type: "login", title: "Old forum", subtitle: "alice", favorite: false, tags: [], pending: false, conflict: true, editable: true, hasTotp: false, host: "forum.example.org", updatedAt: "2026-10-01T10:00:00Z"),
    ]

    func listItems() async throws -> [ItemSummary] { items }
    func listVaults() async throws -> [ItemVault] { isEmpty ? [] : [ItemVault(id: "family", name: "Family"), ItemVault(id: "work", name: "Work")] }
    func saveVault(id: String?, name: String, now: Date) async throws -> String { id ?? "new" }
    func deleteVault(_ id: String) async throws {}
    func move(_ id: String, toVault vault: String?, now: Date) async throws {}
    func search(_ query: String) async throws -> [String] { query.contains("zz") ? [] : items.map(\.id) }
    func item(_ id: String) async throws -> ItemDetail {
        let found = Self.items.first { $0.id == id }!
        var fields: [String: JSONValue] = [:]
        if found.type == "login" {
            fields = ["username": .string(found.subtitle), "password": .null, "has_password": .bool(true),
                      "urls": .array([.object(["url": .string("https://\(found.host)/account/login"), "label": .string("website")])])]
            if found.hasTotp { fields["totp"] = .object(["secret": .null, "algorithm": .string("SHA1"), "digits": .number(6), "period": .number(30)]) }
        } else if found.type == "ssh_key" {
            fields = ["key_type": .string("ssh-ed25519"), "fingerprint": .string("SHA256:D+NRn8Pd/laiBPIXh/dquJAKj4yVvBakWzw69fF4Tk4"),
                      "public_key": .string("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLEEXAMPLEEXAMPLEEXAMPLEEXAMPLE0000"), "private_key": .null, "has_private_key": .bool(true)]
        }
        return ItemDetail(id: id, type: found.type, title: found.title, editable: true,
                          notes: found.type == "note" ? "Router admin: 192.168.1.1\nGuest network changes every month." : found.id == "1" ? "Security answer is on the paper in the safe." : nil,
                          tags: found.tags, favorite: found.favorite, fields: .object(fields),
                          createdAt: "2026-03-02T09:30:00Z", updatedAt: found.updatedAt)
    }
    func itemForEdit(_ id: String) async throws -> EditableItem {
        let found = Self.items.first { $0.id == id }!
        var fields: [String: JSONValue] = ["username": .string(found.subtitle), "password": .string("test-only-pw"),
                                           "urls": .array([.object(["url": .string("https://\(found.host)"), "label": .string("website")])])]
        if found.type != "login" { fields = [:] }
        if found.hasTotp { fields["totp"] = .object(["secret": .string("JBSWY3DPEHPK3PXP"), "algorithm": .string("SHA1"), "digits": .number(6), "period": .number(30)]) }
        return EditableItem(document: .object(["schema": .number(1), "type": .string(found.type), "title": .string(found.title),
            "notes": .string(found.id == "1" ? "Security answer is on the paper in the safe." : ""),
            "vault_id": found.vaultId.map(JSONValue.string) ?? .null,
            "tags": .array(found.tags.map(JSONValue.string)), "fields": .object(fields)]))
    }
    func reveal(_ id: String, _ field: ConcealedField) async throws -> String { "test-only-Pw-8f3k2" }
    func save(id: String?, item: EditableItem, now: Date) async throws -> String { id ?? "new" }
    func delete(_ id: String) async throws {}
    func totp(_ id: String, at date: Date) async throws -> TotpCode { TotpCode(code: "492039", secondsRemaining: 22, period: 30) }
    func status() async throws -> SyncCounts { SyncCounts(pending: 1, conflicts: 1, quarantined: 0, failed: 0, rollback: false, unreadEvents: 0) }
    func conflicts() async throws -> [ConflictSummary] { isEmpty ? [] : [ConflictSummary(id: "5", reason: "edited_elsewhere")] }
    func openConflict(_ id: String) async throws -> ConflictDetail {
        ConflictDetail(
            server: .object(["title": .string("Old forum"), "fields": .object(["username": .string("alice"), "has_password": .bool(true), "urls": .array([.object(["url": .string("https://forum.example.org")])])])]),
            local: .object(["title": .string("Old forum (work)"), "fields": .object(["username": .string("alice.w"), "has_password": .bool(true), "urls": .array([.object(["url": .string("https://forum.example.org")])])])]),
            reason: "edited_elsewhere")
    }
    func resolveConflict(_ id: String, _ choice: ConflictChoice) async throws {}
    func events() async throws -> [SecurityEvent] {
        if isEmpty { return [] }
        return [SecurityEvent(seq: 3, event: .init(kind: "password_changed", deviceId: nil, createdAt: 1_795_000_000_000), acknowledged: false),
         SecurityEvent(seq: 2, event: .init(kind: "device_enrolled", deviceId: nil, createdAt: 1_790_000_000_000), acknowledged: true)]
    }
    func acknowledgeEvent(_ seq: UInt64) async throws {}
    func credentialIdentities() async throws -> [CredentialIdentity] { [] }
}

/// A made-up website icon: a full blue square, or a disc on nothing.
private func testIcon(square: Bool) -> String {
    let context = CGContext(
        data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 0.1, green: 0.4, blue: 0.9, alpha: 1)
    let all = CGRect(x: 0, y: 0, width: 64, height: 64)
    if square { context.fill(all) } else { context.fillEllipse(in: all) }
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.base64EncodedString()
}

/// Apple draws its fingerprint only in a window on screen: a stand-in symbol, exactly where and as large as its view is.
@MainActor
private func drawTouchID(of host: NSView, into rep: NSBitmapImageRep) {
    func find(_ view: NSView) -> LAAuthenticationView? {
        (view as? LAAuthenticationView) ?? view.subviews.lazy.compactMap(find).first
    }
    guard let view = find(host), let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
    let style = NSImage.SymbolConfiguration(pointSize: view.bounds.height * 0.875, weight: .regular).applying(.init(paletteColors: [.systemPink]))
    guard let symbol = NSImage(systemSymbolName: "touchid", accessibilityDescription: nil)?.withSymbolConfiguration(style) else { return }
    let frame = view.convert(view.bounds, to: host)
    let bottom = host.isFlipped ? host.bounds.height - frame.maxY : frame.minY
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    symbol.draw(in: NSRect(
        x: frame.midX - symbol.size.width / 2, y: bottom + (frame.height - symbol.size.height) / 2,
        width: symbol.size.width, height: symbol.size.height))
    NSGraphicsContext.restoreGraphicsState()
}

@MainActor
private func render<V: View>(_ view: V, named name: String, appearance: NSAppearance.Name, size: NSSize = NSSize(width: 560, height: 700), into directory: URL) throws {
    let dark = appearance == .darkAqua
    let framed = ZStack {
        Theme.surface0
        view
    }
    .environment(\.colorScheme, dark ? .dark : .light)

    let host = NSHostingView(rootView: framed)
    host.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: appearance)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    host.display()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
    host.cacheDisplay(in: host.bounds, to: rep)
    drawTouchID(of: host, into: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    let file = "\(name)-\(dark ? "dark" : "light").png"
    try png.write(to: directory.appendingPathComponent(file))
    // `scripts/apple.sh shots` takes the images from the test result: macOS does not let another
    // program read this app's container.
    Attachment.record(png, named: file)
}

@Test(.enabled(if: outputDirectory != nil, "set URKEY_SCREENSHOT_DIR"))
@MainActor func everyScreenRendersInLightAndDark() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("urkey-screens", isDirectory: true)
    try? FileManager.default.removeItem(at: directory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    let environment = UrkeyEnvironment(
        secrets: InMemorySecretStore(), vault: InMemoryVaultStore(), transport: FakeTransport(),
        apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true)
    let app = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(pasteboard: NSPasteboardAdapter(pasteboard: NSPasteboard(name: .init("dev.urkey.shots.\(UUID().uuidString)"))), clock: ContinuousClock()))

    let onboarding = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    let create = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    create.go(to: .create)
    create.email = "alice@example.test"
    // ADR 0027 §4: the create form opened from "Use a setup code" (servers have no sign-up).
    let setupCode = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    setupCode.startCreate(withSetupCode: true)
    setupCode.email = "alice@example.test"
    let signIn = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    signIn.go(to: .signIn)
    signIn.secretKeyText = "UK1-TYPING"
    // The server field with an address it can't use.
    let badServer = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    badServer.go(to: .signIn)
    badServer.usesOwnServer = true
    badServer.server = "http://vault.example.test"
    await badServer.checkServer()
    let recoverKey = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    recoverKey.go(to: .recoverKey)
    let lock = LockModel(app: app)
    let kit = KitModel(
        app: app, session: StubSession(),
        kit: EmergencyKit(secretKeyText: "UK1-000G40-R40M3-0E209-185GR-38E1W6", recoveryKeyText: "UKR1-000G-40R4-0M30-E209-185G-R38E-1W81-24GK-2GAH-C5RR-34D1-P70X-3RFG2"))

    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        try render(WelcomeView(model: onboarding), named: "01-welcome", appearance: appearance, into: directory)
        try render(WelcomeView(model: create), named: "02-create", appearance: appearance, into: directory)
        try render(WelcomeView(model: setupCode), named: "02b-create-setup-code", appearance: appearance, into: directory)
        try render(WelcomeView(model: signIn), named: "03-signin", appearance: appearance, into: directory)
        try render(WelcomeView(model: badServer), named: "03b-signin-bad-server", appearance: appearance, into: directory)
        try render(WelcomeView(model: recoverKey), named: "04-recover", appearance: appearance, into: directory)
        try render(EmergencyKitView(model: kit), named: "05-kit", appearance: appearance, into: directory)
        await lock.prepare()
        try render(LockView(model: lock), named: "06-lock", appearance: appearance, into: directory)
        try render(RevokedView(pending: 3).environment(app), named: "07-revoked", appearance: appearance, into: directory)
    }
    // The unlocked app, with a made-up vault.
    let vaultApp = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(pasteboard: NSPasteboardAdapter(pasteboard: NSPasteboard(name: .init("dev.urkey.shots.\(UUID().uuidString)"))), clock: ContinuousClock()))
    let sshSettings = InMemorySSHSettingsStore()
    vaultApp.sshAgentSetup = SSHAgentSetup(
        policy: SSHConfirmPolicy(settings: sshSettings, prompter: StubPrompt(), clock: ContinuousClock()),
        settings: sshSettings, namer: nil, applications: MacApplicationIdentifier(), socket: URL(fileURLWithPath: "/tmp/unused.sock"))
    let vaultSession = StubSession()
    await vaultApp.completeSignIn(session: vaultSession)
    let sshModel = SSHAgentSettingsModel(app: vaultApp)
    let securityModel = SettingsModel(app: vaultApp)
    await securityModel?.refreshBiometrics()
    var sshRequest = SSHRequest(
        title: "Build server", fingerprint: "SHA256:D+NRn8Pd/laiBPIXh/dquJAKj4yVvBakWzw69fF4Tk4", pid: 4242, program: "/usr/bin/ssh",
        application: stubTerminal, forwarded: false, destinationFingerprint: "SHA256:uNiVztksCsDhcc0u9e8BrjJ1x0f3vXvYkZ4m0qkT1aA")
    sshRequest.offersApproval = true
    var forwardedRequest = sshRequest
    forwardedRequest.forwarded = true
    forwardedRequest.offersApproval = false
    var touchRequest = sshRequest
    touchRequest.requiresTouchID = true
    func promptView(_ request: SSHRequest) -> SSHPromptView {
        SSHPromptView(model: SSHPromptModel(request: request, presence: WaitingSensor()) { _ in })
    }
    let alwaysModel = SSHPromptModel(request: touchRequest, presence: WaitingSensor()) { _ in }
    alwaysModel.allowsAlways = true
    let big = NSSize(width: 1000, height: 640)
    let vault = try #require(vaultApp.vault)
    // The menu bar popover (docs/ux/menu-bar-quick-access.md), unlocked with a feedback line.
    let menuBar = MenuBarModel(app: vaultApp, opener: WorkspaceURLOpener(), registrar: CarbonHotkeyRegistrar(), loginItem: InMemoryLoginItem())
    vaultApp.menuBar = menuBar
    await menuBar.popoverDidOpen()
    await menuBar.copyPassword("1")
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        vault.filter = .all   // also leaves the generator of the last round
        vault.closeDetail()
        try render(VaultView(vault: vault).environment(vaultApp), named: "07a-vault-overview", appearance: appearance, size: big, into: directory)
        (vaultSession.data as? StubData)?.hasManyTags = true
        await vault.reload()
        try render(VaultView(vault: vault).environment(vaultApp), named: "07b-vault-many-tags", appearance: appearance, size: big, into: directory)
        (vaultSession.data as? StubData)?.hasManyTags = false
        await vault.reload()
        // The middle row right after Copy: the field itself says so (design-principles.md §3.5).
        let copied = CopyMark()
        copied.show("Password copied · Clears in 30 s")
        let card = FieldCard {
            CardRow("Username") { Text(verbatim: "alice@example.test") } trailing: { CopyIconButton(label: "Copy username", id: "sample.1") { nil } }
            CardRow("Password", mark: copied) { Text("••••••••••") } trailing: { CopyIconButton(label: "Copy password", id: "sample.2") { nil } }
            CardRow("Website") { Text(verbatim: "https://example.test") }
        }
        try render(card.padding(24), named: "08a-copied-field", appearance: appearance, size: NSSize(width: 520, height: 260), into: directory)
        await vault.select("1")
        try render(VaultView(vault: vault).environment(vaultApp), named: "08-vault-list", appearance: appearance, size: big, into: directory)
        await vault.select("2")
        await vault.detail?.refreshTotp()
        try render(VaultView(vault: vault).environment(vaultApp), named: "09-vault-login-totp", appearance: appearance, size: big, into: directory)
        await vault.select("1")
        await vault.detail?.reveal(.password)
        try render(VaultView(vault: vault).environment(vaultApp), named: "10-vault-login-revealed", appearance: appearance, size: big, into: directory)
        await vault.select("3")
        try render(VaultView(vault: vault).environment(vaultApp), named: "11-vault-note", appearance: appearance, size: big, into: directory)
        await vault.select("4")
        try render(VaultView(vault: vault).environment(vaultApp), named: "12-vault-ssh", appearance: appearance, size: big, into: directory)
        await vault.edit("1")
        try render(VaultView(vault: vault).environment(vaultApp), named: "13-vault-editor", appearance: appearance, size: big, into: directory)
        vault.closeEditor()
        await vault.edit("2")
        try render(VaultView(vault: vault).environment(vaultApp), named: "13b-vault-editor-totp", appearance: appearance, size: big, into: directory)
        vault.closeEditor()
        vault.scope = .vault("work")
        try render(VaultView(vault: vault).environment(vaultApp), named: "12a-vault-work", appearance: appearance, size: big, into: directory)
        vault.scope = .all
        try render(VaultNameSheet(vault: vault, renaming: nil).environment(vaultApp), named: "12b-new-vault", appearance: appearance, size: NSSize(width: 400, height: 240), into: directory)
        try render(HStack(spacing: 24) {
            TypeTile(kind: .login, size: 96, iconPNG: testIcon(square: true))
            TypeTile(kind: .login, size: 96, iconPNG: testIcon(square: false))
            TypeTile(kind: .login, iconPNG: testIcon(square: true))
        }, named: "12c-icon-corners", appearance: appearance, size: NSSize(width: 340, height: 140), into: directory)
        await vault.edit("3")
        try render(VaultView(vault: vault).environment(vaultApp), named: "13c-vault-editor-note", appearance: appearance, size: big, into: directory)
        vault.closeEditor()
        await vault.edit("4")
        try render(VaultView(vault: vault).environment(vaultApp), named: "13d-vault-editor-ssh", appearance: appearance, size: big, into: directory)
        vault.closeEditor()
        await vault.select("1")
        await vault.detail?.reveal(.password)
        try render(VaultView(vault: vault).environment(vaultApp), named: "13e-vault-narrow", appearance: appearance, size: NSSize(width: 760, height: 640), into: directory)
        vault.closeEditor()
        vault.showGenerator()
        try render(VaultView(vault: vault).environment(vaultApp), named: "14a-generator-page", appearance: appearance, size: big, into: directory)
        let generator = vault.generatorModel()
        generator.generate()
        try render(GeneratorView(model: generator, onUse: {}).environment(vaultApp), named: "14-generator", appearance: appearance, size: NSSize(width: 360, height: 300), into: directory)
        let conflict = vault.conflictModel()
        await conflict.load()
        await conflict.open("5")
        try render(AttentionView(model: conflict, items: vault.items), named: "15-attention", appearance: appearance, size: NSSize(width: 800, height: 480), into: directory)
        try render(MenuBarPopover(model: menuBar, actions: MenuBarActions()).menuBarPanelShape().environment(vaultApp), named: "21g-menubar-blank", appearance: appearance, size: NSSize(width: 380, height: 180), into: directory)
        menuBar.query = "al"
        await menuBar.refresh()
        menuBar.moveSelection(by: 1)
        await menuBar.copyPassword("2")   // its row says so for 3 s
        try render(MenuBarPopover(model: menuBar, actions: MenuBarActions()).menuBarPanelShape().environment(vaultApp), named: "21-menubar-unlocked", appearance: appearance, size: NSSize(width: 380, height: 420), into: directory)
        try render(MenuBarPopover(model: menuBar, actions: MenuBarActions()).environment(vaultApp).environment(\.shownPanelTip, "Copy username (⌘U)"), named: "21b-menubar-tooltip", appearance: appearance, size: NSSize(width: 380, height: 420), into: directory)
        try render(MenuBarPopover(model: menuBar, actions: MenuBarActions()).environment(vaultApp).environment(\.shownPanelTip, "Quit UrKey (⌘Q)"), named: "21c-menubar-tooltip-bar", appearance: appearance, size: NSSize(width: 380, height: 420), into: directory)
        menuBar.query = ""
        await menuBar.refresh()
        try render(MenuBarPopover(model: menuBar, actions: MenuBarActions(), layout: QuickAccessLayout(isWide: true)).menuBarPanelShape(isWide: true).environment(vaultApp), named: "21f-quick-access-empty", appearance: appearance, size: NSSize(width: 680, height: 220), into: directory)
        menuBar.query = "al"
        await menuBar.refresh()
        menuBar.moveSelection(by: 1)
        try render(MenuBarPopover(model: menuBar, actions: MenuBarActions(), layout: QuickAccessLayout(isWide: true)).menuBarPanelShape(isWide: true).environment(vaultApp), named: "21e-quick-access", appearance: appearance, size: NSSize(width: 680, height: 460), into: directory)
        menuBar.query = ""
        await menuBar.refresh()
        menuBar.openGenerator()
        try render(MenuBarPopover(model: menuBar, actions: MenuBarActions()).environment(vaultApp).environment(\.shownPanelTip, "Back to search (Esc)"), named: "21d-menubar-tooltip-back", appearance: appearance, size: NSSize(width: 380, height: 340), into: directory)
        try render(MenuBarPopover(model: menuBar, actions: MenuBarActions()).environment(vaultApp), named: "21a-menubar-generator", appearance: appearance, size: NSSize(width: 380, height: 340), into: directory)
        menuBar.closeGenerator()
        let small = NSSize(width: 560, height: 460)
        try render(GeneralTab().environment(vaultApp), named: "16-settings-general", appearance: appearance, size: small, into: directory)
        try render(SecurityTab(model: securityModel).environment(vaultApp), named: "17-settings-security", appearance: appearance, size: small, into: directory)
        try render(DevicesTab().environment(vaultApp), named: "18-settings-devices", appearance: appearance, size: small, into: directory)
        try render(ActivityTab().environment(vaultApp), named: "19-settings-activity", appearance: appearance, size: small, into: directory)
        try render(AboutTab().environment(vaultApp), named: "20-settings-about", appearance: appearance, size: small, into: directory)
        try render(SSHTab(model: sshModel).environment(vaultApp), named: "34-settings-ssh", appearance: appearance, size: NSSize(width: 560, height: 860), into: directory)
        try render(promptView(sshRequest), named: "35-ssh-prompt", appearance: appearance, size: NSSize(width: 440, height: 430), into: directory)
        try render(promptView(forwardedRequest), named: "36-ssh-prompt-forwarded", appearance: appearance, size: NSSize(width: 440, height: 450), into: directory)
        try render(promptView(touchRequest), named: "36a-ssh-prompt-touch-id", appearance: appearance, size: NSSize(width: 440, height: 470), into: directory)
        try render(SSHPromptView(model: alwaysModel), named: "36b-ssh-prompt-touch-id-always", appearance: appearance, size: NSSize(width: 440, height: 520), into: directory)
    }
    // The same popover locked: no search, no rows.
    vaultApp.lock()
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        try render(MenuBarPopover(model: menuBar, actions: MenuBarActions()).environment(vaultApp), named: "22-menubar-locked", appearance: appearance, size: NSSize(width: 380, height: 380), into: directory)
    }
    // A program wants an SSH key while the vault is locked (ADR 0030): Touch ID or the password, in one dialog.
    vaultSession.hasWaitingSensor = true
    let held = HeldUnlock()
    vaultApp.sshUnlock.presenter = held
    let waiting = Task {
        await vaultApp.sshUnlock.unlock(for: SSHUnlockRequest(
            pid: 4242, program: "/usr/bin/ssh", application: stubTerminal, destinationFingerprint: sshRequest.destinationFingerprint))
    }
    while held.model == nil { try await Task.sleep(for: .milliseconds(5)) }
    let unlockModel = try #require(held.model)
    await unlockModel.appeared()
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        try render(SSHUnlockView(model: unlockModel), named: "36b-ssh-unlock", appearance: appearance, size: NSSize(width: 440, height: 440), into: directory)
    }
    unlockModel.cancel()
    _ = await waiting.value
    // Touch ID unlock is on: the fingerprint is the lock screen, and the menu bar panel.
    let fingerLock = LockModel(app: vaultApp)
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        await fingerLock.cameToFront()   // again: the first picture's view is gone, which stops the sensor
        try render(LockView(model: fingerLock).environment(\.controlActiveState, .key), named: "06a-lock-touch-id", appearance: appearance, into: directory)
    }
    await menuBar.popoverDidOpen()
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        try render(MenuBarPopover(model: menuBar, actions: MenuBarActions()).environment(vaultApp), named: "22a-menubar-touch-id", appearance: appearance, size: NSSize(width: 380, height: 340), into: directory)
    }
    menuBar.popoverDidClose()
    // Empty states: a new vault, and a search with no match (the illustrations, brand.md §5).
    let emptyApp = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(pasteboard: NSPasteboardAdapter(pasteboard: NSPasteboard(name: .init("dev.urkey.shots.\(UUID().uuidString)"))), clock: ContinuousClock()))
    await emptyApp.completeSignIn(session: StubSession(data: StubData(empty: true)))
    let emptyVault = try #require(emptyApp.vault)
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        try render(ItemListView(vault: emptyVault, selection: .constant(nil)).environment(emptyApp), named: "23-vault-empty", appearance: appearance, size: NSSize(width: 360, height: 520), into: directory)
        try? await vault.search("zzq")
        try render(ItemListView(vault: vault, selection: .constant(nil), initialQuery: "zzq").environment(vaultApp), named: "24-no-results", appearance: appearance, size: NSSize(width: 360, height: 520), into: directory)
        try? await vault.search("")
    }
    // A vault on this Mac only (ADR 0027 §7): setup, recovery, the backup reminder, settings and deletion.
    let hereApp = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(pasteboard: NSPasteboardAdapter(pasteboard: NSPasteboard(name: .init("dev.urkey.shots.\(UUID().uuidString)"))), clock: ContinuousClock()))
    let createHere = OnboardingModel(app: app, deviceName: "Alice's MacBook")
    createHere.go(to: .createDeviceOnly)
    let hereKit = KitModel(
        app: hereApp, session: StubSession(isDeviceOnly: true),
        kit: EmergencyKit(secretKeyText: "UK1-000G40-R40M3-0E209-185GR-38E1W6", recoveryKeyText: "UKR1-000G-40R4-0M30-E209-185G-R38E-1W81-24GK-2GAH-C5RR-34D1-P70X-3RFG2"))
    await hereApp.completeSignIn(session: StubSession(isDeviceOnly: true))
    let hereSecurity = SettingsModel(app: hereApp)
    await hereSecurity?.refreshBiometrics()
    let hereVault = try #require(hereApp.vault)
    let hereLock = LockModel(app: hereApp)
    hereLock.beginDeviceRecovery()
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        try render(WelcomeView(model: createHere), named: "37-this-mac-create", appearance: appearance, into: directory)
        try render(EmergencyKitView(model: hereKit), named: "38-this-mac-kit", appearance: appearance, into: directory)
        try render(LockView(model: hereLock), named: "39-this-mac-recovery", appearance: appearance, into: directory)
        try render(VaultView(vault: hereVault).environment(hereApp), named: "40-this-mac-vault", appearance: appearance, size: NSSize(width: 1100, height: 680), into: directory)
        try render(SecurityTab(model: hereSecurity).environment(hereApp), named: "41-this-mac-security", appearance: appearance, size: NSSize(width: 560, height: 760), into: directory)
        try render(DeleteVaultSheet { _ in }, named: "42-this-mac-delete", appearance: appearance, size: NSSize(width: 460, height: 320), into: directory)
        try render(AboutTab().environment(hereApp), named: "43-this-mac-about", appearance: appearance, size: NSSize(width: 560, height: 420), into: directory)
    }
    // More states with a picture (brand.md §5): offline / update popovers, all clear, throttled lock, select an item,
    // an empty type category, a single device, the empty menu bar, no security events.
    let loginsApp = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(pasteboard: NSPasteboardAdapter(pasteboard: NSPasteboard(name: .init("dev.urkey.shots.\(UUID().uuidString)"))), clock: ContinuousClock()))
    await loginsApp.completeSignIn(session: StubSession(data: StubData(loginsOnly: true)))
    let loginsVault = try #require(loginsApp.vault)
    loginsVault.filter = .type("ssh_key")
    let singleApp = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(pasteboard: NSPasteboardAdapter(pasteboard: NSPasteboard(name: .init("dev.urkey.shots.\(UUID().uuidString)"))), clock: ContinuousClock()))
    await singleApp.completeSignIn(session: StubSession(onlyDevice: true))
    let emptyMenuBar = MenuBarModel(app: emptyApp, opener: WorkspaceURLOpener(), registrar: CarbonHotkeyRegistrar(), loginItem: InMemoryLoginItem())
    emptyApp.menuBar = emptyMenuBar
    await emptyMenuBar.popoverDidOpen()
    // Before setup: the popover names the next step.
    let newApp = AppModel(
        accounts: LiveAccounts(environment: environment),
        clipboard: ClipboardService(pasteboard: NSPasteboardAdapter(pasteboard: NSPasteboard(name: .init("dev.urkey.shots.\(UUID().uuidString)"))), clock: ContinuousClock()))
    await newApp.launch()
    let newMenuBar = MenuBarModel(app: newApp, opener: WorkspaceURLOpener(), registrar: CarbonHotkeyRegistrar(), loginItem: InMemoryLoginItem())
    let allClear = emptyVault.conflictModel()
    await allClear.load()
    let throttled = LockModel(app: app)
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        try render(SyncStatusDetail(state: .offline(pending: 2)), named: "25-sync-offline", appearance: appearance, size: NSSize(width: 360, height: 300), into: directory)
        try render(SyncStatusDetail(state: .updateRequired), named: "26-sync-update", appearance: appearance, size: NSSize(width: 360, height: 300), into: directory)
        try render(AttentionView(model: allClear, items: []), named: "27-all-clear", appearance: appearance, size: NSSize(width: 800, height: 480), into: directory)
        await throttled.prepare()
        throttled.throttle.start(seconds: 150)
        try render(LockView(model: throttled), named: "28-lock-throttled", appearance: appearance, into: directory)
        try render(DetailPane(vault: emptyVault), named: "29-select-item", appearance: appearance, size: NSSize(width: 560, height: 420), into: directory)
        try render(ItemListView(vault: loginsVault, selection: .constant(nil)).environment(loginsApp), named: "30-type-empty", appearance: appearance, size: NSSize(width: 360, height: 420), into: directory)
        try render(DevicesTab().environment(singleApp), named: "31-devices-single", appearance: appearance, size: NSSize(width: 560, height: 360), into: directory)
        try render(MenuBarPopover(model: emptyMenuBar, actions: MenuBarActions()).environment(emptyApp), named: "32-menubar-empty", appearance: appearance, size: NSSize(width: 380, height: 300), into: directory)
        try render(MenuBarPopover(model: newMenuBar, actions: MenuBarActions()).environment(newApp), named: "44-menubar-setup", appearance: appearance, size: NSSize(width: 380, height: 380), into: directory)
        try render(ActivityTab().environment(emptyApp), named: "33-activity-empty", appearance: appearance, size: NSSize(width: 560, height: 360), into: directory)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 20 + 36 + 4 + 4 + 6 + 4 + 4 + 18 + 8 + 16 + 4 + 6 + 2 + 6)
}
#endif
