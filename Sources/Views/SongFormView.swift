import SwiftUI

/// Opens a YouTube results page in the browser so the user can copy the video
/// URL back into the form — no YouTube API involved.
enum YouTubeSearch {
    static func open(artist: String, title: String) {
        let query = "\(artist) \(title)".trimmingCharacters(in: .whitespaces)
        var components = URLComponents(string: "https://www.youtube.com/results")!
        components.queryItems = [URLQueryItem(name: "search_query", value: query)]
        if let url = components.url {
            NSWorkspace.shared.open(url)
        }
    }
}

struct SongFormView: View {
    @Environment(AppModel.self) private var model

    @State private var date: Date = .now
    @State private var artist: String = ""
    @State private var title: String = ""
    @State private var youtubeURL: String = ""
    @State private var notes: String = ""
    @State private var appleMusicID: String = ""
    @State private var appleMusicURL: String = ""
    @State private var matchedArtist: String = ""
    @State private var matchedTitle: String = ""
    @State private var showSearchSheet = false

    private var hasSong: Bool {
        !artist.trimmingCharacters(in: .whitespaces).isEmpty
            || !title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var canSearch: Bool {
        !artist.trimmingCharacters(in: .whitespaces).isEmpty
            && !title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                DatePickerButton(selection: $date)

                if !appleMusicID.isEmpty {
                    Label("Matched on Apple Music", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                Spacer()

                Button("Add") { addSong() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasSong)
            }

            HStack(spacing: 10) {
                TextField("Artist", text: $artist)
                    .textFieldStyle(.roundedBorder)
                TextField("Song title", text: $title)
                    .textFieldStyle(.roundedBorder)
                Button("Search Apple Music") { showSearchSheet = true }
                    .disabled(!canSearch)
            }

            HStack(spacing: 10) {
                TextField("YouTube URL (paste from browser)", text: $youtubeURL)
                    .textFieldStyle(.roundedBorder)
                Button("Search YouTube") { YouTubeSearch.open(artist: artist, title: title) }
                    .disabled(!canSearch)
            }

            TextField("Notes (optional)", text: $notes)
                .textFieldStyle(.roundedBorder)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(8)
        .sheet(isPresented: $showSearchSheet) {
            SongSearchSheet(searchTerm: "\(artist) \(title)") { result in
                artist = result.artist
                title = result.title
                matchedArtist = result.artist
                matchedTitle = result.title
                appleMusicID = result.id
                appleMusicURL = result.url
            }
            .environment(model)
        }
        .onChange(of: artist) { _, _ in clearStaleMatch() }
        .onChange(of: title) { _, _ in clearStaleMatch() }
    }

    /// Manual edits invalidate a previously picked catalog match — but the
    /// canonicalizing writes from the search sheet itself must not.
    private func clearStaleMatch() {
        guard !appleMusicID.isEmpty else { return }
        guard artist != matchedArtist || title != matchedTitle else { return }
        appleMusicID = ""
        appleMusicURL = ""
    }

    private func addSong() {
        guard hasSong else { return }
        let song = SongOfDay(
            date: date,
            artist: artist.trimmingCharacters(in: .whitespaces),
            title: title.trimmingCharacters(in: .whitespaces),
            appleMusicID: appleMusicID,
            appleMusicURL: appleMusicURL,
            youtubeURL: youtubeURL.trimmingCharacters(in: .whitespaces),
            notes: notes.trimmingCharacters(in: .whitespaces)
        )
        Task {
            if let saved = await model.addSong(song),
               !saved.appleMusicID.isEmpty, !model.songPlaylistID.isEmpty {
                await model.addSongToPlaylist(saved)
            }
        }
        date = .now
        artist = ""
        title = ""
        youtubeURL = ""
        notes = ""
        appleMusicID = ""
        appleMusicURL = ""
    }
}
