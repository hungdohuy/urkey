import SwiftUI

/// The licenses of the open source parts, from the text files inside the app (screens.md §3.13, About). A released Mac app carries
/// the full list (`scripts/apple.sh dmg`); every build has at least the icons' license.
struct LicensesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var paragraphs: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Open source licenses").font(.title3.weight(.semibold)).accessibilityIdentifier("licenses.title")
            ScrollView {
                // In pieces and lazy: the full list is about 1.6 MB of text.
                LazyVStack(alignment: .leading, spacing: Theme.space3) {
                    ForEach(paragraphs.indices, id: \.self) { index in
                        Text(verbatim: paragraphs[index]).font(.caption).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(Theme.space3)
            }
            #if os(macOS)
            .clipShape(.rect(cornerRadius: Theme.radiusL)).cardSurface()
            #else
            .background(.quaternary, in: RoundedRectangle(cornerRadius: Theme.radiusS))
            #endif
            HStack {
                Spacer()
                Button("Close") { dismiss() }.dialogButton().keyboardShortcut(.cancelAction).accessibilityIdentifier("licenses.close")
            }
        }
        .padding(Theme.space6)
        #if os(macOS)
        .frame(width: 520, height: 480).dialogPage()
        #endif
        .task { paragraphs = await Task.detached { Self.load() }.value }
    }

    nonisolated static func load() -> [String] {
        let full = text("Third-party licenses")   // already has the icons' license in it
        return [text("LICENSE"), full ?? text("Lucide-LICENSE").map { "Icons: Lucide\n\n\($0)" }]
            .compactMap(\.self)
            .flatMap { $0.components(separatedBy: "\n\n") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private nonisolated static func text(_ name: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
