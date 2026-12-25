#if os(macOS)
import XCTest

/// UI test (design §6.4): create an account, confirm the Emergency Kit, lock with ⌘L, unlock.
/// Launched in DEBUG test mode (in-memory secrets and files, fast key derivation) against a local
/// Worker; `scripts/apple.sh uitest` starts one and passes its address. Without it, the test skips.
final class CreateLockUnlockUITests: XCTestCase {
    private let password = "test-only ui password"

    override func setUpWithError() throws {
        continueAfterFailure = false
        ignoreInputSourceIndicator()
    }

    func testCreateAccountThenLockAndUnlock() throws {
        guard let api = ProcessInfo.processInfo.environment["URKEY_UITEST_API"] else {
            throw XCTSkip("set URKEY_UITEST_API (scripts/apple.sh uitest starts a local Worker)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", api]
        app.launch()

        // Welcome → create.
        let create = app.buttons["welcome.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10), "the welcome screen did not appear")
        create.click()

        let email = app.textFields["create.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.click()
        email.typeText("ui-\(UUID().uuidString.lowercased())@example.test")
        let pw = app.secureTextFields["create.password"]
        pw.click()
        pw.typeText(password)
        let confirm = app.secureTextFields["create.confirm"]
        confirm.click()
        confirm.typeText(password)
        app.buttons["create.submit"].click()

        // Emergency Kit: read the Recovery Key and type its last four characters.
        let recovery = app.staticTexts["kit.recoveryKey"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 30), "the Emergency Kit did not appear")
        let recoveryText = try XCTUnwrap(recovery.value as? String)
        XCTAssertTrue(recoveryText.hasPrefix("UKR1-"))
        let confirmation = app.textFields["kit.confirmation"]
        confirmation.click()
        confirmation.typeText(String(recoveryText.filter { $0 != "-" }.suffix(4)))
        app.buttons["kit.continue"].click()

        // Unlocked.
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 10))

        // ⌘L locks: nothing of the vault is on screen.
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["lock.title"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["vault.title"].exists)

        // A wrong password is refused with one message; the right one unlocks.
        let lockPassword = app.secureTextFields["lock.password"]
        lockPassword.click()
        lockPassword.typeText("not the password")
        app.buttons["lock.unlock"].click()
        XCTAssertTrue(app.staticTexts["lock.error"].waitForExistence(timeout: 15))

        lockPassword.click()
        lockPassword.typeText(password)
        app.buttons["lock.unlock"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15))
    }
}
#endif
