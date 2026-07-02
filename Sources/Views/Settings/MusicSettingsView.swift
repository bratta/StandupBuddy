import SwiftUI

struct MusicSettingsView: View {
    @Environment(AppModel.self) private var model

    @State private var playlists: [PlaylistInfo] = []
    @State private var playlistError: String? = nil
    @State private var isAuthorized: Bool = false
    @State private var shareURLNote: String? = nil

    var body: some View {
        Form {
            Section {
                if isAuthorized {
                    playlistPicker
                } else {
                    HStack {
                        Text("Apple Music access not authorized")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Request Access") {
                            Task {
                                isAuthorized = await model.musicService.requestAuthorization()
                                if isAuthorized { await loadPlaylists() }
                            }
                        }
                    }
                    if !model.songPlaylistName.isEmpty {
                        LabeledContent("Archive playlist", value: model.songPlaylistName)
                    }
                }
                if let playlistError {
                    Text(playlistError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Apple Music")
            } footer: {
                Text("Songs of the day are added to the archive playlist automatically. Requires an Apple Music subscription and a build signed with a MusicKit-enabled App ID.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                TextField("Playlist share URL", text: Binding(
                    get: { model.songPlaylistShareURL },
                    set: { v in Task { await model.setStringSetting(key: Setting.songPlaylistShareURLKey, value: v) } }
                ), prompt: Text("https://music.apple.com/us/playlist/…"))
                if let shareURLNote {
                    Text(shareURLNote)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                TextField("Song line template", text: Binding(
                    get: { model.songLineTemplate },
                    set: { v in Task { await model.setStringSetting(key: Setting.songLineTemplateKey, value: v) } }
                ), prompt: Text(Setting.songLineTemplateDefault))
            } header: {
                Text("Standup Output")
            } footer: {
                Text("The share URL becomes the {{playlist_link}} in your standup (Share Playlist → Copy Link in Music). The template supports {{song_link}}, {{artist}}, {{title}}, {{notes}}, and {{playlist_link}}; empty parts and their \" - \" separators are dropped automatically. Leave blank for the default. Text replacements like {{format_date('%A')}} also work.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
        .task {
            isAuthorized = model.musicService.isAuthorized
            if isAuthorized { await loadPlaylists() }
        }
    }

    private var playlistPicker: some View {
        Picker("Archive playlist", selection: Binding(
            get: { model.songPlaylistID },
            set: { id in
                let name = playlists.first(where: { $0.id == id })?.name ?? ""
                Task {
                    await model.setStringSetting(key: Setting.songPlaylistIDKey, value: id)
                    await model.setStringSetting(key: Setting.songPlaylistNameKey, value: name)
                    guard !id.isEmpty else {
                        shareURLNote = nil
                        return
                    }
                    if let shareURL = await model.musicService.shareURL(forPlaylistID: id) {
                        await model.setStringSetting(key: Setting.songPlaylistShareURLKey, value: shareURL)
                        shareURLNote = nil
                    } else {
                        shareURLNote = "This playlist has no public share link yet. In Music, right-click the playlist → Share Playlist, then paste the link here."
                    }
                }
            }
        )) {
            Text("None").tag("")
            // Keep a stale selection visible (renamed/deleted playlists) so the
            // picker doesn't silently blank it out.
            if !model.songPlaylistID.isEmpty && !playlists.contains(where: { $0.id == model.songPlaylistID }) {
                Text(model.songPlaylistName.isEmpty ? "Unknown playlist" : model.songPlaylistName)
                    .tag(model.songPlaylistID)
            }
            ForEach(playlists) { playlist in
                Text(playlist.name).tag(playlist.id)
            }
        }
    }

    private func loadPlaylists() async {
        do {
            playlists = try await model.musicService.libraryPlaylists()
            playlistError = nil
        } catch {
            playlistError = error.localizedDescription
        }
    }
}
