import Foundation

// Pre-approved applications (R-SSH-8, ADR 0028): the user can let an application use SSH keys
// without a prompt. The application is the one at the top of the requesting process's parent chain
// (Terminal, for `Terminal → zsh → git → ssh`), identified by its code signature, never by its name
// or path: the process on the socket is nearly always `/usr/bin/ssh`, which says nothing.

/// Who signed a program. Two programs are the same application when these are equal.
public struct SSHAppIdentity: Sendable, Hashable, Codable {
    /// The code signing identifier, for example `com.apple.Terminal`.
    public var identifier: String
    /// `apple`, `team:<Apple team id>` or `build:<code directory hash>`. The last is for programs without
    /// a certificate chain (ad-hoc signed, Homebrew): it names one exact build, so an update asks again.
    public var signer: String

    public init(identifier: String, signer: String) {
        self.identifier = identifier
        self.signer = signer
    }

    public static func apple(_ identifier: String) -> Self { Self(identifier: identifier, signer: "apple") }
    public static func team(_ team: String, _ identifier: String) -> Self { Self(identifier: identifier, signer: "team:\(team)") }
    public static func build(_ hash: String, _ identifier: String) -> Self { Self(identifier: identifier, signer: "build:\(hash)") }

    /// The identity covers one exact build only.
    public var isSingleBuild: Bool { signer.hasPrefix("build:") }
}

/// An application whose signature was checked. The name and path are for display; only `identity` counts.
public struct SSHApplication: Sendable, Hashable, Codable {
    public var name: String
    public var path: String
    public var identity: SSHAppIdentity

    public init(name: String, path: String, identity: SSHAppIdentity) {
        self.name = name
        self.path = path
        self.identity = identity
    }
}

/// One entry of the pre-approved list.
public struct SSHApprovedApplication: Sendable, Equatable, Codable, Identifiable {
    public var id: SSHAppIdentity { application.identity }
    public var application: SSHApplication
    /// The fingerprints it may use; `nil` means every key, including keys added later.
    public var keys: [String]?
    /// The fingerprints it may use without the finger although the key requires Touch ID. A key gets here only when the
    /// user chose "Always allow" in the prompt and touched the sensor for it, never through `keys` or Settings.
    public var keysWithoutTouchID: [String]?

    public init(application: SSHApplication, keys: [String]?, keysWithoutTouchID: [String]? = nil) {
        self.application = application
        self.keys = keys
        self.keysWithoutTouchID = keysWithoutTouchID
    }

    public func covers(_ fingerprint: String) -> Bool { keys?.contains(fingerprint) ?? true }

    /// Whether it may use the key without a prompt.
    public func approves(_ fingerprint: String, requiresTouchID: Bool) -> Bool {
        covers(fingerprint) && (!requiresTouchID || keysWithoutTouchID?.contains(fingerprint) == true)
    }

    /// Changes the keys it may use. A key taken away also loses its approval without Touch ID, so giving it back asks
    /// for the finger again.
    public mutating func setKeys(_ keys: [String]?) {
        self.keys = keys
        keysWithoutTouchID = keysWithoutTouchID?.filter(covers)
    }
}

extension [SSHApprovedApplication] {
    func approves(_ identity: SSHAppIdentity, fingerprint: String, requiresTouchID: Bool) -> Bool {
        contains { $0.id == identity && $0.approves(fingerprint, requiresTouchID: requiresTouchID) }
    }

    /// Adds `fingerprint` to the entry of `application`, or a new entry for just that key. `withTouchID`: the key requires
    /// Touch ID and the finger was checked for this approval, so later uses do not ask for it.
    mutating func approve(_ application: SSHApplication, fingerprint: String, withTouchID: Bool = false) {
        let index = firstIndex { $0.id == application.identity } ?? endIndex
        if index == endIndex { append(SSHApprovedApplication(application: application, keys: [fingerprint])) }
        self[index].application = application   // the current name and place
        if !self[index].covers(fingerprint) { self[index].keys?.append(fingerprint) }
        if withTouchID, !self[index].approves(fingerprint, requiresTouchID: true) {
            self[index].keysWithoutTouchID = (self[index].keysWithoutTouchID ?? []) + [fingerprint]
        }
    }

    /// Every application asks for the finger again for this key.
    public mutating func requireTouchIDAgain(for fingerprint: String) {
        for index in indices { self[index].keysWithoutTouchID?.removeAll { $0 == fingerprint } }
    }
}

/// Finds and verifies applications (macOS: the process table and Security.framework).
public protocol ApplicationIdentifying: Sendable {
    /// The application `pid` was started from, or `nil` when there is none that can be verified.
    func application(startingProcess pid: UInt32) -> SSHApplication?
    /// The application at `url`, picked by the user, or `nil` when its signature does not check out.
    func application(at url: URL) -> SSHApplication?
}

extension SSHRequest {
    /// Whether the pre-approved list may answer this request. Never for a forwarded connection: the
    /// request then comes from another machine, not from the application. `ssh` always announces the
    /// destination first (OpenSSH 8.9 and later), so an `ssh` that announced nothing is asked about too.
    public var allowsPreApproval: Bool {
        guard application != nil, let program, forwarded != true else { return false }
        return forwarded == false || (program as NSString).lastPathComponent != "ssh"
    }
}
