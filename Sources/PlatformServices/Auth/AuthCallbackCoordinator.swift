import BobClipCore
import Foundation
import os

/// Normalized OAuth / extension authentication callback payload received via HTTP `/callback` or URL scheme.
public struct AuthCallbackPayload: Codable, Sendable, Equatable {
    public var extensionIdentifier: String
    public var method: String?
    public var queryItems: [String: String]
    public var rawData: Data?
    public var sourceURL: URL?

    public init(
        extensionIdentifier: String,
        method: String? = nil,
        queryItems: [String: String] = [:],
        rawData: Data? = nil,
        sourceURL: URL? = nil
    ) {
        self.extensionIdentifier = extensionIdentifier
        self.method = method
        self.queryItems = queryItems
        self.rawData = rawData
        self.sourceURL = sourceURL
    }
}

/// Result returned by `AuthCallbackCoordinating` used both for HTTP HTML rendering and URL scheme routing.
public struct AuthCallbackResponse: Codable, Sendable, Equatable {
    public var succeeded: Bool
    public var title: String
    public var message: String
    public var instruction: String
    public var info: String

    public init(
        succeeded: Bool = true,
        title: String = "Authorization Complete",
        message: String = "BobClip received the authorization response.",
        instruction: String = "You can close this browser tab and return to BobClip.",
        info: String = ""
    ) {
        self.succeeded = succeeded
        self.title = title
        self.message = message
        self.instruction = instruction
        self.info = info
    }
}

/// Handles incoming extension authentication callbacks from HTTP `/callback` and URL schemes.
public protocol AuthCallbackCoordinating: Sendable {
    func handleAuthCallback(_ payload: AuthCallbackPayload) async throws -> AuthCallbackResponse
}

/// Default `AuthCallbackCoordinating` implementation supporting registered per-extension handlers
/// and persisting callback token payloads into Keychain when appropriate.
public final class DefaultAuthCallbackCoordinator: AuthCallbackCoordinating, Sendable {
    public typealias ExtensionHandler = @Sendable (AuthCallbackPayload) async throws -> AuthCallbackResponse

    private let handlers = OSAllocatedUnfairLock<[String: ExtensionHandler]>(initialState: [:])
    private let keychain: ExtensionKeychainService?

    public init(keychain: ExtensionKeychainService? = nil) {
        self.keychain = keychain
    }

    public func registerHandler(
        for extensionIdentifier: String,
        handler: @escaping ExtensionHandler
    ) {
        handlers.withLock { $0[extensionIdentifier] = handler }
    }

    public func unregisterHandler(for extensionIdentifier: String) {
        _ = handlers.withLock { $0.removeValue(forKey: extensionIdentifier) }
    }

    public func handleAuthCallback(_ payload: AuthCallbackPayload) async throws -> AuthCallbackResponse {
        if let handler = handlers.withLock({ $0[payload.extensionIdentifier] }) {
            return try await handler(payload)
        }

        if let errorCode = payload.queryItems["error"], !errorCode.isEmpty {
            let desc = payload.queryItems["error_description"]
                ?? "Authorization failed with error: \(errorCode)."
            return AuthCallbackResponse(
                succeeded: false,
                title: "Authorization Failed",
                message: desc,
                instruction: "Please return to BobClip and try signing in again.",
                info: payload.extensionIdentifier
            )
        }

        if let keychain {
            let encoded = try JSONEncoder().encode(payload)
            if let text = String(data: encoded, encoding: .utf8) {
                try? keychain.writeSecret(
                    text,
                    extensionIdentifier: payload.extensionIdentifier,
                    key: "oauth_callback",
                    scope: .local
                )
            }
        }

        return AuthCallbackResponse(
            succeeded: true,
            title: "Authorization Complete",
            message: "Authorization succeeded for \(payload.extensionIdentifier).",
            instruction: "You can close this browser tab and return to BobClip.",
            info: payload.method ?? ""
        )
    }
}
