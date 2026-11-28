#if os(iOS)
import SwiftUI
import UrkeyAppModel

/// The Generator tab (native-ui-refresh.md §5.4): the generator form standalone, with Copy as the one
/// prominent action. The value lives in this view's model only and is dropped when the tab is left;
/// a lock drops the whole tab view.
struct GeneratorTab: View {
    @Bindable var vault: VaultModel
    @State private var model: GeneratorModel

    init(vault: VaultModel) {
        self.vault = vault
        _model = State(initialValue: vault.generatorModel())
    }

    var body: some View {
        NavigationStack {
            GeneratorView(model: model, showsArt: true)
                .navigationTitle("Generator")
                .navigationBarTitleDisplayMode(.inline)
                .accessibilityIdentifier("generator.tab.root")
        }
        .onDisappear { model.clear() }
        .onAppear { if model.value == nil { model.generate() } }
    }
}
#endif
