import Foundation

/// What one sync cycle found. The engine persists nothing itself: `VaultSession` applies this
/// (updates the profile, handles a keyset change), so the loop stays free of storage rules.
public struct SyncReport: Sendable, Equatable {
    public var counts: SyncCounts
    /// The account state, when the feed carried security events (a password, Secret Key or
    /// Recovery Key changed elsewhere, sync.md §8.2).
    public var refreshedAccount: JSONValue?
    /// Another device rotated the vault key (sync.md §8.4): the account state to rebase onto.
    public var keysetChange: JSONValue?
    /// A `secret_key_rotated` event arrived: this device must be given the new Secret Key.
    public var secretKeyRotated: Bool
}

/// The sync loop of sync.md §10 and design §4.6.
///
/// One cycle: ensure a session, pull everything, push the outbox, pull again. A second request
/// while a cycle runs is coalesced into one more cycle afterwards (`runAgain`). After every
/// `await` the engine compares the core's lock epoch and stops if the vault was locked meanwhile,
/// so a late network answer is never applied to a locked core (design §1.2).
public actor SyncEngine {
    private let core: CoreActor
    private let session: SessionManager
    private let deviceId: String
    private var isSyncing = false
    private var runAgain = false

    /// Pages per pull and mutations per push cycle are bounded so a broken server cannot loop us.
    static let pageLimit = 500
    static let maxPushRounds = 50

    public init(core: CoreActor, session: SessionManager, deviceId: String) {
        self.core = core
        self.session = session
        self.deviceId = deviceId
    }

    /// Whether a cycle is running right now.
    public var syncing: Bool { isSyncing }

    /// Runs a cycle, or, if one is running, asks it to run once more and returns `nil`.
    public func run() async throws -> SyncReport? {
        if isSyncing {
            runAgain = true
            return nil
        }
        isSyncing = true
        defer { isSyncing = false }
        var report: SyncReport
        repeat {
            runAgain = false
            report = try await cycle()
            if report.keysetChange != nil { break }   // the vault locks; nothing more to do
        } while runAgain
        return report
    }

    /// Pulls every page without pushing: used after unlocking onto a new vault key (design §4.7).
    func pullOnly() async throws -> SyncReport {
        let epoch = await core.lockEpoch
        let pulled = try await pullAll(epoch: epoch)
        return SyncReport(
            counts: try await core.status(), refreshedAccount: pulled.account, keysetChange: pulled.keysetChange,
            secretKeyRotated: pulled.secretKeyRotated)
    }

    // MARK: one cycle

    private func cycle() async throws -> SyncReport {
        let epoch = await core.lockEpoch
        try await session.ensureSession()
        try await check(epoch)

        var refreshed: JSONValue?
        var rotated = false

        let first = try await pullAll(epoch: epoch)
        refreshed = first.account ?? refreshed
        rotated = rotated || first.secretKeyRotated
        if let change = first.keysetChange { return try await keysChanged(change, epoch: epoch) }

        for _ in 0..<Self.maxPushRounds {
            guard let request = try await core.preparePush() else { break }
            let response = try await session.send("POST", "/v1/sync/push", body: request)
            try await check(epoch)
            let pushed = try await core.applyPush(request: request, response: response)
            if pushed.keysetChanged {
                let account = try await fetchAccount(epoch: epoch)
                return try await keysChanged(account, epoch: epoch)
            }
        }

        let second = try await pullAll(epoch: epoch)
        refreshed = second.account ?? refreshed
        rotated = rotated || second.secretKeyRotated
        if let change = second.keysetChange { return try await keysChanged(change, epoch: epoch) }

        return SyncReport(
            counts: try await core.status(), refreshedAccount: refreshed, keysetChange: nil, secretKeyRotated: rotated)
    }

    private func keysChanged(_ account: JSONValue, epoch: UInt64) async throws -> SyncReport {
        SyncReport(counts: try await core.status(), refreshedAccount: nil, keysetChange: account, secretKeyRotated: false)
    }

    private struct Pulled {
        var account: JSONValue?
        var keysetChange: JSONValue?
        var secretKeyRotated = false
    }

    /// Pulls pages until `done` (or a rollback warning). A `410 resync_required` starts a full
    /// resync. If the feed carried events, fetches the account state (sync.md §8.2).
    private func pullAll(epoch: UInt64) async throws -> Pulled {
        var sawEvents = false
        let seenBefore = try await core.events().map(\.seq).max() ?? 0
        while true {
            let cursor = try await core.cursor()
            let page: Data
            do {
                page = try await session.send("GET", "/v1/sync/changes?since=\(cursor)&limit=\(Self.pageLimit)")
            } catch UrkeyError.server(status: 410, code: _) {
                try await check(epoch)
                try await core.beginResync()
                continue
            }
            try await check(epoch)
            switch try await core.applyChanges(page) {
            case .keysetChanged:
                return Pulled(keysetChange: try await fetchAccount(epoch: epoch))
            case .applied(let report):
                if report.events > 0 { sawEvents = true }
                if report.done || report.rollback { break } else { continue }
            }
            break
        }
        guard sawEvents else { return Pulled() }
        let account = try await fetchAccount(epoch: epoch)
        return Pulled(account: account, secretKeyRotated: try await rotatedSinceEnrollment(seenBefore: seenBefore))
    }

    /// Whether a `secret_key_rotated` event arrived that this device's Secret Key predates.
    ///
    /// A device signs in with the current Secret Key, so rotations from before its own
    /// `device_enrolled` event are history it must not act on: a new device pulls the whole feed.
    /// Without an enrolment event of its own (for example after a server restore) only events new
    /// in this pull count.
    private func rotatedSinceEnrollment(seenBefore: UInt64) async throws -> Bool {
        let events = try await core.events()
        let enrolled = events.filter { $0.event.kind == "device_enrolled" && $0.event.deviceId == deviceId }
            .map(\.seq).max()
        return events.contains {
            $0.event.kind == "secret_key_rotated" && $0.seq > seenBefore && $0.seq > (enrolled ?? 0)
        }
    }

    private func fetchAccount(epoch: UInt64) async throws -> JSONValue {
        let account = try await VaultSession.fetchAccount(session)
        try await check(epoch)
        return account
    }

    /// Stops the cycle if the vault was locked while it waited for the network.
    private func check(_ epoch: UInt64) async throws {
        if await core.lockEpoch != epoch { throw UrkeyError.locked }
    }
}
