import Foundation

/// Semantic version (`major.minor.patch[-prerelease]`) with numeric and prerelease precedence rules.
public struct SemanticVersion: Comparable, Codable, Sendable, Equatable, Hashable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]

    public init(major: Int, minor: Int, patch: Int = 0, prerelease: [String] = []) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
        self.prerelease = prerelease
    }

    /// Parses a version string such as `"1.2.0"`, `"v1.2"`, or `"V2.0.0-rc.1"`.
    public init?(_ raw: String) {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty else { return nil }

        if working.hasPrefix("v") || working.hasPrefix("V") {
            working.removeFirst()
        }
        guard !working.isEmpty else { return nil }

        // Strip optional build metadata (`+...`) per SemVer 2.0.0; build metadata must be non-empty if `+` is present.
        if let plusIndex = working.firstIndex(of: "+") {
            let buildMeta = working[working.index(after: plusIndex)...]
            guard !buildMeta.isEmpty else { return nil }
            working = String(working[..<plusIndex])
        }

        let coreString: String
        let prereleaseIdentifiers: [String]

        if let dashIndex = working.firstIndex(of: "-") {
            coreString = String(working[..<dashIndex])
            let rawPrerelease = String(working[working.index(after: dashIndex)...])
            guard !rawPrerelease.isEmpty else { return nil }
            let parts = rawPrerelease.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !parts.isEmpty else { return nil }
            for identifier in parts {
                guard !identifier.isEmpty,
                      identifier.unicodeScalars.allSatisfy({ Self.isValidPrereleaseScalar($0) }) else {
                    return nil
                }
            }
            prereleaseIdentifiers = parts
        } else {
            coreString = working
            prereleaseIdentifiers = []
        }

        let coreParts = coreString.split(separator: ".", omittingEmptySubsequences: false)
        guard coreParts.count == 2 || coreParts.count == 3 else { return nil }

        var numericComponents: [Int] = []
        numericComponents.reserveCapacity(3)
        for part in coreParts {
            guard !part.isEmpty,
                  part.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let value = Int(part),
                  value >= 0 else {
                return nil
            }
            numericComponents.append(value)
        }

        self.major = numericComponents[0]
        self.minor = numericComponents[1]
        self.patch = coreParts.count == 3 ? numericComponents[2] : 0
        self.prerelease = prereleaseIdentifiers
    }

    public var description: String {
        let core = "\(major).\(minor).\(patch)"
        if prerelease.isEmpty {
            return core
        }
        return "\(core)-\(prerelease.joined(separator: "."))"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        // Empty prerelease (stable release) has higher precedence than any prerelease.
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return false }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }

        let count = min(lhs.prerelease.count, rhs.prerelease.count)
        for index in 0..<count {
            let left = lhs.prerelease[index]
            let right = rhs.prerelease[index]
            if left == right { continue }

            let leftInt = Self.parseUnsignedInt(left)
            let rightInt = Self.parseUnsignedInt(right)

            switch (leftInt, rightInt) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                // Numeric identifiers always have lower precedence than non-numeric identifiers.
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return left < right
            }
        }

        return lhs.prerelease.count < rhs.prerelease.count
    }

    private static func isValidPrereleaseScalar(_ scalar: UnicodeScalar) -> Bool {
        (scalar >= "0" && scalar <= "9")
            || (scalar >= "A" && scalar <= "Z")
            || (scalar >= "a" && scalar <= "z")
            || scalar == "-"
    }

    private static func parseUnsignedInt(_ identifier: String) -> Int? {
        guard !identifier.isEmpty,
              identifier.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
            return nil
        }
        return Int(identifier)
    }
}

/// Metadata describing a downloadable GitHub release for BobClip.
public struct UpdateReleaseInfo: Codable, Sendable, Equatable, Hashable {
    public var version: String
    public var tagName: String
    public var title: String
    public var releaseNotes: String
    public var htmlURL: URL
    public var dmgDownloadURL: URL
    public var dmgAssetName: String
    public var dmgByteCount: Int64?
    public var checksumsDownloadURL: URL?
    public var publishedAt: Date?

    public init(
        version: String,
        tagName: String,
        title: String,
        releaseNotes: String,
        htmlURL: URL,
        dmgDownloadURL: URL,
        dmgAssetName: String,
        dmgByteCount: Int64? = nil,
        checksumsDownloadURL: URL? = nil,
        publishedAt: Date? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.releaseNotes = releaseNotes
        self.htmlURL = htmlURL
        self.dmgDownloadURL = dmgDownloadURL
        self.dmgAssetName = dmgAssetName
        self.dmgByteCount = dmgByteCount
        self.checksumsDownloadURL = checksumsDownloadURL
        self.publishedAt = publishedAt
    }
}

/// Progress snapshot reported while downloading, verifying, or installing an update.
public struct UpdateProgressInfo: Codable, Sendable, Equatable, Hashable {
    public enum Phase: String, Codable, Sendable, Equatable, Hashable {
        case downloading
        case verifying
        case installing
    }

    public var phase: Phase
    public var downloadedBytes: Int64
    public var totalBytes: Int64?

    public init(
        phase: Phase,
        downloadedBytes: Int64 = 0,
        totalBytes: Int64? = nil
    ) {
        self.phase = phase
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
    }

    public var fractionCompleted: Double? {
        guard let totalBytes, totalBytes > 0 else { return nil }
        let ratio = Double(downloadedBytes) / Double(totalBytes)
        return min(1.0, max(0.0, ratio))
    }
}

/// Current host-side software update state synchronized over IPC to the Settings UI.
public enum UpdateStatusSnapshot: Codable, Sendable, Equatable, Hashable {
    case idle
    case checking(userInitiated: Bool)
    case upToDate(checkedVersion: String)
    case available(release: UpdateReleaseInfo, isDownloaded: Bool)
    case inProgress(release: UpdateReleaseInfo, progress: UpdateProgressInfo)
    case failed(message: String, release: UpdateReleaseInfo?)
}

/// Result emitted when a check for updates finishes.
public enum CheckForUpdatesOutcome: Codable, Sendable, Equatable {
    case updateAvailable(UpdateReleaseInfo)
    case upToDate(currentVersion: String)
    case failed(message: String)
}

/// Actions initiated by the user from the Software Update window.
public enum UpdateUserAction: Codable, Sendable, Equatable {
    case installAndRelaunch
    case skipVersion(String)
    case cancelDownload
    case dismissError
}
