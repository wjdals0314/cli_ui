import Foundation
import Security

public protocol RouterKeyStore: Sendable {
    func contains() throws -> Bool
    func read() throws -> String
    func save(_ token: String) throws
    func delete() throws
}

public enum RouterKeyError: LocalizedError {
    case missing, invalid, unavailable

    public var errorDescription: String? {
        switch self {
        case .missing: return "설정에서 OpenRouter API 키를 저장해 주세요."
        case .invalid: return "OpenRouter API 키 형식을 확인해 주세요."
        case .unavailable: return "키체인에 접근할 수 없어요. 잠금 상태와 접근 권한을 확인해 주세요."
        }
    }
}

public enum RouterKey {
    public static func validated(_ value: String) throws -> String {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (20...512).contains(key.utf8.count),
              key.range(of: #"\Ask-or-[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil
        else { throw RouterKeyError.invalid }
        return key
    }

    public static func resemblesKey(_ value: String) -> Bool {
        value.range(of: #"(?i)sk-or-[a-z0-9_-]{14,}"#, options: .regularExpression) != nil
    }
}

public struct KeychainRouterKeyStore: RouterKeyStore {
    public init() {}

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.wjdals0314.ClaudeDeck.openrouter",
            kSecAttrAccount as String: "openrouter-api-key",
            kSecAttrSynchronizable as String: false
        ]
    }

    // Checking the settings screen must not retrieve the secret.
    public func contains() throws -> Bool {
        switch SecItemCopyMatching(query as CFDictionary, nil) {
        case errSecSuccess: return true
        case errSecItemNotFound: return false
        default: throw RouterKeyError.unavailable
        }
    }

    public func read() throws -> String {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        guard status != errSecItemNotFound else { throw RouterKeyError.missing }
        guard status == errSecSuccess, let bytes = result as? Data,
              let value = String(data: bytes, encoding: .utf8) else { throw RouterKeyError.unavailable }
        return try RouterKey.validated(value)
    }

    public func save(_ token: String) throws {
        let bytes = Data(try RouterKey.validated(token).utf8)
        var item = query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = bytes
        switch SecItemAdd(item as CFDictionary, nil) {
        case errSecSuccess: return
        case errSecDuplicateItem:
            // Replace in place so a failed update leaves the previous key intact.
            let update = [kSecValueData as String: bytes]
            guard SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecSuccess
            else { throw RouterKeyError.unavailable }
        default: throw RouterKeyError.unavailable
        }
    }

    public func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw RouterKeyError.unavailable }
    }
}
