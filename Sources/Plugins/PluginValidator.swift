import Foundation

struct PluginIssue: Sendable, Hashable, Identifiable {
    enum Severity: Sendable, Hashable {
        case error
        case warning
    }

    var severity: Severity
    var message: String

    var id: String { "\(severity)-\(message)" }

    static func error(_ message: String) -> PluginIssue { PluginIssue(severity: .error, message: message) }
    static func warning(_ message: String) -> PluginIssue { PluginIssue(severity: .warning, message: message) }
}

/// Static checks that run before a plugin can be enabled. Any `.error` issue blocks the plugin.
enum PluginValidator {
    static let maxFileBytes = 32 * 1024
    static let timeoutRange: ClosedRange<Double> = 1...15
    static let maxLengthRange: ClosedRange<Int> = 1...2000

    /// Tags owned by the built-in engine and Song of the Day line; plugins can't claim them.
    static let reservedTags: Set<String> = [
        "today", "format_date", "yesterday", "previous", "emoji_of_day", "entry_date",
        "song_link", "artist", "title", "notes", "playlist_link",
    ]

    static let forbiddenHeaders: Set<String> = ["host", "content-length", "user-agent"]

    private static let tagRegex = try! NSRegularExpression(pattern: "^[a-z][a-z0-9_]{1,39}$")
    private static let headerNameChars = CharacterSet(charactersIn:
        "!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")

    /// Decodes and validates a plugin file's contents.
    static func load(data: Data, fileStem: String) -> (definition: PluginDefinition?, issues: [PluginIssue]) {
        guard data.count <= maxFileBytes else {
            return (nil, [.error("File is larger than \(maxFileBytes / 1024) KB")])
        }
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, [.error("Not valid JSON (expected an object at the top level)")])
        }

        if let version = raw["schemaVersion"] as? Int, version > PluginDefinition.supportedSchemaVersion {
            return (nil, [.error("Uses schemaVersion \(version), which requires a newer StandupBuddy")])
        }

        let definition: PluginDefinition
        do {
            definition = try JSONDecoder().decode(PluginDefinition.self, from: data)
        } catch {
            return (nil, [.error(describe(decodingError: error))])
        }

        var issues = unknownKeyWarnings(raw)
        issues += validate(definition, fileStem: fileStem)
        return (definition, issues)
    }

    static func validate(_ def: PluginDefinition, fileStem: String) -> [PluginIssue] {
        var issues: [PluginIssue] = []

        if def.schemaVersion < 1 {
            issues.append(.error("schemaVersion must be 1"))
        }

        // Identity
        let range = NSRange(def.tag.startIndex..., in: def.tag)
        if tagRegex.firstMatch(in: def.tag, range: range) == nil {
            issues.append(.error("tag \"\(def.tag)\" must be 2–40 characters: lowercase letters, digits and _, starting with a letter"))
        }
        if reservedTags.contains(def.tag) {
            issues.append(.error("tag \"\(def.tag)\" is reserved by a built-in replacement"))
        }
        if def.id != def.tag {
            issues.append(.error("id \"\(def.id)\" must match tag \"\(def.tag)\""))
        }
        if def.id != fileStem {
            issues.append(.error("File name \"\(fileStem).json\" must match id \"\(def.id)\""))
        }
        if def.name.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(.error("name must not be empty"))
        }

        // Secrets
        var secretNames = Set<String>()
        for spec in def.secretSpecs {
            if spec.name.isEmpty || !spec.name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "_" }) {
                issues.append(.error("Secret name \"\(spec.name)\" must contain only letters, digits and _"))
            }
            if !secretNames.insert(spec.name).inserted {
                issues.append(.error("Secret \"\(spec.name)\" is declared more than once"))
            }
        }

        // URL
        if def.request.url.contains("${") {
            issues.append(.error("The URL can't contain placeholders; put secrets in headers or query values"))
        }
        if let components = URLComponents(string: def.request.url) {
            if components.scheme?.lowercased() != "https" {
                issues.append(.error("URL must use https"))
            }
            if (components.host ?? "").isEmpty {
                issues.append(.error("URL must include a host"))
            }
            if components.user != nil || components.password != nil {
                issues.append(.error("URL must not include credentials"))
            }
        } else {
            issues.append(.error("URL \"\(def.request.url)\" is not valid"))
        }

        // Limits
        if let t = def.request.timeoutSeconds, !timeoutRange.contains(t) {
            issues.append(.error("timeoutSeconds must be between \(Int(timeoutRange.lowerBound)) and \(Int(timeoutRange.upperBound))"))
        }
        if let m = def.output?.maxLength, !maxLengthRange.contains(m) {
            issues.append(.error("maxLength must be between \(maxLengthRange.lowerBound) and \(maxLengthRange.upperBound)"))
        }

        // Headers and query values may contain only literal text and ${secret.x}
        for (name, value) in (def.request.headers ?? [:]).sorted(by: { $0.key < $1.key }) {
            if name.isEmpty || !name.unicodeScalars.allSatisfy({ headerNameChars.contains($0) }) {
                issues.append(.error("Header name \"\(name)\" is not valid"))
            }
            if forbiddenHeaders.contains(name.lowercased()) {
                issues.append(.error("Header \"\(name)\" can't be set by a plugin"))
            }
            if value.contains(where: { $0 == "\r" || $0 == "\n" }) {
                issues.append(.error("Header \"\(name)\" must not contain line breaks"))
            }
            issues += secretOnlyIssues(value, location: "header \"\(name)\"", declared: secretNames)
        }
        for (name, value) in (def.request.query ?? [:]).sorted(by: { $0.key < $1.key }) {
            if name.isEmpty { issues.append(.error("Query parameter names must not be empty")) }
            issues += secretOnlyIssues(value, location: "query parameter \"\(name)\"", declared: secretNames)
        }

        // Response template may contain only paths (json) or ${body} (text), never secrets
        do {
            let placeholders = try PluginTemplate.placeholders(in: def.response.template)
            if placeholders.isEmpty {
                issues.append(.warning("Template has no placeholders, so every result will be the same text"))
            }
            for p in placeholders {
                switch (p, def.response.format) {
                case (.secret, _):
                    issues.append(.error("Secrets can't be used in the output template"))
                case (.body, .json):
                    issues.append(.error("${body} is only allowed when response.format is \"text\""))
                case (.path(let parts), .text):
                    issues.append(.error("${\(parts.joined(separator: "."))} needs response.format \"json\"; use ${body} for text"))
                default:
                    break
                }
            }
        } catch {
            issues.append(.error("Template: \(error.localizedDescription)"))
        }

        return issues
    }

    /// Error issues for every plugin that shares a tag with another file.
    static func duplicateTagIssues(_ tagsByFile: [(file: String, tag: String)]) -> [String: PluginIssue] {
        var filesByTag: [String: [String]] = [:]
        for entry in tagsByFile { filesByTag[entry.tag, default: []].append(entry.file) }
        var result: [String: PluginIssue] = [:]
        for (tag, files) in filesByTag where files.count > 1 {
            let names = files.sorted().map { "\($0).json" }.joined(separator: ", ")
            for file in files {
                result[file] = .error("tag \"\(tag)\" is used by more than one plugin (\(names))")
            }
        }
        return result
    }

    // MARK: - Helpers

    private static func secretOnlyIssues(_ value: String, location: String, declared: Set<String>) -> [PluginIssue] {
        do {
            var issues: [PluginIssue] = []
            for p in try PluginTemplate.placeholders(in: value) {
                switch p {
                case .secret(let name) where !declared.contains(name):
                    issues.append(.error("\(location) uses ${secret.\(name)}, which isn't declared in secrets"))
                case .secret:
                    break
                default:
                    issues.append(.error("\(location) can only use ${secret.name} placeholders"))
                }
            }
            return issues
        } catch {
            return [.error("\(location): \(error.localizedDescription)")]
        }
    }

    private static func unknownKeyWarnings(_ raw: [String: Any]) -> [PluginIssue] {
        var issues: [PluginIssue] = []
        func check(_ dict: [String: Any]?, known: Set<String>, prefix: String) {
            guard let dict else { return }
            for key in dict.keys.sorted() where !known.contains(key) {
                issues.append(.warning("Unknown key \"\(prefix)\(key)\" is ignored"))
            }
        }
        check(raw, known: PluginDefinition.knownTopLevelKeys, prefix: "")
        check(raw["request"] as? [String: Any], known: PluginDefinition.knownRequestKeys, prefix: "request.")
        check(raw["response"] as? [String: Any], known: PluginDefinition.knownResponseKeys, prefix: "response.")
        check(raw["output"] as? [String: Any], known: PluginDefinition.knownOutputKeys, prefix: "output.")
        for secret in raw["secrets"] as? [[String: Any]] ?? [] {
            check(secret, known: PluginDefinition.knownSecretKeys, prefix: "secrets[].")
        }
        return issues
    }

    private static func describe(decodingError error: Error) -> String {
        guard let error = error as? DecodingError else { return "Couldn't read plugin: \(error.localizedDescription)" }
        func path(_ ctx: DecodingError.Context) -> String {
            ctx.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let ctx):
            let p = path(ctx)
            return "Missing required key \"\(p.isEmpty ? "" : p + ".")\(key.stringValue)\""
        case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx):
            return "Wrong type for \"\(path(ctx))\": \(ctx.debugDescription)"
        case .dataCorrupted(let ctx):
            let p = path(ctx)
            return p.isEmpty ? "Invalid JSON: \(ctx.debugDescription)" : "Invalid value for \"\(p)\": \(ctx.debugDescription)"
        @unknown default:
            return "Couldn't read plugin: \(error.localizedDescription)"
        }
    }
}
