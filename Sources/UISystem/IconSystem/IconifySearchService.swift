import BobClipCore
import Foundation

/// License metadata returned in Iconify collection payloads.
public struct IconifyLicense: Codable, Sendable, Equatable, Hashable {
    public var title: String?
    public var spdx: String?
    public var url: String?

    public init(title: String? = nil, spdx: String? = nil, url: String? = nil) {
        self.title = title
        self.spdx = spdx
        self.url = url
    }
}

/// Collection metadata returned by Iconify `/search`.
public struct IconifyCollectionInfo: Codable, Sendable, Equatable, Hashable {
    public var name: String?
    public var total: Int?
    public var category: String?
    public var palette: Bool?
    public var license: IconifyLicense?

    public init(
        name: String? = nil,
        total: Int? = nil,
        category: String? = nil,
        palette: Bool? = nil,
        license: IconifyLicense? = nil
    ) {
        self.name = name
        self.total = total
        self.category = category
        self.palette = palette
        self.license = license
    }
}

/// Filtered icon result returned by `IconifySearchService`.
public struct IconifySearchResult: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var prefix: String
    public var name: String
    public var collectionName: String?
    public var licenseSPDX: String?
    public var hasPalette: Bool

    public var id: String { "\(prefix):\(name)" }
    public var specifierString: String { "iconify:\(prefix):\(name)" }

    public init(
        prefix: String,
        name: String,
        collectionName: String? = nil,
        licenseSPDX: String? = nil,
        hasPalette: Bool = false
    ) {
        self.prefix = prefix
        self.name = name
        self.collectionName = collectionName
        self.licenseSPDX = licenseSPDX
        self.hasPalette = hasPalette
    }
}

/// Searches `https://api.iconify.design/search`, filtering out non-commercial SPDX licenses and noisy icon sets.
public final class IconifySearchService: Sendable {
    public static let defaultExcludedSetPatterns: [String] = [
        "streamline-*color",
        "gcp",
        "icon-park",
        "marketeq",
        "meteocons"
    ]

    private let transport: IconFetchTransport
    private let excludedSetPatterns: [String]

    public init(
        excludedSetPatterns: [String] = IconifySearchService.defaultExcludedSetPatterns,
        transport: IconFetchTransport? = nil
    ) {
        self.excludedSetPatterns = excludedSetPatterns
        self.transport = transport ?? Self.defaultTransport
    }

    /// Queries Iconify `/search` and filters results by SPDX license commercial compatibility and excluded sets.
    public func search(query: String, limit: Int = 64) async throws -> [IconifySearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var components = URLComponents(string: "https://api.iconify.design/search")!
        components.queryItems = [
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "limit", value: String(max(1, min(999, limit))))
        ]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await transport(request)
        guard (200..<300).contains(response.statusCode) else {
            throw IconRenderError.networkFailed("Iconify search returned HTTP \(response.statusCode)")
        }

        let decoded = try JSONDecoder().decode(IconifySearchAPIResponse.self, from: data)
        return filterAPIResponse(decoded)
    }

    /// Applies commercial SPDX license and excluded set filtering to a decoded Iconify payload.
    public func filterAPIResponse(_ response: IconifySearchAPIResponse) -> [IconifySearchResult] {
        var results: [IconifySearchResult] = []
        let collections = response.collections ?? [:]

        for rawIcon in response.icons {
            let parts = rawIcon.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let prefix = parts[0]
            let name = parts[1]

            if isExcludedSet(prefix) {
                continue
            }

            let collection = collections[prefix]
            let spdx = collection?.license?.spdx
            if Self.isNonCommercialLicense(spdx: spdx, title: collection?.license?.title) {
                continue
            }

            results.append(
                IconifySearchResult(
                    prefix: prefix,
                    name: name,
                    collectionName: collection?.name,
                    licenseSPDX: spdx,
                    hasPalette: collection?.palette ?? false
                )
            )
        }

        return results
    }

    public func isExcludedSet(_ prefix: String) -> Bool {
        let normalized = prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for pattern in excludedSetPatterns {
            if WildcardMatcher.matchesGlob(normalized, pattern: pattern, caseSensitive: false) {
                return true
            }
        }
        return false
    }

    public static func isNonCommercialLicense(spdx: String?, title: String? = nil) -> Bool {
        if let spdx {
            let upper = spdx.uppercased()
            let tokens = upper.components(separatedBy: CharacterSet.alphanumerics.inverted)
            if tokens.contains("NC") || upper.contains("-NC") || upper.contains("NC-") || upper.contains("NONCOMMERCIAL") {
                return true
            }
        }
        if let title {
            let lower = title.lowercased()
            if lower.contains("noncommercial") || lower.contains("non-commercial") {
                return true
            }
        }
        return false
    }

    private static let defaultTransport: IconFetchTransport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw IconRenderError.networkFailed("Non-HTTP response")
        }
        return (data, httpResponse)
    }
}

/// Raw JSON schema returned by `https://api.iconify.design/search`.
public struct IconifySearchAPIResponse: Codable, Sendable, Equatable {
    public var icons: [String]
    public var total: Int?
    public var limit: Int?
    public var start: Int?
    public var collections: [String: IconifyCollectionInfo]?

    public init(
        icons: [String] = [],
        total: Int? = nil,
        limit: Int? = nil,
        start: Int? = nil,
        collections: [String: IconifyCollectionInfo]? = nil
    ) {
        self.icons = icons
        self.total = total
        self.limit = limit
        self.start = start
        self.collections = collections
    }
}
