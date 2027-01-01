#if os(macOS)
import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// What the right side shows while no item is open: how many items there are, what needs attention, and the last
/// edited ones (screens.md §3.6). Summary data only, the same that the list shows; nothing is decrypted for it.
struct VaultOverview: View {
    @Bindable var vault: VaultModel
    @State private var hovered: String?
    @Namespace private var glide

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.space2) {
                    Text("\(vault.scopedItems.count)")
                        .font(.system(size: 46, weight: .bold).monospacedDigit()).foregroundStyle(Theme.text1)
                        .contentTransition(.numericText()).motion(Motion.settle, value: vault.scopedItems.count)
                    Text(verbatim: vault.scopedItems.count == 1 ? "item in \(vault.scopeName)" : "items in \(vault.scopeName)")
                        .font(.title3.weight(.medium)).foregroundStyle(Theme.text2).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: Theme.space3) {
                    count("Logins", "login")
                    count("Secure Notes", "note")
                    count("SSH Keys", "ssh_key")
                }
                if !vault.conflicts.isEmpty { attention }
                recent
                HStack(spacing: Theme.space2) {
                    Button { vault.newItem(type: "login") } label: { Label("New login", icon: .add).labelStyle(.titleAndIcon) }
                        .accessibilityIdentifier("overview.new")
                    Button { vault.showGenerator() } label: { Label("Generator", icon: .generate).labelStyle(.titleAndIcon) }
                        .accessibilityIdentifier("overview.generator")
                }
                .buttonStyle(PillButtonStyle())
            }
            .padding(Theme.space6)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.empty")
    }

    /// One type: its colour, a large number, its name. A click shows that category.
    private func count(_ title: String, _ type: String) -> some View {
        let kind = ItemKind(type)
        let number = vault.scopedItems.count { $0.type == type }
        return Button { vault.filter = .type(type) } label: {
            VStack(alignment: .leading, spacing: Theme.space3) {
                Image(kind.icon).font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.typeGlyph)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(kind.tint).shadow(color: kind.tint.opacity(0.28), radius: 6, y: 4))
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(number)").font(.system(size: 28, weight: .bold).monospacedDigit()).foregroundStyle(Theme.text1)
                    Text(title).font(.callout).foregroundStyle(Theme.text2).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(Theme.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
        .buttonStyle(PressOnlyStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title).accessibilityValue("\(number)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("overview.\(type)")
    }

    private var attention: some View {
        Button { vault.filter = .needsAttention } label: {
            HStack(spacing: Theme.space3) {
                Image(.warning).foregroundStyle(Theme.warn)
                Text("Needs attention (\(vault.conflicts.count))").font(.body.weight(.semibold)).foregroundStyle(Theme.text1)
                Spacer(minLength: 0)
                Image(.opens).font(.caption.weight(.semibold)).foregroundStyle(Theme.text2)
            }
            .padding(.horizontal, Theme.space4).frame(minHeight: 46)
            .cardSurface()
        }
        .buttonStyle(PressOnlyStyle())
        .accessibilityIdentifier("overview.attention")
    }

    private var recent: some View {
        VStack(spacing: 2) {
            Text("Recently edited").frame(maxWidth: .infinity, alignment: .leading)
            .font(.callout.weight(.medium)).foregroundStyle(Theme.text2)
            .padding(.horizontal, Theme.space3).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous).fill(Theme.track))
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
            ForEach(vault.scopedItems.sorted { $0.updatedAt > $1.updatedAt }.prefix(4)) { item in
                Button { Task { await vault.select(item.id) } } label: {
                    HStack(spacing: Theme.space3) {
                        TypeTile(kind: ItemKind(item.type), size: 30, iconPNG: item.iconPng, letterTitle: item.title)
                        Text(item.title).font(.body.weight(.medium)).foregroundStyle(Theme.text1).lineLimit(1)
                        Spacer(minLength: Theme.space2)
                        if let date = ItemTimestamp.date(item.updatedAt) {
                            Text(date, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                                .font(.callout).foregroundStyle(Theme.text2)
                        }
                    }
                    .padding(.horizontal, Theme.space3).padding(.vertical, 7)
                    .glideRow(selected: false, hovered: hovered == item.id, in: glide)
                }
                .buttonStyle(.plain)
                .onHover { inside in if inside { hovered = item.id } else if hovered == item.id { hovered = nil } }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("overview.recent.\(item.title)")
            }
        }
        .padding(6)
        .motion(Motion.quick, value: hovered)
        .cardSurface()
    }
}
#endif
