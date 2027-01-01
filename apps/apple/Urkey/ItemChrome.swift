import SwiftUI
import UrkeyAppModel

// The building blocks of the item page and the item editor (docs/ux/native-ui-refresh.md "Item view and editor"):
// rounded cards of labelled rows, chips; the floating controls are in `Panels.swift`. Colours come from `Theme` only.

/// The space between the edge of a page and its cards.
#if os(macOS)
let pageMargin = Theme.space6
#else
let pageMargin = Theme.space4
#endif

/// A rounded card (`cardSurface`) whose rows are separated by hairlines that start at the text.
struct FieldCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Rectangle().fill(Theme.border.opacity(0.55)).frame(height: 1).padding(.leading, Theme.space4).accessibilityHidden(true) }
                    row
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A row that lights up fills its part of the card, to the edges.
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
        .cardSurface()
    }
}

/// The same card around one block: notes and optional fields.
struct SoftCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
    }
}

/// One labelled row: the quiet label above the value, actions at the trailing edge.
struct CardRow<Value: View, Trailing: View>: View {
    let label: String
    @ViewBuilder let value: Value
    @ViewBuilder let trailing: Trailing
    @State private var mark: CopyMark
    @Environment(\.dynamicTypeSize) private var typeSize

    /// `mark` is passed only to draw a row that was just copied (screenshots).
    init(_ label: String, mark: CopyMark = CopyMark(), @ViewBuilder value: () -> Value, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.label = label
        _mark = State(initialValue: mark)
        self.value = value()
        self.trailing = trailing()
    }

    var body: some View {
        // With very large text the actions stand under the value.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.space2)) : AnyLayout(HStackLayout(spacing: Theme.space2))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                CopyLabel(text: label, mark: mark)
                value.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: rowIconGap) { trailing }.fixedSize()
                .padding(.trailing, Trailing.self == EmptyView.self ? 0 : -rowIconInset)
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space3)
        .frame(minHeight: 62)
        // Lit for a moment after its value was copied.
        .copyLit(mark.text != nil, radius: 0)
        .copyMotion(mark.text)
        .environment(\.copyMark, mark)
        .contentShape(Rectangle())
        .buttonStyle(.borderless)
    }
}

/// What an icon button of a row takes to hit, the gap between two, and how far the last one reaches into the edge.
#if os(macOS)
let rowIconSize: CGFloat = 30, rowIconGap: CGFloat = 4, rowIconInset: CGFloat = 0
#else
let rowIconSize: CGFloat = 44, rowIconGap: CGFloat = 0, rowIconInset: CGFloat = 10
#endif

/// An icon-only button for a row.
struct RowIconButton: View {
    let icon: AppIcon
    let label: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(icon).imageScale(.medium).frame(width: rowIconSize, height: rowIconSize)
        }
        .buttonStyle(IconPressStyle())
        .foregroundStyle(Theme.text2)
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
            Label(title, icon: .add).font(.callout.weight(.medium))
                .padding(.horizontal, Theme.space3).padding(.vertical, Theme.space1 + 1)
                .raised(Capsule(style: .circular))
                #if os(iOS)
                .touchTarget()
                #endif
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        .accessibilityIdentifier(id)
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
            Text(tag).font(.callout.weight(.medium))
            if let onRemove {
                Button(action: onRemove) {
                    Image(.remove).font(.caption2.weight(.bold))
                        #if os(iOS)
                        .frame(width: 32, height: 32).contentShape(Rectangle()).padding(.vertical, -8).padding(.horizontal, -9)
                        #endif
                }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.text2)
                    .help("Remove tag \(tag)")
                    .accessibilityLabel("Remove tag \(tag)")
                    .accessibilityIdentifier("editor.tag.remove.\(tag)")
            }
        }
        .padding(.horizontal, Theme.space3).padding(.vertical, Theme.space1 + 1)
        .raised(Capsule(style: .circular))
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
            .background(Theme.surface1, in: RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous)
                .strokeBorder(focused ? Theme.accent : Theme.border, lineWidth: focused ? 2 : 1))
            .accessibilityIdentifier("editor.title")
    }
}

/// A plain-style text input inside a card row (the label is the row's).
struct CardInput: View {
    let label: String
    let prompt: String
    @Binding var text: String

    var body: some View {
        TextField(label, text: $text, prompt: Text(prompt)).textFieldStyle(.plain).labelsHidden()
    }
}
