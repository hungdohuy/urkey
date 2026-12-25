#if os(macOS)
import XCTest

/// UI test of the no-sign-up flow (ADR 0027 §4) on the Mac: against a server in `setup_code` mode the
/// welcome screen has no "Create an account", a wrong setup code is refused, and the code issued by
/// `urkey-admin` creates the account. It needs a server in that mode and a fresh code for
/// `ui-setup@example.test` (test data only), passed as `URKEY_UITEST_SETUP_API` and
/// `URKEY_UITEST_SETUP_CODE`; without them the test skips (the default `uitest` Worker is open).
final class SetupCodeUITests: XCTestCase {
    private let password = "test-only ui password"

    override func setUpWithError() throws {
        continueAfterFailure = false
        ignoreInputSourceIndicator()
    }

    func testNoSignUpAndASetupCodeCreatesTheAccount() throws {
        let env = ProcessInfo.processInfo.environment
        guard let api = env["URKEY_UITEST_SETUP_API"], let code = env["URKEY_UITEST_SETUP_CODE"] else {
            throw XCTSkip("set URKEY_UITEST_SETUP_API and URKEY_UITEST_SETUP_CODE (a server in setup_code mode)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", api]
        app.launch()

        // Welcome: sign in and the setup-code path; no sign-up.
        let setup = app.buttons["welcome.setupCode"]
        XCTAssertTrue(setup.waitForExistence(timeout: 10), "the setup-code button did not appear")
        XCTAssertTrue(app.buttons["welcome.signIn"].exists)
        XCTAssertFalse(app.buttons["welcome.create"].exists, "a server without sign-up must not offer it")
        setup.click()

        // A wrong code is refused with the setup-code message; nothing is created.
        fill(app, code: "ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-Z", email: "ui-setup@example.test")
        app.buttons["create.submit"].click()
        let error = app.descendants(matching: .any)["form.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 20), "the refusal was not shown")
        XCTAssertFalse(app.staticTexts["kit.recoveryKey"].exists)

        // The issued code creates the account: Emergency Kit, then the vault.
        fill(app, code: code, email: nil)
        app.buttons["create.submit"].click()
        let recovery = app.staticTexts["kit.recoveryKey"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 30), "the Emergency Kit did not appear")
        let recoveryText = try XCTUnwrap(recovery.value as? String)
        let confirmation = app.textFields["kit.confirmation"]
        confirmation.click()
        confirmation.typeText(String(recoveryText.filter { $0 != "-" }.suffix(4)))
        app.buttons["kit.continue"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15))
    }

    /// Types the setup code and both passwords (they are emptied after every attempt), and the email
    /// when given.
    private func fill(_ app: XCUIApplication, code: String, email: String?) {
        if let email {
            let field = app.textFields["create.email"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.click()
            field.typeText(email)
        }
        let codeField = app.secureTextFields["create.setupCode"]
        XCTAssertTrue(codeField.waitForExistence(timeout: 5))
        codeField.click()
        codeField.typeText(code)
        let pw = app.secureTextFields["create.password"]
        pw.click()
        pw.typeText(password)
        let confirm = app.secureTextFields["create.confirm"]
        confirm.click()
        confirm.typeText(password)
    }
}
#endif
