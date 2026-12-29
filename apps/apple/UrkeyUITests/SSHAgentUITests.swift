#if os(macOS)
import AppKit
import Darwin
import XCTest

/// The app's SSH agent end to end (R-SSH-5, R-SSH-7; ADR 0023): add an SSH key, find the socket in
/// Settings › SSH, ask it to sign like `ssh` would, answer the prompt with a click, lock, and unlock from the
/// dialog of the next request (ADR 0030).
/// Same setup as the other UI tests: a DEBUG test-mode app against a local Worker. No screenshots.
final class SSHAgentUITests: XCTestCase {
    private let password = "test-only ui password"

    // TEST-ONLY key, generated for this test and never used anywhere else.
    private let pem = """
        -----BEGIN OPENSSH PRIVATE KEY-----
        b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
        QyNTUxOQAAACDgqw4GOa5SdQ+k2SSzLq+ZakuLvm7q9nLTZrOc514tUgAAAIhfEQnTXxEJ
        0wAAAAtzc2gtZWQyNTUxOQAAACDgqw4GOa5SdQ+k2SSzLq+ZakuLvm7q9nLTZrOc514tUg
        AAAEDhT8XwN5ypShc5OhiQ/p6sGV0z53a20KxGSq7ebsgzhOCrDgY5rlJ1D6TZJLMur5lq
        S4u+bur2ctNms5znXi1SAAAAAAECAwQF
        -----END OPENSSH PRIVATE KEY-----

        """.replacingOccurrences(of: "        ", with: "")

    override func setUpWithError() throws {
        continueAfterFailure = false
        ignoreInputSourceIndicator()
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func text(_ element: XCUIElement) -> String {
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    private func type(_ text: String, into element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "missing field \(element)")
        element.click()
        element.typeText(text)
    }

    private func reachTheVault(_ app: XCUIApplication) throws {
        let create = app.buttons["welcome.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.click()
        type("ui-\(UUID().uuidString.lowercased())@example.test", into: app.textFields["create.email"])
        type(password, into: app.secureTextFields["create.password"])
        type(password, into: app.secureTextFields["create.confirm"])
        app.buttons["create.submit"].click()
        let recovery = app.staticTexts["kit.recoveryKey"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 30))
        let value = try XCTUnwrap(recovery.value as? String)
        type(String(value.filter { $0 != "-" }.suffix(4)), into: app.textFields["kit.confirmation"])
        app.buttons["kit.continue"].click()
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 15))
    }

    // MARK: agent protocol (what `ssh` speaks), over the Unix socket

    private func connectSocket(_ path: String) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buffer in
            _ = path.withCString { strncpy(buffer.baseAddress!.assumingMemoryBound(to: CChar.self), $0, buffer.count - 1) }
        }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if rc != 0 { lastConnectErrno = errno; close(fd); return nil }
        return fd
    }

    /// One framed request and its framed answer; `nil` when the socket cannot be reached or closes.
    private func agentRequest(_ path: String, _ payload: [UInt8]) -> [UInt8]? {
        guard let fd = connectSocket(path) else { return nil }
        defer { close(fd) }
        let frame = withUnsafeBytes(of: UInt32(payload.count).bigEndian) { Array($0) } + payload
        guard write(fd, frame, frame.count) == frame.count else { return nil }
        func readExactly(_ count: Int) -> [UInt8]? {
            var out = [UInt8](repeating: 0, count: count), got = 0
            while got < count {
                let r = out.withUnsafeMutableBytes { read(fd, $0.baseAddress! + got, count - got) }
                if r <= 0 { return nil }
                got += r
            }
            return out
        }
        guard let head = readExactly(4) else { return nil }
        return readExactly(head.reduce(0) { ($0 << 8) | Int($1) })
    }

    /// Starts a sign request on a background thread, as `ssh` would, and returns a handle to wait on.
    private func startSign(_ path: String, blob: [UInt8]) -> XCTestExpectation {
        start(path, signPayload(blob), "sign answered")
    }

    private func signPayload(_ blob: [UInt8]) -> [UInt8] {
        var payload: [UInt8] = [13]
        payload += withUnsafeBytes(of: UInt32(blob.count).bigEndian) { Array($0) } + blob
        payload += withUnsafeBytes(of: UInt32(4).bigEndian) { Array($0) } + Array("data".utf8)
        return payload + [0, 0, 0, 0]
    }

    private func start(_ path: String, _ payload: [UInt8], _ what: String) -> XCTestExpectation {
        let done = expectation(description: what)
        let box = Box()
        box.path = path
        box.payload = payload
        Thread.detachNewThread { [self] in
            box.answer = agentRequest(box.path, box.payload)
            done.fulfill()
        }
        lastSign = box
        return done
    }

    private final class Box: @unchecked Sendable {
        var path = ""
        var payload: [UInt8] = []
        var answer: [UInt8]?
    }
    private var lastSign: Box?
    private var lastConnectErrno: Int32 = 0

    // MARK: the test

    func testPromptDenyAllowAndLock() throws {
        guard let api = ProcessInfo.processInfo.environment["URKEY_UITEST_API"] else {
            throw XCTSkip("set URKEY_UITEST_API (scripts/apple.sh uitest starts a local Worker)")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UrkeyTestMode", "YES", "-UrkeyAPI", api]
        app.launch()
        try reachTheVault(app)

        // An SSH key goes in through the editor's import sheet (pasted, as a user would).
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pem, forType: .string)
        any(app, "toolbar.new").click()
        app.menuItems["SSH Key"].firstMatch.click()
        type("UI deploy key", into: app.textFields["editor.title"])
        app.buttons["editor.importSSH"].click()
        let pemField = any(app, "ssh.pem")
        XCTAssertTrue(pemField.waitForExistence(timeout: 5))
        pemField.click()
        pemField.typeKey("v", modifierFlags: .command)
        app.sheets.buttons["ssh.import"].firstMatch.click()
        XCTAssertTrue(any(app, "editor.sshDetails").waitForExistence(timeout: 5), "the key was parsed")
        app.buttons["editor.save"].click()
        XCTAssertTrue(any(app, "detail.title").waitForExistence(timeout: 10))
        NSPasteboard.general.clearContents()

        // Settings › SSH shows the config line (with the socket path) and the key.
        app.typeKey(",", modifierFlags: .command)
        let sshTab = app.toolbars.buttons["SSH"].firstMatch
        XCTAssertTrue(sshTab.waitForExistence(timeout: 5))
        sshTab.click()
        let line = any(app, "ssh.line")
        XCTAssertTrue(line.waitForExistence(timeout: 10), "the agent runs while unlocked")
        let socketPath = try XCTUnwrap(text(line).split(separator: "\"").dropFirst().first.map(String.init))
        XCTAssertTrue(any(app, "ssh.confirm.0").waitForExistence(timeout: 10), "the key is listed with its choices")
        XCTAssertEqual(any(app, "ssh.confirm.0").value as? Int, 1, "confirm each use is on by default")
        XCTAssertTrue(any(app, "ssh.app.add").waitForExistence(timeout: 5), "applications can be pre-approved (ADR 0028)")
        XCTAssertFalse(any(app, "ssh.app.name.0").exists, "none is until the user does it")

        // The key is served; listing does not prompt.
        let list = try XCTUnwrap(agentRequest(socketPath, [11]), "the agent socket answers (errno \(lastConnectErrno): \(String(cString: strerror(lastConnectErrno))); path \(socketPath), exists \(FileManager.default.fileExists(atPath: socketPath)))")
        XCTAssertEqual(list[0], 12)
        XCTAssertEqual(Array(list[1...4]), [0, 0, 0, 1])
        let blobLength = list[5...8].reduce(0) { ($0 << 8) | Int($1) }
        let blob = Array(list[9..<(9 + blobLength)])
        XCTAssertFalse(any(app, "ssh.prompt").exists)

        // Deny.
        let denied = startSign(socketPath, blob: blob)
        let deny = any(app, "ssh.prompt.deny")
        XCTAssertTrue(deny.waitForExistence(timeout: 10), "a signature request shows the prompt")
        XCTAssertTrue(any(app, "ssh.prompt.title").exists)
        deny.click()
        wait(for: [denied], timeout: 10)
        XCTAssertEqual(lastSign?.answer, [5], "Deny fails the signature")

        // Allow.
        let allowed = startSign(socketPath, blob: blob)
        let allow = any(app, "ssh.prompt.allow")
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        allow.click()
        wait(for: [allowed], timeout: 10)
        XCTAssertEqual(lastSign?.answer?.first, 14, "Allow signs")

        // A pending request is denied by a lock.
        let pending = startSign(socketPath, blob: blob)
        XCTAssertTrue(any(app, "ssh.prompt.deny").waitForExistence(timeout: 10))
        app.typeKey("l", modifierFlags: .command)
        wait(for: [pending], timeout: 15)
        XCTAssertEqual(lastSign?.answer, [5], "locking denies a pending request")
        XCTAssertTrue(app.staticTexts["lock.title"].waitForExistence(timeout: 10))
        XCTAssertFalse(any(app, "ssh.prompt").exists, "the prompt closed with the lock")

        // Locked, the next request asks for the password. Unlocking there is its allow: one dialog.
        let unlocking = startSign(socketPath, blob: blob)
        XCTAssertTrue(any(app, "ssh.unlock.title").waitForExistence(timeout: 10), "a locked vault asks to be unlocked")
        type(password, into: app.descendants(matching: .any)["ssh.unlock"].secureTextFields["lock.password"].firstMatch)
        any(app, "ssh.unlock.unlock").click()
        wait(for: [unlocking], timeout: 20)
        XCTAssertEqual(lastSign?.answer?.first, 14, "the request goes on by itself")
        XCTAssertFalse(any(app, "ssh.prompt").exists, "and is not asked again")
        XCTAssertTrue(app.staticTexts["vault.title"].waitForExistence(timeout: 10))

        // Locked again: Cancel refuses, and the agent is quiet for a moment.
        app.typeKey("l", modifierFlags: .command)
        let refused = startSign(socketPath, blob: blob)
        XCTAssertTrue(any(app, "ssh.unlock.cancel").waitForExistence(timeout: 10))
        any(app, "ssh.unlock.cancel").click()
        wait(for: [refused], timeout: 10)
        XCTAssertEqual(lastSign?.answer, [5])
        XCTAssertEqual(agentRequest(socketPath, [11]).map { Array($0.prefix(5)) }, [12, 0, 0, 0, 0], "no keys while locked")
        XCTAssertFalse(any(app, "ssh.unlock").exists)
    }
}
#endif
