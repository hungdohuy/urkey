#if os(macOS)
import XCTest

/// UI test of the item icon (ADR 0026, screens.md §3.9): create a login whose website is a tiny local
/// server, press "Fetch icon", see the preview, save, see the icon in the detail header. The server
/// also proves nothing was requested before the button was pressed. Same setup as `VaultUITests`.
final class IconUITests: XCTestCase {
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

    func testFetchAnIconForALoginSeeItInThePreviewAndTheDetail() throws {
        guard let api = ProcessInfo.processInfo.environment["URKEY_UITEST_API"] else {
            throw XCTSkip("set URKEY_UITEST_API (scripts/apple.sh uitest starts a local Worker)")
        }
        let server = try LocalIconServer()
        try server.start()
        defer { server.stop() }

        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", api]
        app.launch()

        // Account and empty vault.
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

        // New login with a website; nothing is fetched yet.
        app.descendants(matching: .any)["toolbar.new"].firstMatch.click()
        app.menuItems["Login"].firstMatch.click()
        type("Local site", into: app.textFields["editor.title"])
        let fetch = app.buttons["editor.icon.fetch"]
        XCTAssertTrue(fetch.waitForExistence(timeout: 5))
        XCTAssertFalse(fetch.isEnabled, "no website, nothing to fetch")
        type(server.pageURL, into: app.textFields["editor.url"])
        XCTAssertTrue(fetch.isEnabled)
        XCTAssertFalse(any(app, "editor.icon.preview").exists, "no icon before it is asked for")
        XCTAssertTrue(server.requested.isEmpty, "typing a website contacts nothing")

        // Fetch: the preview shows the icon.
        fetch.click()
        XCTAssertTrue(any(app, "editor.icon.preview").waitForExistence(timeout: 15), "the fetched icon is shown")
        XCTAssertTrue(app.buttons["editor.icon.remove"].exists)
        XCTAssertEqual(server.requested.first, "/page")
        XCTAssertTrue(server.requested.contains("/icon.png"))
        XCTAssertTrue(server.requestMethods.allSatisfy { $0 == "GET" })

        // Save: the detail header shows the icon.
        app.buttons["editor.save"].click()
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "detail.icon").waitForExistence(timeout: 5), "the saved item shows its icon")

        // Edit, remove: the icon is gone from the detail.
        app.buttons["detail.edit"].click()
        let remove = app.buttons["editor.icon.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "the editor keeps the icon")
        remove.click()
        XCTAssertFalse(any(app, "editor.icon.preview").exists)
        app.buttons["editor.save"].click()
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertFalse(any(app, "detail.icon").exists)
    }
}
#endif
