import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// The macOS menu bar extra's model (docs/ux/menu-bar-quick-access.md). Fakes only: no real hotkey,
// browser, login item or clipboard. Test data only.

@MainActor private final class FakeOpener: URLOpening {
    var opened: [URL] = []
    func open(_ url: URL) { opened.append(url) }
}

@MainActor private final class FakeHotkeys: GlobalHotkeyRegistering {
    var registered: QuickAccessHotkey?
    var registerCalls = 0, unregisterCalls = 0
    var failing = false
    var handler: (@MainActor () -> Void)?
    struct Taken: Error {}
    func register(_ hotkey: QuickAccessHotkey, handler: @escaping @MainActor () -> Void) throws {
        registerCalls += 1
        if failing { throw Taken() }
        registered = hotkey
        self.handler = handler
    }
    func unregister() { unregisterCalls += 1; registered = nil; handler = nil }
}

@MainActor private final class FakeLoginItem: LoginItemControlling {
    var isEnabled = false
    var fails = false
    struct Refused: Error {}
    func setEnabled(_ on: Bool) throws {
        if fails { throw Refused() }
        isEnabled = on
    }
}

private let secretPassword = "test-only-Pw-7q2x"
private let secretCode = "123456"   // FakeData's one-time code

@MainActor private struct Bar {
    let h: Harness
    let model: MenuBarModel
    let opener: FakeOpener
    let hotkeys: FakeHotkeys
    let login: FakeLoginItem

    /// A search that every item matches.
    @MainActor func search() async {
        h.data.searchIds = h.data.items.map(\.id)
        model.query = "a"
        await model.refresh()
    }
}

private func login(
    _ id: String, _ title: String, user: String = "", host: String = "", totp: Bool = false,
    favorite: Bool = false, updated: String = "2026-11-27T10:00:00Z"
) -> ItemSummary {
    ItemSummary(
        id: id, type: "login", title: title, subtitle: user, favorite: favorite, tags: [], pending: false,
        conflict: false, editable: true, hasTotp: totp, host: host, updatedAt: updated)
}

@MainActor private func unlockedBar() async -> Bar {
    let h = await Harness.unlocked()
    h.data.items = [
        login("1", "Bank", user: "alice", host: "bank.example.com", favorite: true),
        login("2", "GitHub", user: "alice@example.test", host: "github.com", totp: true, updated: "2026-11-28T10:00:00Z"),
        login("3", "Work", host: "work.example.org"),
        summary("4", "Router notes", type: "note"),
        summary("5", "Build server", type: "ssh_key"),
    ]
    h.data.setSecret("1", .password, secretPassword)
    h.data.setSecret("1", .username, "alice")
    await h.app.vault?.reload()
    let opener = FakeOpener(), hotkeys = FakeHotkeys(), loginItem = FakeLoginItem()
    let model = MenuBarModel(app: h.app, opener: opener, registrar: hotkeys, loginItem: loginItem)
    h.app.menuBar = model
    return Bar(h: h, model: model, opener: opener, hotkeys: hotkeys, login: loginItem)
}

@MainActor private func lockedModel(biometric: BiometricKind? = nil) async -> (Harness, MenuBarModel) {
    let h = Harness(saved: true)
    h.session.biometricKind = biometric
    await h.app.launch()
    return (h, MenuBarModel(app: h.app, opener: FakeOpener(), registrar: FakeHotkeys(), loginItem: FakeLoginItem()))
}

// MARK: state

@Test @MainActor func theStateFollowsTheAppPhase() async {
    let bar = await unlockedBar()
    #expect(bar.model.state == .unlocked)
    bar.h.app.lock()
    #expect(bar.model.state == .locked)
    let fresh = Harness(saved: true)
    let model = MenuBarModel(app: fresh.app, opener: FakeOpener(), registrar: FakeHotkeys(), loginItem: FakeLoginItem())
    #expect(model.state == .unavailable, "launching: nothing to search")
    #expect(model.setupState == .other)
    await fresh.app.launch()
    #expect(model.state == .locked)
}

@Test @MainActor func withoutAnAccountThePopoverOffersToSetUpUrKey() async {
    let fresh = Harness(saved: false)
    let model = MenuBarModel(app: fresh.app, opener: FakeOpener(), registrar: FakeHotkeys(), loginItem: FakeLoginItem())
    await fresh.app.launch()
    #expect(model.state == .unavailable)
    #expect(model.setupState == .notSetUp)
}

// MARK: search shows summaries only

@Test @MainActor func nothingIsListedOrCopiedUntilSomethingIsTyped() async {
    let bar = await unlockedBar()
    await bar.model.popoverDidOpen()
    #expect(bar.model.rows.isEmpty && bar.model.highlighted == nil && !bar.model.foundNothing && !bar.model.hasNoLogins)
    #expect(!(await bar.model.performPrimaryAction()))
    await bar.model.copyFromHighlighted(.username)
    #expect(bar.h.board.changeCount == 0, "no key copies from a login that is not shown")

    await bar.search()
    #expect(bar.model.rows.count == 3)
    bar.model.query = " "
    #expect(!(await bar.model.performPrimaryAction()), "cleared: the rows of the last search are gone")
    #expect(bar.model.rows.isEmpty && bar.h.board.changeCount == 0)
}

@Test @MainActor func itSaysThatNothingMatchesOnlyWhenTheSearchIsDone() async {
    let bar = await unlockedBar()
    bar.model.query = "x"
    #expect(!bar.model.foundNothing, "still searching")
    await bar.model.refresh()
    #expect(bar.model.foundNothing)
    bar.h.data.items = [summary("4", "Router notes", type: "note")]
    await bar.h.app.vault?.reload()
    #expect(bar.model.hasNoLogins)
}

@Test @MainActor func aSearchListsLoginsAsSummaries() async {
    let bar = await unlockedBar()
    await bar.search()
    #expect(bar.model.rows.map(\.id) == ["1", "2", "3"], "logins only, sorted by title")
    #expect(bar.model.rows[0] == MenuBarRow(id: "1", title: "Bank", detail: "alice", host: "bank.example.com", hasUsername: true, hasPassword: true, hasTotp: false, hasWebsite: true))
    #expect(bar.model.rows[2].detail == "work.example.org", "no username: the host")
    #expect(!bar.model.rows[2].hasUsername)
    #expect(bar.model.rows[1].hasTotp)
    #expect(bar.model.selectedIndex == 0)
}

@Test @MainActor func aSearchShowsNoMoreThanEight() async {
    let bar = await unlockedBar()
    bar.h.data.items = (1...12).map { login("\($0)", "Login \($0)") }
    await bar.h.app.vault?.reload()
    bar.h.data.searchIds = bar.h.data.items.map(\.id)
    bar.model.query = "login"
    await bar.model.refresh()
    #expect(bar.model.rows.count == MenuBarModel.maxRows)
}

@Test @MainActor func searchResultsAreSummariesAndNeverHoldASecret() async {
    let bar = await unlockedBar()
    bar.h.data.searchIds = ["2", "4", "1"]
    bar.model.query = "a"
    await bar.model.refresh()
    #expect(bar.model.rows.map(\.id) == ["1", "2"], "sorted by title, notes and SSH keys left out")
    await bar.model.copyPassword("1")
    await bar.model.copy(.oneTimeCode, of: "2")
    let kept = retainedStrings(in: bar.model)
    #expect(!kept.contains { $0.contains(secretPassword) || $0.contains(secretCode) }, "not in any state, not in the message")
}

@Test @MainActor func arrowKeysMoveTheSelectionAndStopAtTheEnds() async {
    let bar = await unlockedBar()
    await bar.search()
    bar.model.moveSelection(by: -1)
    #expect(bar.model.selectedIndex == 0)
    bar.model.moveSelection(by: 1)
    bar.model.moveSelection(by: 1)
    bar.model.moveSelection(by: 1)
    #expect(bar.model.selectedIndex == 2)
}

@Test @MainActor func theMenuBarDoesNotSearchOrActWhileLocked() async {
    let bar = await unlockedBar()
    bar.h.app.lock()
    bar.model.query = "bank"
    bar.h.data.searchIds = ["1"]
    await bar.model.refresh()
    #expect(bar.model.rows.isEmpty && bar.model.selectedIndex == nil)
    await bar.model.copyPassword("1")
    #expect(bar.h.board.contents == nil && bar.h.board.changeCount == 0, "nothing touched the clipboard")
    #expect(!(await bar.model.openInApp("1")))
}

// MARK: copy actions: ClipboardService only, value dropped

@Test @MainActor func copyPasswordGoesThroughTheClipboardServiceAndClearsAfter90Seconds() async {
    let bar = await unlockedBar()
    await bar.model.copyPassword("1")
    #expect(bar.h.board.contents == secretPassword)
    #expect(bar.model.feedback == "Password copied · clears in 30 s")
    #expect(bar.model.copiedRow == "1", "its row says so")
    await advance(bar.h.clock, by: .seconds(90), ending: 3)   // the clipboard, the message and the sync loop
    await eventually("not cleared") { bar.h.board.contents == nil && bar.model.feedback == nil }
    #expect(bar.h.board.contents == nil, "cleared after 30 s")
    #expect(bar.model.feedback == nil && bar.model.copiedRow == nil, "and the message is gone")
}

@Test @MainActor func copyUsernameAndOneTimeCodeUseTheSamePath() async {
    let bar = await unlockedBar()
    await bar.model.copy(.username, of: "1")
    #expect(bar.h.board.contents == "alice")
    #expect(bar.model.feedback == "Username copied · clears in 30 s")
    #expect(bar.model.copiedField == .username, "the check is on its button")
    #expect(bar.model.copiedNote == "Copied · clears in 30 s")
    await bar.model.copy(.oneTimeCode, of: "2")
    #expect(bar.h.board.contents == secretCode)
    #expect(bar.model.feedback == "One-time code copied · clears in 30 s")
}

@Test @MainActor func returnCopiesThePasswordOfTheHighlightedRow() async {
    let bar = await unlockedBar()
    await bar.search()
    bar.model.moveSelection(by: 1)
    bar.model.moveSelection(by: -1)
    #expect(bar.model.highlighted?.id == "1")
    #expect(await bar.model.performPrimaryAction(), "copied, so the panel closes")
    #expect(bar.h.board.contents == secretPassword)
}

@Test @MainActor func returnFasterThanTheSearchNeverCopiesFromTheOldRows() async {
    let bar = await unlockedBar()
    bar.h.data.setSecret("2", .password, "test-only-other")
    bar.h.data.searchIds = ["1"]
    bar.model.query = "bank"
    await bar.model.refresh()
    bar.h.data.searchIds = ["2"]
    bar.model.query = "git"   // typed, not searched yet: the row on screen is still Bank
    #expect(bar.model.rows.map(\.id) == ["1"])
    #expect(await bar.model.performPrimaryAction())
    #expect(bar.h.board.contents == "test-only-other")

    bar.h.data.searchIds = []
    bar.model.query = "nothing"
    #expect(!(await bar.model.performPrimaryAction()), "no match: nothing copied, the panel stays open")
    #expect(bar.h.board.contents == "test-only-other")
}

@Test @MainActor func aReturnThatCopiesNothingLeavesThePanelOpen() async {
    let bar = await unlockedBar()
    bar.h.data.searchIds = ["3"]   // no secret stored: the fake throws
    bar.model.query = "work"
    #expect(!(await bar.model.performPrimaryAction()))
    #expect(bar.model.feedback == "Password could not be copied.")
    bar.h.app.lock()
    #expect(!(await bar.model.performPrimaryAction()))
    #expect(bar.h.board.changeCount == 0)
}

@Test @MainActor func theCopyKeysUseTheHighlightedRowAndSayWhatItDoesNotHave() async {
    let bar = await unlockedBar()
    await bar.search()
    bar.model.moveSelection(by: 1)
    #expect(bar.model.highlighted?.id == "2")
    await bar.model.copyFromHighlighted(.oneTimeCode)
    #expect(bar.h.board.contents == secretCode && bar.model.copiedField == .oneTimeCode)
    bar.model.moveSelection(by: -1)
    await bar.model.copyFromHighlighted(.username)
    #expect(bar.h.board.contents == "alice" && bar.model.copiedRow == "1")
    await bar.model.copyFromHighlighted(.oneTimeCode)
    #expect(bar.model.feedback == "Bank has no one-time code." && bar.model.copiedRow == nil)
    #expect(bar.h.board.contents == "alice", "the clipboard is as it was")
}

@Test @MainActor func aLoginWithoutAPasswordOffersNoneAndReturnCopiesTheUsername() async throws {
    let bar = await unlockedBar()
    bar.h.data.setFields("1", .object(["has_password": .bool(false)]))
    await bar.search()
    let row = try #require(bar.model.rows.first { $0.id == "1" })
    #expect(!row.hasPassword && row.hasUsername)
    #expect(bar.model.rows.filter(\.hasPassword).count == 2)
    await bar.model.copyMain(row)
    #expect(bar.h.board.contents == "alice")
}

@Test @MainActor func aFailedCopySaysSoWithoutAValue() async {
    let bar = await unlockedBar()
    await bar.model.copyPassword("3")   // no secret stored: the fake throws
    #expect(bar.model.feedback == "Password could not be copied." && bar.model.copiedRow == nil)
    #expect(bar.h.board.changeCount == 0)
}

@Test @MainActor func lockingClearsTheClipboardTheQueryTheRowsAndTheMessage() async {
    let bar = await unlockedBar()
    bar.h.data.searchIds = ["1"]
    bar.model.query = "bank"
    await bar.model.refresh()
    await bar.model.copyPassword("1")
    #expect(bar.h.board.contents != nil && !bar.model.rows.isEmpty)
    bar.h.app.lock()
    #expect(bar.model.query.isEmpty && bar.model.rows.isEmpty && bar.model.feedback == nil)
    #expect(bar.h.board.contents == nil, "the clipboard is cleared by the lock")
}

@Test @MainActor func anAutoLockClearsThePopoverToo() async {
    let bar = await unlockedBar()
    let autoLock = bar.h.app.makeAutoLock(idle: bar.h.idle, events: bar.h.events)
    bar.h.app.setAutoLockMinutes(5)
    autoLock.start()
    bar.model.query = "bank"
    bar.h.data.searchIds = ["1"]
    await bar.model.refresh()
    #expect(!bar.model.rows.isEmpty)
    bar.h.idle.set(300)
    await advance(bar.h.clock, by: .seconds(15))
    await eventually("not locked and cleared") { bar.h.app.phase != .unlocked && bar.model.rows.isEmpty }
    #expect(bar.h.app.phase == .locked(.idle(minutes: 5)))
    #expect(bar.model.query.isEmpty && bar.model.rows.isEmpty)
}

// MARK: idle clear

@Test @MainActor func theQueryIsDroppedThirtySecondsAfterThePopoverLostFocus() async {
    let bar = await unlockedBar()
    bar.model.query = "bank"
    bar.h.data.searchIds = ["1"]
    await bar.model.refresh()
    bar.model.popoverDidClose()
    await untilTimer(on: bar.h.clock, endsWithin: .seconds(30))
    bar.h.clock.advance(by: .seconds(29))
    await settle()
    #expect(!bar.model.rows.isEmpty, "still there at 29 s")
    bar.h.clock.advance(by: .seconds(1))
    await eventually("the rows are still there") { bar.model.rows.isEmpty }
    #expect(bar.model.query.isEmpty && bar.model.rows.isEmpty)
}

@Test @MainActor func reopeningInTimeKeepsTheQuery() async {
    let bar = await unlockedBar()
    bar.model.query = "bank"
    bar.h.data.searchIds = ["1"]
    await bar.model.refresh()
    bar.model.popoverDidClose()
    await untilTimer(on: bar.h.clock, endsWithin: .seconds(30))
    bar.h.clock.advance(by: .seconds(20))
    await bar.model.popoverDidOpen()
    bar.h.clock.advance(by: .seconds(60))
    await settle()
    #expect(bar.model.query == "bank")
}

// MARK: Open in UrKey and Open Website

@Test @MainActor func openInUrKeyUsesTheVaultsSingleOpenItemSlot() async throws {
    let bar = await unlockedBar()
    let vault = try #require(bar.h.app.vault)
    vault.filter = .favorites
    #expect(await bar.model.openInApp("2"))
    #expect(vault.detail?.id == "2" && vault.filter == .all)
    #expect(await bar.model.openInApp("1"))
    #expect(vault.detail?.id == "1", "never two decrypted items at once")
    bar.h.app.lock()
    #expect(vault.detail == nil)
}

@Test @MainActor func openWebsiteOpensOnlyHttpAndHttpsFromTheStoredUrl() async {
    let bar = await unlockedBar()
    bar.h.data.setFields("1", .object(["urls": .array([.object(["url": .string("https://bank.example.com/login")])])]))
    await bar.model.openWebsite("1")
    #expect(bar.opener.opened.map(\.absoluteString) == ["https://bank.example.com/login"])

    bar.h.data.setFields("2", .object(["urls": .array([.object(["url": .string("javascript:alert(1)")])])]))
    await bar.model.openWebsite("2")
    bar.h.data.setFields("3", .object(["urls": .array([.object(["url": .string("file:///etc/passwd")])])]))
    await bar.model.openWebsite("3")
    #expect(bar.opener.opened.count == 1, "other schemes are refused")
    #expect(bar.model.feedback == "No website to open.")
}

@Test func onlyWebSchemesWithAHostPass() {
    #expect(MenuBarModel.safeWebURL("http://a.example")?.host == "a.example")
    #expect(MenuBarModel.safeWebURL(" HTTPS://A.example/x ")?.scheme?.lowercased() == "https")
    for bad in ["javascript:alert(1)", "file:///etc/hosts", "ssh://host", "urkey://x", "data:text/html,hi", "a.example", "https://", ""] {
        #expect(MenuBarModel.safeWebURL(bad) == nil, "\(bad)")
    }
}

// MARK: locked popover

@Test @MainActor func theLockedPopoverOffersBiometricsOnlyWhenTheLockScreenWould() async {
    let (h, model) = await lockedModel(biometric: .touchID)
    #expect(model.biometricOption == nil)
    await model.popoverDidOpen()
    #expect(model.biometricOption == .touchID)
    h.session.biometricKind = nil
    await model.refreshBiometrics()
    #expect(model.biometricOption == nil)
}

@Test @MainActor func theOpenPopoverUnlocksWithTheFingerAloneAndStopsListeningWhenClosed() async {
    let (h, model) = await lockedModel(biometric: .touchID)
    h.app.menuBar = model
    h.data.items = [login("1", "Bank", user: "alice")]
    await model.popoverDidOpen()
    #expect(model.asksForTouchID && model.touchIDSurface != nil)
    await eventually("not asked") { h.session.count("askOnSurface") == 1 }
    model.popoverDidClose()
    #expect(model.touchIDSurface == nil)
    await eventually("still listening") { h.session.count("surfaceCancelled") == 1 }

    await model.popoverDidOpen()
    h.session.touch(.unlocked)
    await eventually("not unlocked") { model.state == .unlocked && h.app.vault?.items.count == 1 }
    h.data.searchIds = ["1"]
    model.query = "bank"
    await model.refresh()   // the refresh that follows the unlock may overtake it, with the same query
    await eventually("not ready to search") { model.query == "bank" && model.rows.map(\.id) == ["1"] }
    #expect(h.session.count("unlock") == 0)
}

@Test @MainActor func aFingerThatIsNotRecognisedOffersToTryAgainInThePopover() async {
    let (h, model) = await lockedModel(biometric: .touchID)
    await model.popoverDidOpen()
    h.session.touch(.cancelled)
    await eventually("no retry") { model.needsTouchIDRetry }
    #expect(model.touchIDSurface == nil && model.biometricOption == .touchID)
    model.askForTouchID()
    #expect(model.touchIDSurface != nil && !model.needsTouchIDRetry)
    model.popoverDidClose()
}

@Test @MainActor func thePasswordLinkInThePopoverMakesTheMainWindowShowTheField() async {
    let (h, model) = await lockedModel(biometric: .touchID)
    await model.popoverDidOpen()
    model.usePassword()
    let window = LockModel(app: h.app)
    await window.cameToFront()
    #expect(!window.asksForTouchID && window.surface == nil && window.biometricOption == .touchID)
}

@Test @MainActor func withoutBiometricsThePopoverCannotUnlockAtAll() async {
    let (h, model) = await lockedModel(biometric: nil)
    await model.popoverDidOpen()
    model.askForTouchID()
    #expect(model.touchIDSurface == nil && !model.asksForTouchID && model.state == .locked)
    #expect(h.session.count("askOnSurface") == 0)
}

// MARK: settings and the shortcut

@Test @MainActor func theMenuBarIsOnByDefaultAndTheChoiceIsSaved() async {
    let bar = await unlockedBar()
    #expect(bar.model.isEnabled && bar.h.settings.menuBarEnabled)
    bar.model.setEnabled(false)
    #expect(!bar.h.settings.menuBarEnabled && !bar.model.isEnabled)
    // A new model (the next launch) reads it back.
    let next = MenuBarModel(app: bar.h.app, opener: bar.opener, registrar: bar.hotkeys, loginItem: bar.login)
    #expect(!next.isEnabled)
}

@Test @MainActor func theShortcutIsOffByDefaultAndRegistersOnlyWhenChosen() async {
    let bar = await unlockedBar()
    bar.model.start()
    #expect(bar.hotkeys.registered == nil && bar.hotkeys.registerCalls == 0)
    bar.model.setHotkey(.optionCommandBackslash)
    #expect(bar.hotkeys.registered == .optionCommandBackslash)
    #expect(bar.h.settings.quickAccessHotkey == "optionCommandBackslash")
    bar.model.setHotkey(nil)
    #expect(bar.hotkeys.registered == nil && bar.h.settings.quickAccessHotkey == nil)
}

@Test @MainActor func theSavedShortcutIsRegisteredAtLaunchAndDroppedWithTheMenuBar() async {
    let bar = await unlockedBar()
    bar.h.settings.quickAccessHotkey = "commandShiftBackslash"
    let model = MenuBarModel(app: bar.h.app, opener: bar.opener, registrar: bar.hotkeys, loginItem: bar.login)
    model.start()
    #expect(bar.hotkeys.registered == .optionCommandBackslash)
    model.setEnabled(false)
    #expect(bar.hotkeys.registered == nil, "no shortcut without the menu bar item")
    model.setEnabled(true)
    #expect(bar.hotkeys.registered == .optionCommandBackslash)
}

@Test @MainActor func aShortcutChosenEarlierIsTheNewOneNow() async {
    let bar = await unlockedBar()
    for (saved, expected) in [("controlOptionSpace", QuickAccessHotkey.optionCommandBackslash), ("optionCommandBackslash", .optionCommandBackslash), ("nonsense", nil)] {
        bar.h.settings.quickAccessHotkey = saved
        let model = MenuBarModel(app: bar.h.app, opener: bar.opener, registrar: bar.hotkeys, loginItem: bar.login)
        model.start()
        #expect(model.hotkey == expected && bar.hotkeys.registered == expected)
    }
}

@Test @MainActor func pressingTheShortcutOpensThePopover() async {
    let bar = await unlockedBar()
    var shown = 0
    bar.model.presentPopover = { shown += 1 }
    bar.model.setHotkey(.optionCommandBackslash)
    bar.hotkeys.handler?()
    #expect(shown == 1)
    bar.h.app.lock()
    bar.hotkeys.handler?()
    #expect(shown == 2, "locked, the popover shows the unlock prompt")
}

@Test @MainActor func aTakenShortcutIsReportedAndLeftUnregistered() async {
    let bar = await unlockedBar()
    bar.hotkeys.failing = true
    bar.model.setHotkey(.optionCommandBackslash)
    #expect(bar.hotkeys.registered == nil)
    #expect(bar.model.hotkeyError?.contains("⌥⌘\\") == true)
    bar.hotkeys.failing = false
    bar.model.setHotkey(.optionCommandBackslash)
    #expect(bar.model.hotkeyError == nil && bar.hotkeys.registered == .optionCommandBackslash)
}

@Test @MainActor func openAtLoginFollowsTheSystemAndFailsGracefully() async {
    let bar = await unlockedBar()
    #expect(!bar.model.opensAtLogin)
    bar.model.setOpensAtLogin(true)
    #expect(bar.model.opensAtLogin && bar.login.isEnabled && bar.model.loginItemError == nil)
    bar.login.fails = true
    bar.model.setOpensAtLogin(false)
    #expect(bar.model.opensAtLogin, "the real state is shown")
    #expect(bar.model.loginItemError != nil)
}

// MARK: password generator

@Test @MainActor func thePopoverMakesAndCopiesAPasswordAndForgetsItOnGoingBack() async {
    let bar = await unlockedBar()
    bar.model.openGenerator()
    let generator = bar.model.generator
    #expect(generator?.value == "generated-pw-20", "a value at once")
    bar.model.copyGenerated()
    #expect(bar.h.board.contents == "generated-pw-20")
    #expect(bar.model.feedback == "Password copied · clears in 30 s")
    bar.model.closeGenerator()
    #expect(bar.model.generator == nil && generator?.value == nil)
}

@Test @MainActor func aLockDropsTheGeneratorAndItDoesNotOpenWhileLocked() async {
    let bar = await unlockedBar()
    bar.model.openGenerator()
    let generator = bar.model.generator
    bar.h.app.lock()
    #expect(bar.model.generator == nil && generator?.value == nil)
    bar.model.openGenerator()
    bar.model.copyGenerated()
    #expect(bar.model.generator == nil && bar.h.board.contents == nil)
}
