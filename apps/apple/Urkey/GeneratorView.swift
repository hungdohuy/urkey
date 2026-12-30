import SwiftUI
import UrkeyAppModel

/// The password generator (screens.md §3.11, native-ui-refresh.md §5.4): Random or Passphrase, with a live value and
/// strength. On a page (the Mac window, and always on the iPhone) the value is large; the menu bar and the editor's popover
/// on the Mac are one small panel. In the editor (`onUse` set) **Use** is the one prominent action; on its own it is
/// **Copy**.
struct GeneratorView: View {
    @Environment(AppModel.self) private var app: AppModel?
    @State private var mark = CopyMark()
    #if os(iOS)
    @ScaledMetric(relativeTo: .title) private var valueHeight: CGFloat = 110
    #else
    private let valueHeight: CGFloat = 100
    #endif
    @Bindable var model: GeneratorModel
    var onUse: (() -> Void)?
    /// Copies in its own way (the menu bar panel); otherwise the app's clipboard. `copied` is then what it says about it.
    var onCopy: (() -> Void)?
    var copied: String?

    var body: some View {
        Group {
            #if os(macOS)
            panel
            #else
            ScrollView { panel.padding(Theme.space4).frame(maxWidth: 560).frame(maxWidth: .infinity) }.dialogPage()
            #endif
        }
        .onChange(of: model.passwordOptions) { _, _ in model.generate() }
        .onChange(of: model.passphraseOptions) { _, _ in model.generate() }
        .onAppear { if model.value == nil { model.generate() } }
    }

    /// A page has room: large value, floating pills. The menu bar and the popover are one small panel.
    private var isPage: Bool {
        #if os(macOS)
        onUse == nil && onCopy == nil
        #else
        true
        #endif
    }

    private var panel: some View {
        VStack(spacing: isPage ? Theme.space6 : Theme.space3) {
            if onCopy == nil { GeneratorKindPicker(model: model).frame(maxWidth: isPage ? 280 : nil) }   // the menu bar panel has it in its title line
            if isPage { pageValue } else { valueRow; strength }
            if let error = model.error { Banner(kind: .error, text: error.message) }
            if isPage {
                VStack(spacing: Theme.space3) {
                    HStack(spacing: Theme.space3) {
                        Button { model.generate() } label: { Label("Make another", icon: .refresh).labelStyle(.titleAndIcon) }
                            .secondaryAction()
                            .accessibilityIdentifier("generator.regenerate")
                        copyButton(labelled: true).labelStyle(.titleAndIcon)
                            .buttonStyle(PillButtonStyle(kind: onUse == nil ? .accent : .plain, height: mainHeight, wide: true))
                    }
                    if let onUse {
                        Button("Use this password") { onUse() }.primaryAction().accessibilityIdentifier("generator.use")
                    }
                }
            } else if let onUse {
                Button("Use this password") { onUse() }
                    .buttonStyle(PillButtonStyle(kind: .accent, height: 30, wide: true))
                    .accessibilityIdentifier("generator.use")
            } else {
                copyButton(labelled: true).labelStyle(.titleAndIcon).buttonStyle(PillButtonStyle(kind: .accent, height: 30, wide: true))
            }
            // Two lines for both kinds, so nothing moves when the kind changes.
            VStack(alignment: .leading, spacing: isPage ? Theme.space4 : Theme.space2) {
                switch model.kind {
                case .password:
                    amount("Length", lengthBinding, 8...64, "characters", id: "generator.length")
                    #if os(macOS)
                    HStack(spacing: Theme.space3) { switches }
                    #else
                    FlowLayout { switches }
                    #endif
                case .passphrase:
                    amount("Words", wordsBinding, 4...10, "words", id: "generator.words")
                    Toggle("Capitalize", isOn: $model.passphraseOptions.capitalize)
                }
            }
            .toggleStyle(CheckStyle(pill: isPage)).lineLimit(1)
            .padding(.top, isPage ? 0 : Theme.space1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.regular)
        .padding(isPage ? 0 : Theme.space3)
        .frame(width: isPage || onUse == nil ? nil : 320)
    }

    @ViewBuilder private var switches: some View {
        Toggle("Digits", isOn: $model.passwordOptions.digits)
        Toggle("Symbols", isOn: $model.passwordOptions.symbols)
        Toggle("Avoid look-alikes", isOn: $model.passwordOptions.avoidLookalikes)
            .help("Leaves out l, I, 1, O, 0 and o")
            .accessibilityLabel("Avoid look-alike characters")
    }

    /// What the value's field says for a moment after it was copied.
    private var copiedText: String? { onCopy == nil ? mark.text : copied }

    @ViewBuilder private var strength: some View {
        if let strength = model.strength, let bits = model.bits { strengthRow(strength, bits: bits) }
    }

    /// The value as the main thing of the page, with its strength in the same card.
    private var pageValue: some View {
        VStack(spacing: Theme.space4) {
            Text(AttributedString(secret: model.value ?? " "))
                .textSelection(.enabled)
                #if os(macOS)
                .font(.system(size: 26, weight: .medium, design: .monospaced))
                #else
                .font(.system(.title, design: .monospaced).weight(.medium))
                #endif
                .multilineTextAlignment(.center)
                // Room for three lines at any length, so the page does not move while the slider does.
                .lineLimit(3).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: valueHeight, maxHeight: valueHeight)
                .accessibilityIdentifier("generator.value")
            strength
        }
        .padding(pageMargin)
        .copyLit(copiedText != nil, radius: Theme.radiusL)
        .cardSurface()
        .copyMotion(copiedText)
    }

    /// The name and the number, and a slider: under them on the page, between them in the small panel.
    @ViewBuilder private func amount(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ unit: String, id: String) -> some View {
        #if os(macOS)
        let slider = GlassSlider(title: title, unit: unit, id: id, range: range, value: value)
        #else
        let slider = Slider(value: value, in: range, step: 1)
            .accessibilityLabel(title).accessibilityValue("\(Int(value.wrappedValue)) \(unit)").accessibilityIdentifier(id)
        #endif
        let number = Text("\(Int(value.wrappedValue))").monospacedDigit()
        if isPage {
            VStack(spacing: Theme.space1) {
                HStack {
                    Text(title).font(.body.weight(.semibold))
                    Spacer()
                    number.font(.title2.weight(.bold))
                }
                .accessibilityHidden(true)
                slider
            }
        } else {
            HStack(spacing: Theme.space3) {
                Text(title).accessibilityHidden(true)
                slider
                number.foregroundStyle(.secondary).frame(minWidth: 18, alignment: .trailing).accessibilityHidden(true)
            }
        }
    }

    private var wordsBinding: Binding<Double> {
        Binding(get: { Double(model.passphraseOptions.words) }, set: { model.passphraseOptions.words = Int($0.rounded()) })
    }

    /// The value on the left; copy and make another as quiet icon buttons on the right.
    private var valueRow: some View {
        HStack(spacing: Theme.space2) {
            Text(AttributedString(secret: model.value ?? " "))
                .textSelection(.enabled)
                // Room for two lines at any length, so the panel does not change size while the slider moves.
                .font(.system(size: 14, design: .monospaced))
                .lineLimit(2).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
                .accessibilityIdentifier("generator.value")
            if onUse != nil { copyButton(labelled: false) }
            Button { model.generate() } label: { Image(.refresh) }
                .buttonStyle(IconPressStyle())
                .help("Make another").accessibilityLabel("Make another")
                .accessibilityIdentifier("generator.regenerate")
        }
        .padding(.leading, Theme.space3).padding(.trailing, Theme.space2).padding(.vertical, Theme.space1)
        .copyLit(copiedText != nil, radius: Theme.radiusM)
        .raised(RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous))
        .copyMotion(copiedText)
    }

    /// One line: a thin meter, then the word and the bits. Never colour alone.
    private func strengthRow(_ strength: GeneratorModel.Strength, bits: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FillBar(fraction: min(bits, 128) / 128, tint: strength.tint, height: isPage ? 7 : 5)
            HStack {
                Text(strength.label).font(.footnote.weight(.semibold))
                Spacer()
                Text("About \(bits.bitsText)").font(.footnote).foregroundStyle(.secondary)
            }
            .opacity(copiedText == nil ? 1 : 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Strength")
        .accessibilityValue("\(strength.label), about \(bits.bitsText)")
        .accessibilityIdentifier("generator.strength")
        .overlay(alignment: .bottomLeading) {
            if let copiedText {
                Text(copiedText).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1)
                    .transition(.opacity)
                    .accessibilityIdentifier(onCopy == nil ? "copied" : "menubar.feedback")
            }
        }
        .copyMotion(copiedText)
    }

    @ViewBuilder private func copyButton(labelled: Bool) -> some View {
        let action = {
            if let onCopy { return onCopy() }
            guard let app, let value = model.value else { return }
            let receipt = app.copyToClipboard(value, kind: .password)
            let noun = model.kind == .password ? "Password" : "Passphrase"
            mark.show("\(noun) copied · Clears in \(Int(receipt.clearsIn.components.seconds)) s")
        }
        if labelled {
            Button(action: action) { Label("Copy", icon: .copy) }
                .disabled(model.value == nil).accessibilityIdentifier("generator.copy")
        } else {
            Button(action: action) { Image(.copy) }
                .buttonStyle(IconPressStyle())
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
        Group {
            #if os(macOS)
            GlideSegments(title: "Kind", options: [(GeneratorModel.Kind.password, "Random"), (.passphrase, "Passphrase")], selection: $model.kind)
            #else
            Picker("Kind", selection: $model.kind) {
                Text("Random").tag(GeneratorModel.Kind.password)
                Text("Passphrase").tag(GeneratorModel.Kind.passphrase)
            }
            .pickerStyle(.segmented).labelsHidden()
            #endif
        }
        .accessibilityIdentifier("generator.kind")
        .onChange(of: model.kind) { _, _ in model.generate() }
    }
}
