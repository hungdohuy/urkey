import XCTest

extension XCTestCase {
    /// macOS shows a small "InputSource" window next to a text field when several keyboard layouts are
    /// installed. XCTest takes it for an alert that blocks the app and fails trying to dismiss it.
    func ignoreInputSourceIndicator() {
        addUIInterruptionMonitor(withDescription: "input source indicator") { _ in true }
    }
}
