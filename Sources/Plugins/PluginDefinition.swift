import Foundation

/// A user-editable, API-driven text replacement loaded from `<dataFolder>/plugins/<id>.json`.
///
/// The JSON is validated by `PluginValidator` before use and executed by `PluginRunner`.
/// Enabled state lives in the database (`plugin.<id>.enabled`), never in the file, so toggling
/// a plugin never rewrites the user's JSON.
struct PluginDefinition: Codable, Sendable, Equatable {
    static let supportedSchemaVersion = 1

    var schemaVersion: Int
    var id: String
    var tag: String
    var name: String
    var description: String?
    var enabledByDefault: Bool?
    var request: Request
    var response: Response
    var output: Output?
    var secrets: [PluginSecretSpec]?

    struct Request: Codable, Sendable, Equatable {
        var url: String
        var query: [String: String]?
        var headers: [String: String]?
        var timeoutSeconds: Double?
    }

    struct Response: Codable, Sendable, Equatable {
        enum Format: String, Codable, Sendable {
            case json
            case text
        }

        var format: Format
        /// Output template. `${path.to.value}` reads from a JSON response, `${body}` is the
        /// whole body of a `text` response.
        var template: String
    }

    struct Output: Codable, Sendable, Equatable {
        var flatten: Bool?
        var maxLength: Int?
        var fallback: String?
    }

    // MARK: - Resolved values with defaults

    static let defaultTimeout: Double = 10
    static let defaultMaxLength = 500

    var timeout: Double { request.timeoutSeconds ?? Self.defaultTimeout }
    var maxLength: Int { output?.maxLength ?? Self.defaultMaxLength }
    var flatten: Bool { output?.flatten ?? true }
    var fallback: String { output?.fallback ?? "" }
    var isEnabledByDefault: Bool { enabledByDefault ?? true }
    var secretSpecs: [PluginSecretSpec] { secrets ?? [] }
    var token: String { "{{\(tag)}}" }

    /// The request host, for display.
    var host: String? { URL(string: request.url)?.host }

    // MARK: - Known keys (for unknown-key warnings)

    static let knownTopLevelKeys: Set<String> = [
        "schemaVersion", "id", "tag", "name", "description", "enabledByDefault",
        "request", "response", "output", "secrets",
    ]
    static let knownRequestKeys: Set<String> = ["url", "query", "headers", "timeoutSeconds"]
    static let knownResponseKeys: Set<String> = ["format", "template"]
    static let knownOutputKeys: Set<String> = ["flatten", "maxLength", "fallback"]
    static let knownSecretKeys: Set<String> = ["name", "label", "help"]
}

/// A secret (e.g. an API key) a plugin needs. The value is stored in the Keychain and
/// referenced as `${secret.<name>}` in header or query values.
struct PluginSecretSpec: Codable, Sendable, Equatable, Hashable {
    var name: String
    var label: String?
    var help: String?

    var displayLabel: String { label ?? name }
}
