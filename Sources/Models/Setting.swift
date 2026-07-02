import Foundation
import GRDB

struct Setting: Codable, Identifiable, Sendable {
    var id: String  // used as the primary key (the key name)
    var value: String

    init(id: String, value: String) {
        self.id = id
        self.value = value
    }
}

extension Setting: FetchableRecord, PersistableRecord {
    static let databaseTableName = "setting"

    enum Columns {
        static let id = Column(CodingKeys.id)
        static let value = Column(CodingKeys.value)
    }
}

extension Setting {
    static let dadJokeEnabledKey = "dadJokeEnabled"
    static let formatDateEnabledKey = "formatDateEnabled"
    static let yesterdayEnabledKey = "yesterdayEnabled"
    static let funFactEnabledKey = "funFactEnabled"
    static let affirmationEnabledKey = "affirmationEnabled"
    static let emojiOfDayEnabledKey = "emojiOfDayEnabled"
    static let entryDateEnabledKey = "entryDateEnabled"
    static let showCompletedEntriesKey = "showCompletedEntries"

    // Markdown engine — stores a MarkdownFlavor rawValue ("slack" | "github")
    static let markdownFormatKey = "markdownFormat"
    static let markdownFormatDefault = MarkdownFlavor.slack.rawValue

    // Calendar import — JSON array of enabled EKCalendar identifiers (empty = all calendars)
    static let enabledCalendarIdentifiersKey = "enabledCalendarIdentifiers"

    // Section header templates (empty string = use built-in default)
    static let previousHeaderKey = "previousHeader"
    static let todayHeaderKey = "todayHeader"
    static let blockersHeaderKey = "blockersHeader"
    static let openPRsHeaderKey = "openPRsHeader"
    static let gratitudeHeaderKey = "gratitudeHeader"

    static let previousHeaderDefault = "Previous"
    static let todayHeaderDefault = "Today"
    static let blockersHeaderDefault = "Blockers"
    static let openPRsHeaderDefault = "Open Pull Requests"
    static let gratitudeHeaderDefault = "Gratitude/Joy/Others"

    // Section visibility toggles
    static let previousEnabledKey = "previousEnabled"
    static let todayEnabledKey = "todayEnabled"
    static let blockersEnabledKey = "blockersEnabled"
    static let openPRsEnabledKey = "openPRsEnabled"
    static let gratitudeEnabledKey = "gratitudeEnabled"

    // Hide sections with no content from the generated output
    static let hideEmptySectionsKey = "hideEmptySections"

    // Song of the Day
    static let songOfDayEnabledKey = "songOfDayEnabled"
    static let songOfDayHeaderKey = "songOfDayHeader"
    static let songOfDayHeaderDefault = "Song of the Day"
    // Song line template (empty string = use built-in default). Uses a literal 🎵
    // rather than Slack's :musical_note: shortcode so the default renders in both flavors.
    static let songLineTemplateKey = "songLineTemplate"
    static let songLineTemplateDefault = "🎵 {{song_link}} 🎵 - {{notes}} - {{playlist_link}}"
    static let songPlaylistIDKey = "songPlaylistID"
    static let songPlaylistNameKey = "songPlaylistName"
    static let songPlaylistShareURLKey = "songPlaylistShareURL"
}
