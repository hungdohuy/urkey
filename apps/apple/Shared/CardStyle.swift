import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// The look the apps share with the web app (design-principles.md §3.2 and §3.8): borderless cards, quick
// movements that end softly, and small answers to a click. System controls keep their own look and motion.

/// The movements (the same times and curves as `tokens.css`). Use them through `motion(_:value:)`, which
/// drops them with Reduce Motion.
enum Motion {
    /// A control under the finger or the pointer.
    static let press = Animation.timingCurve(0.22, 0.8, 0.2, 1, duration: 0.14)
    /// An icon or a highlight that follows a click.
    static let quick = Animation.timingCurve(0.22, 0.8, 0.2, 1, duration: 0.24)
    /// Something that arrives: a value, a block that opens.
    static let settle = Animation.timingCurve(0.22, 0.8, 0.2, 1, duration: 0.38)
    /// A mark that goes away by itself.
    static let fade = Animation.easeOut(duration: 0.7)
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: Value

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

/// A floating panel or pill: white without a line on the light page, with a near and a far soft shadow; in the dark, and
/// with Increase Contrast, a hairline shows the edge.
private struct Raised<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S

    func body(content: Content) -> some View {
        let lined = scheme == .dark || contrast == .increased
        content
            .clipShape(shape)
            .background {
                shape.fill(Theme.surface1)
                    .shadow(color: Theme.brandInk.opacity(lined ? 0 : 0.07), radius: 11, y: 8)
                    .shadow(color: Theme.brandInk.opacity(lined ? 0 : 0.06), radius: 2.5, y: 1.5)
            }
            .overlay { if lined { shape.strokeBorder(Theme.border, lineWidth: 1).allowsHitTesting(false) } }
    }
}

extension View {
    func motion(_ animation: Animation, value: some Equatable) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }

    func raised(_ shape: some InsettableShape) -> some View { modifier(Raised(shape: shape)) }

    func cardSurface() -> some View { raised(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous)) }
}

/// The small press answer of every control here.
struct PressScale: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let pressed: Bool
    var amount: CGFloat = 0.95

    func body(content: Content) -> some View {
        content.scaleEffect(pressed && !reduceMotion ? amount : 1).motion(Motion.press, value: pressed)
    }
}

/// An icon button with a soft disc under the pointer.
struct IconPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Disc(configuration: configuration) }

    private struct Disc: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .background(Circle().fill(Theme.text1.opacity(configuration.isPressed ? 0.12 : hovering ? 0.07 : 0)))
                .contentShape(Circle())
                .modifier(PressScale(pressed: configuration.isPressed, amount: 0.88))
                .onHover { hovering = $0 }
        }
    }
}

/// A button as a floating pill. `accent`: the one main action of a panel; `danger`: the one that deletes. The system
/// prominent style turns grey while its window is not key, which a menu bar panel can be when it has just opened, and the accent label is unreadable on
/// that grey. This one always keeps the accent.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case plain, accent, danger }
    var kind = Kind.plain
    var height = controlHeight
    var wide = false
    /// A round button for one icon.
    var round = false

    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration, style: self)
    }

    private struct Pill: View {
        let configuration: ButtonStyleConfiguration
        let style: PillButtonStyle
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.body.weight(.semibold)).imageScale(.medium)
                #if os(macOS)
                .lineLimit(1)
                #else
                .multilineTextAlignment(.center).padding(.vertical, Theme.space1)   // two lines with large text
                #endif
                .foregroundStyle(style.kind == .plain ? Theme.text1 : Theme.accentText)
                .padding(.horizontal, style.round ? 0 : Theme.space4)
                .frame(maxWidth: style.wide ? .infinity : nil)
                .frame(minWidth: style.height, minHeight: style.height)
                .background {
                    switch style.kind {
                    case .accent: AccentFill(hovering: hovering)
                    case .danger: Capsule(style: .circular).fill(Theme.danger).overlay(Capsule(style: .circular).fill(.black.opacity(hovering ? 0.08 : 0)))
                    case .plain:
                        Capsule(style: .circular).fill(Theme.text1.opacity(hovering ? 0.05 : 0)).raised(Capsule(style: .circular))
                    }
                }
                .contentShape(Capsule(style: .circular))
                .opacity(isEnabled ? 1 : 0.45)
                .modifier(PressScale(pressed: configuration.isPressed))
                .onHover { hovering = $0 }
        }
    }
}

/// The accent capsule: a little lighter at the top, with a soft glow of its own colour under it.
struct AccentFill: View {
    var hovering = false

    var body: some View {
        Capsule(style: .circular)
            .fill(LinearGradient(colors: hovering ? [Theme.accentHover, Theme.accentHover] : [Theme.accentTop, Theme.accent], startPoint: .top, endPoint: .bottom))
            .overlay(Capsule(style: .circular).strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: Theme.accent.opacity(0.28), radius: 6, y: 4)
    }
}

/// The small quiet label above a value ("Username", "Password").
struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text2)
    }
}

/// The label of a field that can be copied: for a moment it says so instead.
struct CopyLabel: View {
    let text: String
    let mark: CopyMark

    var body: some View {
        ZStack(alignment: .leading) {
            FieldLabel(text).opacity(mark.text == nil ? 1 : 0)
            if let copied = mark.text {
                Text(copied).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1)
                    .transition(.opacity)
                    .accessibilityIdentifier("copied")
            }
        }
        .copyMotion(mark.text)
    }
}

/// What a field says after its value was copied: it lights up, its label says so, and both fade again. It never holds the
/// value. VoiceOver hears the same words, and gets more time to find them.
@MainActor @Observable
final class CopyMark {
    private(set) var text: String?
    private var fading: Task<Void, Never>?

    func show(_ text: String) {
        self.text = text
        AccessibilityNotification.Announcement(text).post()
        #if os(macOS)
        let time: Duration = NSWorkspace.shared.isVoiceOverEnabled ? .seconds(6) : .seconds(1.8)
        #else
        let time: Duration = UIAccessibility.isVoiceOverRunning ? .seconds(6) : .seconds(1.8)
        #endif
        fading?.cancel()
        fading = Task { [weak self] in
            try? await Task.sleep(for: time)
            if !Task.isCancelled { self?.text = nil }
        }
    }
}

extension EnvironmentValues {
    /// The mark of the field a Copy button belongs to.
    @Entry var copyMark: CopyMark?
}

extension View {
    /// Lights up at once and fades slowly.
    func copyMotion(_ text: String?) -> some View { motion(text == nil ? Motion.fade : Motion.quick, value: text) }
}

/// Copies, and turns into a check while its field is lit (design-principles.md §3.5). `action` returns what to say
/// ("Password copied · Clears in 30 s"), or `nil` when nothing was copied.
struct CopyIconButton: View {
    let label: String
    let id: String
    let action: () async -> String?
    @Environment(\.copyMark) private var mark
    @State private var copies = 0
    @State private var done = false

    var body: some View {
        Button {
            Task {
                guard let text = await action() else { return }
                mark?.show(text)
                copies += 1
            }
        } label: {
            ZStack {
                Image(.copy).opacity(done ? 0 : 1).scaleEffect(done ? 0.6 : 1)
                Image(.success).foregroundStyle(Theme.ok).opacity(done ? 1 : 0).scaleEffect(done ? 1 : 0.6)
            }
            .motion(Motion.quick, value: done)
            #if os(macOS)
            .imageScale(.medium).frame(width: 30, height: 30)
            #else
            .touchTarget()
            #endif
        }
        .buttonStyle(IconPressStyle())
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
        .task(id: copies) {
            guard copies > 0 else { return }
            done = true
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { done = false }
        }
    }
}

/// A thin ring that fills clockwise from the top.
struct ProgressRing: View {
    let fraction: Double
    let tint: Color
    var size: CGFloat = 18
    var line: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(Theme.border, lineWidth: line)
            Circle().trim(from: 0, to: max(0.02, min(fraction, 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .motion(.linear(duration: 0.3), value: fraction)
        }
        .frame(width: size, height: size)
    }
}

extension AttributedString {
    /// A password with its digits and symbols coloured, so `l`, `1` and `I` can be told apart
    /// (design-principles.md §3.4). Never put an `.accessibilityLabel` on selectable text made of this: see `ItemDetailView`.
    init(secret: String) {
        self.init()
        for character in secret {
            var part = AttributedString(String(character))
            if character.isNumber { part.foregroundColor = Theme.accent }
            else if !character.isLetter, !character.isWhitespace { part.foregroundColor = Color.adaptive(ThemeHex.typeSSH) }
            append(part)
        }
    }
}

/// A white field with round corners; the edge takes the accent while it has the keyboard.
struct BoxFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).modifier(Box())
    }

    private struct Box: ViewModifier {
        @FocusState private var focused: Bool

        nonisolated init() {}

        func body(content: Content) -> some View {
            let shape = RoundedRectangle(cornerRadius: Theme.radiusS, style: .continuous)
            content.focused($focused)
                .padding(.horizontal, Theme.space3).frame(minHeight: controlHeight)
                .background(shape.fill(Theme.surface1))
                .overlay(shape.strokeBorder(focused ? Theme.accent : Theme.border, lineWidth: focused ? 2 : 1).allowsHitTesting(false))
                .motion(Motion.press, value: focused)
        }
    }
}

/// The height of a field or a small pill: a finger needs 44 pt.
#if os(macOS)
let controlHeight: CGFloat = 34
#else
let controlHeight: CGFloat = 44
#endif

/// The system's grouped form on the page colour, its rows as cards. A row with a clear background keeps it.
struct CardForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            #if os(iOS)
            Group { content }.listRowBackground(Theme.surface1)
            #else
            content
            #endif
        }
        .formStyle(.grouped).dialogPage()
    }
}

extension View {
    /// A field of a dialog or a setup screen. Last of its modifiers. `label` stands in the label column of a `FieldGroup`.
    @ViewBuilder func fieldBox(_ label: String? = nil) -> some View {
        #if os(macOS)
        if let label {
            LabeledContent { labelsHidden().textFieldStyle(BoxFieldStyle()) } label: { Text(label).accessibilityHidden(true) }
        } else {
            textFieldStyle(BoxFieldStyle())
        }
        #else
        textFieldStyle(BoxFieldStyle())
        #endif
    }

    /// The highlight of something just copied: a light fill, no edge.
    func copyLit(_ on: Bool, radius: CGFloat = Theme.radiusS) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.accentTint).opacity(on ? 1 : 0)
        }
    }

    /// The main button of a dialog.
    func dialogAction(destructive: Bool = false) -> some View {
        buttonStyle(PillButtonStyle(kind: destructive ? .danger : .accent))
    }

    /// The other buttons of a dialog.
    func dialogButton() -> some View { buttonStyle(PillButtonStyle()) }

    /// The page colour, behind a sheet, a page, a form or a list.
    func dialogPage() -> some View {
        scrollContentBackground(.hidden).background { Theme.surface0.ignoresSafeArea() }
            #if os(iOS)
            .presentationBackground(Theme.surface0)   // a sheet that its content does not fill
            #endif
    }
}
