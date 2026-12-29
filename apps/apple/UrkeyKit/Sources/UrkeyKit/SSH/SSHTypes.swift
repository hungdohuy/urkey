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
    /// The key has "Also require Touch ID" on: the prompt itself must ask for the finger. Set by the policy.
    public var requiresTouchID = false
    /// How the user unlocked the vault for this very request just before, if they did (ADR 0030).
    public var unlock: SSHUnlockProof = .none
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

/// The prompt's result. `touchIDPassed` is true only when the owner's finger was checked in this prompt;
/// the policy refuses an allow without it when the key requires Touch ID.
public struct SSHReply: Sendable, Equatable {
    public var answer: SSHAnswer
    public var touchIDPassed: Bool

    public init(_ answer: SSHAnswer, touchIDPassed: Bool = false) {
        self.answer = answer
        self.touchIDPassed = touchIDPassed
    }

    public static let deny = SSHReply(.deny)
}

/// How the user unlocked the vault in answer to a request.
public enum SSHUnlockProof: Sendable, Equatable {
    /// Not for this request: it was open already, or it stayed locked.
    case none
    case password
    case touchID
}

/// A local program wants SSH keys while the vault is locked (ADR 0030). Which key is not known yet.
public struct SSHUnlockRequest: Sendable, Equatable {
    public var pid: UInt32?
    public var program: String?
    public var application: SSHApplication?
    public var destinationFingerprint: String?

    public init(
        pid: UInt32? = nil, program: String? = nil, application: SSHApplication? = nil,
        destinationFingerprint: String? = nil
    ) {
        self.pid = pid
        self.program = program
        self.application = application
        self.destinationFingerprint = destinationFingerprint
    }
}

/// Lets the user unlock a locked vault for an SSH request. Returns once the agent has its keys, or the
/// user refused, or at once when nothing is locked.
public protocol SSHUnlocker: Sendable {
    func unlock(for request: SSHUnlockRequest) async -> SSHUnlockProof
}

/// Shows the prompt (the app's panel). Implementations must return promptly when their task is
/// cancelled (a timeout or a lock), and close the prompt, answering `.deny`. One prompt asks everything:
/// with `requiresTouchID` the finger is the allow, never a second window (ADR 0030).
public protocol SSHPrompter: Sendable {
    func ask(_ request: SSHRequest) async -> SSHReply
}

/// A presence check, such as Touch ID (a check that the owner is there, not a key-hierarchy change).
public protocol PresenceCheck: Sendable {
    /// Asks on `surface`, inside the prompt.
    func verify(reason: String, on surface: BiometricSurface) async -> PresenceResult
}

public enum PresenceResult: Sendable, Equatable {
    /// The owner's finger was recognised. Nothing else counts as passed.
    case passed
    /// Not recognised or cancelled: the user may try again.
    case notPassed
    /// Touch ID cannot be used now (no sensor, not set up, locked).
    case unavailable
}

/// Looks up the program behind a process id (macOS: `proc_pidpath`). A hint for the prompt.
public protocol ProcessNamer: Sendable {
    func programName(pid: UInt32) -> String?
}
