import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// MARK: secrets typed into forms

@Test @MainActor func aFormEmptiesItsSecretFieldsAtOnceEvenWhenTheAttemptFails() async {
    let h = Harness()
    await h.app.launch()
    h.accounts.createError = .server(status: 409, code: "email_taken")
    let create = OnboardingModel(app: h.app)
    create.email = "alice@example.test"
    create.password = "a long enough password"
    create.confirmPassword = "a long enough password"
    await create.create()
    #expect(create.error == .server(status: 409, code: "email_taken"))
    #expect(create.password.isEmpty && create.confirmPassword.isEmpty)
    #expect(h.app.phase == .welcome)

    h.accounts.signInError = .signInFailed
    let signIn = OnboardingModel(app: h.app)
    signIn.go(to: .signIn)
    signIn.email = "alice@example.test"
    signIn.password = "a long enough password"
    signIn.secretKeyText = "UK1-VALID-KEY"
    await signIn.signIn()
    #expect(signIn.error == .signInFailed)
    #expect(signIn.password.isEmpty && signIn.secretKeyText.isEmpty)

    h.accounts.beginRecoveryError = .invalid("invalid: recovery key")
    let recover = OnboardingModel(app: h.app)
    recover.go(to: .recoverKey)
    recover.email = "alice@example.test"
    recover.recoveryKeyText = "UKR1-SOMETHING"
    await recover.beginRecovery()
    #expect(recover.error == .invalid("invalid: recovery key") && recover.recoveryKeyText.isEmpty)
}

@Test @MainActor func aNewPasswordFieldIsEmptiedWhenRecoveryFinishesOrFails() async {
    let h = Harness()
    await h.app.launch()
    let onboarding = OnboardingModel(app: h.app)
    onboarding.go(to: .recoverKey)
    onboarding.email = "alice@example.test"
    onboarding.recoveryKeyText = "UKR1-KEY"
    await onboarding.beginRecovery()
    h.accounts.recovery.finishError = .network
    onboarding.newPassword = "a brand new password"
    onboarding.confirmNewPassword = "a brand new password"
    await onboarding.finishRecovery()
    #expect(onboarding.error == .network && onboarding.newPassword.isEmpty && onboarding.confirmNewPassword.isEmpty)
}

@Test @MainActor func formsRefuseBadInputBeforeSendingAnything() async {
    let h = Harness()
    await h.app.launch()
    let form = OnboardingModel(app: h.app)

    await form.create()
    #expect(form.problem == .emailMissing)
    form.email = "alice@example.test"
    form.password = "short"
    form.confirmPassword = "short"
    await form.create()
    #expect(form.problem == .passwordTooShort)
    form.password = "a long enough password"
    form.confirmPassword = "a different password!"
    await form.create()
    #expect(form.problem == .passwordsDoNotMatch)
    form.deviceName = "  "
    await form.create()
    #expect(form.problem == .deviceNameMissing)
    #expect(h.accounts.created.isEmpty)   // none of it reached the account service

    form.go(to: .signIn)
    form.deviceName = "Mac"
    form.password = "a long enough password"
    form.secretKeyText = "UK1-TYPO"
    #expect(!form.secretKeyLooksValid)
    await form.signIn()
    #expect(form.problem == .secretKeyInvalid && h.accounts.signIns.isEmpty)
}

@Test @MainActor func theSetupCodePathAsksForACodeAndPassesItOnOnce() async {
    let h = Harness()
    h.accounts.creation = .setupCode
    await h.app.launch()
    let form = OnboardingModel(app: h.app)
    #expect(form.accountCreation == nil)
    await form.refreshServerInfo()
    #expect(form.accountCreation == .setupCode)

    form.startCreate(withSetupCode: true)
    #expect(form.step == .create && form.usesSetupCode)
    form.email = "alice@example.test"
    form.password = "a long enough password"
    form.confirmPassword = "a long enough password"
    form.setupCode = "ABCDE-12345"   // too short, and 1 is not base32
    await form.create()
    #expect(form.problem == .setupCodeInvalid && h.accounts.created.isEmpty)

    form.setupCode = "abcde fghij klmno pqrst uvwxy z"
    #expect(form.setupCodeLooksValid)
    await form.create()
    #expect(h.accounts.created.first?.setupCode == "abcde fghij klmno pqrst uvwxy z")
    #expect(form.setupCode.isEmpty)   // not kept after submitting

    // "Create an account" (open servers) sends no code.
    let open = Harness()
    await open.app.launch()
    let plain = OnboardingModel(app: open.app)
    await plain.refreshServerInfo()
    #expect(plain.accountCreation == .open)
    plain.startCreate(withSetupCode: false)
    plain.email = "alice@example.test"
    plain.password = "a long enough password"
    plain.confirmPassword = "a long enough password"
    await plain.create()
    #expect(open.accounts.created.first?.setupCode == nil)
}

@Test @MainActor func anAlternativeServerIsPassedOnAndTheDefaultIsNot() async {
    let h = Harness()
    await h.app.launch()
    let form = OnboardingModel(app: h.app)
    form.email = "alice@example.test"
    form.password = "a long enough password"
    form.confirmPassword = "a long enough password"
    form.server = "https://vault.example.test"
    await form.create()
    #expect(h.accounts.created.first?.origin == "https://vault.example.test")

    let again = Harness()
    await again.app.launch()
    let plain = OnboardingModel(app: again.app)
    plain.email = "alice@example.test"
    plain.password = "a long enough password"
    plain.confirmPassword = "a long enough password"
    await plain.create()
    #expect(again.accounts.created.first?.origin == nil)
}

@Test @MainActor func aTypedServerIsTidiedAndCheckedBeforeAnythingIsSent() async {
    let h = Harness()
    await h.app.launch()
    let form = OnboardingModel(app: h.app)
    form.go(to: .signIn)
    form.email = "alice@example.test"
    form.password = "a long enough password"
    form.secretKeyText = "UK1-VALID-KEY"
    form.server = "ftp://vault.example.test"
    await form.signIn()
    #expect(form.problem == .serverInvalid && h.accounts.checkedServers.isEmpty && h.accounts.signIns.isEmpty)
    #expect(!form.password.isEmpty)   // nothing was submitted, so nothing has to be typed again

    // Another website: the email never goes there.
    h.accounts.serverError = .notAnUrkeyServer
    form.server = " Vault.Example.test/ "
    await form.signIn()
    #expect(form.error == .notAnUrkeyServer && h.accounts.signIns.isEmpty)
    #expect(form.password.isEmpty && form.secretKeyText.isEmpty)

    h.accounts.serverError = nil
    form.password = "a long enough password"
    form.secretKeyText = "UK1-VALID-KEY"
    await form.signIn()
    #expect(h.accounts.signIns.map(\.origin) == ["https://vault.example.test"])
}

@Test @MainActor func theBuiltInServerIsUsedUnlessTheUserTurnsOnTheirOwn() async {
    let h = Harness()
    await h.app.launch()
    let form = OnboardingModel(app: h.app)
    form.go(to: .signIn)
    form.email = "alice@example.test"
    form.password = "a long enough password"
    form.secretKeyText = "UK1-VALID-KEY"
    form.usesOwnServer = true
    await form.signIn()
    #expect(form.problem == .serverInvalid && h.accounts.signIns.isEmpty)   // on, but no address

    form.server = "vault.example.test"
    form.usesOwnServer = false   // off again: the typed address is gone
    #expect(form.server.isEmpty)
    await form.signIn()
    #expect(h.accounts.signIns.map(\.origin) == [nil] && h.accounts.checkedServers.isEmpty)
    #expect(await h.app.ownServerAddress() == nil)   // About names only an own server
}

@Test @MainActor func leavingTheServerFieldChecksItAndAsksForACodeOnlyWhereOneIsNeeded() async {
    let h = Harness()
    await h.app.launch()
    let form = OnboardingModel(app: h.app)
    form.startCreate(withSetupCode: false)

    form.server = "not an address"
    await form.checkServer()
    #expect(form.serverCheck == .badAddress)

    h.accounts.serverError = .network
    form.server = "vault.example.test"
    #expect(form.serverCheck == .unchecked)
    await form.checkServer()
    #expect(form.serverCheck == .failed(.network))

    h.accounts.serverError = nil
    h.accounts.creation = .setupCode
    await form.checkServer()
    #expect(form.serverCheck == .found && form.usesSetupCode)
    await form.checkServer()   // known already: not asked again
    #expect(h.accounts.checkedServers.count == 2)

    // Submitted before the check: the form asks for the code instead of sending a request without it.
    let quick = OnboardingModel(app: h.app)
    quick.startCreate(withSetupCode: false)
    quick.email = "alice@example.test"
    quick.password = "a long enough password"
    quick.confirmPassword = "a long enough password"
    quick.server = "vault.example.test"
    await quick.create()
    #expect(quick.problem == .setupCodeInvalid && quick.usesSetupCode && h.accounts.created.isEmpty)
}

// MARK: lock discards everything decrypted

@Test @MainActor func lockingDropsAnOpenItemEvenThroughARetainedReference() async {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank")]
    h.data.setSecret("1", .password, "test-only-secret")
    await h.app.vault?.reload()
    await h.app.vault?.select("1")
    let detail = h.app.vault?.detail
    await detail?.reveal(.password)
    #expect(detail?.revealed?.value == "test-only-secret" && detail?.item != nil)

    h.app.lock()
    #expect(h.app.vault == nil)
    #expect(detail?.revealed == nil && detail?.item == nil)   // the reference still exists, but is empty
}

@Test @MainActor func lockingDropsAnEditorAndWhatWasTypedIntoIt() async {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = h.app.vault?.editor
    editor?.title = "Bank"
    editor?.password = "typed-secret"
    #expect(editor?.password == "typed-secret")

    h.app.lock()
    #expect(h.app.vault == nil)
    #expect(editor?.document == .null && editor?.password == "" && editor?.title == "")
}

// MARK: revealing and copying

@Test @MainActor func aRevealedValueHidesAfterThirtySecondsAndShowsOnlyOneAtATime() async {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank")]
    h.data.setSecret("1", .password, "pw-value")
    h.data.setSecret("1", .notes, "note-value")
    await h.app.vault?.reload()
    await h.app.vault?.select("1")
    let detail = h.app.vault?.detail
    #expect(detail?.revealed == nil)   // hidden until asked for

    await detail?.reveal(.password)
    #expect(detail?.revealed?.value == "pw-value")
    await detail?.reveal(.notes)
    #expect(detail?.revealed?.value == "note-value")   // the first is hidden again

    await untilTimer(on: h.clock, endsWithin: .seconds(30))
    h.clock.advance(by: .seconds(29))
    await settle()
    #expect(detail?.revealed != nil)
    h.clock.advance(by: .seconds(1))
    await eventually("the value is still shown") { detail?.revealed == nil }
}

@Test @MainActor func copyingGoesThroughTheClipboardAndNoModelKeepsTheValue() async {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank")]
    h.data.setSecret("1", .password, "test-only-secret-9876")
    await h.app.vault?.reload()
    await h.app.vault?.select("1")
    let detail = h.app.vault?.detail
    let receipt = await detail?.copy(.password)
    #expect(receipt == CopyReceipt(clearsIn: .seconds(30)))
    #expect(h.board.changeCount == 1)

    // Everything the models themselves hold, with the dependencies skipped.
    let held = retainedStrings(in: detail as Any) + retainedStrings(in: h.app.vault as Any)
    #expect(!held.isEmpty && !held.contains { $0.contains("test-only-secret-9876") })
    #expect(detail?.revealed == nil)   // copying does not reveal
}

@Test @MainActor func lockingClearsOurClipboardButNotAnotherAppsCopy() async {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank")]
    h.data.setSecret("1", .password, "pw")
    await h.app.vault?.reload()
    await h.app.vault?.select("1")
    await h.app.vault?.detail?.copy(.password)
    await untilTimer(on: h.clock, endsWithin: .seconds(30))
    h.app.lock()
    #expect(h.board.contents == nil)

    let again = await Harness.unlocked()
    again.data.items = [summary("1", "Bank")]
    again.data.setSecret("1", .password, "pw")
    await again.app.vault?.reload()
    await again.app.vault?.select("1")
    await again.app.vault?.detail?.copy(.password)
    await untilTimer(on: again.clock, endsWithin: .seconds(30))
    again.board.foreignCopy("not ours")
    again.app.lock()
    #expect(again.board.contents == "not ours")
}

@Test @MainActor func theOneTimeCodeIsRefreshedAndCopiedWithoutTheSecret() async {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank")]
    await h.app.vault?.reload()
    await h.app.vault?.select("1")
    let detail = h.app.vault?.detail
    await detail?.refreshTotp()
    #expect(detail?.totp?.code == "123456")
    #expect(detail?.copyTotp() == CopyReceipt(clearsIn: .seconds(30)) && h.board.contents == "123456")
}

// MARK: the list

@Test @MainActor func aVaultNarrowsTheListTheTagsAndWhereNewItemsGo() async throws {
    let h = await Harness.unlocked()
    var bank = summary("1", "Bank", tags: ["money"])
    var server = summary("2", "Server", type: "ssh_key", tags: ["work"], conflict: true)
    server.vaultId = "w"
    bank.vaultId = nil
    h.data.items = [bank, server]
    h.data.vaults = [ItemVault(id: "w", name: "Work"), ItemVault(id: "f", name: "Family")]
    let vault = try #require(h.app.vault)
    await vault.reload()
    #expect(vault.scope == .all && vault.visibleItems.count == 2 && vault.vaults.map(\.name) == ["Family", "Work"])

    vault.filter = .tag("money")
    vault.scope = .vault("w")
    #expect(vault.filter == .all && vault.tags == ["work"])   // a tag of another vault is let go
    #expect(vault.visibleItems.map(\.id) == ["2"] && vault.scopeName == "Work")
    vault.newItem(type: "login")
    let editor = try #require(vault.editor)
    #expect(editor.vaultId == "w" && !editor.hasChanges)
    editor.vaultId = nil
    #expect(editor.hasChanges)
    vault.closeEditor()
    vault.scope = .personal
    #expect(vault.visibleItems.map(\.id) == ["1"])
    vault.filter = .needsAttention
    #expect(vault.visibleItems.map(\.id) == ["2"])   // a conflict is never hidden by the vault
}

@Test @MainActor func vaultsAreMadeRenamedFilledAndDeleted() async throws {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank")]
    let vault = try #require(h.app.vault)
    await vault.reload()

    #expect(await vault.saveVault(id: nil, name: "  Work "))
    let work = try #require(vault.currentVault)
    #expect(work.name == "Work" && vault.visibleItems.isEmpty)   // the new vault is shown
    #expect(vault.vaultNameProblem("WORK", id: nil) != nil && vault.vaultNameProblem("personal", id: nil) != nil)
    #expect(vault.vaultNameProblem("work", id: work.id) == nil && vault.vaultNameProblem("", id: nil) == nil)
    #expect(vault.vaultNameProblem(String(repeating: "x", count: 51), id: nil) != nil)

    await vault.move("1", toVault: work.id)
    #expect(vault.vaultName(vault.vaultId(ofItem: "1")) == "Work" && vault.itemCount(inVault: work.id) == 1)
    await vault.saveVault(id: work.id, name: "Office")
    #expect(vault.scopeName == "Office" && vault.vaultName("gone") == "Personal")

    await vault.deleteVault(work.id)
    #expect(vault.scope == .all && vault.vaults.isEmpty && vault.visibleItems.map(\.id) == ["1"])
}

@Test @MainActor func theChosenVaultIsKeptOverALock() async throws {
    let h = await Harness.unlocked()
    h.data.vaults = [ItemVault(id: "w", name: "Work")]
    let first = try #require(h.app.vault)
    await first.reload()
    first.scope = .vault("w")
    h.app.lock()
    #expect(first.vaults.isEmpty && h.app.lastVaultScope == .vault("w"))
}

@Test @MainActor func theListIsFilteredSearchedAndSorted() async throws {
    let h = await Harness.unlocked()
    h.data.items = [
        summary("1", "zebra", favorite: true, tags: ["work"], updatedAt: "2026-11-01T00:00:00Z"),
        summary("2", "Apple", type: "note", tags: ["home"], updatedAt: "2026-11-20T00:00:00Z"),
        summary("3", "mango", tags: ["work", "home"], conflict: true, updatedAt: "2026-11-10T00:00:00Z"),
    ]
    let vault = try #require(h.app.vault)
    await vault.reload()

    #expect(vault.visibleItems.map(\.title) == ["Apple", "mango", "zebra"])   // by title, case-insensitive
    vault.sort = .recentlyUpdated
    #expect(vault.visibleItems.map(\.id) == ["2", "3", "1"])
    #expect(vault.tags == ["home", "work"])

    vault.filter = .favorites
    #expect(vault.visibleItems.map(\.id) == ["1"])
    vault.filter = .type("note")
    #expect(vault.visibleItems.map(\.id) == ["2"])
    vault.filter = .tag("work")
    #expect(Set(vault.visibleItems.map(\.id)) == ["1", "3"])
    vault.filter = .needsAttention
    #expect(vault.visibleItems.map(\.id) == ["3"])

    vault.filter = .all
    h.data.searchIds = ["2"]
    try await vault.search("app")
    #expect(vault.visibleItems.map(\.id) == ["2"] && vault.query == "app")
    try await vault.search("  ")
    #expect(vault.visibleItems.count == 3)
}

@Test @MainActor func anItemDeletedElsewhereClosesItsDetailOnTheNextRefresh() async {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank")]
    await h.app.vault?.reload()
    await h.app.vault?.select("1")
    #expect(h.app.vault?.detail?.id == "1")
    h.data.items = []
    await h.app.vault?.reload()
    #expect(h.app.vault?.detail == nil)
}

@Test @MainActor func deletingAnItemSyncsSoon() async {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank")]
    await h.app.vault?.reload()
    await h.app.vault?.select("1")
    let before = h.session.count("sync")
    await h.app.vault?.delete("1")
    #expect(h.data.deleted == ["1"] && h.app.vault?.detail == nil && h.app.vault?.items.isEmpty == true)
    await advance(h.clock, by: .seconds(2))   // the debounce timer
    await eventually("no sync after the edit") { h.session.count("sync") > before }
    #expect(h.session.count("sync") == before + 1)
}

// MARK: the editor and the generator

@Test @MainActor func creatingAnItemNeedsATitleThenSavesAndOpensIt() async {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = h.app.vault?.editor
    #expect(editor?.type == "login" && editor?.title == "" && editor?.password == "")

    await editor?.save()
    #expect(editor?.titleMissing == true && h.data.saved.isEmpty)

    editor?.title = "Bank"
    editor?.username = "alice"
    editor?.password = "typed-secret"
    h.data.items = [summary("new-id", "Bank")]
    await editor?.save()
    #expect(h.data.saved.count == 1 && h.data.saved[0].id == nil)
    let doc = h.data.saved[0].item.document
    #expect(doc["title"]?.stringValue == "Bank" && doc["fields"]?["username"]?.stringValue == "alice")
    #expect(h.app.vault?.editor == nil && h.app.vault?.detail?.id == "new-id")   // closed, then the item opens
}

@Test @MainActor func editingKeepsTheWholeDocumentAndSavesUnderTheSameId() async {
    let h = await Harness.unlocked()
    h.data.items = [summary("7", "Old title")]
    await h.app.vault?.reload()
    await h.app.vault?.edit("7")
    let editor = h.app.vault?.editor
    #expect(editor?.title == "Old title" && editor?.password == "old-secret")
    editor?.title = "New title"
    await editor?.save()
    #expect(h.data.saved.first?.id == "7" && h.data.saved.first?.item.document["fields"]?["username"]?.stringValue == "alice")
}

@Test @MainActor func aGeneratedPasswordIsUsedOnceAndForgotten() async {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = h.app.vault?.editor
    let generator = h.app.vault?.generatorModel()
    generator?.passwordOptions.length = 24
    generator?.generate()
    #expect(generator?.value == "generated-pw-24" && generator?.bits == 120)
    editor?.usePassword(from: generator!)
    #expect(editor?.password == "generated-pw-24" && generator?.value == nil)

    generator?.kind = .passphrase
    generator?.generate()
    #expect(generator?.value == "correct-horse-6")
}

@Test @MainActor func anSshKeyIsImportedIntoTheEditor() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "ssh_key")
    let editor = try #require(h.app.vault?.editor)
    try editor.importSSHKey(pem: SecretBytes(utf8: "-----BEGIN OPENSSH PRIVATE KEY-----"), passphrase: SecretBytes(utf8: ""))
    #expect(editor.type == "ssh_key")
    #expect(editor.document["fields"]?["key_type"]?.stringValue == "ed25519")
    #expect(throws: UrkeyError.invalid("invalid: ssh key")) {
        try editor.importSSHKey(pem: SecretBytes(utf8: "not a key"), passphrase: SecretBytes(utf8: ""))
    }
}

// MARK: conflicts

@Test @MainActor func aConflictIsOpenedResolvedAndSyncedSoon() async throws {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank", conflict: true)]
    h.data.conflictList = [ConflictSummary(id: "1", reason: "edited_elsewhere")]
    let model = try #require(h.app.vault?.conflictModel())
    await model.load()
    #expect(model.conflicts.count == 1)
    await model.open("1")
    #expect(model.selected?.detail.reason == "edited_elsewhere")

    let before = h.session.count("sync")
    await model.resolve(.both)
    #expect(h.data.resolved.first?.0 == "1" && h.data.resolved.first?.1 == .both)
    #expect(model.conflicts.isEmpty && model.selected == nil)
    await advance(h.clock, by: .seconds(2))   // the debounce timer
    await eventually("no sync after the edit") { h.session.count("sync") > before }
    #expect(h.session.count("sync") == before + 1)
}

// MARK: settings and devices

@Test @MainActor func theAutoLockTimeIsOneOfTheOfferedChoicesAndAppliesToTheWatcher() async throws {
    let h = await Harness.unlocked()
    let autoLock = h.app.makeAutoLock(idle: h.idle, events: h.events)
    let settings = try #require(SettingsModel(app: h.app))
    #expect(settings.autoLockMinutes == SettingsModel.defaultAutoLockMinutes)
    settings.setAutoLockMinutes(7)   // not offered: ignored
    #expect(h.settings.autoLockMinutes == SettingsModel.defaultAutoLockMinutes)
    settings.setAutoLockMinutes(5)
    #expect(h.settings.autoLockMinutes == 5)

    autoLock.start()
    h.idle.set(300)   // five minutes
    await advance(h.clock, by: .seconds(15))
    await eventually("not locked") { h.app.phase != .unlocked }
    #expect(h.app.phase == .locked(.idle(minutes: 5)))
}

@Test @MainActor func autoLockWatchesWhileUnlockedAndRestartsOnTheNextUnlock() async {
    let h = Harness(saved: true)
    let autoLock = h.app.makeAutoLock(idle: h.idle, events: h.events)
    await h.app.launch()
    #expect(!autoLock.isRunning)   // locked: nothing to watch
    h.session.setUnlocked(false)
    let lock = LockModel(app: h.app)
    lock.password = "test-only password"
    await lock.unlock()
    await settle()
    #expect(autoLock.isRunning)

    h.events.send(.sleep)
    await eventually("not locked") { h.app.phase != .unlocked }
    #expect(h.app.phase == .locked(.sleep) && !autoLock.isRunning)
    await h.app.waitForLock()

    h.session.setUnlocked(false)
    lock.password = "test-only password"
    await lock.unlock()
    await settle()
    #expect(autoLock.isRunning && h.app.phase == .unlocked)   // watching again after the unlock
}

@Test @MainActor func changingThePasswordIsValidatedAndPassesBytesNotFields() async throws {
    let h = await Harness.unlocked()
    let settings = try #require(SettingsModel(app: h.app))
    #expect(await settings.changePassword(current: "test-only password", new: "short", confirmation: "short") == false)
    #expect(settings.problem == .passwordTooShort)
    #expect(await settings.changePassword(current: "test-only password", new: "a long enough password", confirmation: "different one!!") == false)
    #expect(settings.problem == .passwordsDoNotMatch && h.session.count("changePassword") == 0)

    #expect(await settings.changePassword(current: "test-only password", new: "a long enough password", confirmation: "a long enough password"))
    #expect(h.session.passwords.suffix(2) == ["test-only password", "a long enough password"])
}

@Test @MainActor func keyChangesReturnAKitToConfirmAndFlagAnUnconfirmedOutcome() async throws {
    let h = await Harness.unlocked()
    let settings = try #require(SettingsModel(app: h.app))

    let secretKit = await settings.rotateSecretKey(password: "test-only password")
    #expect(secretKit?.secretKeyText == "UK1-NEW-SECRET-KEY" && secretKit?.confirmsRecoveryKey == false && !settings.unconfirmedNotice)
    secretKit?.confirmationInput = "-KEY"
    await secretKit?.confirm()
    #expect(h.app.phase == .unlocked)   // confirming a Settings kit does not restart the app

    h.session.keyChangeResult = .unconfirmed
    let recoveryKit = await settings.replaceRecoveryKey()
    #expect(recoveryKit?.recoveryKeyText == "UKR1-NEW-RECOVERY-KEY-WXYZ" && recoveryKit?.confirmsRecoveryKey == true)
    #expect(settings.unconfirmedNotice)

    h.session.keyChangeResult = .applied
    #expect(await settings.rotateVaultKey(password: "test-only password")?.recoveryKeyText == "UKR1-ROTATED-KEY-ABCD")
    #expect(!settings.unconfirmedNotice)

    h.session.changeError = .server(status: 403, code: "refused")
    #expect(await settings.rotateSecretKey(password: "x") == nil && settings.error == .server(status: 403, code: "refused"))
}

@Test @MainActor func exportRestoreAndAccountRemovalFromSettings() async throws {
    let h = await Harness.unlocked()
    let settings = try #require(SettingsModel(app: h.app))
    #expect(await settings.exportVault()?.contains("export") == true)
    #expect(await settings.restore(file: "{}", password: "old password", secretKeyText: "UK1-OLD") == 3)
    #expect(h.session.passwords.suffix(2) == ["old password", "UK1-OLD"])
    await settings.removeAccount()
    #expect(h.app.phase == .welcome)
}

@Test @MainActor func devicesAreListedRenamedAndRevokedButNotThisOne() async throws {
    let h = await Harness.unlocked()
    h.session.deviceList = [
        DeviceRecord(deviceId: "DEV", name: "This Mac", platform: "macos-app", clientVersion: "0.1", createdAt: 1, lastSeenAt: 2, revokedAt: nil),
        DeviceRecord(deviceId: "OTHER", name: "Old Mac", platform: "macos-app", clientVersion: "0.1", createdAt: 1, lastSeenAt: 2, revokedAt: nil),
        DeviceRecord(deviceId: "GONE", name: "Gone", platform: "web", clientVersion: "0.1", createdAt: 1, lastSeenAt: 2, revokedAt: 5),
    ]
    let model = try #require(DevicesModel(app: h.app, ownDeviceId: "DEV"))
    await model.load()
    #expect(model.devices.count == 3)
    #expect(model.canRevoke(model.devices[1]) && !model.canRevoke(model.devices[0]) && !model.canRevoke(model.devices[2]))

    await model.rename(model.devices[1], to: "  Renamed  ")
    #expect(model.devices[1].name == "Renamed")
    await model.rename(model.devices[1], to: "   ")   // blank names are ignored
    #expect(h.session.count("renameDevice:OTHER:Renamed") == 1)

    #expect(!model.offerVaultKeyChange)
    await model.revoke(model.devices[1])
    #expect(model.devices[1].isRevoked && model.offerVaultKeyChange)
    await model.revoke(model.devices[0])   // this device: refused
    #expect(h.session.count("revokeDevice:DEV") == 0)
}

/// A view that mirrors the open item into its list selection calls `select` again with the item that is
/// already open; that must not close and reload it (it made the macOS screen flicker after Save).
@Test @MainActor func selectingTheItemThatIsAlreadyOpenKeepsTheSameDetail() async {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank")]
    await h.app.vault?.reload()
    await h.app.vault?.select("1")
    let first = h.app.vault?.detail
    #expect(first?.id == "1")
    await h.app.vault?.select("1")
    #expect(h.app.vault?.detail === first, "same model: nothing was closed or reloaded")
    #expect(h.app.vault?.isOpening == false)
    await h.app.vault?.select("1")
    h.app.vault?.closeDetail()
    #expect(h.app.vault?.detail == nil)
    await h.app.vault?.select("1")
    #expect(h.app.vault?.detail?.id == "1", "after it was closed it opens again")
}

// MARK: unsaved changes (ui-language.md §3)

@MainActor @Test func theEditorKnowsWhetherSomethingWouldBeLost() async throws {
    let h = await Harness.unlocked()
    h.data.items = [summary("a", "Bank")]
    await h.app.vault?.reload()
    await h.app.vault?.edit("a")
    let editor = try #require(h.app.vault?.editor)
    #expect(!editor.hasChanges)
    let title = editor.title
    editor.notes = ""   // a form field writes an empty text where there was none
    #expect(!editor.hasChanges)
    editor.title = "Changed"
    #expect(editor.hasChanges)
    editor.title = title
    #expect(!editor.hasChanges)
    editor.addTag("work")
    #expect(editor.hasChanges)
}

@MainActor @Test func leavingChangesAsksFirst() async throws {
    let h = await Harness.unlocked()
    h.data.items = [summary("a", "Bank")]
    await h.app.vault?.reload()
    let vault = try #require(h.app.vault)
    vault.newItem(type: "login")
    vault.newItem(type: "note")   // nothing typed yet: no question
    #expect(vault.editor?.type == "note" && !vault.asksToDiscard)

    vault.editor?.title = "Draft"
    await vault.select("a")
    #expect(vault.asksToDiscard && vault.editor?.title == "Draft" && vault.detail == nil)
    vault.keepEditing()
    #expect(!vault.asksToDiscard && vault.editor?.title == "Draft")

    await vault.select("a")
    await vault.discardChanges().value
    #expect(!vault.asksToDiscard && vault.editor == nil && vault.detail?.id == "a")
    #expect(h.data.saved.isEmpty)

    var left = false
    await vault.edit("a")
    vault.leaveEditor { left = true }
    #expect(left && vault.editor == nil)
}

// MARK: one-time password in the editor (screens.md §3.9)

@Test @MainActor func aSetupLinkFillsTheOneTimePasswordWithItsOptions() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    #expect(!editor.hasTotp && editor.totpPreview == nil)
    let uri = "otpauth://totp/Example:demo@example.test?secret=jbswy3dpehpk3pxp&issuer=Example&algorithm=SHA256&digits=8&period=60"
    #expect(editor.setTotp(from: uri))
    #expect(editor.hasTotp && editor.totpSecret == "JBSWY3DPEHPK3PXP")
    #expect(editor.totpAlgorithm == "SHA256" && editor.totpDigits == 8 && editor.totpPeriod == 60)
    #expect(editor.totpIssuer == "Example" && editor.totpAccount == "demo@example.test")
    #expect(editor.totpPreview?.code == "77777777" && editor.totpPreview?.period == 60)
    #expect(editor.totpMessage == nil)
}

@Test @MainActor func aBadSetupLinkGivesOnePlainMessageWithoutTheInput() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    #expect(!editor.setTotp(fromUri: "otpauth://hotp/x?secret=JBSWY3DPEHPK3PXP"))
    #expect(!editor.setTotp(fromUri: "https://example.test/?secret=JBSWY3DPEHPK3PXP"))
    #expect(editor.totpMessage == ItemEditorModel.totpInvalidMessage)
    #expect(!editor.totpMessage!.contains("JBSW") && !editor.hasTotp)
    // A later success clears the message.
    #expect(editor.setTotp(from: "otpauth://totp/x?secret=JBSWY3DPEHPK3PXP"))
    #expect(editor.totpMessage == nil)
}

@Test @MainActor func aTypedSecretIsNormalisedAndValidated() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    #expect(editor.setTotp(from: "  jbsw y3dp-ehpk 3pxp  "))
    #expect(editor.totpSecret == "JBSWY3DPEHPK3PXP")
    #expect(editor.totpAlgorithm == "SHA1" && editor.totpDigits == 6 && editor.totpPeriod == 30)
    #expect(editor.setTotp(secretText: "JBSWY3DPEHPK3PXP===="))
    #expect(editor.totpSecret == "JBSWY3DPEHPK3PXP")

    editor.removeTotp()
    for bad in ["", "short", "JBSWY3DPEHPK3PX1", "not a secret!!", "JBSWY3DP$HPK3PXP"] {
        #expect(!editor.setTotp(from: bad), "\(bad.count)")
        #expect(!editor.hasTotp && editor.totpMessage == ItemEditorModel.totpInvalidMessage)
    }
}

@Test @MainActor func theAdvancedSettingsAreClampedAndRefreshThePreview() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    #expect(editor.setTotp(secretText: "JBSWY3DPEHPK3PXP"))
    editor.totpDigits = 9
    editor.totpPeriod = 5
    #expect(editor.totpDigits == 8 && editor.totpPeriod == 15)
    #expect(editor.totpPreview?.code == "77777777" && editor.totpPreview?.period == 15)
    editor.totpAlgorithm = "MD5"
    #expect(editor.totpAlgorithm == "SHA1")
    editor.totpAlgorithm = "SHA512"
    editor.totpIssuer = "Example"
    #expect(editor.document["fields"]?["totp"]?["algorithm"]?.stringValue == "SHA512")
    editor.totpIssuer = ""
    #expect(editor.document["fields"]?["totp"]?["issuer"] == nil)
}

@Test @MainActor func removingTheOneTimePasswordDropsItFromTheSavedItem() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    editor.title = "Mail"
    #expect(editor.setTotp(secretText: "JBSWY3DPEHPK3PXP"))
    editor.removeTotp()
    #expect(!editor.hasTotp && editor.totpPreview == nil)
    await editor.save()
    #expect(h.data.saved.first?.item.document["fields"]?["totp"] == nil)
}

@Test @MainActor func aSavedItemKeepsItsOneTimePasswordThroughAnEdit() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let first = try #require(h.app.vault?.editor)
    first.title = "Mail"
    #expect(first.setTotp(from: "otpauth://totp/Example:demo@example.test?secret=JBSWY3DPEHPK3PXP&issuer=Example&digits=7"))
    await first.save()
    let saved = try #require(h.data.saved.first?.item.document)
    #expect(saved["fields"]?["totp"]?["secret"]?.stringValue == "JBSWY3DPEHPK3PXP" && saved["fields"]?["totp"]?["digits"]?.intValue == 7)

    // Editing an item that already has one: the document the core returns carries it, and saving keeps it.
    h.data.editDocuments["7"] = saved
    h.data.items = [summary("7", "Mail")]
    await h.app.vault?.reload()
    await h.app.vault?.edit("7")
    let editor = try #require(h.app.vault?.editor)
    #expect(editor.hasTotp && editor.totpDigits == 7 && editor.totpIssuer == "Example")
    editor.refreshTotpPreview()
    #expect(editor.totpPreview?.code == "7777777")
    editor.title = "Mail 2"
    await editor.save()
    let again = try #require(h.data.saved.last?.item.document)
    #expect(again["fields"]?["totp"] == saved["fields"]?["totp"] && again["title"]?.stringValue == "Mail 2")
}

@Test @MainActor func scannedCodesUseTheFirstUsableLink() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    #expect(!editor.setTotp(fromScanned: []))
    #expect(!editor.setTotp(fromScanned: ["https://example.test", "hello"]))
    #expect(editor.setTotp(fromScanned: ["hello", "otpauth://totp/x?secret=JBSWY3DPEHPK3PXP"]))
    #expect(editor.totpSecret == "JBSWY3DPEHPK3PXP")
}

@Test @MainActor func lockingDropsTheOneTimePasswordFromTheEditor() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    #expect(editor.setTotp(secretText: "JBSWY3DPEHPK3PXP"))
    h.app.vault?.closeEditor()
    #expect(editor.document == .null && editor.totpPreview == nil && editor.totpSecret.isEmpty)
}


// MARK: item icon in the editor (screens.md §3.9, ADR 0026)

import CoreGraphics
import ImageIO

/// A solid-colour image in the given format (test data only).
private func imageData(width: Int, height: Int, type: String = "public.png", noise: Bool = false) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if noise, let base = context.data {
        let bytes = base.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * height)
        for i in 0..<(context.bytesPerRow * height) { bytes[i] = UInt8(truncatingIfNeeded: i &* 2_654_435_761 >> 7) }
    } else {
        context.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out, type as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return out as Data
}

private func pngSize(_ data: Data) -> (Int, Int)? {
    guard let s = CGImageSourceCreateWithData(data as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
        let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    return (w, h)
}

@Test @MainActor func fetchIconStoresTheIconInTheItemAndSavesIt() async throws {
    let h = await Harness.unlocked()
    let png = try #require(IconNormalizer.normalize(imageData(width: 120, height: 60)))
    h.icons.result = .success(FetchedIcon(png: png, origin: "https://example.test"))
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    #expect(!editor.canFetchIcon && editor.iconPNG == nil)
    await editor.fetchIcon()
    #expect(editor.iconState == .failed(ItemEditorModel.iconNoWebsiteMessage) && h.icons.asked.isEmpty, "no website, no request")

    editor.title = "Example"
    editor.url = "https://example.test/login"
    #expect(editor.canFetchIcon)
    await editor.fetchIcon()
    #expect(editor.iconState == .idle && editor.iconPNG == png && editor.iconSource == "fetched")
    #expect(h.icons.asked == ["https://example.test/login"])
    // Changing the website does not fetch again.
    editor.url = "https://other.test"
    #expect(h.icons.asked.count == 1 && editor.iconPNG == png)

    await editor.save()
    let icon = try #require(h.data.saved.last?.item.document["icon"])
    #expect(icon["png"]?.stringValue == png.base64EncodedString())
    #expect(icon["source"]?.stringValue == "fetched" && icon["fetched_from"]?.stringValue == "https://example.test")
}

@Test @MainActor func aFailedFetchShowsAPlainMessageAndKeepsTheOldIcon() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    editor.url = "https://example.test"
    #expect(editor.setCustomIcon(imageData: imageData(width: 40, height: 40)))
    let kept = editor.iconPNG
    for (failure, message) in [
        (IconFetchError.noIconFound, ItemEditorModel.iconNotFoundMessage),
        (.unreachable, ItemEditorModel.iconUnreachableMessage),
        (.tooLarge, ItemEditorModel.iconTooLargeMessage),
        (.noWebsite, ItemEditorModel.iconNoWebsiteMessage),
    ] {
        h.icons.result = .failure(failure)
        await editor.fetchIcon()
        #expect(editor.iconState == .failed(message))
        #expect(editor.iconPNG == kept)
        #expect(!message.contains("example.test"))
    }
}

@Test @MainActor func aCustomImageIsNormalisedAndNonImagesAreRejected() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    #expect(!editor.setCustomIcon(imageData: Data("not an image".utf8)))
    #expect(editor.iconState == .failed(ItemEditorModel.iconNotAnImageMessage) && editor.iconPNG == nil)
    // A large, noisy JPEG becomes a small PNG that fits the item format's limit.
    #expect(editor.setCustomIcon(imageData: imageData(width: 1500, height: 900, type: "public.jpeg", noise: true)))
    let png = try #require(editor.iconPNG)
    #expect(png.count <= 24 * 1024 && png.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    let size = try #require(pngSize(png))
    #expect(size.0 <= 64 && size.1 <= 64 && editor.iconSource == "custom")
    #expect(editor.document["icon"]?["fetched_from"] == nil)
    // Too large a source is refused.
    #expect(!editor.setCustomIcon(imageData: imageData(width: 2100, height: 10)))
}

@Test @MainActor func removingTheIconDropsItFromTheSavedItemAndAnEditKeepsIt() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let first = try #require(h.app.vault?.editor)
    first.title = "Mail"
    #expect(first.setCustomIcon(imageData: imageData(width: 64, height: 64)))
    await first.save()
    let saved = try #require(h.data.saved.first?.item.document)
    #expect(saved["icon"]?["png"]?.stringValue != nil)

    h.data.editDocuments["7"] = saved
    h.data.items = [summary("7", "Mail")]
    await h.app.vault?.reload()
    await h.app.vault?.edit("7")
    let editor = try #require(h.app.vault?.editor)
    #expect(editor.iconPNG != nil)
    editor.title = "Mail 2"
    await editor.save()
    #expect(h.data.saved.last?.item.document["icon"] == saved["icon"], "editing keeps the icon")

    h.app.vault?.newItem(type: "login")
    let second = try #require(h.app.vault?.editor)
    second.title = "Gone"
    #expect(second.setCustomIcon(imageData: imageData(width: 64, height: 64)))
    second.removeIcon()
    #expect(second.iconPNG == nil && second.iconState == .idle)
    await second.save()
    #expect(h.data.saved.last?.item.document["icon"] == nil)
}


@Test @MainActor func aBuiltinIconIsRenderedNormalisedAndStoredWithItsId() async throws {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    #expect(editor.setBuiltinIcon(id: "building.columns"))
    let png = try #require(editor.iconPNG)
    #expect(png.count <= 24 * 1024 && pngSize(png)! == (64, 64))
    #expect(editor.iconSource == "builtin" && editor.document["icon"]?["id"]?.stringValue == "building.columns")
    #expect(editor.document["icon"]?["fetched_from"] == nil)
    // Unknown or malformed ids change nothing.
    for bad in ["nope", "", "Has Caps", String(repeating: "a", count: 41), "a/b"] {
        #expect(!editor.setBuiltinIcon(id: bad))
    }
    #expect(editor.iconPNG == png && editor.iconState == .failed(ItemEditorModel.iconNotAnImageMessage))
    editor.title = "Bank"
    await editor.save()
    #expect(h.data.saved.last?.item.document["icon"]?["source"]?.stringValue == "builtin")
    #expect(h.icons.asked.isEmpty, "a built-in icon needs no network")
}

@Test @MainActor func refreshReplacesAFetchedIconAndAFailedRefreshKeepsIt() async throws {
    let h = await Harness.unlocked()
    let first = testSquarePNG(side: 20), second = testSquarePNG(side: 40)
    h.app.vault?.newItem(type: "login")
    let editor = try #require(h.app.vault?.editor)
    editor.url = "https://example.test"
    h.icons.result = .success(FetchedIcon(png: first, origin: "https://example.test"))
    await editor.fetchIcon()
    #expect(editor.iconWasFetched)
    let before = editor.iconPNG
    h.icons.result = .failure(.unreachable)
    await editor.fetchIcon()
    #expect(editor.iconPNG == before && editor.iconState == .failed(ItemEditorModel.iconUnreachableMessage))
    h.icons.result = .success(FetchedIcon(png: second, origin: "https://example.test"))
    await editor.fetchIcon()
    #expect(editor.iconPNG == second && editor.iconState == .idle)
}

// MARK: automatic icon while editing, 3 s after the last change to the website (ADR 0026)

/// Types a website and lets the debounce run out: the 3 s pass and the fetch (if any) finishes.
@MainActor private func typeWebsite(_ h: Harness, _ editor: ItemEditorModel, _ url: String, wait: Bool = true) async {
    editor.url = url
    guard wait, let work = editor.iconWork else { return }
    await advance(h.clock, by: .seconds(3))
    await work.value
}

@MainActor private func newLoginEditor(_ h: Harness) throws -> ItemEditorModel {
    h.app.vault?.closeEditor()   // an editor with changes would stay open and ask first
    h.app.vault?.newItem(type: "login")
    return try #require(h.app.vault?.editor)
}

private func fetched(_ side: Int = 64) -> Result<FetchedIcon, IconFetchError> {
    .success(FetchedIcon(png: testSquarePNG(side: side), origin: "https://example.test"))
}

@Test @MainActor func theIconIsFetchedOnceThreeSecondsAfterTheLastChangeAndNothingIsSaved() async throws {
    let h = await Harness.unlocked()
    h.icons.result = fetched()
    let editor = try newLoginEditor(h)
    editor.url = "https://exa"
    await untilTimer(on: h.clock, endsWithin: .seconds(3))
    h.clock.advance(by: .seconds(2))
    editor.url = "https://example.test"       // every change restarts the timer
    await untilTimer(on: h.clock, endsWithin: .seconds(3))
    h.clock.advance(by: .seconds(2))          // 4 s since the first change, 2 s since the last
    await settle()
    #expect(h.icons.asked.isEmpty && editor.iconPNG == nil, "not before 3 s of quiet")
    h.clock.advance(by: .seconds(1))
    await editor.iconWork?.value
    #expect(h.icons.asked == ["https://example.test"], "once, for the final value")
    #expect(editor.iconPNG != nil && editor.iconSource == "fetched" && editor.iconState == .idle)
    #expect(h.data.saved.isEmpty, "the fetch writes nothing to the vault")
    // Save keeps it.
    editor.title = "Site"
    await editor.save()
    #expect(h.data.saved.count == 1 && h.data.saved[0].item.document["icon"]?["source"]?.stringValue == "fetched")
}

@Test @MainActor func theFetchShowsProgressAndCancelDiscardsTheIcon() async throws {
    let h = await Harness.unlocked()
    h.icons.result = fetched()
    let editor = try newLoginEditor(h)
    await typeWebsite(h, editor, "https://example.test")
    #expect(editor.iconPNG != nil)
    h.app.vault?.closeEditor()
    #expect(h.data.saved.isEmpty && editor.iconPNG == nil)
}

@Test @MainActor func theAutomaticFetchStaysOffWhenItShouldNot() async throws {
    // Setting off: the typed website is not contacted; the manual menu fetch still works.
    let off = await Harness.unlocked()
    off.settings.autoFetchIcons = false
    off.icons.result = fetched()
    let e1 = try newLoginEditor(off)
    await typeWebsite(off, e1, "https://example.test")
    #expect(off.icons.asked.isEmpty && e1.iconPNG == nil)
    await e1.fetchIcon()
    #expect(off.icons.asked.count == 1 && e1.iconPNG != nil)

    // An invalid website, or a note.
    let bad = await Harness.unlocked()
    let e2 = try newLoginEditor(bad)
    await typeWebsite(bad, e2, "ftp://example.test")
    await typeWebsite(bad, e2, "")
    #expect(bad.icons.asked.isEmpty)

    // A custom or built-in icon is never replaced.
    let custom = await Harness.unlocked()
    custom.icons.result = fetched()
    let e3 = try newLoginEditor(custom)
    #expect(e3.setBuiltinIcon(id: "globe"))
    await typeWebsite(custom, e3, "https://example.test")
    #expect(custom.icons.asked.isEmpty && e3.iconSource == "builtin")
    let e4 = try newLoginEditor(custom)
    #expect(e4.setCustomIcon(imageData: testSquarePNG(side: 30)))
    await typeWebsite(custom, e4, "https://example.test")
    #expect(custom.icons.asked.isEmpty && e4.iconSource == "custom")

    // An icon the user removed in this session is not fetched back.
    let removed = await Harness.unlocked()
    removed.icons.result = fetched()
    let e5 = try newLoginEditor(removed)
    e5.setBuiltinIcon(id: "globe")
    e5.removeIcon()
    await typeWebsite(removed, e5, "https://example.test")
    #expect(removed.icons.asked.isEmpty && e5.iconPNG == nil)
}

@Test @MainActor func oneAttemptPerDistinctWebsiteAndAFailureIsSilent() async throws {
    let h = await Harness.unlocked()
    h.icons.result = .failure(.noIconFound)
    let editor = try newLoginEditor(h)
    await typeWebsite(h, editor, "https://a.example")
    #expect(h.icons.asked == ["https://a.example"])
    #expect(editor.iconState == .idle && editor.iconPNG == nil, "no message, no icon: the letter tile stays")
    await typeWebsite(h, editor, "https://b.example")
    await typeWebsite(h, editor, "https://a.example")   // typed again later: no new attempt
    #expect(h.icons.asked == ["https://a.example", "https://b.example"])
    // The explicit menu item still reports its failure.
    await editor.fetchIcon()
    #expect(editor.iconState == .failed(ItemEditorModel.iconNotFoundMessage))
}

@Test @MainActor func aDifferentWebsiteReplacesAFetchedIconButNotAfterTheUserChoseOne() async throws {
    let h = await Harness.unlocked()
    let editor = try newLoginEditor(h)
    h.icons.result = fetched(20)
    await typeWebsite(h, editor, "https://a.example")
    let first = editor.iconPNG
    h.icons.result = fetched(40)
    await typeWebsite(h, editor, "https://b.example")
    #expect(editor.iconPNG != first && editor.iconSource == "fetched")
    #expect(editor.setBuiltinIcon(id: "globe"))
    await typeWebsite(h, editor, "https://c.example")
    #expect(editor.iconSource == "builtin" && h.icons.asked.count == 2)
}

@Test @MainActor func aStaleResultIsDropped() async throws {
    let h = await Harness.unlocked()
    h.icons.result = fetched()
    let editor = try newLoginEditor(h)
    // While the site is being asked, the website changes again.
    h.icons.onFetch = { Task { @MainActor in editor.url = "https://other.example" } }
    editor.url = "https://a.example"
    let work = try #require(editor.iconWork)
    await advance(h.clock, by: .seconds(3))
    await work.value
    await eventually("the website did not change") { editor.url == "https://other.example" }
    #expect(editor.iconPNG == nil && editor.iconState != .fetching, "the late result for the old website is not used")
    h.icons.onFetch = nil
    // Saved or closed before the result arrives: dropped too.
    let h2 = await Harness.unlocked()
    h2.icons.result = fetched()
    let e2 = try newLoginEditor(h2)
    e2.title = "T"
    e2.url = "https://a.example"
    await untilTimer(on: h2.clock, endsWithin: .seconds(3))
    await e2.save()
    h2.clock.advance(by: .seconds(3))
    await e2.iconWork?.value
    #expect(h2.icons.asked.isEmpty, "saving cancels the pending fetch")
}

@Test @MainActor func inEditModeOnlyAChangedWebsiteFetchesAndOnlyOverANoneOrFetchedIcon() async throws {
    let h = await Harness.unlocked()
    h.icons.result = fetched()
    func doc(_ icon: JSONValue?) -> JSONValue {
        var d: [String: JSONValue] = ["schema": .number(1), "type": .string("login"), "title": .string("Site"),
            "fields": .object(["username": .string("u"), "password": .string("p"),
                "urls": .array([.object(["url": .string("https://old.example"), "label": .string("website")])])])]
        d["icon"] = icon
        return .object(d)
    }
    h.data.items = [summary("1", "Site"), summary("2", "Site"), summary("3", "Site")]
    h.data.editDocuments["1"] = doc(nil)
    h.data.editDocuments["2"] = doc(.object(["png": .string(testSquarePNG(side: 20).base64EncodedString()), "source": .string("custom")]))
    h.data.editDocuments["3"] = doc(.object(["png": .string(testSquarePNG(side: 20).base64EncodedString()), "source": .string("fetched")]))
    await h.app.vault?.reload()

    // 1: no icon. Opening and editing other fields fetches nothing; changing the website does.
    await h.app.vault?.edit("1")
    var editor = try #require(h.app.vault?.editor)
    editor.title = "Site 2"
    await settle()
    h.clock.advance(by: .seconds(5))
    #expect(h.icons.asked.isEmpty, "unchanged website: nothing")
    await typeWebsite(h, editor, "https://new.example")
    #expect(h.icons.asked == ["https://new.example"] && editor.iconPNG != nil)
    h.app.vault?.closeEditor()

    // 2: a custom icon is kept.
    await h.app.vault?.edit("2")
    editor = try #require(h.app.vault?.editor)
    await typeWebsite(h, editor, "https://new2.example")
    #expect(h.icons.asked.count == 1 && editor.iconSource == "custom")
    h.app.vault?.closeEditor()

    // 3: a fetched icon is replaced when the website changes.
    await h.app.vault?.edit("3")
    editor = try #require(h.app.vault?.editor)
    let before = editor.iconPNG
    await typeWebsite(h, editor, "https://new3.example")
    #expect(h.icons.asked.count == 2 && editor.iconPNG != before)
}

@Test @MainActor func theSettingsSwitchIsStored() async throws {
    let h = await Harness.unlocked()
    let model = try #require(SettingsModel(app: h.app))
    #expect(model.autoFetchIcons)
    model.setAutoFetchIcons(false)
    #expect(!model.autoFetchIcons && !h.settings.autoFetchIcons)
}

// MARK: item view and editor chrome (tags, strength estimate, timestamps)

@Test @MainActor func theEditorAddsAndRemovesTagsWithinTheCoreLimits() async {
    let h = await Harness.unlocked()
    h.app.vault?.newItem(type: "login")
    let editor = try! #require(h.app.vault?.editor)
    #expect(editor.addTag("  work "))
    #expect(!editor.addTag("WORK"), "a duplicate is refused")
    #expect(!editor.addTag("   "), "an empty tag is refused")
    #expect(!editor.addTag(String(repeating: "x", count: 51)), "a tag over 50 characters is refused")
    #expect(editor.tags == ["work"])
    for index in 0..<30 { editor.addTag("t\(index)") }
    #expect(editor.tags.count == ItemEditorModel.maxTags)
    editor.removeTag("work")
    #expect(!editor.tags.contains("work"))
}

@Test func theStrengthEstimateGrowsWithLengthAndVariety() {
    #expect(PasswordStrength.strength(of: "") == nil)
    #expect(PasswordStrength.strength(of: "abc123") == .weak)
    #expect(PasswordStrength.strength(of: "correcthorse9") == .fair)
    #expect(PasswordStrength.strength(of: "Tr0ub4dor&3-Xk9!vQ2") == .excellent)
    #expect(PasswordStrength.fraction(of: "a") < PasswordStrength.fraction(of: "a much longer Passw0rd!"))
}

@Test func itemTimestampsParseWithAndWithoutFractionalSeconds() {
    #expect(ItemTimestamp.date("2026-11-20T10:00:00Z") != nil)
    #expect(ItemTimestamp.date("2026-11-20T10:00:00.123Z") != nil)
    #expect(ItemTimestamp.date("yesterday") == nil && ItemTimestamp.date(nil) == nil)
}

@Test @MainActor func theGeneratorPageKeepsTheOpenEditorAndGoesAwayForAnItem() async {
    let h = await Harness.unlocked()
    let vault = h.app.vault!
    vault.newItem(type: "login")
    vault.editor?.title = "Draft"
    vault.showGenerator()
    #expect(vault.showsGenerator && vault.editor?.title == "Draft")

    vault.filter = .all   // the same category as before still leaves the page
    #expect(!vault.showsGenerator && vault.editor?.title == "Draft")

    vault.showGenerator()
    vault.newItem(type: "note")
    #expect(!vault.showsGenerator && vault.asksToDiscard, "the question is asked by the editor, so it must be on screen")
}
