import Foundation
import GRDB
import Observation

/// One file in the plugins folder, with its validation and runtime state.
struct LoadedPlugin: Identifiable, Sendable {
    enum Status: Sendable {
        case ok
        case warning
        case error
        case needsSetup
        case notDownloaded
    }

    /// The file name without `.json`.
    let id: String
    let fileURL: URL
    var definition: PluginDefinition?
    var issues: [PluginIssue]
    var notDownloaded: Bool = false
    var enabled: Bool = false
    var missingSecrets: [PluginSecretSpec] = []

    var displayName: String { definition?.name ?? id }
    var hasErrors: Bool { issues.contains { $0.severity == .error } }
    /// Valid, downloaded and fully configured: may be enabled and run.
    var isUsable: Bool { definition != nil && !hasErrors && !notDownloaded && missingSecrets.isEmpty }
    /// Usable and switched on: runs during generation.
    var isActive: Bool { enabled && isUsable }

    var status: Status {
        if notDownloaded { return .notDownloaded }
        if hasErrors || definition == nil { return .error }
        if !missingSecrets.isEmpty { return .needsSetup }
        if issues.contains(where: { $0.severity == .warning }) { return .warning }
        return .ok
    }
}

/// Loads, seeds and toggles the JSON plugins in `<dataFolder>/plugins/`.
///
/// Reloads are cheap, so the store is reloaded whenever the data folder opens, the Plugins
/// settings tab appears, the user presses Reload, and before each generation. That picks up
/// edits made in an external editor without a file watcher.
@Observable
@MainActor
final class PluginStore {
    nonisolated static let folderName = "plugins"
    nonisolated static let seededIDsKey = "pluginsSeededIDs"
    nonisolated static func enabledKey(_ id: String) -> String { "plugin.\(id).enabled" }

    private(set) var plugins: [LoadedPlugin] = []
    private(set) var pluginsFolderURL: URL?
    private(set) var lastError: String?

    let bundledFolderURL: URL?
    var runner = PluginRunner()
    var secretsProvider: @MainActor (PluginDefinition) -> [String: String] = { PluginSecretsStore.values(for: $0) }

    @ObservationIgnored private var dbQueue: DatabaseQueue?

    init(bundledFolderURL: URL? = Bundle.main.url(forResource: "Plugins", withExtension: nil)) {
        self.bundledFolderURL = bundledFolderURL
    }

    var activePlugins: [LoadedPlugin] { plugins.filter(\.isActive) }

    // MARK: - Loading

    func reload(dataFolder: URL?, dbQueue: DatabaseQueue?) async {
        self.dbQueue = dbQueue
        guard let dataFolder, let dbQueue else {
            plugins = []
            pluginsFolderURL = nil
            return
        }
        let dir = dataFolder.appendingPathComponent(Self.folderName, isDirectory: true)
        pluginsFolderURL = dir
        lastError = nil

        do {
            try await seedIfNeeded(into: dir, dbQueue: dbQueue)
        } catch {
            lastError = "Couldn't set up the plugins folder: \(error.localizedDescription)"
        }

        var scanned = Self.scan(dir)

        let defaults: [(String, Bool)] = scanned.compactMap { p in
            p.definition.map { (p.id, $0.isEnabledByDefault) }
        }
        let flags: [String: Bool] = (try? await dbQueue.read { db in
            var result: [String: Bool] = [:]
            for (id, defaultValue) in defaults {
                result[id] = try Queries.setting(key: PluginStore.enabledKey(id), default: defaultValue, db: db)
            }
            return result
        }) ?? [:]

        for index in scanned.indices {
            guard let def = scanned[index].definition else { continue }
            scanned[index].enabled = flags[scanned[index].id] ?? def.isEnabledByDefault
            let stored = def.secretSpecs.isEmpty ? [:] : secretsProvider(def)
            scanned[index].missingSecrets = def.secretSpecs.filter { (stored[$0.name] ?? "").isEmpty }
        }
        plugins = scanned
    }

    /// Reads and validates every plugin file in `dir`. Pure file I/O, no database.
    nonisolated static func scan(_ dir: URL) -> [LoadedPlugin] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: []) else {
            return []
        }

        var loaded: [LoadedPlugin] = []
        for url in urls {
            let name = url.lastPathComponent
            // iCloud placeholder for a file that hasn't downloaded yet: ".dad_joke.json.icloud"
            if name.hasPrefix("."), name.hasSuffix(".json.icloud") {
                let realName = String(name.dropFirst().dropLast(".icloud".count))
                let realURL = dir.appendingPathComponent(realName)
                try? fm.startDownloadingUbiquitousItem(at: realURL)
                loaded.append(LoadedPlugin(
                    id: String(realName.dropLast(".json".count)),
                    fileURL: realURL,
                    definition: nil,
                    issues: [.warning("Not downloaded from iCloud yet")],
                    notDownloaded: true
                ))
                continue
            }
            guard !name.hasPrefix("."), url.pathExtension == "json",
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }

            let stem = url.deletingPathExtension().lastPathComponent
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > PluginValidator.maxFileBytes {
                loaded.append(LoadedPlugin(id: stem, fileURL: url, definition: nil,
                                           issues: [.error("File is larger than \(PluginValidator.maxFileBytes / 1024) KB")]))
                continue
            }
            guard let data = try? Data(contentsOf: url) else {
                loaded.append(LoadedPlugin(id: stem, fileURL: url, definition: nil, issues: [.error("Couldn't read the file")]))
                continue
            }
            let (definition, issues) = PluginValidator.load(data: data, fileStem: stem)
            loaded.append(LoadedPlugin(id: stem, fileURL: url, definition: definition, issues: issues))
        }

        // Two files claiming the same tag disables both.
        let tags = loaded.compactMap { p in p.definition.map { (file: p.id, tag: $0.tag) } }
        let duplicates = PluginValidator.duplicateTagIssues(tags)
        for index in loaded.indices {
            if let issue = duplicates[loaded[index].id] { loaded[index].issues.append(issue) }
        }

        return loaded.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    // MARK: - Seeding

    /// Copies bundled plugins that have never been seeded into `dir`. A built-in the user
    /// deletes stays deleted; a built-in added in a later app version is seeded once.
    func seedIfNeeded(into dir: URL, dbQueue: DatabaseQueue) async throws {
        let seededJSON = try await dbQueue.read { db in
            try Queries.settingString(key: PluginStore.seededIDsKey, db: db)
        }
        let alreadySeeded = Set(Self.decodeIDs(seededJSON))
        let newlySeeded = try Self.seed(into: dir, from: bundledFolderURL, skipping: alreadySeeded)
        guard !newlySeeded.isEmpty else { return }
        let value = Self.encodeIDs(alreadySeeded.union(newlySeeded))
        try await dbQueue.write { db in
            try Setting(id: PluginStore.seededIDsKey, value: value).save(db)
        }
    }

    /// Creates `dir` and copies bundled `*.json` files into it. Returns the ids handled.
    /// Ids in `skipping` are left alone; an existing file is never overwritten unless
    /// `overwrite` is true. Ids whose file already exists still count as seeded.
    nonisolated static func seed(into dir: URL, from bundled: URL?, skipping: Set<String> = [], overwrite: Bool = false) throws -> Set<String> {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let bundled else { return [] }
        let files = try fm.contentsOfDirectory(at: bundled, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        var handled = Set<String>()
        for file in files {
            let id = file.deletingPathExtension().lastPathComponent
            guard !skipping.contains(id) else { continue }
            let destination = dir.appendingPathComponent(file.lastPathComponent)
            if fm.fileExists(atPath: destination.path) {
                guard overwrite else {
                    handled.insert(id)
                    continue
                }
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: file, to: destination)
            handled.insert(id)
        }
        return handled
    }

    /// Overwrites the built-in plugin files with the bundled versions.
    func restoreDefaults() async throws {
        guard let dir = pluginsFolderURL else { return }
        let restored = try Self.seed(into: dir, from: bundledFolderURL, overwrite: true)
        if let dbQueue {
            let seededJSON = try await dbQueue.read { db in try Queries.settingString(key: PluginStore.seededIDsKey, db: db) }
            let value = Self.encodeIDs(Set(Self.decodeIDs(seededJSON)).union(restored))
            try await dbQueue.write { db in try Setting(id: PluginStore.seededIDsKey, value: value).save(db) }
        }
        await reload(dataFolder: dir.deletingLastPathComponent(), dbQueue: dbQueue)
    }

    nonisolated static func decodeIDs(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return ids
    }

    nonisolated static func encodeIDs(_ ids: Set<String>) -> String {
        guard let data = try? JSONEncoder().encode(ids.sorted()),
              let string = String(data: data, encoding: .utf8) else { return "[]" }
        return string
    }

    // MARK: - Actions

    func setEnabled(_ id: String, _ enabled: Bool) async {
        guard let dbQueue, let index = plugins.firstIndex(where: { $0.id == id }) else { return }
        do {
            try await dbQueue.write { db in
                try Setting(id: PluginStore.enabledKey(id), value: enabled ? "true" : "false").save(db)
            }
            plugins[index].enabled = enabled
        } catch {
            lastError = "Couldn't save plugin setting: \(error.localizedDescription)"
        }
    }

    /// Runs a plugin once and returns its text, throwing on failure (Settings → Test).
    func test(_ id: String) async throws -> String {
        guard let plugin = plugins.first(where: { $0.id == id }), let def = plugin.definition else {
            throw PluginRunError.invalidRequest("plugin isn't loaded")
        }
        guard !plugin.hasErrors else { throw PluginRunError.invalidRequest("fix the plugin's errors first") }
        return try await runner.run(def, secrets: secretsProvider(def))
    }

    /// Resolvers for every active plugin, for the text engine. Secrets are read now, on the
    /// main actor, so generation never touches the Keychain off the main thread.
    func resolvablePlugins() -> [ResolvablePlugin] {
        let runner = self.runner
        return activePlugins.compactMap { plugin in
            guard let def = plugin.definition else { return nil }
            let secrets = secretsProvider(def)
            return ResolvablePlugin(tag: def.tag) { await runner.resolve(def, secrets: secrets) }
        }
    }

    /// Writes a starter plugin for `tag` and returns its file URL.
    func createPlugin(tag rawTag: String) throws -> URL {
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "{}"))
        guard let dir = pluginsFolderURL else {
            throw PluginRunError.invalidRequest("no data folder is open")
        }
        let starter = Self.starterDefinition(tag: tag)
        if let problem = PluginValidator.validate(starter, fileStem: tag).first(where: { $0.severity == .error }) {
            throw PluginRunError.invalidRequest(problem.message)
        }
        if plugins.contains(where: { $0.definition?.tag == tag || $0.id == tag }) {
            throw PluginRunError.invalidRequest("a plugin named \"\(tag)\" already exists")
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(tag).json")
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw PluginRunError.invalidRequest("\(tag).json already exists")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(starter).write(to: url, options: .atomic)
        return url
    }

    nonisolated static func starterDefinition(tag: String) -> PluginDefinition {
        PluginDefinition(
            schemaVersion: PluginDefinition.supportedSchemaVersion,
            id: tag,
            tag: tag,
            name: tag.split(separator: "_").map { $0.capitalized }.joined(separator: " "),
            description: "Describe what this plugin inserts",
            enabledByDefault: false,
            request: .init(url: "https://example.com/api/random", query: [:], headers: ["Accept": "application/json"], timeoutSeconds: 10),
            response: .init(format: .json, template: "${message}"),
            output: .init(flatten: true, maxLength: 500, fallback: ""),
            secrets: []
        )
    }
}
