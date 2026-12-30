#if os(iOS)
import XCTest

/// Screenshots of the iOS app on a simulator, light and dark, for design review
/// (`scripts/apple.sh shots ios`). The only kind of screenshot the project allows besides the macOS
/// offscreen render: the simulator's own screen, test data only (CLAUDE.md, UI verification).
///
/// Skipped unless URKEY_SHOTS_DIR is set (TEST_RUNNER_URKEY_SHOTS_DIR through xcodebuild), so a normal
/// The simulator's appearance is set by the script (`simctl ui appearance`) before each of the two tests
/// runs (XCUIDevice.appearance did not switch the app), which it selects with -only-testing. A normal
/// `uitest --ios` neither runs nor slows down for it. Images are written there directly and also
/// attached with an explicit keepAlways lifetime (the scheme's systemAttachmentLifetime keepNever only
/// concerns the automatic ones) so they can be exported from the .xcresult as a fallback.
final class ScreenshotUITests: XCTestCase {
    private let password = "test-only ui password"
    private var directory: URL?
    private var counter = 0
    private var suffix = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let path = ProcessInfo.processInfo.environment["URKEY_SHOTS_DIR"], !path.isEmpty else {
            throw XCTSkip("set URKEY_SHOTS_DIR (scripts/apple.sh shots ios)")
        }
        guard ProcessInfo.processInfo.environment["URKEY_UITEST_API"] != nil else {
            throw XCTSkip("set URKEY_UITEST_API (scripts/apple.sh shots ios starts a local Worker)")
        }
        directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory!, withIntermediateDirectories: true)
    }

    func testLight() throws { try run("light") }
    func testDark() throws { try run("dark") }

    // MARK: helpers

    private func shot(_ name: String, settle: TimeInterval = 0.8) {
        // Let animations (sheet, push) settle.
        Thread.sleep(forTimeInterval: settle)
        counter += 1
        let file = String(format: "%02d-%@-%@", counter, name, suffix)
        let screenshot = XCUIScreen.main.screenshot()
        if let directory { try? screenshot.pngRepresentation.write(to: directory.appendingPathComponent("\(file).png")) }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = file
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "missing \(element)", file: file, line: line)
        element.tap()
    }

    private func type(_ text: String, into element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        // A lazily built form (the Emergency Kit, now with a picture on top) may not have made the field yet.
        var swipes = 0
        while !element.exists && swipes < 4 { XCUIApplication().swipeUp(); swipes += 1 }
        XCTAssertTrue(element.waitForExistence(timeout: 5), "missing field \(element)", file: file, line: line)
        element.tap()
        element.typeText(text)
    }

    private func dismissKeyboard(_ app: XCUIApplication) {
        waitForKeyboardToSettle(app)
        // With a hardware keyboard connected to the simulator the software keyboard exists but stays off screen.
        guard app.keyboards.count > 0, app.keyboards.firstMatch.frame.minY < app.frame.maxY else { return }
        // On a new simulator iOS puts its "Speed up your typing" tip over the keys once; Return is under it.
        let tip = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Speed up your typing'")).firstMatch
        if tip.exists {
            // Not the app's own Continue (kit.continue).
            app.buttons.matching(NSPredicate(format: "label == 'Continue' AND identifier == ''")).firstMatch.tap()
            _ = tip.waitForNonExistence(timeout: 5)
        }
        for name in ["Return", "return", "Done", "done", "Go", "go"] where app.keyboards.buttons[name].exists {
            app.keyboards.buttons[name].tap()
            break
        }
        if app.keyboards.count > 0 { app.swipeDown() }
        waitForKeyboardToSettle(app)
    }

    /// The keyboard slides in after the first tap on a field, and typing does not wait for it. Until it stops, the
    /// controls of the screen move and a tap on one can miss.
    private func waitForKeyboardToSettle(_ app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        var last: CGRect?
        for _ in 0..<10 {
            let now = keyboard.exists ? keyboard.frame : .zero
            if now == last { return }
            last = now
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    private func openTab(_ app: XCUIApplication, _ label: String) {
        let inBar = app.tabBars.buttons[label]
        _ = inBar.waitForExistence(timeout: 10)
        tap(inBar.exists ? inBar : app.buttons[label].firstMatch)
    }

    private func goBack(_ app: XCUIApplication) {
        let backs = app.buttons.matching(identifier: "BackButton")
        XCTAssertTrue(backs.firstMatch.waitForExistence(timeout: 10), "no back button")
        backs.allElementsBoundByIndex.last(where: { $0.isHittable })?.tap()
    }

    private func newItem(_ app: XCUIApplication, kind: String) {
        tap(any(app, "toolbar.new"))
        tap(app.buttons[kind].firstMatch)
    }

    /// `full`: also a website, a one-time password (made-up secret) and tags.
    private func addLogin(_ app: XCUIApplication, title: String, username: String, shots: Bool, full: Bool = false) {
        newItem(app, kind: "Login")
        type(title, into: app.textFields["editor.title"])
        type(username, into: app.textFields["editor.username"])
        if shots { dismissKeyboard(app); shot("editor-login") }
        tap(app.buttons["editor.generate"])
        XCTAssertTrue(any(app, "generator.value").waitForExistence(timeout: 5))
        if shots { shot("generator") }
        tap(app.buttons["generator.use"])
        if full {
            type("https://code.example.test/login", into: app.textFields["editor.url"])
            dismissKeyboard(app)
            reach(app.buttons["editor.totp.add"], app)
            let field = any(app, "editor.totp.field")
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            shot("editor-totp-add")
            field.tap()
            field.typeText("otpauth://totp/Example:demo@example.test?secret=JBSWY3DPEHPK3PXP&issuer=Example")
            tap(app.buttons["editor.totp.submit"])
            for tag in ["work", "shared with Bob", "travel"] {
                reach(app.buttons["editor.tags.add"], app)
                type(tag + "\n", into: app.textFields["editor.tags.field"])
            }
            shot("editor-login-full")
        }
        tap(app.buttons["editor.save"])
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
    }

    /// Scrolls until the button can be tapped above the tab bar, then taps it.
    private func reach(_ button: XCUIElement, _ app: XCUIApplication) {
        for _ in 0..<4 where !(button.exists && button.isHittable && button.frame.maxY < app.frame.height - 110) { app.swipeUp() }
        tap(button)
    }

    // MARK: flow

    private func run(_ name: String) throws {
        suffix = name
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", ProcessInfo.processInfo.environment["URKEY_UITEST_API"] ?? "",
                               "-UrkeyFakeBiometric", "YES"]
        app.launch()

        shot("welcome")
        tap(app.buttons["welcome.create"])
        shot("create")
        type("alice-\(UUID().uuidString.prefix(8).lowercased())@example.test", into: app.textFields["create.email"])
        type(password, into: app.secureTextFields["create.password"])
        type(password, into: app.secureTextFields["create.confirm"])
        dismissKeyboard(app)
        shot("create-filled")
        tap(app.buttons["create.submit"])
        let recovery = app.staticTexts["kit.recoveryKey"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 30), "the Emergency Kit did not appear")
        shot("kit")
        let kit = try XCTUnwrap(recovery.value as? String)
        // The kit art pushed the confirmation field below the fold; the form is lazy, so scroll to it.
        for _ in 0..<4 where !app.textFields["kit.confirmation"].exists { app.swipeUp() }
        type(String(kit.filter { $0 != "-" }.suffix(4)), into: app.textFields["kit.confirmation"])
        dismissKeyboard(app)
        tap(app.buttons["kit.continue"])
        XCTAssertTrue(app.buttons["toolbar.lock"].waitForExistence(timeout: 15), "the vault did not open")
        XCTAssertTrue(any(app, "list.empty").waitForExistence(timeout: 5))
        shot("vault-empty")

        // Settings, every page.
        openTab(app, "Settings")
        XCTAssertTrue(any(app, "settings.general").waitForExistence(timeout: 5))
        shot("settings-tab")
        for (id, page) in [("settings.general", "settings-general"), ("settings.security", "settings-security"),
                           ("settings.autofill", "settings-autofill"), ("settings.devices", "settings-devices"),
                           ("settings.activity", "settings-activity"), ("settings.about", "settings-about")] {
            tap(any(app, id))
            shot(page)
            goBack(app)
        }
        openTab(app, "Vault")

        // Items: two logins and a note.
        addLogin(app, title: "Bank of Example", username: "alice", shots: true)
        shot("detail-login")
        tap(app.buttons["detail.reveal.password"])
        XCTAssertTrue(any(app, "detail.password.value").waitForExistence(timeout: 5))
        shot("detail-login-revealed")
        tap(app.buttons["detail.copy.password"])
        XCTAssertTrue(any(app, "copied").waitForExistence(timeout: 5))
        shot("detail-login-copied", settle: 0.2)
        goBack(app)
        addLogin(app, title: "GitHub", username: "alice@example.test", shots: false, full: true)
        shot("detail-login-full")
        tap(app.buttons["detail.copy.totp"])
        XCTAssertTrue(any(app, "copied").waitForExistence(timeout: 5))
        shot("detail-totp-copied", settle: 0.2)
        goBack(app)
        newItem(app, kind: "Secure Note")
        type("Wi-Fi at home", into: app.textFields["editor.title"])
        let notes = any(app, "editor.notes")
        if notes.waitForExistence(timeout: 3) { notes.tap(); notes.typeText("Router admin: 192.168.1.1") }
        dismissKeyboard(app)
        shot("editor-note")
        tap(app.buttons["editor.save"])
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        shot("detail-note")
        tap(any(app, "detail.more"))
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(app.alerts.buttons["Delete item"].firstMatch.waitForExistence(timeout: 5), "deleting asks first")
        shot("dialog-delete")
        tap(app.alerts.buttons["Cancel"].firstMatch)
        goBack(app)
        XCTAssertTrue(any(app, "item.GitHub").waitForExistence(timeout: 5))
        shot("vault-list")
        tap(app.buttons["types.login"])
        shot("vault-logins")
        tap(app.buttons["types.login"])
        // The category menu in the title.
        let titleMenu = app.buttons["All items"].firstMatch
        if titleMenu.exists {
            titleMenu.tap(); shot("title-menu")
            // A category with no items shows its picture (the made-up vault has no SSH key); back to all.
            let ssh = app.buttons["SSH Keys"].firstMatch
            if ssh.waitForExistence(timeout: 3) {
                ssh.tap()
                XCTAssertTrue(any(app, "list.emptyType").waitForExistence(timeout: 5))
                shot("vault-ssh-empty")
                app.buttons["SSH Keys"].firstMatch.tap()
                app.buttons["All items"].firstMatch.tap()
            } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap() }
        }
        // Generator tab.
        openTab(app, "Generator")
        XCTAssertTrue(any(app, "generator.value").waitForExistence(timeout: 5))
        shot("generator-tab")
        tap(app.buttons["generator.copy"])
        XCTAssertTrue(any(app, "copied").waitForExistence(timeout: 5))
        shot("generator-copied", settle: 0.2)
        // Search tab with a result.
        openTab(app, "Search")
        shot("search-tab")
        let searchField = app.searchFields.firstMatch
        if searchField.waitForExistence(timeout: 3) {
            searchField.tap(); searchField.typeText("git")
            XCTAssertTrue(any(app, "item.GitHub").waitForExistence(timeout: 5))
            shot("search-results")
            searchField.typeText("zzq")
            XCTAssertTrue(any(app, "list.noResults").waitForExistence(timeout: 5))
            shot("search-no-results")
            searchField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3))
            XCTAssertTrue(any(app, "item.GitHub").waitForExistence(timeout: 5))
            dismissKeyboard(app)
            tap(any(app, "item.GitHub"))
            XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
            shot("search-detail")
        }
        openTab(app, "Vault")
        shot("vault-after-search")
        XCTAssertTrue(app.buttons["toolbar.new"].waitForExistence(timeout: 5))
        tap(any(app, "toolbar.new"))
        shot("new-menu")
        app.buttons["Login"].firstMatch.tap()
        type("Draft", into: app.textFields["editor.title"])
        tap(app.buttons["editor.cancel"])
        XCTAssertTrue(app.alerts.buttons["Discard changes"].firstMatch.waitForExistence(timeout: 5), "unsaved changes are not thrown away")
        shot("dialog-discard")
        tap(app.alerts.buttons["Keep editing"].firstMatch)
        XCTAssertEqual(app.textFields["editor.title"].value as? String, "Draft")
        // Another tab closes the editor, so it asks too and stays here until the answer. The keyboard is still up
        // after "Keep editing" and covers the tab bar, so it goes first or the tap would hit a key.
        dismissKeyboard(app)
        openTab(app, "Generator")
        tap(app.alerts.buttons["Discard changes"].firstMatch)
        XCTAssertTrue(any(app, "generator.value").waitForExistence(timeout: 5))
        openTab(app, "Vault")
        // Lock screen (with the fake Face ID button; wrong password message).
        if app.buttons["toolbar.lock"].waitForExistence(timeout: 5) { app.buttons["toolbar.lock"].tap() }
        XCTAssertTrue(app.staticTexts["lock.title"].waitForExistence(timeout: 10))
        shot("lock")
        type("not the password", into: app.secureTextFields["lock.password"])
        dismissKeyboard(app)
        tap(app.buttons["lock.unlock"])
        XCTAssertTrue(app.staticTexts["lock.error"].waitForExistence(timeout: 15))
        shot("lock-error")
        type(password, into: app.secureTextFields["lock.password"])   // the app emptied the field after the wrong one
        dismissKeyboard(app)   // Return submits the form, so the vault may already be open
        if app.buttons["lock.unlock"].exists { app.buttons["lock.unlock"].tap() }
        XCTAssertTrue(app.buttons["toolbar.new"].waitForExistence(timeout: 15) || any(app, "item.GitHub").waitForExistence(timeout: 15))
        shot("vault-after-unlock")
    }
}
#endif
