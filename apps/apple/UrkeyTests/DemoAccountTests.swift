#if URKEY_DEV_APP && os(macOS)
import Foundation
import Testing
import UrkeyAppModel
import UrkeyKit
@testable import Urkey

// `scripts/apple.sh demo-test`: needs the seeded account and the local API. Fake data only, in a folder removed at the end.

@Test func onlyASeededAccountOnTheLocalApiIsADemoAccount() {
    func file(server: String = "http://localhost:8787", email: String = "demo-1@example.test") -> String {
        "FAKE\n\nServer:        \(server)\nEmail:         \(email)\nMaster password: test-only a b\nSecret Key:    test-only key\n"
    }
    #expect(DemoAccount(text: file())?.password == "test-only a b")
    #expect(DemoAccount(text: file(server: "https://api.example.com")) == nil)
    #expect(DemoAccount(text: file(email: "someone@example.com")) == nil)
    #expect(DemoAccount(text: "") == nil)
}

@Test @MainActor func theDemoAccountSignsInAndUnlocksByItself() async throws {
    let text = try #require(ProcessInfo.processInfo.environment["URKEY_DEMO_ACCOUNT_TEXT"], "run scripts/apple.sh demo-test")
    let demo = try #require(DemoAccount(text: text))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("urkey-demo-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let environment = UrkeyEnvironment(
        secrets: DemoSecretStore(directory: directory), vault: FileVaultStore(directory: directory), transport: URLSessionTransport(),
        apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", throttle: .inMemory())
    func start() async -> AppModel {
        let app = AppModel(
            accounts: LiveAccounts(environment: environment),
            clipboard: ClipboardService(
                pasteboard: NSPasteboardAdapter(pasteboard: .init(name: .init("dev.urkey.test.\(UUID().uuidString)"))), clock: ContinuousClock()))
        await app.launch()
        return app
    }
    let first = await start()
    #expect(first.phase == .welcome)
    await demo.open(in: first)
    #expect(first.phase == .unlocked)
    for _ in 0..<100 where first.vault?.items.isEmpty != false { try await Task.sleep(for: .milliseconds(100)) }   // the first sync
    #expect(first.vault?.items.isEmpty == false)

    first.lock()
    await first.waitForLock()
    let second = await start()
    #expect(second.phase == .locked(nil))
    await demo.open(in: second)
    #expect(second.phase == .unlocked)

    try await second.removeLocalAccount()
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("fake-") }.isEmpty)
}
#endif
