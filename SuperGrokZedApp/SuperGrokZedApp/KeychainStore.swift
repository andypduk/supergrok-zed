import Foundation
import Security

enum KeychainStore {
    static let service = "com.andypduk.supergrok-zed"
    static let apiKeyAccount = "xai-api-key"
    static let oauthAccount = "xai-oauth-tokens"

    // MARK: - API key

    static func saveAPIKey(_ key: String) throws {
        try saveData(Data(key.utf8), account: apiKeyAccount)
    }

    static func loadAPIKey() throws -> String? {
        guard let data = try loadData(account: apiKeyAccount) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deleteAPIKey() throws {
        try delete(account: apiKeyAccount)
    }

    // MARK: - OAuth tokens

    static func saveOAuthTokens(_ tokens: OAuthTokens) throws {
        let data = try JSONEncoder().encode(tokens)
        try saveData(data, account: oauthAccount)
    }

    static func loadOAuthTokens() throws -> OAuthTokens? {
        guard let data = try loadData(account: oauthAccount) else { return nil }
        return try JSONDecoder().decode(OAuthTokens.self, from: data)
    }

    static func deleteOAuthTokens() throws {
        try delete(account: oauthAccount)
    }

    // MARK: - Generic

    private static func saveData(_ data: Data, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unhandled(status)
        }
    }

    private static func loadData(account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw KeychainError.unhandled(status)
        }
        return data
    }

    private static func delete(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unhandled(status)
        }
    }

    enum KeychainError: Error {
        case unhandled(OSStatus)
    }
}
