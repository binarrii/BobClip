import Foundation

/// Static application metadata, identifiers, and standard filesystem locations for BobClip.
public enum AppInfo: Sendable {
    public static let appName = "BobClip"
    public static let defaultBundleIdentifier = "com.bobclip.app"
    public static let settingsAppBundleIdentifier = "com.bobclip.app.settings"
    public static let scriptRunnerServiceName = "com.bobclip.app.script-runner"
    public static let eventMonitorExecutableName = "BobClipEventMonitor"
    public static let settingsExecutableName = "BobClipSettings"
    public static let urlSchemes = ["bobclip", "popclip"]
    public static let websiteURLString = "https://bobclip.skyviiew.com/"
    public static let websiteURL = URL(string: websiteURLString)!
    public static let githubURLString = "https://github.com/binarrii/BobClip"
    public static let githubURL = URL(string: githubURLString)!
    public static let githubReleasesURLString = "https://github.com/binarrii/BobClip/releases"
    public static let githubReleasesURL = URL(string: githubReleasesURLString)!
    public static let githubLatestReleaseAPIURL = URL(string: "https://api.github.com/repos/binarrii/BobClip/releases/latest")!

    public static var sharedUserDefaults: UserDefaults {
        if Bundle.main.bundleIdentifier == defaultBundleIdentifier {
            return .standard
        }
        return UserDefaults(suiteName: defaultBundleIdentifier) ?? .standard
    }

    public static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? defaultBundleIdentifier
    }

    public static var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.2.4"
    }

    public static var buildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "11"
    }

    public static var gitCommitShortSHA: String {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "BobClipGitCommit") as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.hasPrefix("$(") {
                return trimmed
            }
        }
        return "dev"
    }

    public static var buildTimestamp: String {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "BobClipBuildTimestamp") as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.hasPrefix("$(") {
                return trimmed
            }
        }
        let date: Date
        if let executableURL = Bundle.main.executableURL,
           let attrs = try? FileManager.default.attributesOfItem(atPath: executableURL.path),
           let modDate = attrs[.modificationDate] as? Date {
            date = modDate
        } else {
            date = Date()
        }
        return formatTimestamp(date)
    }

    public static var buildSummaryString: String {
        formatBuildSummary(version: version, commit: gitCommitShortSHA, timestamp: buildTimestamp)
    }

    public static func formatBuildSummary(version: String, commit: String?, timestamp: String?) -> String {
        let cleanedCommit = commit?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedCommit = (!cleanedCommit.isEmpty && !cleanedCommit.hasPrefix("$(")) ? cleanedCommit : "dev"
        let cleanedTimestamp = timestamp?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanedTimestamp.isEmpty && !cleanedTimestamp.hasPrefix("$(") {
            return "v\(version) (\(resolvedCommit)) \(cleanedTimestamp)"
        }
        return "v\(version) (\(resolvedCommit))"
    }

    private static func formatTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    public static var userAgentString: String {
        "\(appName)/\(version) (\(buildNumber))"
    }

    public static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent(appName, isDirectory: true)
    }

    public static var extensionsDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("Extensions", isDirectory: true)
    }

    public static var snippetsDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("Snippets", isDirectory: true)
    }

    public static var logsDirectory: URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent(appName, isDirectory: true)
    }

    public static var databaseURL: URL {
        applicationSupportDirectory.appendingPathComponent("BobClip.sqlite", isDirectory: false)
    }

    public static var updatesCacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base
            .appendingPathComponent(appName, isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
    }
}
