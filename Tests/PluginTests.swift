import Testing
import Foundation
import GRDB
@testable import StandupBuddy

// MARK: - Fixtures

private func pluginJSON(
    tag: String = "cat_fact",
    url: String = "https://example.com/fact",
    format: String = "json",
    template: String = "${fact}",
    extra: String = "",
    headers: String = #"{ "Accept": "application/json" }"#,
    query: String = "{}",
    secrets: String = "[]",
    schemaVersion: Int = 1
) -> Data {
    Data("""
    {
      "schemaVersion": \(schemaVersion),
      "id": "\(tag)",
      "tag": "\(tag)",
      "name": "Cat Fact",
      "request": { "url": "\(url)", "headers": \(headers), "query": \(query) },
      "response": { "format": "\(format)", "template": "\(template)" },
      "secrets": \(secrets)\(extra)
    }
    """.utf8)
}

private func errors(_ issues: [PluginIssue]) -> [String] {
    issues.filter { $0.severity == .error }.map(\.message)
}

private func warnings(_ issues: [PluginIssue]) -> [String] {
    issues.filter { $0.severity == .warning }.map(\.message)
}

private func definition(_ data: Data, stem: String = "cat_fact") throws -> PluginDefinition {
    try #require(PluginValidator.load(data: data, fileStem: stem).definition)
}

private func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PluginTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func silentRunner(_ transport: @escaping PluginRunner.Transport) -> PluginRunner {
    PluginRunner(transport: transport, log: { _, _, _, _, _ in })
}

private func respond(_ body: String, status: Int = 200) -> PluginRunner.Transport {
    { _, _ in PluginHTTPResponse(data: Data(body.utf8), statusCode: status) }
}

// MARK: - Template & path

@Suite("PluginTemplate")
struct PluginTemplateTests {
    @Test("parses paths, body and secrets")
    func parsesPlaceholders() throws {
        let ps = try PluginTemplate.placeholders(in: "${a.b.0} - ${body} ${secret.apiKey}")
        #expect(ps == [.path(["a", "b", "0"]), .body, .secret("apiKey")])
    }

    @Test("rejects malformed placeholders", arguments: ["${", "${}", "${a..b}", "${a b}", "${secret.a.b}"])
    func rejectsMalformed(_ template: String) {
        #expect(throws: PluginTemplate.ParseError.self) { try PluginTemplate.parse(template) }
    }

    @Test("renders literal text around placeholders")
    func renders() throws {
        let out = try PluginTemplate.render("Q: ${q} A: ${a}") { p in
            guard case .path(let parts) = p else { return "?" }
            return parts.joined().uppercased()
        }
        #expect(out == "Q: Q A: A")
    }

    @Test("JSON path walks objects and arrays and renders scalars")
    func jsonPath() throws {
        let root = try JSONSerialization.jsonObject(with: Data(#"{"data":{"items":[{"text":"hi","n":3,"ok":true,"none":null}]}}"#.utf8))
        #expect(try JSONValuePath.string(at: ["data", "items", "0", "text"], in: root) == "hi")
        #expect(try JSONValuePath.string(at: ["data", "items", "0", "n"], in: root) == "3")
        #expect(try JSONValuePath.string(at: ["data", "items", "0", "ok"], in: root) == "true")
        #expect(try JSONValuePath.string(at: ["data", "items", "0", "none"], in: root) == "")
        #expect(throws: JSONValuePath.PathError.self) { try JSONValuePath.string(at: ["data", "items", "1"], in: root) }
        #expect(throws: JSONValuePath.PathError.self) { try JSONValuePath.string(at: ["data"], in: root) }
        #expect(throws: JSONValuePath.PathError.self) { try JSONValuePath.string(at: ["missing"], in: root) }
    }
}

// MARK: - Validator

@Suite("PluginValidator")
struct PluginValidatorTests {
    @Test("a well-formed plugin has no issues")
    func valid() {
        let (def, issues) = PluginValidator.load(data: pluginJSON(), fileStem: "cat_fact")
        #expect(def != nil)
        #expect(issues.isEmpty)
    }

    @Test("bundled default plugins are valid")
    func bundledDefaultsValid() throws {
        let dir = try #require(Bundle.main.url(forResource: "Plugins", withExtension: nil))
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(Set(files.map(\.lastPathComponent)) == ["dad_joke.json", "fun_fact.json", "affirmation.json"])
        for file in files {
            let (def, issues) = PluginValidator.load(data: try Data(contentsOf: file), fileStem: file.deletingPathExtension().lastPathComponent)
            #expect(def != nil, "\(file.lastPathComponent)")
            #expect(issues.isEmpty, "\(file.lastPathComponent): \(issues)")
        }
    }

    @Test("http URLs are rejected")
    func requiresHTTPS() {
        let issues = PluginValidator.load(data: pluginJSON(url: "http://example.com"), fileStem: "cat_fact").issues
        #expect(errors(issues).contains("URL must use https"))
    }

    @Test("reserved tags are rejected")
    func reservedTag() {
        let issues = PluginValidator.load(data: pluginJSON(tag: "today"), fileStem: "today").issues
        #expect(errors(issues).contains { $0.contains("reserved") })
    }

    @Test("bad tag syntax is rejected")
    func badTag() {
        let issues = PluginValidator.load(data: pluginJSON(tag: "Cat-Fact"), fileStem: "Cat-Fact").issues
        #expect(!errors(issues).isEmpty)
    }

    @Test("file name must match id")
    func fileNameMismatch() {
        let issues = PluginValidator.load(data: pluginJSON(), fileStem: "other").issues
        #expect(errors(issues).contains { $0.contains("File name") })
    }

    @Test("duplicate tags disable every file that uses them")
    func duplicateTags() {
        let issues = PluginValidator.duplicateTagIssues([(file: "a", tag: "x"), (file: "b", tag: "x"), (file: "c", tag: "y")])
        #expect(Set(issues.keys) == ["a", "b"])
    }

    @Test("undeclared secrets are rejected")
    func undeclaredSecret() {
        let issues = PluginValidator.load(data: pluginJSON(headers: #"{ "X-Api-Key": "${secret.apiKey}" }"#), fileStem: "cat_fact").issues
        #expect(errors(issues).contains { $0.contains("isn't declared") })
    }

    @Test("declared secrets in headers and query are allowed")
    func declaredSecret() {
        let data = pluginJSON(
            headers: #"{ "Authorization": "Bearer ${secret.apiKey}" }"#,
            query: #"{ "key": "${secret.apiKey}" }"#,
            secrets: #"[{ "name": "apiKey", "label": "API Key" }]"#
        )
        #expect(errors(PluginValidator.load(data: data, fileStem: "cat_fact").issues).isEmpty)
    }

    @Test("secrets in the URL are rejected")
    func secretInURL() {
        let data = pluginJSON(url: "https://example.com/${secret.apiKey}", secrets: #"[{ "name": "apiKey" }]"#)
        #expect(errors(PluginValidator.load(data: data, fileStem: "cat_fact").issues).contains { $0.contains("placeholders") })
    }

    @Test("secrets in the output template are rejected")
    func secretInTemplate() {
        let data = pluginJSON(template: "${secret.apiKey}", secrets: #"[{ "name": "apiKey" }]"#)
        #expect(errors(PluginValidator.load(data: data, fileStem: "cat_fact").issues).contains { $0.contains("output template") })
    }

    @Test("format and template placeholders must agree")
    func formatMismatch() {
        #expect(!errors(PluginValidator.load(data: pluginJSON(format: "text", template: "${fact}"), fileStem: "cat_fact").issues).isEmpty)
        #expect(!errors(PluginValidator.load(data: pluginJSON(format: "json", template: "${body}"), fileStem: "cat_fact").issues).isEmpty)
        #expect(errors(PluginValidator.load(data: pluginJSON(format: "text", template: "${body}"), fileStem: "cat_fact").issues).isEmpty)
    }

    @Test("forbidden headers are rejected")
    func forbiddenHeader() {
        let issues = PluginValidator.load(data: pluginJSON(headers: #"{ "User-Agent": "x" }"#), fileStem: "cat_fact").issues
        #expect(!errors(issues).isEmpty)
    }

    @Test("a future schemaVersion asks for a newer app")
    func futureSchema() {
        let (def, issues) = PluginValidator.load(data: pluginJSON(schemaVersion: 2), fileStem: "cat_fact")
        #expect(def == nil)
        #expect(errors(issues).contains { $0.contains("newer StandupBuddy") })
    }

    @Test("unknown keys are warnings, not errors")
    func unknownKeys() {
        let issues = PluginValidator.load(data: pluginJSON(extra: #", "color": "blue""#), fileStem: "cat_fact").issues
        #expect(errors(issues).isEmpty)
        #expect(warnings(issues).contains { $0.contains("color") })
    }

    @Test("missing required keys and invalid JSON are errors")
    func decodeErrors() {
        let missing = PluginValidator.load(data: Data(#"{"schemaVersion":1}"#.utf8), fileStem: "x")
        #expect(missing.definition == nil)
        #expect(errors(missing.issues).first?.contains("Missing required key") == true)
        #expect(PluginValidator.load(data: Data("{ nope".utf8), fileStem: "x").definition == nil)
    }

    @Test("out-of-range limits are rejected")
    func limits() {
        let issues = PluginValidator.load(data: pluginJSON(extra: #", "output": { "maxLength": 99999 }"#), fileStem: "cat_fact").issues
        #expect(errors(issues).contains { $0.contains("maxLength") })
    }
}

// MARK: - Runner

@Suite("PluginRunner")
struct PluginRunnerTests {
    @Test("extracts a JSON field and flattens it")
    func jsonExtraction() async throws {
        let def = try definition(pluginJSON())
        let runner = silentRunner(respond(#"{"fact":"Cats  sleep\n  a lot."}"#))
        #expect(try await runner.run(def, secrets: [:]) == "Cats  sleep a lot.")
    }

    @Test("combines several fields with a template")
    func multiFieldTemplate() async throws {
        let def = try definition(pluginJSON(template: "${setup} … ${punchline}"))
        let runner = silentRunner(respond(#"{"setup":"Why?","punchline":"Because."}"#))
        #expect(try await runner.run(def, secrets: [:]) == "Why? … Because.")
    }

    @Test("plain-text responses use ${body}")
    func textFormat() async throws {
        let def = try definition(pluginJSON(format: "text", template: "Joke: ${body}"))
        let runner = silentRunner(respond("I'm reading a book on anti-gravity.\n"))
        #expect(try await runner.run(def, secrets: [:]) == "Joke: I'm reading a book on anti-gravity.")
    }

    @Test("non-2xx responses fail and resolve to the fallback")
    func httpError() async throws {
        let def = try definition(pluginJSON(extra: #", "output": { "fallback": "n/a" }"#))
        let runner = silentRunner(respond("{}", status: 503))
        await #expect(throws: PluginRunError.http(503)) { try await runner.run(def, secrets: [:]) }
        #expect(await runner.resolve(def, secrets: [:]) == "n/a")
    }

    @Test("oversized responses are rejected")
    func tooLarge() async throws {
        let def = try definition(pluginJSON())
        let big = String(repeating: "a", count: PluginRunner.maxResponseBytes + 1)
        let runner = silentRunner(respond(#"{"fact":"\#(big)"}"#))
        await #expect(throws: PluginRunError.tooLarge(PluginRunner.maxResponseBytes)) { try await runner.run(def, secrets: [:]) }
    }

    @Test("a missing JSON field fails")
    func missingField() async throws {
        let def = try definition(pluginJSON())
        let runner = silentRunner(respond(#"{"other":"x"}"#))
        await #expect(throws: PluginRunError.self) { try await runner.run(def, secrets: [:]) }
    }

    @Test("secrets fill headers and query values, and the app sets User-Agent")
    func secretSubstitution() async throws {
        let def = try definition(pluginJSON(
            headers: #"{ "Authorization": "Bearer ${secret.apiKey}" }"#,
            query: #"{ "key": "${secret.apiKey}", "lang": "en" }"#,
            secrets: #"[{ "name": "apiKey" }]"#
        ))
        let request = try PluginRunner().buildRequest(def, secrets: ["apiKey": "s3cret"])
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer s3cret")
        #expect(request.url?.absoluteString == "https://example.com/fact?key=s3cret&lang=en")
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("StandupBuddy/") == true)
        #expect(request.httpMethod == "GET")
    }

    @Test("a missing secret fails before any request is made")
    func missingSecret() async throws {
        let def = try definition(pluginJSON(headers: #"{ "X-Key": "${secret.apiKey}" }"#, secrets: #"[{ "name": "apiKey" }]"#))
        let runner = silentRunner { _, _ in Issue.record("transport should not be called"); return PluginHTTPResponse(data: Data(), statusCode: 200) }
        await #expect(throws: PluginRunError.missingSecret("apiKey")) { try await runner.run(def, secrets: [:]) }
    }

    @Test("plugins with secrets lock redirects to their host")
    func redirectPolicy() async throws {
        let withSecret = try definition(pluginJSON(headers: #"{ "X-Key": "${secret.k}" }"#, secrets: #"[{ "name": "k" }]"#))
        let box = PolicyBox()
        let runner = silentRunner { _, policy in
            await box.set(policy)
            return PluginHTTPResponse(data: Data(#"{"fact":"ok"}"#.utf8), statusCode: 200)
        }
        _ = try await runner.run(withSecret, secrets: ["k": "v"])
        #expect(await box.policy?.lockedHost == "example.com")
        _ = try await runner.run(try definition(pluginJSON()), secrets: [:])
        #expect(await box.policy?.lockedHost == nil)
    }

    @Test("secret values are redacted from log text")
    func redaction() async throws {
        let def = try definition(pluginJSON(query: #"{ "key": "${secret.k}" }"#, secrets: #"[{ "name": "k" }]"#))
        let logs = LogBox()
        let runner = PluginRunner(transport: respond("{}", status: 401), log: { _, _, url, _, message in
            await logs.append(url + " " + message)
        })
        _ = await runner.resolve(def, secrets: ["k": "top secret"])
        let all = await logs.lines.joined(separator: "\n")
        #expect(!all.contains("top secret"))
        #expect(!all.contains("top%20secret"))
        #expect(all.contains("••••"))
    }

    @Test("cleaning strips control characters, keeps emoji joiners and truncates")
    func cleaning() {
        #expect(PluginRunner.clean("a\u{0007}b\r\nc", flatten: true, maxLength: 100) == "ab c")
        #expect(PluginRunner.clean("👨‍👩‍👧", flatten: true, maxLength: 100) == "👨‍👩‍👧")
        #expect(PluginRunner.clean("abcdefghij", flatten: true, maxLength: 5) == "abcd…")
        #expect(PluginRunner.clean(" line1\nline2 ", flatten: false, maxLength: 100) == "line1\nline2")
    }
}

private actor PolicyBox {
    var policy: PluginTransportPolicy?
    func set(_ p: PluginTransportPolicy) { policy = p }
}

private actor LogBox {
    var lines: [String] = []
    func append(_ s: String) { lines.append(s) }
}

// MARK: - Store, seeding & migration

@Suite("PluginStore")
@MainActor
struct PluginStoreTests {
    nonisolated func makeDB() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        _ = AppDatabase(dbQueue: queue)
        return queue
    }

    func makeBundled() throws -> URL {
        let dir = try makeTempDir()
        try pluginJSON(tag: "dad_joke").write(to: dir.appendingPathComponent("dad_joke.json"))
        try pluginJSON(tag: "fun_fact").write(to: dir.appendingPathComponent("fun_fact.json"))
        return dir
    }

    @Test("first reload seeds bundled plugins and loads them enabled")
    func seedsOnFirstReload() async throws {
        let data = try makeTempDir()
        let store = PluginStore(bundledFolderURL: try makeBundled())
        await store.reload(dataFolder: data, dbQueue: try makeDB())
        #expect(store.plugins.map(\.id).sorted() == ["dad_joke", "fun_fact"])
        #expect(store.activePlugins.count == 2)
        #expect(FileManager.default.fileExists(atPath: data.appendingPathComponent("plugins/dad_joke.json").path))
    }

    @Test("seeding is idempotent and a deleted built-in stays deleted")
    func deletedBuiltInStaysDeleted() async throws {
        let data = try makeTempDir()
        let db = try makeDB()
        let store = PluginStore(bundledFolderURL: try makeBundled())
        await store.reload(dataFolder: data, dbQueue: db)
        try FileManager.default.removeItem(at: data.appendingPathComponent("plugins/dad_joke.json"))
        await store.reload(dataFolder: data, dbQueue: db)
        #expect(store.plugins.map(\.id) == ["fun_fact"])
    }

    @Test("user edits are kept until Restore Defaults overwrites them")
    func restoreDefaults() async throws {
        let data = try makeTempDir()
        let db = try makeDB()
        let store = PluginStore(bundledFolderURL: try makeBundled())
        await store.reload(dataFolder: data, dbQueue: db)
        let file = data.appendingPathComponent("plugins/dad_joke.json")
        try Data("broken".utf8).write(to: file)
        await store.reload(dataFolder: data, dbQueue: db)
        #expect(store.plugins.first { $0.id == "dad_joke" }?.status == .error)
        #expect(!store.activePlugins.contains { $0.id == "dad_joke" })

        try await store.restoreDefaults()
        #expect(store.plugins.first { $0.id == "dad_joke" }?.status == .ok)
    }

    @Test("enabled state is stored in the database")
    func toggling() async throws {
        let data = try makeTempDir()
        let db = try makeDB()
        let store = PluginStore(bundledFolderURL: try makeBundled())
        await store.reload(dataFolder: data, dbQueue: db)
        await store.setEnabled("dad_joke", false)
        await store.reload(dataFolder: data, dbQueue: db)
        #expect(store.plugins.first { $0.id == "dad_joke" }?.enabled == false)
        let stored = try await db.read { try Queries.settingString(key: PluginStore.enabledKey("dad_joke"), db: $0) }
        #expect(stored == "false")
    }

    @Test("plugins missing a secret need setup and aren't active")
    func needsSetup() async throws {
        let data = try makeTempDir()
        let plugins = data.appendingPathComponent("plugins")
        try FileManager.default.createDirectory(at: plugins, withIntermediateDirectories: true)
        try pluginJSON(headers: #"{ "X-Key": "${secret.k}" }"#, secrets: #"[{ "name": "k" }]"#)
            .write(to: plugins.appendingPathComponent("cat_fact.json"))
        let store = PluginStore(bundledFolderURL: nil)
        var stored: [String: String] = [:]
        store.secretsProvider = { _ in stored }
        let db = try makeDB()

        await store.reload(dataFolder: data, dbQueue: db)
        #expect(store.plugins.first?.status == .needsSetup)
        #expect(store.activePlugins.isEmpty)

        stored = ["k": "value"]
        await store.reload(dataFolder: data, dbQueue: db)
        #expect(store.plugins.first?.status == .ok)
        #expect(store.resolvablePlugins().map(\.tag) == ["cat_fact"])
    }

    @Test("iCloud placeholders are listed as not downloaded")
    func notDownloaded() throws {
        let dir = try makeTempDir()
        try Data().write(to: dir.appendingPathComponent(".cat_fact.json.icloud"))
        let loaded = PluginStore.scan(dir)
        #expect(loaded.map(\.id) == ["cat_fact"])
        #expect(loaded.first?.status == .notDownloaded)
    }

    @Test("New Plugin writes a valid, disabled starter file")
    func createFromTemplate() async throws {
        let data = try makeTempDir()
        let db = try makeDB()
        let store = PluginStore(bundledFolderURL: nil)
        await store.reload(dataFolder: data, dbQueue: db)
        let url = try store.createPlugin(tag: "{{cat_fact}}")
        #expect(url.lastPathComponent == "cat_fact.json")
        await store.reload(dataFolder: data, dbQueue: db)
        let plugin = try #require(store.plugins.first)
        #expect(!plugin.hasErrors)
        #expect(plugin.enabled == false)
        #expect(throws: (any Error).self) { try store.createPlugin(tag: "cat_fact") }
        #expect(throws: (any Error).self) { try store.createPlugin(tag: "today") }
    }

    @Test("v8 migration carries the old API toggles over to plugin keys")
    func migration() throws {
        let queue = try DatabaseQueue()
        let migrator = AppDatabase.makeMigrator()
        try migrator.migrate(queue, upTo: "v7_songOfDay")
        try queue.write { db in
            try db.execute(sql: "UPDATE setting SET value = 'false' WHERE id = 'dadJokeEnabled'")
        }
        try migrator.migrate(queue)
        let (dadJoke, funFact, affirmation, oldKeyRow) = try queue.read { db in (
            try Queries.settingString(key: "plugin.dad_joke.enabled", db: db),
            try Queries.settingString(key: "plugin.fun_fact.enabled", db: db),
            try Queries.settingString(key: "plugin.affirmation.enabled", db: db),
            try Row.fetchOne(db, sql: "SELECT 1 FROM setting WHERE id = 'dadJokeEnabled'")
        ) }
        #expect(dadJoke == "false")
        #expect(funFact == "true")
        #expect(affirmation == "true")
        #expect(oldKeyRow == nil)
    }

    @Test("GenerateService resolves plugin tags in entries")
    nonisolated func generateWithPlugins() async throws {
        let db = try makeDB()
        let today = Date.now
        try await db.write { d in
            var item = StandupItem(date: today, details: "Joke: {{dad_joke}}", category: .standup)
            try item.insert(d)
        }
        var svc = GenerateService(dbQueue: db, plugins: [ResolvablePlugin(tag: "dad_joke") { "ha" }])
        svc.prFetcher = { _ in [] }
        #expect(svc.pluginTags == ["dad_joke"])
        let output = try await svc.generate(today: today)
        #expect(output.contains("* Joke: ha"))
    }
}
