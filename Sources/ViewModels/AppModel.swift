import Foundation
import GRDB
import Observation

@Observable
@MainActor
final class AppModel {
    private let manager: DatabaseManager
    private let calendarService = CalendarService()

    var dbQueue: DatabaseQueue? { manager.database?.dbQueue }

    // Data entry list state
    var items: [StandupItem] = []
    var totalItemCount: Int = 0
    var currentPage: Int = 0
    let pageSize: Int = 20

    // Section view state
    var previousItems: [StandupItem] = []
    var todayItems: [StandupItem] = []
    var blockerItems: [StandupItem] = []
    var gratitudeItems: [StandupItem] = []
    var todaySong: SongOfDay? = nil

    // Song of the Day list state
    let musicService = MusicService()
    var songs: [SongOfDay] = []
    var totalSongCount: Int = 0
    var songPage: Int = 0
    var songPlaylistWarning: String? = nil

    // Settings
    var dadJokeEnabled: Bool = true
    var formatDateEnabled: Bool = true
    var yesterdayEnabled: Bool = true
    var funFactEnabled: Bool = true
    var affirmationEnabled: Bool = true
    var emojiOfDayEnabled: Bool = true
    var entryDateEnabled: Bool = true
    var repos: [RepositoryConfig] = []
    var customReplacements: [CustomReplacement] = []
    var categoryFilter: Category? = nil
    var showCompletedEntries: Bool = false
    var markdownFlavor: MarkdownFlavor = .slack

    // Calendar import
    var calendarAuthorized: Bool = false
    var availableCalendars: [CalendarInfo] = []
    var enabledCalendarIdentifiers: Set<String> = []

    // Section header templates (empty = use built-in default)
    var previousHeader: String = ""
    var todayHeader: String = ""
    var blockersHeader: String = ""
    var openPRsHeader: String = ""
    var gratitudeHeader: String = ""

    // Section visibility
    var previousEnabled: Bool = true
    var todayEnabled: Bool = true
    var blockersEnabled: Bool = true
    var openPRsEnabled: Bool = true
    var gratitudeEnabled: Bool = true
    var hideEmptySections: Bool = false

    // Song of the Day settings
    var songOfDayEnabled: Bool = true
    var songOfDayHeader: String = ""
    var songLineTemplate: String = ""
    var songPlaylistID: String = ""
    var songPlaylistName: String = ""
    var songPlaylistShareURL: String = ""

    init(manager: DatabaseManager) {
        self.manager = manager
    }

    var pageCount: Int {
        max(1, Int(ceil(Double(totalItemCount) / Double(pageSize))))
    }

    var songPageCount: Int {
        max(1, Int(ceil(Double(totalSongCount) / Double(pageSize))))
    }

    // MARK: - Load

    func loadAll() async {
        await loadSettings()
        await loadItems()
        await loadSectionItems()
        await loadSongs()
        await loadRepos()
        await loadCustomReplacements()
        await loadCalendars()
    }

    func loadItems() async {
        guard let dbQueue else { return }
        do {
            let page = currentPage
            let size = pageSize
            let filter = categoryFilter
            let showCompleted = showCompletedEntries
            let count = try await dbQueue.read { db in try Int.fetchOne(db, Queries.itemCount(category: filter, showCompleted: showCompleted)) ?? 0 }
            let fetched = try await dbQueue.read { db in
                try Queries.pagedItems(page: page, pageSize: size, category: filter, showCompleted: showCompleted).fetchAll(db)
            }
            totalItemCount = count
            items = fetched
        } catch {}
    }

    func loadSectionItems() async {
        guard let dbQueue else { return }
        do {
            let today = Date.now
            let calc = WorkdayCalculator(dbQueue: dbQueue)
            let prevDate = try calc.previousWorkday(from: today)

            previousItems = try await dbQueue.read { db in
                guard let pd = prevDate else { return [] }
                return try Queries.items(forDate: pd, category: .standup).fetchAll(db)
            }
            todayItems = try await dbQueue.read { db in
                try Queries.items(forDate: today, category: .standup).fetchAll(db)
            }
            blockerItems = try await dbQueue.read { db in
                try Queries.openItems(category: .blocker).fetchAll(db)
            }
            gratitudeItems = try await dbQueue.read { db in
                try Queries.openItems(category: .gratitude).fetchAll(db)
            }
            todaySong = try await dbQueue.read { db in
                try Queries.song(forDate: today).fetchOne(db)
            }
        } catch {}
    }

    func loadSongs() async {
        guard let dbQueue else { return }
        do {
            let page = songPage
            let size = pageSize
            let count = try await dbQueue.read { db in try Int.fetchOne(db, Queries.songCount()) ?? 0 }
            let fetched = try await dbQueue.read { db in
                try Queries.pagedSongs(page: page, pageSize: size).fetchAll(db)
            }
            totalSongCount = count
            songs = fetched
        } catch {}
    }

    func loadSettings() async {
        guard let dbQueue else { return }
        do {
            (dadJokeEnabled, formatDateEnabled, yesterdayEnabled, funFactEnabled, affirmationEnabled, emojiOfDayEnabled, entryDateEnabled, showCompletedEntries) =
                try await dbQueue.read { db in (
                    try Queries.setting(key: Setting.dadJokeEnabledKey, db: db),
                    try Queries.setting(key: Setting.formatDateEnabledKey, db: db),
                    try Queries.setting(key: Setting.yesterdayEnabledKey, db: db),
                    try Queries.setting(key: Setting.funFactEnabledKey, db: db),
                    try Queries.setting(key: Setting.affirmationEnabledKey, db: db),
                    try Queries.setting(key: Setting.emojiOfDayEnabledKey, db: db),
                    try Queries.setting(key: Setting.entryDateEnabledKey, db: db),
                    try Queries.setting(key: Setting.showCompletedEntriesKey, default: false, db: db)
                ) }
            (previousHeader, todayHeader, blockersHeader, openPRsHeader, gratitudeHeader) =
                try await dbQueue.read { db in (
                    try Queries.settingString(key: Setting.previousHeaderKey, db: db),
                    try Queries.settingString(key: Setting.todayHeaderKey, db: db),
                    try Queries.settingString(key: Setting.blockersHeaderKey, db: db),
                    try Queries.settingString(key: Setting.openPRsHeaderKey, db: db),
                    try Queries.settingString(key: Setting.gratitudeHeaderKey, db: db)
                ) }
            (previousEnabled, todayEnabled, blockersEnabled, openPRsEnabled, gratitudeEnabled, hideEmptySections) =
                try await dbQueue.read { db in (
                    try Queries.setting(key: Setting.previousEnabledKey, db: db),
                    try Queries.setting(key: Setting.todayEnabledKey, db: db),
                    try Queries.setting(key: Setting.blockersEnabledKey, db: db),
                    try Queries.setting(key: Setting.openPRsEnabledKey, db: db),
                    try Queries.setting(key: Setting.gratitudeEnabledKey, db: db),
                    try Queries.setting(key: Setting.hideEmptySectionsKey, default: false, db: db)
                ) }
            let flavorRaw = try await dbQueue.read { db in
                try Queries.settingString(key: Setting.markdownFormatKey, db: db)
            }
            markdownFlavor = MarkdownFlavor(rawValue: flavorRaw) ?? .slack
            (songOfDayEnabled, songOfDayHeader, songLineTemplate, songPlaylistID, songPlaylistName, songPlaylistShareURL) =
                try await dbQueue.read { db in (
                    try Queries.setting(key: Setting.songOfDayEnabledKey, db: db),
                    try Queries.settingString(key: Setting.songOfDayHeaderKey, db: db),
                    try Queries.settingString(key: Setting.songLineTemplateKey, db: db),
                    try Queries.settingString(key: Setting.songPlaylistIDKey, db: db),
                    try Queries.settingString(key: Setting.songPlaylistNameKey, db: db),
                    try Queries.settingString(key: Setting.songPlaylistShareURLKey, db: db)
                ) }
        } catch {}
    }

    func loadRepos() async {
        guard let dbQueue else { return }
        do {
            repos = try await dbQueue.read { db in try Queries.allRepos().fetchAll(db) }
        } catch {}
    }

    func loadCustomReplacements() async {
        guard let dbQueue else { return }
        do {
            customReplacements = try await dbQueue.read { db in try Queries.allReplacements().fetchAll(db) }
        } catch {}
    }

    // MARK: - Calendar

    func loadCalendars() async {
        calendarAuthorized = calendarService.isAuthorized
        availableCalendars = calendarService.availableCalendars()
        let availableIDs = availableCalendars.map(\.id)
        guard let dbQueue else {
            enabledCalendarIdentifiers = EnabledCalendars.decode("", available: availableIDs)
            return
        }
        let json = (try? await dbQueue.read { db in
            try Queries.settingString(key: Setting.enabledCalendarIdentifiersKey, db: db)
        }) ?? ""
        enabledCalendarIdentifiers = EnabledCalendars.decode(json, available: availableIDs)
    }

    func requestCalendarAccess() async {
        _ = await calendarService.requestAccess()
        await loadCalendars()
    }

    func setCalendarEnabled(_ id: String, enabled: Bool) async {
        if enabled {
            enabledCalendarIdentifiers.insert(id)
        } else {
            enabledCalendarIdentifiers.remove(id)
        }
        await setStringSetting(
            key: Setting.enabledCalendarIdentifiersKey,
            value: EnabledCalendars.encode(enabledCalendarIdentifiers)
        )
    }

    func fetchTodayEvents() -> [CalendarEventInfo] {
        calendarService.todayEvents(enabledIdentifiers: enabledCalendarIdentifiers)
    }

    // MARK: - Mutations

    func addItem(_ item: StandupItem) async {
        guard let dbQueue else { return }
        do {
            let copy = item
            try await dbQueue.write { db in
                var mutable = copy
                try mutable.insert(db)
            }
            currentPage = 0
            await loadItems()
            await loadSectionItems()
        } catch {}
    }

    func addItems(_ items: [StandupItem]) async {
        guard let dbQueue, !items.isEmpty else { return }
        do {
            let copies = items
            try await dbQueue.write { db in
                for item in copies {
                    var mutable = item
                    try mutable.insert(db)
                }
            }
            currentPage = 0
            await loadItems()
            await loadSectionItems()
        } catch {}
    }

    func updateItem(_ item: StandupItem) async {
        guard let dbQueue else { return }
        do {
            let copy = item
            try await dbQueue.write { db in
                var mutable = copy
                try mutable.update(db)
            }
            await loadItems()
            await loadSectionItems()
        } catch {}
    }

    func deleteItem(_ item: StandupItem) async {
        guard let dbQueue else { return }
        do {
            let copy = item
            try await dbQueue.write { db in try copy.delete(db) }
            if currentPage > 0 && items.count == 1 {
                currentPage -= 1
            }
            await loadItems()
            await loadSectionItems()
        } catch {}
    }

    func goToPage(_ page: Int) async {
        currentPage = max(0, min(page, pageCount - 1))
        await loadItems()
    }

    func setFilter(_ category: Category?) async {
        categoryFilter = category
        currentPage = 0
        await loadItems()
    }

    func setShowCompletedEntries(_ value: Bool) async {
        await setSetting(key: Setting.showCompletedEntriesKey, value: value)
        currentPage = 0
        await loadItems()
    }

    // MARK: - Song of the Day mutations

    /// Returns the inserted song (with its id) so callers can follow up with
    /// `addSongToPlaylist`.
    @discardableResult
    func addSong(_ song: SongOfDay) async -> SongOfDay? {
        guard let dbQueue else { return nil }
        do {
            let copy = song
            let inserted = try await dbQueue.write { db in
                var mutable = copy
                try mutable.insert(db)
                return mutable
            }
            songPage = 0
            await loadSongs()
            await loadSectionItems()
            return inserted
        } catch { return nil }
    }

    func updateSong(_ song: SongOfDay) async {
        guard let dbQueue else { return }
        do {
            let copy = song
            try await dbQueue.write { db in
                var mutable = copy
                try mutable.update(db)
            }
            await loadSongs()
            await loadSectionItems()
        } catch {}
    }

    func deleteSong(_ song: SongOfDay) async {
        guard let dbQueue else { return }
        do {
            let copy = song
            try await dbQueue.write { db in try copy.delete(db) }
            if songPage > 0 && songs.count == 1 {
                songPage -= 1
            }
            await loadSongs()
            await loadSectionItems()
        } catch {}
    }

    func goToSongPage(_ page: Int) async {
        songPage = max(0, min(page, songPageCount - 1))
        await loadSongs()
    }

    /// Adds the song's Apple Music match to the configured archive playlist.
    /// The database row is independent of this — failure only sets a warning
    /// the user can act on (fix settings, retry from the row's context menu).
    @discardableResult
    func addSongToPlaylist(_ song: SongOfDay) async -> Bool {
        guard !song.appleMusicID.isEmpty else {
            songPlaylistWarning = "\"\(song.displayName)\" wasn't added to the playlist: no Apple Music match. Edit the song and search Apple Music first."
            return false
        }
        guard !songPlaylistID.isEmpty else {
            songPlaylistWarning = "\"\(song.displayName)\" wasn't added to the playlist: no archive playlist selected in Settings → Music."
            return false
        }
        do {
            try await musicService.addSong(catalogID: song.appleMusicID, toPlaylistID: songPlaylistID)
            var updated = song
            updated.addedToPlaylist = true
            await updateSong(updated)
            return true
        } catch {
            songPlaylistWarning = "\"\(song.displayName)\" wasn't added to the playlist: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Setting mutations

    func setSetting(key: String, value: Bool) async {
        guard let dbQueue else { return }
        do {
            let s = Setting(id: key, value: value ? "true" : "false")
            try await dbQueue.write { db in try s.save(db) }
            await loadSettings()
        } catch {}
    }

    func setStringSetting(key: String, value: String) async {
        guard let dbQueue else { return }
        do {
            let s = Setting(id: key, value: value)
            try await dbQueue.write { db in try s.save(db) }
            await loadSettings()
        } catch {}
    }

    // MARK: - Repo mutations

    func addRepo(_ repo: RepositoryConfig) async {
        guard let dbQueue else { return }
        do {
            let copy = repo
            try await dbQueue.write { db in
                var mutable = copy
                try mutable.insert(db)
            }
            await loadRepos()
        } catch {}
    }

    func updateRepo(_ repo: RepositoryConfig) async {
        guard let dbQueue else { return }
        do {
            let copy = repo
            try await dbQueue.write { db in
                var mutable = copy
                try mutable.update(db)
            }
            await loadRepos()
        } catch {}
    }

    func deleteRepo(_ repo: RepositoryConfig) async {
        guard let dbQueue else { return }
        do {
            let copy = repo
            try await dbQueue.write { db in try copy.delete(db) }
            await loadRepos()
        } catch {}
    }

    // MARK: - Custom replacement mutations

    func addReplacement(_ r: CustomReplacement) async {
        guard let dbQueue else { return }
        do {
            let copy = r
            try await dbQueue.write { db in
                var mutable = copy
                try mutable.insert(db)
            }
            await loadCustomReplacements()
        } catch {}
    }

    func updateReplacement(_ r: CustomReplacement) async {
        guard let dbQueue else { return }
        do {
            let copy = r
            try await dbQueue.write { db in
                var mutable = copy
                try mutable.update(db)
            }
            await loadCustomReplacements()
        } catch {}
    }

    func deleteReplacement(_ r: CustomReplacement) async {
        guard let dbQueue else { return }
        do {
            let copy = r
            try await dbQueue.write { db in try copy.delete(db) }
            await loadCustomReplacements()
        } catch {}
    }

}
