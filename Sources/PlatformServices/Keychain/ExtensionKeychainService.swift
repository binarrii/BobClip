import BobClipCore
import Foundation

/// High-level Keychain integration service built over `KeychainStoring` for
/// storing per-extension secrets and OAuth tokens in `.local` or `.sync` scopes.
public final class ExtensionKeychainService: Sendable {
    public static let defaultServicePrefix = "com.bobclip.ext"

    private let store: any KeychainStoring
    private let servicePrefix: String

    public init(
        store: any KeychainStoring = SystemKeychainStore(),
        servicePrefix: String = ExtensionKeychainService.defaultServicePrefix
    ) {
        self.store = store
        self.servicePrefix = servicePrefix
    }

    public func serviceName(for extensionIdentifier: String) -> String {
        let trimmed = extensionIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if servicePrefix.isEmpty {
            return trimmed
        }
        return "\(servicePrefix).\(trimmed)"
    }

    public func readSecret(
        extensionIdentifier: String,
        key: String,
        scope: AuthKeychainScope = .local
    ) throws -> String? {
        try store.getString(
            service: serviceName(for: extensionIdentifier),
            account: key,
            scope: scope
        )
    }

    public func writeSecret(
        _ value: String?,
        extensionIdentifier: String,
        key: String,
        scope: AuthKeychainScope = .local
    ) throws {
        try store.setString(
            value,
            service: serviceName(for: extensionIdentifier),
            account: key,
            scope: scope
        )
    }

    public func deleteAllSecrets(
        extensionIdentifier: String,
        scope: AuthKeychainScope = .local
    ) throws {
        try store.deleteAll(
            service: serviceName(for: extensionIdentifier),
            scope: scope
        )
    }

    public func readCodable<T: Decodable>(
        _ type: T.Type,
        extensionIdentifier: String,
        key: String,
        scope: AuthKeychainScope = .local
    ) throws -> T? {
        guard let raw = try readSecret(extensionIdentifier: extensionIdentifier, key: key, scope: scope),
              let data = raw.data(using: .utf8) else {
            return nil
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    public func writeCodable<T: Encodable>(
        _ value: T?,
        extensionIdentifier: String,
        key: String,
        scope: AuthKeychainScope = .local
    ) throws {
        guard let value else {
            try writeSecret(nil, extensionIdentifier: extensionIdentifier, key: key, scope: scope)
            return
        }
        let data = try JSONEncoder().encode(value)
        guard let json = String(data: data, encoding: .utf8) else {
            throw KeychainError.encodingFailed
        }
        try writeSecret(json, extensionIdentifier: extensionIdentifier, key: key, scope: scope)
    }
}
