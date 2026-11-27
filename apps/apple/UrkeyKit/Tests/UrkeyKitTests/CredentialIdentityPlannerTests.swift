import Testing
@testable import UrkeyKit

// ios-app.md §6.7, R-IOS-4: the planner only sees CredentialIdentity (id, hosts, username) and
// only emits host, username and item id. No password, TOTP secret, title or notes can reach it.

private func identity(_ id: String, _ hosts: [String], _ user: String) -> CredentialIdentity {
    CredentialIdentity(id: id, hosts: hosts, username: user)
}

@Suite struct CredentialIdentityPlannerTests {
    @Test func oneEntryPerHost() {
        let plan = CredentialIdentityPlanner.plan([identity("a", ["example.com", "login.example.org"], "alice")])
        #expect(plan == [
            PlannedIdentity(host: "example.com", username: "alice", recordIdentifier: "a"),
            PlannedIdentity(host: "login.example.org", username: "alice", recordIdentifier: "a"),
        ])
    }

    @Test func skipsMissingUsernameAndHost() {
        let plan = CredentialIdentityPlanner.plan([
            identity("a", ["example.com"], ""), identity("b", ["example.com"], "  "), identity("c", [" ", ""], "bob"),
            identity("d", [], "carol"),
        ])
        #expect(plan.isEmpty)
    }

    @Test func dedupesSameHostAndUsernameKeepingTheFirst() {
        let plan = CredentialIdentityPlanner.plan([
            identity("a", ["Example.com"], "alice"), identity("b", ["example.com"], "alice"),
            identity("c", ["example.com"], "bob"), identity("d", ["example.com", "example.com"], "bob"),
        ])
        #expect(plan.map(\.recordIdentifier) == ["a", "c"])
        #expect(plan.first?.host == "example.com")
    }

    @Test func capsTheList() {
        let many = (0..<50).map { identity("id\($0)", ["h\($0).example"], "u") }
        #expect(CredentialIdentityPlanner.plan(many, limit: 10).count == 10)
        #expect(CredentialIdentityPlanner.plan(many, limit: 10).last?.recordIdentifier == "id9")
        let huge = (0..<(CredentialIdentityPlanner.maxIdentities + 5)).map { identity("i\($0)", ["h\($0).example"], "u") }
        #expect(CredentialIdentityPlanner.plan(huge).count == CredentialIdentityPlanner.maxIdentities)
    }

    @Test func plannedIdentityHoldsOnlySiteUserAndId() {
        let labels = Mirror(reflecting: PlannedIdentity(host: "h", username: "u", recordIdentifier: "i")).children.compactMap(\.label)
        #expect(labels == ["host", "username", "recordIdentifier"])
    }
}
