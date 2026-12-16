import Foundation
import Security

enum KeychainService {
    private static let service = "house.gourley.StandupBuddy"
    private static let accountKey = "GitHubPAT"

    // MARK: - GitHub PAT

    static func savePAT(_ token: String) throws {
        try save(token, account: accountKey)
    }

    static func loadPAT() throws -> String? {
        try load(account: accountKey)
    }

    static func deletePAT() {
        delete(account: accountKey)
    }

    // MARK: - Generic accounts

    static func save(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        delete(account: account)
        let attributes: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecValueData: data
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.saveFailed(status)
        }
    }

    static func load(account: String) throws -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainError.loadFailed(status)
        }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    enum KeychainError: Error, LocalizedError {
        case saveFailed(OSStatus)
        case loadFailed(OSStatus)

        var errorDescription: String? {
            switch self {
            case .saveFailed(let s): return "Keychain save failed (OSStatus \(s))"
            case .loadFailed(let s): return "Keychain load failed (OSStatus \(s))"
            }
        }
    }
}
