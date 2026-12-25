#if os(macOS)
import XCTest

/// ADR 0025: wrong master passwords end in a wait. Debug launch arguments shorten it (2 free attempts,
/// 3 seconds) so the test sees the message, the disabled fields, and the unlock after the wait.
@MainActor
final class ThrottleUITests: XCTestCase {
    private let password = "test-only ui password"

    override func setUpWithError() throws {
        continueAfterFailure = false
        ignoreInputSourceIndicator()
    }

    func testWrongPasswordsStartAWaitThatEndsAndTheRightPasswordUnlocks() throws {
        guard let api = ProcessInfo.processInfo.environment["URKEY_UITEST_API"] else {
            throw XCTSkip("set URKEY_UITEST_API (scripts/apple.sh uitest starts a local Worker)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", api, "-UrkeyThrottleFree", "2", "-UrkeyThrottleDelay", "12"]
        app.launch()

        let create = app.buttons["welcome.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.click()
        let email = app.textFields["create.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.click()
        email.typeText("ui-\(UUID().uuidString.lowercased())@example.test")
        for id in ["create.password", "create.confirm"] {
            let field = app.secureTextFields[id]
            field.click()
            field.typeText(password)
        }
        app.buttons["create.submit"].click()
        let recovery = app.staticTexts["kit.recoveryKey"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 30))
        let text = try XCTUnwrap(recovery.value as? String)
        let confirmation = app.textFields["kit.confirmation"]
        confirmation.click()
        confirmation.typeText(String(text.filter { $0 != "-" }.suffix(4)))
        app.buttons["kit.continue"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 10))

        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["lock.title"].waitForExistence(timeout: 10))

        // Two free wrong passwords; the second one starts the wait.
        let field = app.secureTextFields["lock.password"]
        for _ in 0..<2 {
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            if field.isEnabled { field.click(); field.typeText("not the password") }
            app.buttons["lock.unlock"].click()
            sleep(2)   // the (fast test) key derivation
        }
        // The wait is 12 s: long enough that the checks below, each a slow UI query, see it still running.
        XCTAssertTrue(app.staticTexts["lock.throttle.message"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.secureTextFields["lock.password"].isEnabled)
        XCTAssertFalse(app.buttons["lock.unlock"].isEnabled)

        // The wait ends: the field is usable again and the right password unlocks.
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.staticTexts["lock.throttle.message"])
        waitForExpectations(timeout: 25)
        let again = app.secureTextFields["lock.password"]
        XCTAssertTrue(again.isEnabled)
        again.click()
        again.typeText(password)
        app.buttons["lock.unlock"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15))
    }
}
#endif
