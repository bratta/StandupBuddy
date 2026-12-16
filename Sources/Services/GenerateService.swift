import Foundation
import GRDB

struct GenerateService {
    private let dbQueue: DatabaseQueue
    private let textEngine: TextReplacementEngine
    private let workdayCalc: WorkdayCalculator

    // Injected for testability
    var prFetcher: ([RepositoryConfig]) async throws -> [PullRequest] = { repos in
        try await GitHubService.fetchOpenPRs(repos: repos)
    }

    /// - Parameter plugins: active API plugins (from `PluginStore.resolvablePlugins()`).
    init(dbQueue: DatabaseQueue, plugins: [ResolvablePlugin] = []) {
        self.dbQueue = dbQueue
        var engine = TextReplacementEngine(dbQueue: dbQueue)
        engine.plugins = plugins
        self.textEngine = engine
        self.workdayCalc = WorkdayCalculator(dbQueue: dbQueue)
    }

    /// Tags of the plugins the text engine will resolve (for tests).
    var pluginTags: [String] { textEngine.plugins.map(\.tag) }

    func generate(today: Date = .now) async throws -> String {
        let repos = try await dbQueue.read { db in try Queries.allRepos().fetchAll(db) }
        let previousDate = try workdayCalc.previousWorkday(from: today)

        let prevItems: [StandupItem]
        if let pd = previousDate {
            prevItems = (try? await dbQueue.read { db in try Queries.items(forDate: pd, category: .standup).fetchAll(db) }) ?? []
        } else {
            prevItems = []
        }

        let todayItems = (try? await dbQueue.read { db in
            try Queries.items(forDate: today, category: .standup).fetchAll(db)
        }) ?? []

        let blockerItems = (try? await dbQueue.read { db in
            try Queries.openItems(category: .blocker).fetchAll(db)
        }) ?? []

        let gratitudeItems = (try? await dbQueue.read { db in
            try Queries.openItems(category: .gratitude).fetchAll(db)
        }) ?? []

        let prs = await fetchPRsSafely(repos: repos)

        let todaySong = try? await dbQueue.read { db in
            try Queries.song(forDate: today).fetchOne(db)
        }

        let (rawPrevHeader, rawTodayHeader, rawBlockersHeader, rawPRsHeader, rawGratHeader) =
            try await dbQueue.read { db in (
                try Queries.settingString(key: Setting.previousHeaderKey, db: db),
                try Queries.settingString(key: Setting.todayHeaderKey, db: db),
                try Queries.settingString(key: Setting.blockersHeaderKey, db: db),
                try Queries.settingString(key: Setting.openPRsHeaderKey, db: db),
                try Queries.settingString(key: Setting.gratitudeHeaderKey, db: db)
            ) }

        let (rawSongHeader, songLineTemplate, songPlaylistShareURL) =
            try await dbQueue.read { db in (
                try Queries.settingString(key: Setting.songOfDayHeaderKey, db: db),
                try Queries.settingString(key: Setting.songLineTemplateKey, db: db),
                try Queries.settingString(key: Setting.songPlaylistShareURLKey, db: db)
            ) }

        let (previousEnabled, todayEnabled, blockersEnabled, openPRsEnabled, gratitudeEnabled, hideEmptySections) =
            try await dbQueue.read { db in (
                try Queries.setting(key: Setting.previousEnabledKey, db: db),
                try Queries.setting(key: Setting.todayEnabledKey, db: db),
                try Queries.setting(key: Setting.blockersEnabledKey, db: db),
                try Queries.setting(key: Setting.openPRsEnabledKey, db: db),
                try Queries.setting(key: Setting.gratitudeEnabledKey, db: db),
                try Queries.setting(key: Setting.hideEmptySectionsKey, default: false, db: db)
            ) }

        let songOfDayEnabled = try await dbQueue.read { db in
            try Queries.setting(key: Setting.songOfDayEnabledKey, db: db)
        }

        let flavor = MarkdownFlavor(rawValue:
            try await dbQueue.read { db in try Queries.settingString(key: Setting.markdownFormatKey, db: db) }
        ) ?? .slack

        let prevHeader = rawPrevHeader.isEmpty ? Setting.previousHeaderDefault : try await textEngine.process(rawPrevHeader, date: today)
        let todayHeader = rawTodayHeader.isEmpty ? Setting.todayHeaderDefault : try await textEngine.process(rawTodayHeader, date: today)
        let blockersHeader = rawBlockersHeader.isEmpty ? Setting.blockersHeaderDefault : try await textEngine.process(rawBlockersHeader, date: today)
        let prsHeader = rawPRsHeader.isEmpty ? Setting.openPRsHeaderDefault : try await textEngine.process(rawPRsHeader, date: today)
        let gratHeader = rawGratHeader.isEmpty ? Setting.gratitudeHeaderDefault : try await textEngine.process(rawGratHeader, date: today)
        let songHeader = rawSongHeader.isEmpty ? Setting.songOfDayHeaderDefault : try await textEngine.process(rawSongHeader, date: today)

        var lines: [String] = []

        // Previous
        if previousEnabled && !(hideEmptySections && prevItems.isEmpty) {
            if !lines.isEmpty { lines.append("") }
            lines.append(flavor.header(prevHeader))
            if prevItems.isEmpty {
                lines.append("* None")
            } else {
                for item in prevItems {
                    let text = try await textEngine.process(item.details, date: previousDate ?? today, entryDate: item.date)
                    lines.append("* \(text)")
                }
            }
        }

        // Today
        if todayEnabled && !(hideEmptySections && todayItems.isEmpty) {
            if !lines.isEmpty { lines.append("") }
            lines.append(flavor.header(todayHeader))
            if todayItems.isEmpty {
                lines.append("* None")
            } else {
                for item in todayItems {
                    let text = try await textEngine.process(item.details, date: today, entryDate: item.date)
                    lines.append("* \(text)")
                }
            }
        }

        // Blockers
        if blockersEnabled && !(hideEmptySections && blockerItems.isEmpty) {
            if !lines.isEmpty { lines.append("") }
            lines.append(flavor.header(blockersHeader))
            if blockerItems.isEmpty {
                lines.append("* None")
            } else {
                for item in blockerItems {
                    let text = try await textEngine.process(item.details, date: today, entryDate: item.date)
                    lines.append("* \(text)")
                }
            }
        }

        // Open Pull Requests
        if openPRsEnabled && !(hideEmptySections && prs.isEmpty) {
            if !lines.isEmpty { lines.append("") }
            lines.append(flavor.header(prsHeader))
            if prs.isEmpty {
                lines.append("* None")
            } else {
                for pr in prs {
                    lines.append("* \(pr.displayName): \(flavor.link(text: pr.title, url: pr.url)) (\(pr.assignmentText))\(pr.reviewEmoji.map { " \($0)" } ?? "")")
                }
            }
        }

        // Gratitude/Joy/Others
        if gratitudeEnabled && !(hideEmptySections && gratitudeItems.isEmpty) {
            if !lines.isEmpty { lines.append("") }
            lines.append(flavor.header(gratHeader))
            if gratitudeItems.isEmpty {
                lines.append("* None")
            } else {
                for item in gratitudeItems {
                    let text = try await textEngine.process(item.details, date: today, entryDate: item.date)
                    lines.append("* \(text)")
                }
            }
        }

        // Song of the Day — skipped entirely (no "* None") when no song exists for
        // today, regardless of hideEmptySections. The song tokens render first, then
        // the line flows through the text engine so {{format_date}} etc. still work.
        if songOfDayEnabled, let song = todaySong {
            if !lines.isEmpty { lines.append("") }
            lines.append(flavor.header(songHeader))
            let raw = SongLineRenderer.render(
                template: songLineTemplate,
                song: song,
                playlistURL: songPlaylistShareURL,
                flavor: flavor
            )
            let text = try await textEngine.process(raw, date: today, entryDate: song.date)
            lines.append("* \(text)")
        }

        return lines.joined(separator: "\n")
    }

    private func fetchPRsSafely(repos: [RepositoryConfig]) async -> [PullRequest] {
        guard !repos.isEmpty else { return [] }
        do {
            return try await prFetcher(repos)
        } catch {
            return []
        }
    }
}
