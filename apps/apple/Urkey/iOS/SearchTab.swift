#if os(iOS)
import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// What a search run depends on: the text and the vault's items (a sync can change them).
private struct SearchKey: Equatable {
    let query: String
    let items: [ItemSummary]
}

/// The Search tab (native-ui-refresh.md §5.3): search over every item, whatever the Vault tab's
/// category. With `.searchTabSelection` the field is focused as soon as the tab opens. The query lives
/// in `SearchModel` (memory only, no history) and a lock drops it. A result opens in this tab's own
/// stack; leaving the tab closes the item, so only one decrypted item exists across tabs.
struct SearchTab: View {
    @Bindable var vault: VaultModel
    @State private var model: SearchModel
    @State private var open: String?

    init(vault: VaultModel) {
        self.vault = vault
        _model = State(initialValue: vault.searchModel())
    }

    var body: some View {
        NavigationStack {
            List(model.results) { item in
                Button { open = item.id } label: { ItemRow(item: item) }
                    .buttonStyle(.plain).listRowBackground(Theme.surface1)
            }
            .listStyle(.insetGrouped).dialogPage()
            .accessibilityIdentifier("search.results")
            .overlay { placeholder }
            .navigationTitle("Search")
            .searchable(text: $model.query, prompt: "Search all items")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationDestination(item: $open) { _ in
                DetailPane(vault: vault)
                    .environment(\.popToList, { open = nil })
            }
        }
        // Re-runs when the query or the vault's items change; an overtaken run never writes its result.
        .task(id: SearchKey(query: model.query, items: vault.items)) { await model.refresh() }
        .onChange(of: open) { _, id in
            if let id { Task { await model.open(id) } } else { model.closeItem() }
        }
    }

    @ViewBuilder private var placeholder: some View {
        if !model.hasQuery {
            ContentUnavailableView {
                VStack(spacing: Theme.space3) {
                    Illustration(.searchStart)
                    Text("Search your vault").font(.title2.bold())
                }
            } description: {
                Text("Titles, usernames and websites across every item.")
            }
        } else if model.results.isEmpty {
            ContentUnavailableView {
                VStack(spacing: Theme.space3) {
                    Illustration(.noResults)
                    Text("No results").font(.title2.bold())
                        .accessibilityIdentifier("list.noResults")
                }
            } description: {
                Text("Nothing matches that search.")
            }
        }
    }
}
#endif
