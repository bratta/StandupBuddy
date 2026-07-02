import Foundation
import MusicKit

/// An Apple Music catalog match, decoupled from MusicKit types so views and
/// models never import MusicKit directly.
struct SongSearchResult: Identifiable, Sendable, Equatable {
    let id: String
    let artist: String
    let title: String
    let album: String
    let url: String
    let artworkURL: URL?
}

/// A library playlist the user can pick as the Song of the Day archive.
struct PlaylistInfo: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
}

enum MusicServiceError: LocalizedError {
    case notAuthorized
    case playlistNotFound

    var errorDescription: String? {
        switch self {
        case .notAuthorized:
            return "Apple Music access has not been authorized. Grant access in Settings → Music."
        case .playlistNotFound:
            return "The selected playlist was not found in your Music library. Pick it again in Settings → Music."
        }
    }
}

/// Thin wrapper around MusicKit: catalog search, library playlist listing, and
/// adding songs to a library playlist. Requires an Apple Music subscription and
/// a MusicKit-enabled App ID (the automatic developer token comes from code
/// signing) — errors are surfaced to the UI rather than handled here.
@MainActor
final class MusicService {
    var authorizationStatus: MusicAuthorization.Status {
        MusicAuthorization.currentStatus
    }

    var isAuthorized: Bool {
        MusicAuthorization.currentStatus == .authorized
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        await MusicAuthorization.request() == .authorized
    }

    func search(term: String, limit: Int = 10) async throws -> [SongSearchResult] {
        try await ensureAuthorized()
        var request = MusicCatalogSearchRequest(term: term, types: [Song.self])
        request.limit = limit
        do {
            let response = try await request.response()
            APILogger.shared.log(
                level: .success, source: "Apple Music", method: "SEARCH",
                url: "musickit://catalog/search?term=\(term)",
                message: "Found \(response.songs.count) song(s)"
            )
            return response.songs.map { song in
                SongSearchResult(
                    id: song.id.rawValue,
                    artist: song.artistName,
                    title: song.title,
                    album: song.albumTitle ?? "",
                    url: song.url?.absoluteString ?? "",
                    artworkURL: song.artwork?.url(width: 80, height: 80)
                )
            }
        } catch {
            APILogger.shared.log(
                level: .error, source: "Apple Music", method: "SEARCH",
                url: "musickit://catalog/search?term=\(term)",
                message: "Search failed: \(error.localizedDescription)"
            )
            throw error
        }
    }

    /// Playlists come from the Apple Music REST API rather than
    /// `MusicLibraryRequest<Playlist>`: the latter returns local Music-library
    /// IDs that the REST tracks endpoint (used by `addSong`) rejects. The API's
    /// global `p.xxx` IDs work for both listing and adding.
    func libraryPlaylists() async throws -> [PlaylistInfo] {
        try await ensureAuthorized()
        let endpoint = "https://api.music.apple.com/v1/me/library/playlists"
        do {
            var playlists: [PlaylistInfo] = []
            var nextPath: String? = "/v1/me/library/playlists?limit=100"
            while let path = nextPath {
                guard let url = URL(string: "https://api.music.apple.com\(path)") else { break }
                let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
                let page = try JSONDecoder().decode(LibraryPlaylistsPage.self, from: response.data)
                playlists += page.data
                    .filter { $0.attributes?.canEdit ?? true }
                    .map { PlaylistInfo(id: $0.id, name: $0.attributes?.name ?? "Untitled") }
                nextPath = page.next
            }
            APILogger.shared.log(
                level: .success, source: "Apple Music", method: "GET",
                url: endpoint,
                message: "Fetched \(playlists.count) editable playlist(s)"
            )
            return playlists.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch {
            APILogger.shared.log(
                level: .error, source: "Apple Music", method: "GET",
                url: endpoint,
                message: "Playlist fetch failed: \(error.localizedDescription)"
            )
            throw error
        }
    }

    /// The public share URL for a library playlist — the `url` of its catalog
    /// counterpart, which only exists once the playlist has been shared in
    /// Music. Best-effort: returns nil for never-shared playlists.
    func shareURL(forPlaylistID playlistID: String) async -> String? {
        let endpoint = "https://api.music.apple.com/v1/me/library/playlists/\(playlistID)/catalog"
        guard let url = URL(string: endpoint) else { return nil }
        do {
            let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
            let page = try JSONDecoder().decode(CatalogPlaylistPage.self, from: response.data)
            let shareURL = page.data.first?.attributes?.url
            APILogger.shared.log(
                level: .success, source: "Apple Music", method: "GET",
                url: endpoint, statusCode: response.urlResponse.statusCode,
                message: shareURL.map { "Share URL: \($0)" } ?? "Playlist has no share URL"
            )
            return shareURL
        } catch {
            APILogger.shared.log(
                level: .error, source: "Apple Music", method: "GET",
                url: endpoint,
                message: "No catalog version (playlist likely never shared): \(error.localizedDescription)"
            )
            return nil
        }
    }

    private struct CatalogPlaylistPage: Decodable {
        struct Item: Decodable {
            struct Attributes: Decodable {
                let url: String?
            }
            let attributes: Attributes?
        }
        let data: [Item]
    }

    private struct LibraryPlaylistsPage: Decodable {
        struct Item: Decodable {
            struct Attributes: Decodable {
                let name: String
                let canEdit: Bool?
            }
            let id: String
            let attributes: Attributes?
        }
        let data: [Item]
        let next: String?
    }

    /// `MusicLibrary.add(_:to:)` is unavailable on macOS, so this goes through
    /// the Apple Music REST API instead. `MusicDataRequest` attaches the
    /// automatic developer + user tokens for us.
    func addSong(catalogID: String, toPlaylistID playlistID: String) async throws {
        try await ensureAuthorized()
        let endpoint = "https://api.music.apple.com/v1/me/library/playlists/\(playlistID)/tracks"
        guard let url = URL(string: endpoint) else {
            throw MusicServiceError.playlistNotFound
        }
        do {
            var urlRequest = URLRequest(url: url)
            urlRequest.httpMethod = "POST"
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlRequest.httpBody = try JSONEncoder().encode(
                PlaylistTracksBody(data: [.init(id: catalogID, type: "songs")])
            )
            let response = try await MusicDataRequest(urlRequest: urlRequest).response()
            APILogger.shared.log(
                level: .success, source: "Apple Music", method: "POST",
                url: endpoint, statusCode: response.urlResponse.statusCode,
                message: "Added song \(catalogID) to playlist"
            )
        } catch {
            APILogger.shared.log(
                level: .error, source: "Apple Music", method: "POST",
                url: endpoint,
                message: "Playlist add failed: \(error.localizedDescription)"
            )
            throw error
        }
    }

    private struct PlaylistTracksBody: Encodable {
        struct Item: Encodable {
            let id: String
            let type: String
        }
        let data: [Item]
    }

    /// Prompts for authorization on first use; throws if the user has denied it.
    private func ensureAuthorized() async throws {
        switch MusicAuthorization.currentStatus {
        case .authorized:
            return
        case .notDetermined:
            guard await requestAuthorization() else { throw MusicServiceError.notAuthorized }
        default:
            throw MusicServiceError.notAuthorized
        }
    }
}
