import SwiftUI
import UrkeyAppModel

/// The password generator (screens.md §3.11, native-ui-refresh.md §5.4): Random or Passphrase, with a
/// live value and strength. A grouped `Form`, so it reads the same as Settings and the editor, with no
/// fixed text widths: it works at the largest Dynamic Type sizes. In the editor's sheet or popover
/// (`onUse` set) **Use** is the one prominent action and Copy is an icon beside the value; in the Generator
/// tab **Copy** is the prominent action. Regenerate is always an icon beside the value.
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
                Section { Illustration(.generate, size: 88).frame(maxWidth: .infinity) }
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
                valueRow
                if let strength = model.strength, let bits = model.bits { strengthRow(strength, bits: bits) }
                if let error = model.error { Banner(kind: .error, text: error.message) }
                if let onUse {
                    Button("Use This Password") { onUse() }
                        .primaryAction().listRowSeparator(.hidden)
                        .accessibilityIdentifier("generator.use")
                } else {
                    copyButton(labelled: true).primaryAction().listRowSeparator(.hidden)
                }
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
        .frame(width: 340, height: 440)
        #endif
        .onChange(of: model.passwordOptions) { _, _ in model.generate() }
        .onChange(of: model.passphraseOptions) { _, _ in model.generate() }
        .onAppear { if model.value == nil { model.generate() } }
    }

    /// The value on the left; copy and regenerate as quiet icon buttons on the right.
    private var valueRow: some View {
        HStack(spacing: Theme.space2) {
            Text(model.value ?? " ")
                .font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                .lineLimit(3).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("generator.value")
            if onUse != nil { copyButton(labelled: false) }
            Button { model.generate() } label: { Image(systemName: "arrow.clockwise").touchTarget() }
                .help("Regenerate").accessibilityLabel("Regenerate")
                .accessibilityIdentifier("generator.regenerate")
        }
        .buttonStyle(.borderless)
    }

    /// One line: a thin meter, then the word and the bits. Never colour alone.
    private func strengthRow(_ strength: GeneratorModel.Strength, bits: Double) -> some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            ProgressView(value: min(bits, 128), total: 128)
                .tint(color(for: strength))
            HStack {
                Text(strength.label).font(.footnote.weight(.semibold))
                Spacer()
                Text("About \(bits.bitsText)").font(.footnote).foregroundStyle(.secondary)
            }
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
        case .strong, .excellent: Theme.accent
        }
    }

    @ViewBuilder private func copyButton(labelled: Bool) -> some View {
        let action = {
            guard let value = model.value else { return }
            let receipt = app.copyToClipboard(value, kind: .password)
            let noun = model.kind == .password ? "Password" : "Passphrase"
            toast.show("\(noun) copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
        }
        if labelled {
            Button(action: action) { Label("Copy", systemImage: "doc.on.doc") }
                .disabled(model.value == nil).accessibilityIdentifier("generator.copy")
        } else {
            Button(action: action) { Image(systemName: "doc.on.doc").touchTarget() }
                .help("Copy").accessibilityLabel("Copy")
                .disabled(model.value == nil).accessibilityIdentifier("generator.copy")
        }
    }

    private var lengthBinding: Binding<Double> {
        Binding(get: { Double(model.passwordOptions.length) }, set: { model.passwordOptions.length = Int($0) })
    }
}
