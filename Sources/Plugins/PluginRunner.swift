import Foundation

struct PluginHTTPResponse: Sendable {
    var data: Data
    var statusCode: Int
}

/// What the transport must enforce for one request.
struct PluginTransportPolicy: Sendable, Equatable {
    var maxBytes: Int
    /// When set (the plugin sends secrets), redirects must stay on this host.
    var lockedHost: String?
}

enum PluginRunError: Error, LocalizedError, Equatable {
    case invalidRequest(String)
    case missingSecret(String)
    case http(Int)
    case tooLarge(Int)
    case redirectBlocked(String)
    case network(String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .invalidRequest(let m): return "Invalid request: \(m)"
        case .missingSecret(let n): return "Missing secret \"\(n)\". Set it in Settings → Plugins."
        case .http(let code): return "HTTP \(code)"
        case .tooLarge(let max): return "Response is larger than \(max / 1024) KB"
        case .redirectBlocked(let m): return "Redirect blocked: \(m)"
        case .network(let m): return "Network error: \(m)"
        case .badResponse(let m): return "Couldn't read response: \(m)"
        }
    }
}

/// Executes a validated plugin: builds the GET request, fetches with size/redirect limits,
/// extracts text with the output template, and cleans it for Slack.
struct PluginRunner: Sendable {
    typealias Transport = @Sendable (URLRequest, PluginTransportPolicy) async throws -> PluginHTTPResponse

    static let maxResponseBytes = 64 * 1024
    static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "StandupBuddy/\(version) (https://github.com/bratta/standup-buddy)"
    }()

    var transport: Transport = PluginRunner.urlSessionTransport
    var log: @Sendable (APILogLevel, String, String, Int?, String) async -> Void = { level, source, url, status, message in
        await MainActor.run {
            APILogger.shared.log(level: level, source: source, method: "GET", url: url, statusCode: status, message: message)
        }
    }

    /// Runs the plugin, returning the fallback text on any failure. Never throws.
    func resolve(_ def: PluginDefinition, secrets: [String: String]) async -> String {
        do {
            return try await run(def, secrets: secrets)
        } catch {
            return def.fallback
        }
    }

    /// Runs the plugin and throws on failure (used by Settings → Test).
    func run(_ def: PluginDefinition, secrets: [String: String]) async throws -> String {
        let source = "Plugin: \(def.name)"
        let request: URLRequest
        do {
            request = try buildRequest(def, secrets: secrets)
        } catch {
            await log(.error, source, def.request.url, nil, error.localizedDescription)
            throw error
        }
        let loggedURL = Self.redact(request.url?.absoluteString ?? def.request.url, secrets: secrets)
        let policy = PluginTransportPolicy(
            maxBytes: Self.maxResponseBytes,
            lockedHost: def.secretSpecs.isEmpty ? nil : request.url?.host
        )

        let response: PluginHTTPResponse
        do {
            response = try await transport(request, policy)
        } catch let error as PluginRunError {
            await log(.error, source, loggedURL, nil, Self.redact(error.localizedDescription, secrets: secrets))
            throw error
        } catch {
            let wrapped = PluginRunError.network(error.localizedDescription)
            await log(.error, source, loggedURL, nil, Self.redact(wrapped.localizedDescription, secrets: secrets))
            throw wrapped
        }

        guard (200..<300).contains(response.statusCode) else {
            await log(.error, source, loggedURL, response.statusCode, "HTTP \(response.statusCode)")
            throw PluginRunError.http(response.statusCode)
        }
        if response.data.count > Self.maxResponseBytes {
            await log(.error, source, loggedURL, response.statusCode, PluginRunError.tooLarge(Self.maxResponseBytes).localizedDescription)
            throw PluginRunError.tooLarge(Self.maxResponseBytes)
        }

        do {
            let text = try extract(def, from: response.data)
            await log(.success, source, loggedURL, response.statusCode, "Fetched \(def.token)")
            return text
        } catch {
            let wrapped = (error as? PluginRunError) ?? .badResponse(error.localizedDescription)
            await log(.error, source, loggedURL, response.statusCode, wrapped.localizedDescription)
            throw wrapped
        }
    }

    // MARK: - Request

    func buildRequest(_ def: PluginDefinition, secrets: [String: String]) throws -> URLRequest {
        guard var components = URLComponents(string: def.request.url),
              components.scheme?.lowercased() == "https",
              !(components.host ?? "").isEmpty else {
            throw PluginRunError.invalidRequest("URL must be a valid https URL")
        }

        func fill(_ value: String) throws -> String {
            try PluginTemplate.render(value) { placeholder in
                guard case .secret(let name) = placeholder else {
                    throw PluginRunError.invalidRequest("only ${secret.name} placeholders are allowed here")
                }
                guard let secret = secrets[name], !secret.isEmpty else { throw PluginRunError.missingSecret(name) }
                return secret
            }
        }

        if let query = def.request.query, !query.isEmpty {
            var items = components.queryItems ?? []
            for (name, value) in query.sorted(by: { $0.key < $1.key }) {
                items.append(URLQueryItem(name: name, value: try fill(value)))
            }
            components.queryItems = items
        }
        guard let url = components.url else { throw PluginRunError.invalidRequest("couldn't build URL") }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: def.timeout)
        request.httpMethod = "GET"
        for (name, value) in (def.request.headers ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard !PluginValidator.forbiddenHeaders.contains(name.lowercased()) else { continue }
            request.setValue(try fill(value), forHTTPHeaderField: name)
        }
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    // MARK: - Response

    func extract(_ def: PluginDefinition, from data: Data) throws -> String {
        let rendered: String
        switch def.response.format {
        case .text:
            let body = String(decoding: data, as: UTF8.self)
            rendered = try PluginTemplate.render(def.response.template) { placeholder in
                guard case .body = placeholder else { throw PluginRunError.badResponse("text responses only support ${body}") }
                return body
            }
        case .json:
            let root: Any
            do {
                root = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            } catch {
                throw PluginRunError.badResponse("not valid JSON")
            }
            rendered = try PluginTemplate.render(def.response.template) { placeholder in
                guard case .path(let parts) = placeholder else {
                    throw PluginRunError.badResponse("JSON responses only support ${path} placeholders")
                }
                do {
                    return try JSONValuePath.string(at: parts, in: root)
                } catch {
                    throw PluginRunError.badResponse(error.localizedDescription)
                }
            }
        }
        let cleaned = Self.clean(rendered, flatten: def.flatten, maxLength: def.maxLength)
        guard !cleaned.isEmpty else { throw PluginRunError.badResponse("the template produced empty text") }
        return cleaned
    }

    /// Removes control characters, optionally flattens to one line, and truncates.
    static func clean(_ text: String, flatten: Bool, maxLength: Int) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        // Only general-category Cc: format characters (e.g. the zero-width joiner in emoji) stay.
        var stripped = String(String.UnicodeScalarView(normalized.unicodeScalars.filter { scalar in
            scalar == "\n" || scalar == "\t" || scalar.properties.generalCategory != .control
        }))
        stripped = flatten ? stripped.flattenedForSlack() : stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        guard stripped.count > maxLength else { return stripped }
        guard maxLength > 1 else { return String(stripped.prefix(maxLength)) }
        return String(stripped.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Replaces secret values (and their percent-encoded forms) with bullets.
    static func redact(_ text: String, secrets: [String: String]) -> String {
        var result = text
        for value in secrets.values where !value.isEmpty {
            result = result.replacingOccurrences(of: value, with: "••••")
            if let encoded = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), encoded != value {
                result = result.replacingOccurrences(of: encoded, with: "••••")
            }
        }
        return result
    }

    // MARK: - Production transport

    /// Cookie-less session shared by all plugins so one plugin can't see another's cookies.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    static let urlSessionTransport: Transport = { request, policy in
        let guardDelegate = RedirectGuard(lockedHost: policy.lockedHost)
        let (bytes, response) = try await session.bytes(for: request, delegate: guardDelegate)
        if let blocked = guardDelegate.blockedReason { throw PluginRunError.redirectBlocked(blocked) }
        guard let http = response as? HTTPURLResponse else { throw PluginRunError.badResponse("not an HTTP response") }
        if http.expectedContentLength > Int64(policy.maxBytes) { throw PluginRunError.tooLarge(policy.maxBytes) }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > policy.maxBytes { throw PluginRunError.tooLarge(policy.maxBytes) }
        }
        return PluginHTTPResponse(data: data, statusCode: http.statusCode)
    }
}

/// Refuses redirects off HTTPS, and off the original host when the plugin sends secrets.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lockedHost: String?
    private let lock = NSLock()
    private var _blockedReason: String?

    var blockedReason: String? { lock.withLock { _blockedReason } }

    init(lockedHost: String?) {
        self.lockedHost = lockedHost
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let url = request.url, url.scheme?.lowercased() == "https" else {
            lock.withLock { _blockedReason = "redirect to a non-https URL" }
            return nil
        }
        if let lockedHost, url.host?.lowercased() != lockedHost.lowercased() {
            lock.withLock { _blockedReason = "redirect to another host (\(url.host ?? "?")) while sending secrets" }
            return nil
        }
        return request
    }
}
