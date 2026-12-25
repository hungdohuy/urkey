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

// MARK: pre-approved applications (R-SSH-8, ADR 0028)

private let terminal = SSHApplication(name: "Terminal", path: "/System/Applications/Utilities/Terminal.app", identity: .apple("com.apple.Terminal"))
private let editor = SSHApplication(name: "Editor", path: "/Applications/Editor.app", identity: .team("TEAM123456", "com.example.editor"))

private func appRequest(
    _ application: SSHApplication? = terminal, key: String = "SHA256:aaa", program: String? = "/usr/bin/ssh", forwarded: Bool? = false
) -> SSHRequest {
    SSHRequest(title: "deploy", fingerprint: key, pid: 100, program: program, application: application, forwarded: forwarded)
}

@Test func alwaysAllowIsRememberedForThatApplicationAndKeyOnly() async {
    let rig = Rig([.alwaysAllowApplication, .deny, .deny, .deny])
    #expect(await rig.policy.decide(appRequest()))
    #expect(rig.prompter.asked.first?.offersApproval == true)
    #expect(await rig.policy.decide(appRequest()), "no second prompt")
    #expect(await rig.policy.decide(appRequest(program: "/usr/bin/ssh-keygen", forwarded: nil)), "another program from the same application")
    #expect(rig.prompter.asked.count == 1)
    #expect(await rig.policy.decide(appRequest(editor)) == false, "another application asks")
    #expect(await rig.policy.decide(appRequest(key: "SHA256:bbb")) == false, "another key asks")
    #expect(await rig.policy.decide(appRequest(nil)) == false, "an application that could not be verified asks")
    #expect(rig.prompter.asked.count == 4)
}

@Test func anApprovalSurvivesALockUnlikeAFiveMinuteGrant() async {
    let rig = Rig([.alwaysAllowApplication])
    #expect(await rig.policy.decide(appRequest()))
    await rig.policy.lock()
    #expect(await rig.policy.decide(appRequest()))
    #expect(rig.prompter.asked.count == 1)
}

@Test func theSameNameWithAnotherSignatureIsNotApproved() async {
    let rig = Rig([.alwaysAllowApplication, .deny, .deny])
    #expect(await rig.policy.decide(appRequest()))
    var fake = terminal
    fake.identity = .build("00ff", "com.apple.Terminal")
    #expect(await rig.policy.decide(appRequest(fake)) == false)
    fake.identity = .team("TEAM123456", "com.apple.Terminal")
    #expect(await rig.policy.decide(appRequest(fake)) == false)
}

@Test func forwardedOrUnannouncedSshRequestsAlwaysAsk() async throws {
    let rig = Rig([.alwaysAllowApplication, .alwaysAllowApplication, .deny])
    try rig.settings.updateApprovedApplications { $0 = [SSHApprovedApplication(application: terminal, keys: nil)] }
    #expect(await rig.policy.decide(appRequest()), "approved")
    #expect(rig.prompter.asked.isEmpty)
    _ = await rig.policy.decide(appRequest(forwarded: true))
    _ = await rig.policy.decide(appRequest(forwarded: nil))
    _ = await rig.policy.decide(appRequest(program: nil))
    #expect(rig.prompter.asked.count == 3, "forwarded, silent ssh and unknown program each ask")
    #expect(rig.prompter.asked.allSatisfy { !$0.offersApproval })

    let fresh = Rig([.alwaysAllowApplication])
    #expect(await fresh.policy.decide(appRequest(forwarded: true)), "allowed once")
    #expect(fresh.settings.approvedApplications().isEmpty, "a forwarded request can never create an approval")
}

@Test func aKeyThatRequiresTouchIDIsNeverPreApproved() async throws {
    let rig = Rig([.alwaysAllowApplication, .deny])
    try rig.settings.set(SSHKeySettings(requireTouchID: true), for: "SHA256:aaa")
    #expect(await rig.policy.decide(appRequest()))
    #expect(rig.presence.count == 1 && rig.settings.approvedApplications().isEmpty)
    try rig.settings.updateApprovedApplications { $0 = [SSHApprovedApplication(application: terminal, keys: nil)] }
    #expect(await rig.policy.decide(appRequest()) == false, "still asks")
    #expect(rig.prompter.asked.allSatisfy { !$0.offersApproval })
}

@Test func removingAnApprovalAsksAgain() async throws {
    let rig = Rig([.alwaysAllowApplication, .deny])
    #expect(await rig.policy.decide(appRequest()))
    try rig.settings.updateApprovedApplications { $0.removeAll() }
    #expect(await rig.policy.decide(appRequest()) == false)
}

@Test func approvingASecondKeyExtendsTheSameEntry() {
    var list: [SSHApprovedApplication] = []
    list.approve(terminal, fingerprint: "a")
    list.approve(terminal, fingerprint: "b")
    list.approve(terminal, fingerprint: "b")
    #expect(list == [SSHApprovedApplication(application: terminal, keys: ["a", "b"])])
    list[0].keys = nil
    list.approve(terminal, fingerprint: "c")
    #expect(list[0].keys == nil, "every key stays every key")
}

#if os(macOS)
@Test func theApplicationIsTheTopOfTheParentChain() {
    let parents: [Int32: Int32] = [50: 40, 40: 30, 30: 1, 7: 8, 8: 7]
    #expect(MacApplicationIdentifier.topProcess(from: 50) { parents[$0] } == 30)
    #expect(MacApplicationIdentifier.topProcess(from: 30) { parents[$0] } == 30)
    #expect(MacApplicationIdentifier.topProcess(from: 7) { parents[$0] } == nil, "a loop ends")
    #expect(MacApplicationIdentifier.topProcess(from: 99) { parents[$0] } == nil, "an unknown process")
    #expect(MacApplicationIdentifier.topProcess(from: 1) { parents[$0] } == nil)
}

@Test func bundlesAreNamedAndAppleCommandLineToolsAreNotApplications() {
    let nested = "/Applications/Code Editor.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"
    let app = MacApplicationIdentifier.application(path: nested, identity: .team("T", "x"))
    #expect(app?.name == "Code Editor" && app?.path == "/Applications/Code Editor.app")
    #expect(MacApplicationIdentifier.application(path: "/bin/zsh", identity: .apple("com.apple.zsh")) == nil)
    #expect(MacApplicationIdentifier.application(path: "/opt/homebrew/bin/tmux", identity: .build("ab", "tmux"))?.name == "tmux")
    #expect(!MacApplicationIdentifier.isPlain("a\" or true") && !MacApplicationIdentifier.isPlain("") && MacApplicationIdentifier.isPlain("com.apple.Terminal"))
}

@Test func signaturesAreReadAndCheckedForReal() throws {
    let identifier = MacApplicationIdentifier()
    let real = try #require(identifier.application(at: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")))
    #expect(real.name == "Terminal" && real.identity == .apple("com.apple.Terminal"))

    // An ad-hoc signed program that calls itself Terminal gets the identity of its own build only.
    let dir = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let fake = dir.appendingPathComponent("fake")
    try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: fake)
    let sign = Process()
    sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    sign.arguments = ["-f", "-s", "-", "-i", "com.apple.Terminal", fake.path]
    sign.standardError = FileHandle.nullDevice
    try sign.run()
    sign.waitUntilExit()
    let impostor = try #require(identifier.application(at: fake))
    #expect(impostor.identity.identifier == "com.apple.Terminal" && impostor.identity.isSingleBuild)
    #expect(impostor.identity != real.identity)

    // A changed file fails its check. Every 4 KiB, so that the slice of this Mac's CPU is hit too.
    var bytes = try Data(contentsOf: fake)
    for offset in stride(from: 16_384 + 2_048, to: bytes.count, by: 4_096) { bytes[offset] ^= 0xff }
    let changed = dir.appendingPathComponent("changed")
    try bytes.write(to: changed)
    #expect(identifier.application(at: changed) == nil)
}

@Test func aRunningChildHasTheApplicationOfItsParent() throws {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["30"]
    try child.run()
    defer { child.terminate() }
    let identifier = MacApplicationIdentifier()
    let clock = ContinuousClock()
    var ofChild: SSHApplication?
    let took = clock.measure { ofChild = identifier.application(startingProcess: UInt32(child.processIdentifier)) }
    #expect(ofChild == identifier.application(startingProcess: UInt32(getpid())))
    #expect(took < .seconds(5))
}
#endif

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

@Test func approvedApplicationsAreKeptAndVersionOneFilesStillCount() throws {
    let dir = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("ssh-agent.json")
    try Data(#"{"version":1,"keys":{"SHA256:aaa":{"confirm_each_use":true,"require_touch_id":true}}}"#.utf8).write(to: file)
    let store = FileSSHSettingsStore(directory: dir)
    #expect(store.settings(for: "SHA256:aaa").requireTouchID, "a version 1 file keeps its key choices")
    #expect(store.approvedApplications().isEmpty)
    let list = [SSHApprovedApplication(application: terminal, keys: ["SHA256:aaa"]), SSHApprovedApplication(application: editor, keys: nil)]
    try store.updateApprovedApplications { $0 = list }

    let reopened = FileSSHSettingsStore(directory: dir)
    #expect(reopened.approvedApplications() == list)
    #expect(reopened.settings(for: "SHA256:aaa").requireTouchID)
    #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600)

    try reopened.removeAll()
    #expect(reopened.approvedApplications().isEmpty && reopened.settings(for: "SHA256:aaa") == .default)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    try reopened.removeAll()

    try Data(#"{"version":2,"keys":{},"applications":[{"application":{"name":"x"}}]}"#.utf8).write(to: file)
    #expect(FileSSHSettingsStore(directory: dir).approvedApplications().isEmpty, "a damaged list approves nothing")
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
