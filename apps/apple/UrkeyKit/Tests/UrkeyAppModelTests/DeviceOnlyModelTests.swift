import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// The app model of a vault on this device only (ADR 0027 §7). Fakes; test data only.

@MainActor private func deviceOnly() async -> Harness {
    let h = Harness(saved: true)
    h.session.isDeviceOnly = true
    await h.app.launch()
    h.session.setUnlocked(false)
    return h
}

@MainActor private func unlock(_ h: Harness) async {
    let lock = LockModel(app: h.app)
    lock.password = "test-only password"
    await lock.unlock()
    await settle()
}

@Test @MainActor func settingUpAVaultHereAsksForAPasswordOnly() async {
    let h = Harness()
    h.session.isDeviceOnly = true
    await h.app.launch()
    let m = OnboardingModel(app: h.app)
    m.go(to: .createDeviceOnly)
    m.password = "short"
    m.confirmPassword = "short"
    await m.createDeviceOnly()
    #expect(m.problem == .passwordTooShort && h.accounts.createdHere.isEmpty)
    m.password = "test-only password"
    m.confirmPassword = "something else!"
    await m.createDeviceOnly()
    #expect(m.problem == .passwordsDoNotMatch && h.accounts.createdHere.isEmpty && m.step == .createDeviceOnly)

    m.confirmPassword = "test-only password"
    await m.createDeviceOnly()
    #expect(h.accounts.createdHere == ["test-only password"] && h.accounts.created.isEmpty)
    #expect(m.password.isEmpty && m.confirmPassword.isEmpty)
    #expect(m.step == .welcome)   // where the app starts again once this vault is deleted
    guard case .emergencyKit(let kit) = h.app.phase else { Issue.record("no kit"); return }
    #expect(kit.isDeviceOnly)
    kit.confirmationInput = "d3f9"
    await kit.confirm()
    #expect(h.app.phase == .unlocked && h.app.isDeviceOnly && h.app.syncState == .deviceOnly)
}

@Test @MainActor func aDeviceOnlyVaultNeverSyncs() async {
    let h = await deviceOnly()
    await unlock(h)
    await h.app.syncNow()
    h.app.localEditHappened()
    await advance(h.clock, by: .seconds(300))
    await settle()
    #expect(h.app.syncState == .deviceOnly)
    #expect(!h.session.calls.contains("sync"))
}

@Test @MainActor func forgettingThePasswordNeverRemovesADeviceOnlyVault() async {
    let h = await deviceOnly()
    let lock = LockModel(app: h.app)
    await lock.forgotPassword()   // the action that removes a server account's local copy
    #expect(h.app.phase == .locked(nil) && !h.session.calls.contains("removeLocalAccount"))
    guard let recovery = lock.recovery else { Issue.record("no recovery"); return }

    await recovery.submitRecoveryKey()
    #expect(recovery.problem == .recoveryKeyMissing)
    recovery.recoveryKeyText = "UKR1-TEST"
    await recovery.submitRecoveryKey()
    #expect(recovery.step == .newPassword && recovery.recoveryKeyText.isEmpty)
    recovery.newPassword = "a new test password"
    recovery.confirmNewPassword = "a new test password"
    await recovery.finish()
    #expect(lock.recovery == nil && recovery.newPassword.isEmpty)
    guard case .emergencyKit(let kit) = h.app.phase else { Issue.record("no kit"); return }
    kit.confirmationInput = "9999"
    await kit.confirm()
    #expect(h.app.phase == .unlocked && !h.app.finishSetupNeeded)
    #expect(!h.session.calls.contains("removeLocalAccount"))
}

@Test @MainActor func aRecoveryCanBeCancelled() async {
    let h = await deviceOnly()
    let lock = LockModel(app: h.app)
    await lock.forgotPassword()
    lock.recovery?.recoveryKeyText = "UKR1-TEST"
    await lock.recovery?.submitRecoveryKey()
    await lock.recovery?.cancel()
    #expect(lock.recovery == nil && h.session.recoveryHere.cancelled && h.app.phase == .locked(nil))
}

@Test @MainActor func deletingTheOnlyCopyNeedsTheTypedWord() async throws {
    let h = await deviceOnly()
    let lock = LockModel(app: h.app)
    for typed in ["", "delet", "yes"] { await lock.deleteVault(typed: typed) }
    #expect(h.app.phase == .locked(nil))
    await unlock(h)
    let settings = try #require(SettingsModel(app: h.app))
    await settings.deleteVault(typed: "no")
    #expect(h.app.phase == .unlocked)
    await settings.deleteVault(typed: " delete ")
    #expect(h.app.phase == .welcome && !h.app.isDeviceOnly)
}

@Test @MainActor func theBackupReminderGoesWhenSavedOrDismissed() async throws {
    let h = await deviceOnly()
    h.session.advice = .neverBackedUp
    await unlock(h)
    #expect(h.app.backupAdvice == .neverBackedUp)
    let settings = try #require(SettingsModel(app: h.app))
    h.session.advice = .none
    await settings.exportSaved()
    #expect(h.app.backupAdvice == .none && h.session.calls.contains("exportSaved"))

    h.session.advice = .outOfDate
    await h.app.syncNow()
    #expect(h.app.backupAdvice == .outOfDate)
    h.app.dismissBackupAdvice()
    await h.app.syncNow()
    #expect(h.app.backupAdvice == .none)
    h.app.lock()
    await h.app.waitForLock()
    await unlock(h)
    #expect(h.app.backupAdvice == .outOfDate)   // asked again after the next unlock
}

@Test @MainActor func anUnreadableVaultIsKeptUntilTheUserDecides() async {
    let h = Harness()
    h.accounts.openError = .invalid("profile version")
    await h.app.launch()
    let m = OnboardingModel(app: h.app)
    #expect(h.app.phase == .welcome && m.hasUnreadableVault)
    await m.retryUnreadableVault()
    #expect(m.hasUnreadableVault && h.accounts.discarded == 0)
    await m.discardUnreadableVault()
    #expect(!m.hasUnreadableVault && h.accounts.discarded == 1)
}
