import Foundation

/// Static application metadata, identifiers, and standard filesystem locations for BobClip.
public enum AppInfo: Sendable {
    public static let appName = "BobClip"
    public static let defaultBundleIdentifier = "com.bobclip.app"
    public static let scriptRunnerServiceName = "com.bobclip.app.script-runner"
    public static let eventMonitorExecutableName = "BobClipEventMonitor"
    public static let urlSchemes = ["bobclip", "popclip"]

    public static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? defaultBundleIdentifier
    }

    public static var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
    }

    public static var buildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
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
}
