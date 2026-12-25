#if os(macOS)
import XCTest

/// Biometric unlock on the Mac (R-MAC-3, biometric-unlock.md §6): turn it on with the master password,
/// lock, unlock with the biometric, and see that a key change in that session asks for the password.
/// The app runs in DEBUG test mode with `-UrkeyFakeBiometric YES`: a scripted fake stands in for the
/// Touch ID sensor, so nothing here shows a system prompt. No screenshots; elements only.
final class BiometricUITests: XCTestCase {
    private let password = "test-only ui password"

    override func setUpWithError() throws {
        continueAfterFailure = false
        ignoreInputSourceIndicator()
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func type(_ text: String, into element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "missing field \(element)")
        element.click()
        element.typeText(text)
    }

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
        let value = try XCTUnwrap(recovery.value as? String)
        type(String(value.filter { $0 != "-" }.suffix(4)), into: app.textFields["kit.confirmation"])
        app.buttons["kit.continue"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15))
    }

    func testEnableWithPasswordThenLockAndUnlockWithBiometricThenKeyChangeAsksForPassword() throws {
        guard let api = ProcessInfo.processInfo.environment["URKEY_UITEST_API"] else {
            throw XCTSkip("set URKEY_UITEST_API (scripts/apple.sh uitest starts a local Worker)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", api, "-UrkeyFakeBiometric", "YES"]
        app.launch()
        try reachTheVault(app)

        // Settings › Security: the row is off; turning it on asks for the master password.
        app.typeKey(",", modifierFlags: .command)
        let securityTab = app.toolbars.buttons["Security"].firstMatch
        XCTAssertTrue(securityTab.waitForExistence(timeout: 5))
        securityTab.click()
        let toggle = any(app, "settings.biometric")
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? Int, 0, "off by default")
        toggle.click()
        let sheetPassword = app.secureTextFields["confirm.password"]
        XCTAssertTrue(sheetPassword.waitForExistence(timeout: 5), "turning it on asks for the master password")

        // A wrong password is refused with one message and nothing is turned on.
        sheetPassword.click()
        sheetPassword.typeText("not the password")
        app.buttons["confirm.submit"].click()
        XCTAssertTrue(any(app, "confirm.error").waitForExistence(timeout: 15))
        XCTAssertEqual(toggle.value as? Int, 0)

        // The right one turns it on.
        sheetPassword.click()
        sheetPassword.typeText(password)
        app.buttons["confirm.submit"].click()
        let on = NSPredicate { _, _ in (toggle.value as? Int) == 1 }
        wait(for: [XCTNSPredicateExpectation(predicate: on, object: nil)], timeout: 20)
        XCTAssertFalse(app.secureTextFields["confirm.password"].exists)

        // Close Settings, lock: the lock screen offers the biometric.
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 5))
        app.typeKey("l", modifierFlags: .command)

        // The auto-prompt (the fake succeeds) opens the vault; if the window was not active for it, the button does.
        let button = app.buttons["lock.biometric"]
        if button.waitForExistence(timeout: 3), button.exists, button.isHittable { button.click() }
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15), "unlocked by the biometric")

        // In that session a key change asks for the password: a wrong one changes nothing, the right
        // one upgrades the session and shows the new Recovery Key.
        app.typeKey(",", modifierFlags: .command)
        // The reopened Settings window may already show the Security tab; otherwise open it.
        if !any(app, "settings.biometric.vaultOnly").waitForExistence(timeout: 3) {
            let reopenedTab = app.toolbars.buttons["Security"].firstMatch
            XCTAssertTrue(reopenedTab.waitForExistence(timeout: 10), "the Settings toolbar is there")
            reopenedTab.click()
        }
        XCTAssertTrue(any(app, "settings.biometric.vaultOnly").waitForExistence(timeout: 10), "says the session is biometric")
        any(app, "settings.replaceRecoveryKey").click()
        let promptPassword = app.secureTextFields["prompt.password"]
        XCTAssertTrue(promptPassword.waitForExistence(timeout: 5))
        promptPassword.click()
        promptPassword.typeText("not the password")
        app.buttons["prompt.confirm"].click()
        XCTAssertTrue(any(app, "settings.error").waitForExistence(timeout: 15), "a wrong password is refused")
        XCTAssertFalse(app.staticTexts["kit.recoveryKey"].exists)

        any(app, "settings.replaceRecoveryKey").click()
        XCTAssertTrue(promptPassword.waitForExistence(timeout: 5))
        promptPassword.click()
        promptPassword.typeText(password)
        app.buttons["prompt.confirm"].click()
        let kit = app.staticTexts["kit.recoveryKey"]
        XCTAssertTrue(kit.waitForExistence(timeout: 30), "the new Recovery Key is shown")
        XCTAssertTrue(((kit.value as? String) ?? "").hasPrefix("UKR1-"))
    }
}
#endif
