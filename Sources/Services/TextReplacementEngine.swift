import Foundation
import GRDB

/// An active plugin as the engine sees it: a tag and a resolver that never throws
/// (it returns the plugin's fallback text on failure).
struct ResolvablePlugin: Sendable {
    let tag: String
    let resolve: @Sendable () async -> String
}

struct TextReplacementEngine {
    private let dbQueue: DatabaseQueue

    /// Active API plugins, injected by GenerateService from the PluginStore.
    var plugins: [ResolvablePlugin] = []

    init(dbQueue: DatabaseQueue) {
        self.dbQueue = dbQueue
    }

    func process(_ text: String, date: Date = .now, entryDate: Date? = nil) async throws -> String {
        let (formatDateEnabled, yesterdayEnabled, emojiOfDayEnabled, entryDateEnabled) =
            try await dbQueue.read { db in (
                try Queries.setting(key: Setting.formatDateEnabledKey, db: db),
                try Queries.setting(key: Setting.yesterdayEnabledKey, db: db),
                try Queries.setting(key: Setting.emojiOfDayEnabledKey, db: db),
                try Queries.setting(key: Setting.entryDateEnabledKey, db: db)
            ) }
        let customReplacements = try await dbQueue.read { db in try Queries.enabledReplacements().fetchAll(db) }

        var result = text

        // 1. {{format_date('FMT')}}
        if formatDateEnabled {
            result = replaceFormatDate(in: result, date: date)
        }

        // 2. {{yesterday}} / {{yesterday('FMT')}}
        if yesterdayEnabled {
            result = replaceYesterday(in: result, date: date)
        }

        // 3. {{emoji_of_day}}
        if emojiOfDayEnabled {
            result = replaceEmojiOfDay(in: result, date: date)
        }

        // 4. {{entry_date}} / {{entry_date('FMT')}}
        if entryDateEnabled {
            result = replaceEntryDate(in: result, entryDate: entryDate)
        }

        // 5. API plugins. Runs after the built-in tokens so remote text can't inject
        //    {{today}} and friends, and before custom regex so the user's own rules still
        //    apply to plugin output.
        if !plugins.isEmpty {
            result = await replacePluginTokens(in: result)
        }

        // 6. Custom regex replacements (in sortOrder)
        for replacement in customReplacements {
            result = applyCustomReplacement(replacement, to: result)
        }

        return result
    }

    private func replaceFormatDate(in text: String, date: Date) -> String {
        replaceDateTokens(pattern: #"\{\{(?:format_date|today)(?:\(([^)]+)\))?\}\}"#, in: text, date: date)
    }

    private func replaceYesterday(in text: String, date: Date) -> String {
        replaceDateTokens(pattern: #"\{\{(?:yesterday|previous)(?:\(([^)]+)\))?\}\}"#, in: text, date: previousWorkday(from: date))
    }

    // Replaces {{entry_date}} / {{entry_date('FMT')}} with the entry's own date.
    // When there is no entry context (entryDate == nil), the token is stripped to "".
    private func replaceEntryDate(in text: String, entryDate: Date?) -> String {
        let pattern = #"\{\{entry_date(?:\(([^)]+)\))?\}\}"#
        guard let entryDate else {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
            let range = NSRange(text.startIndex..., in: text)
            return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        }
        return replaceDateTokens(pattern: pattern, in: text, date: entryDate, defaultFormat: "%Y-%m-%d")
    }

    // Replaces all matches of a strftime-style token pattern with the formatted date.
    // Capture group 1 is an optional format string; falls back to `defaultFormat` when absent.
    // Trims surrounding quote chars to tolerate ASCII ' and macOS smart quotes ' '.
    private func replaceDateTokens(pattern: String, in text: String, date: Date, defaultFormat: String = "%A") -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var result = text
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let quotes = CharacterSet(charactersIn: "'\u{2018}\u{2019}\u{201C}\u{201D}\"")
        for match in matches.reversed() {
            let fmtRange = match.range(at: 1)
            let fmt = fmtRange.location != NSNotFound
                ? ns.substring(with: fmtRange).trimmingCharacters(in: quotes)
                : defaultFormat
            result = (result as NSString).replacingCharacters(in: match.range, with: StrftimeFormatter.format(date, fmt))
        }
        return result
    }

    private func previousWorkday(from date: Date) -> Date {
        let cal = Calendar.current
        var candidate = cal.startOfDay(for: date)
        repeat {
            candidate = cal.date(byAdding: .day, value: -1, to: candidate)!
            let weekday = cal.component(.weekday, from: candidate)
            if weekday != 1 && weekday != 7 { return candidate }
        } while true
    }

    private static let pluginTokenRegex = try! NSRegularExpression(pattern: #"\{\{([a-z][a-z0-9_]*)\}\}"#)

    // Replaces every {{tag}} of an active plugin in a single scan of the input, one fetch per
    // occurrence. Because the scan runs over the original text, one plugin's output is never
    // re-scanned for another plugin's tag.
    private func replacePluginTokens(in text: String) async -> String {
        var byTag: [String: ResolvablePlugin] = [:]
        for plugin in plugins where byTag[plugin.tag] == nil { byTag[plugin.tag] = plugin }

        let ns = text as NSString
        let matches = Self.pluginTokenRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        var result = ""
        var cursor = 0
        for match in matches {
            guard let plugin = byTag[ns.substring(with: match.range(at: 1))] else { continue }
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            result += await plugin.resolve()
            cursor = match.range.location + match.range.length
        }
        result += ns.substring(from: cursor)
        return result
    }

    private func replaceEmojiOfDay(in text: String, date: Date) -> String {
        guard text.contains("{{emoji_of_day}}") else { return text }
        let cal = Calendar.current
        let dayOfYear = cal.ordinality(of: .day, in: .year, for: date) ?? 1
        let emoji = Self.dailyEmojis[(dayOfYear - 1) % Self.dailyEmojis.count]
        return text.replacingOccurrences(of: "{{emoji_of_day}}", with: emoji)
    }

    private static let dailyEmojis: [String] = [
        "🚀", "🌟", "💪", "🎯", "🔥", "✨", "🌈", "⚡️", "🎉", "🦋",
        "🌺", "🏆", "💡", "🎸", "🌊", "🦄", "🍀", "🎨", "🌙", "☀️",
        "🐝", "🎵", "🌻", "🦊", "🍕", "🌴", "🎭", "🔮", "🌸", "💫"
    ]

    private func applyCustomReplacement(_ replacement: CustomReplacement, to text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: replacement.pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement.template)
    }
}
