import Foundation

/// Wildcard, domain, and subdomain matching utilities for website and app rules.
public enum WildcardMatcher: Sendable {
    /// Matches an arbitrary string against a glob pattern supporting `*` (0+ chars) and `?` (1 char).
    public static func matchesGlob(
        _ input: String,
        pattern: String,
        caseSensitive: Bool = false
    ) -> Bool {
        let source = Array(caseSensitive ? input : input.lowercased())
        let pat = Array(caseSensitive ? pattern : pattern.lowercased())

        var sIdx = 0
        var pIdx = 0
        var starIdx: Int?
        var matchIdx = 0

        while sIdx < source.count {
            if pIdx < pat.count && (pat[pIdx] == "?" || pat[pIdx] == source[sIdx]) {
                sIdx += 1
                pIdx += 1
            } else if pIdx < pat.count && pat[pIdx] == "*" {
                starIdx = pIdx
                matchIdx = sIdx
                pIdx += 1
            } else if let lastStar = starIdx {
                pIdx = lastStar + 1
                matchIdx += 1
                sIdx = matchIdx
            } else {
                return false
            }
        }

        while pIdx < pat.count && pat[pIdx] == "*" {
            pIdx += 1
        }
        return pIdx == pat.count
    }

    /// Matches a hostname against a domain or subdomain wildcard pattern.
    /// - Parameters:
    ///   - host: Hostname (e.g. `"docs.google.com"`). Leading/trailing whitespace and trailing dots are ignored.
    ///   - pattern: Domain pattern (e.g. `"example.com"`, `"*.example.com"`, `"*.internal.*"`).
    ///   - includeSubdomainsForBareDomain: When `true`, bare pattern `"example.com"` also matches `"sub.example.com"`.
    ///   - includeApexForLeadingWildcard: When `true`, `"*.example.com"` also matches `"example.com"`.
    public static func matchesDomain(
        _ host: String,
        pattern: String,
        includeSubdomainsForBareDomain: Bool = false,
        includeApexForLeadingWildcard: Bool = false
    ) -> Bool {
        let normalizedHost = normalizeHost(host)
        let normalizedPattern = normalizeHost(pattern)

        guard !normalizedHost.isEmpty, !normalizedPattern.isEmpty else {
            return false
        }
        if normalizedPattern == "*" {
            return true
        }

        if normalizedPattern.hasPrefix("*.") {
            let suffixDomain = String(normalizedPattern.dropFirst(2))
            guard !suffixDomain.isEmpty else { return false }

            if suffixDomain.contains("*") || suffixDomain.contains("?") {
                // Pattern like `*.internal.*` — match against glob or suffix labels
                if includeApexForLeadingWildcard && matchesGlob(normalizedHost, pattern: suffixDomain) {
                    return true
                }
                return matchesGlob(normalizedHost, pattern: normalizedPattern)
            }

            if normalizedHost.hasSuffix(".\(suffixDomain)") {
                return true
            }
            if includeApexForLeadingWildcard && normalizedHost == suffixDomain {
                return true
            }
            return false
        }

        if normalizedPattern.contains("*") || normalizedPattern.contains("?") {
            return matchesGlob(normalizedHost, pattern: normalizedPattern)
        }

        if normalizedHost == normalizedPattern {
            return true
        }
        if includeSubdomainsForBareDomain && normalizedHost.hasSuffix(".\(normalizedPattern)") {
            return true
        }
        return false
    }

    /// Matches a full URL against a website rule pattern (host-only or host/path glob).
    public static func matchesWebsiteRule(_ url: URL, pattern: String) -> Bool {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed == "*" { return true }

        // Strip scheme prefix if the pattern specifies one
        let withoutScheme: String
        if let schemeRange = trimmed.range(of: "://") {
            let expectedScheme = String(trimmed[..<schemeRange.lowerBound]).lowercased()
            if let actualScheme = url.scheme?.lowercased(), !expectedScheme.isEmpty, actualScheme != expectedScheme {
                return false
            }
            withoutScheme = String(trimmed[schemeRange.upperBound...])
        } else {
            withoutScheme = trimmed
        }

        guard let host = url.host else { return false }

        if let slashIndex = withoutScheme.firstIndex(of: "/") {
            let hostPattern = String(withoutScheme[..<slashIndex])
            let pathPattern = String(withoutScheme[slashIndex...])
            guard matchesDomain(
                host,
                pattern: hostPattern,
                includeSubdomainsForBareDomain: true,
                includeApexForLeadingWildcard: true
            ) else {
                return false
            }
            let actualPath = url.path.isEmpty ? "/" : url.path
            return matchesGlob(actualPath, pattern: pathPattern)
        }

        return matchesDomain(
            host,
            pattern: withoutScheme,
            includeSubdomainsForBareDomain: true,
            includeApexForLeadingWildcard: true
        )
    }

    private static func normalizeHost(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let schemeRange = value.range(of: "://") {
            value = String(value[schemeRange.upperBound...])
        }
        if let slashIndex = value.firstIndex(of: "/") {
            value = String(value[..<slashIndex])
        }
        if let colonIndex = value.firstIndex(of: ":") {
            value = String(value[..<colonIndex])
        }
        while value.hasSuffix(".") {
            value.removeLast()
        }
        return value
    }
}
