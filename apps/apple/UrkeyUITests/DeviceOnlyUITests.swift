#if os(macOS)
import XCTest

/// UI test of a vault on this Mac only (ADR 0027 §7): set up with a master password, no server
/// anywhere, add an item, lock, unlock, recover with the Recovery Key keeping the item, and delete the
/// only copy by typing the word. The API address points at a closed port on purpose: any step that
/// needed a server would fail.
final class DeviceOnlyUITests: XCTestCase {
    private let password = "test-only ui password"
    private let newPassword = "another test ui password"

    override func setUpWithError() throws {
        continueAfterFailure = false
        ignoreInputSourceIndicator()
    }

    func testSetUpRecoverAndDeleteAVaultOnThisMacOnly() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", "http://localhost:9"]
        app.launch()

        // Welcome → on this Mac only → Emergency Kit.
        let choice = app.buttons["welcome.deviceOnly"]
        XCTAssertTrue(choice.waitForExistence(timeout: 10), "the device-only choice did not appear")
        choice.click()
        type(password, into: app.secureTextFields["deviceOnly.password"])
        type(password, into: app.secureTextFields["deviceOnly.confirm"])
        app.buttons["deviceOnly.submit"].click()
        let recoveryKey = try confirmKit(app)

        // Unlocked, with the state in words; add an item.
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.descendants(matching: .any)["backup.reminder"].exists, "nothing to back up yet")
        app.typeKey("n", modifierFlags: .command)
        type("Example", into: app.textFields["editor.title"])
        app.buttons["editor.save"].click()
        XCTAssertTrue(app.staticTexts["Example"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["backup.save"].waitForExistence(timeout: 10), "the backup reminder did not appear")
        // The reminder once pushed the whole vault up out of the window.
        XCTAssertTrue(app.windows.firstMatch.frame.contains(app.descendants(matching: .any)["backup.reminder"].firstMatch.frame))
        app.descendants(matching: .any)["backup.later"].firstMatch.click()
        XCTAssertTrue(app.buttons["backup.save"].waitForNonExistence(timeout: 5))

        // Lock and unlock.
        app.typeKey("l", modifierFlags: .command)
        let lockPassword = app.secureTextFields["lock.password"]
        XCTAssertTrue(lockPassword.waitForExistence(timeout: 10))
        type(password, into: lockPassword)
        app.buttons["lock.unlock"].click()
        XCTAssertTrue(app.staticTexts["Example"].firstMatch.waitForExistence(timeout: 15))

        // Forgot the password: the Recovery Key opens the vault here, and the item is still there.
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(lockPassword.waitForExistence(timeout: 10))
        app.descendants(matching: .any)["lock.forgot"].firstMatch.click()
        type(recoveryKey, into: app.secureTextFields["device.recovery.key"])
        app.buttons["device.recovery.continue"].click()
        type(newPassword, into: app.secureTextFields["device.recovery.newPassword"])
        type(newPassword, into: app.secureTextFields["device.recovery.confirm"])
        app.buttons["device.recovery.continue"].click()
        XCTAssertNotEqual(try confirmKit(app), recoveryKey)
        XCTAssertTrue(app.staticTexts["Example"].firstMatch.waitForExistence(timeout: 15), "recovery lost the item")

        // The new password is the one that counts.
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(lockPassword.waitForExistence(timeout: 10))
        type(password, into: lockPassword)
        app.buttons["lock.unlock"].click()
        XCTAssertTrue(app.descendants(matching: .any)["lock.error"].waitForExistence(timeout: 15))
        type(newPassword, into: lockPassword)
        app.buttons["lock.unlock"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15))

        // Settings: no devices, no vault key change. Deleting needs the typed word.
        app.typeKey(",", modifierFlags: .command)
        let security = app.buttons["Security"].firstMatch
        XCTAssertTrue(security.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Devices"].exists)
        security.click()
        let delete = app.buttons["settings.deleteVault"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["settings.changeVaultKey"].exists)
        delete.click()
        let confirm = app.buttons["delete.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertFalse(confirm.isEnabled)
        type("delete", into: app.textFields["delete.word"])
        XCTAssertTrue(confirm.isEnabled)
        confirm.click()
        XCTAssertTrue(app.buttons["welcome.deviceOnly"].waitForExistence(timeout: 15))
    }

    private func type(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 30), "missing field \(field)")
        field.click()
        field.typeText(text)
    }

    /// Reads the Recovery Key and confirms the kit with its last four characters.
    private func confirmKit(_ app: XCUIApplication) throws -> String {
        let recovery = app.staticTexts["kit.recoveryKey"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 30), "the Emergency Kit did not appear")
        let text = try XCTUnwrap(recovery.value as? String)
        type(String(text.filter { $0 != "-" }.suffix(4)), into: app.textFields["kit.confirmation"])
        app.buttons["kit.continue"].click()
        return text
    }
}
#endif
