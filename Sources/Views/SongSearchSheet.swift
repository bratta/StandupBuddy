import SwiftUI

/// Apple Music catalog search results for an artist + title, presented as a
/// sheet. Picking a result hands the match back to the caller.
struct SongSearchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let searchTerm: String
    var onSelect: (SongSearchResult) -> Void

    @State private var results: [SongSearchResult] = []
    @State private var errorMessage: String? = nil
    @State private var isLoading = true

    var body: some View {
        VStack(spacing: 0) {
            Text("Apple Music results for \u{201C}\(searchTerm)\u{201D}")
                .font(.headline)
                .padding()

            Divider()

            if isLoading {
                ProgressView("Searching…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("Search failed", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                ContentUnavailableView("No matches", systemImage: "music.note")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(results) { result in
                    Button {
                        onSelect(result)
                        dismiss()
                    } label: {
                        resultRow(result)
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
        }
        .frame(width: 440, height: 380)
        .task { await search() }
    }

    private func resultRow(_ result: SongSearchResult) -> some View {
        HStack(spacing: 10) {
            AsyncImage(url: result.artworkURL) { image in
                image.resizable()
            } placeholder: {
                Image(systemName: "music.note")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor))
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 4))

            VStack(alignment: .leading, spacing: 2) {
                Text(result.title)
                    .font(.body)
                Text(result.album.isEmpty ? result.artist : "\(result.artist) — \(result.album)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }

    private func search() async {
        isLoading = true
        defer { isLoading = false }
        do {
            results = try await model.musicService.search(term: searchTerm)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
