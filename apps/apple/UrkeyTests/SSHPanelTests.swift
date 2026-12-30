#if os(macOS)
import AppKit
import SwiftUI
import Testing
import UrkeyAppModel
import UrkeyKit
@testable import Urkey

private struct NoSensor: PresenceCheck {
    func verify(reason: String, on surface: BiometricSurface) async -> PresenceResult { .notPassed }
}

/// The SSH dialogs open in the middle of the screen, at the size of their content. The panels are never shown.
@Test @MainActor func theSSHDialogOpensInTheMiddleOfTheScreen() async throws {
    try #require(!NSScreen.screens.isEmpty)
    for touchID in [false, true] {
        var request = SSHRequest(
            title: "Build server", fingerprint: "SHA256:test", pid: 1, program: "/usr/bin/ssh",
            application: SSHApplication(name: "Terminal", path: "/Terminal.app", identity: .apple("com.apple.Terminal")), forwarded: false)
        request.requiresTouchID = touchID
        request.offersApproval = true
        let panel = makePanel(SSHPromptView(model: SSHPromptModel(request: request, presence: NoSensor()) { _ in }))
        let placed = panel.frame
        #expect(placed.width >= 440 && placed.height > 300, "the size of its content, not of an empty panel")
        #expect(NSScreen.screens.contains { screen in
            abs(screen.visibleFrame.midX - placed.midX) <= 1 && abs(screen.visibleFrame.midY - placed.midY) <= 1
        })
        panel.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        #expect(panel.frame == placed, "it does not grow after it was placed")
    }
}
#endif
