import Testing
import Foundation
@testable import StandupBuddy

@Suite("SongLineRenderer")
struct SongLineRendererTests {
    let creepy = SongOfDay(
        artist: "Mono Puff",
        title: "Creepy",
        appleMusicID: "123",
        appleMusicURL: "https://music.apple.com/us/song/creepy/123",
        youtubeURL: "https://www.youtube.com/watch?v=cng85fJjkNg",
        notes: "Side project from John F. of TMBG"
    )
    let playlist = "https://music.apple.com/us/playlist/song-of-the-day/pl.u-mjmJFgNG2J"

    @Test("default template renders the full example line")
    func fullExample() {
        let out = SongLineRenderer.render(template: "", song: creepy, playlistURL: playlist, flavor: .slack)
        #expect(out == "🎵 [Mono Puff - Creepy](https://www.youtube.com/watch?v=cng85fJjkNg) 🎵 - Side project from John F. of TMBG - [Playlist](https://music.apple.com/us/playlist/song-of-the-day/pl.u-mjmJFgNG2J)")
    }

    @Test("song link prefers YouTube over Apple Music")
    func youtubePreferred() {
        let out = SongLineRenderer.render(template: "{{song_link}}", song: creepy, playlistURL: "", flavor: .slack)
        #expect(out == "[Mono Puff - Creepy](https://www.youtube.com/watch?v=cng85fJjkNg)")
    }

    @Test("song link falls back to Apple Music without a YouTube URL")
    func appleMusicFallback() {
        var song = creepy
        song.youtubeURL = ""
        let out = SongLineRenderer.render(template: "{{song_link}}", song: song, playlistURL: "", flavor: .slack)
        #expect(out == "[Mono Puff - Creepy](https://music.apple.com/us/song/creepy/123)")
    }

    @Test("song link degrades to plain text with no URLs at all")
    func noLinks() {
        var song = creepy
        song.youtubeURL = ""
        song.appleMusicURL = ""
        let out = SongLineRenderer.render(template: "{{song_link}}", song: song, playlistURL: "", flavor: .slack)
        #expect(out == "Mono Puff - Creepy")
    }

    @Test("empty notes collapse the doubled separator")
    func emptyNotes() {
        var song = creepy
        song.notes = ""
        let out = SongLineRenderer.render(template: "", song: song, playlistURL: playlist, flavor: .slack)
        #expect(out == "🎵 [Mono Puff - Creepy](https://www.youtube.com/watch?v=cng85fJjkNg) 🎵 - [Playlist](https://music.apple.com/us/playlist/song-of-the-day/pl.u-mjmJFgNG2J)")
    }

    @Test("empty playlist trims the trailing separator")
    func emptyPlaylist() {
        let out = SongLineRenderer.render(template: "", song: creepy, playlistURL: "", flavor: .slack)
        #expect(out == "🎵 [Mono Puff - Creepy](https://www.youtube.com/watch?v=cng85fJjkNg) 🎵 - Side project from John F. of TMBG")
    }

    @Test("no notes and no playlist leaves just the emoji-wrapped link")
    func bothEmpty() {
        var song = creepy
        song.notes = ""
        let out = SongLineRenderer.render(template: "", song: song, playlistURL: "", flavor: .slack)
        #expect(out == "🎵 [Mono Puff - Creepy](https://www.youtube.com/watch?v=cng85fJjkNg) 🎵")
    }

    @Test("github flavor emits the same CommonMark link")
    func githubFlavor() {
        let out = SongLineRenderer.render(template: "{{song_link}}", song: creepy, playlistURL: "", flavor: .github)
        #expect(out == "[Mono Puff - Creepy](https://www.youtube.com/watch?v=cng85fJjkNg)")
    }

    @Test("custom template with artist/title/notes tokens")
    func customTemplate() {
        let out = SongLineRenderer.render(template: "{{artist}} — {{title}} ({{notes}})", song: creepy, playlistURL: playlist, flavor: .slack)
        #expect(out == "Mono Puff — Creepy (Side project from John F. of TMBG)")
    }

    @Test("unknown tokens survive for the text replacement engine")
    func unknownTokensSurvive() {
        let out = SongLineRenderer.render(template: "{{song_link}} shared on {{format_date('%A')}}", song: creepy, playlistURL: "", flavor: .slack)
        #expect(out.contains("{{format_date('%A')}}"))
    }
}
