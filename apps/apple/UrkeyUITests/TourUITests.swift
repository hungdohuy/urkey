#if os(macOS)
import XCTest

/// A walk through every macOS screen, slowly, so the owner can watch it run
/// (`URKEY_UITEST_ONLY=UrkeyUITests/TourUITests scripts/apple.sh uitest --debug`). It asserts only that
/// each screen appears; the look is for the eyes. Pause per screen: `URKEY_TOUR_PAUSE` seconds
/// (default 2; 0 for a quick check). No screenshots or recordings are taken.
final class TourUITests: XCTestCase {
    private let password = "test-only ui password"
    private var pause: TimeInterval {
        ProcessInfo.processInfo.environment["URKEY_TOUR_PAUSE"].flatMap(TimeInterval.init) ?? 2
    }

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

    /// Stay on the screen long enough to look at it.
    private func look(_ name: String) {
        XCTContext.runActivity(named: name) { _ in }
        Thread.sleep(forTimeInterval: pause)
    }

    func testTourEveryScreen() throws {
        guard let api = ProcessInfo.processInfo.environment["URKEY_UITEST_API"] else {
            throw XCTSkip("set URKEY_UITEST_API (scripts/apple.sh uitest starts a local Worker)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", api]
        app.launch()

        // Onboarding: welcome, then each form and back.
        XCTAssertTrue(app.buttons["welcome.create"].waitForExistence(timeout: 10))
        look("1 welcome")
        app.buttons["welcome.signIn"].click()
        XCTAssertTrue(app.textFields["signin.email"].waitForExistence(timeout: 5))
        look("2 sign in on this Mac")
        any(app, "form.back").click()
        any(app, "welcome.recover").click()
        XCTAssertTrue(app.textFields["recover.email"].waitForExistence(timeout: 5))
        look("3 recovery (lost master password)")
        any(app, "form.back").click()
        app.buttons["welcome.create"].click()
        look("4 create account")
        type("ui-\(UUID().uuidString.lowercased())@example.test", into: app.textFields["create.email"])
        type(password, into: app.secureTextFields["create.password"])
        type(password, into: app.secureTextFields["create.confirm"])
        app.buttons["create.submit"].click()

        // Emergency Kit.
        let recovery = app.staticTexts["kit.recoveryKey"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 30))
        look("5 Emergency Kit")
        let value = try XCTUnwrap(recovery.value as? String)
        type(String(value.filter { $0 != "-" }.suffix(4)), into: app.textFields["kit.confirmation"])
        app.buttons["kit.continue"].click()

        // The vault: empty, then each editor, the generator, a saved item, no results.
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15))
        XCTAssertTrue(any(app, "list.empty").waitForExistence(timeout: 5))
        look("6 empty vault")
        for (menu, label) in [("new.login", "7 new login"), ("new.note", "8 new secure note"), ("new.ssh", "9 new SSH key")] {
            any(app, "toolbar.new").click()
            any(app, menu).click()
            XCTAssertTrue(app.textFields["editor.title"].waitForExistence(timeout: 5), label)
            look(label)
            if menu == "new.login" {
                app.buttons["editor.generate"].click()
                XCTAssertTrue(any(app, "generator.value").waitForExistence(timeout: 5))
                look("7b password generator")
                app.buttons["generator.use"].click()
                type("Tour login", into: app.textFields["editor.title"])
                type("alice", into: app.textFields["editor.username"])
                app.buttons["editor.save"].click()
                XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
                look("7c saved login (detail)")
                continue
            }
            app.buttons["editor.cancel"].click()
        }
        let search = app.searchFields.firstMatch
        search.click()
        search.typeText("zzzz")
        XCTAssertTrue(any(app, "list.noResults").waitForExistence(timeout: 5))
        look("10 no search results")
        search.typeKey("a", modifierFlags: .command)
        search.typeKey(.delete, modifierFlags: [])

        // Settings, one tab at a time.
        app.typeKey(",", modifierFlags: .command)
        for tab in ["General", "Security", "SSH", "Devices", "Activity", "About"] {
            let button = app.toolbars.buttons[tab].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), "settings tab \(tab)")
            button.click()
            look("settings: \(tab)")
        }
        app.typeKey("w", modifierFlags: .command)

        // Lock screen.
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 5))
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["lock.title"].waitForExistence(timeout: 10))
        look("lock screen")
    }
}
#endif
