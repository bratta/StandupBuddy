import Foundation

/// Renders the Song of the Day output line from the user-editable template.
///
/// Supported tokens: `{{song_link}}`, `{{artist}}`, `{{title}}`, `{{notes}}`,
/// `{{playlist_link}}`. Any other `{{...}}` token is left untouched so the line
/// can still flow through `TextReplacementEngine` afterwards.
struct SongLineRenderer {
    static func render(template: String, song: SongOfDay, playlistURL: String, flavor: MarkdownFlavor) -> String {
        let effectiveTemplate = template.isEmpty ? Setting.songLineTemplateDefault : template

        let songLink: String
        let url = song.youtubeURL.isEmpty ? song.appleMusicURL : song.youtubeURL
        if url.isEmpty {
            songLink = song.displayName
        } else {
            songLink = flavor.link(text: song.displayName, url: url)
        }

        let playlistLink = playlistURL.isEmpty ? "" : flavor.link(text: "Playlist", url: playlistURL)

        var line = effectiveTemplate
            .replacingOccurrences(of: "{{song_link}}", with: songLink)
            .replacingOccurrences(of: "{{artist}}", with: song.artist)
            .replacingOccurrences(of: "{{title}}", with: song.title)
            .replacingOccurrences(of: "{{notes}}", with: song.notes)
            .replacingOccurrences(of: "{{playlist_link}}", with: playlistLink)

        // Empty tokens leave doubled-up " - " separators (and stray leading/trailing
        // ones); collapse them so "no notes, no playlist" degrades gracefully.
        line = replace(line, pattern: #"( - )(?:\s*- )+"#, template: "$1")
        line = replace(line, pattern: #"^\s*-\s+"#, template: "")
        line = replace(line, pattern: #"\s+-\s*$"#, template: "")
        return line.trimmingCharacters(in: .whitespaces)
    }

    private static func replace(_ text: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: template
        )
    }
}
