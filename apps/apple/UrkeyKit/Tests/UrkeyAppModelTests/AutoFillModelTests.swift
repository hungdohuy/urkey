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

private final class FakeAutoFill: AutoFillProviding, @unchecked Sendable {
    let log: Log
    private let lock = NSLock()
    var refusal: AutoFillRefusal?
    var unlockFailure: (any Error)?
    var matching: [AutoFillChoice] = []
    var everything: [AutoFillChoice] = []
    var passwordsSeen: [String] = []

    init(log: Log) { self.log = log }

    func check() async -> AutoFillRefusal? { log.add("check"); return refusal }
    func unlock(password: SecretBytes) async throws {
        log.add("unlock")
        lock.withLock { passwordsSeen.append(password.withData { String(decoding: $0, as: UTF8.self) }) }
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
    #expect(log.events.last == "fill:user-gh:pw-gh" && !log.events.contains("matches"))
    #expect(index(log, "lock")! < index(log, "fill:")!)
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
