import Foundation
import Testing
@testable import UrkeyAppModel
import UrkeyKit

// The app model's SSH agent wiring and the Settings › SSH model (R-SSH-5; ADR 0023). Fakes only.

@MainActor
private func unlockedHarness(setup: SSHAgentSetup? = .forTests(), agent: FakeSSHAgent? = FakeSSHAgent()) async -> (Harness, FakeSSHAgent?) {
    let h = Harness(saved: true)
    h.session.agent = agent
    h.app.sshAgentSetup = setup
    await h.app.launch()
    h.session.setUnlocked(false)
    let lock = LockModel(app: h.app)
    lock.password = "test-only password"
    await lock.unlock()
    await untilSynced(h)
    await settle()   // a reload that follows the sync
    return (h, agent)
}

@Test @MainActor func unlockingStartsTheAgentAndLockingLeavesItListeningWithoutKeys() async {
    let (h, agent) = await unlockedHarness()
    let fake = try! #require(agent)
    #expect(h.app.sshAgent != nil && fake.starts == 1 && fake.isRunning)
    h.app.lock()
    await h.app.waitForLock()
    #expect(h.app.sshAgent == nil && fake.suspends == 1 && fake.stops == 0 && fake.isRunning)
}

@Test @MainActor func aSecondUnlockLoadsTheKeysAgain() async {
    let (h, agent) = await unlockedHarness()
    let fake = try! #require(agent)
    h.app.lock()
    await h.app.waitForLock()
    h.session.setUnlocked(false)
    let lock = LockModel(app: h.app)
    lock.password = "test-only password"
    await lock.unlock()
    await untilSynced(h)
    #expect(fake.starts == 2 && h.app.sshAgent != nil && h.session.agentSetups.count == 1, "one agent per account")
}

@Test @MainActor func theAgentListensFromTheLaunchOnAndStopsWithTheAccount() async throws {
    let h = Harness(saved: true)
    let fake = FakeSSHAgent()
    h.session.agent = fake
    h.app.sshAgentSetup = .forTests()
    await h.app.launch()
    #expect(fake.listens == 1 && fake.starts == 0 && fake.isRunning && h.app.sshAgent == nil)
    #expect(h.session.agentSetups.first?.unlocker != nil)
    // "Forgot your password?" on the lock screen: the account leaves this Mac, and its agent with it.
    try await h.app.removeLocalAccount()
    await h.app.waitForLock()
    #expect(fake.stops == 1 && !fake.isRunning)
}

@Test @MainActor func withoutSetupOrAgentNothingStarts() async {
    let (noSetup, agent) = await unlockedHarness(setup: nil)
    #expect(noSetup.app.sshAgent == nil && agent?.starts == 0)
    let (noAgent, _) = await unlockedHarness(agent: nil)
    #expect(noAgent.app.sshAgent == nil && noAgent.app.sshAgentError == nil)
    #expect(SSHAgentSettingsModel(app: noSetup.app).isAvailable == false)
}

@Test @MainActor func anAgentThatCannotStartLeavesTheVaultUsableAndSaysWhy() async {
    let broken = FakeSSHAgent()
    broken.startError = UrkeyError.invalid("agent socket")
    let (h, _) = await unlockedHarness(agent: broken)
    #expect(h.app.phase == .unlocked)
    #expect(h.app.sshAgentError == "The SSH agent could not start.")
    let model = SSHAgentSettingsModel(app: h.app)
    #expect(model.errorMessage == "The SSH agent could not start.")
}

@Test @MainActor func aLocalEditReloadsTheAgentKeys() async {
    let (h, agent) = await unlockedHarness()
    let fake = try! #require(agent)
    let before = fake.reloads   // the sync that follows an unlock may have reloaded already
    h.app.localEditHappened()
    await eventually("the keys were not reloaded") { fake.reloads > before }
    #expect(fake.reloads == before + 1)
}

@Test @MainActor func theSettingsModelListsKeysAndKeepsChoicesConsistent() async throws {
    let (h, _) = await unlockedHarness()
    let model = SSHAgentSettingsModel(app: h.app)
    #expect(model.isAvailable && model.isRunning)
    #expect(model.identityAgentLine == "IdentityAgent \"/tmp/test.sock\"")
    #expect(model.keys.map(\.title) == ["deploy", "laptop"])
    #expect(model.keys.allSatisfy { $0.settings == .default }, "safe defaults: confirm each use, no Touch ID")

    let deploy = try #require(model.keys.first)
    model.setRequireTouchID(true, for: deploy)
    #expect(model.keys[0].settings == SSHKeySettings(confirmEachUse: true, requireTouchID: true))
    model.setConfirmEachUse(false, for: model.keys[0])
    #expect(model.keys[0].settings == SSHKeySettings(confirmEachUse: false, requireTouchID: false), "turning confirm off clears Touch ID")
    model.setRequireTouchID(true, for: model.keys[0])
    #expect(model.keys[0].settings.requireTouchID == false, "Touch ID needs confirm on")
    #expect(model.keys[1].settings == .default, "the other key is untouched")
}

@Test @MainActor func aSettingThatCannotBeSavedShowsAMessage() async throws {
    let agent = FakeSSHAgent()
    agent.failSaving = true
    let (h, _) = await unlockedHarness(agent: agent)
    let model = SSHAgentSettingsModel(app: h.app)
    model.setConfirmEachUse(false, for: try #require(model.keys.first))
    #expect(model.errorMessage == "The setting could not be saved.")
    #expect(model.keys[0].settings == .default)
}

// MARK: pre-approved applications (R-SSH-8, ADR 0028)

private let ghost = SSHApplication(name: "Ghost", path: "/Applications/Ghost.app", identity: .team("TEAM123456", "com.example.ghost"))

@Test @MainActor func applicationsAreAddedNarrowedAndRemovedInSettings() async throws {
    let setup = SSHAgentSetup.forTests(applications: FakeApplicationIdentifier(known: ["Ghost.app": ghost]))
    let (h, agent) = await unlockedHarness(setup: setup)
    let model = SSHAgentSettingsModel(app: h.app)
    #expect(model.canApproveApplications && model.applications.isEmpty, "nothing is approved until the user does it")

    await model.addApplication(at: URL(fileURLWithPath: "/Applications/Ghost.app"))
    await model.addApplication(at: URL(fileURLWithPath: "/Applications/Ghost.app"))
    #expect(model.applications == [SSHApprovedApplication(application: ghost, keys: nil)], "adding twice keeps one entry")
    #expect(model.keysLabel(for: model.applications[0]) == "All keys")

    model.setKey("SHA256:bbb", allowed: false, for: model.applications[0])
    #expect(model.applications[0].keys == ["SHA256:aaa"])
    #expect(model.keysLabel(for: model.applications[0]) == "deploy")
    model.setKey("SHA256:bbb", allowed: true, for: model.applications[0])
    #expect(model.keysLabel(for: model.applications[0]) == "deploy, laptop")
    model.setKeys(nil, for: model.applications[0])
    #expect(model.applications[0].keys == nil)

    model.removeApplication(model.applications[0])
    #expect(model.applications.isEmpty && agent?.approvedApplications().isEmpty == true)
}

@Test @MainActor func settingsShowsWhoSkipsTouchIDAndTurningItOnAsksEveryoneAgain() async throws {
    let (h, agent) = await unlockedHarness()
    let model = SSHAgentSettingsModel(app: h.app)
    model.setRequireTouchID(true, for: try #require(model.keys.first))
    try agent?.updateApprovedApplications {
        $0 = [SSHApprovedApplication(application: ghost, keys: nil, keysWithoutTouchID: ["SHA256:aaa"])]
    }
    model.refresh()
    #expect(model.withoutTouchIDLabel(for: model.applications[0]) == "deploy")

    model.setRequireTouchID(false, for: model.keys[0])
    #expect(model.withoutTouchIDLabel(for: model.applications[0]) == nil, "the key does not ask for it")
    model.setRequireTouchID(true, for: model.keys[0])
    #expect(model.withoutTouchIDLabel(for: model.applications[0]) == nil, "turned on again: the finger is asked again")
    #expect(model.applications[0].keys == nil, "the approval itself stays")
}

@Test @MainActor func anApplicationThatFailsItsSignatureCheckIsNotAdded() async {
    let (h, _) = await unlockedHarness(setup: .forTests(applications: FakeApplicationIdentifier()))
    let model = SSHAgentSettingsModel(app: h.app)
    await model.addApplication(at: URL(fileURLWithPath: "/Applications/Broken.app"))
    #expect(model.applications.isEmpty)
    #expect(model.applicationError?.contains("Broken") == true)
}

@Test @MainActor func signingOutForgetsApprovalsAndKeyChoices() async throws {
    let setup = SSHAgentSetup.forTests()
    let (h, _) = await unlockedHarness(setup: setup)
    try setup.settings.updateApprovedApplications { $0 = [SSHApprovedApplication(application: ghost, keys: nil)] }
    try setup.settings.set(SSHKeySettings(confirmEachUse: false), for: "SHA256:aaa")
    try await h.app.signOut()
    #expect(setup.settings.approvedApplications().isEmpty)
    #expect(setup.settings.settings(for: "SHA256:aaa") == .default)
}
