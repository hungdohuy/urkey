import Foundation
import Testing
import UrkeyCore
@testable import UrkeyKit

// The per-use SSH confirmation policy (R-SSH-5, R-SSH-7; ADR 0023, ADR 0030). Fakes only, no UI, no crypto.

/// Answers from a script and records every request. `hang` waits until its task is cancelled.
private final class ScriptedPrompter: SSHPrompter, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [SSHAnswer]
    private var requests: [SSHRequest] = []
    private let hang: Bool
    private let touchIDPassed: Bool
    init(_ answers: [SSHAnswer] = [], hang: Bool = false, touchIDPassed: Bool = false) {
        self.answers = answers
        self.touchIDPassed = touchIDPassed
        self.hang = hang
    }
    var asked: [SSHRequest] { lock.withLock { requests } }
    func ask(_ request: SSHRequest) async -> SSHReply {
        lock.withLock { requests.append(request) }
        if hang {
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            return .deny
        }
        return lock.withLock { SSHReply(answers.isEmpty ? .deny : answers.removeFirst(), touchIDPassed: touchIDPassed) }
    }
}

private func request(_ fingerprint: String = "SHA256:aaa", program: String? = "/usr/bin/ssh") -> SSHRequest {
    SSHRequest(title: "deploy", fingerprint: fingerprint, pid: 100, program: program)
}

private struct Rig {
    let policy: SSHConfirmPolicy
    let prompter: ScriptedPrompter
    let settings: InMemorySSHSettingsStore
    let clock: ManualClock
    init(_ answers: [SSHAnswer] = [], hang: Bool = false, touchID: Bool = false) {
        prompter = ScriptedPrompter(answers, hang: hang, touchIDPassed: touchID)
        settings = InMemorySSHSettingsStore()
        clock = ManualClock()
        let manual = clock
        policy = SSHConfirmPolicy(
            settings: settings, prompter: prompter, clock: manual,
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

private func requireTouchID(_ rig: Rig) throws {
    try rig.settings.set(SSHKeySettings(requireTouchID: true), for: "SHA256:aaa")
}

@Test func aKeyThatRequiresTouchIDNeedsTheFingerInTheSamePrompt() async throws {
    let without = Rig([.allow, .allowForFiveMinutes], touchID: false)
    try requireTouchID(without)
    #expect(await without.policy.decide(request()) == false, "an allow without the finger is a deny")
    #expect(await without.policy.decide(request()) == false)
    #expect(await without.policy.grantCount == 0)
    #expect(without.prompter.asked.allSatisfy { $0.requiresTouchID })

    let passed = Rig([.allowForFiveMinutes, .deny], touchID: true)
    try requireTouchID(passed)
    #expect(await passed.policy.decide(request()))
    #expect(await passed.policy.decide(request()), "a live grant skips the prompt and Touch ID")
    #expect(passed.prompter.asked.count == 1, "one prompt asks everything")

    let refused = Rig([.deny], touchID: true)
    try requireTouchID(refused)
    #expect(await refused.policy.decide(request()) == false)

    let notRequired = Rig([.allow])
    #expect(await notRequired.policy.decide(request()))
    #expect(notRequired.prompter.asked.first?.requiresTouchID == false)
}

// MARK: a vault that was unlocked for the request (ADR 0030)

private func unlocked(_ proof: SSHUnlockProof, forwarded: Bool? = false) -> SSHRequest {
    var request = request()
    request.unlock = proof
    request.forwarded = forwarded
    return request
}

@Test func unlockingForTheRequestIsItsAllow() async {
    let rig = Rig([.deny, .deny])
    #expect(await rig.policy.decide(unlocked(.password)))
    #expect(await rig.policy.decide(unlocked(.touchID)))
    #expect(rig.prompter.asked.isEmpty, "not asked a second time")
    #expect(await rig.policy.grantCount == 0, "and only this once")
    #expect(await rig.policy.decide(unlocked(.none)) == false)
    #expect(rig.prompter.asked.count == 1)
}

@Test func aPasswordDoesNotReplaceTheFingerOfAKeyThatRequiresIt() async throws {
    let rig = Rig([.allow], touchID: true)
    try requireTouchID(rig)
    #expect(await rig.policy.decide(unlocked(.touchID)), "the finger that unlocked is the finger the key wants")
    #expect(rig.prompter.asked.isEmpty)
    #expect(await rig.policy.decide(unlocked(.password)))
    #expect(rig.prompter.asked.map(\.requiresTouchID) == [true], "after the password the finger is still asked")
}

@Test func anUnlockNeverCountsForAForwardedRequest() async {
    let rig = Rig([.deny])
    #expect(await rig.policy.decide(unlocked(.touchID, forwarded: true)) == false)
    #expect(rig.prompter.asked.count == 1)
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

@Test func aKeyThatRequiresTouchIDIsAlwaysAllowedOnlyWithTheFinger() async throws {
    let rig = Rig([.alwaysAllowApplication, .deny, .deny, .deny], touchID: true)
    try requireTouchID(rig)
    try rig.settings.updateApprovedApplications { $0 = [SSHApprovedApplication(application: terminal, keys: nil)] }
    #expect(await rig.policy.decide(appRequest()), "an approval from Settings still asks for the finger")
    #expect(rig.prompter.asked.count == 1 && rig.prompter.asked[0].offersApproval && rig.prompter.asked[0].requiresTouchID)
    #expect(rig.settings.approvedApplications() == [
        SSHApprovedApplication(application: terminal, keys: nil, keysWithoutTouchID: ["SHA256:aaa"]),
    ])
    #expect(await rig.policy.decide(appRequest()), "no second prompt")
    #expect(rig.prompter.asked.count == 1)

    #expect(await rig.policy.decide(appRequest(editor)) == false, "another application asks")
    #expect(await rig.policy.decide(appRequest(forwarded: true)) == false, "another machine asks")
    try rig.settings.set(SSHKeySettings(requireTouchID: true), for: "SHA256:bbb")
    #expect(await rig.policy.decide(appRequest(key: "SHA256:bbb")) == false, "another key asks")
    #expect(rig.prompter.asked.count == 4)
}

@Test func alwaysAllowWithoutTheFingerApprovesNothing() async throws {
    let rig = Rig([.alwaysAllowApplication], touchID: false)
    try requireTouchID(rig)
    #expect(await rig.policy.decide(appRequest()) == false)
    #expect(rig.settings.approvedApplications().isEmpty)
}

@Test func anApprovalFromBeforeTouchIDWasRequiredAsksForTheFinger() async throws {
    let rig = Rig([.alwaysAllowApplication, .deny], touchID: true)
    #expect(await rig.policy.decide(appRequest()))
    try requireTouchID(rig)
    #expect(await rig.policy.decide(appRequest()) == false)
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

@Test func aKeyTakenAwayLosesItsApprovalWithoutTouchID() {
    var list: [SSHApprovedApplication] = []
    list.approve(terminal, fingerprint: "a", withTouchID: true)
    list.approve(terminal, fingerprint: "a", withTouchID: true)
    list.approve(terminal, fingerprint: "b", withTouchID: true)
    #expect(list == [SSHApprovedApplication(application: terminal, keys: ["a", "b"], keysWithoutTouchID: ["a", "b"])])
    list[0].setKeys(["b"])
    list[0].setKeys(nil)
    #expect(!list[0].approves("a", requiresTouchID: true) && list[0].approves("a", requiresTouchID: false))
    #expect(list[0].approves("b", requiresTouchID: true))
    list.requireTouchIDAgain(for: "b")
    #expect(!list[0].approves("b", requiresTouchID: true) && list[0].covers("b"))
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
    let list = [
        SSHApprovedApplication(application: terminal, keys: ["SHA256:aaa"], keysWithoutTouchID: ["SHA256:aaa"]),
        SSHApprovedApplication(application: editor, keys: nil),
    ]
    try store.updateApprovedApplications { $0 = list }

    let reopened = FileSSHSettingsStore(directory: dir)
    #expect(reopened.approvedApplications() == list)
    #expect(reopened.settings(for: "SHA256:aaa").requireTouchID)
    #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600)

    try reopened.removeAll()
    #expect(reopened.approvedApplications().isEmpty && reopened.settings(for: "SHA256:aaa") == .default)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    try reopened.removeAll()

    // Written before approvals could cover Touch ID: still read, and the finger is still asked.
    try Data(#"{"version":2,"keys":{},"applications":[{"application":{"name":"x","path":"/x","identity":{"identifier":"x","signer":"apple"}}}]}"#.utf8).write(to: file)
    let old = try #require(FileSSHSettingsStore(directory: dir).approvedApplications().first)
    #expect(old.approves("SHA256:aaa", requiresTouchID: false) && !old.approves("SHA256:aaa", requiresTouchID: true))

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
    let info = SshRequestInfo(title: "deploy", fingerprint: "SHA256:aaa", pid: 100, forwarded: true, destinationFingerprint: "SHA256:host", unlock: .none)
    // Called from a plain thread, like the Rust connection thread.
    let results = await withCheckedContinuation { (c: CheckedContinuation<[Bool], Never>) in
        Thread.detachNewThread { c.resume(returning: [bridge.confirm(request: info), bridge.confirm(request: info)]) }
    }
    #expect(results == [true, false])
    let asked = try #require(rig.prompter.asked.first)
    #expect(asked.program == "/usr/bin/ssh" && asked.forwarded == true && asked.destinationFingerprint == "SHA256:host")
}

private final class ScriptedUnlocker: SSHUnlocker, @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [SSHUnlockRequest] = []
    let proof: SSHUnlockProof
    init(_ proof: SSHUnlockProof) { self.proof = proof }
    var asked: [SSHUnlockRequest] { lock.withLock { requests } }
    func unlock(for request: SSHUnlockRequest) async -> SSHUnlockProof {
        lock.withLock { requests.append(request) }
        return proof
    }
}

/// Runs `work` on a plain thread, like the Rust connection thread.
private func onAThread<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { c in Thread.detachNewThread { c.resume(returning: work()) } }
}

@Test func aRequestForKeysGoesToTheUnlockerOnlyWhileTheVaultIsClosed() async {
    let rig = Rig([])
    let unlocker = ScriptedUnlocker(.touchID)
    let info = SshKeysRequest(pid: 100, destinationFingerprint: "SHA256:host")
    let closed = ConfirmBridge(policy: rig.policy, namer: FixedNamer(), unlocker: unlocker)
    #expect(await onAThread { closed.keysNeeded(request: info) } == .biometric)
    #expect(unlocker.asked == [SSHUnlockRequest(pid: 100, program: "/usr/bin/ssh", destinationFingerprint: "SHA256:host")])

    let open = ConfirmBridge(policy: rig.policy, namer: FixedNamer(), unlocker: unlocker, hasVault: { true })
    #expect(await onAThread { open.keysNeeded(request: info) } == .none)
    let nobody = ConfirmBridge(policy: rig.policy, namer: FixedNamer())
    #expect(await onAThread { nobody.keysNeeded(request: info) } == .none)
    #expect(unlocker.asked.count == 1)
}

@Test func theUnlockReachesThePolicy() async {
    let rig = Rig([])
    let bridge = ConfirmBridge(policy: rig.policy, namer: nil)
    let info = SshRequestInfo(
        title: "deploy", fingerprint: "SHA256:aaa", pid: nil, forwarded: false, destinationFingerprint: nil, unlock: .password)
    #expect(await onAThread { bridge.confirm(request: info) })
    #expect(rig.prompter.asked.isEmpty)
}

@Test func theHostListensWithoutKeysWhileTheVaultIsLocked() async throws {
    let core = CoreActor(deviceId: "AAAAAAAAAAAAAAAAAAAAAA", store: InMemoryVaultStore())
    let socket = URL(fileURLWithPath: "/tmp/urkey-locked-\(getpid())/agent.sock")
    defer { try? FileManager.default.removeItem(at: socket.deletingLastPathComponent()) }
    let host = SSHAgentHost(core: core, policy: Rig([]).policy, socket: socket)
    try host.listen()
    try host.listen()
    #expect(host.isRunning && host.keyCount == 0 && FileManager.default.fileExists(atPath: socket.path))
    await host.suspend()
    #expect(host.isRunning, "a lock keeps the socket")
    await host.stop()
    #expect(!host.isRunning && !FileManager.default.fileExists(atPath: socket.path))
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
