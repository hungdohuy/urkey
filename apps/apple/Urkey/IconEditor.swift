import SwiftUI
#if os(iOS)
import PhotosUI
#endif
import UniformTypeIdentifiers
import UrkeyAppModel
import UrkeyKit

/// The editor's "Icon" section for a login (screens.md §3.9, ADR 0026): a preview, "Fetch icon"
/// (the only thing in the app that contacts a website, and only when pressed), "Choose image…" and
/// "Remove". Changing the website never fetches by itself.
struct IconEditorSection: View {
    @Bindable var editor: ItemEditorModel
    #if os(macOS)
    @State private var choosingImage = false
    #else
    @State private var photo: PhotosPickerItem?
    #endif

    private var isFetching: Bool { editor.iconState == .fetching }

    var body: some View {
        Section {
            HStack(spacing: Theme.space3) {
                TypeTile(kind: ItemKind(editor.type), size: 44, iconPNG: editor.iconBase64, identifier: "editor.icon.preview")
                VStack(alignment: .leading, spacing: 2) {
                    Text(editor.iconPNG == nil ? "No icon" : (editor.iconSource == "custom" ? "Your image" : "From the website"))
                        .font(.body)
                    if isFetching {
                        HStack(spacing: Theme.space2) {
                            ProgressView().controlSize(.small)
                            Text("Fetching…").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("editor.icon.progress")
                    }
                }
                Spacer(minLength: 0)
            }
            Button { Task { await editor.fetchIcon() } } label: { Label("Fetch icon", systemImage: "arrow.down.circle") }
                .buttonStyle(.borderless)
                .disabled(!editor.canFetchIcon)
                .accessibilityIdentifier("editor.icon.fetch")
            chooseButton
            if editor.iconPNG != nil {
                Button(role: .destructive) { editor.removeIcon() } label: { Label("Remove", systemImage: "trash") }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("editor.icon.remove")
            }
            if case .failed(let message) = editor.iconState {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote).foregroundStyle(Theme.danger)
                    .accessibilityIdentifier("editor.icon.message")
            }
        } header: {
            Text("Icon")
        } footer: {
            Text("Contacts the website you entered, directly, to get its icon. UrKey sends nothing else.")
        }
        #if os(macOS)
        .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.image]) { result in importFile(result) }
        #else
        .onChange(of: photo) { _, item in if let item { Task { await load(item) } } }
        #endif
    }

    @ViewBuilder private var chooseButton: some View {
        #if os(macOS)
        Button { choosingImage = true } label: { Label("Choose image…", systemImage: "photo") }
            .buttonStyle(.borderless).accessibilityIdentifier("editor.icon.choose")
        #else
        PhotosPicker(selection: $photo, matching: .images) { Label("Choose image…", systemImage: "photo") }
            .buttonStyle(.borderless).accessibilityIdentifier("editor.icon.choose")
        #endif
    }

    #if os(macOS)
    /// The open panel hands over a security-scoped URL; the image is read once and the access ends.
    private func importFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url) { editor.setCustomIcon(imageData: data) } else {
            editor.setCustomIcon(imageData: Data())
        }
    }
    #else
    private func load(_ item: PhotosPickerItem) async {
        defer { photo = nil }
        editor.setCustomIcon(imageData: (try? await item.loadTransferable(type: Data.self)) ?? Data())
    }
    #endif
}
