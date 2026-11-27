import Foundation
import Observation
import UrkeyKit

/// Quick fill (ios-app.md §6.7): keeps the system identity store equal to the vault while the user
/// has it on, and empties it in every other case. Operations run one after another, and a removal
/// cancels any refresh that was queued or is between reading and writing, so a turn-off,
/// sign-out, revocation or recovery can never be followed by a stale write.
@MainActor
@Observable
public final class QuickFillCoordinator {
    /// The system's view of UrKey as a provider, as last asked.
    public private(set) var providerState: IdentityStoreState = .unknown
    /// The last write or removal failed (shown as a short note; never blocks anything).
    public private(set) var lastOperationFailed = false
    /// How many identities were last registered.
    public private(set) var registeredCount = 0

    private let store: any CredentialIdentityStoring
    private let settings: any SettingsStore
    private let source: @Sendable () async throws -> [CredentialIdentity]
    private var generation = 0
    private var tail: Task<Void, Never>?
    private var removalPending = false
    private var lastWritten: [PlannedIdentity]?

    public init(
        store: any CredentialIdentityStoring, settings: any SettingsStore,
        source: @escaping @Sendable () async throws -> [CredentialIdentity]
    ) {
        self.store = store
        self.settings = settings
        self.source = source
    }

    public var isOn: Bool { settings.autoFillQuickFill }

    /// Asks the system whether UrKey is enabled as a provider; if it is not, nothing may stay registered.
    public func refreshStatus() async {
        let state = await store.state()
        providerState = state
        if state == .disabled { removeAll() }
    }

    /// Settings toggle.
    public func setOn(_ on: Bool) async {
        settings.autoFillQuickFill = on
        if on { await refresh() } else { removeAll(); await waitForIdle() }
    }

    /// After unlock, sync and edit: writes the list, when Quick fill is on and the system allows it.
    /// A failure is recorded, not thrown: unlocking and syncing never depend on this.
    public func refresh() async {
        let mine = generation
        enqueue { [self] in
            if removalPending { await performRemoval() }
            guard isOn, mine == generation else { return }
            let state = await store.state()
            providerState = state
            guard state != .disabled else { return removeAllLocked() }
            let identities: [CredentialIdentity]
            do { identities = try await source() } catch { return }
            // Removed, turned off or signed out while the list was read.
            guard isOn, mine == generation else { return }
            let planned = CredentialIdentityPlanner.plan(identities)
            if planned == lastWritten && !lastOperationFailed { return }
            do {
                try await store.replaceAll(planned)
                lastWritten = planned
                registeredCount = planned.count
                lastOperationFailed = false
            } catch {
                lastOperationFailed = true
            }
        }
        await waitForIdle()
    }

    /// Empties the system store whatever the setting says (sign-out, revocation, account removal,
    /// recovery, Quick fill turned off). Bumps the generation at once so queued writes are dropped.
    public func removeAll() {
        removeAllLocked()
    }

    public func waitForIdle() async { await tail?.value }

    private func removeAllLocked() {
        generation += 1
        lastWritten = nil
        registeredCount = 0
        removalPending = true
        enqueue { [self] in await performRemoval() }
    }

    private func performRemoval() async {
        do {
            try await store.removeAll()
            removalPending = false
            lastOperationFailed = false
        } catch {
            lastOperationFailed = true   // retried by the next refresh
        }
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = tail
        tail = Task { @MainActor in
            await previous?.value
            await work()
        }
    }
}
