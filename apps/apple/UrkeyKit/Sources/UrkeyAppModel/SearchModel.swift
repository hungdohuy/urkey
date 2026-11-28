import Foundation
import Observation
import UrkeyKit

/// The Search tab (native-ui-refresh.md §5.3): a search over every item of the vault, whatever the
/// Vault tab's category filter. It has its own query, so the Vault list is never filtered by it, and
/// the query is memory only (no history is kept). Opening a result goes through the vault's single
/// open-item slot, so at most one decrypted item exists across tabs; `closeItem()` (the view calls it
/// when the tab is left) and `discard()` (on lock) drop it.
@MainActor
@Observable
public final class SearchModel {
    /// The text in the search field. Set by the view; `refresh()` follows it.
    public var query = ""
    /// Matches of the last `refresh()`, sorted by title. Empty when there is no query.
    public private(set) var results: [ItemSummary] = []
    public private(set) var error: UrkeyError?

    private unowned let vault: VaultModel
    private let data: any VaultData
    private var generation = 0

    init(vault: VaultModel, data: any VaultData) {
        self.vault = vault
        self.data = data
    }

    /// `true` when the query has something to look for (a blank query shows the prompt, not "no results").
    public var hasQuery: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Runs the search for the current `query` against the vault's current items. A run that was
    /// overtaken by a newer one (or by `discard()`) never writes its result.
    public func refresh() async {
        generation += 1
        let mine = generation
        guard hasQuery else {
            results = []
            error = nil
            return
        }
        do {
            let ids = Set(try await data.search(query))
            guard mine == generation else { return }
            results = vault.items.filter { ids.contains($0.id) }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            error = nil
        } catch let failure as UrkeyError {
            guard mine == generation else { return }
            results = []
            error = failure
        } catch {
            guard mine == generation else { return }
            results = []
            self.error = .invalid("unexpected")
        }
    }

    /// Opens a result as the vault's one open item.
    public func open(_ id: String) async { await vault.select(id) }

    /// Closes the open item and any editor (the tab was left, or the user went back).
    public func closeItem() {
        vault.closeEditor()
        vault.closeDetail()
    }

    /// Forgets the query and the results (the vault locked).
    func discard() {
        generation += 1
        query = ""
        results = []
        error = nil
    }
}
