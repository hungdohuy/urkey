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

    var services: [AutoFillService] {
        switch self {
        case .passwords(let s), .oneTimeCodes(let s), .quickFill(_, let s): s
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

/// The unlock methods the extension offers. Face ID (ADR 0021) adds a case in N5.
public enum AutoFillUnlockMethod: Sendable, Equatable {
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
    public let unlockMethods: [AutoFillUnlockMethod] = [.password]

    public let request: AutoFillRequest
    private let session: any AutoFillProviding
    private weak var completion: (any AutoFillCompletion)?
    private var finished = false

    public init(request: AutoFillRequest, session: any AutoFillProviding, completion: any AutoFillCompletion) {
        self.request = request
        self.session = session
        self.completion = completion
    }

    private var oneTimeCodeOnly: Bool {
        if case .oneTimeCodes = request { return true }
        return false
    }

    /// The site the request is about, for the texts ("No saved login for example.net").
    public var requestedHost: String { request.services.first?.host ?? "" }

    /// "This login is for github.com, not example.net. Fill anyway?" while a mismatch waits.
    public var mismatchPrompt: String? {
        guard let pick = pendingMismatch else { return nil }
        let own = pick.host.isEmpty ? "no website" : pick.host
        let wanted = requestedHost.isEmpty ? "this site" : requestedHost
        return "This login is for \(own), not \(wanted). Fill anyway?"
    }

    // MARK: flow

    /// First step: nothing is unlocked, so only the profile and the Keychain are looked at.
    public func start() async {
        guard case .checking = state, !finished else { return }
        if let refusal = await session.check() {
            state = .needsApp(refusal)
        } else {
            state = .locked
        }
    }

    /// Unlocks with the typed password; the field is emptied first so it never lingers.
    public func unlock() async {
        guard case .locked = state, !finished else { return }
        let secret = SecretBytes(utf8: password)
        password = ""
        state = .unlocking
        error = nil
        do {
            try await session.unlock(password: secret)
        } catch let refusal as AutoFillRefusal {
            await session.lock()
            state = .needsApp(refusal)
            return
        } catch {
            // One message for every failure: it never says which input was wrong (crypto §10).
            await session.lock()
            self.error = .couldNotUnlock
            state = .locked
            return
        }
        await afterUnlock()
    }

    private func afterUnlock() async {
        if case .quickFill(let recordId, _) = request {
            // The user already picked the login in the keyboard bar (Quick fill).
            if await fill(recordId) { return }
        }
        do {
            matching = try await session.matches(for: request.services, oneTimeCodeOnly: oneTimeCodeOnly)
            state = .choosing(matching, showAll: false)
        } catch {
            matching = []
            self.error = .invalid("unexpected")
            state = .choosing([], showAll: false)
        }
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

    // MARK: finishing

    private enum Exit {
        case password(AutoFillCredential)
        case code(String)
        case cancelled
    }

    /// Returns `true` when the request was completed.
    private func fill(_ id: String) async -> Bool {
        do {
            let exit: Exit =
                oneTimeCodeOnly ? .code(try await session.oneTimeCode(id)) : .password(try await session.credential(id))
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
        }
    }
}
