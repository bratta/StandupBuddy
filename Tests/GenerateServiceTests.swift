import Testing
import Foundation
import GRDB
@testable import StandupBuddy

@Suite("GenerateService")
struct GenerateServiceTests {
    static let monday = DateComponents(calendar: .current, year: 2025, month: 6, day: 2).date!
    static let friday = DateComponents(calendar: .current, year: 2025, month: 5, day: 30).date!

    func makeDB(
        standupItems: [(Date, String)] = [],
        blockers: [String] = [],
        gratitude: [String] = [],
        markdownFormat: MarkdownFlavor? = nil,
        songs: [SongOfDay] = [],
        songOfDayEnabled: Bool? = nil,
        songLineTemplate: String? = nil,
        songPlaylistShareURL: String? = nil
    ) throws -> DatabaseQueue {
        let db = try DatabaseQueue()
        try db.write { d in
            try d.create(table: "standupItem") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("date", .text).notNull()
                t.column("details", .text).notNull()
                t.column("category", .text).notNull()
                t.column("completed", .boolean).notNull()
                t.column("createdAt", .text).notNull()
                t.column("updatedAt", .text).notNull()
            }
            try d.create(table: "repositoryConfig") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("owner", .text).notNull()
                t.column("name", .text).notNull()
                t.column("displayName", .text).notNull()
                t.column("sortOrder", .integer).notNull()
            }
            try d.create(table: "customReplacement") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("pattern", .text).notNull()
                t.column("template", .text).notNull()
                t.column("enabled", .boolean).notNull()
                t.column("sortOrder", .integer).notNull()
            }
            try d.create(table: "holiday") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("date", .text).notNull()
                t.column("name", .text).notNull()
            }
            try d.create(table: "ptoRange") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("startDate", .text).notNull()
                t.column("endDate", .text).notNull()
                t.column("note", .text).notNull()
            }
            try d.create(table: "songOfDay") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("date", .text).notNull()
                t.column("artist", .text).notNull()
                t.column("title", .text).notNull()
                t.column("appleMusicID", .text).notNull()
                t.column("appleMusicURL", .text).notNull()
                t.column("youtubeURL", .text).notNull()
                t.column("notes", .text).notNull()
                t.column("addedToPlaylist", .boolean).notNull()
                t.column("createdAt", .text).notNull()
                t.column("updatedAt", .text).notNull()
            }
            try d.create(table: "setting") { t in
                t.primaryKey("id", .text)
                t.column("value", .text).notNull()
            }
            try d.execute(sql: "INSERT INTO setting (id, value) VALUES (?, ?)", arguments: [Setting.dadJokeEnabledKey, "false"])
            try d.execute(sql: "INSERT INTO setting (id, value) VALUES (?, ?)", arguments: [Setting.formatDateEnabledKey, "false"])
            if let markdownFormat {
                try d.execute(sql: "INSERT INTO setting (id, value) VALUES (?, ?)", arguments: [Setting.markdownFormatKey, markdownFormat.rawValue])
            }
            if let songOfDayEnabled {
                try d.execute(sql: "INSERT INTO setting (id, value) VALUES (?, ?)", arguments: [Setting.songOfDayEnabledKey, songOfDayEnabled ? "true" : "false"])
            }
            if let songLineTemplate {
                try d.execute(sql: "INSERT INTO setting (id, value) VALUES (?, ?)", arguments: [Setting.songLineTemplateKey, songLineTemplate])
            }
            if let songPlaylistShareURL {
                try d.execute(sql: "INSERT INTO setting (id, value) VALUES (?, ?)", arguments: [Setting.songPlaylistShareURLKey, songPlaylistShareURL])
            }

            for (date, detail) in standupItems {
                var item = StandupItem(date: date, details: detail, category: .standup)
                try item.insert(d)
            }
            for detail in blockers {
                var item = StandupItem(date: Self.monday, details: detail, category: .blocker)
                try item.insert(d)
            }
            for detail in gratitude {
                var item = StandupItem(date: Self.monday, details: detail, category: .gratitude)
                try item.insert(d)
            }
            for song in songs {
                var song = song
                try song.insert(d)
            }
        }
        return db
    }

    @Test("empty database produces all-None output")
    func allNoneOutput() async throws {
        let db = try makeDB()
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [] }
        let output = try await svc.generate(today: Self.monday)
        #expect(output.contains("*Previous:*\n* None"))
        #expect(output.contains("*Today:*\n* None"))
        #expect(output.contains("*Blockers:*\n* None"))
        #expect(output.contains("*Open Pull Requests:*\n* None"))
        #expect(output.contains("*Gratitude/Joy/Others:*\n* None"))
    }

    @Test("today and previous items appear in correct sections")
    func todayAndPrevious() async throws {
        let db = try makeDB(standupItems: [
            (Self.friday, "Friday task"),
            (Self.monday, "Monday task")
        ])
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [] }
        let output = try await svc.generate(today: Self.monday)
        #expect(output.contains("*Previous:*\n* Friday task"))
        #expect(output.contains("*Today:*\n* Monday task"))
    }

    @Test("open blockers and gratitude appear")
    func blockersAndGratitude() async throws {
        let db = try makeDB(blockers: ["Waiting on PR review"], gratitude: ["Great team!"])
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [] }
        let output = try await svc.generate(today: Self.monday)
        #expect(output.contains("*Blockers:*\n* Waiting on PR review"))
        #expect(output.contains("*Gratitude/Joy/Others:*\n* Great team!"))
    }

    @Test("pull requests are listed with display name")
    func pullRequestsListed() async throws {
        let db = try makeDB()
        // Need at least one configured repo for PRs to be fetched
        try await db.write { d in
            var repo = RepositoryConfig(owner: "org", name: "repo", displayName: "My Repo", sortOrder: 0)
            try repo.insert(d)
        }
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [PullRequest(title: "Fix the thing", url: "https://github.com/org/repo/pull/1", displayName: "My Repo")] }
        let output = try await svc.generate(today: Self.monday)
        // Both flavors emit CommonMark links (the Slack composer renders these, not <url|text>)
        #expect(output.contains("* My Repo: [Fix the thing](https://github.com/org/repo/pull/1) (not assigned)"))
    }

    @Test("pull requests show their assignees")
    func pullRequestAssignees() async throws {
        let db = try makeDB()
        try await db.write { d in
            var repo = RepositoryConfig(owner: "org", name: "repo", displayName: "My Repo", sortOrder: 0)
            try repo.insert(d)
        }
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [
            PullRequest(title: "One", url: "https://github.com/org/repo/pull/1", displayName: "My Repo", assignees: ["alice"]),
            PullRequest(title: "Two", url: "https://github.com/org/repo/pull/2", displayName: "My Repo", assignees: ["alice", "bob"])
        ] }
        let output = try await svc.generate(today: Self.monday)
        #expect(output.contains("* My Repo: [One](https://github.com/org/repo/pull/1) (assigned to alice)"))
        #expect(output.contains("* My Repo: [Two](https://github.com/org/repo/pull/2) (assigned to alice, bob)"))
    }

    @Test("pull requests end with a review emoji when approved or changes requested")
    func pullRequestReviewEmoji() async throws {
        let db = try makeDB()
        try await db.write { d in
            var repo = RepositoryConfig(owner: "org", name: "repo", displayName: "My Repo", sortOrder: 0)
            try repo.insert(d)
        }
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [
            PullRequest(title: "One", url: "https://github.com/org/repo/pull/1", displayName: "My Repo", reviewState: .approved),
            PullRequest(title: "Two", url: "https://github.com/org/repo/pull/2", displayName: "My Repo", assignees: ["bob"], reviewState: .changesRequested),
            PullRequest(title: "Three", url: "https://github.com/org/repo/pull/3", displayName: "My Repo")
        ] }
        let output = try await svc.generate(today: Self.monday)
        #expect(output.contains("* My Repo: [One](https://github.com/org/repo/pull/1) (not assigned) ✅\n"))
        #expect(output.contains("* My Repo: [Two](https://github.com/org/repo/pull/2) (assigned to bob) ❌\n"))
        #expect(output.contains("* My Repo: [Three](https://github.com/org/repo/pull/3) (not assigned)\n"))
    }

    @Test("review state uses each reviewer's latest decisive review")
    func reviewStateReduction() {
        typealias R = (login: String, state: String)
        #expect(GitHubService.reviewState(fromReviews: []) == .none)
        #expect(GitHubService.reviewState(fromReviews: [("a", "COMMENTED")] as [R]) == .none)
        #expect(GitHubService.reviewState(fromReviews: [("a", "APPROVED"), ("a", "COMMENTED")] as [R]) == .approved)
        #expect(GitHubService.reviewState(fromReviews: [("a", "CHANGES_REQUESTED"), ("a", "APPROVED")] as [R]) == .approved)
        #expect(GitHubService.reviewState(fromReviews: [("a", "APPROVED"), ("b", "CHANGES_REQUESTED")] as [R]) == .changesRequested)
        #expect(GitHubService.reviewState(fromReviews: [("b", "CHANGES_REQUESTED"), ("b", "DISMISSED"), ("a", "APPROVED")] as [R]) == .approved)
    }

    @Test("GitHub flavor uses double-asterisk headers and markdown links")
    func githubFlavor() async throws {
        let db = try makeDB(markdownFormat: .github)
        try await db.write { d in
            var repo = RepositoryConfig(owner: "org", name: "repo", displayName: "My Repo", sortOrder: 0)
            try repo.insert(d)
        }
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [PullRequest(title: "Fix the thing", url: "https://github.com/org/repo/pull/1", displayName: "My Repo")] }
        let output = try await svc.generate(today: Self.monday)
        #expect(output.contains("**Previous:**\n* None"))
        #expect(output.contains("**Open Pull Requests:**"))
        #expect(output.contains("* My Repo: [Fix the thing](https://github.com/org/repo/pull/1) (not assigned)"))
    }

    @Test("song of the day section renders after gratitude for today's song")
    func songOfDayRendered() async throws {
        let song = SongOfDay(
            date: Self.monday,
            artist: "Mono Puff",
            title: "Creepy",
            youtubeURL: "https://www.youtube.com/watch?v=cng85fJjkNg",
            notes: "Side project from John F. of TMBG"
        )
        let db = try makeDB(songs: [song], songPlaylistShareURL: "https://music.apple.com/us/playlist/pl.123")
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [] }
        let output = try await svc.generate(today: Self.monday)
        #expect(output.contains("*Song of the Day:*\n* 🎵 [Mono Puff - Creepy](https://www.youtube.com/watch?v=cng85fJjkNg) 🎵 - Side project from John F. of TMBG - [Playlist](https://music.apple.com/us/playlist/pl.123)"))
        let gratitudeIndex = try #require(output.range(of: "*Gratitude/Joy/Others:*")).lowerBound
        let songIndex = try #require(output.range(of: "*Song of the Day:*")).lowerBound
        #expect(gratitudeIndex < songIndex)
    }

    @Test("song of the day section is skipped entirely with no song for today")
    func songOfDaySkippedWhenAbsent() async throws {
        let db = try makeDB(songs: [SongOfDay(date: Self.friday, artist: "A", title: "B")])
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [] }
        let output = try await svc.generate(today: Self.monday)
        #expect(!output.contains("Song of the Day"))
    }

    @Test("song of the day section is skipped when the toggle is off")
    func songOfDaySkippedWhenDisabled() async throws {
        let db = try makeDB(songs: [SongOfDay(date: Self.monday, artist: "A", title: "B")], songOfDayEnabled: false)
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [] }
        let output = try await svc.generate(today: Self.monday)
        #expect(!output.contains("Song of the Day"))
    }

    @Test("custom song line template is honored")
    func songOfDayCustomTemplate() async throws {
        let db = try makeDB(
            songs: [SongOfDay(date: Self.monday, artist: "Mono Puff", title: "Creepy")],
            songLineTemplate: "{{artist}} rules"
        )
        var svc = GenerateService(dbQueue: db)
        svc.prFetcher = { _ in [] }
        let output = try await svc.generate(today: Self.monday)
        #expect(output.contains("*Song of the Day:*\n* Mono Puff rules"))
    }

    @Test("Slack flavor uses single-asterisk headers")
    func slackFlavor() async throws {
        let db = try makeDB(markdownFormat: .slack)
        let svc = GenerateService(dbQueue: db)
        var configured = svc
        configured.prFetcher = { _ in [] }
        let output = try await configured.generate(today: Self.monday)
        #expect(output.contains("*Previous:*\n* None"))
        #expect(!output.contains("**Previous:**"))
    }
}

@Suite("MarkdownFlavor")
struct MarkdownFlavorTests {
    @Test("github renderableGFM is a no-op")
    func githubNoop() {
        let src = "**Bold** and *italic* and ~~strike~~ and [link](https://x.com)"
        #expect(MarkdownFlavor.github.renderableGFM(from: src) == src)
    }

    @Test("slack bold/strike/link convert to GFM")
    func slackConversion() {
        let out = MarkdownFlavor.slack.renderableGFM(from: "*bold* and ~strike~ and <https://x.com|text>")
        #expect(out == "**bold** and ~~strike~~ and [text](https://x.com)")
    }

    @Test("slack leaves bullets and underscores alone")
    func slackBulletsAndItalics() {
        let out = MarkdownFlavor.slack.renderableGFM(from: "* a bullet item with _italic_")
        #expect(out == "* a bullet item with _italic_")
    }

    @Test("slack does not convert tokens inside code spans")
    func slackCodeSpans() {
        let out = MarkdownFlavor.slack.renderableGFM(from: "real *bold* but `not *this*`")
        #expect(out == "real **bold** but `not *this*`")
    }

    @Test("slack leaves fenced code blocks untouched")
    func slackFencedBlocks() {
        let src = "```\n*not bold*\n```\n*bold*"
        let out = MarkdownFlavor.slack.renderableGFM(from: src)
        #expect(out == "```\n*not bold*\n```\n**bold**")
    }

    @Test("header reflects the flavor")
    func headerTokens() {
        #expect(MarkdownFlavor.slack.header("Today") == "*Today:*")
        #expect(MarkdownFlavor.github.header("Today") == "**Today:**")
    }
}
