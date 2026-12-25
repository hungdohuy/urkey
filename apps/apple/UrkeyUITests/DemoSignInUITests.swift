#if os(macOS)
import XCTest

/// Signs the real (not test-mode) Mac app in with the fake demo account, then leaves the stored session
/// behind, so `scripts/apple.sh demo-signin` followed by opening the app shows the demo vault.
/// Skipped unless the demo details are in the environment (the script reads target/test-account.txt).
/// Fake, local test data only.
final class DemoSignInUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        ignoreInputSourceIndicator()
    }

    func testSignInWithTheDemoAccount() throws {
        let env = ProcessInfo.processInfo.environment
        guard let email = env["URKEY_DEMO_EMAIL"], let secret = env["URKEY_DEMO_SECRET"],
              let password = env["URKEY_DEMO_PASSWORD"] else { throw XCTSkip("run scripts/apple.sh demo-signin") }
        let app = XCUIApplication()
        app.launch()
        let signIn = app.buttons["welcome.signIn"]
        guard signIn.waitForExistence(timeout: 10) else { throw XCTSkip("the app already has an account or is not at the welcome screen") }
        signIn.click()
        func type(_ text: String, into field: XCUIElement) {
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.click(); field.typeText(text)
        }
        type(email, into: app.textFields["signin.email"])
        type(secret, into: app.secureTextFields["signin.secretKey"])
        type(password, into: app.secureTextFields["signin.password"])
        app.buttons["signin.submit"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 60), "the demo vault did not open")
        Thread.sleep(forTimeInterval: 3)   // let the first sync finish before the app is closed
    }
}
#endif
