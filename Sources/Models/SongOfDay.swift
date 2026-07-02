import Foundation
@preconcurrency import GRDB

struct SongOfDay: Codable, Identifiable, Sendable {
    var id: Int64?
    var date: Date
    var artist: String
    var title: String
    var appleMusicID: String
    var appleMusicURL: String
    var youtubeURL: String
    var notes: String
    var addedToPlaylist: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: Int64? = nil,
        date: Date = .now,
        artist: String = "",
        title: String = "",
        appleMusicID: String = "",
        appleMusicURL: String = "",
        youtubeURL: String = "",
        notes: String = "",
        addedToPlaylist: Bool = false
    ) {
        self.id = id
        self.date = date
        self.artist = artist
        self.title = title
        self.appleMusicID = appleMusicID
        self.appleMusicURL = appleMusicURL
        self.youtubeURL = youtubeURL
        self.notes = notes
        self.addedToPlaylist = addedToPlaylist
        self.createdAt = .now
        self.updatedAt = .now
    }

    /// "Artist - Title", tolerating a missing half.
    var displayName: String {
        switch (artist.isEmpty, title.isEmpty) {
        case (false, false): return "\(artist) - \(title)"
        case (false, true): return artist
        case (true, false): return title
        case (true, true): return ""
        }
    }
}

extension SongOfDay: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "songOfDay"
    static let databaseDateEncodingStrategy = DatabaseDateEncodingStrategy.iso8601

    enum Columns {
        static let id = Column(CodingKeys.id)
        static let date = Column(CodingKeys.date)
        static let artist = Column(CodingKeys.artist)
        static let title = Column(CodingKeys.title)
        static let appleMusicID = Column(CodingKeys.appleMusicID)
        static let appleMusicURL = Column(CodingKeys.appleMusicURL)
        static let youtubeURL = Column(CodingKeys.youtubeURL)
        static let notes = Column(CodingKeys.notes)
        static let addedToPlaylist = Column(CodingKeys.addedToPlaylist)
        static let createdAt = Column(CodingKeys.createdAt)
        static let updatedAt = Column(CodingKeys.updatedAt)
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    mutating func willSave(_ db: Database) throws {
        if id != nil { updatedAt = .now }
    }
}
