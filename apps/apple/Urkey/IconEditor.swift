import SwiftUI
#if os(iOS)
import PhotosUI
#endif
import UniformTypeIdentifiers
import UrkeyAppModel
import UrkeyKit

/// The editor's header for a login (screens.md §3.9, ADR 0026): the 44 pt icon tile is the control.
/// Mac: hovering dims it and shows a pencil. iPhone and iPad: a small pencil badge is always there.
/// Clicking opens a menu: fetch (or refresh) from the website, choose from the built-in collection,
/// choose an image, remove. Fetching is the only thing here that contacts a site, and only when chosen
/// (plus the one automatic attempt when a new login is first saved, ADR 0026).
struct IconEditorHeader: View {
    @Bindable var editor: ItemEditorModel
    let heading: String
    @State private var showCollection = false
    @State private var hovering = false
    #if os(macOS)
    @State private var choosingImage = false
    #else
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    #endif

    #if os(macOS)
    private let tileSize: CGFloat = 60
    #else
    private let tileSize: CGFloat = 44
    #endif

    private var isFetching: Bool { editor.iconState == .fetching }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            #if os(macOS)
            // Mac (native-ui-refresh.md): the 60 pt icon control and the large filled title field.
            Text(heading).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text2)
                .accessibilityIdentifier("editor.heading")
            HStack(spacing: Theme.space3) {
                menu
                EditorTitleField(title: $editor.title)
            }
            #else
            HStack(spacing: Theme.space3) {
                menu
                Text(heading)
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("editor.heading")
            }
            #endif
            if case .failed(let message) = editor.iconState {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote).foregroundStyle(Theme.danger)
                    .accessibilityIdentifier("editor.icon.message")
            }
            Text("Fetching contacts the website you entered, directly. UrKey sends nothing else.")
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("editor.icon.caption")
        }
        .sheet(isPresented: $showCollection) { BuiltinIconPicker(editor: editor, isPresented: $showCollection) }
        #if os(macOS)
        .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.image]) { result in importFile(result) }
        #else
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in if let item { Task { await load(item) } } }
        #endif
    }

    private var menu: some View {
        Menu {
            Button(editor.iconWasFetched ? "Refresh from website" : "Fetch from website") { Task { await editor.fetchIcon() } }
                .disabled(!editor.canFetchIcon)
                .help("Contacts the website you entered, directly. UrKey sends nothing else.")
                .accessibilityIdentifier("editor.icon.fetch")
            Button("Choose from collection…") { showCollection = true }
                .accessibilityIdentifier("editor.icon.collection")
            Button("Choose image…") {
                #if os(macOS)
                choosingImage = true
                #else
                choosingPhoto = true
                #endif
            }
            .accessibilityIdentifier("editor.icon.choose")
            if editor.iconPNG != nil {
                Button("Remove icon", role: .destructive) { editor.removeIcon() }
                    .accessibilityIdentifier("editor.icon.remove")
            }
        } label: {
            TypeTile(kind: ItemKind(editor.type), size: tileSize, iconPNG: editor.iconBase64, letterTitle: editor.title, identifier: "editor.icon.preview", decorative: false, accessibilityText: "Change icon")
                .overlay { affordance }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        #if os(macOS)
        .onHover { hovering = $0 }
        #endif
        .accessibilityLabel("Change icon")
        .accessibilityIdentifier("editor.icon.button")
    }

    /// Mac: a dim and a pencil on hover. iOS: a small pencil badge at all times.
    @ViewBuilder private var affordance: some View {
        if isFetching {
            ZStack {
                RoundedRectangle(cornerRadius: tileSize * 0.28, style: .continuous).fill(.black.opacity(0.35))
                ProgressView().controlSize(.small).tint(.white)
            }
            .frame(width: tileSize, height: tileSize)
            .allowsHitTesting(false)
            .accessibilityIdentifier("editor.icon.progress")
        }
        #if os(macOS)
        if hovering && !isFetching {
            ZStack {
                RoundedRectangle(cornerRadius: tileSize * 0.28, style: .continuous).fill(.black.opacity(0.45))
                Image(systemName: "pencil").font(.system(size: tileSize * 0.4, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: tileSize, height: tileSize)
            .allowsHitTesting(false)
        }
        #else
        Image(systemName: "pencil.circle.fill")
            .font(.system(size: 18))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Theme.accent)
            .background(Circle().fill(.white).padding(2))
            .offset(x: 16, y: 16)
            .allowsHitTesting(false)
        #endif
    }

    #if os(macOS)
    /// The open panel hands over a security-scoped URL; the image is read once and the access ends.
    private func importFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        editor.setCustomIcon(imageData: (try? Data(contentsOf: url)) ?? Data())
    }
    #else
    private func load(_ item: PhotosPickerItem) async {
        defer { photo = nil }
        editor.setCustomIcon(imageData: (try? await item.loadTransferable(type: Data.self)) ?? Data())
    }
    #endif
}

/// "Choose from collection…": a grid of the built-in icons (ADR 0026). Picking one applies it and closes.
struct BuiltinIconPicker: View {
    let editor: ItemEditorModel
    @Binding var isPresented: Bool
    private let columns = [GridItem(.adaptive(minimum: 72), spacing: Theme.space3)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: Theme.space3) {
                    ForEach(BuiltinIcon.all) { icon in
                        Button {
                            if editor.setBuiltinIcon(id: icon.id) { isPresented = false }
                        } label: {
                            VStack(spacing: Theme.space1) {
                                BuiltinIconTile(icon: icon, size: 48)
                                Text(icon.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.space1)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(icon.label)
                        .accessibilityIdentifier("editor.icon.builtin.\(icon.id)")
                    }
                }
                .padding(Theme.space4)
            }
            .navigationTitle("Choose an icon")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isPresented = false }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("editor.icon.collection.cancel")
                }
            }
        }
        .frame(minWidth: 360, minHeight: 380)
        .accessibilityIdentifier("editor.icon.collection.sheet")
    }
}
