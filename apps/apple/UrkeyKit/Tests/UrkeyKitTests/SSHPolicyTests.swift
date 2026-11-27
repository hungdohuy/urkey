import Foundation
import Testing
import UrkeyCore
@testable import UrkeyKit

// The per-use SSH confirmation policy (R-SSH-5, R-SSH-7; ADR 0023). Fakes only, no UI, no crypto.

/// Answers from a script and records every request. `hang` waits until its task is cancelled.
private final class ScriptedPrompter: SSHPrompter, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [SSHAnswer]
    private var requests: [SSHRequest] = []
    private let hang: Bool
    init(_ answers: [SSHAnswer] = [], hang: Bool = false) {
        self.answers = answers
        self.hang = hang
    }
    var asked: [SSHRequest] { lock.withLock { requests } }
    func ask(_ request: SSHRequest) async -> SSHAnswer {
        lock.withLock { requests.append(request) }
        if hang {
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            return .deny
        }
        return lock.withLock { answers.isEmpty ? .deny : answers.removeFirst() }
    }
}

private final class FakePresence: PresenceCheck, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    let result: Bool
    init(_ result: Bool = true) { self.result = result }
    var count: Int { lock.withLock { calls } }
    func verify(reason: String) async -> Bool {
        lock.withLock { calls += 1 }
        return result
    }
}

private func request(_ fingerprint: String = "SHA256:aaa", program: String? = "/usr/bin/ssh") -> SSHRequest {
    SSHRequest(title: "deploy", fingerprint: fingerprint, pid: 100, program: program)
}

private struct Rig {
    let policy: SSHConfirmPolicy
    let prompter: ScriptedPrompter
    let presence: FakePresence
    let settings: InMemorySSHSettingsStore
    let clock: ManualClock
    init(_ answers: [SSHAnswer] = [], hang: Bool = false, presence: Bool = true) {
        prompter = ScriptedPrompter(answers, hang: hang)
        self.presence = FakePresence(presence)
        settings = InMemorySSHSettingsStore()
        clock = ManualClock()
        let manual = clock
        policy = SSHConfirmPolicy(
            settings: settings, prompter: prompter, presence: self.presence, clock: manual,
            elapsed: { manual.now.offset })
    }
}

/// Lets background tasks run (grant timers, started prompts) before the next assertion.
private func settle(until condition: @Sendable () async -> Bool) async {
    for _ in 0..<400 where !(await condition()) { try? await Task.sleep(for: .milliseconds(5)) }
}

@Test func aKeyIsConfirmedEachUseByDefault() async {
    let rig = Rig([.allow, .deny, .allow])
    #expect(await rig.policy.decide(request()))
    #expect(await rig.policy.decide(request()) == false, "the second use asks again and is denied")
    #expect(await rig.policy.decide(request()))
    #expect(rig.prompter.asked.count == 3)
    #expect(SSHKeySettings.default.confirmEachUse && !SSHKeySettings.default.requireTouchID)
}

@Test func confirmEachUseOffSignsWithoutAsking() async throws {
    let rig = Rig([])
    try rig.settings.set(SSHKeySettings(confirmEachUse: false), for: "SHA256:aaa")
    #expect(await rig.policy.decide(request()))
    #expect(rig.prompter.asked.isEmpty)
    #expect(await rig.policy.decide(request("SHA256:other")) == false, "another key keeps the default and is denied")
}

@Test func theRequestReachesThePromptUnchanged() async {
    let rig = Rig([.allow])
    let full = SSHRequest(
        title: "deploy", fingerprint: "SHA256:aaa", pid: 7, program: "/usr/bin/ssh", forwarded: true,
        destinationFingerprint: "SHA256:host")
    _ = await rig.policy.decide(full)
    #expect(rig.prompter.asked == [full])
}

@Test func allowForFiveMinutesCoversThatKeyAndProgramOnly() async {
    let rig = Rig([.allowForFiveMinutes, .deny, .deny])
    #expect(await rig.policy.decide(request()))
    #expect(await rig.policy.decide(request()), "same key and program: no prompt")
    #expect(rig.prompter.asked.count == 1)
    #expect(await rig.policy.decide(request(program: "/usr/bin/git")) == false, "another program asks")
    #expect(await rig.policy.decide(request("SHA256:bbb")) == false, "another key asks")
    #expect(rig.prompter.asked.count == 3)
}

@Test func withoutAKnownProgramFiveMinutesIsAPlainAllow() async {
    let rig = Rig([.allowForFiveMinutes, .deny])
    #expect(await rig.policy.decide(request(program: nil)))
    #expect(await rig.policy.grantCount == 0)
    #expect(await rig.policy.decide(request(program: nil)) == false, "asked again")
}

@Test func aGrantExpiresAfterFiveMinutes() async {
    let rig = Rig([.allowForFiveMinutes, .deny])
    _ = await rig.policy.decide(request())
    #expect(await rig.policy.grantCount == 1)
    rig.clock.advance(by: .seconds(299))
    #expect(await rig.policy.grantCount == 1, "still live at 299 s")
    #expect(await rig.policy.decide(request()), "and used without asking")
    rig.clock.advance(by: .seconds(1))
    #expect(await rig.policy.grantCount == 0)
    #expect(await rig.policy.decide(request()) == false, "asked again after expiry")
}

@Test func lockForgetsGrantsAndDeniesAPendingPrompt() async {
    let rig = Rig([.allowForFiveMinutes])
    _ = await rig.policy.decide(request())
    #expect(await rig.policy.grantCount == 1)
    await rig.policy.lock()
    #expect(await rig.policy.grantCount == 0)

    let hanging = Rig(hang: true)
    let pending = Task { await hanging.policy.decide(request()) }
    await settle { hanging.prompter.asked.count == 1 }
    await hanging.policy.lock()
    #expect(await pending.value == false)
}

/// A flag a background task sets when it finishes.
private final class Done: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

@Test func noAnswerWithinThirtySecondsIsADeny() async {
    let rig = Rig(hang: true)
    let done = Done()
    let pending = Task { () -> Bool in
        let allowed = await rig.policy.decide(request())
        done.set()
        return allowed
    }
    await settle { rig.prompter.asked.count == 1 }
    // Nothing is decided at 29 s.
    rig.clock.advance(by: .seconds(29))
    try? await Task.sleep(for: .milliseconds(50))
    #expect(!done.isSet)
    // The timeout sleeps on the manual clock; keep nudging it until the decision comes back.
    await settle { rig.clock.advance(by: .seconds(1)); return done.isSet }
    #expect(await pending.value == false)
}

@Test func touchIDIsAskedAfterAnAllowWhenTheKeyRequiresIt() async throws {
    let denied = Rig([.allow], presence: false)
    try denied.settings.set(SSHKeySettings(requireTouchID: true), for: "SHA256:aaa")
    #expect(await denied.policy.decide(request()) == false)
    #expect(denied.presence.count == 1)

    let passed = Rig([.allowForFiveMinutes, .deny], presence: true)
    try passed.settings.set(SSHKeySettings(requireTouchID: true), for: "SHA256:aaa")
    #expect(await passed.policy.decide(request()))
    #expect(passed.presence.count == 1)
    #expect(await passed.policy.decide(request()), "a live grant skips the prompt and Touch ID")
    #expect(passed.presence.count == 1)

    let refused = Rig([.deny], presence: true)
    try refused.settings.set(SSHKeySettings(requireTouchID: true), for: "SHA256:aaa")
    #expect(await refused.policy.decide(request()) == false)
    #expect(refused.presence.count == 0, "no Touch ID after a deny")

    let notRequired = Rig([.allow], presence: false)
    #expect(await notRequired.policy.decide(request()))
    #expect(notRequired.presence.count == 0)
}

// MARK: settings store

private func temporaryDirectory() throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("urkey-ssh-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Test func fileSettingsRoundTripPerKeyWithOwnerOnlyPermissions() throws {
    let dir = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = FileSSHSettingsStore(directory: dir)
    #expect(store.settings(for: "SHA256:aaa") == .default)
    try store.set(SSHKeySettings(confirmEachUse: false, requireTouchID: true), for: "SHA256:aaa")
    #expect(store.settings(for: "SHA256:bbb") == .default, "another key is untouched")
    let reopened = FileSSHSettingsStore(directory: dir)
    #expect(reopened.settings(for: "SHA256:aaa") == SSHKeySettings(confirmEachUse: false, requireTouchID: true))
    let attributes = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("ssh-agent.json").path)
    #expect((attributes[.posixPermissions] as? Int) == 0o600)
}

@Test func aDamagedOrNewerSettingsFileMeansTheSafeDefaults() throws {
    let dir = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("ssh-agent.json")
    try Data("not json".utf8).write(to: file)
    #expect(FileSSHSettingsStore(directory: dir).settings(for: "SHA256:aaa").confirmEachUse)
    try Data(#"{"version":99,"keys":{"SHA256:aaa":{"confirm_each_use":false,"require_touch_id":false}}}"#.utf8).write(to: file)
    #expect(FileSSHSettingsStore(directory: dir).settings(for: "SHA256:aaa").confirmEachUse, "unknown version is ignored")
}

// MARK: bridge and host

private struct FixedNamer: ProcessNamer {
    func programName(pid: UInt32) -> String? { pid == 100 ? "/usr/bin/ssh" : nil }
}

@Test func theBlockingCallbackBridgesToThePolicyOnAnotherThread() async throws {
    let rig = Rig([.allow, .deny])
    let bridge = ConfirmBridge(policy: rig.policy, namer: FixedNamer())
    let info = SshRequestInfo(title: "deploy", fingerprint: "SHA256:aaa", pid: 100, forwarded: true, destinationFingerprint: "SHA256:host")
    // Called from a plain thread, like the Rust connection thread.
    let results = await withCheckedContinuation { (c: CheckedContinuation<[Bool], Never>) in
        Thread.detachNewThread { c.resume(returning: [bridge.confirm(request: info), bridge.confirm(request: info)]) }
    }
    #expect(results == [true, false])
    let asked = try #require(rig.prompter.asked.first)
    #expect(asked.program == "/usr/bin/ssh" && asked.forwarded == true && asked.destinationFingerprint == "SHA256:host")
}

@Test func theHostRefusesToStartWhileTheVaultIsLocked() async throws {
    let rig = Rig([])
    let core = CoreActor(deviceId: "AAAAAAAAAAAAAAAAAAAAAA", store: InMemoryVaultStore())
    let socket = URL(fileURLWithPath: "/tmp/urkey-host-\(getpid()).sock")
    let host = SSHAgentHost(core: core, policy: rig.policy, socket: socket)
    await #expect(throws: UrkeyError.self) { try await host.start() }
    #expect(!host.isRunning && !FileManager.default.fileExists(atPath: socket.path))
    #expect(host.identityAgentLine == "IdentityAgent \"\(socket.path)\"")
    await host.stop()
}

@Test func aSocketPathThatIsTooLongIsRefusedPlainly() async throws {
    let rig = Rig([])
    let core = CoreActor(deviceId: "AAAAAAAAAAAAAAAAAAAAAA", store: InMemoryVaultStore())
    let long = URL(fileURLWithPath: "/tmp/" + String(repeating: "x", count: 120) + ".sock")
    let host = SSHAgentHost(core: core, policy: rig.policy, socket: long)
    await #expect(throws: UrkeyError.invalid("agent socket path too long")) { try await host.start() }
}

@Test func theAppAgentSocketIsNotTheCliAgentSocket() throws {
    let url = try VaultContainer.agentSocket()
    #expect(url.lastPathComponent == "urkey-agent.sock")
    #expect(url.lastPathComponent != "agent.sock", "not the CLI agent's file")
    #expect(url.deletingLastPathComponent().lastPathComponent == "Library")
    #if os(macOS)
    #expect(url.path.utf8.count <= 103, "fits sun_path on macOS")
    #endif
}
