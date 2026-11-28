import SwiftUI
import UrkeyAppModel

/// The password generator (screens.md §3.11, native-ui-refresh.md §5.4): Random or Passphrase, with a
/// live value and strength. A grouped `Form`, so it reads the same as Settings and the editor, with no
/// fixed text widths: it works at the largest Dynamic Type sizes. In the editor's sheet or popover
/// (`onUse` set) **Use** is the one prominent action; in the Generator tab **Copy** is.
struct GeneratorView: View {
    @Environment(AppModel.self) private var app
    @Environment(ToastCenter.self) private var toast
    @Bindable var model: GeneratorModel
    var onUse: (() -> Void)?
    /// The picture above the form, for the standalone Generator tab (not the editor's sheet).
    var showsArt = false

    var body: some View {
        Form {
            if showsArt {
                Section { Illustration(.generate, size: 112).frame(maxWidth: .infinity) }
                    .listRowBackground(Color.clear)
            }
            Section {
                Picker("Kind", selection: $model.kind) {
                    Text("Random").tag(GeneratorModel.Kind.password)
                    Text("Passphrase").tag(GeneratorModel.Kind.passphrase)
                }
                .pickerStyle(.segmented).labelsHidden()
                .accessibilityIdentifier("generator.kind")
                .onChange(of: model.kind) { _, _ in model.generate() }
            }

            Section {
                if let value = model.value {
                    Text(value)
                        .font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("generator.value")
                    if let strength = model.strength, let bits = model.bits {
                        strengthRow(strength, bits: bits)
                    }
                }
                if let error = model.error { Banner(kind: .error, text: error.message) }
                actions
            } header: {
                Text(model.kind == .password ? "Password" : "Passphrase")
            }

            Section("Options") {
                switch model.kind {
                case .password:
                    VStack(alignment: .leading, spacing: Theme.space1) {
                        LabeledContent("Length") { Text("\(model.passwordOptions.length)").monospacedDigit() }
                        Slider(value: lengthBinding, in: 8...64, step: 1)
                            .accessibilityLabel("Length")
                            .accessibilityValue("\(model.passwordOptions.length) characters")
                            .accessibilityIdentifier("generator.length")
                    }
                    Toggle("Digits", isOn: $model.passwordOptions.digits)
                    Toggle("Symbols", isOn: $model.passwordOptions.symbols)
                    Toggle("Avoid look-alike characters", isOn: $model.passwordOptions.avoidLookalikes)
                case .passphrase:
                    Stepper(value: $model.passphraseOptions.words, in: 4...10) {
                        LabeledContent("Words") { Text("\(model.passphraseOptions.words)").monospacedDigit() }
                    }
                    Toggle("Capitalize", isOn: $model.passphraseOptions.capitalize)
                }
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
        // A popover has no height of its own: give the form one that shows the actions without scrolling.
        .frame(width: 340, height: 520)
        #endif
        .onChange(of: model.passwordOptions) { _, _ in model.generate() }
        .onChange(of: model.passphraseOptions) { _, _ in model.generate() }
        .onAppear { if model.value == nil { model.generate() } }
    }

    /// The strength as a word, a meter and the bits: never colour alone.
    private func strengthRow(_ strength: GeneratorModel.Strength, bits: Double) -> some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            LabeledContent("Strength") { Text(strength.label) }
            Gauge(value: min(bits, 128), in: 0...128) { Text("Strength") }
                .gaugeStyle(.linearCapacity)
                .labelsHidden()
                .tint(color(for: strength))
            Text("About \(bits.bitsText)").font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Strength")
        .accessibilityValue("\(strength.label), about \(bits.bitsText)")
        .accessibilityIdentifier("generator.strength")
    }

    private func color(for strength: GeneratorModel.Strength) -> Color {
        switch strength {
        case .weak: Theme.danger
        case .fair: Theme.warn
        case .strong: Theme.accent
        case .excellent: Theme.ok
        }
    }

    /// One button per row, each with its own style, so a tap can only reach the button it is on.
    @ViewBuilder private var actions: some View {
        if let onUse {
            Button("Use This Password") { onUse() }
                .primaryAction().listRowSeparator(.hidden)
                .accessibilityIdentifier("generator.use")
            copyButton.buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible).listRowSeparator(.hidden)
        } else {
            copyButton.primaryAction().listRowSeparator(.hidden)
        }
        Button { model.generate() } label: { Label("Regenerate", systemImage: "arrow.clockwise") }
            .buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible).listRowSeparator(.hidden)
            .accessibilityIdentifier("generator.regenerate")
    }

    private var copyButton: some View {
        Button {
            guard let value = model.value else { return }
            let receipt = app.copyToClipboard(value)
            let noun = model.kind == .password ? "Password" : "Passphrase"
            toast.show("\(noun) copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
        } label: { Label("Copy", systemImage: "doc.on.doc") }
            .disabled(model.value == nil)
            .accessibilityIdentifier("generator.copy")
    }

    private var lengthBinding: Binding<Double> {
        Binding(get: { Double(model.passwordOptions.length) }, set: { model.passwordOptions.length = Int($0) })
    }
}
