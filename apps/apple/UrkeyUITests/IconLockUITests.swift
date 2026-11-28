#if os(macOS)
import XCTest

/// UI test of the item icon (ADR 0026, screens.md §3.9): create a login whose website is a tiny local
/// server, press "Fetch icon", see the preview, save, see the icon in the detail header. The server
/// also proves nothing was requested before the button was pressed. Same setup as `VaultUITests`.
final class IconLockUITests: XCTestCase {
    private let password = "test-only ui password"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func type(_ text: String, into element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "missing field \(element)")
        element.click()
        element.typeText(text)
    }

    /// Launches the app, creates an account and ends in the empty vault.
    private func reachTheVault() throws -> XCUIApplication {
        guard let api = ProcessInfo.processInfo.environment["URKEY_UITEST_API"] else {
            throw XCTSkip("set URKEY_UITEST_API (scripts/apple.sh uitest starts a local Worker)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", api]
        app.launch()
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
        return app
    }

    /// Whether the editor's icon is set: the tile's menu then offers "Remove icon". Opens and closes the menu.
    private func iconIsSet(_ app: XCUIApplication, wait: TimeInterval = 5) -> Bool {
        any(app, "editor.icon.button").click()
        let remove = any(app, "editor.icon.remove")
        let found = remove.waitForExistence(timeout: wait)
        app.typeKey(.escape, modifierFlags: [])
        return found
    }

    private func newLogin(_ app: XCUIApplication, title: String, url: String? = nil) {
        app.descendants(matching: .any)["toolbar.new"].firstMatch.click()
        app.menuItems["Login"].firstMatch.click()
        type(title, into: app.textFields["editor.title"])
        if let url { type(url, into: app.textFields["editor.url"]) }
    }



    /// Regression (owner report): create a login, fetch its icon from a local site, then lock. The Mac app once
    /// crashed here (a label cycle in the icon menu, stack overflow during an accessibility snapshot). Locking
    /// with the editor open and locking after saving must both leave a working lock screen and unlock again.
    func testFetchTheIconThenLockWithTheEditorOpenAndAfterSaving() throws {
        let server = try LocalIconServer()
        try server.start()
        defer { server.stop() }
        let app = try reachTheVault()

        newLogin(app, title: "Local site", url: server.pageURL)
        XCTAssertTrue(server.waitForRequest("/icon.png", timeout: 20))
        XCTAssertTrue(iconIsSet(app, wait: 10), "the fetched icon is on the tile")

        // 1. Lock with the editor open.
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["lock.title"].waitForExistence(timeout: 10), "the app is still running and shows the lock screen")
        _ = app.debugDescription   // a full accessibility snapshot, which is what crashed
        unlock(app)

        // 2. A new login with its fetched icon, saved, then lock with the detail (and its icon) on screen.
        newLogin(app, title: "Local site 2", url: server.pageURL)
        XCTAssertTrue(server.waitForRequest("/icon.png", timeout: 20))
        XCTAssertTrue(iconIsSet(app, wait: 10), "the fetched icon is on the tile")
        app.buttons["editor.save"].click()
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "detail.icon").waitForExistence(timeout: 5), "the saved item shows its icon")
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["lock.title"].waitForExistence(timeout: 10))
        _ = app.debugDescription
        unlock(app)
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 10))
    }

    private func unlock(_ app: XCUIApplication) {
        let field = app.secureTextFields["lock.password"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.click()
        field.typeText(password)
        app.buttons["lock.unlock"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 20), "unlocked")
    }
}
#endif
