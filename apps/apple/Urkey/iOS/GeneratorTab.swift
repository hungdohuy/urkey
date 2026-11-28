#if os(iOS)
import SwiftUI
import UrkeyAppModel

/// The Generator tab: the same generator as the editor's, standalone, with Copy. The value lives in
/// this view's model only; leaving the app or locking drops it with the tab view.
struct GeneratorTab: View {
    @Bindable var vault: VaultModel
    @State private var model: GeneratorModel

    init(vault: VaultModel) {
        self.vault = vault
        _model = State(initialValue: vault.generatorModel())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                GeneratorView(model: model)
            }
            .navigationTitle("Generator")
            .accessibilityIdentifier("generator.tab.root")
        }
    }
}
#endif
