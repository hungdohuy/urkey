import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// Items that need attention (screens.md §3.12): conflicts found by sync, side by side. On the Mac it is
/// a sheet with the list beside the comparison. On iOS it is a detented sheet with one grouped list,
/// so nothing has a fixed height and it scrolls at any Dynamic Type size (native-ui-refresh.md U9).
struct AttentionView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: ConflictModel
    let items: [ItemSummary]

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text("Needs attention").font(.headline).accessibilityIdentifier("attention.title")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                            .accessibilityIdentifier("attention.done")
                    }
                }
                #if os(iOS)
                .navigationTitle("Needs attention")
                .navigationBarTitleDisplayMode(.inline)
                #endif
        }
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 440)
        #endif
        .dialogPage()
        .task { await model.load() }
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: Theme.space4) {
            if let error = model.error { Banner(kind: .error, text: error.message) }
            if model.conflicts.isEmpty {
                VStack(spacing: Theme.space2) {
                    Illustration(.allClear)
                    Text("Nothing needs attention.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: Theme.space4) {
                    conflictList.frame(minWidth: 180, idealWidth: 210, maxWidth: 260)
                    ScrollView { comparison.padding(Theme.space4) }.padding(-Theme.space4)   // room for the shadows
                }
            }
        }
        .padding(Theme.space6)
        #else
        CardForm {
            if let error = model.error { Section { Banner(kind: .error, text: error.message) }.listRowBackground(Color.clear) }
            if model.conflicts.isEmpty {
                Section {
                    VStack(spacing: Theme.space2) {
                        Illustration(.allClear)
                        Text("Nothing needs attention.").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(model.conflicts, id: \.id) { conflict in
                        Button { Task { await model.open(conflict.id) } } label: {
                            HStack {
                                conflictRow(conflict)
                                Spacer(minLength: 0)
                                if model.selected?.id == conflict.id {
                                    Image(.done).foregroundStyle(Theme.accent).accessibilityHidden(true)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(model.selected?.id == conflict.id ? .isSelected : [])
                    }
                }
                .accessibilityIdentifier("attention.list")
                Section { comparison }.listRowBackground(Color.clear)
            }
        }
        #endif
    }

    #if os(macOS)
    private var conflictList: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(model.conflicts, id: \.id) { conflict in
                    let selected = model.selected?.id == conflict.id
                    Button { Task { await model.open(conflict.id) } } label: {
                        conflictRow(conflict)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Theme.space3).padding(.vertical, Theme.space2)
                            .background(selected ? Theme.accentTint : .clear, in: RoundedRectangle(cornerRadius: Theme.radiusS, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(6)
            .cardSurface()
            .padding(Theme.space4)
        }
        .padding(-Theme.space4)   // room for the shadow
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("attention.list")
    }
    #endif

    private func conflictRow(_ conflict: ConflictSummary) -> some View {
        VStack(alignment: .leading) {
            Text(items.first { $0.id == conflict.id }?.title ?? "Item").font(.body.weight(.medium))
            Text(Self.reason(conflict.reason)).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var comparison: some View {
        if let selected = model.selected {
            ConflictView(detail: selected.detail, model: model)
        } else {
            Text("Choose an item to compare its two versions.").foregroundStyle(.secondary)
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
            Illustration(.conflict, size: 96).frame(maxWidth: .infinity)
            // Side by side while they fit, stacked at large text sizes.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Theme.space4) {
                    column("This device", detail.local)
                    column("Other device", detail.server)
                }
                VStack(alignment: .leading, spacing: Theme.space3) {
                    column("This device", detail.local)
                    column("Other device", detail.server)
                }
            }
            ConflictButtons {
                Button("Keep both") { Task { await model.resolve(.both) } }
                    #if os(macOS)
                    .dialogAction()
                    #else
                    .primaryAction()
                    #endif
                    .accessibilityIdentifier("conflict.both")
                Button("Keep this device's") { Task { await model.resolve(.local) } }
                    .accessibilityIdentifier("conflict.local")
                Button("Keep the other") { Task { await model.resolve(.server) } }
                    .accessibilityIdentifier("conflict.server")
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
                            Text(row.label).font(.caption).foregroundStyle(.secondary)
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
        .cardSurface()
    }
}

/// The three resolutions: in a row on the Mac, stacked and full width on iPhone.
private struct ConflictButtons<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        HStack { content }.dialogButton()
        #else
        VStack(spacing: Theme.space3) { content }.secondaryAction()
        #endif
    }
}
