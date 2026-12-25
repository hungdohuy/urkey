import Foundation

/// One request to sign, as the user sees it (ADR 0023, design `ssh-confirm.md` §5). Public data only.
/// The program and destination are hints from the requesting process, never verified facts.
public struct SSHRequest: Sendable, Equatable {
    public var title: String
    /// `SHA256:…` fingerprint of the key.
    public var fingerprint: String
    public var pid: UInt32?
    /// Executable path (or name) of the requester, resolved by a `ProcessNamer`.
    public var program: String?
    /// The application the requester was started from, with its signature checked (ADR 0028).
    public var application: SSHApplication?
    /// Whether the prompt offers to pre-approve the application. Only the policy turns it on: not for a
    /// forwarded request, nor for a key that requires Touch ID.
    public var offersApproval = false
    /// The client says the agent connection is forwarded to another machine; `nil` = not announced.
    public var forwarded: Bool?
    /// `SHA256:…` fingerprint of the destination's host key, when announced.
    public var destinationFingerprint: String?

    public init(
        title: String, fingerprint: String, pid: UInt32? = nil, program: String? = nil,
        application: SSHApplication? = nil, forwarded: Bool? = nil, destinationFingerprint: String? = nil
    ) {
        self.title = title
        self.fingerprint = fingerprint
        self.pid = pid
        self.program = program
        self.application = application
        self.forwarded = forwarded
        self.destinationFingerprint = destinationFingerprint
    }
}

/// What the user chose in the prompt.
public enum SSHAnswer: Sendable, Equatable {
    case deny
    case allow
    /// Allow now and for the next five minutes for this key and program (cleared by a lock).
    case allowForFiveMinutes
    /// Allow now and put the requesting application on the pre-approved list for this key (ADR 0028).
    case alwaysAllowApplication
}

/// Shows the prompt (the app's panel). Implementations must return promptly when their task is
/// cancelled (a timeout or a lock), and close the prompt, answering `.deny`.
public protocol SSHPrompter: Sendable {
    func ask(_ request: SSHRequest) async -> SSHAnswer
}

/// A presence check, such as Touch ID (a check that the owner is there, not a key-hierarchy change).
public protocol PresenceCheck: Sendable {
    /// `true` only when the owner passed the check.
    func verify(reason: String) async -> Bool
}

/// Looks up the program behind a process id (macOS: `proc_pidpath`). A hint for the prompt.
public protocol ProcessNamer: Sendable {
    func programName(pid: UInt32) -> String?
}
