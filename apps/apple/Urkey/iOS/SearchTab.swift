#if os(iOS)
import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// The Search tab (native-ui-refresh.md §5.3): search over every item, whatever the Vault tab's
/// category. The query is view state only: it is not stored, and a lock or a tab change drops it.
/// A result opens in this tab's own stack; leaving the tab closes the item (one decrypted item at a time).
private struct SearchKey: Equatable {
    let query: String
    let items: [ItemSummary]
}

struct SearchTab: View {
    @Bindable var vault: VaultModel
    @State private var query = ""
    @State private var results: [ItemSummary] = []
    @State private var open: String?

    var body: some View {
        NavigationStack {
            List(results) { item in
                Button { open = item.id } label: { ItemRow(item: item) }
                    .buttonStyle(.plain)
            }
            .accessibilityIdentifier("search.results")
            .overlay {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView("Search your vault", systemImage: "magnifyingglass")
                } else if results.isEmpty {
                    ContentUnavailableView {
                        Label("No results", systemImage: "magnifyingglass")
                            .accessibilityIdentifier("list.noResults")
                    } description: {
                        Text("Nothing matches that search.")
                    }
                }
            }
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Search all items")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationDestination(item: $open) { _ in
                DetailPane(vault: vault)
                    .environment(\.popToList, { open = nil })
            }
        }
        // Re-runs when the query or the vault's items change; a superseded run never writes its result.
        .task(id: SearchKey(query: query, items: vault.items)) {
            let found = try? await vault.searchAll(query)
            if !Task.isCancelled { results = found ?? [] }
        }
        .onChange(of: open) { _, id in
            if let id { Task { await vault.select(id) } } else {
                vault.closeEditor()
                vault.closeDetail()
            }
        }
    }
}
#endif
