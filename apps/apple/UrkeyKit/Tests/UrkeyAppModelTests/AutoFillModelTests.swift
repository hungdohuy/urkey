import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// AutoFillModel (ios-app.md §6.1, §6.4, §6.8, §7.3) against a scripted session. No crypto, no UI.

/// Everything the session and the completion are asked, in order, so a test can check that the
/// session was locked before the system heard anything.
private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    /// The model holds its completion weakly, so the log keeps it alive for the test.
    var keep: AnyObject?
    func add(_ item: String) { lock.withLock { items.append(item) } }
    var events: [String] { lock.withLock { items } }
}

/// Holds a call until `open()`; `waitEntered()` returns once the call is waiting.
final class Gate: @unchecked Sendable {
    private let entered: AsyncStream<Void>
    private let enteredC: AsyncStream<Void>.Continuation
    private let release: AsyncStream<Void>
    private let releaseC: AsyncStream<Void>.Continuation
    init() {
        (entered, enteredC) = AsyncStream.makeStream()
        (release, releaseC) = AsyncStream.makeStream()
    }
    func pass() async {
        enteredC.yield()
        for await _ in release { break }
    }
    func waitEntered() async { for await _ in entered { break } }
    func open() { releaseC.yield() }
}

private final class FakeAutoFill: AutoFillProviding, @unchecked Sendable {
    let log: Log
    private let lock = NSLock()
    var refusal: AutoFillRefusal?
    var unlockFailure: (any Error)?
    var matching: [AutoFillChoice] = []
    var everything: [AutoFillChoice] = []
    var passwordsSeen: [String] = []
    /// Suspends `unlock` (after it ran) until the test lets it go, like a slow key derivation.
    var unlockGate: Gate?

    init(log: Log) { self.log = log }

    var biometric: BiometricKind?
    var biometricOutcomes: [BiometricUnlockOutcome] = []
    var biometricFailure: (any Error)?
    var biometricGate: Gate?
    func biometricOption() async -> BiometricKind? { log.add("biometricOption"); return biometric }
    func unlockWithBiometrics() async throws -> BiometricUnlockOutcome {
        log.add("biometric")
        if let biometricGate { await biometricGate.pass() }
        if let biometricFailure { throw biometricFailure }
        return lock.withLock { biometricOutcomes.isEmpty ? .unlocked : biometricOutcomes.removeFirst() }
    }

    func check() async -> AutoFillRefusal? { log.add("check"); return refusal }
    func unlock(password: SecretBytes) async throws {
        log.add("unlock")
        lock.withLock { passwordsSeen.append(password.withData { String(decoding: $0, as: UTF8.self) }) }
        if let unlockGate { await unlockGate.pass() }
        if let unlockFailure { throw unlockFailure }
    }
    func matches(for services: [AutoFillService], oneTimeCodeOnly: Bool) async throws -> [AutoFillChoice] {
        log.add(oneTimeCodeOnly ? "matches-code" : "matches")
        return oneTimeCodeOnly ? matching.filter(\.hasTotp) : matching
    }
    func allLogins(query: String, oneTimeCodeOnly: Bool) async throws -> [AutoFillChoice] {
        log.add("all:\(query)")
        return everything.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
    }
    func credential(_ id: String) async throws -> AutoFillCredential {
        log.add("credential:\(id)")
        return AutoFillCredential(username: "user-\(id)", password: "pw-\(id)")
    }
    func oneTimeCode(_ id: String) async throws -> String { log.add("code:\(id)"); return "123456" }
    func lock() async { log.add("lock") }
}

@MainActor
private final class FakeCompletion: AutoFillCompletion {
    let log: Log
    init(log: Log) { self.log = log }
    func fill(username: String, password: String) { log.add("fill:\(username):\(password)") }
    func fill(oneTimeCode: String) { log.add("code-out:\(oneTimeCode)") }
    func cancel() { log.add("cancel") }
}

private let github = AutoFillChoice(id: "gh", title: "GitHub", username: "ann", host: "github.com", matches: true, hasTotp: true)
private let blog = AutoFillChoice(id: "blog", title: "Blog", username: "ann", host: "blog.github.com", matches: true)
private let bank = AutoFillChoice(id: "bank", title: "Bank", username: "ann", host: "bank.example", matches: false)
private let site = [AutoFillService(kind: .domain, value: "GitHub.com")]

@MainActor
private func make(
    _ request: AutoFillRequest = .passwords(services: site), configure: (FakeAutoFill) -> Void = { _ in }
) -> (AutoFillModel, FakeAutoFill, FakeCompletion, Log) {
    let log = Log()
    let session = FakeAutoFill(log: log)
    session.matching = [github, blog]
    session.everything = [blog, github, bank]
    configure(session)
    let completion = FakeCompletion(log: log)
    log.keep = completion
    return (AutoFillModel(request: request, session: session, completion: completion), session, completion, log)
}

/// The log index of `event`, or nil.
private func index(_ log: Log, _ prefix: String) -> Int? { log.events.firstIndex { $0.hasPrefix(prefix) } }

// MARK: states

@Test @MainActor func aReadyProfileAsksForThePassword() async {
    let (model, _, _, _) = make()
    #expect(model.state == .checking)
    await model.start()
    #expect(model.state == .locked)
    #expect(model.requestedHost == "github.com")
}

@Test @MainActor func everyRefusalShowsItsStateAndOnlyCancelLeaves() async {
    for refusal in [AutoFillRefusal.notSetUp, .revoked, .needsSecretKey, .vaultKeyChanged, .needsFirstSync, .lowMemory] {
        let (model, _, _, log) = make { $0.refusal = refusal }
        await model.start()
        #expect(model.state == .needsApp(refusal))
        #expect(!log.events.contains("unlock"))
        await model.unlock()   // no password field is shown, and a stray call does nothing
        #expect(model.state == .needsApp(refusal))
        await model.cancel()
        #expect(Array(log.events.suffix(2)) == ["lock", "cancel"])
    }
}

@Test @MainActor func aRefusalFoundWhileUnlockingBecomesTheSameState() async {
    let (model, _, _, log) = make { $0.unlockFailure = AutoFillRefusal.lowMemory }
    await model.start()
    model.password = "test-only"
    await model.unlock()
    #expect(model.state == .needsApp(.lowMemory))
    #expect(log.events.contains("lock"))
}

// MARK: unlock

@Test @MainActor func aWrongPasswordKeepsTheModelLockedWithOneUniformError() async {
    // Whatever the session throws, the model shows the same error: it never says which input was wrong.
    var seen: [UrkeyError?] = []
    for failure in [UrkeyError.couldNotUnlock, .secretKeyMissing, .invalid("secret key"), .locked] as [any Error] {
        let (model, _, _, log) = make { $0.unlockFailure = failure }
        await model.start()
        model.password = "wrong password"
        await model.unlock()
        #expect(model.state == .locked)
        #expect(model.password == "")
        seen.append(model.error)
        #expect(!log.events.contains("matches"))
        #expect(!log.events.contains { $0.hasPrefix("credential") })
    }
    #expect(seen.allSatisfy { $0 == .couldNotUnlock })
}

@Test @MainActor func thePasswordFieldIsEmptiedAtOnceAndTheSessionGetsIt() async {
    let (model, session, _, _) = make()
    await model.start()
    model.password = "test-only master password"
    await model.unlock()
    #expect(model.password == "")
    #expect(session.passwordsSeen == ["test-only master password"])
}

// MARK: choosing

@Test @MainActor func aMatchingPickFillsWithoutAskingAndLocksFirst() async {
    let (model, _, _, log) = make()
    await model.start()
    model.password = "test-only"
    await model.unlock()
    #expect(model.state == .choosing([github, blog], showAll: false))   // matches only, best first

    await model.pick(blog)
    #expect(model.state == .done)
    #expect(model.pendingMismatch == nil)
    let lock = index(log, "lock"), fill = index(log, "fill:")
    #expect(lock != nil && fill != nil && lock! < fill!)
    #expect(log.events.last == "fill:user-blog:pw-blog")
}

@Test @MainActor func showAllLoginsListsEveryLoginAndAMismatchNeedsAConfirmationNamingBothSites() async {
    let (model, _, _, log) = make()
    await model.start()
    model.password = "test-only"
    await model.unlock()

    await model.showAllLogins()
    #expect(model.state == .choosing([blog, github, bank], showAll: true))   // all of them; none claims to match but those that do
    #expect(log.events.contains("all:"))

    await model.pick(bank)
    #expect(model.mismatchPrompt == "This login is for bank.example, not github.com. Fill anyway?")
    #expect(model.state == .choosing([blog, github, bank], showAll: true))   // nothing filled yet
    #expect(!log.events.contains { $0.hasPrefix("fill:") })

    model.dismissMismatch()
    #expect(model.mismatchPrompt == nil)
    await model.pick(bank)
    await model.confirmMismatch()
    #expect(model.state == .done)
    #expect(log.events.last == "fill:user-bank:pw-bank")
}

@Test @MainActor func aMatchPickedInTheFullListFillsWithoutAConfirmation() async {
    let (model, _, _, log) = make()
    await model.start()
    model.password = "test-only"
    await model.unlock()
    await model.showAllLogins()
    await model.pick(github)
    #expect(model.state == .done && log.events.last == "fill:user-gh:pw-gh")
}

@Test @MainActor func searchFiltersTheFullListAndBackReturnsToTheMatches() async {
    let (model, _, _, _) = make()
    await model.start()
    model.password = "test-only"
    await model.unlock()
    model.query = "ban"
    await model.search()
    #expect(model.state == .choosing([bank], showAll: true))
    model.showMatches()
    #expect(model.state == .choosing([github, blog], showAll: false) && model.query == "")
}

@Test @MainActor func noMatchesStillOffersTheFullList() async {
    let (model, _, _, _) = make { $0.matching = [] }
    await model.start()
    model.password = "test-only"
    await model.unlock()
    #expect(model.state == .choosing([], showAll: false) && model.matching.isEmpty)
    await model.showAllLogins()
    guard case .choosing(let all, true) = model.state else { Issue.record("not showing all logins"); return }
    #expect(all.map(\.id) == ["blog", "gh", "bank"] && all.allSatisfy { !$0.matches })   // nothing matches the site
}

@Test @MainActor func aMismatchPromptWithoutALoginSiteOrRequestedSiteStillReads() async {
    let bare = AutoFillChoice(id: "x", title: "Wi-Fi", username: "", host: "", matches: false)
    let (model, _, _, _) = make(.passwords(services: [])) { $0.matching = []; $0.everything = [bare] }
    await model.start()
    model.password = "test-only"
    await model.unlock()
    await model.showAllLogins()
    await model.pick(bare)
    #expect(model.mismatchPrompt == "This login is for no website, not this site. Fill anyway?")
}

// MARK: one-time codes

@Test @MainActor func theOneTimeCodePathHandsOutOnlyTheCode() async {
    let (model, _, _, log) = make(.oneTimeCodes(services: site))
    await model.start()
    model.password = "test-only"
    await model.unlock()
    #expect(model.state == .choosing([github], showAll: false))   // only logins with a code
    await model.pick(github)
    #expect(log.events.last == "code-out:123456")
    #expect(!log.events.contains { $0.hasPrefix("fill:") || $0.hasPrefix("credential") })   // no password was read
    #expect(index(log, "lock")! < index(log, "code-out")!)
}

// MARK: quick fill

@Test @MainActor func quickFillFillsTheChosenItemRightAfterTheUnlock() async {
    let (model, _, _, log) = make(.quickFill(recordId: "gh", services: site))
    await model.start()
    #expect(model.state == .locked)
    model.password = "test-only"
    await model.unlock()
    #expect(model.state == .done)
    #expect(log.events.last == "fill:user-gh:pw-gh")
    #expect(index(log, "lock")! < index(log, "fill:")!)
}

@Test @MainActor func quickFillOfAnItemOutsideTheRequestedSitesAsksFirst() async {
    let (model, _, _, log) = make(.quickFill(recordId: "bank", services: site))
    await model.start()
    model.password = "test-only"
    await model.unlock()
    #expect(model.state == .choosing([github, blog], showAll: false))
    #expect(model.pendingMismatch == bank)
    #expect(model.mismatchPrompt == "This login is for bank.example, not github.com. Fill anyway?")
    #expect(!log.events.contains { $0.hasPrefix("fill:") || $0.hasPrefix("credential") })   // nothing revealed yet
    await model.confirmMismatch()
    #expect(model.state == .done)
    #expect(log.events.last == "fill:user-bank:pw-bank")
}

@Test @MainActor func quickFillOfAnUnknownItemJustShowsTheList() async {
    let (model, _, _, log) = make(.quickFill(recordId: "gone", services: site))
    await model.start()
    model.password = "test-only"
    await model.unlock()
    #expect(model.state == .choosing([github, blog], showAll: false) && model.pendingMismatch == nil)
    #expect(!log.events.contains { $0.hasPrefix("fill:") || $0.hasPrefix("credential") })
}

@Test @MainActor func aOneTimeCodeQuickFillAnswersWithTheCodeNeverThePassword() async {
    let (model, _, _, log) = make(.quickFillOneTimeCode(recordId: "gh", services: site))
    await model.start()
    model.password = "test-only"
    await model.unlock()
    #expect(model.state == .done)
    #expect(log.events.last == "code-out:123456")
    #expect(!log.events.contains { $0.hasPrefix("fill:") || $0.hasPrefix("credential") })
    // An item outside the requested sites asks first, and still answers with a code.
    let (other, _, _, log2) = make(.quickFillOneTimeCode(recordId: "bank", services: site))
    await other.start()
    other.password = "test-only"
    await other.unlock()
    #expect(other.pendingMismatch == bank && log2.events.last != "code-out:123456")
    await other.confirmMismatch()
    #expect(log2.events.last == "code-out:123456" && !log2.events.contains { $0.hasPrefix("credential") })
}

// MARK: closing during the unlock (security review)

@Test @MainActor func closingTheSheetDuringTheUnlockLocksAgainAndFillsNothing() async {
    for request in [AutoFillRequest.quickFill(recordId: "gh", services: site), .passwords(services: site)] {
        let gate = Gate()
        let (model, _, _, log) = make(request) { $0.unlockGate = gate }
        await model.start()
        model.password = "test-only"
        let unlocking = Task { await model.unlock() }
        await gate.waitEntered()   // the key derivation is running
        #expect(model.state == .unlocking)
        await model.cancel()       // the sheet is swiped away
        #expect(model.state == .done)
        gate.open()
        await unlocking.value
        #expect(model.state == .done)
        let events = log.events
        #expect(events.filter { $0 == "cancel" }.count == 1)
        #expect(!events.contains { $0.hasPrefix("fill:") || $0.hasPrefix("credential") || $0.hasPrefix("matches") || $0.hasPrefix("code") })
        #expect(events.last == "lock")   // locked once more after the unlock finished
    }
}

@Test @MainActor func aFailedUnlockAfterTheSheetClosedChangesNoState() async {
    let gate = Gate()
    let (model, _, _, log) = make { $0.unlockGate = gate; $0.unlockFailure = UrkeyError.locked }
    await model.start()
    model.password = "test-only"
    let unlocking = Task { await model.unlock() }
    await gate.waitEntered()
    await model.cancel()
    gate.open()
    await unlocking.value
    #expect(model.state == .done && model.error == nil)
    #expect(log.events.filter { $0 == "cancel" }.count == 1)
}

@Test @MainActor func aReplacedRequestIsLockedWithoutAnsweringTheSystem() async {
    let (model, _, _, log) = make()
    await model.start()
    await model.abandon()
    #expect(model.state == .done)
    #expect(log.events.contains("lock") && !log.events.contains("cancel"))
}

// MARK: the hosts in the prompt (security review)

@Test @MainActor func theMismatchPromptShowsBothHostsNormalisedAndTheirSites() async {
    let lookAlike = AutoFillChoice(
        id: "x", title: "Fake", username: "a", host: "\u{430}pple.com", matches: false)   // Cyrillic "а"
    let (model, _, _, _) = make(.passwords(services: [AutoFillService(kind: .url, value: "https://User:pw@WWW.Apple.com:8443/login")])) {
        $0.everything = [lookAlike]
    }
    await model.start()
    model.password = "test-only"
    await model.unlock()
    await model.showAllLogins()
    await model.pick(lookAlike)
    #expect(model.requestedHost == "www.apple.com")
    #expect(model.mismatchPrompt == "This login is for xn--pple-43d.com, not www.apple.com (site apple.com). Fill anyway?")
}

// MARK: exits

@Test @MainActor func everyExitLocksBeforeTellingTheSystem() async {
    // Cancel while locked, cancel while choosing, and a fill each end with lock then one completion.
    var cases: [(String, @MainActor (AutoFillModel) async -> Void)] = []
    cases.append(("cancel", { await $0.cancel() }))
    cases.append(("cancel", { m in
        m.password = "x"; await m.unlock(); await m.cancel()
    }))
    cases.append(("fill", { m in
        m.password = "x"; await m.unlock(); await m.pick(github)
    }))
    for (kind, run) in cases {
        let (model, _, _, log) = make()
        await model.start()
        await run(model)
        #expect(model.state == .done)
        let events = log.events
        let completion = events.firstIndex { $0 == "cancel" || $0.hasPrefix("fill:") }
        guard let completion else { Issue.record("no completion for \(kind): \(events)"); continue }
        #expect(events[completion].hasPrefix(kind))
        #expect(events[..<completion].contains("lock"))
        #expect(events.filter { $0 == "cancel" || $0.hasPrefix("fill:") }.count == 1)
        #expect(events.last == events[completion])   // nothing happens after the system was told
    }
}

@Test @MainActor func aSecondExitIsIgnored() async {
    let (model, _, _, log) = make()
    await model.start()
    model.password = "x"
    await model.unlock()
    await model.pick(github)
    await model.cancel()       // the view disappearing after the fill
    await model.pick(blog)
    #expect(log.events.filter { $0 == "cancel" || $0.hasPrefix("fill:") } == ["fill:user-gh:pw-gh"])
    #expect(log.events.filter { $0 == "lock" }.count == 1)
}

@Test @MainActor func finishingClearsWhatWasShown() async {
    let (model, _, _, _) = make()
    await model.start()
    model.password = "x"
    await model.unlock()
    await model.showAllLogins()
    await model.pick(bank)
    await model.cancel()
    #expect(model.state == .done && model.matching.isEmpty && model.pendingMismatch == nil && model.password == "")
}


// MARK: biometric unlock (biometric-unlock.md §5)

@Test @MainActor func withoutBiometricsOnlyThePasswordIsOffered() async {
    let (model, _, _, _) = make()
    await model.start()
    #expect(model.unlockMethods == [.password] && model.biometricKind == nil)
    await model.promptBiometricsOnce()   // nothing to prompt
    #expect(model.state == .locked)
}

@Test @MainActor func biometricsComeFirstAndThePasswordStaysBelow() async {
    let (model, _, _, _) = make { $0.biometric = .faceID }
    await model.start()
    #expect(model.unlockMethods == [.biometric(.faceID), .password] && model.biometricKind == .faceID)
    #expect(model.state == .locked)
}

@Test @MainActor func aBiometricUnlockFillsLikeAPasswordUnlockAndLocksFirst() async {
    let (model, _, _, log) = make { $0.biometric = .touchID }
    await model.start()
    await model.promptBiometricsOnce()
    #expect(model.state == .choosing([github, blog], showAll: false))
    #expect(!log.events.contains("unlock"))   // the password path was not used
    await model.pick(github)
    #expect(model.state == .done)
    let lockAt = index(log, "lock"), fillAt = index(log, "fill:")
    #expect(lockAt != nil && fillAt != nil && lockAt! < fillAt!)
}

@Test @MainActor func theSheetPromptsOnceAndACancelFallsBackToThePasswordWithoutAnError() async {
    let (model, _, _, log) = make { session in
        session.biometric = .faceID
        session.biometricOutcomes = [.cancelled]
    }
    await model.start()
    await model.promptBiometricsOnce()
    #expect(model.state == .locked && model.error == nil && model.biometricNotice == nil)
    #expect(model.unlockMethods == [.biometric(.faceID), .password])   // the button stays
    await model.promptBiometricsOnce()   // no second auto-prompt
    #expect(log.events.filter { $0 == "biometric" }.count == 1)

    await model.unlockWithBiometrics()   // by hand it works
    #expect(log.events.filter { $0 == "biometric" }.count == 2)
    #expect(model.state == .choosing([github, blog], showAll: false))
}

@Test @MainActor func aFailedBiometricUnlockDropsTheMethodAndTheTypedPasswordStillWorks() async {
    for (outcome, notice) in [
        (BiometricUnlockOutcome.passwordNeeded, BiometricNotice.passwordNeeded), (.biometryChanged, .biometryChanged),
        (.lockedOut, .lockedOut),
    ] {
        let (model, _, _, log) = make { session in
            session.biometric = .touchID
            session.biometricOutcomes = [outcome]
        }
        await model.start()
        await model.unlockWithBiometrics()
        #expect(model.state == .locked && model.error == nil && model.biometricNotice == notice)
        #expect(model.unlockMethods == [.password] && model.biometricKind == nil)
        #expect(Array(log.events.suffix(1)) == ["lock"])

        model.password = "test-only"
        await model.unlock()
        #expect(model.state == .choosing([github, blog], showAll: false))
    }
}

@Test @MainActor func anUnexpectedBiometricFailureIsTheSameOutcomeAsAFailedWrap() async {
    let (model, _, _, _) = make { session in
        session.biometric = .touchID
        session.biometricFailure = UrkeyError.invalid("anything at all")
    }
    await model.start()
    await model.unlockWithBiometrics()
    #expect(model.state == .locked && model.biometricNotice == .passwordNeeded && model.error == nil)
}

@Test @MainActor func aRefusalFoundDuringABiometricUnlockBecomesTheSameState() async {
    let (model, _, _, log) = make { session in
        session.biometric = .touchID
        session.biometricFailure = AutoFillRefusal.revoked
    }
    await model.start()
    await model.unlockWithBiometrics()
    #expect(model.state == .needsApp(.revoked) && log.events.contains("lock"))
}

@Test @MainActor func closingTheSheetDuringTheBiometricPromptDoesNotLeaveItUnlocked() async {
    let log = Log()
    let session = FakeAutoFill(log: log)
    session.matching = [github]
    session.biometric = .faceID
    let completion = FakeCompletion(log: log)
    log.keep = completion
    let model = AutoFillModel(request: .passwords(services: site), session: session, completion: completion)
    await model.start()
    let gate = Gate()
    session.biometricGate = gate
    let running = Task { await model.unlockWithBiometrics() }
    await gate.waitEntered()
    await model.cancel()   // the sheet was closed while the prompt was showing
    gate.open()
    await running.value
    #expect(model.state == .done)
    #expect(!log.events.contains { $0.hasPrefix("matches") || $0.hasPrefix("credential") })
    #expect(!log.events.contains { $0.hasPrefix("fill") })
    #expect(log.events.filter { $0 == "cancel" }.count == 1)
    #expect(log.events.last != nil && log.events.suffix(3).contains("lock"))
}
