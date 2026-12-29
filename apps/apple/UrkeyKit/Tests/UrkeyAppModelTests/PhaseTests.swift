import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// Every transition of the table in design §5.2, plus the sync states shown inside `unlocked`.

// MARK: launching

@Test @MainActor func launchingWithoutAnAccountShowsWelcome() async {
    let h = Harness()
    #expect(h.app.phase == .launching)
    await h.app.launch()
    #expect(h.app.phase == .welcome)
}

@Test @MainActor func launchingWithASavedAccountShowsTheLockScreen() async {
    let h = Harness(saved: true)
    await h.app.launch()
    #expect(h.app.phase == .locked(nil))
    #expect(h.app.vault == nil)   // nothing decrypted exists yet
    #expect(!h.app.finishSetupNeeded && !h.app.needsNewSecretKey)
}

@Test @MainActor func aPendingKeysetChangeIsTheLockReasonAtLaunch() async {
    var profile = Harness().session.profileValue
    profile.pendingAccount = .object(["keyset_version": .number(2)])
    let h = Harness(saved: true, profile: profile)
    await h.app.launch()
    #expect(h.app.phase == .locked(.keysChanged))
}

@Test @MainActor func anUnconfirmedKitAndARotatedSecretKeyAreRemembered() async {
    var profile = Harness().session.profileValue
    profile.kitConfirmed = false
    profile.needsSecretKey = true
    let h = Harness(saved: true, profile: profile)
    await h.app.launch()
    #expect(h.app.finishSetupNeeded && h.app.needsNewSecretKey)
}

@Test @MainActor func anAccountThatCannotBeOpenedFallsBackToWelcomeWithTheReason() async {
    let h = Harness(saved: true)
    h.accounts.openError = .invalid("profile version")
    await h.app.launch()
    #expect(h.app.phase == .welcome && h.app.launchError == .invalid("profile version"))
}

@Test @MainActor func launchingTwiceDoesNothingTheSecondTime() async {
    let h = Harness(saved: true)
    await h.app.launch()
    h.accounts.saved = nil
    await h.app.launch()
    #expect(h.app.phase == .locked(nil))
}

// MARK: welcome -> create / sign in / recovery

@Test @MainActor func creatingAnAccountShowsTheKitThenUnlocksOnceConfirmed() async throws {
    let h = Harness()
    await h.app.launch()
    let onboarding = OnboardingModel(app: h.app)
    onboarding.email = "alice@example.test"
    onboarding.password = "a long enough password"
    onboarding.confirmPassword = "a long enough password"
    await onboarding.create()

    guard case .emergencyKit(let kit) = h.app.phase else { Issue.record("expected the kit screen"); return }
    #expect(kit.recoveryKeyText.hasPrefix("UKR1-") && kit.secretKeyText.hasPrefix("UK1-"))
    #expect(h.accounts.created.first?.password == "a long enough password")
    #expect(h.app.vault == nil)   // not unlocked into the app until the kit is confirmed

    kit.confirmationInput = "wrong"
    await kit.confirm()
    #expect(kit.confirmationWrong && h.app.phase == .emergencyKit(kit))
    #expect(h.session.count("confirmKit") == 0)

    kit.confirmationInput = "d3f9"   // the last four characters, any case, hyphens ignored
    await kit.confirm()
    #expect(h.app.phase == .unlocked && h.app.vault != nil)
    #expect(h.session.count("confirmKit") == 1)
    #expect(kit.recoveryKeyText.isEmpty && kit.secretKeyText.isEmpty)   // the texts are dropped
}

@Test @MainActor func signingInGoesStraightToUnlocked() async {
    let h = Harness()
    await h.app.launch()
    let onboarding = OnboardingModel(app: h.app)
    onboarding.go(to: .signIn)
    onboarding.email = "alice@example.test"
    onboarding.password = "a long enough password"
    onboarding.secretKeyText = "UK1-VALID-KEY"
    await onboarding.signIn()
    #expect(h.app.phase == .unlocked && h.app.vault != nil)
    #expect(h.accounts.signIns.first?.key == "UK1-VALID-KEY")
}

@Test @MainActor func recoveryTakesTheKeyThenTheNewPasswordThenShowsTheNewKit() async {
    let h = Harness()
    await h.app.launch()
    let onboarding = OnboardingModel(app: h.app)
    onboarding.go(to: .recoverKey)
    onboarding.email = "alice@example.test"
    onboarding.recoveryKeyText = "UKR1-THE-OLD-RECOVERY-KEY"
    await onboarding.beginRecovery()
    #expect(onboarding.step == .recoverNewPassword)
    #expect(h.accounts.recoveries.first?.key == "UKR1-THE-OLD-RECOVERY-KEY")
    #expect(h.app.phase == .welcome)   // nothing changed yet

    onboarding.newPassword = "a brand new password"
    onboarding.confirmNewPassword = "a brand new password"
    await onboarding.finishRecovery()
    guard case .emergencyKit = h.app.phase else { Issue.record("expected the new kit"); return }
    #expect(h.accounts.recovery.newPasswords == ["a brand new password"])
}

@Test @MainActor func cancellingARecoveryRemovesTheAttemptAndGoesBack() async {
    let h = Harness()
    await h.app.launch()
    let onboarding = OnboardingModel(app: h.app)
    onboarding.go(to: .recoverKey)
    onboarding.email = "alice@example.test"
    onboarding.recoveryKeyText = "UKR1-KEY"
    await onboarding.beginRecovery()
    await onboarding.cancelRecovery()
    #expect(h.accounts.recovery.cancelled && onboarding.step == .welcome && h.app.phase == .welcome)
}

// MARK: locked -> unlocked, forgot password

@Test @MainActor func unlockingMovesToUnlockedAndStartsSyncing() async {
    let h = Harness(saved: true)
    await h.app.launch()
    h.session.setUnlocked(false)
    let lock = LockModel(app: h.app)
    lock.password = "test-only password"
    await lock.unlock()
    await untilSynced(h)
    #expect(h.app.phase == .unlocked && h.app.vault != nil)
    #expect(h.session.passwords == ["test-only password"])
    #expect(h.session.count("sync") >= 1)
}

@Test @MainActor func aWrongPasswordStaysLockedWithOneGenericError() async {
    let h = Harness(saved: true)
    await h.app.launch()
    h.session.unlockError = .couldNotUnlock
    let lock = LockModel(app: h.app)
    lock.password = "wrong"
    await lock.unlock()
    #expect(h.app.phase == .locked(nil) && lock.error == .couldNotUnlock && h.app.vault == nil)
    #expect(lock.password.isEmpty)
}

@Test @MainActor func aMissingSecretKeyIsAskedForThenStored() async {
    var profile = Harness().session.profileValue
    profile.needsSecretKey = true
    let h = Harness(saved: true, profile: profile)
    await h.app.launch()
    let lock = LockModel(app: h.app)
    #expect(lock.needsNewSecretKey)
    h.session.unlockError = .secretKeyMissing
    lock.password = "test-only password"
    await lock.unlock()
    #expect(lock.error == .secretKeyMissing)
    #expect(lock.needsNewSecretKey, "a lost Secret Key shows the field to enter it again")

    lock.secretKeyText = "UK1-FROM-THE-NEW-KIT"
    await lock.submitNewSecretKey()
    #expect(h.session.secretKeysEntered == ["UK1-FROM-THE-NEW-KIT"] && !lock.needsNewSecretKey && lock.secretKeyText.isEmpty)
}

@Test @MainActor func forgettingThePasswordRemovesTheLocalAccountAndShowsWelcome() async {
    let h = Harness(saved: true)
    await h.app.launch()
    await LockModel(app: h.app).forgotPassword()
    #expect(h.app.phase == .welcome && h.session.count("removeLocalAccount") == 1)
}

// MARK: unlocked -> locked

@Test(arguments: [LockReason.manual, .idle(minutes: 10), .sleep, .screenLocked, .userSwitch])
@MainActor func everyLockReasonLocksAtOnceAndWipesTheCore(reason: LockReason) async {
    let h = await Harness.unlocked()
    h.app.lock(reason: reason)
    // Immediately, before the core has finished: the models are gone.
    #expect(h.app.phase == .locked(reason) && h.app.vault == nil)
    await h.app.waitForLock()
    let coreUnlocked = await h.session.isUnlocked
    #expect(h.session.count("lock") == 1 && !coreUnlocked)
}

@Test @MainActor func lockingWhileNotUnlockedChangesNothing() async {
    let h = Harness(saved: true)
    await h.app.launch()
    h.app.lock(reason: .sleep)
    #expect(h.app.phase == .locked(nil))
    await h.app.waitForLock()
    #expect(h.session.count("lock") == 0)
}

@Test @MainActor func aKeysetChangeLocksWithItsOwnReason() async {
    let h = await Harness.unlocked()
    h.session.queue(.keysChanged)
    await h.app.syncNow()
    #expect(h.app.phase == .locked(.keysChanged) && h.app.vault == nil)
}

// MARK: revoked

@Test @MainActor func aRevokedDeviceShowsTheRevokedScreenWithItsPendingCount() async {
    let h = await Harness.unlocked()
    h.session.pendingOnRevoke = 4
    h.session.queue(.revoked)
    await h.app.syncNow()
    #expect(h.app.phase == .revoked(pending: 4) && h.app.vault == nil)
}

@Test @MainActor func aLockedDeviceCanBeFoundRevokedToo() async {
    let h = Harness(saved: true)
    await h.app.launch()
    await h.app.deviceWasRevoked()
    #expect(h.app.phase == .revoked(pending: 0))
}

@Test @MainActor func aRevokedDeviceCanExportThenRemoveItselfAndReturnToWelcome() async throws {
    let h = await Harness.unlocked()
    h.session.pendingOnRevoke = 2
    await h.app.deviceWasRevoked()
    let file = try await h.app.exportUnsynced(password: SecretBytes(utf8: "test-only password"))
    #expect(file.contains("export") && h.session.passwords.contains("test-only password"))
    try await h.app.removeLocalAccount()
    #expect(h.app.phase == .welcome)
}

@Test @MainActor func signingOutOfSettingsReturnsToWelcome() async throws {
    let h = await Harness.unlocked()
    try await h.app.signOut()
    #expect(h.app.phase == .welcome && h.app.vault == nil && h.session.count("signOut") == 1)
}

// MARK: sync state inside `unlocked`

@Test @MainActor func syncOutcomesBecomeIndicatorStatesWithoutLeavingUnlocked() async {
    let h = await Harness.unlocked()
    let attention = SyncCounts(pending: 0, conflicts: 2, quarantined: 1, failed: 0, rollback: false, unreadEvents: 0)
    let cases: [(SyncOutcome, SyncUIState)] = [
        (.synced(zeroCounts, needsSecretKey: false), .synced),
        (.synced(attention, needsSecretKey: false), .needsAttention(3)),
        (.updateRequired, .updateRequired),
        (.unknownDevice, .unknownDevice),
        (.rateLimited, .error),
        (.failed("boom"), .error),
    ]
    for (outcome, expected) in cases {
        h.session.queue(outcome)
        await h.app.syncNow()
        #expect(h.app.syncState == expected)
        #expect(h.app.phase == .unlocked)   // the vault stays usable in every one of them (R-SYNC-2)
    }
}

@Test @MainActor func offlineShowsHowManyChangesAreWaiting() async {
    let h = await Harness.unlocked()
    h.session.queue(.synced(SyncCounts(pending: 5, conflicts: 0, quarantined: 0, failed: 0, rollback: false, unreadEvents: 0), needsSecretKey: false))
    await h.app.syncNow()
    h.session.queue(.offline)
    await h.app.syncNow()
    #expect(h.app.syncState == .offline(pending: 5) && h.app.phase == .unlocked)
}

@Test @MainActor func aRotatedSecretKeyFromSyncIsRemembered() async {
    let h = await Harness.unlocked()
    h.session.queue(.synced(zeroCounts, needsSecretKey: true))
    await h.app.syncNow()
    #expect(h.app.needsNewSecretKey)
}

@Test @MainActor func syncRunsOnUnlockEveryMinuteAndAfterALocalEditButNotAfterALock() async {
    let h = await Harness.unlocked()
    let afterUnlock = h.session.count("sync")
    #expect(afterUnlock >= 1)

    await advance(h.clock, by: .seconds(60))
    await eventually("no sync after a minute") { h.session.count("sync") > afterUnlock }
    #expect(h.session.count("sync") == afterUnlock + 1)

    h.app.localEditHappened()
    await untilTimer(on: h.clock, endsWithin: .seconds(2))
    h.clock.advance(by: .seconds(1))   // inside the 2 s quiet period: nothing yet
    await settle()
    #expect(h.session.count("sync") == afterUnlock + 1)
    h.clock.advance(by: .seconds(1))
    await eventually("no sync after the edit") { h.session.count("sync") > afterUnlock + 1 }
    #expect(h.session.count("sync") == afterUnlock + 2)

    h.app.lock()
    await h.app.waitForLock()
    let afterLock = h.session.count("sync")
    h.clock.advance(by: .seconds(300))
    await settle()
    #expect(h.session.count("sync") == afterLock)   // the loop stopped with the lock
}

@Test @MainActor func aSyncAnswerThatArrivesAfterALockIsIgnored() async {
    let h = await Harness.unlocked()
    h.app.lock()
    h.session.queue(.revoked)   // would show the revoked screen if it were applied
    await h.app.syncNow()       // not unlocked any more: does nothing
    #expect(h.app.phase == .locked(.manual))
}

/// The cycle is already running when the vault locks: its late answer must not change the screen.
@Test @MainActor func aSyncAnswerThatArrivesWhileLockingDoesNotOverrideTheLockScreen() async {
    let h = await Harness.unlocked()
    let held = h.session.holdNextSync()
    h.session.queue(.revoked)   // would show the revoked screen if it were applied
    let cycle = Task { await h.app.syncNow() }
    for await _ in held.reached { break }   // the cycle is running
    h.app.lock()
    held.release.yield()
    await cycle.value
    #expect(h.app.phase == .locked(.manual) && h.app.vault == nil)
}
