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

    func testFetchAnIconFromTheMenuSeeItInThePreviewAndTheDetailThenRemoveIt() throws {
        let server = try LocalIconServer()
        try server.start()
        defer { server.stop() }
        let app = try reachTheVault()

        // The tile is the control; without a website "Fetch from website" is disabled.
        newLogin(app, title: "Local site")
        let button = any(app, "editor.icon.button")
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertTrue(button.label == "Change icon" || button.title == "Change icon", "the tile button is labelled Change icon")
        button.click()
        let fetch = any(app, "editor.icon.fetch")
        XCTAssertTrue(fetch.waitForExistence(timeout: 5))
        XCTAssertFalse(fetch.isEnabled, "no website, nothing to fetch")
        XCTAssertFalse(any(app, "editor.icon.remove").exists, "nothing to remove yet")
        app.typeKey(.escape, modifierFlags: [])

        type(server.pageURL, into: app.textFields["editor.url"])
        XCTAssertFalse(iconIsSet(app, wait: 1), "no icon before it is asked for")
        XCTAssertTrue(server.requested.isEmpty, "typing a website contacts nothing")

        // Fetch from the menu: the tile shows the icon.
        button.click()
        XCTAssertTrue(fetch.waitForExistence(timeout: 5))
        fetch.click()
        XCTAssertTrue(server.waitForRequest("/icon.png", timeout: 15))
        XCTAssertTrue(iconIsSet(app, wait: 10), "the fetched icon is on the tile")
        XCTAssertEqual(server.requested.first, "/page")
        XCTAssertTrue(server.requested.contains("/icon.png"))
        XCTAssertTrue(server.requestMethods.allSatisfy { $0 == "GET" })

        // Save: the detail header shows the icon (it was set, so no automatic fetch follows).
        let before = server.requested.count
        app.buttons["editor.save"].click()
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "detail.icon").waitForExistence(timeout: 5), "the saved item shows its icon")
        XCTAssertEqual(server.requested.count, before, "an icon that is set is not fetched again")

        // Edit, "Refresh from website" is offered, then remove: the icon is gone from the detail.
        app.buttons["detail.edit"].click()
        let editButton = any(app, "editor.icon.button")
        XCTAssertTrue(editButton.waitForExistence(timeout: 10), "the editor keeps the icon")
        editButton.click()
        XCTAssertTrue(app.menuItems["Refresh from website"].waitForExistence(timeout: 5))
        any(app, "editor.icon.remove").click()
        XCTAssertFalse(iconIsSet(app, wait: 1), "the icon was removed")
        app.buttons["editor.save"].click()
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertFalse(any(app, "detail.icon").exists)
    }

    func testANewLoginGetsItsIconAutomaticallyAfterSaving() throws {
        let server = try LocalIconServer()
        try server.start()
        defer { server.stop() }
        let app = try reachTheVault()
        newLogin(app, title: "Auto site", url: server.pageURL)
        // Save without touching the icon: the save does not wait for the site, the icon arrives after it.
        app.buttons["editor.save"].click()
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "detail.icon").waitForExistence(timeout: 20), "the icon was fetched once, automatically")
        XCTAssertEqual(server.requested.filter { $0 == "/page" }.count, 1, "exactly one attempt")
    }

    func testTheCollectionSheetAppliesABuiltInIcon() throws {
        let app = try reachTheVault()
        newLogin(app, title: "Bank")
        any(app, "editor.icon.button").click()
        let collection = any(app, "editor.icon.collection")
        XCTAssertTrue(collection.waitForExistence(timeout: 5))
        collection.click()
        let pick = any(app, "editor.icon.builtin.building.columns")
        XCTAssertTrue(pick.waitForExistence(timeout: 5), "the collection sheet opens")
        pick.click()
        XCTAssertTrue(iconIsSet(app), "the picked icon is on the tile")
        XCTAssertFalse(any(app, "editor.icon.collection.sheet").exists, "the sheet closed")
        app.buttons["editor.save"].click()
        XCTAssertTrue(any(app, "detail.icon").waitForExistence(timeout: 10), "the saved item shows the built-in icon")
    }
}
#endif
