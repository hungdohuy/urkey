import Foundation

/// A key the app's agent serves, with this device's settings for it.
public struct SSHKeyInfo: Sendable, Equatable, Identifiable {
    public var id: String { fingerprint }
    public var title: String
    public var fingerprint: String
    public var settings: SSHKeySettings

    public init(title: String, fingerprint: String, settings: SSHKeySettings) {
        self.title = title
        self.fingerprint = fingerprint
        self.settings = settings
    }
}

/// What the app model needs from the SSH agent host, so the models are tested with a fake and
/// another platform can supply its own (design §1.1a). `SSHAgentHost` is the implementation.
public protocol SSHAgentControlling: Sendable {
    /// The line for `~/.ssh/config`.
    var identityAgentLine: String { get }
    var isRunning: Bool { get }
    /// Loads the unlocked vault's agent keys and starts listening; returns the key count.
    func start() async throws -> Int
    func reloadKeys() async throws -> Int
    /// Listens without any key, while the vault is locked: a request then goes to the setup's `unlocker`.
    func listen() throws
    /// The vault was locked: forgets keys and grants, denies pending prompts and keeps listening.
    func suspend() async
    /// Stops listening and forgets keys and grants.
    func stop() async
    func keys() -> [SSHKeyInfo]
    func update(_ settings: SSHKeySettings, forFingerprint fingerprint: String) throws
    /// The pre-approved applications of this device (ADR 0028).
    func approvedApplications() -> [SSHApprovedApplication]
    func updateApprovedApplications(_ change: (inout [SSHApprovedApplication]) -> Void) throws
}

/// The services a session needs to host the agent (built once by the app).
public struct SSHAgentSetup: Sendable {
    public var policy: SSHConfirmPolicy
    public var settings: any SSHSettingsStore
    public var namer: (any ProcessNamer)?
    /// Without it no application can be pre-approved: every use follows the per-key choices.
    public var applications: (any ApplicationIdentifying)?
    /// Asked when a program wants keys while the vault is locked; the app model sets it.
    public var unlocker: (any SSHUnlocker)?
    public var socket: URL

    public init(
        policy: SSHConfirmPolicy, settings: any SSHSettingsStore, namer: (any ProcessNamer)?,
        applications: (any ApplicationIdentifying)? = nil, socket: URL
    ) {
        self.policy = policy
        self.settings = settings
        self.namer = namer
        self.applications = applications
        self.socket = socket
    }
}

extension SSHAgentHost: SSHAgentControlling {
    public func keys() -> [SSHKeyInfo] {
        lock.withLock { host?.keys() ?? [] }.map {
            SSHKeyInfo(title: $0.title, fingerprint: $0.fingerprint, settings: settings.settings(for: $0.fingerprint))
        }
    }

    public func update(_ new: SSHKeySettings, forFingerprint fingerprint: String) throws {
        try settings.set(new, for: fingerprint)
    }

    public func approvedApplications() -> [SSHApprovedApplication] { settings.approvedApplications() }

    public func updateApprovedApplications(_ change: (inout [SSHApprovedApplication]) -> Void) throws {
        try settings.updateApprovedApplications(change)
    }
}
