#if os(iOS)
import XCTest

/// UI tests of the iOS app on a simulator (ios-app.md §7.5). Same setup as the Mac tests: a DEBUG
/// test-mode app (in-memory secrets and files, fast key derivation) against a local Worker that
/// `scripts/apple.sh uitest --ios` starts. They look at elements and accessibility identifiers only:
/// nothing here takes or attaches a picture of the screen.
final class IOSUITests: XCTestCase {
    private let password = "test-only ui password"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(extra: [String] = []) throws -> XCUIApplication {
        guard let api = ProcessInfo.processInfo.environment["URKEY_UITEST_API"] else {
            throw XCTSkip("set URKEY_UITEST_API (scripts/apple.sh uitest --ios starts a local Worker)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", api] + extra
        app.launch()
        return app
    }

    // MARK: helpers

    /// An element by identifier whatever its type.
    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func text(_ element: XCUIElement) -> String {
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    private func type(_ text: String, into element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "missing field \(element)", file: file, line: line)
        element.tap()
        element.typeText(text)
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "missing \(element)", file: file, line: line)
        element.tap()
    }

    /// Hides the software keyboard so it does not cover the button below a form.
    private func dismissKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.count > 0 else { return }
        for name in ["Return", "return", "Done", "done", "Go", "go"] where app.keyboards.buttons[name].exists {
            app.keyboards.buttons[name].tap()
            break
        }
        if app.keyboards.count > 0 { app.swipeDown() }
    }

    /// The navigation back button. Every level of the stack has one, so take the one that can be hit.
    private func goBack(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let backs = app.buttons.matching(identifier: "BackButton")
        XCTAssertTrue(backs.firstMatch.waitForExistence(timeout: 10), "no back button", file: file, line: line)
        guard let back = backs.allElementsBoundByIndex.last(where: { $0.isHittable }) else {
            return XCTFail("no hittable back button", file: file, line: line)
        }
        back.tap()
    }

    private func isUnlocked(_ app: XCUIApplication) -> XCUIElement { app.buttons["toolbar.lock"] }

    /// Creates an account and confirms the kit, ending in the empty vault.
    private func reachTheVault(_ app: XCUIApplication) throws {
        tap(app.buttons["welcome.create"])
        type("ui-\(UUID().uuidString.lowercased())@example.test", into: app.textFields["create.email"])
        type(password, into: app.secureTextFields["create.password"])
        type(password, into: app.secureTextFields["create.confirm"])
        dismissKeyboard(app)
        tap(app.buttons["create.submit"])
        let recovery = app.staticTexts["kit.recoveryKey"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 30), "the Emergency Kit did not appear")
        let kit = try XCTUnwrap(recovery.value as? String)
        XCTAssertTrue(kit.hasPrefix("UKR1-"))
        // iOS offers Print and Save to Files, and no share sheet (Q-N4-4).
        XCTAssertTrue(app.buttons["kit.print"].exists)
        XCTAssertTrue(app.buttons["kit.save"].exists)
        type(String(kit.filter { $0 != "-" }.suffix(4)), into: app.textFields["kit.confirmation"])
        dismissKeyboard(app)
        tap(app.buttons["kit.continue"])
        XCTAssertTrue(isUnlocked(app).waitForExistence(timeout: 15), "the vault did not open")
    }

    // MARK: tests

    func testCreateAccountThenLockAndUnlock() throws {
        let app = try launch()
        try reachTheVault(app)
        XCTAssertTrue(any(app, "list.empty").waitForExistence(timeout: 5))

        // Settings is a list: no SSH page, and no export or restore (R-IOS-1).
        tap(app.buttons["toolbar.settings"])
        XCTAssertTrue(any(app, "settings.general").waitForExistence(timeout: 5))
        XCTAssertTrue(any(app, "settings.security").exists)
        XCTAssertTrue(any(app, "settings.devices").exists)
        XCTAssertTrue(any(app, "settings.activity").exists)
        XCTAssertTrue(any(app, "settings.about").exists)
        XCTAssertFalse(any(app, "settings.ssh").exists, "no SSH page on iOS")
        XCTAssertFalse(app.staticTexts["SSH"].exists)
        tap(any(app, "settings.security"))
        XCTAssertTrue(any(app, "settings.changePassword").waitForExistence(timeout: 5))
        XCTAssertFalse(any(app, "settings.export").exists, "no export on iOS")
        XCTAssertFalse(any(app, "settings.restore").exists, "no restore on iOS")
        goBack(app)   // back to the Settings list
        tap(app.buttons["settings.done"])
        XCTAssertTrue(isUnlocked(app).waitForExistence(timeout: 5))

        // The Lock button locks: nothing of the vault is on screen.
        tap(isUnlocked(app))
        XCTAssertTrue(app.staticTexts["lock.title"].waitForExistence(timeout: 10))
        XCTAssertFalse(isUnlocked(app).exists)

        // A wrong password is refused with one message; the right one unlocks.
        let lockPassword = app.secureTextFields["lock.password"]
        type("not the password", into: lockPassword)
        tap(app.buttons["lock.unlock"])
        XCTAssertTrue(app.staticTexts["lock.error"].waitForExistence(timeout: 15))

        type(password, into: lockPassword)
        tap(app.buttons["lock.unlock"])
        XCTAssertTrue(isUnlocked(app).waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["lock.title"].exists)
    }

    /// Biometric unlock (R-IOS-5): turn it on with the master password, lock, unlock with the (fake)
    /// Face ID. The app runs with `-UrkeyFakeBiometric YES`: no real prompt, no sensor.
    func testEnableBiometricThenLockAndUnlockWithIt() throws {
        let app = try launch(extra: ["-UrkeyFakeBiometric", "YES"])
        try reachTheVault(app)

        tap(app.buttons["toolbar.settings"])
        tap(any(app, "settings.security"))
        let toggle = app.switches["settings.biometric"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "0", "off by default")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let sheetPassword = app.secureTextFields["confirm.password"]
        XCTAssertTrue(sheetPassword.waitForExistence(timeout: 5), "turning it on asks for the master password")

        // A wrong password is refused with one message and nothing is turned on.
        type("not the password", into: sheetPassword)
        tap(app.buttons["confirm.submit"])
        XCTAssertTrue(any(app, "confirm.error").waitForExistence(timeout: 15))
        XCTAssertEqual(toggle.value as? String, "0")

        // The right password turns it on.
        sheetPassword.tap()
        sheetPassword.typeText(password)
        tap(app.buttons["confirm.submit"])
        let on = NSPredicate { _, _ in (toggle.value as? String) == "1" }
        wait(for: [XCTNSPredicateExpectation(predicate: on, object: nil)], timeout: 20)
        XCTAssertFalse(app.secureTextFields["confirm.password"].exists)
        goBack(app)
        tap(app.buttons["settings.done"])

        // Lock: the lock screen offers Face ID and the (fake) prompt opens the vault at once; if the
        // scene was not yet active for the auto-prompt, the button does.
        tap(isUnlocked(app))
        let button = app.buttons["lock.biometric"]
        if button.waitForExistence(timeout: 3) {
            XCTAssertTrue(button.label.contains("Face ID"))
            if button.exists && button.isHittable { button.tap() }
        }
        XCTAssertTrue(isUnlocked(app).waitForExistence(timeout: 15), "unlocked by the biometric")
        XCTAssertFalse(app.staticTexts["lock.title"].exists)

        // The password was never typed, so this is a biometric (vault-only) session: Settings says so.
        tap(app.buttons["toolbar.settings"])
        tap(any(app, "settings.security"))
        XCTAssertTrue(any(app, "settings.biometric.vaultOnly").waitForExistence(timeout: 10))
    }

    func testAddLoginWithGeneratorThenRevealCopySearchEditAndDelete() throws {
        let app = try launch()
        try reachTheVault(app)
        XCTAssertTrue(any(app, "list.empty").waitForExistence(timeout: 5), "a new vault shows the empty state")

        // New login.
        tap(any(app, "toolbar.new"))
        let login = app.buttons["Login"].firstMatch
        tap(login)
        type("Bank of Example", into: app.textFields["editor.title"])
        type("alice", into: app.textFields["editor.username"])

        // Password from the generator.
        tap(app.buttons["editor.generate"])
        let generated = any(app, "generator.value")
        XCTAssertTrue(generated.waitForExistence(timeout: 5))
        let generatedText = text(generated)
        XCTAssertGreaterThanOrEqual(generatedText.count, 20)
        tap(app.buttons["generator.use"])
        tap(app.buttons["editor.save"])

        // The saved item opens, its password hidden.
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertEqual(text(any(app, "detail.title")), "Bank of Example")
        XCTAssertTrue(any(app, "detail.password.dots").waitForExistence(timeout: 3))
        XCTAssertFalse(any(app, "detail.password.value").exists, "the password is hidden until asked for")

        // Reveal shows exactly what the generator made; Hide hides it again.
        tap(app.buttons["detail.reveal.password"])
        let revealed = any(app, "detail.password.value")
        XCTAssertTrue(revealed.waitForExistence(timeout: 5))
        XCTAssertEqual(text(revealed), generatedText)
        tap(app.buttons["detail.hide.password"])
        XCTAssertFalse(any(app, "detail.password.value").exists)

        // Copy gives feedback and never shows the value.
        tap(app.buttons["detail.copy.password"])
        let toast = any(app, "toast")
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "copying shows a toast")
        XCTAssertTrue(text(toast).hasPrefix("Password copied"))
        XCTAssertFalse(text(toast).contains(generatedText))

        // Back to the list, then search.
        goBack(app)
        let search = app.searchFields.firstMatch
        tap(search)
        search.typeText("bank")
        XCTAssertTrue(any(app, "item.Bank of Example").waitForExistence(timeout: 5))
        search.typeText("zzzz")
        XCTAssertTrue(any(app, "list.noResults").waitForExistence(timeout: 5))
        tap(app.searchFields.buttons["Clear text"].firstMatch)
        XCTAssertTrue(any(app, "item.Bank of Example").waitForExistence(timeout: 5))
        if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() }

        // Open it again and edit.
        tap(any(app, "item.Bank of Example"))
        tap(app.buttons["detail.edit"])
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Bank of Example".count))
        title.typeText("Bank (edited)")
        tap(app.buttons["editor.save"])
        let edited = any(app, "detail.title")
        XCTAssertTrue(edited.waitForExistence(timeout: 10))
        XCTAssertEqual(text(edited), "Bank (edited)")

        // Delete, with a confirmation.
        tap(any(app, "detail.more"))
        tap(app.buttons["Delete"].firstMatch)
        let confirm = app.sheets.buttons["Delete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "deleting asks for confirmation")
        confirm.tap()
        XCTAssertTrue(any(app, "list.empty").waitForExistence(timeout: 10), "the vault is empty again")
    }

    /// R-IOS-6: after the app has been in the background longer than the limit (3 s, a DEBUG-only launch
    /// argument), coming back shows the lock screen and nothing of the vault.
    func testTheVaultLocksAfterTheAppWasInTheBackground() throws {
        let app = try launch(extra: ["-UrkeyAutoLockSeconds", "3"])
        try reachTheVault(app)
        XCTAssertTrue(isUnlocked(app).exists)

        XCUIDevice.shared.press(.home)
        let left = expectation(
            for: NSPredicate(format: "state != %d", XCUIApplication.State.runningForeground.rawValue), evaluatedWith: app)
        wait(for: [left], timeout: 10)
        // Time has to pass: the limit is measured from going to the background.
        let away = expectation(description: "away")
        away.isInverted = true
        wait(for: [away], timeout: 5)

        app.activate()
        XCTAssertTrue(app.staticTexts["lock.title"].waitForExistence(timeout: 10), "the vault did not lock")
        XCTAssertFalse(isUnlocked(app).exists, "nothing of the vault stays on screen")
    }
}
#endif
