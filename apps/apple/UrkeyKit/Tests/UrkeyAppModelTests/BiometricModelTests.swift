import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// N5.6: LockModel, SettingsModel, DevicesModel, PasswordConfirmModel and AppModel around biometric
// unlock (biometric-unlock.md §4, §5, §6), against the scripted FakeSession. No crypto, no real
// prompt. Test data only.

@MainActor
private func lockedHarness(kind: BiometricKind? = .touchID, pending: Bool = false) async -> Harness {
    let h = Harness(saved: true)
    if pending { h.session.profileValue.pendingAccount = .object(["x": .number(1)]) }
    h.session.biometricKind = kind
    await h.app.launch()
    h.session.setUnlocked(false)
    return h
}

@MainActor
private func unlockedVaultOnly() async -> Harness {
    let h = await lockedHarness()
    let lock = LockModel(app: h.app)
    await lock.refreshBiometrics()
    await lock.unlockWithBiometrics()
    await untilSynced(h)
    return h
}

// MARK: lock screen

@Test @MainActor func theLockScreenOffersTheBiometricOnlyWhenTheSessionDoes() async {
    let h = await lockedHarness(kind: .faceID)
    let lock = LockModel(app: h.app)
    #expect(lock.biometricOption == nil)   // nothing asked yet
    await lock.refreshBiometrics()
    #expect(lock.biometricOption == .faceID)

    h.session.biometricKind = nil   // wrap expired, locked out, setting off ...
    await lock.refreshBiometrics()
    #expect(lock.biometricOption == nil)

    // A new Secret Key is needed first: the password path, no button.
    let needs = Harness(saved: true)
    needs.session.profileValue.needsSecretKey = true
    needs.session.biometricKind = .touchID
    await needs.app.launch()
    let model = LockModel(app: needs.app)
    #expect(needs.app.needsNewSecretKey)
    await model.refreshBiometrics()
    #expect(model.biometricOption == nil)
}

@Test @MainActor func aBiometricUnlockOpensAVaultOnlySessionAndSyncWorks() async {
    let h = await unlockedVaultOnly()
    #expect(h.app.phase == .unlocked && h.app.isVaultOnly)
    #expect(h.session.count("unlockWithBiometrics") == 1 && h.session.count("unlock") == 0)
    #expect(h.session.count("sync") >= 1)   // the loop started like after a password unlock
    #expect(h.app.vault != nil)
}

@Test @MainActor func aPasswordUnlockIsAFullSession() async {
    let h = await lockedHarness()
    let lock = LockModel(app: h.app)
    lock.password = "test-only password"
    await lock.unlock()
    await untilSynced(h)
    #expect(h.app.phase == .unlocked && !h.app.isVaultOnly)
}

@Test @MainActor func cancellingShowsNoErrorAndFallsBackToThePassword() async {
    let h = await lockedHarness()
    h.session.queueBiometric(.cancelled)
    let lock = LockModel(app: h.app)
    await lock.refreshBiometrics()
    await lock.unlockWithBiometrics()
    #expect(lock.error == nil && lock.biometricNotice == nil)
    #expect(lock.biometricOption == .touchID)   // the button stays
    #expect(h.app.phase == .locked(nil))

    lock.password = "test-only password"   // the field is usable at all times
    await lock.unlock()
    await untilSynced(h)
    #expect(h.app.phase == .unlocked && !h.app.isVaultOnly)
    #expect(lock.password.isEmpty)
}

@Test @MainActor func everyOtherFailureHidesTheButtonAndSaysWhy() async {
    let cases: [(BiometricUnlockOutcome, BiometricNotice?)] = [
        (.lockedOut, .lockedOut), (.passwordNeeded, .passwordNeeded), (.biometryChanged, .biometryChanged),
        (.unavailable, nil),
    ]
    for (outcome, notice) in cases {
        let h = await lockedHarness()
        h.session.queueBiometric(outcome)
        let lock = LockModel(app: h.app)
        await lock.refreshBiometrics()
        await lock.unlockWithBiometrics()
        #expect(lock.biometricOption == nil && lock.biometricNotice == notice && lock.error == nil)
        #expect(h.app.phase == .locked(nil) && !h.app.isVaultOnly)
    }
    #expect(BiometricNotice.passwordNeeded.text == "Enter your master password.")
    #expect(BiometricNotice.biometryChanged.text.contains("changed") && BiometricNotice.biometryChanged.text.contains("password"))
}

@Test @MainActor func theNoticesNeverNameTheFailedCheck() {
    for notice in [BiometricNotice.passwordNeeded, .biometryChanged, .lockedOut] {
        let words = notice.text.lowercased()
        for forbidden in ["expire", "restart", "reboot", "14", "decrypt", "tamper", "stale"] { #expect(!words.contains(forbidden)) }
    }
}

// MARK: auto-prompt (Q-N5-8)

/// Pressing Lock yourself must not bring the biometric prompt straight back: it would unlock the vault you
/// just locked. The button is still offered.
@Test @MainActor func aManualLockDoesNotAutoPromptButTheButtonStillWorks() async {
    let h = await lockedHarness()
    h.session.queueBiometric(.cancelled)
    let first = LockModel(app: h.app)
    await first.appeared()                 // the launch lock prompts (cancelled here)
    await first.unlockWithBiometrics()     // by hand
    #expect(h.app.phase == .unlocked)

    h.app.lock(reason: .manual)
    await h.app.waitForLock()
    let lock = LockModel(app: h.app)
    let before = h.session.count("unlockWithBiometrics")
    await lock.appeared()
    #expect(h.session.count("unlockWithBiometrics") == before, "no prompt right after the user pressed Lock")
    #expect(lock.biometricOption != nil && h.app.phase == .locked(.manual))
    await lock.unlockWithBiometrics()
    #expect(h.app.phase == .unlocked)
}

@Test @MainActor func theLockScreenPromptsOncePerLockAndNeverAgainAfterACancel() async {
    let h = await lockedHarness()
    h.session.queueBiometric(.cancelled)
    let lock = LockModel(app: h.app)
    await lock.appeared()
    #expect(h.session.count("unlockWithBiometrics") == 1 && h.app.phase == .locked(nil))
    await lock.appeared()   // the window became key again: same lock, no second prompt
    await LockModel(app: h.app).appeared()   // even a new model for the same lock screen
    #expect(h.session.count("unlockWithBiometrics") == 1)

    // The button still works by hand.
    await lock.unlockWithBiometrics()
    #expect(h.session.count("unlockWithBiometrics") == 2 && h.app.phase == .unlocked)

    // A new lock is a new appearance: one prompt again.
    h.app.lock(reason: .sleep)
    await h.app.waitForLock()
    h.session.queueBiometric(.cancelled)
    let again = LockModel(app: h.app)
    await again.appeared()
    #expect(h.session.count("unlockWithBiometrics") == 3)
}

@Test @MainActor func aSuccessfulAutoPromptUnlocksWithoutAnyTap() async {
    let h = await lockedHarness()
    await LockModel(app: h.app).appeared()
    await untilSynced(h)
    #expect(h.app.phase == .unlocked && h.app.isVaultOnly)
}

@Test @MainActor func noAutoPromptWhenTheVaultKeyChangedElsewhere() async {
    // At launch with a pending keyset change.
    let launched = await lockedHarness(pending: true)
    #expect(launched.app.phase == .locked(.keysChanged))
    await LockModel(app: launched.app).appeared()
    #expect(launched.session.count("unlockWithBiometrics") == 0)

    // After a sync found the change while unlocked.
    let h = await Harness.unlocked()
    h.session.biometricKind = .touchID
    h.session.queue(.keysChanged)
    await h.app.syncNow()
    #expect(h.app.phase == .locked(.keysChanged))
    await LockModel(app: h.app).appeared()
    #expect(h.session.count("unlockWithBiometrics") == 0)
}

@Test @MainActor func noAutoPromptWithoutAnOption() async {
    let h = await lockedHarness(kind: nil)
    await LockModel(app: h.app).appeared()
    #expect(h.session.count("unlockWithBiometrics") == 0)
}

// MARK: Mac: the sensor waits in our own window

@Test @MainActor func theLockScreenInFrontUnlocksWithTheFingerAloneEvenAfterAManualLock() async {
    let h = await unlockedVaultOnly()
    h.app.lock(reason: .manual)
    await h.app.waitForLock()
    let lock = LockModel(app: h.app)
    await lock.cameToFront()
    #expect(lock.asksForTouchID && lock.surface != nil)
    h.session.touch(.unlocked)
    await eventually("not unlocked") { h.app.phase == .unlocked }
    #expect(h.app.isVaultOnly)
}

@Test @MainActor func aLockScreenThatIsNotInFrontDoesNotListen() async {
    let h = await lockedHarness()
    let lock = LockModel(app: h.app)
    await lock.prepare()
    #expect(lock.asksForTouchID && lock.surface == nil, "shows it, but the finger may be meant for another app")
    await lock.cameToFront()
    lock.stopListening()
    #expect(lock.surface == nil && lock.asksForTouchID)
    h.session.touch(.unlocked)
    try? await Task.sleep(for: .milliseconds(30))
    #expect(h.app.phase == .locked(nil))

    await lock.cameToFront()   // in front again: listens again
    await eventually("not unlocked") { h.app.phase == .unlocked }
}

@Test @MainActor func onlyOneOfOurWindowsListens() async {
    let h = await lockedHarness()
    let window = LockModel(app: h.app), panel = LockModel(app: h.app, isMenuBar: true)
    await window.cameToFront()
    await panel.cameToFront()
    #expect(window.surface == nil && panel.surface != nil)
    panel.stopListening()
}

@Test @MainActor func usingThePasswordStopsTheSensorForThisLockOnly() async {
    let h = await lockedHarness()
    let lock = LockModel(app: h.app)
    await lock.cameToFront()
    lock.usePassword()
    #expect(!lock.asksForTouchID && lock.surface == nil && lock.biometricOption == .touchID)
    await lock.cameToFront()
    #expect(!lock.asksForTouchID, "the window was left and came back: still the password")
    lock.password = "test-only password"
    await lock.unlock()   // at once, while the stopped sensor is still ending
    #expect(h.app.phase == .unlocked && !h.app.isVaultOnly)

    h.app.lock(reason: .manual)
    await h.app.waitForLock()
    await lock.cameToFront()
    #expect(lock.asksForTouchID && lock.surface != nil, "a new lock starts with the finger again")
    lock.disappeared()
}

@Test @MainActor func afterALockoutThePasswordFieldIsShownWithTheReason() async {
    let h = await lockedHarness()
    let lock = LockModel(app: h.app)
    await lock.cameToFront()
    h.session.touch(.lockedOut)
    await eventually("still asking") { !lock.asksForTouchID }
    #expect(lock.biometricNotice == .lockedOut && lock.surface == nil && !lock.needsRetry)
}

@Test @MainActor func aChangedVaultKeyShowsThePasswordField() async {
    let h = await lockedHarness(pending: true)
    let lock = LockModel(app: h.app)
    await lock.cameToFront()
    #expect(!lock.asksForTouchID && h.session.count("askOnSurface") == 0)
}

// MARK: settings

@Test @MainActor func turningBiometricUnlockOnNeedsThePasswordAndEmptiesTheField() async throws {
    let h = await Harness.unlocked()
    h.session.biometricKind = .faceID
    let settings = try #require(SettingsModel(app: h.app))
    await settings.refreshBiometrics()
    #expect(settings.biometricStatus == BiometricStatus(availability: .available(.faceID), isOn: false))

    let prompt = try #require(settings.beginEnableBiometricUnlock())
    #expect(h.session.count("enableBiometricUnlock") == 0)   // nothing happens before the password
    prompt.password = "test-only password"
    await prompt.confirm()
    #expect(prompt.password.isEmpty && prompt.isDone && prompt.error == nil)
    #expect(h.session.passwords.last == "test-only password")
    #expect(settings.passwordPrompt == nil && settings.biometricStatus.isOn)
    #expect(retainedStrings(in: prompt).allSatisfy { !$0.contains("test-only password") })
}

@Test @MainActor func aWrongPasswordDoesNotTurnItOnAndTheFieldIsEmptied() async throws {
    let h = await Harness.unlocked()
    h.session.biometricKind = .touchID
    h.session.enableError = .couldNotUnlock
    let settings = try #require(SettingsModel(app: h.app))
    await settings.refreshBiometrics()
    let prompt = try #require(settings.beginEnableBiometricUnlock())
    prompt.password = "wrong password"
    await prompt.confirm()
    #expect(prompt.error == .couldNotUnlock && prompt.password.isEmpty && !prompt.isDone)
    #expect(!settings.biometricStatus.isOn && settings.passwordPrompt != nil)
    #expect(retainedStrings(in: prompt).allSatisfy { !$0.contains("wrong password") })

    settings.dismissPasswordPrompt()
    #expect(settings.passwordPrompt == nil && prompt.isCancelled && prompt.password.isEmpty)
}

@Test @MainActor func theRowCannotBeTurnedOnWhenBiometricsAreUnavailableOrAlreadyOn() async throws {
    let h = await Harness.unlocked()
    let settings = try #require(SettingsModel(app: h.app))
    await settings.refreshBiometrics()
    #expect(settings.beginEnableBiometricUnlock() == nil)

    h.session.biometricKind = .touchID
    await settings.refreshBiometrics()
    let prompt = try #require(settings.beginEnableBiometricUnlock())
    prompt.password = "test-only password"
    await prompt.confirm()
    #expect(settings.beginEnableBiometricUnlock() == nil)   // already on
}

@Test @MainActor func turningItOffNeedsNoPassword() async throws {
    let h = await Harness.unlocked()
    h.session.biometricKind = .touchID
    let settings = try #require(SettingsModel(app: h.app))
    await settings.refreshBiometrics()
    let prompt = try #require(settings.beginEnableBiometricUnlock())
    prompt.password = "test-only password"
    await prompt.confirm()
    let before = h.session.passwords.count

    await settings.disableBiometricUnlock()
    #expect(!settings.biometricStatus.isOn && h.session.count("disableBiometricUnlock") == 1)
    #expect(h.session.passwords.count == before && settings.passwordPrompt == nil)
}

// MARK: vault-only sessions refuse guarded operations (passwordRequired -> password prompt)

@Test @MainActor func aVaultOnlySessionAsksForThePasswordBeforeExportingThenRetries() async throws {
    let h = await unlockedVaultOnly()
    let settings = try #require(SettingsModel(app: h.app))
    #expect(settings.isVaultOnly)

    #expect(await settings.exportVault() == nil)
    #expect(settings.error == nil)   // not an error: a prompt
    let prompt = try #require(settings.passwordPrompt)
    #expect(prompt.purpose == .stepUp && h.session.count("reauthenticate") == 0)

    prompt.password = "test-only password"
    await prompt.confirm()
    #expect(prompt.password.isEmpty && h.session.passwords.last == "test-only password")
    #expect(!h.app.isVaultOnly && !settings.isVaultOnly)
    #expect(settings.passwordPrompt == nil)
    guard case .export(let file)? = settings.takePromptResult() else { Issue.record("no export"); return }
    #expect(file.contains("export"))
    #expect(h.session.count("exportVault") == 2)
    #expect(settings.takePromptResult() == nil)

    #expect(await settings.exportVault() != nil)   // a full session: no prompt any more
    #expect(settings.passwordPrompt == nil)
}

@Test @MainActor func aWrongPasswordLeavesTheSessionVaultOnlyAndExportsNothing() async throws {
    let h = await unlockedVaultOnly()
    let settings = try #require(SettingsModel(app: h.app))
    _ = await settings.exportVault()
    let prompt = try #require(settings.passwordPrompt)
    h.session.reauthError = .couldNotUnlock
    prompt.password = "wrong"
    await prompt.confirm()
    #expect(prompt.error == .couldNotUnlock && prompt.password.isEmpty)
    #expect(h.app.isVaultOnly && settings.takePromptResult() == nil)
    #expect(h.session.count("exportVault") == 1)
}

@Test @MainActor func aNewRecoveryKeyAndADeviceRevocationAskForThePasswordToo() async throws {
    let h = await unlockedVaultOnly()
    let settings = try #require(SettingsModel(app: h.app))
    #expect(await settings.replaceRecoveryKey() == nil)
    let prompt = try #require(settings.passwordPrompt)
    prompt.password = "test-only password"
    await prompt.confirm()
    guard case .kit(let kit)? = settings.takePromptResult() else { Issue.record("no kit"); return }
    #expect(kit.recoveryKeyText == "UKR1-NEW-RECOVERY-KEY-WXYZ")

    // Back to a biometric session, then revoke another device.
    h.app.lock()
    await h.app.waitForLock()
    h.session.setUnlocked(false)
    let lock = LockModel(app: h.app)
    await lock.refreshBiometrics()
    await lock.unlockWithBiometrics()
    await untilSynced(h)
    #expect(h.app.isVaultOnly)
    h.session.deviceList = [
        DeviceRecord(deviceId: "OTHER", name: "iPad", platform: "ios", clientVersion: "1", createdAt: 1, lastSeenAt: 2, revokedAt: nil)
    ]
    let devices = try #require(DevicesModel(app: h.app, ownDeviceId: "DEV"))
    await devices.load()
    await devices.revoke(try #require(devices.devices.first))
    #expect(devices.error == nil)
    let revokePrompt = try #require(devices.passwordPrompt)
    revokePrompt.password = "test-only password"
    await revokePrompt.confirm()
    #expect(devices.passwordPrompt == nil && devices.devices.first?.isRevoked == true && devices.offerVaultKeyChange)
    #expect(!h.app.isVaultOnly)
}

@Test @MainActor func theRecoveryKeyDialogUpgradesABiometricSessionWithItsOwnPassword() async throws {
    // The dialog already asked for the password: no second prompt, the session upgrades, the key comes back.
    let h = await unlockedVaultOnly()
    let settings = try #require(SettingsModel(app: h.app))
    let kit = await settings.replaceRecoveryKey(password: "test-only password")
    #expect(kit?.recoveryKeyText == "UKR1-NEW-RECOVERY-KEY-WXYZ")
    #expect(settings.passwordPrompt == nil && settings.error == nil && !h.app.isVaultOnly)

    // A wrong password changes nothing and says so.
    h.app.lock()
    await h.app.waitForLock()
    h.session.setUnlocked(false)
    let lock = LockModel(app: h.app)
    await lock.refreshBiometrics()
    await lock.unlockWithBiometrics()
    await untilSynced(h)
    #expect(h.app.isVaultOnly)
    h.session.reauthError = .couldNotUnlock
    let again = try #require(SettingsModel(app: h.app))
    #expect(await again.replaceRecoveryKey(password: "wrong") == nil)
    #expect(again.error == .couldNotUnlock && h.app.isVaultOnly)
    #expect(h.session.count("replaceRecoveryKey") == 1)
}

@Test @MainActor func keyChangesWithThePasswordInHandNeedNoExtraPrompt() async throws {
    // These take the password themselves; the session upgrades inside (VaultSession.requirePasswordSession).
    let h = await unlockedVaultOnly()
    let settings = try #require(SettingsModel(app: h.app))
    #expect(await settings.rotateSecretKey(password: "test-only password") != nil)
    #expect(settings.passwordPrompt == nil && settings.error == nil)
}

@Test @MainActor func lockingAndRevocationClearTheVaultOnlyIndicator() async {
    let h = await unlockedVaultOnly()
    #expect(h.app.isVaultOnly)
    h.app.lock()
    #expect(!h.app.isVaultOnly)
    await h.app.waitForLock()

    let r = await unlockedVaultOnly()
    await r.app.deviceWasRevoked()
    #expect(!r.app.isVaultOnly)
}
