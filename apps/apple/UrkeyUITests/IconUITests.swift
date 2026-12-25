#if os(macOS)
import XCTest

/// UI test of the item icon on the Mac (ADR 0026): create a login whose website is a tiny local server,
/// wait for the automatic fetch, save, see the icon in the item view, edit the item. The server also
/// proves nothing is requested before a website is entered. Same setup as `VaultUITests`.
final class IconUITests: XCTestCase {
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

    private func newLogin(_ app: XCUIApplication, title: String, url: String? = nil) {
        app.descendants(matching: .any)["toolbar.new"].firstMatch.click()
        app.menuItems["Login"].firstMatch.click()
        type(title, into: app.textFields["editor.title"])
        if let url { type(url, into: app.textFields["editor.url"]) }
    }

    /// The icon is fetched by itself about 3 s after the website stops changing; Save keeps it. Then the
    /// regression for the 2026-11-29 crash: the item view of a login with a website, read through
    /// accessibility (as VoiceOver and this test do), overflowed the stack; opening Edit must work too.
    func testTheIconIsFetchedByItselfAndTheItemOpensForEditing() throws {
        let server = try LocalIconServer()
        try server.start()
        defer { server.stop() }
        let app = try reachTheVault()

        newLogin(app, title: "Local site")
        XCTAssertTrue(server.requested.isEmpty, "nothing is requested before a website is entered")
        type(server.pageURL, into: app.textFields["editor.url"])
        XCTAssertTrue(server.waitForRequest("/icon.png", timeout: 20), "the icon was fetched by itself")
        XCTAssertEqual(server.requested.first, "/page")
        XCTAssertTrue(server.requestMethods.allSatisfy { $0 == "GET" })
        XCTAssertFalse(any(app, "editor.icon.button").exists, "no icon control on the Mac in the alpha")

        app.buttons["editor.save"].click()
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "detail.icon").waitForExistence(timeout: 10), "Save keeps the fetched icon")
        let url = any(app, "detail.url")
        XCTAssertTrue(url.exists)
        XCTAssertEqual((url.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url.label, server.pageURL, "the website is readable")

        app.buttons["detail.edit"].click()
        let title = app.textFields["editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the editor opens")
        title.click()
        title.typeText(" 2")
        app.buttons["editor.save"].click()
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "detail.icon").waitForExistence(timeout: 10), "an edit keeps the icon")
        XCTAssertEqual(server.requested.filter { $0 == "/page" }.count, 1, "the site was asked exactly once")
    }
}
#endif
