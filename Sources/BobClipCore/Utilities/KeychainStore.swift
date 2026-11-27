import Foundation
import Security
import os

/// Errors thrown by `KeychainStoring` implementations.
public enum KeychainError: Error, Sendable, Equatable {
    case osStatus(Int32)
    case encodingFailed
    case decodingFailed
}

/// Keychain storage backed by macOS Security.framework, supporting `local` and `sync` (iCloud Keychain) scopes.
public struct SystemKeychainStore: KeychainStoring, Sendable {
    public init() {}

    public func getString(service: String, account: String, scope: AuthKeychainScope) throws -> String? {
        var query = baseQuery(service: service, account: account, scope: scope)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.osStatus(status)
        }
        guard let data = item as? Data, let decoded = String(data: data, encoding: .utf8) else {
            throw KeychainError.decodingFailed
        }
        return decoded
    }

    public func setString(_ value: String?, service: String, account: String, scope: AuthKeychainScope) throws {
        let query = baseQuery(service: service, account: account, scope: scope)

        guard let value else {
            let deleteStatus = SecItemDelete(query as CFDictionary)
            if deleteStatus != errSecSuccess && deleteStatus != errSecItemNotFound {
                throw KeychainError.osStatus(deleteStatus)
            }
            return
        }

        guard let encoded = value.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }

        let updateAttributes: [String: Any] = [
            kSecValueData as String: encoded,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = encoded
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.osStatus(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw KeychainError.osStatus(updateStatus)
        }
    }

    public func deleteAll(service: String, scope: AuthKeychainScope) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: synchronizableFlag(for: scope)
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw KeychainError.osStatus(status)
        }
    }

    private func baseQuery(service: String, account: String, scope: AuthKeychainScope) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: synchronizableFlag(for: scope)
        ]
    }

    private func synchronizableFlag(for scope: AuthKeychainScope) -> CFBoolean {
        switch scope {
        case .local: return kCFBooleanFalse
        case .sync: return kCFBooleanTrue
        }
    }
}

/// Thread-safe in-memory Keychain implementation for deterministic unit and integration testing.
public final class InMemoryKeychainStore: KeychainStoring, Sendable {
    private struct EntryKey: Hashable {
        let scope: AuthKeychainScope
        let service: String
        let account: String
    }

    private let storage = OSAllocatedUnfairLock<[EntryKey: String]>(initialState: [:])

    public init() {}

    public func getString(service: String, account: String, scope: AuthKeychainScope) throws -> String? {
        let key = EntryKey(scope: scope, service: service, account: account)
        return storage.withLock { $0[key] }
    }

    public func setString(_ value: String?, service: String, account: String, scope: AuthKeychainScope) throws {
        let key = EntryKey(scope: scope, service: service, account: account)
        storage.withLock { dict in
            if let value {
                dict[key] = value
            } else {
                dict.removeValue(forKey: key)
            }
        }
    }

    public func deleteAll(service: String, scope: AuthKeychainScope) throws {
        storage.withLock { dict in
            let matchingKeys = dict.keys.filter { $0.service == service && $0.scope == scope }
            for key in matchingKeys {
                dict.removeValue(forKey: key)
            }
        }
    }

    /// Removes all stored secrets across every service and scope.
    public func clearAll() {
        storage.withLock { $0.removeAll() }
    }

    /// Current number of stored entries across all scopes.
    public var count: Int {
        storage.withLock { $0.count }
    }
}
