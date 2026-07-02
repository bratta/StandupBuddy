import SwiftUI

struct SongOfDayView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            SongFormView()
                .padding([.horizontal, .top])

            Divider().padding(.top, 8)

            if let warning = model.songPlaylistWarning {
                warningBanner(warning)
                Divider()
            }

            if model.songs.isEmpty {
                ContentUnavailableView("No songs yet", systemImage: "music.note.list")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(model.songs) { song in
                            SongRowView(song: song, onEditStart: {
                                proxy.scrollTo(song.id, anchor: .top)
                            })
                            .listRowSeparator(.visible)
                        }
                    }
                    .listStyle(.plain)
                    .onChange(of: model.totalSongCount) { _, _ in
                        if let firstId = model.songs.first?.id {
                            proxy.scrollTo(firstId, anchor: .top)
                        }
                    }
                }

                paginationBar
            }
        }
        .task { await model.loadSongs() }
    }

    private func warningBanner(_ warning: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(warning)
                .font(.callout)
            Spacer()
            Button {
                model.songPlaylistWarning = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.yellow.opacity(0.12))
    }

    private var paginationBar: some View {
        HStack(spacing: 12) {
            Button(action: { Task { await model.goToSongPage(0) } }) {
                Image(systemName: "chevron.backward.2")
            }
            .disabled(model.songPage == 0)

            Button(action: { Task { await model.goToSongPage(model.songPage - 1) } }) {
                Image(systemName: "chevron.backward")
            }
            .disabled(model.songPage == 0)

            Text("Page \(model.songPage + 1) of \(model.songPageCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minWidth: 80)

            Button(action: { Task { await model.goToSongPage(model.songPage + 1) } }) {
                Image(systemName: "chevron.forward")
            }
            .disabled(model.songPage >= model.songPageCount - 1)

            Button(action: { Task { await model.goToSongPage(model.songPageCount - 1) } }) {
                Image(systemName: "chevron.forward.2")
            }
            .disabled(model.songPage >= model.songPageCount - 1)
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 6)
        .padding(.horizontal)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}
