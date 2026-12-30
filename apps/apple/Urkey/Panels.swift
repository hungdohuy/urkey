import SwiftUI
import UrkeyAppModel

// The floating controls of the apps (design-principles.md §3.8), with the pills of `CardStyle.swift`: one
// highlight that glides to the chosen place, and a small press answer. System controls stay where the system
// draws them (toolbar, tab bar, menus, dialogs, and on the iPhone segments and sliders). Colours come from `Theme` only.

// MARK: choices

#if os(macOS)
/// A soft track with one white pill that glides to the choice. VoiceOver gets a system picker.
struct GlideSegments<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, name: String)]
    @Binding var selection: Value
    @Environment(\.controlSize) private var controlSize
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool
    @Namespace private var glide

    var body: some View {
        let height: CGFloat = controlSize == .small ? 22 : 30
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let chosen = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.name)
                        .font((controlSize == .small ? Font.callout : .body).weight(.medium)).lineLimit(1).fixedSize()
                        .foregroundStyle(chosen ? Theme.accent : Theme.text1)
                        .padding(.horizontal, controlSize == .small ? 10 : Theme.space4)
                        .frame(maxWidth: .infinity, minHeight: height)
                        .background {
                            if chosen {
                                Capsule(style: .circular)
                                    .fill(scheme == .dark ? Theme.accentTint : Theme.surface1)
                                    .shadow(color: Theme.brandInk.opacity(0.14), radius: 3, y: 1.5)
                                    .matchedGeometryEffect(id: "choice", in: glide)
                            }
                        }
                        .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(.plain).focusable(false)
            }
        }
        .padding(3)
        .background(Capsule(style: .circular).fill(Theme.track))
        .overlay { if focused { Capsule(style: .circular).strokeBorder(Theme.accent, lineWidth: 2) } }
        .motion(Motion.settle, value: selection)
        .focusable(interactions: .activate).focused($focused).focusEffectDisabled()
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        .accessibilityRepresentation {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { Text($0.name).tag($0.value) }
            }
            .pickerStyle(.segmented)
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard let index = options.firstIndex(where: { $0.value == selection }), options.indices.contains(index + step) else { return .ignored }
        selection = options[index + step].value
        return .handled
    }
}

/// A thick line with a large white thumb. VoiceOver gets a system slider.
struct GlassSlider: View {
    let title: String
    let unit: String
    let id: String
    let range: ClosedRange<Double>
    @Binding var value: Double
    @FocusState private var focused: Bool
    @GestureState private var dragging = false

    private let thumb = CGSize(width: 40, height: 26)

    var body: some View {
        GeometryReader { geometry in
            let travel = max(geometry.size.width - thumb.width, 1)
            let x = travel * (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack(alignment: .leading) {
                Capsule(style: .circular).fill(Theme.track).frame(height: 7)
                Capsule(style: .circular).fill(Theme.accent).frame(width: x + thumb.width / 2, height: 7)
                Capsule(style: .circular).fill(.white)
                    .overlay(Capsule(style: .circular).strokeBorder(focused ? Theme.accent : Theme.brandInk.opacity(0.08), lineWidth: focused ? 2 : 1))
                    .shadow(color: Theme.brandInk.opacity(0.22), radius: 3.5, y: 2)
                    .frame(width: thumb.width, height: thumb.height)
                    .modifier(PressScale(pressed: dragging, amount: 1.08))
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { drag in
                    let fraction = min(max((drag.location.x - thumb.width / 2) / travel, 0), 1)
                    value = (range.lowerBound + fraction * (range.upperBound - range.lowerBound)).rounded()
                })
        }
        .frame(height: thumb.height + 4)
        .focusable(interactions: .activate).focused($focused).focusEffectDisabled()
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: 1) { Text(title) }
                .accessibilityValue("\(Int(value)) \(unit)")
                .accessibilityIdentifier(id)
        }
    }

    private func move(_ step: Double) -> KeyPress.Result {
        value = min(max(value + step, range.lowerBound), range.upperBound)
        return .handled
    }
}

#endif

/// A round-cornered check box; `pill` sets it on a floating pill.
struct CheckStyle: ToggleStyle {
    var pill = false

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(configuration.isOn ? Theme.accent : Theme.surface1)
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(configuration.isOn ? .clear : Theme.text3, lineWidth: 1)
                    Image(.done).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accentText)
                        .opacity(configuration.isOn ? 1 : 0).scaleEffect(configuration.isOn ? 1 : 0.4)
                }
                .frame(width: 17, height: 17)
                .motion(Motion.quick, value: configuration.isOn)
                configuration.label.font(pill ? .body.weight(.medium) : .body)
            }
            .padding(.horizontal, pill ? Theme.space3 + 1 : 0).frame(minHeight: pill ? controlHeight : 20)
            .background { if pill { Color.clear.raised(Capsule(style: .circular)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

// MARK: values

/// A bar that fills to a value.
struct FillBar: View {
    let fraction: Double
    let tint: Color
    var height: CGFloat = 7

    var body: some View {
        Capsule(style: .circular).fill(Theme.track).frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { Capsule(style: .circular).fill(tint).frame(width: max(height, $0.size.width * min(max(fraction, 0), 1))).motion(Motion.settle, value: fraction) }
            }
    }
}

/// A code as large white tiles, one for each digit; only the digits that change roll.
struct CodeTiles: View {
    let code: String
    let low: Bool
    var width: CGFloat = 42
    /// Lit for a moment after the code was copied.
    var marked = false

    var body: some View {
        let digits = Array(code)
        HStack(spacing: width * 0.14) {
            ForEach(digits.indices, id: \.self) { index in
                Text(String(digits[index]))
                    .font(.system(size: width * 0.62, weight: .semibold).monospacedDigit())
                    .foregroundStyle(low ? Theme.warn : Theme.text1)
                    .contentTransition(.numericText())
                    .motion(Motion.settle, value: digits[index])
                    .frame(width: width, height: width * 1.26)
                    .background(Theme.accentTint.opacity(marked ? 1 : 0))
                    .raised(RoundedRectangle(cornerRadius: width * 0.3, style: .continuous))
                    .padding(.trailing, digits.count > 4 && index == digits.count / 2 - 1 ? width * 0.24 : 0)
            }
        }
    }
}

/// How strong a revealed password is: a word and a bar. Only drawn for a value the user has revealed.
struct StrengthLine: View {
    let password: String
    @State private var shown = false

    var body: some View {
        if let strength = PasswordStrength.strength(of: password) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Strength").foregroundStyle(Theme.text2)
                    Spacer()
                    Text(strength.label).fontWeight(.semibold).foregroundStyle(strength.textColor)
                }
                .font(.callout)
                FillBar(fraction: PasswordStrength.fraction(of: password), tint: strength.tint)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Strength")
            .accessibilityValue("\(strength.label), estimated")
            .accessibilityIdentifier("detail.password.strength")
        }
    }
}

extension GeneratorModel.Strength {
    var tint: Color {
        switch self {
        case .weak: Theme.danger
        case .fair: Theme.warn
        case .strong, .excellent: Theme.accent
        }
    }
    var textColor: Color { self == .weak ? Theme.danger : self == .fair ? Theme.warn : Theme.text1 }
}

// MARK: rows

#if os(macOS)
extension View {
    /// The background of a row in a list of places or items: the tint glides to the chosen row, a grey one follows the pointer.
    func glideRow(selected: Bool, hovered: Bool, in glide: Namespace.ID, radius: CGFloat = Theme.radiusS + 2) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if hovered && !selected {
                shape.fill(Theme.text1.opacity(0.05)).matchedGeometryEffect(id: "hover", in: glide)
            }
            if selected {
                shape.fill(Theme.accentTint).matchedGeometryEffect(id: "selected", in: glide)
            }
        }
        // The highlight passes under the words of the rows between.
        .zIndex(selected || hovered ? 0 : 1)
        .contentShape(Rectangle())
    }
}
#endif

/// Only the press answer: for cards that are buttons.
struct PressOnlyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).modifier(PressScale(pressed: configuration.isPressed, amount: 0.97))
    }
}
