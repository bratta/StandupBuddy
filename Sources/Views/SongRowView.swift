import SwiftUI

struct SongRowView: View {
    @Environment(AppModel.self) private var model
    var song: SongOfDay

    @State private var editedDate: Date
    @State private var editedArtist: String
    @State private var editedTitle: String
    @State private var editedYoutubeURL: String
    @State private var editedNotes: String
    @State private var editedAppleMusicID: String
    @State private var editedAppleMusicURL: String
    @State private var matchedArtist: String = ""
    @State private var matchedTitle: String = ""
    @State private var isEditing: Bool = false
    @State private var showDeleteConfirm: Bool = false
    @State private var showSearchSheet = false

    var onEditStart: () -> Void = {}

    init(song: SongOfDay, onEditStart: @escaping () -> Void = {}) {
        self.song = song
        self.onEditStart = onEditStart
        _editedDate = State(initialValue: song.date)
        _editedArtist = State(initialValue: song.artist)
        _editedTitle = State(initialValue: song.title)
        _editedYoutubeURL = State(initialValue: song.youtubeURL)
        _editedNotes = State(initialValue: song.notes)
        _editedAppleMusicID = State(initialValue: song.appleMusicID)
        _editedAppleMusicURL = State(initialValue: song.appleMusicURL)
    }

    var body: some View {
        Group {
            if isEditing {
                editingView
            } else {
                displayView
            }
        }
        .onChange(of: isEditing) { _, editing in
            if editing { onEditStart() }
        }
        .contextMenu {
            Button("Edit") { isEditing = true }
            Button("Repeat Today") { repeatToday() }
            Divider()
            if !song.addedToPlaylist && !song.appleMusicID.isEmpty {
                Button("Add to Playlist") {
                    Task { await model.addSongToPlaylist(song) }
                }
            }
            if !song.appleMusicURL.isEmpty, let url = URL(string: song.appleMusicURL) {
                Button("Open in Apple Music") { NSWorkspace.shared.open(url) }
            }
            if !song.youtubeURL.isEmpty, let url = URL(string: song.youtubeURL) {
                Button("Open on YouTube") { NSWorkspace.shared.open(url) }
            }
            Divider()
            Button("Delete", role: .destructive) {
                Task { await model.deleteSong(song) }
            }
        }
        .confirmationDialog("Delete this song?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await model.deleteSong(song) } }
        } message: {
            Text(song.displayName)
        }
        .sheet(isPresented: $showSearchSheet) {
            SongSearchSheet(searchTerm: "\(editedArtist) \(editedTitle)") { result in
                editedArtist = result.artist
                editedTitle = result.title
                matchedArtist = result.artist
                matchedTitle = result.title
                editedAppleMusicID = result.id
                editedAppleMusicURL = result.url
            }
            .environment(model)
        }
    }

    private var displayView: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "music.note")
                .foregroundStyle(.secondary)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(song.displayName)
                    .font(.body)
                if !song.notes.isEmpty {
                    Text(song.notes)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                HStack(spacing: 6) {
                    Text(song.date.formatted(.dateTime.month(.wide).day().year()))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !song.youtubeURL.isEmpty {
                        badge("YouTube", color: .red)
                    }
                    if !song.appleMusicID.isEmpty {
                        badge("Apple Music", color: .pink)
                    }
                    if song.addedToPlaylist {
                        badge("In Playlist", color: .green)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { isEditing = true }

            Spacer()

            Button("Edit") { isEditing = true }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var editingView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                DatePickerButton(selection: $editedDate)

                Spacer()

                Button("Delete", role: .destructive) { showDeleteConfirm = true }
                    .buttonStyle(.bordered)

                Button("Save") { saveEdit() }
                    .buttonStyle(.borderedProminent)

                Button("Cancel") { cancelEdit() }
                    .buttonStyle(.bordered)
            }

            HStack(spacing: 10) {
                TextField("Artist", text: $editedArtist)
                    .textFieldStyle(.roundedBorder)
                TextField("Song title", text: $editedTitle)
                    .textFieldStyle(.roundedBorder)
                Button("Search Apple Music") { showSearchSheet = true }
                    .disabled(editedArtist.isEmpty || editedTitle.isEmpty)
            }
            .onChange(of: editedArtist) { _, _ in clearStaleMatch() }
            .onChange(of: editedTitle) { _, _ in clearStaleMatch() }

            HStack(spacing: 10) {
                TextField("YouTube URL", text: $editedYoutubeURL)
                    .textFieldStyle(.roundedBorder)
                Button("Search YouTube") { YouTubeSearch.open(artist: editedArtist, title: editedTitle) }
                    .disabled(editedArtist.isEmpty || editedTitle.isEmpty)
            }

            TextField("Notes (optional)", text: $editedNotes)
                .textFieldStyle(.roundedBorder)
        }
        .padding(.vertical, 4)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .cornerRadius(3)
    }

    /// Manual edits invalidate a previously picked catalog match — but the
    /// canonicalizing writes from the search sheet itself must not.
    private func clearStaleMatch() {
        guard !editedAppleMusicID.isEmpty else { return }
        guard editedArtist != matchedArtist || editedTitle != matchedTitle else { return }
        // Only clear a match picked during this edit session; the row's saved
        // match is re-derived on save from whether artist/title still agree.
        editedAppleMusicID = ""
        editedAppleMusicURL = ""
    }

    /// The low-friction way to repeat a song: move its date to today.
    private func repeatToday() {
        var updated = song
        updated.date = .now
        Task { await model.updateSong(updated) }
    }

    private func saveEdit() {
        var updated = song
        updated.date = editedDate
        updated.artist = editedArtist.trimmingCharacters(in: .whitespaces)
        updated.title = editedTitle.trimmingCharacters(in: .whitespaces)
        updated.youtubeURL = editedYoutubeURL.trimmingCharacters(in: .whitespaces)
        updated.notes = editedNotes.trimmingCharacters(in: .whitespaces)
        if updated.appleMusicID != editedAppleMusicID {
            updated.appleMusicID = editedAppleMusicID
            updated.appleMusicURL = editedAppleMusicURL
            updated.addedToPlaylist = false
        }
        Task { await model.updateSong(updated) }
        isEditing = false
    }

    private func cancelEdit() {
        editedDate = song.date
        editedArtist = song.artist
        editedTitle = song.title
        editedYoutubeURL = song.youtubeURL
        editedNotes = song.notes
        editedAppleMusicID = song.appleMusicID
        editedAppleMusicURL = song.appleMusicURL
        isEditing = false
    }
}
