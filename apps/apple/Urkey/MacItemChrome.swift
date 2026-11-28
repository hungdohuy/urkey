#if os(macOS)
import SwiftUI
import UrkeyAppModel

// The building blocks of the Mac item view and item editor (docs/ux/native-ui-refresh.md "Item view and
// editor on the Mac"): rounded cards of labelled rows, accent labels, chips, a small countdown ring.
// Colours come from `Theme` only. The iPhone keeps its grouped Form.

extension EnvironmentValues {
    /// Whether the pointer is over the current card row (`CardRow` sets it).
    @Entry var rowHovering = false
    /// The item column is narrow (about the minimum width): drop optional words, keep the icons.
    @Entry var compactCards = false
}

/// A rounded card (surface fill, 1 pt border, 12 pt corners) whose rows are separated by hairlines.
struct FieldCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Rectangle().fill(Theme.border).frame(height: 1).accessibilityHidden(true) }
                    row
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface1)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusM + 2, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusM + 2, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// A soft card without a border: notes and optional blocks.
struct SoftCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface0)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusM + 2, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusM + 2, style: .continuous).strokeBorder(Theme.border.opacity(0.6), lineWidth: 1))
    }
}

/// The small label above a value, in the accent colour ("username", "password").
struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
    }
}

/// One labelled row: the accent label above the value, actions at the trailing edge.
struct CardRow<Value: View, Trailing: View>: View {
    let label: String
    @ViewBuilder let value: Value
    @ViewBuilder let trailing: Trailing
    @State private var hovering = false

    init(_ label: String, @ViewBuilder value: () -> Value, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.label = label
        self.value = value()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.space2) {
            VStack(alignment: .leading, spacing: 2) {
                FieldLabel(label)
                value.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: Theme.space1) { trailing }.fixedSize()
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space3)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .environment(\.rowHovering, hovering)
        .buttonStyle(.borderless)
    }
}

/// An icon-only button for a row. With `revealOnHover` it is invisible until the pointer is over the row
/// or the button has keyboard focus; it stays in the accessibility tree and the key view loop either way.
struct RowIconButton: View {
    let symbol: String
    let label: String
    let id: String
    var revealOnHover = false
    let action: () -> Void
    @Environment(\.rowHovering) private var hovering
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).imageScale(.medium).frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .foregroundStyle(Theme.text2)
        .focused($focused)
        .opacity(!revealOnHover || hovering || focused ? 1 : 0)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// A pill-shaped control that adds something ("Add tag"), accent-coloured.
struct AddPill: View {
    let title: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus").font(.callout.weight(.medium))
                .padding(.horizontal, Theme.space3).padding(.vertical, Theme.space1 + 1)
                .background(Capsule().fill(Theme.accent.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        .accessibilityIdentifier(id)
    }
}

/// A word and a small ring for how strong a password is. Only drawn for a value the user has revealed.
struct StrengthBadge: View {
    let password: String
    @Environment(\.compactCards) private var compact

    var body: some View {
        if let strength = PasswordStrength.strength(of: password) {
            HStack(spacing: Theme.space2) {
                if !compact { Text(strength.label).font(.callout).foregroundStyle(Theme.text2).lineLimit(1).fixedSize() }
                ProgressRing(fraction: PasswordStrength.fraction(of: password), tint: tint(strength), size: 18, line: 3)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Strength")
            .accessibilityValue("\(strength.label), estimated")
            .accessibilityIdentifier("detail.password.strength")
        }
    }

    private func tint(_ strength: GeneratorModel.Strength) -> Color {
        switch strength {
        case .weak: Theme.danger
        case .fair: Theme.warn
        case .strong, .excellent: Theme.ok
        }
    }
}

/// A thin ring that fills clockwise from the top; an optional label inside.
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
        }
        .frame(width: size, height: size)
    }
}

/// Wraps its children onto new lines (tags).
struct FlowLayout: Layout {
    var spacing: CGFloat = Theme.space2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (subview, origin) in zip(subviews, result.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (CGSize(width: maxX, height: y + rowHeight), origins)
    }
}

/// A read-only tag.
struct TagChip: View {
    let tag: String
    var onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: Theme.space1) {
            Text(tag).font(.callout)
            if let onRemove {
                Button(action: onRemove) { Image(systemName: "xmark").font(.caption2.weight(.bold)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.text2)
                    .help("Remove tag \(tag)")
                    .accessibilityLabel("Remove tag \(tag)")
                    .accessibilityIdentifier("editor.tag.remove.\(tag)")
            }
        }
        .padding(.horizontal, Theme.space3).padding(.vertical, Theme.space1 + 1)
        .background(Capsule().fill(Theme.accent.opacity(0.1)))
        .accessibilityElement(children: onRemove == nil ? .combine : .contain)
    }
}

/// The large filled title field of the editor header.
struct EditorTitleField: View {
    @Binding var title: String
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $title, prompt: Text("Enter a title"))
            .textFieldStyle(.plain)
            .accessibilityLabel("Title")
            .font(.title2.weight(.semibold))
            .focused($focused)
            .padding(.horizontal, Theme.space3).padding(.vertical, Theme.space3)
            .background(Theme.surface0, in: RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous)
                .strokeBorder(focused ? Theme.accent : Theme.border, lineWidth: focused ? 2 : 1))
            .accessibilityIdentifier("editor.title")
    }
}

/// A plain-style text input inside a card row (the accent label is the row's).
struct CardInput: View {
    let label: String
    let prompt: String
    @Binding var text: String

    var body: some View {
        TextField(label, text: $text, prompt: Text(prompt)).textFieldStyle(.plain).labelsHidden()
    }
}
#endif
