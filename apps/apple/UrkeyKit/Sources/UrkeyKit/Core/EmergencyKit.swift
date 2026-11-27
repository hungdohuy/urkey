import Foundation

/// The two secrets shown once after account creation or recovery (crypto §3.2, recovery.md §1).
/// They are plain strings because they are displayed, printed and saved; the type keeps them out
/// of logs, `print` and failure messages by printing nothing about itself.
public struct EmergencyKit: Sendable, CustomReflectable, CustomStringConvertible, CustomDebugStringConvertible {
    public let secretKeyText: String
    public let recoveryKeyText: String

    public init(secretKeyText: String, recoveryKeyText: String) {
        self.secretKeyText = secretKeyText
        self.recoveryKeyText = recoveryKeyText
    }

    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
    public var description: String { "EmergencyKit" }
    public var debugDescription: String { "EmergencyKit" }
}
