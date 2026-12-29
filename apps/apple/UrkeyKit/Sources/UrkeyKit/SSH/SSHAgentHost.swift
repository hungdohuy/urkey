import Dispatch
import Foundation
import UrkeyCore

/// Bridges the Rust agent's blocking callback to the async policy. The callback arrives on a Rust
/// connection thread (never the main thread or a Swift executor), so waiting on a semaphore here
/// blocks only that connection.
final class ConfirmBridge: SshConfirmer, @unchecked Sendable {
    private final class Box<Value>: @unchecked Sendable {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    /// Longer than any `SSHUnlocker` waits by itself.
    static let unlockLimit: TimeInterval = 90

    private let policy: SSHConfirmPolicy
    private let namer: (any ProcessNamer)?
    private let applications: (any ApplicationIdentifying)?
    private let unlocker: (any SSHUnlocker)?
    /// Whether the agent has the open vault's keys: then nobody is asked, nor looked up.
    private let hasVault: @Sendable () -> Bool

    init(
        policy: SSHConfirmPolicy, namer: (any ProcessNamer)?, applications: (any ApplicationIdentifying)? = nil,
        unlocker: (any SSHUnlocker)? = nil, hasVault: @escaping @Sendable () -> Bool = { false }
    ) {
        self.unlocker = unlocker
        self.hasVault = hasVault
        self.policy = policy
        self.namer = namer
        self.applications = applications
    }

    func confirm(request: SshRequestInfo) -> Bool {
        var ask = SSHRequest(
            title: request.title, fingerprint: request.fingerprint, pid: request.pid,
            program: request.pid.flatMap { namer?.programName(pid: $0) },
            application: request.pid.flatMap { applications?.application(startingProcess: $0) },
            forwarded: request.forwarded, destinationFingerprint: request.destinationFingerprint)
        ask.unlock = switch request.unlock {
        case .none: .none
        case .password: .password
        case .biometric: .touchID
        }
        let (policy, request) = (policy, ask)
        // The policy times out by itself; this is only a safety net against a stuck prompter.
        return wait(Double(policy.timeout.components.seconds) + 10, otherwise: false) { await policy.decide(request) }
    }

    func keysNeeded(request: SshKeysRequest) -> SshUnlock {
        guard let unlocker, !hasVault() else { return .none }
        let ask = SSHUnlockRequest(
            pid: request.pid, program: request.pid.flatMap { namer?.programName(pid: $0) },
            application: request.pid.flatMap { applications?.application(startingProcess: $0) },
            destinationFingerprint: request.destinationFingerprint)
        switch wait(Self.unlockLimit, otherwise: .none, for: { await unlocker.unlock(for: ask) }) {
        case .none: return .none
        case .password: return .password
        case .touchID: return .biometric
        }
    }

    /// Blocks this connection's thread until `work` is done, at most `seconds`.
    private func wait<Value: Sendable>(
        _ seconds: TimeInterval, otherwise: Value, for work: @escaping @Sendable () async -> Value
    ) -> Value {
        let box = Box(otherwise)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = await work()
            done.signal()
        }
        return done.wait(timeout: .now() + seconds) == .success ? box.value : otherwise
    }
}

/// The macOS app's SSH agent: listens on a socket in the app's container, serves the vault's SSH
/// keys, and asks `policy` before every signature (R-SSH-5, R-SSH-7). Keys stay in Rust; this
/// class sees only fingerprints and counts. Call `start()` after each unlock and `suspend()` with the vault
/// lock: the socket stays, without any key, and a request goes to `unlocker` (ADR 0030). `stop()` closes it.
public final class SSHAgentHost: @unchecked Sendable {
    public let socket: URL
    private let core: CoreActor
    private let policy: SSHConfirmPolicy
    let settings: any SSHSettingsStore
    private let namer: (any ProcessNamer)?
    private let applications: (any ApplicationIdentifying)?
    private let unlocker: (any SSHUnlocker)?
    let lock = NSLock()
    var host: AgentHost?
    /// The keys of an open vault are loaded (there may be none).
    private var hasVault = false

    public init(
        core: CoreActor, policy: SSHConfirmPolicy, settings: any SSHSettingsStore = InMemorySSHSettingsStore(),
        namer: (any ProcessNamer)? = nil, applications: (any ApplicationIdentifying)? = nil,
        unlocker: (any SSHUnlocker)? = nil, socket: URL
    ) {
        self.core = core
        self.policy = policy
        self.settings = settings
        self.namer = namer
        self.applications = applications
        self.unlocker = unlocker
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
        let agent = try agentHost()
        let count = try await core.loadAgentKeys(into: agent)
        lock.withLock { hasVault = true }
        try listen(agent)
        return count
    }

    /// Listens without keys (the vault is locked). Doing it twice changes nothing.
    public func listen() throws { try listen(try agentHost()) }

    private func agentHost() throws -> AgentHost {
        // sun_path holds 103 bytes on macOS; say so plainly instead of a bind error.
        guard socket.path.utf8.count <= 103 else { throw UrkeyError.invalid("agent socket path too long") }
        return lock.withLock {
            if let host { return host }
            let new = AgentHost(confirmer: ConfirmBridge(
                policy: policy, namer: namer, applications: applications, unlocker: unlocker,
                hasVault: { [weak self] in self?.lock.withLock { self?.hasVault } ?? false }))
            host = new
            return new
        }
    }

    private func listen(_ agent: AgentHost) throws {
        guard !agent.isRunning() else { return }
        do { try agent.start(socketPath: socket.path) } catch let e as CoreError { throw UrkeyError(e) }
    }

    /// The vault was locked: drops every key and grant, denies pending prompts, keeps listening.
    public func suspend() async {
        await policy.lock()
        lock.withLock { () -> AgentHost? in
            hasVault = false
            return host
        }?.clear()
    }

    /// Reloads the keys after the vault changed (a key was added, removed or switched).
    @discardableResult
    public func reloadKeys() async throws -> Int {
        guard let agent = lock.withLock({ host }) else { return 0 }
        return try await core.loadAgentKeys(into: agent)
    }

    /// Stops listening and drops every key and every grant (the account left this Mac).
    public func stop() async {
        await policy.lock()
        let agent = lock.withLock { () -> AgentHost? in
            defer { (host, hasVault) = (nil, false) }
            return host
        }
        agent?.stop()
    }
}
