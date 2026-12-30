import SwiftUI

// The parts Settings is made of. On iPhone and iPad they are the system's grouped form on the page colour; on the Mac a page of floating
// cards with quiet rows (design-principles.md §3.8).

/// A page of settings.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space6) { content }
                .padding(Theme.space6)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .toggleStyle(SwitchRowStyle())
        .buttonStyle(ActionRowStyle())
        .background { Theme.surface0.ignoresSafeArea() }
        #else
        CardForm { content }
        #endif
    }
}

/// Settings that belong together, in one card.
struct SettingsSection<Content: View>: View {
    let title: String?
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: Theme.space2) {
            if let title {
                Text(title).font(.headline).foregroundStyle(Theme.text1).padding(.horizontal, Theme.space1)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: Theme.space3) { content }
                .padding(Theme.space4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
        }
        #else
        if let title { Section(title) { content } } else { Section { content } }
        #endif
    }
}

/// Between two settings of one card. The system's form draws its own lines.
struct SettingsDivider: View {
    var body: some View {
        #if os(macOS)
        Divider().opacity(0.6)
        #endif
    }
}

/// The words under a setting.
struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        #if os(macOS)
        Text(text).font(.callout).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            .padding(.top, -Theme.space1)
        #else
        Text(text).font(.caption).foregroundStyle(.secondary)
        #endif
    }
}

/// A choice from a few: its name, and a menu at the end of the line.
struct SettingsPicker<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    @ViewBuilder let options: Options

    init(_ title: String, selection: Binding<Value>, @ViewBuilder options: () -> Options) {
        self.title = title
        _selection = selection
        self.options = options()
    }

    var body: some View {
        #if os(macOS)
        HStack {
            Text(title).foregroundStyle(Theme.text1).accessibilityHidden(true)
            Spacer(minLength: Theme.space3)
            Picker(title, selection: $selection) { options }.labelsHidden().fixedSize()
        }
        #else
        Picker(title, selection: $selection) { options }
        #endif
    }
}

#if os(macOS)
/// A name and a switch at the end of the line. VoiceOver gets the system switch.
struct SwitchRowStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: ToggleStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: Theme.space3) {
                    configuration.label.foregroundStyle(Theme.text1)
                    Spacer(minLength: Theme.space3)
                    Capsule(style: .circular).fill(configuration.isOn ? Theme.accent : Theme.text3.opacity(0.45))
                        .frame(width: 44, height: 24)
                        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                            Capsule(style: .circular).fill(.white)
                                .shadow(color: Theme.brandInk.opacity(0.25), radius: 2, y: 1)
                                .frame(width: 25, height: 20).padding(2)
                        }
                        .motion(Motion.quick, value: configuration.isOn)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.5)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
        }
    }
}

/// An action as a line of a card: its words and an arrow, a soft grey under the pointer.
struct ActionRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            HStack {
                configuration.label.fontWeight(.medium)
                    .foregroundStyle(configuration.role == .destructive ? Theme.danger : Theme.text1)
                Spacer(minLength: Theme.space2)
                Image(.opens).font(.caption.weight(.semibold)).foregroundStyle(Theme.text3)
            }
            .padding(.horizontal, 10).frame(minHeight: 34)
            .background {
                RoundedRectangle(cornerRadius: Theme.radiusS, style: .continuous)
                    .fill(Theme.text1.opacity(configuration.isPressed ? 0.09 : hovering ? 0.05 : 0))
            }
            .padding(.horizontal, -10).padding(.vertical, -Theme.space1)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 }
        }
    }
}
#endif
