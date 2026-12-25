import Dispatch
import Foundation
import UrkeyCore

/// Bridges the Rust agent's blocking callback to the async policy. The callback arrives on a Rust
/// connection thread (never the main thread or a Swift executor), so waiting on a semaphore here
/// blocks only that connection.
final class ConfirmBridge: SshConfirmer, @unchecked Sendable {
    private final class Box: @unchecked Sendable {
        var allowed = false
    }

    private let policy: SSHConfirmPolicy
    private let namer: (any ProcessNamer)?
    private let applications: (any ApplicationIdentifying)?

    init(policy: SSHConfirmPolicy, namer: (any ProcessNamer)?, applications: (any ApplicationIdentifying)? = nil) {
        self.policy = policy
        self.namer = namer
        self.applications = applications
    }

    func confirm(request: SshRequestInfo) -> Bool {
        let ask = SSHRequest(
            title: request.title, fingerprint: request.fingerprint, pid: request.pid,
            program: request.pid.flatMap { namer?.programName(pid: $0) },
            application: request.pid.flatMap { applications?.application(startingProcess: $0) },
            forwarded: request.forwarded, destinationFingerprint: request.destinationFingerprint)
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        let policy = policy
        Task.detached {
            box.allowed = await policy.decide(ask)
            done.signal()
        }
        // The policy times out by itself; this is only a safety net against a stuck prompter.
        let seconds = Double(policy.timeout.components.seconds) + 10
        return done.wait(timeout: .now() + seconds) == .success ? box.allowed : false
    }
}

/// The macOS app's SSH agent: listens on a socket in the app's container, serves the vault's SSH
/// keys, and asks `policy` before every signature (R-SSH-5, R-SSH-7). Keys stay in Rust; this
/// class sees only fingerprints and counts. Call `start()` after each unlock and `stop()` (with the
/// vault lock) so the socket disappears while locked.
public final class SSHAgentHost: @unchecked Sendable {
    public let socket: URL
    private let core: CoreActor
    private let policy: SSHConfirmPolicy
    let settings: any SSHSettingsStore
    private let namer: (any ProcessNamer)?
    private let applications: (any ApplicationIdentifying)?
    let lock = NSLock()
    var host: AgentHost?

    public init(
        core: CoreActor, policy: SSHConfirmPolicy, settings: any SSHSettingsStore = InMemorySSHSettingsStore(),
        namer: (any ProcessNamer)? = nil, applications: (any ApplicationIdentifying)? = nil, socket: URL
    ) {
        self.core = core
        self.policy = policy
        self.settings = settings
        self.namer = namer
        self.applications = applications
        self.socket = socket
    }

    /// The line to add to `~/.ssh/config` so `ssh` uses this agent.
    public var identityAgentLine: String { "IdentityAgent \"\(socket.path)\"" }

    public var isRunning: Bool { lock.withLock { host?.isRunning() ?? false } }
    public var keyCount: Int { lock.withLock { Int(host?.keyCount() ?? 0) } }

    /// Loads the unlocked vault's agent keys and starts listening. Starting twice only reloads the
    /// keys. Throws `locked` when the vault is locked.
    @discardableResult
    public func start() async throws -> Int {
        let (existing, bridge) = lock.withLock {
            (host, ConfirmBridge(policy: policy, namer: namer, applications: applications))
        }
        // sun_path holds 103 bytes on macOS; say so plainly instead of a bind error.
        guard socket.path.utf8.count <= 103 else { throw UrkeyError.invalid("agent socket path too long") }
        let agent = existing ?? AgentHost(confirmer: bridge)
        let count = try await core.loadAgentKeys(into: agent)
        if !agent.isRunning() {
            do { try agent.start(socketPath: socket.path) } catch let e as CoreError { throw UrkeyError(e) }
        }
        lock.withLock { host = agent }
        return count
    }

    /// Reloads the keys after the vault changed (a key was added, removed or switched).
    @discardableResult
    public func reloadKeys() async throws -> Int {
        guard let agent = lock.withLock({ host }) else { return 0 }
        return try await core.loadAgentKeys(into: agent)
    }

    /// Stops listening and drops every key and every grant. Call it whenever the vault locks.
    public func stop() async {
        await policy.lock()
        let agent = lock.withLock { () -> AgentHost? in
            defer { host = nil }
            return host
        }
        agent?.stop()
    }
}
