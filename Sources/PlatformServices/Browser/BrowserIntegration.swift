import BobClipCore
import Foundation

/// Supported AppleScript browser integration families.
public enum BrowserFamily: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case safari = "browser-safari"
    case chromium = "browser-chromium"
    case arc = "browser-arc"
    case yab = "browser-yab"
}

/// Clean-room browser integration implementing `BrowserQuerying` and tab opening via
/// parameterized non-launching AppleScript templates with a 3-second timeout.
public final class BrowserIntegration: BrowserQuerying, Sendable {
    public static let defaultTimeout: TimeInterval = 3.0

    public static let bundleFamilyMap: [String: BrowserFamily] = [
        // Safari / Orion
        "com.apple.safari": .safari,
        "com.apple.safaritechnologypreview": .safari,
        "com.kagi.kagimacos": .safari,
        "com.kagi.kagimacos.rc": .safari,

        // Chromium family
        "com.google.chrome": .chromium,
        "com.google.chrome.canary": .chromium,
        "com.google.chrome.beta": .chromium,
        "com.google.chrome.dev": .chromium,
        "org.chromium.chromium": .chromium,
        "com.brave.browser": .chromium,
        "com.brave.browser.beta": .chromium,
        "com.brave.browser.nightly": .chromium,
        "com.microsoft.edgemac": .chromium,
        "com.microsoft.edgemac.beta": .chromium,
        "com.microsoft.edgemac.dev": .chromium,
        "com.microsoft.edgemac.canary": .chromium,
        "com.vivaldi.vivaldi": .chromium,
        "com.vivaldi.vivaldi.snapshot": .chromium,
        "com.operasoftware.opera": .chromium,
        "com.operasoftware.operagx": .chromium,
        "com.pushplaylabs.sidekick": .chromium,
        "com.sigmaos.sigmaos.macos": .chromium,
        "ai.perplexity.comet": .chromium,
        "com.openai.atlas": .chromium,
        "net.imput.helium": .chromium,
        "com.ecosia.macos": .chromium,
        "com.ecosia.ecosiabrowser": .chromium,
        "org.ecosia.macos": .chromium,
        "org.ecosia.ecosia": .chromium,

        // Arc / Dia
        "company.thebrowser.browser": .arc,
        "company.thebrowser.dia": .arc,

        // yab
        "dev.serafim.fast": .yab
    ]

    private let scriptRunner: any ScriptRunning
    private let timeout: TimeInterval

    public init(
        scriptRunner: any ScriptRunning = ScriptRunnerService(),
        timeout: TimeInterval = BrowserIntegration.defaultTimeout
    ) {
        self.scriptRunner = scriptRunner
        self.timeout = timeout
    }

    public func supportsBundleIdentifier(_ bundleIdentifier: String) -> Bool {
        family(for: bundleIdentifier) != nil
    }

    public func family(for bundleIdentifier: String) -> BrowserFamily? {
        Self.bundleFamilyMap[bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    public func queryActiveTab(
        bundleIdentifier: String,
        processIdentifier: Int32? = nil
    ) async throws -> BrowserTabInfo? {
        guard let script = activeTabAppleScript(for: bundleIdentifier) else {
            return nil
        }

        let result = try await scriptRunner.runAppleScript(
            source: script,
            arguments: [],
            timeout: timeout
        )
        guard result.succeeded else {
            return nil
        }

        return Self.parseTabQueryOutput(result.standardOutput)
    }

    /// Opens a URL in the target browser window, returning `true` when the AppleScript succeeds.
    @discardableResult
    public func openTab(
        url: URL,
        bundleIdentifier: String,
        inBackground: Bool = false,
        atEnd: Bool = true
    ) async throws -> Bool {
        guard let script = openTabAppleScript(
            url: url,
            bundleIdentifier: bundleIdentifier,
            inBackground: inBackground,
            atEnd: atEnd
        ) else {
            return false
        }

        let result = try await scriptRunner.runAppleScript(
            source: script,
            arguments: [],
            timeout: timeout
        )
        return result.succeeded
    }

    // MARK: - Clean-Room AppleScript Templates

    public func activeTabAppleScript(for bundleIdentifier: String) -> String? {
        guard let family = family(for: bundleIdentifier) else {
            return nil
        }
        let escapedID = Self.escapeAppleScriptString(bundleIdentifier)
        let timeoutSeconds = max(1, Int(timeout.rounded(.up)))

        switch family {
        case .safari, .yab:
            return """
            if application id "\(escapedID)" is not running then return missing value
            with timeout of \(timeoutSeconds) seconds
                tell application id "\(escapedID)"
                    if (count of windows) is 0 then return missing value
                    set targetTab to current tab of front window
                    set tabURL to URL of targetTab
                    set tabTitle to name of targetTab
                    if tabURL is missing value then return missing value
                    if tabTitle is missing value then set tabTitle to ""
                    return (tabURL as text) & linefeed & (tabTitle as text)
                end tell
            end timeout
            """

        case .chromium, .arc:
            return """
            if application id "\(escapedID)" is not running then return missing value
            with timeout of \(timeoutSeconds) seconds
                tell application id "\(escapedID)"
                    if (count of windows) is 0 then return missing value
                    set targetTab to active tab of front window
                    set tabURL to URL of targetTab
                    set tabTitle to title of targetTab
                    if tabURL is missing value then return missing value
                    if tabTitle is missing value then set tabTitle to ""
                    return (tabURL as text) & linefeed & (tabTitle as text)
                end tell
            end timeout
            """
        }
    }

    public func openTabAppleScript(
        url: URL,
        bundleIdentifier: String,
        inBackground: Bool = false,
        atEnd: Bool = true
    ) -> String? {
        guard let family = family(for: bundleIdentifier) else {
            return nil
        }
        let escapedID = Self.escapeAppleScriptString(bundleIdentifier)
        let escapedURL = Self.escapeAppleScriptString(url.absoluteString)
        let timeoutSeconds = max(1, Int(timeout.rounded(.up)))
        let activateClause = inBackground ? "" : "\n        activate"

        switch family {
        case .safari, .yab:
            let placement = atEnd ? "at end of tabs of front window" : "at after current tab of front window"
            let focusClause = inBackground ? "" : "\n            set current tab of front window to createdTab"
            return """
            with timeout of \(timeoutSeconds) seconds
                tell application id "\(escapedID)"
                    if (count of windows) is 0 then
                        make new document with properties {URL:"\(escapedURL)"}
                    else
                        set createdTab to make new tab \(placement) with properties {URL:"\(escapedURL)"}\(focusClause)
                    end if\(activateClause)
                end tell
            end timeout
            """

        case .chromium:
            let placement = atEnd ? "at end of tabs of front window" : "at after active tab of front window"
            let preserveIndex = inBackground
                ? """
                        set prevIndex to active tab index of front window
                        make new tab \(placement) with properties {URL:"\(escapedURL)"}
                        set active tab index of front window to prevIndex
                """
                : """
                        make new tab \(placement) with properties {URL:"\(escapedURL)"}
                """
            return """
            with timeout of \(timeoutSeconds) seconds
                tell application id "\(escapedID)"
                    if (count of windows) is 0 then
                        make new window
                        set URL of active tab of front window to "\(escapedURL)"
                    else
            \(preserveIndex)
                    end if\(activateClause)
                end tell
            end timeout
            """

        case .arc:
            let placement = atEnd ? "at end of tabs of front window" : "at after active tab of front window"
            return """
            with timeout of \(timeoutSeconds) seconds
                tell application id "\(escapedID)"
                    if (count of windows) is 0 then
                        make new window
                    end if
                    make new tab \(placement) with properties {URL:"\(escapedURL)"}\(activateClause)
                end tell
            end timeout
            """
        }
    }

    // MARK: - Parsing & Escaping

    public static func parseTabQueryOutput(_ output: String) -> BrowserTabInfo? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "missing value" else {
            return nil
        }

        let lines = output.components(separatedBy: CharacterSet.newlines)
        guard let rawURL = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty,
              let url = URL(string: rawURL),
              url.scheme != nil else {
            return nil
        }

        let title: String?
        if lines.count > 1 {
            let joinedTitle = lines.dropFirst().joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            title = joinedTitle.isEmpty ? nil : joinedTitle
        } else {
            title = nil
        }

        return BrowserTabInfo(url: url, title: title, isAddressBarFocused: false)
    }

    public static func escapeAppleScriptString(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
    }
}
