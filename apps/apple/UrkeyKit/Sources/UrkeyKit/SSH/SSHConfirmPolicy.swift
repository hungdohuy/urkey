import Foundation

/// Wakes everyone waiting for a lock. Waiters pass the generation they started in, so a lock that
/// happens before they begin waiting is still seen.
final class LockSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var waiters: [UInt64: CheckedContinuation<Void, Never>] = [:]
    private var nextID: UInt64 = 0

    var current: UInt64 { lock.withLock { generation } }

    func fire() {
        let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            generation &+= 1
            defer { waiters.removeAll() }
            return Array(waiters.values)
        }
        for c in all { c.resume() }
    }

    func wait(since started: UInt64) async {
        let id = lock.withLock { () -> UInt64 in
            nextID += 1
            return nextID
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                let done = lock.withLock { () -> Bool in
                    // A task cancelled before it got here already ran `onCancel`: do not register.
                    if generation != started || Task.isCancelled { return true }
                    waiters[id] = c
                    return false
                }
                if done { c.resume() }
            }
        } onCancel: {
            let c = lock.withLock { waiters.removeValue(forKey: id) }
            c?.resume()
        }
    }
}

/// Decides each SSH signature the app's agent is asked for (ADR 0023, design `ssh-confirm.md` §5):
/// 1. a key set to "confirm each use: off" signs without asking;
/// 2. a live grant for (key, program) signs without asking;
/// 3. an application the user pre-approved for the key signs without asking (ADR 0028), unless the
///    request is forwarded from another machine. For a key that requires Touch ID only an approval that
///    was itself given with the finger counts;
/// 4. a vault the user unlocked for this very request counts as the allow (ADR 0030); for a key that
///    requires Touch ID only when it was unlocked with Touch ID;
/// 5. otherwise the prompt is shown; no answer within `timeout` is a deny. When the key requires Touch ID
///    the same prompt checks it, and an allow without it is a deny.
/// Grants last five minutes, live in memory only and are cleared by `lock()`, which also denies
/// every pending prompt. Prompts time out on the injected `clock`; grants age on `elapsed` (a
/// monotonic reading), both replaceable in tests.
public actor SSHConfirmPolicy {
    public static let grantDuration: Duration = .seconds(300)

    private struct Grant: Hashable {
        let fingerprint: String
        let program: String
    }

    private let settings: any SSHSettingsStore
    private let prompter: any SSHPrompter
    private let clock: any Clock<Duration>
    /// How long a prompt waits before it counts as a deny.
    public nonisolated let timeout: Duration
    private let lockSignal = LockSignal()
    /// When each grant was given, on the `elapsed` timeline.
    private var grants: [Grant: Duration] = [:]
    private let elapsed: @Sendable () -> Duration
    private var epoch: UInt64 = 0

    public init(
        settings: any SSHSettingsStore, prompter: any SSHPrompter,
        clock: any Clock<Duration>, timeout: Duration = .seconds(30),
        elapsed: @escaping @Sendable () -> Duration = { .nanoseconds(DispatchTime.now().uptimeNanoseconds) }
    ) {
        self.elapsed = elapsed
        self.settings = settings
        self.prompter = prompter
        self.clock = clock
        self.timeout = timeout
    }

    /// Number of live grants (tests, Settings).
    public var grantCount: Int {
        pruneGrants()
        return grants.count
    }

    /// `true` to sign.
    public func decide(_ request: SSHRequest) async -> Bool {
        let key = settings.settings(for: request.fingerprint)
        guard key.confirmEachUse else { return true }
        let started = epoch
        let grant = request.program.map { Grant(fingerprint: request.fingerprint, program: $0) }
        if let grant, hasLiveGrant(grant) { return true }
        let canPreApprove = request.allowsPreApproval
        if canPreApprove, let application = request.application,
            settings.approvedApplications().approves(
                application.identity, fingerprint: request.fingerprint, requiresTouchID: key.requireTouchID)
        { return true }

        if request.forwarded != true {
            switch request.unlock {
            case .touchID: return true
            case .password where !key.requireTouchID: return true
            case .password, .none: break
            }
        }

        var shown = request
        shown.offersApproval = canPreApprove
        shown.requiresTouchID = key.requireTouchID
        let reply = await prompt(shown)
        let answer = reply.answer
        guard answer != .deny, epoch == started else { return false }
        guard !key.requireTouchID || reply.touchIDPassed else { return false }
        // "Allow for 5 minutes" needs a known program: without one it is a plain allow.
        if answer == .allowForFiveMinutes, let grant { addGrant(grant) }
        // An approval that cannot be saved is a plain allow: the next use asks again.
        if answer == .alwaysAllowApplication, canPreApprove, let application = request.application {
            try? settings.updateApprovedApplications {
                $0.approve(application, fingerprint: request.fingerprint, withTouchID: key.requireTouchID)
            }
        }
        return true
    }

    /// The vault was locked (or the app is quitting): deny pending prompts, forget every grant.
    public func lock() {
        epoch &+= 1
        grants.removeAll()
        lockSignal.fire()
    }

    // MARK: private

    private func prompt(_ request: SSHRequest) async -> SSHReply {
        let (prompter, clock, timeout, signal) = (prompter, clock, timeout, lockSignal)
        let started = signal.current
        return await withTaskGroup(of: SSHReply.self) { group in
            group.addTask { await prompter.ask(request) }
            group.addTask {
                do { try await clock.sleep(for: timeout) } catch { return .deny }
                return .deny
            }
            group.addTask {
                await signal.wait(since: started)
                return .deny
            }
            let first = await group.next() ?? .deny
            group.cancelAll()
            return first
        }
    }

    private func addGrant(_ grant: Grant) {
        grants[grant] = elapsed()
    }

    private func hasLiveGrant(_ grant: Grant) -> Bool {
        pruneGrants()
        return grants[grant] != nil
    }

    /// Drops grants older than five minutes. Checked when used or counted: no timers.
    private func pruneGrants() {
        let now = elapsed()
        grants = grants.filter { now - $0.value < Self.grantDuration }
    }
}
