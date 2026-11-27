import AppKit
import BobClipCore
import Foundation

/// Errors thrown when handling incoming custom URL scheme callbacks and routes.
public enum URLSchemeRouterError: Error, Sendable, Equatable {
    case unsupportedScheme(String?)
    case missingParameter(String)
    case invalidBase64(String)
    case missingCallbackCoordinator
    case missingInstallZipHandler
}

/// Routes incoming custom URL scheme invocations.
@MainActor
public final class URLSchemeRouter: URLSchemeHandling {
    public typealias LaunchHandler = @MainActor @Sendable () -> Void
    public typealias InstallZipHandler = @Sendable (Data, URL) async throws -> String?

    private let authCallbackCoordinator: (any AuthCallbackCoordinating)?
    private let installZipHandler: InstallZipHandler?
    private let launchHandler: LaunchHandler

    public init(
        authCallbackCoordinator: (any AuthCallbackCoordinating)? = nil,
        installZipHandler: InstallZipHandler? = nil,
        launchHandler: LaunchHandler? = nil
    ) {
        self.authCallbackCoordinator = authCallbackCoordinator
        self.installZipHandler = installZipHandler
        self.launchHandler = launchHandler ?? {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    public func canHandle(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else {
            return false
        }
        return AppInfo.urlSchemes.contains(scheme)
    }

    public func handle(_ url: URL) async throws -> URLSchemeRouteResult {
        guard canHandle(url) else {
            throw URLSchemeRouterError.unsupportedScheme(url.scheme)
        }

        let parsed = parseRoute(from: url)
        switch parsed.route {
        case "launch", "":
            launchHandler()
            return URLSchemeRouteResult(
                handled: true,
                action: "launch",
                message: "BobClip launched."
            )

        case "callback":
            return try await handleCallback(url: url, pathSegments: parsed.segments, query: parsed.query)

        case "install-zip":
            return try await handleInstallZip(url: url, query: parsed.query)

        case "register":
            return handleRegister(query: parsed.query)

        default:
            return URLSchemeRouteResult(
                handled: false,
                action: parsed.route,
                message: "Unsupported URL route '\(parsed.route)'."
            )
        }
    }

    // MARK: - Route Handlers

    private func handleCallback(
        url: URL,
        pathSegments: [String],
        query: [String: String]
    ) async throws -> URLSchemeRouteResult {
        guard let authCallbackCoordinator else {
            throw URLSchemeRouterError.missingCallbackCoordinator
        }

        // Supports:
        // 1. Modern path: `bobclip://callback/<ext_id>/<method>?code=...`
        // 2. Modern query: `bobclip://callback?ext=<ext_id>&data=<b64>`
        // 3. Legacy query parameter form
        let extensionIdentifier = query["ext"]
            ?? query["bobclip_ext_id"]
            ?? query["popclip_ext_id"]
            ?? query["ext_id"]
            ?? query["extensionId"]
            ?? (pathSegments.indices.contains(0) ? pathSegments[0] : nil)

        guard let extensionIdentifier, !extensionIdentifier.isEmpty else {
            throw URLSchemeRouterError.missingParameter("ext")
        }

        let method = query["method"] ?? (pathSegments.indices.contains(1) ? pathSegments[1] : nil)

        var decodedRawData: Data?
        if let rawBase64 = query["data"], !rawBase64.isEmpty {
            guard let data = Self.decodeFlexibleBase64(rawBase64) else {
                throw URLSchemeRouterError.invalidBase64("data")
            }
            decodedRawData = data
        }

        let payload = AuthCallbackPayload(
            extensionIdentifier: extensionIdentifier,
            method: method,
            queryItems: query,
            rawData: decodedRawData,
            sourceURL: url
        )

        let response = try await authCallbackCoordinator.handleAuthCallback(payload)
        return URLSchemeRouteResult(
            handled: response.succeeded,
            action: "callback",
            message: response.message
        )
    }

    private func handleInstallZip(
        url: URL,
        query: [String: String]
    ) async throws -> URLSchemeRouteResult {
        guard let encodedZip = query["data"], !encodedZip.isEmpty else {
            throw URLSchemeRouterError.missingParameter("data")
        }
        guard let zipData = Self.decodeFlexibleBase64(encodedZip), !zipData.isEmpty else {
            throw URLSchemeRouterError.invalidBase64("data")
        }
        guard let installZipHandler else {
            throw URLSchemeRouterError.missingInstallZipHandler
        }

        let installedName = try await installZipHandler(zipData, url)
        return URLSchemeRouteResult(
            handled: true,
            action: "install-zip",
            message: installedName.map { "Installed extension '\($0)'." } ?? "Installed extension archive."
        )
    }

    private func handleRegister(query: [String: String]) -> URLSchemeRouteResult {
        let hasLicenseData = !(query["data"] ?? "").isEmpty
        let detail = hasLicenseData
            ? "BobClip does not require license activation; registration payload acknowledged."
            : "BobClip does not require license activation."
        return URLSchemeRouteResult(
            handled: true,
            action: "register",
            message: detail
        )
    }

    // MARK: - URL & Base64 Helpers

    private func parseRoute(from url: URL) -> (route: String, segments: [String], query: [String: String]) {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }

        let rawPathParts = url.pathComponents.filter { $0 != "/" }
        if let host = url.host?.lowercased(), !host.isEmpty {
            return (host, rawPathParts, query)
        }
        if let first = rawPathParts.first?.lowercased() {
            return (first, Array(rawPathParts.dropFirst()), query)
        }
        return ("", [], query)
    }

    /// Decodes standard or URL-safe Base64 strings, normalizing spaces and missing `=` padding.
    public static func decodeFlexibleBase64(_ input: String) -> Data? {
        var normalized = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: " ", with: "+")
        let remainder = normalized.count % 4
        if remainder != 0 {
            normalized += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: normalized, options: [.ignoreUnknownCharacters])
    }
}
