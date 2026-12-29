#if os(macOS)
import XCTest

/// UI test of the menu bar extra (docs/ux/menu-bar-quick-access.md §8): the status item opens a popover
/// that shows the search while unlocked, and Lock Now locks the app and turns the popover into the
/// locked prompt. Same setup as the other tests: a DEBUG test-mode app against a local Worker. If the
/// status item cannot be reached through the accessibility API on this machine the test is skipped with
/// the reason, instead of being flaky.
final class MenuBarUITests: XCTestCase {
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

    func testTheStatusItemOpensTheSearchAndLockNowLocks() throws {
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
        let kit = try XCTUnwrap(recovery.value as? String)
        type(String(kit.filter { $0 != "-" }.suffix(4)), into: app.textFields["kit.confirmation"])
        app.buttons["kit.continue"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15))

        // The status item: SwiftUI's MenuBarExtra appears as a status item or a menu bar item of the app.
        var item = app.statusItems.firstMatch
        if !item.waitForExistence(timeout: 5) { item = app.menuBars.statusItems.firstMatch }
        guard item.waitForExistence(timeout: 5) else {
            throw XCTSkip("the accessibility API does not expose the menu bar extra of this app on this machine")
        }
        item.click()
        let search = any(app, "menubar.search")
        guard search.waitForExistence(timeout: 5) else {
            throw XCTSkip("the menu bar extra's popover is not reachable through the accessibility API here")
        }
        XCTAssertTrue(any(app, "menubar.empty").exists, "a new vault has no logins")

        // The generator takes the place of the search; the arrow goes back.
        any(app, "menubar.generator").click()
        XCTAssertTrue(any(app, "generator.value").waitForExistence(timeout: 5), "a password at once")
        any(app, "generator.copy").click()
        XCTAssertTrue(any(app, "menubar.feedback").waitForExistence(timeout: 5), "copying says so")
        any(app, "menubar.generator.back").click()
        XCTAssertTrue(search.waitForExistence(timeout: 5))

        any(app, "menubar.lock").click()
        XCTAssertTrue(app.secureTextFields["lock.password"].waitForExistence(timeout: 10), "the main window shows the lock screen")
    }
}
#endif
