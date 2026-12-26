import Foundation
import os
import Security

/// Errors thrown by `KeychainService` during macOS Login Keychain operations.
public enum KeychainError: Error, LocalizedError, Equatable, Sendable {
    case encodingFailed
    case decodingFailed
    case unhandledError(status: OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Failed to encode secret value as UTF-8."
        case .decodingFailed:
            return "Failed to decode Keychain item data as UTF-8."
        case .unhandledError(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))."
        }
    }
}

/// Standard macOS Login Keychain secret store.
///
/// Intentionally does NOT set `kSecUseDataProtectionKeychain = true` so that
/// unsandboxed local/Developer ID builds avoid `-34018` (`errSecMissingEntitlement`).
public final class KeychainService: SecretStoreProtocol, @unchecked Sendable {
    public let service: String

    public init(service: String = "com.zpqnzpqn.DashCut") {
        self.service = service
    }

    public func save(key: String, value: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }

        var addQuery = baseQuery(for: key)
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecSuccess {
            return
        }

        if addStatus == errSecDuplicateItem {
            let attributesToUpdate: [String: Any] = [
                kSecValueData as String: data
            ]
            let updateStatus = SecItemUpdate(
                baseQuery(for: key) as CFDictionary,
                attributesToUpdate as CFDictionary
            )
            guard updateStatus == errSecSuccess else {
                throw KeychainError.unhandledError(status: updateStatus)
            }
            return
        }

        throw KeychainError.unhandledError(status: addStatus)
    }

    public func load(key: String) throws -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }

        guard status == errSecSuccess else {
            throw KeychainError.unhandledError(status: status)
        }

        guard let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw KeychainError.decodingFailed
        }

        return value
    }

    public func delete(key: String) throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unhandledError(status: status)
        }
    }

    private func baseQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
    }
}

/// Thread-safe in-memory `SecretStoreProtocol` implementation for unit tests and previews.
public final class InMemorySecretStore: SecretStoreProtocol, Sendable {
    private let storage: OSAllocatedUnfairLock<[String: String]>

    public init(initialValues: [String: String] = [:]) {
        self.storage = OSAllocatedUnfairLock(initialState: initialValues)
    }

    public func save(key: String, value: String) throws {
        storage.withLock { state in
            state[key] = value
        }
    }

    public func load(key: String) throws -> String? {
        storage.withLock { state in
            state[key]
        }
    }

    public func delete(key: String) throws {
        storage.withLock { state in
            _ = state.removeValue(forKey: key)
        }
    }
}
