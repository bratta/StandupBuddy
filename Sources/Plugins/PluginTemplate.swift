import Foundation

/// Parses and renders the `${…}` placeholders used in plugin templates, headers and query values.
///
/// Placeholder forms:
/// - `${body}`: the whole response body (text responses only)
/// - `${secret.name}`: a Keychain-stored secret (header and query values only)
/// - `${a.b.0.c}`: a JSON path (JSON responses only)
enum PluginTemplate {
    enum Placeholder: Equatable, Sendable {
        case body
        case secret(String)
        case path([String])
    }

    enum Segment: Equatable, Sendable {
        case literal(String)
        case placeholder(Placeholder)
    }

    struct ParseError: Error, LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    private static let identifierChars = CharacterSet(charactersIn:
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")

    static func parse(_ template: String) throws -> [Segment] {
        var segments: [Segment] = []
        var literal = ""
        var rest = Substring(template)

        while let open = rest.range(of: "${") {
            literal += rest[rest.startIndex..<open.lowerBound]
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.firstIndex(of: "}") else {
                throw ParseError(message: "Unclosed placeholder starting at \"${\(afterOpen.prefix(20))\"")
            }
            let inner = String(afterOpen[afterOpen.startIndex..<close])
            if !literal.isEmpty {
                segments.append(.literal(literal))
                literal = ""
            }
            segments.append(.placeholder(try parsePlaceholder(inner)))
            rest = afterOpen[afterOpen.index(after: close)...]
        }
        literal += rest
        if !literal.isEmpty { segments.append(.literal(literal)) }
        return segments
    }

    static func placeholders(in template: String) throws -> [Placeholder] {
        try parse(template).compactMap {
            if case .placeholder(let p) = $0 { return p }
            return nil
        }
    }

    static func render(_ template: String, resolve: (Placeholder) throws -> String) throws -> String {
        try parse(template).map { segment in
            switch segment {
            case .literal(let s): return s
            case .placeholder(let p): return try resolve(p)
            }
        }.joined()
    }

    private static func parsePlaceholder(_ inner: String) throws -> Placeholder {
        let trimmed = inner.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw ParseError(message: "Empty placeholder \"${}\"") }
        if trimmed == "body" { return .body }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        for part in parts {
            guard !part.isEmpty, part.unicodeScalars.allSatisfy({ identifierChars.contains($0) }) else {
                throw ParseError(message: "Invalid placeholder \"${\(inner)}\": use letters, digits, _ or - separated by dots")
            }
        }
        if parts.first == "secret" {
            guard parts.count == 2 else {
                throw ParseError(message: "Invalid secret placeholder \"${\(inner)}\": use ${secret.name}")
            }
            return .secret(parts[1])
        }
        return .path(parts)
    }
}
