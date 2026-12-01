import BobClipCore
import Foundation

/// Errors thrown while querying GitHub Releases for BobClip updates.
public enum GitHubReleaseError: Error, LocalizedError, Sendable, Equatable {
    case invalidHTTPResponse
    case httpStatusError(Int)
    case invalidReleasePayload(String)
    case missingDMGAsset
    case untrustedURL(String)

    public var errorDescription: String? {
        switch self {
        case .invalidHTTPResponse:
            return "GitHub returned an invalid HTTP response."
        case .httpStatusError(let statusCode):
            return "GitHub API request failed with HTTP status \(statusCode)."
        case .invalidReleasePayload(let detail):
            return "Unable to parse GitHub release payload: \(detail)"
        case .missingDMGAsset:
            return "No macOS DMG asset was found in the latest GitHub release."
        case .untrustedURL(let urlString):
            return "Rejected untrusted update URL: \(urlString)"
        }
    }
}

/// Protocol abstracting GitHub release queries and checksum fetching for dependency injection.
public protocol UpdateReleaseChecking: Sendable {
    func fetchLatestRelease() async throws -> UpdateReleaseInfo?
    func fetchChecksumsText(from url: URL) async throws -> String
}

/// Client for querying GitHub's latest release API and parsing `SHA256SUMS.txt` manifests.
public final class GitHubReleaseClient: UpdateReleaseChecking, Sendable {
    public typealias HTTPDataFetcher = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public let latestReleaseAPIURL: URL
    public let userAgent: String
    public let timeoutInterval: TimeInterval
    public let enforceTrustedHosts: Bool
    private let httpFetcher: HTTPDataFetcher

    public init(
        latestReleaseAPIURL: URL = AppInfo.githubLatestReleaseAPIURL,
        userAgent: String = AppInfo.userAgentString,
        timeoutInterval: TimeInterval = 20.0,
        enforceTrustedHosts: Bool = true,
        httpFetcher: HTTPDataFetcher? = nil
    ) {
        self.latestReleaseAPIURL = latestReleaseAPIURL
        self.userAgent = userAgent
        self.timeoutInterval = timeoutInterval
        self.enforceTrustedHosts = enforceTrustedHosts
        self.httpFetcher = httpFetcher ?? Self.defaultHTTPFetcher
    }

    public static let defaultHTTPFetcher: HTTPDataFetcher = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw GitHubReleaseError.invalidHTTPResponse
        }
        return (data, httpResponse)
    }

    /// Fetches the latest non-draft, non-prerelease GitHub release for BobClip.
    /// Returns `nil` if the latest release is marked as `draft` or `prerelease`.
    public func fetchLatestRelease() async throws -> UpdateReleaseInfo? {
        var request = URLRequest(url: latestReleaseAPIURL)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutInterval
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await httpFetcher(request)
        guard (200...299).contains(response.statusCode) else {
            throw GitHubReleaseError.httpStatusError(response.statusCode)
        }

        let dto: GitHubReleaseDTO
        do {
            dto = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
        } catch {
            throw GitHubReleaseError.invalidReleasePayload(error.localizedDescription)
        }

        if dto.draft || dto.prerelease {
            return nil
        }

        guard let parsedVersion = SemanticVersion(dto.tagName) else {
            throw GitHubReleaseError.invalidReleasePayload("Invalid semantic version tag '\(dto.tagName)'.")
        }
        let normalizedVersion = parsedVersion.description

        guard let htmlURL = URL(string: dto.htmlURL) else {
            throw GitHubReleaseError.invalidReleasePayload("Invalid release html_url '\(dto.htmlURL)'.")
        }
        try validateURLIfNeeded(htmlURL)

        guard let dmgAsset = selectDMGAsset(from: dto.assets, version: normalizedVersion) else {
            throw GitHubReleaseError.missingDMGAsset
        }
        guard let dmgDownloadURL = URL(string: dmgAsset.browserDownloadURL) else {
            throw GitHubReleaseError.invalidReleasePayload("Invalid DMG download URL '\(dmgAsset.browserDownloadURL)'.")
        }
        try validateURLIfNeeded(dmgDownloadURL)

        var checksumsURL: URL?
        if let checksumAsset = dto.assets.first(where: { $0.name.caseInsensitiveCompare("SHA256SUMS.txt") == .orderedSame }) {
            guard let parsedURL = URL(string: checksumAsset.browserDownloadURL) else {
                throw GitHubReleaseError.invalidReleasePayload("Invalid SHA256SUMS.txt download URL.")
            }
            try validateURLIfNeeded(parsedURL)
            checksumsURL = parsedURL
        }

        let trimmedTitle = dto.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle = trimmedTitle.isEmpty ? dto.tagName : trimmedTitle
        let publishedAt = dto.publishedAt.flatMap(Self.parseISO8601Date(_:))

        return UpdateReleaseInfo(
            version: normalizedVersion,
            tagName: dto.tagName,
            title: resolvedTitle,
            releaseNotes: dto.body ?? "",
            htmlURL: htmlURL,
            dmgDownloadURL: dmgDownloadURL,
            dmgAssetName: dmgAsset.name,
            dmgByteCount: dmgAsset.size,
            checksumsDownloadURL: checksumsURL,
            publishedAt: publishedAt
        )
    }

    /// Downloads a `SHA256SUMS.txt` asset and decodes it as UTF-8 text.
    public func fetchChecksumsText(from url: URL) async throws -> String {
        try validateURLIfNeeded(url)

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutInterval
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await httpFetcher(request)
        guard (200...299).contains(response.statusCode) else {
            throw GitHubReleaseError.httpStatusError(response.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw GitHubReleaseError.invalidReleasePayload("SHA256SUMS.txt is not valid UTF-8.")
        }
        return text
    }

    /// Validates that a URL uses HTTPS and points to `github.com` or `*.githubusercontent.com`.
    public static func isTrustedGitHubURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        if host == "github.com" {
            return true
        }
        let suffix = ".githubusercontent.com"
        return host.hasSuffix(suffix) && host.count > suffix.count
    }

    /// Parses a `SHA256SUMS.txt` file and returns the lowercased 64-character hex digest for `assetName`.
    /// Supports standard `<64-hex>  <filename>` and binary `<64-hex> *<filename>` formats.
    public static func parseSHA256Sums(_ text: String, forAssetName assetName: String) -> String? {
        let targetName = (assetName as NSString).lastPathComponent
        guard !targetName.isEmpty else { return nil }

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            guard let firstSpace = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
                continue
            }
            let hashPart = String(line[..<firstSpace])
            guard hashPart.count == 64,
                  hashPart.unicodeScalars.allSatisfy(Self.isHexScalar(_:)) else {
                continue
            }

            var filenamePart = line[firstSpace...].drop(while: { $0 == " " || $0 == "\t" })
            if filenamePart.first == "*" {
                filenamePart = filenamePart.dropFirst()
            }
            var candidate = String(filenamePart).trimmingCharacters(in: .whitespaces)
            if candidate.hasPrefix("./") {
                candidate.removeFirst(2)
            }
            if candidate == targetName || (candidate as NSString).lastPathComponent == targetName {
                return hashPart.lowercased()
            }
        }
        return nil
    }

    // MARK: - Helpers

    private func validateURLIfNeeded(_ url: URL) throws {
        guard enforceTrustedHosts else { return }
        guard Self.isTrustedGitHubURL(url) else {
            throw GitHubReleaseError.untrustedURL(url.absoluteString)
        }
    }

    private func selectDMGAsset(from assets: [GitHubAssetDTO], version: String) -> GitHubAssetDTO? {
        let preferredName = "\(AppInfo.appName)-\(version)-universal.dmg"
        if let exact = assets.first(where: { $0.name == preferredName }) {
            return exact
        }
        if let caseInsensitiveExact = assets.first(where: { $0.name.caseInsensitiveCompare(preferredName) == .orderedSame }) {
            return caseInsensitiveExact
        }
        if let universal = assets.first(where: { $0.name.lowercased().hasSuffix("-universal.dmg") }) {
            return universal
        }
        return assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
    }

    private static func isHexScalar(_ scalar: UnicodeScalar) -> Bool {
        (scalar >= "0" && scalar <= "9")
            || (scalar >= "a" && scalar <= "f")
            || (scalar >= "A" && scalar <= "F")
    }

    private static func parseISO8601Date(_ raw: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: raw) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }
}

// MARK: - GitHub API DTOs

private struct GitHubReleaseDTO: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let draft: Bool
    let prerelease: Bool
    let publishedAt: String?
    let assets: [GitHubAssetDTO]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case publishedAt = "published_at"
        case assets
    }
}

private struct GitHubAssetDTO: Decodable {
    let name: String
    let browserDownloadURL: String
    let size: Int64?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}
