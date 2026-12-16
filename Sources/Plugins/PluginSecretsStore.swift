import Foundation

/// Keychain storage for plugin secrets, one item per plugin secret (`plugin.<id>.<name>`).
/// Values never touch the plugin JSON or the database.
enum PluginSecretsStore {
    static func account(pluginID: String, name: String) -> String {
        "plugin.\(pluginID).\(name)"
    }

    static func load(pluginID: String, name: String) -> String? {
        guard let value = try? KeychainService.load(account: account(pluginID: pluginID, name: name)),
              !value.isEmpty else { return nil }
        return value
    }

    static func save(pluginID: String, name: String, value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            delete(pluginID: pluginID, name: name)
        } else {
            try KeychainService.save(trimmed, account: account(pluginID: pluginID, name: name))
        }
    }

    static func delete(pluginID: String, name: String) {
        KeychainService.delete(account: account(pluginID: pluginID, name: name))
    }

    /// Every stored secret value for a plugin, keyed by secret name.
    static func values(for def: PluginDefinition) -> [String: String] {
        var result: [String: String] = [:]
        for spec in def.secretSpecs {
            if let value = load(pluginID: def.id, name: spec.name) { result[spec.name] = value }
        }
        return result
    }
}
