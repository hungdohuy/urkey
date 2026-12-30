import Dispatch
import Foundation
import Observation
import UrkeyKit

// The models behind the two SSH dialogs (ADR 0023, ADR 0030). Each request shows one dialog that asks
// everything: "Allow", with the finger inside it when the key requires Touch ID, or, while the vault is
// locked, "Unlock and allow". The app draws them; everything they decide is here and tested with fakes.

/// The dialog that asks whether a key may sign.
@MainActor
@Observable
public final class SSHPromptModel {
    public enum TouchID: Sendable, Equatable {
        /// The key does not ask for it: the Allow buttons answer.
        case notRequired
        /// The sensor is waiting: a recognised finger is the allow.
        case waiting
        /// Not recognised or cancelled: offer to try again.
        case stopped
        /// No sensor, not set up or locked: the request can only be denied.
        case unavailable
    }

    public let request: SSHRequest
    public private(set) var touchID: TouchID
    /// With Touch ID: what the finger allows. The choice is made before touching.
    private var fingerAnswer = SSHAnswer.allow
    /// Where the finger is asked for; a new one for each try.
    public private(set) var surface = BiometricSurface()

    private let presence: any PresenceCheck
    private var answer: ((SSHReply) -> Void)?

    public init(request: SSHRequest, presence: any PresenceCheck, answer: @escaping (SSHReply) -> Void) {
        self.request = request
        self.presence = presence
        self.answer = answer
        touchID = request.requiresTouchID ? .waiting : .notRequired
    }

    /// Five minutes are for one key and one program, so the program must be known.
    public var canAllowFiveMinutes: Bool { request.program != nil }
    public var canAlwaysAllow: Bool { request.offersApproval && request.application != nil }

    /// The two checkboxes of the Touch ID dialog. At most one is on.
    public var allowsFiveMinutes: Bool {
        get { fingerAnswer == .allowForFiveMinutes }
        set { choose(.allowForFiveMinutes, on: newValue && canAllowFiveMinutes) }
    }
    public var allowsAlways: Bool {
        get { fingerAnswer == .alwaysAllowApplication }
        set { choose(.alwaysAllowApplication, on: newValue && canAlwaysAllow) }
    }

    private func choose(_ choice: SSHAnswer, on: Bool) {
        if on { fingerAnswer = choice } else if fingerAnswer == choice { fingerAnswer = .allow }
    }

    /// A button. While the key requires Touch ID only a deny counts: the finger is the allow.
    public func choose(_ choice: SSHAnswer) {
        guard choice == .deny || touchID == .notRequired else { return }
        finish(SSHReply(choice))
    }

    /// The dialog is on screen (again after "Try again"): ask for the finger, if the key requires it.
    public func askForTouchID() async {
        guard touchID != .notRequired, answer != nil else { return }
        if touchID == .stopped { surface = BiometricSurface() }
        touchID = .waiting
        let asked = surface
        let result = await presence.verify(reason: "Allow “\(request.title)” to sign", on: asked)
        guard answer != nil, asked === surface else { return }
        switch result {
        case .passed:
            finish(SSHReply(fingerAnswer, touchIDPassed: true))
        case .notPassed: touchID = .stopped
        case .unavailable: touchID = .unavailable
        }
    }

    /// The request ended without an answer here (timeout, lock).
    public func close() {
        answer = nil
        surface.cancel()
    }

    private func finish(_ reply: SSHReply) {
        let answer = answer
        close()
        answer?(reply)
    }
}

/// The dialog of a request that found the vault locked: Touch ID or the master password unlocks the vault
/// and allows this one request.
@MainActor
@Observable
public final class SSHUnlockModel {
    public let request: SSHUnlockRequest
    /// The password field, the wait after wrong passwords and the messages, as on the lock screen.
    public let lock: LockModel
    /// Where the finger is asked for; `nil` when Touch ID is not offered.
    public private(set) var surface: BiometricSurface?
    /// The sensor waits. Otherwise, with a `surface`, offer to try again.
    public private(set) var isAskingForTouchID = false
    /// The password is being checked.
    public private(set) var isUnlocking = false

    private var asking: Task<Void, Never>?
    private var isClosed = false
    private let refuse: () -> Void

    init(app: AppModel, request: SSHUnlockRequest, refuse: @escaping () -> Void) {
        self.request = request
        self.refuse = refuse
        lock = LockModel(app: app, forSSH: true)
    }

    /// The dialog is on screen: ask for the finger at once when it is offered. The password works meanwhile.
    public func appeared() async {
        await lock.throttle.refresh()
        await lock.refreshBiometrics()
        askForTouchID()
    }

    public func askForTouchID() {
        guard !isClosed, !isAskingForTouchID, !isUnlocking else { return }
        guard lock.biometricOption != nil else { return surface = nil }
        let surface = BiometricSurface()
        self.surface = surface
        isAskingForTouchID = true
        asking = Task {
            await lock.unlockWithBiometrics(on: surface)
            isAskingForTouchID = false
            if lock.biometricOption == nil { self.surface = nil }
        }
    }

    /// The typed password. The sensor stops first, so that only one of the two opens the vault.
    public func unlockWithPassword() async {
        guard !isClosed, !isUnlocking, !lock.password.isEmpty else { return }
        isUnlocking = true
        surface?.cancel()
        await asking?.value
        if !isClosed { await lock.unlock() }
        isUnlocking = false
        askForTouchID()   // wrong password: both ways are open again
    }

    public func cancel() { refuse() }

    /// The request ended: forget what was typed and stop the sensor.
    func close() {
        isClosed = true
        lock.password = ""
        lock.throttle.stop()
        surface?.cancel()
    }
}

/// Shows the unlock dialog (the app's panel).
@MainActor
public protocol SSHUnlockPresenting: AnyObject {
    /// False while nobody could see it, for example behind the Mac's own lock screen.
    var canPresent: Bool { get }
    func present(_ model: SSHUnlockModel)
    func dismiss()
}

/// Answers "a program wants SSH keys" while the vault is locked (ADR 0030). One dialog at a time: requests
/// that arrive meanwhile wait for the same unlock, but only the first, which the dialog names, is allowed by it.
/// After a refusal or no answer it stays quiet for a moment, so a background tool cannot keep raising it.
@MainActor
public final class SSHUnlockCoordinator: SSHUnlocker {
    /// How long the dialog waits; longer than the Allow dialog, there may be a password to type.
    public nonisolated static let timeout: Duration = .seconds(60)
    public nonisolated static let quietTime: Duration = .seconds(30)

    /// The open dialog.
    public private(set) var current: SSHUnlockModel?
    /// Set once by the app. Without it a locked vault refuses at once.
    public var presenter: (any SSHUnlockPresenting)?
    /// A monotonic reading for the quiet time; replaceable in tests.
    var elapsed: () -> Duration = { .nanoseconds(DispatchTime.now().uptimeNanoseconds) }

    private unowned let app: AppModel
    private var waiting: [(isNamed: Bool, continuation: CheckedContinuation<SSHUnlockProof, Never>)] = []
    private var timer: Task<Void, Never>?
    private var refusedAt: Duration?

    init(app: AppModel) { self.app = app }

    public func unlock(for request: SSHUnlockRequest) async -> SSHUnlockProof {
        // A new Secret Key is typed on the lock screen first; that is not a step for this dialog.
        guard case .locked = app.phase, !app.needsNewSecretKey, let presenter, presenter.canPresent else { return .none }
        let isNamed = current == nil
        if isNamed {
            if let refusedAt, elapsed() - refusedAt < Self.quietTime { return .none }
            show(request, on: presenter)
        }
        return await withCheckedContinuation { waiting.append((isNamed, $0)) }
    }

    private func show(_ request: SSHUnlockRequest, on presenter: any SSHUnlockPresenting) {
        let model = SSHUnlockModel(app: app, request: request) { [weak self] in self?.refused() }
        current = model
        app.stopListening()   // the finger answers this dialog now
        presenter.present(model)
        let clock = app.clock
        timer = Task { [weak self] in
            do { try await clock.sleep(for: Self.timeout) } catch { return }
            guard !Task.isCancelled else { return }
            self?.refused()
        }
    }

    private func refused() {
        guard current != nil else { return }
        refusedAt = elapsed()
        finish(.none)
    }

    /// The vault is open and the agent has its keys (`proof`: by this dialog), or the request is refused.
    func finish(_ proof: SSHUnlockProof) {
        if proof != .none { refusedAt = nil }
        guard let model = current else { return }
        current = nil
        timer?.cancel()
        timer = nil
        model.close()
        presenter?.dismiss()
        let all = waiting
        waiting = []
        for one in all { one.continuation.resume(returning: one.isNamed ? proof : .none) }
    }
}
