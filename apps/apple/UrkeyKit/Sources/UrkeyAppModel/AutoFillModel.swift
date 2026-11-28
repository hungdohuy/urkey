import Foundation
import Observation
import UrkeyKit

/// What the system asked the extension for (ios-app.md §6.1).
public enum AutoFillRequest: Sendable, Equatable {
    /// `prepareCredentialList(for:)`: a login for these sites.
    case passwords(services: [AutoFillService])
    /// `prepareOneTimeCodeCredentialList(for:)`: the current code of a login with one.
    case oneTimeCodes(services: [AutoFillService])
    /// `prepareInterfaceToProvideCredential(for:)` after a Quick fill tap: fill this item once unlocked.
    case quickFill(recordId: String, services: [AutoFillService])
    /// `prepareInterfaceToProvideCredential(for:)` after a one-time-code identity tap (iOS 18): the
    /// answer is the code of this item, never its password.
    case quickFillOneTimeCode(recordId: String, services: [AutoFillService])

    var services: [AutoFillService] {
        switch self {
        case .passwords(let s), .oneTimeCodes(let s), .quickFill(_, let s), .quickFillOneTimeCode(_, let s): s
        }
    }

    /// The item a Quick fill tap chose, if this is one.
    var quickFillId: String? {
        switch self {
        case .quickFill(let id, _), .quickFillOneTimeCode(let id, _): id
        case .passwords, .oneTimeCodes: nil
        }
    }
}

/// How the extension controller hands the outcome to the system. The model calls exactly one of
/// these, once, and only after the session was locked.
@MainActor
public protocol AutoFillCompletion: AnyObject {
    func fill(username: String, password: String)
    func fill(oneTimeCode: String)
    func cancel()
}

/// The unlock methods the extension offers, first choice first (ADR 0021). The password is always
/// offered.
public enum AutoFillUnlockMethod: Sendable, Equatable {
    case biometric(BiometricKind)
    case password
}

/// The state machine of one AutoFill request (ios-app.md §6.1):
/// `checking` → `needsApp(reason)` | `locked` → `unlocking` → `choosing` → `done`.
/// Every way out goes through `finish`, which locks the session first. A model serves one request.
@MainActor
@Observable
public final class AutoFillModel {
    public enum State: Equatable {
        case checking
        /// Cannot fill; the text says what to do in the app (§6.6).
        case needsApp(AutoFillRefusal)
        case locked
        case unlocking
        /// The logins to pick from. `showAll` is true once the user asked for every login.
        case choosing([AutoFillChoice], showAll: Bool)
        case done
    }

    public private(set) var state: State = .checking
    /// The master password being typed. Emptied the moment it is submitted.
    public var password = ""
    /// The "Show all logins" search text.
    public var query = ""
    public private(set) var error: UrkeyError?
    /// A pick that does not match the site and waits for the user's confirmation (Q-N4-1).
    public private(set) var pendingMismatch: AutoFillChoice?
    /// The logins that match the site, kept apart from what "Show all logins" lists.
    public private(set) var matching: [AutoFillChoice] = []
    /// Biometrics first when on offer, then the password. Settled by `start()`.
    public private(set) var unlockMethods: [AutoFillUnlockMethod] = [.password]
    /// Why biometrics did not open the vault, when that is worth saying (never after a cancel).
    public private(set) var biometricNotice: BiometricNotice?
    private var autoPrompted = false
    /// The wait after too many wrong passwords (ADR 0025). Biometric unlock is not affected by it.
    public let throttle: ThrottleCountdown

    public let request: AutoFillRequest
    private let session: any AutoFillProviding
    private weak var completion: (any AutoFillCompletion)?
    private var finished = false

    public init(
        request: AutoFillRequest, session: any AutoFillProviding, completion: any AutoFillCompletion,
        clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.request = request
        self.session = session
        self.completion = completion
        throttle = ThrottleCountdown(clock: clock) { await session.unlockThrottleSeconds() }
    }

    private var oneTimeCodeOnly: Bool {
        switch request {
        case .oneTimeCodes, .quickFillOneTimeCode: true
        case .passwords, .quickFill: false
        }
    }

    /// The site the request is about, for the texts ("No saved login for example.net").
    public var requestedHost: String { request.services.first?.host ?? "" }

    /// "This login is for github.com, not example.net. Fill anyway?" while a mismatch waits.
    public var mismatchPrompt: String? {
        guard let pick = pendingMismatch else { return nil }
        // Both sides go through the same normalisation and show their registrable domain.
        let own = pick.host.isEmpty ? "no website" : HostDisplay.label(pick.host)
        let wanted = requestedHost.isEmpty ? "this site" : HostDisplay.label(requestedHost)
        return "This login is for \(own), not \(wanted). Fill anyway?"
    }

    // MARK: flow

    /// First step: nothing is unlocked, so only the profile and the Keychain are looked at.
    public func start() async {
        guard case .checking = state, !finished else { return }
        if let refusal = await session.check() {
            state = .needsApp(refusal)
        } else {
            if let kind = await session.biometricOption() { unlockMethods = [.biometric(kind), .password] }
            if !finished { state = .locked }
            await throttle.refresh()
        }
    }

    /// The biometric kind on offer, if any.
    public var biometricKind: BiometricKind? {
        for method in unlockMethods { if case .biometric(let kind) = method { return kind } }
        return nil
    }

    /// The sheet appeared: prompt once, never again for this request (a cancel falls back to the
    /// password field, the button stays).
    public func promptBiometricsOnce() async {
        guard !autoPrompted, biometricKind != nil, case .locked = state, !finished else { return }
        autoPrompted = true
        await unlockWithBiometrics()
    }

    /// Unlocks with Face ID / Touch ID into a vault-only session; the AutoFill answer is then given
    /// as with a password. Cancel returns to the password field without an error; any other outcome
    /// that did not unlock drops the biometric method and says why.
    public func unlockWithBiometrics() async {
        guard case .locked = state, !finished, biometricKind != nil else { return }
        state = .unlocking
        error = nil
        biometricNotice = nil
        let outcome: BiometricUnlockOutcome
        do {
            outcome = try await session.unlockWithBiometrics()
        } catch let refusal as AutoFillRefusal {
            await session.lock()
            if !finished { state = .needsApp(refusal) }
            return
        } catch {
            // One outcome for every other failure, whatever it was.
            await session.lock()
            if !finished {
                dropBiometrics(.passwordNeeded)
                state = .locked
            }
            return
        }
        guard outcome == .unlocked else {
            await session.lock()
            if !finished {
                if outcome != .cancelled { dropBiometrics(BiometricNotice.of(outcome)) }
                state = .locked
            }
            return
        }
        if finished {
            await session.lock()
            return
        }
        await afterUnlock()
    }

    private func dropBiometrics(_ notice: BiometricNotice?) {
        unlockMethods = [.password]
        biometricNotice = notice
    }

    /// Unlocks with the typed password; the field is emptied first so it never lingers.
    public func unlock() async {
        guard case .locked = state, !finished, !throttle.isThrottled else { return }
        let secret = SecretBytes(utf8: password)
        password = ""
        state = .unlocking
        error = nil
        do {
            try await session.unlock(password: secret)
        } catch UrkeyError.throttled(let seconds) {
            // Nothing was tried against the password (ADR 0025).
            if !finished {
                state = .locked
                throttle.start(seconds: seconds)
            }
            return
        } catch let refusal as AutoFillRefusal {
            await session.lock()
            if !finished { state = .needsApp(refusal) }
            return
        } catch {
            // One message for every failure: it never says which input was wrong (crypto §10).
            await session.lock()
            if !finished {
                self.error = .couldNotUnlock
                state = .locked
                await throttle.refresh()
                if throttle.isThrottled { self.error = nil }
            }
            return
        }
        // The sheet can be closed while the key derivation runs: nothing may continue then.
        if finished {
            await session.lock()
            return
        }
        await afterUnlock()
    }

    private func afterUnlock() async {
        guard !finished else { return }
        do {
            let found = try await session.matches(for: request.services, oneTimeCodeOnly: oneTimeCodeOnly)
            if finished { await session.lock(); return }
            matching = found
            state = .choosing(found, showAll: false)
            if let recordId = request.quickFillId {
                // The user already picked the login in the keyboard bar (Quick fill). It is filled
                // only if it is one of the logins for the requested sites; otherwise it asks first.
                if found.contains(where: { $0.id == recordId }) {
                    _ = await fill(recordId)
                } else {
                    await askAboutMismatch(recordId)
                }
            }
        } catch {
            if finished { await session.lock(); return }
            matching = []
            self.error = .invalid("unexpected")
            state = .choosing([], showAll: false)
        }
    }

    /// A Quick fill item that does not belong to the requested sites waits for confirmation.
    private func askAboutMismatch(_ recordId: String) async {
        guard let all = try? await session.allLogins(query: "", oneTimeCodeOnly: oneTimeCodeOnly), !finished else {
            if finished { await session.lock() }
            return
        }
        if let choice = all.first(where: { $0.id == recordId }) { pendingMismatch = choice }
    }

    /// The user tapped a login. A login that does not match the site first asks for confirmation.
    public func pick(_ choice: AutoFillChoice) async {
        guard case .choosing = state, !finished else { return }
        if matching.contains(where: { $0.id == choice.id }) {
            _ = await fill(choice.id)
        } else {
            pendingMismatch = choice
        }
    }

    public func confirmMismatch() async {
        guard let pick = pendingMismatch else { return }
        pendingMismatch = nil
        _ = await fill(pick.id)
    }

    public func dismissMismatch() { pendingMismatch = nil }

    /// "Show all logins": a user-initiated search over every login. Nothing is listed before this.
    public func showAllLogins() async { await search() }

    /// Refreshes the "Show all logins" list for the current `query`.
    public func search() async {
        guard case .choosing = state, !finished else { return }
        do {
            let all = try await session.allLogins(query: query, oneTimeCodeOnly: oneTimeCodeOnly)
            let matchingIds = Set(matching.map(\.id))
            state = .choosing(
                all.map { var c = $0; c.matches = matchingIds.contains(c.id); return c }, showAll: true)
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    /// Back from "Show all logins" to the matches.
    public func showMatches() {
        guard case .choosing = state else { return }
        query = ""
        state = .choosing(matching, showAll: false)
    }

    /// Cancel button, a swipe down, or the view going away.
    public func cancel() async { await finish(.cancelled) }

    /// The controller starts another request: lock this one without answering the system.
    public func abandon() async { await finish(.abandoned) }

    // MARK: finishing

    private enum Exit {
        case password(AutoFillCredential)
        case code(String)
        case cancelled
        /// Replaced by a newer request: lock, and tell the system nothing (it is the new request's turn).
        case abandoned
    }

    /// Returns `true` when the request was completed.
    private func fill(_ id: String) async -> Bool {
        guard !finished else { return false }
        do {
            let exit: Exit =
                oneTimeCodeOnly ? .code(try await session.oneTimeCode(id)) : .password(try await session.credential(id))
            if finished { return false }   // closed while the value was read: `finish` already locked
            await finish(exit)
            return true
        } catch {
            self.error = .invalid("unexpected")
            return false
        }
    }

    /// The only exit. Locks first, then tells the system, once.
    private func finish(_ exit: Exit) async {
        guard !finished else { return }
        finished = true
        throttle.stop()
        await session.lock()
        password = ""
        query = ""
        pendingMismatch = nil
        matching = []
        state = .done
        switch exit {
        case .password(let credential): completion?.fill(username: credential.username, password: credential.password)
        case .code(let code): completion?.fill(oneTimeCode: code)
        case .cancelled: completion?.cancel()
        case .abandoned: break
        }
    }
}
