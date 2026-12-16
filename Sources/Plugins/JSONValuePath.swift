import Foundation

/// Walks a `JSONSerialization` value by a dot path (`data.items.0.text`) and renders the leaf.
enum JSONValuePath {
    struct PathError: Error, LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    static func string(at path: [String], in root: Any) throws -> String {
        var current: Any = root
        var walked: [String] = []
        for component in path {
            walked.append(component)
            if let dict = current as? [String: Any] {
                guard let next = dict[component] else {
                    throw PathError(message: "No value at \"\(walked.joined(separator: "."))\"")
                }
                current = next
            } else if let array = current as? [Any] {
                guard let index = Int(component) else {
                    throw PathError(message: "\"\(walked.joined(separator: "."))\" expects an array index")
                }
                guard array.indices.contains(index) else {
                    throw PathError(message: "Index \(index) out of range at \"\(walked.joined(separator: "."))\" (\(array.count) items)")
                }
                current = array[index]
            } else {
                throw PathError(message: "Can't look up \"\(component)\": \"\(walked.dropLast().joined(separator: "."))\" is not an object or array")
            }
        }
        return try render(current, path: path)
    }

    private static func render(_ value: Any, path: [String]) throws -> String {
        switch value {
        case let s as String:
            return s
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return n.stringValue
        case is NSNull:
            return ""
        default:
            throw PathError(message: "\"\(path.joined(separator: "."))\" is an object or array, not a text value")
        }
    }
}
