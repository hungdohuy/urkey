#if os(macOS)
import XCTest

/// UI tests of the unlocked app (design §6.4, R-MAC-1): add a login with the generator, reveal and copy
/// it, search, edit, delete. Same setup as the first test: a DEBUG test-mode app against a local Worker.
final class VaultUITests: XCTestCase {
    private let password = "test-only ui password"

    override func setUpWithError() throws {
        continueAfterFailure = false
        ignoreInputSourceIndicator()
    }

    private func launch(extra: [String] = []) throws -> XCUIApplication {
        guard let api = ProcessInfo.processInfo.environment["URKEY_UITEST_API"] else {
            throw XCTSkip("set URKEY_UITEST_API (scripts/apple.sh uitest starts a local Worker)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", api] + extra
        app.launch()
        return app
    }

    /// Creates an account and confirms the kit, ending in the empty vault.
    private func reachTheVault(_ app: XCUIApplication) throws {
        let create = app.buttons["welcome.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.click()
        type("ui-\(UUID().uuidString.lowercased())@example.test", into: app.textFields["create.email"])
        type(password, into: app.secureTextFields["create.password"])
        type(password, into: app.secureTextFields["create.confirm"])
        app.buttons["create.submit"].click()
        let recovery = app.staticTexts["kit.recoveryKey"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 30))
        let text = try XCTUnwrap(recovery.value as? String)
        type(String(text.filter { $0 != "-" }.suffix(4)), into: app.textFields["kit.confirmation"])
        app.buttons["kit.continue"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15))
    }

    /// An element by identifier whatever its type (selectable text is not exposed as a static text).
    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func text(_ element: XCUIElement) -> String {
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    private func type(_ text: String, into element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "missing field \(element)")
        element.click()
        element.typeText(text)
    }

    /// Notes a step in the result. It does not capture the screen: a window picture also shows
    /// whatever is in front of it, which can be another app.
    private func step(_ name: String) {
        XCTContext.runActivity(named: name) { _ in }
    }

    func testAddAOneTimePasswordFromASetupLinkAndSeeItInTheDetail() throws {
        let app = try launch()
        try reachTheVault(app)
        app.descendants(matching: .any)["toolbar.new"].firstMatch.click()
        app.menuItems["Login"].firstMatch.click()
        type("Mail", into: app.textFields["editor.title"])

        // A made-up secret (test data only), as the service's setup link.
        // The Mac editor keeps optional blocks under "Add more" (collapsed for a new item).
        any(app, "editor.addMore").click()
        app.buttons["editor.totp.add"].click()
        let field = any(app, "editor.totp.field")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        field.typeText("otpauth://totp/Example:demo@example.test?secret=JBSWY3DPEHPK3PXP&issuer=Example")
        app.buttons["editor.totp.submit"].click()

        // The editor shows the live code before saving.
        let live = any(app, "editor.totp.code")
        XCTAssertTrue(live.waitForExistence(timeout: 5))
        XCTAssertEqual((live.value as? String)?.count, 6, "a six-digit code is shown while editing")
        XCTAssertTrue(app.buttons["editor.totp.remove"].exists)
        app.buttons["editor.save"].click()

        let code = any(app, "detail.totp.code")
        XCTAssertTrue(code.waitForExistence(timeout: 10), "the saved item shows its one-time code")
        XCTAssertEqual((code.value as? String)?.count, 6)
    }

    func testAddLoginWithGeneratorThenRevealCopySearchEditAndDelete() throws {
        let app = try launch()
        try reachTheVault(app)
        XCTAssertTrue(any(app, "list.empty").waitForExistence(timeout: 5), "a new vault shows the empty state")
        step("1-empty-vault")

        // New login.
        app.descendants(matching: .any)["toolbar.new"].firstMatch.click()
        app.menuItems["Login"].firstMatch.click()
        type("Bank of Example", into: app.textFields["editor.title"])
        type("alice", into: app.textFields["editor.username"])

        // Password from the generator.
        app.buttons["editor.generate"].click()
        let generated = any(app, "generator.value")
        XCTAssertTrue(generated.waitForExistence(timeout: 5))
        let generatedText = text(generated)
        XCTAssertGreaterThanOrEqual(generatedText.count, 20)
        step("2-editor-generator")
        app.buttons["generator.use"].click()
        app.buttons["editor.save"].click()

        // The saved item opens, its password hidden.
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertEqual(text(any(app, "detail.title")), "Bank of Example")
        XCTAssertTrue(any(app, "detail.password.dots").waitForExistence(timeout: 3))
        XCTAssertFalse(any(app, "detail.password.value").exists, "the password is hidden until asked for")

        // Reveal shows exactly what the generator made; Hide hides it again.
        app.buttons["detail.reveal.password"].click()
        let revealed = any(app, "detail.password.value")
        XCTAssertTrue(revealed.waitForExistence(timeout: 5))
        XCTAssertEqual(text(revealed), generatedText)
        step("3-revealed")
        app.buttons["detail.hide.password"].click()
        XCTAssertFalse(any(app, "detail.password.value").exists)

        // Copy gives feedback and never shows the value.
        app.buttons["detail.copy.password"].click()
        let copied = any(app, "copied")
        XCTAssertTrue(copied.waitForExistence(timeout: 5), "the copied field says so")
        let said = text(copied)
        XCTAssertTrue(said.hasPrefix("Password copied"))
        XCTAssertFalse(said.contains(generatedText))

        // Search.
        let search = app.searchFields.firstMatch
        search.click()
        search.typeText("bank")
        XCTAssertTrue(any(app, "item.Bank of Example").waitForExistence(timeout: 5))
        search.typeKey("a", modifierFlags: .command)
        search.typeText("zzzz")
        XCTAssertTrue(any(app, "list.noResults").waitForExistence(timeout: 5))
        search.typeKey("a", modifierFlags: .command)
        search.typeKey(.delete, modifierFlags: [])
        XCTAssertTrue(any(app, "item.Bank of Example").waitForExistence(timeout: 5))
        step("4-vault-with-item")

        // Edit.
        app.buttons["detail.edit"].click()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.click()
        title.typeKey("a", modifierFlags: .command)
        title.typeText("Bank (edited)")
        app.buttons["editor.save"].click()
        let edited = any(app, "detail.title")
        XCTAssertTrue(edited.waitForExistence(timeout: 10))
        XCTAssertEqual(text(edited), "Bank (edited)")

        // Delete, with a confirmation.
        any(app, "detail.more").click()
        // The item belongs to the More-actions menu: `app.menuItems` would also match the Edit menu's.
        any(app, "detail.more").menuItems["Delete"].click()
        let confirm = app.sheets.buttons["Delete item"].firstMatch   // in the sheet: `app.buttons` also matches the Touch Bar
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "deleting asks for confirmation")
        confirm.click()
        XCTAssertTrue(any(app, "list.empty").waitForExistence(timeout: 10), "the vault is empty again")
    }

    /// The Generator page of the sidebar: copies and says so in the value's field, and the draft and the search it was opened over are still there after it.
    func testTheGeneratorPageCopiesAndKeepsTheDraft() throws {
        let app = try launch()
        try reachTheVault(app)
        XCTAssertTrue(any(app, "sidebar.version").exists, "the version is beside the sync state")
        any(app, "toolbar.new").click()
        app.menuItems["Login"].firstMatch.click()
        type("Draft", into: app.textFields["editor.title"])

        any(app, "sidebar.Generator").click()
        XCTAssertTrue(any(app, "generator.value").waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["editor.title"].exists)
        any(app, "generator.copy").click()
        let copied = any(app, "copied")
        XCTAssertTrue(copied.waitForExistence(timeout: 5))
        XCTAssertTrue(text(copied).hasPrefix("Password copied"))

        // The keyboard stays in the sidebar across the two pages.
        any(app, "sidebar.Generator").click()
        app.typeKey(.upArrow, modifierFlags: [])
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the arrow key leaves the generator")
        XCTAssertEqual(title.value as? String, "Draft")
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(any(app, "generator.value").waitForExistence(timeout: 5), "the sidebar still has the keyboard")
    }

    /// R-MAC-4: with a 5 s idle limit (a DEBUG-only launch argument), leaving the keyboard and mouse alone
    /// locks the vault and removes it from the screen.
    func testTheVaultLocksByItselfWhenIdle() throws {
        let app = try launch(extra: ["-UrkeyAutoLockSeconds", "5"])
        try reachTheVault(app)
        XCTAssertTrue(app.staticTexts["vault.title"].exists)
        // No input from here on. The idle time is system-wide, so the wait includes the 1 s poll.
        let locked = app.staticTexts["lock.title"]
        XCTAssertTrue(locked.waitForExistence(timeout: 30), "the vault did not lock after being idle")
        XCTAssertFalse(app.staticTexts["vault.title"].exists, "nothing of the vault stays on screen")
    }
}
#endif
