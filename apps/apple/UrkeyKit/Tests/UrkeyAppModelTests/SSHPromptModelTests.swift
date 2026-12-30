import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// The two SSH dialogs (ADR 0030): one question per request, with Touch ID inside it. Fakes only: no
// sensor, no window. Test data only.

// MARK: Allow

/// A sensor that waits until the test answers.
@MainActor
private final class Sensor: PresenceCheck {
    private var waiting: [(BiometricSurface, CheckedContinuation<PresenceResult, Never>)] = []
    private(set) var surfaces: [BiometricSurface] = []
    var isAsked: Bool { !waiting.isEmpty }

    func verify(reason: String, on surface: BiometricSurface) async -> PresenceResult {
        surfaces.append(surface)
        return await withCheckedContinuation { waiting.append((surface, $0)) }
    }
    func answer(_ result: PresenceResult) { waiting.removeFirst().1.resume(returning: result) }
}

@MainActor
private final class Rig {
    let sensor = Sensor()
    private(set) var replies: [SSHReply] = []
    private(set) var model: SSHPromptModel!

    init(touchID: Bool, program: String? = "/usr/bin/ssh", application: SSHApplication? = nil, offersApproval: Bool = false) {
        var request = SSHRequest(title: "deploy", fingerprint: "SHA256:aaa", pid: 100, program: program, application: application)
        request.requiresTouchID = touchID
        request.offersApproval = offersApproval
        model = SSHPromptModel(request: request, presence: sensor) { [weak self] in self?.replies.append($0) }
    }

    func ask() async -> Task<Void, Never> {
        let before = sensor.surfaces.count
        let task = Task { await model.askForTouchID() }
        await eventually("the sensor was not asked") { sensor.surfaces.count > before }
        return task
    }
}

@Test @MainActor func aKeyWithoutTouchIDIsAnsweredByTheButtonsAndNeverAsksTheSensor() async {
    let rig = Rig(touchID: false)
    await rig.model.askForTouchID()
    #expect(rig.sensor.surfaces.isEmpty && rig.model.touchID == .notRequired)
    rig.model.choose(.allowForFiveMinutes)
    rig.model.choose(.allow)
    #expect(rig.replies == [SSHReply(.allowForFiveMinutes)], "answered once")
}

@Test @MainActor func theFingerIsTheAllow() async {
    let rig = Rig(touchID: true)
    let asking = await rig.ask()
    rig.model.choose(.allow)
    #expect(rig.replies.isEmpty, "no button allows without the finger")
    rig.sensor.answer(.passed)
    await asking.value
    #expect(rig.replies == [SSHReply(.allow, touchIDPassed: true)])
}

@Test @MainActor func fiveMinutesIsChosenBeforeTouchingAndNeedsAKnownProgram() async {
    for (program, answer) in [("/usr/bin/ssh", SSHAnswer.allowForFiveMinutes), (nil, .allow)] {
        let rig = Rig(touchID: true, program: program)
        let asking = await rig.ask()
        rig.model.allowsFiveMinutes = true
        rig.sensor.answer(.passed)
        await asking.value
        #expect(rig.replies == [SSHReply(answer, touchIDPassed: true)])
    }
}

@Test @MainActor func alwaysAllowIsChosenBeforeTouchingAndOnlyWhenOffered() async {
    let editor = SSHApplication(name: "Editor", path: "/Applications/Editor.app", identity: .apple("com.example.editor"))
    for (application, offered, answer) in [
        (editor, true, SSHAnswer.alwaysAllowApplication), (editor, false, .allow), (nil, true, .allow),
    ] {
        let rig = Rig(touchID: true, application: application, offersApproval: offered)
        let asking = await rig.ask()
        rig.model.allowsAlways = true
        #expect(rig.model.allowsAlways == rig.model.canAlwaysAllow)
        rig.sensor.answer(.passed)
        await asking.value
        #expect(rig.replies == [SSHReply(answer, touchIDPassed: true)])
    }
}

@Test @MainActor func onlyOneOfTheTwoLongerChoicesIsOn() {
    let editor = SSHApplication(name: "Editor", path: "/Applications/Editor.app", identity: .apple("com.example.editor"))
    let model = Rig(touchID: true, application: editor, offersApproval: true).model!
    model.allowsFiveMinutes = true
    model.allowsAlways = true
    #expect(model.allowsAlways && !model.allowsFiveMinutes)
    model.allowsFiveMinutes = false
    #expect(model.allowsAlways, "turning the other one off changes nothing")
    model.allowsFiveMinutes = true
    #expect(!model.allowsAlways && model.allowsFiveMinutes)
    model.allowsFiveMinutes = false
    #expect(!model.allowsAlways && !model.allowsFiveMinutes)
}

@Test @MainActor func aFingerThatIsNotRecognisedCanTryAgainInTheSameDialog() async {
    let rig = Rig(touchID: true)
    let first = await rig.ask()
    rig.sensor.answer(.notPassed)
    await first.value
    #expect(rig.model.touchID == .stopped && rig.replies.isEmpty)
    let second = await rig.ask()
    #expect(rig.sensor.surfaces.count == 2 && rig.sensor.surfaces[0] !== rig.sensor.surfaces[1])
    rig.sensor.answer(.passed)
    await second.value
    #expect(rig.replies.count == 1)
}

@Test @MainActor func withoutAUsableSensorOnlyDenyIsLeft() async {
    let rig = Rig(touchID: true)
    let asking = await rig.ask()
    rig.sensor.answer(.unavailable)
    await asking.value
    #expect(rig.model.touchID == .unavailable)
    rig.model.choose(.allow)
    #expect(rig.replies.isEmpty)
    rig.model.choose(.deny)
    #expect(rig.replies == [.deny])
}

@Test @MainActor func denyingOrClosingStopsTheSensorAndALateFingerCountsForNothing() async {
    for deny in [true, false] {
        let rig = Rig(touchID: true)
        let asking = await rig.ask()
        if deny { rig.model.choose(.deny) } else { rig.model.close() }
        #expect(rig.model.surface.isCancelled)
        rig.sensor.answer(.passed)
        await asking.value
        #expect(rig.replies == (deny ? [.deny] : []))
    }
}

// MARK: Unlock and allow

@MainActor
private final class FakePresenter: SSHUnlockPresenting {
    var canPresent = true
    private(set) var shown: [SSHUnlockRequest] = []
    private(set) var isOpen = false
    func present(_ model: SSHUnlockModel) { shown.append(model.request); isOpen = true }
    func dismiss() { isOpen = false }
}

@MainActor
private struct LockedRig {
    let h = Harness(saved: true)
    let agent = FakeSSHAgent()
    let presenter = FakePresenter()
    let time = Time()
    var unlock: SSHUnlockCoordinator { h.app.sshUnlock }

    final class Time { var now: Duration = .seconds(1000) }

    init(touchID: Bool) async {
        h.session.agent = agent
        h.session.biometricKind = touchID ? .touchID : nil
        h.app.sshAgentSetup = .forTests()
        await h.app.launch()
        h.session.setUnlocked(false)
        h.app.sshUnlock.presenter = presenter
        let time = time
        h.app.sshUnlock.elapsed = { time.now }
    }

    /// `ssh` asks; returns once the dialog is there.
    func ask(_ pid: UInt32 = 100) async -> Task<SSHUnlockProof, Never> {
        let task = Task { await unlock.unlock(for: SSHUnlockRequest(pid: pid, program: "/usr/bin/ssh")) }
        await eventually("no dialog") { unlock.current != nil }
        return task
    }
}

@Test @MainActor func theFingerUnlocksAndAllowsInOneDialog() async throws {
    let rig = await LockedRig(touchID: true)
    let ssh = await rig.ask()
    let model = try #require(rig.unlock.current)
    await model.appeared()
    #expect(model.surface != nil && model.isAskingForTouchID && rig.presenter.shown.map(\.pid) == [100])
    rig.h.session.touch(.unlocked)
    #expect(await ssh.value == .touchID)
    #expect(rig.agent.starts == 1, "the agent had its keys before the request went on")
    #expect(rig.h.app.phase == .unlocked && !rig.presenter.isOpen && rig.unlock.current == nil)
}

@Test @MainActor func thePasswordWorksWhileTheSensorWaits() async throws {
    let rig = await LockedRig(touchID: true)
    let ssh = await rig.ask()
    let model = try #require(rig.unlock.current)
    await model.appeared()
    await eventually("the sensor was not asked") { rig.h.session.count("askOnSurface") == 1 }
    model.lock.password = "test-only password"
    await model.unlockWithPassword()
    #expect(await ssh.value == .password)
    #expect(rig.h.session.count("surfaceCancelled") == 1 && rig.h.session.passwords == ["test-only password"])
    #expect(model.lock.password.isEmpty)
}

@Test @MainActor func aWrongPasswordKeepsTheDialogAndAsksTheSensorAgain() async throws {
    let rig = await LockedRig(touchID: true)
    let ssh = await rig.ask()
    let model = try #require(rig.unlock.current)
    await model.appeared()
    rig.h.session.unlockError = .couldNotUnlock
    model.lock.password = "wrong"
    await model.unlockWithPassword()
    #expect(model.lock.error == .couldNotUnlock && model.isAskingForTouchID && rig.presenter.isOpen)
    rig.h.session.touch(.unlocked)
    #expect(await ssh.value == .touchID)
}

@Test @MainActor func withoutBiometricUnlockThePasswordIsAsked() async throws {
    let rig = await LockedRig(touchID: false)
    let ssh = await rig.ask()
    let model = try #require(rig.unlock.current)
    await model.appeared()
    #expect(model.surface == nil && !model.isAskingForTouchID)
    model.lock.password = "test-only password"
    await model.unlockWithPassword()
    #expect(await ssh.value == .password)
}

@Test @MainActor func unlockingInTheMainWindowLetsTheRequestGoOnButDoesNotAllowIt() async throws {
    let rig = await LockedRig(touchID: true)
    let ssh = await rig.ask()
    await rig.unlock.current?.appeared()
    let main = LockModel(app: rig.h.app)
    await main.appeared()
    #expect(rig.h.session.count("unlockWithBiometrics") == 0, "the lock screen does not ask for the finger too")
    main.password = "test-only password"
    await main.unlock()
    #expect(await ssh.value == SSHUnlockProof.none)
    #expect(!rig.presenter.isOpen && rig.agent.starts == 1)
}

@Test @MainActor func theFingerGoesToTheDialogAndNotToTheLockScreenBehindIt() async throws {
    let rig = await LockedRig(touchID: true)
    let window = LockModel(app: rig.h.app)
    await window.cameToFront()
    #expect(window.surface != nil)
    let ssh = await rig.ask()
    #expect(window.surface == nil)
    await window.cameToFront()
    #expect(window.surface == nil, "not while the dialog is open")
    rig.unlock.current?.cancel()
    #expect(await ssh.value == SSHUnlockProof.none)

    // Without a dialog the finger on the lock screen opens the vault and allows no request.
    await window.cameToFront()
    rig.h.session.touch(.unlocked)
    await eventually("not unlocked") { rig.h.app.phase == .unlocked }
}

@Test @MainActor func onlyTheRequestInTheDialogIsAllowedByIt() async throws {
    let rig = await LockedRig(touchID: true)
    let named = await rig.ask(1)
    let other = Task { await rig.unlock.unlock(for: SSHUnlockRequest(pid: 2)) }
    await settle()
    await rig.unlock.current?.appeared()
    rig.h.session.touch(.unlocked)
    #expect(await named.value == .touchID)
    #expect(await other.value == SSHUnlockProof.none)
    #expect(rig.presenter.shown.map(\.pid) == [1])
}

@Test @MainActor func aRefusalIsQuietForAMoment() async throws {
    let rig = await LockedRig(touchID: true)
    let ssh = await rig.ask()
    let model = try #require(rig.unlock.current)
    await model.appeared()
    model.cancel()
    #expect(await ssh.value == SSHUnlockProof.none)
    #expect(rig.h.app.phase == .locked(nil) && !rig.presenter.isOpen)
    rig.time.now += .seconds(29)
    #expect(await rig.unlock.unlock(for: SSHUnlockRequest()) == SSHUnlockProof.none)
    #expect(rig.presenter.shown.count == 1, "a background tool cannot raise it again at once")
    rig.time.now += .seconds(1)
    let again = await rig.ask()
    #expect(rig.presenter.shown.count == 2)
    rig.unlock.current?.cancel()
    _ = await again.value
}

@Test @MainActor func noAnswerRefusesAfterAMinute() async throws {
    let rig = await LockedRig(touchID: false)
    let ssh = await rig.ask()
    await advance(rig.h.clock, by: SSHUnlockCoordinator.timeout)
    #expect(await ssh.value == SSHUnlockProof.none)
    #expect(rig.unlock.current == nil && !rig.presenter.isOpen)
}

@Test @MainActor func noDialogWhenNobodyCanSeeItOrNothingIsLocked() async throws {
    let rig = await LockedRig(touchID: true)
    rig.presenter.canPresent = false
    #expect(await rig.unlock.unlock(for: SSHUnlockRequest()) == SSHUnlockProof.none)
    rig.presenter.canPresent = true
    let lock = LockModel(app: rig.h.app)
    lock.password = "test-only password"
    await lock.unlock()
    #expect(await rig.unlock.unlock(for: SSHUnlockRequest()) == SSHUnlockProof.none)
    #expect(rig.presenter.shown.isEmpty)
}

@Test @MainActor func removingTheAccountEndsAWaitingRequest() async throws {
    let rig = await LockedRig(touchID: true)
    let ssh = await rig.ask()
    try await rig.h.app.removeLocalAccount()
    #expect(await ssh.value == SSHUnlockProof.none)
    #expect(!rig.presenter.isOpen)
}
