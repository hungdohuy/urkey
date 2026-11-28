import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// Items that need attention (screens.md §3.12): conflicts found by sync, side by side.
struct AttentionView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: ConflictModel
    let items: [ItemSummary]
    /// The height of one conflict row; it grows with Dynamic Type so the list never clips.
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 64

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            HStack {
                Text("Needs attention").font(.title3.weight(.semibold)).accessibilityIdentifier("attention.title")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("attention.done")
            }
            if let error = model.error { Banner(kind: .error, text: error.message) }
            if model.conflicts.isEmpty {
                Text("Nothing needs attention.").foregroundStyle(Theme.text2)
            } else {
                #if os(macOS)
                HStack(alignment: .top, spacing: Theme.space4) {
                    conflictList.frame(width: 200, height: 320)
                    comparison
                }
                #else
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.space4) {
                        conflictList.frame(height: min(CGFloat(model.conflicts.count) * rowHeight + 8, 220 * rowHeight / 64))
                        comparison
                    }
                }
                #endif
            }
        }
        .padding(Theme.space6)
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 440)
        #endif
        .task { await model.load() }
    }

    private var conflictList: some View {
        List(model.conflicts, id: \.id, selection: Binding(get: { model.selected?.id }, set: { id in
            if let id { Task { await model.open(id) } }
        })) { conflict in
            VStack(alignment: .leading) {
                Text(items.first { $0.id == conflict.id }?.title ?? "Item").font(.body.weight(.medium))
                Text(Self.reason(conflict.reason)).font(.caption).foregroundStyle(Theme.text2)
            }
            .tag(conflict.id)
        }
        .accessibilityIdentifier("attention.list")
    }

    @ViewBuilder private var comparison: some View {
        if let selected = model.selected {
            ConflictView(detail: selected.detail, model: model)
        } else {
            Text("Choose an item to compare its two versions.").foregroundStyle(Theme.text2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    static func reason(_ code: String) -> String {
        switch code {
        case "edited_elsewhere": "Edited on two devices"
        case "deleted_elsewhere": "Deleted on another device while edited here"
        case "keys_changed": "The vault key changed"
        default: "Needs a decision"
        }
    }
}

/// The two versions of one item. Concealed values are never shown here; changed lines are highlighted.
struct ConflictView: View {
    let detail: ConflictDetail
    let model: ConflictModel

    private static let rows: [(label: String, read: (JSONValue) -> String?)] = [
        ("Title", { $0["title"]?.stringValue }),
        ("Username", { $0["fields"]?["username"]?.stringValue }),
        ("Website", { value in
            if case .array(let urls)? = value["fields"]?["urls"] { return urls.first?["url"]?.stringValue }
            return nil
        }),
        ("Notes", { $0["notes"]?.stringValue }),
        ("Password", { $0["fields"]?["has_password"] == .bool(true) ? "hidden" : nil }),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack(alignment: .top, spacing: Theme.space4) {
                column("This device", detail.local)
                column("Other device", detail.server)
            }
            ConflictButtons {
                Button("Keep this device's") { Task { await model.resolve(.local) } }
                    .accessibilityIdentifier("conflict.local")
                Button("Keep the other") { Task { await model.resolve(.server) } }
                    .accessibilityIdentifier("conflict.server")
                Button("Keep both") { Task { await model.resolve(.both) } }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    .accessibilityIdentifier("conflict.both")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func column(_ title: String, _ value: JSONValue) -> some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            Text(title).font(.headline)
            if value == .null {
                Text("Deleted").foregroundStyle(Theme.danger)
            } else {
                ForEach(Self.rows, id: \.label) { row in
                    let mine = row.read(value)
                    let theirs = row.read(value == detail.local ? detail.server : detail.local)
                    if mine != nil || theirs != nil {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.label).font(.caption).foregroundStyle(Theme.text2)
                            Text(mine ?? "—")
                                .padding(.horizontal, Theme.space2)
                                .background(mine == theirs ? Color.clear : Theme.warnBackground, in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.space3)
        .background(Theme.surface1, in: RoundedRectangle(cornerRadius: Theme.radiusM))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusM).stroke(Theme.border))
    }
}

/// The three resolutions: in a row on the Mac, stacked and full width on iPhone.
private struct ConflictButtons<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        HStack { content }
        #else
        VStack(alignment: .leading, spacing: Theme.space2) { content }.buttonStyle(.bordered)
        #endif
    }
}
