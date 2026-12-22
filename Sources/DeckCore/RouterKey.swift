import Foundation
import Security

public protocol RouterKeyStore: Sendable {
    func contains() throws -> Bool
    func read() throws -> String
    func save(_ token: String) throws
    func delete() throws
}

public enum RouterKeyError: LocalizedError {
    case missing, invalid, unavailable, openAIMissing, openAIInvalid

    public var errorDescription: String? {
        switch self {
        case .missing: return "설정에서 OpenRouter API 키를 저장해 주세요."
        case .invalid: return "OpenRouter API 키 형식을 확인해 주세요."
        case .openAIMissing: return "설정에서 OpenAI API 키를 저장해 주세요."
        case .openAIInvalid: return "OpenAI API 키 형식을 확인해 주세요."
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
        value.range(of: #"(?i)(?<![a-z0-9_-])sk-[a-z0-9_-]{16,}"#, options: .regularExpression) != nil
    }
}

public enum OpenAIKey {
    public static func validated(_ value: String) throws -> String {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (20...512).contains(key.utf8.count), !key.hasPrefix("sk-or-"),
              key.range(of: #"\Ask-[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil
        else { throw RouterKeyError.openAIInvalid }
        return key
    }

    public static func acceptsModel(_ value: String) -> Bool {
        value.utf8.count <= 120 && !RouterKey.resemblesKey(value)
            && value.range(of: #"\A[a-z0-9][a-z0-9._-]+\z"#, options: .regularExpression) != nil
    }
}

public struct KeychainRouterKeyStore: RouterKeyStore {
    private let openAI: Bool
    public init() { openAI = false }
    public init(openAI: Bool) { self.openAI = openAI }

    private func validate(_ token: String) throws -> String {
        try openAI ? OpenAIKey.validated(token) : RouterKey.validated(token)
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: openAI ? "dev.wjdals0314.ClaudeDeck.openai" : "dev.wjdals0314.ClaudeDeck.openrouter",
            kSecAttrAccount as String: openAI ? "openai-api-key" : "openrouter-api-key",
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
        guard status != errSecItemNotFound else { throw openAI ? RouterKeyError.openAIMissing : RouterKeyError.missing }
        guard status == errSecSuccess, let bytes = result as? Data,
              let value = String(data: bytes, encoding: .utf8) else { throw RouterKeyError.unavailable }
        return try validate(value)
    }

    public func save(_ token: String) throws {
        let bytes = Data(try validate(token).utf8)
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
