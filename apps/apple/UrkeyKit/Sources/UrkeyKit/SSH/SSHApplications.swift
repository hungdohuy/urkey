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

    public init(application: SSHApplication, keys: [String]?) {
        self.application = application
        self.keys = keys
    }

    public func covers(_ fingerprint: String) -> Bool { keys?.contains(fingerprint) ?? true }
}

extension [SSHApprovedApplication] {
    func approves(_ identity: SSHAppIdentity, fingerprint: String) -> Bool {
        contains { $0.id == identity && $0.covers(fingerprint) }
    }

    /// Adds `fingerprint` to the entry of `application`, or a new entry for just that key.
    mutating func approve(_ application: SSHApplication, fingerprint: String) {
        guard let index = firstIndex(where: { $0.id == application.identity }) else {
            append(SSHApprovedApplication(application: application, keys: [fingerprint]))
            return
        }
        self[index].application = application   // the current name and place
        if !self[index].covers(fingerprint) { self[index].keys?.append(fingerprint) }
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
