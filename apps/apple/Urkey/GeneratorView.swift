import SwiftUI
import UrkeyAppModel

/// The password generator (screens.md §3.11, native-ui-refresh.md §5.4): Random or Passphrase, with a live value and
/// strength. The iPhone has a grouped `Form`, which works at the largest Dynamic Type sizes. The Mac has one small panel
/// for all its places: the page in the window, the menu bar and the editor's popover. In the editor (`onUse` set) **Use**
/// is the one prominent action and Copy is an icon beside the value; on its own **Copy** is the prominent action.
/// Regenerate is always an icon beside the value.
struct GeneratorView: View {
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(ToastCenter.self) private var toast: ToastCenter?
    @Bindable var model: GeneratorModel
    var onUse: (() -> Void)?
    /// Copies in its own way and says so itself (the menu bar panel); otherwise the app's clipboard and a toast.
    var onCopy: (() -> Void)?
    /// The picture above the form of the iPhone's Generator tab.
    var showsArt = false

    var body: some View {
        Group {
            #if os(macOS)
            panel
            #else
            form
            #endif
        }
        .onChange(of: model.passwordOptions) { _, _ in model.generate() }
        .onChange(of: model.passphraseOptions) { _, _ in model.generate() }
        .onAppear { if model.value == nil { model.generate() } }
    }

    #if os(iOS)
    private var form: some View {
        Form {
            if showsArt {
                Section { Illustration(.generate, size: 88).frame(maxWidth: .infinity) }
                    .listRowBackground(Color.clear)
            }
            Section {
                GeneratorKindPicker(model: model)
            }

            Section {
                valueRow
                if let strength = model.strength, let bits = model.bits { strengthRow(strength, bits: bits) }
                if let error = model.error { Banner(kind: .error, text: error.message) }
                if let onUse {
                    Button("Use this password") { onUse() }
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
    }
    #else
    private var panel: some View {
        VStack(spacing: Theme.space3) {
            if onCopy == nil { GeneratorKindPicker(model: model) }   // the menu bar panel has it in its title line
            valueRow
            if let strength = model.strength, let bits = model.bits { strengthRow(strength, bits: bits) }
            if let error = model.error { Banner(kind: .error, text: error.message) }
            if let onUse {
                Button("Use this password") { onUse() }
                    .buttonStyle(CompactPrimaryButtonStyle())
                    .accessibilityIdentifier("generator.use")
            } else {
                copyButton(labelled: true).buttonStyle(CompactPrimaryButtonStyle())
            }
            // Two lines for both kinds, so nothing moves when the kind changes.
            VStack(alignment: .leading, spacing: Theme.space2) {
                switch model.kind {
                case .password:
                    amount("Length", lengthBinding, 8...64, "characters", id: "generator.length")
                    HStack(spacing: Theme.space3) {
                        Toggle("Digits", isOn: $model.passwordOptions.digits)
                        Toggle("Symbols", isOn: $model.passwordOptions.symbols)
                        Toggle("Avoid look-alikes", isOn: $model.passwordOptions.avoidLookalikes)
                            .help("Leaves out l, I, 1, O, 0 and o")
                            .accessibilityLabel("Avoid look-alike characters")
                    }
                case .passphrase:
                    amount("Words", wordsBinding, 4...10, "words", id: "generator.words")
                    Toggle("Capitalize", isOn: $model.passphraseOptions.capitalize)
                }
            }
            .toggleStyle(.checkbox).lineLimit(1)
            .padding(.top, Theme.space1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.regular)
        .padding(Theme.space3)
        .frame(width: onUse == nil ? nil : 320)
    }

    /// One line: the name, a slider, the number.
    private func amount(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ unit: String, id: String) -> some View {
        HStack(spacing: Theme.space3) {
            Text(title)
            // A `step` draws a mark for each of the 57 lengths, so the binding rounds and the keys move by one.
            Slider(value: value, in: range)
                .onKeyPress(.leftArrow) { move(value, by: -1, in: range); return .handled }
                .onKeyPress(.rightArrow) { move(value, by: 1, in: range); return .handled }
                .accessibilityLabel(title)
                .accessibilityValue("\(Int(value.wrappedValue)) \(unit)")
                .accessibilityAdjustableAction { move(value, by: $0 == .increment ? 1 : -1, in: range) }
                .accessibilityIdentifier(id)
            Text("\(Int(value.wrappedValue))").monospacedDigit().foregroundStyle(.secondary)
                .frame(minWidth: 18, alignment: .trailing)
        }
    }

    private func move(_ value: Binding<Double>, by step: Double, in range: ClosedRange<Double>) {
        value.wrappedValue = min(max(value.wrappedValue + step, range.lowerBound), range.upperBound)
    }

    private var wordsBinding: Binding<Double> {
        Binding(get: { Double(model.passphraseOptions.words) }, set: { model.passphraseOptions.words = Int($0.rounded()) })
    }
    #endif

    /// The value on the left; copy and make another as quiet icon buttons on the right.
    private var valueRow: some View {
        HStack(spacing: Theme.space2) {
            Text(model.value ?? " ")
                .textSelection(.enabled)
                #if os(macOS)
                // Room for two lines at any length, so the panel does not change size while the slider moves.
                .font(.system(size: 14, design: .monospaced))
                .lineLimit(2).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .leading)
                #else
                .font(.system(.title3, design: .monospaced))
                .lineLimit(3).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                #endif
                .accessibilityIdentifier("generator.value")
            if onUse != nil { copyButton(labelled: false) }
            Button { model.generate() } label: { Image(.refresh).touchTarget() }
                .help("Make another").accessibilityLabel("Make another")
                .accessibilityIdentifier("generator.regenerate")
        }
        .buttonStyle(.borderless)
    }

    /// One line: a thin meter, then the word and the bits. Never colour alone.
    private func strengthRow(_ strength: GeneratorModel.Strength, bits: Double) -> some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            #if os(macOS)
            Capsule().fill(.primary.opacity(0.1)).frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { Capsule().fill(color(for: strength)).frame(width: $0.size.width * min(bits, 128) / 128) }
                }
            #else
            ProgressView(value: min(bits, 128), total: 128)
                .tint(color(for: strength))
            #endif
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
            if let onCopy { return onCopy() }
            guard let app, let toast, let value = model.value else { return }
            let receipt = app.copyToClipboard(value, kind: .password)
            let noun = model.kind == .password ? "Password" : "Passphrase"
            toast.show("\(noun) copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
        }
        if labelled {
            Button(action: action) { Label("Copy", icon: .copy) }
                .disabled(model.value == nil).accessibilityIdentifier("generator.copy")
        } else {
            Button(action: action) { Image(.copy).touchTarget() }
                .help("Copy").accessibilityLabel("Copy")
                .disabled(model.value == nil).accessibilityIdentifier("generator.copy")
        }
    }

    private var lengthBinding: Binding<Double> {
        Binding(get: { Double(model.passwordOptions.length) }, set: { model.passwordOptions.length = Int($0.rounded()) })
    }
}

/// Random or Passphrase.
struct GeneratorKindPicker: View {
    @Bindable var model: GeneratorModel

    var body: some View {
        Picker("Kind", selection: $model.kind) {
            Text("Random").tag(GeneratorModel.Kind.password)
            Text("Passphrase").tag(GeneratorModel.Kind.passphrase)
        }
        .pickerStyle(.segmented).labelsHidden()
        .accessibilityIdentifier("generator.kind")
        .onChange(of: model.kind) { _, _ in model.generate() }
    }
}
