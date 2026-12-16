import Testing
import Foundation
import GRDB
@testable import StandupBuddy

@Suite("TextReplacementEngine")
struct TextReplacementEngineTests {
    func makeDB(settings: [String: String] = [:], replacements: [CustomReplacement] = []) throws -> DatabaseQueue {
        let db = try DatabaseQueue()
        try db.write { d in
            try d.create(table: "setting") { t in
                t.primaryKey("id", .text)
                t.column("value", .text).notNull()
            }
            try d.create(table: "customReplacement") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("pattern", .text).notNull()
                t.column("template", .text).notNull()
                t.column("enabled", .boolean).notNull()
                t.column("sortOrder", .integer).notNull()
            }
            let defaults: [String: String] = [
                Setting.formatDateEnabledKey: "true",
                Setting.yesterdayEnabledKey: "true",
                Setting.emojiOfDayEnabledKey: "true",
                Setting.entryDateEnabledKey: "true"
            ]
            let merged = defaults.merging(settings) { _, new in new }
            for (k, v) in merged {
                try d.execute(sql: "INSERT OR REPLACE INTO setting (id, value) VALUES (?, ?)", arguments: [k, v])
            }
            for var r in replacements { try r.insert(d) }
        }
        return db
    }

    func stub(_ tag: String, _ resolve: @escaping @Sendable () async -> String) -> ResolvablePlugin {
        ResolvablePlugin(tag: tag, resolve: resolve)
    }

    // Fixed test dates
    // monday = 2025-06-02, day 153 of year; previous workday = 2025-05-30 (Friday)
    let monday = DateComponents(calendar: .current, year: 2025, month: 6, day: 2).date!

    @Test("format_date replaces with day name")
    func formatDate() async throws {
        let db = try makeDB()
        let engine = TextReplacementEngine(dbQueue: db)
        let result = try await engine.process("It's {{format_date('%A')}} today.", date: monday)
        #expect(result == "It's Monday today.")
    }

    @Test("custom regex replacement with capture group")
    func customRegexReplacement() async throws {
        let rep = CustomReplacement(name: "LM Ticket", pattern: #"LM-(\d+)"#, template: "[LM $1](https://example.com/$1)", enabled: true, sortOrder: 0)
        let db = try makeDB(settings: [Setting.formatDateEnabledKey: "false"], replacements: [rep])
        let engine = TextReplacementEngine(dbQueue: db)
        let result = try await engine.process("Working on LM-12345 today.", date: .now)
        #expect(result == "Working on [LM 12345](https://example.com/12345) today.")
    }

    @Test("disabled tokens are left untouched")
    func disabledTokensPassthrough() async throws {
        let db = try makeDB(settings: [
            Setting.formatDateEnabledKey: "false",
            Setting.yesterdayEnabledKey: "false",
            Setting.emojiOfDayEnabledKey: "false"
        ])
        var engine = TextReplacementEngine(dbQueue: db)
        // Plugins that aren't active are simply not passed in, so their tags pass through.
        engine.plugins = [stub("other_plugin") { Issue.record("other_plugin should not be called"); return "stub" }]
        let input = "See {{dad_joke}} and {{format_date('%A')}} and {{yesterday}} and {{fun_fact}} and {{affirmation}} and {{emoji_of_day}} here"
        let result = try await engine.process(input, date: .now)
        #expect(result == input)
    }

    @Test("dad_joke plugin replaced with result")
    func dadJokeReplacement() async throws {
        let db = try makeDB(settings: [Setting.formatDateEnabledKey: "false"])
        var engine = TextReplacementEngine(dbQueue: db)
        engine.plugins = [stub("dad_joke") { "Why don't eggs tell jokes? They'd crack up." }]
        let result = try await engine.process("Here is: {{dad_joke}}!", date: .now)
        #expect(result == "Here is: Why don't eggs tell jokes? They'd crack up.!")
    }

    @Test("yesterday replaces with previous weekday name")
    func yesterdayDefault() async throws {
        let db = try makeDB(settings: [Setting.formatDateEnabledKey: "false"])
        let engine = TextReplacementEngine(dbQueue: db)
        // monday's previous workday is Friday May 30
        let result = try await engine.process("Updates since {{yesterday}}:", date: monday)
        #expect(result == "Updates since Friday:")
    }

    @Test("yesterday accepts custom strftime format")
    func yesterdayCustomFormat() async throws {
        let db = try makeDB(settings: [Setting.formatDateEnabledKey: "false"])
        let engine = TextReplacementEngine(dbQueue: db)
        let result = try await engine.process("Since {{yesterday('%Y-%m-%d')}}.", date: monday)
        #expect(result == "Since 2025-05-30.")
    }

    @Test("fun_fact plugin replaced with resolver result")
    func funFactReplacement() async throws {
        let db = try makeDB(settings: [Setting.formatDateEnabledKey: "false"])
        var engine = TextReplacementEngine(dbQueue: db)
        engine.plugins = [stub("fun_fact") { "Honey never spoils." }]
        let result = try await engine.process("Did you know? {{fun_fact}}", date: .now)
        #expect(result == "Did you know? Honey never spoils.")
    }

    @Test("affirmation plugin replaced with resolver result")
    func affirmationReplacement() async throws {
        let db = try makeDB(settings: [Setting.formatDateEnabledKey: "false"])
        var engine = TextReplacementEngine(dbQueue: db)
        engine.plugins = [stub("affirmation") { "You are doing great." }]
        let result = try await engine.process("{{affirmation}}", date: .now)
        #expect(result == "You are doing great.")
    }

    @Test("emoji_of_day is deterministic for a given date")
    func emojiOfDay() async throws {
        let db = try makeDB(settings: [Setting.formatDateEnabledKey: "false"])
        let engine = TextReplacementEngine(dbQueue: db)
        // monday = 2025-06-02, day 153; (153-1) % 30 = 2 → "💪"
        let result = try await engine.process("{{emoji_of_day}} standup", date: monday)
        #expect(result == "💪 standup")
    }

    @Test("entry_date defaults to ISO date of the entry")
    func entryDateDefault() async throws {
        let db = try makeDB(settings: [Setting.formatDateEnabledKey: "false"])
        let engine = TextReplacementEngine(dbQueue: db)
        let result = try await engine.process("Logged on {{entry_date}}.", date: .now, entryDate: monday)
        #expect(result == "Logged on 2025-06-02.")
    }

    @Test("entry_date accepts custom strftime format")
    func entryDateCustomFormat() async throws {
        let db = try makeDB(settings: [Setting.formatDateEnabledKey: "false"])
        let engine = TextReplacementEngine(dbQueue: db)
        let result = try await engine.process("Logged on {{entry_date('%A')}}.", date: .now, entryDate: monday)
        #expect(result == "Logged on Monday.")
    }

    @Test("entry_date is stripped to empty when there is no entry context")
    func entryDateNoContext() async throws {
        let db = try makeDB(settings: [Setting.formatDateEnabledKey: "false"])
        let engine = TextReplacementEngine(dbQueue: db)
        let result = try await engine.process("Header {{entry_date}} end", date: monday, entryDate: nil)
        #expect(result == "Header  end")
    }

    @Test("today and previous still default to day name after entry_date refactor")
    func dateTokenDefaultsUnchanged() async throws {
        let db = try makeDB()
        let engine = TextReplacementEngine(dbQueue: db)
        let result = try await engine.process("{{today}} after {{previous}}", date: monday)
        #expect(result == "Monday after Friday")
    }

    @Test("single-brace text is left untouched (only double braces are tokens)")
    func singleBracesPassThrough() async throws {
        let db = try makeDB()
        var engine = TextReplacementEngine(dbQueue: db)
        engine.plugins = [stub("yesterday_plugin") { Issue.record("plugin should not be called"); return "stub" }]
        let input = "code snippet: func f() { let x = {yesterday}; return x }"
        let result = try await engine.process(input, date: monday)
        #expect(result == input)
    }

    // MARK: - Plugins

    @Test("each occurrence of a plugin tag gets its own fetch")
    func pluginFetchPerOccurrence() async throws {
        let db = try makeDB()
        var engine = TextReplacementEngine(dbQueue: db)
        let counter = Counter()
        engine.plugins = [stub("dad_joke") { "joke \(await counter.next())" }]
        let result = try await engine.process("{{dad_joke}} / {{dad_joke}}", date: monday)
        #expect(result == "joke 1 / joke 2")
    }

    @Test("plugin output is not re-processed for built-in or other plugin tokens")
    func pluginOutputNotReprocessed() async throws {
        let db = try makeDB()
        var engine = TextReplacementEngine(dbQueue: db)
        engine.plugins = [
            stub("dad_joke") { "{{today}} {{fun_fact}}" },
            stub("fun_fact") { Issue.record("fun_fact should not be called"); return "fact" },
        ]
        let result = try await engine.process("{{dad_joke}}", date: monday)
        #expect(result == "{{today}} {{fun_fact}}")
    }

    @Test("built-in tokens still resolve alongside plugins")
    func pluginWithBuiltIns() async throws {
        let db = try makeDB()
        var engine = TextReplacementEngine(dbQueue: db)
        engine.plugins = [stub("affirmation") { "You got this." }]
        let result = try await engine.process("{{today}}: {{affirmation}}", date: monday)
        #expect(result == "Monday: You got this.")
    }

    @Test("custom regex replacements apply to plugin output")
    func customRegexAppliesToPluginOutput() async throws {
        let rep = CustomReplacement(name: "Shout", pattern: "great", template: "GREAT", enabled: true, sortOrder: 0)
        let db = try makeDB(replacements: [rep])
        var engine = TextReplacementEngine(dbQueue: db)
        engine.plugins = [stub("affirmation") { "You are great" }]
        let result = try await engine.process("{{affirmation}}", date: monday)
        #expect(result == "You are GREAT")
    }

    @Test("a failing plugin's fallback text is used and generation continues")
    func pluginFallbackOnFailure() async throws {
        let db = try makeDB()
        var engine = TextReplacementEngine(dbQueue: db)
        var starter = PluginStore.starterDefinition(tag: "dad_joke")
        starter.output?.fallback = "(no joke today)"
        let def = starter
        let runner = PluginRunner(
            transport: { _, _ in throw URLError(.notConnectedToInternet) },
            log: { _, _, _, _, _ in }
        )
        engine.plugins = [ResolvablePlugin(tag: "dad_joke") { await runner.resolve(def, secrets: [:]) }]
        let result = try await engine.process("Joke: {{dad_joke}}", date: monday)
        #expect(result == "Joke: (no joke today)")
    }
}

actor Counter {
    private var value = 0
    func next() -> Int {
        value += 1
        return value
    }
}
