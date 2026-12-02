import BobClipCore
import Foundation

/// Per-application policy manifest derived from built-in compatibility tables and user rules.
public struct AppPolicyManifest: Sendable, Equatable, Hashable {
    public var bundleIdentifier: String?
    public var isKnownBrowser: Bool
    public var isLenientCursorApp: Bool
    public var denyFormatting: Bool
    public var grabStrategyOverride: [GrabStrategy]?
    public var archivePasteboard: Bool
    public var isIncompatibleApp: Bool
    public var suppressWebAreaInBooks: Bool
    public var requiresEnhancedAccessibilityActivation: Bool

    public init(
        bundleIdentifier: String? = nil,
        isKnownBrowser: Bool = false,
        isLenientCursorApp: Bool = false,
        denyFormatting: Bool = false,
        grabStrategyOverride: [GrabStrategy]? = nil,
        archivePasteboard: Bool = true,
        isIncompatibleApp: Bool = false,
        suppressWebAreaInBooks: Bool = false,
        requiresEnhancedAccessibilityActivation: Bool = false
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.isKnownBrowser = isKnownBrowser
        self.isLenientCursorApp = isLenientCursorApp
        self.denyFormatting = denyFormatting
        self.grabStrategyOverride = grabStrategyOverride
        self.archivePasteboard = archivePasteboard
        self.isIncompatibleApp = isIncompatibleApp
        self.suppressWebAreaInBooks = suppressWebAreaInBooks
        self.requiresEnhancedAccessibilityActivation = requiresEnhancedAccessibilityActivation
    }
}

/// Built-in clean-room compatibility manifests covering browsers, code editors,
/// grab strategy overrides, blocked accessibility roles, and incompatible apps.
public enum BuiltInPolicyCatalog: Sendable {
    /// Accessibility roles corresponding to non-text chrome where selection triggers are blocked.
    public static let blockedAXRoles: Set<String> = [
        "AXButton",
        "AXCheckBox",
        "AXMenu",
        "AXMenuBar",
        "AXMenuItem",
        "AXScrollBar",
        "AXSlider",
        "AXToolbar",
        "AXSplitter",
        "AXTabGroup",
        "AXTab",
        "AXDisclosureTriangle",
        "AXBusyIndicator",
        "AXProgressIndicator",
        "AXImage",
        "AXRadioButton",
        "AXPopUpButton",
        "AXMenuButton",
        "AXIncrementor",
        "AXColorWell",
        "AXGrowArea",
        "AXRuler",
        "AXRulerMarker",
        "AXMatte"
    ]

    /// Chromium-based browsers that lazily populate their accessibility tree when
    /// `AXManualAccessibility` or `AXEnhancedUserInterface` is enabled.
    public static let chromiumBundleIDs: Set<String> = [
        // Chrome & Chromium
        "com.google.chrome",
        "com.google.chrome.beta",
        "com.google.chrome.dev",
        "com.google.chrome.canary",
        "org.chromium.chromium",
        "org.chromium.thorium",
        // Brave
        "com.brave.browser",
        "com.brave.browser.beta",
        "com.brave.browser.nightly",
        // Edge
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.beta",
        "com.microsoft.edgemac.dev",
        "com.microsoft.edgemac.canary",
        // Vivaldi
        "com.vivaldi.vivaldi",
        "com.vivaldi.vivaldi.snapshot",
        // Opera
        "com.operasoftware.opera",
        "com.operasoftware.operanext",
        "com.operasoftware.operadeveloper",
        "com.operasoftware.operagx",
        "com.operasoftware.operaneon",
        // Sidekick, SigmaOS, Arc, Dia, and modern Chromium browsers
        "com.pushplaylabs.sidekick",
        "com.sigmaos.sigmaos.macos",
        "company.thebrowser.browser",
        "company.thebrowser.dia",
        "com.quark.desktop",
        "net.imput.helium",
        "ai.perplexity.comet",
        "com.openai.atlas",
        "org.ecosia.browser"
    ]

    public static let chromiumBundlePrefixes: [String] = [
        "com.google.chrome.app.",
        "com.brave.browser.app.",
        "com.microsoft.edgemac.app."
    ]

    /// Electron-based apps that expose `AXSelectedText` after enabling
    /// `AXManualAccessibility` (preferred) or `AXEnhancedUserInterface`.
    public static let electronBundleIDs: Set<String> = [
        "com.microsoft.vscode",
        "com.microsoft.vscodeinsiders",
        "com.vscodium.vscodium",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.exafunction.windsurf",      // Windsurf
        "com.tinyspeck.slackmacgap",     // Slack
        "com.hnc.discord",               // Discord
        "notion.id",
        "com.notion.id",
        "md.obsidian",
        "com.figma.desktop",
        "com.linear",
        "com.github.githubclient",
        "com.github.github",
        "com.postmanlabs.mac",
        "com.1password.1password",
        "com.evernote.evernote"
    ]

    public static let electronBundlePrefixes: [String] = [
        "com.todesktop.",
        "com.electron."
    ]

    /// Known web browsers supporting browser URL detection and lenient cursor rules.
    public static let knownBrowserBundleIDs: Set<String> = chromiumBundleIDs.union([
        // Safari & Orion
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.kagi.kagimacos",
        "com.kagi.kagimacos.rc",
        // Firefox & Zen
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "app.zen-browser.zen",
        "io.github.zen-browser.zen",
        // DuckDuckGo
        "com.duckduckgo.macos.browser"
    ])

    /// Modern editors and document viewers where custom/arrow/hand cursors still indicate selectable content.
    public static let lenientSelectBundleIDs: Set<String> = [
        "com.microsoft.vscode",
        "com.microsoft.vscodeinsiders",
        "com.vscodium.vscodium",
        "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf",
        "com.tinyspeck.slackmacgap",
        "com.hnc.discord",
        "com.linear",
        "md.obsidian",
        "notion.id",
        "com.notion.id",
        "com.agiletortoise.drafts-osx",
        "com.ulyssesapp.mac",
        "com.soulmen.ulysses3",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "dev.zed.zed",
        "dev.zed.zed-preview",
        "net.ankiweb.dtop",
        "com.microsoft.word",
        "com.apple.preview",
        "com.apple.terminal",
        "com.barebones.bbedit",
        "net.sourceforge.skim-app.skim",
        "com.evernote.evernote",
        "ru.keepcoder.telegram",
        "org.squidowl.halloy"
    ]

    public static let lenientSelectPrefixes: [String] = [
        "com.jetbrains.",
        "com.readdle."
    ]

    /// Plain-text and code-oriented apps that should strip formatting (`deny-formatting`).
    public static let plainTextAndCodeBundleIDs: Set<String> = [
        "com.apple.dt.xcode",
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "com.barebones.bbedit",
        "com.sublimetext.4",
        "com.sublimetext.3",
        "com.sublimetext.2",
        "com.macromates.textmate",
        "com.macromates.textmate.preview",
        "com.apple.scripteditor2",
        "dev.zed.zed",
        "dev.zed.zed-preview"
    ]

    public static let plainTextAndCodePrefixes: [String] = [
        "com.jetbrains."
    ]

    /// Apps requiring `pasteboard` grab (`grab-pb`: Edit -> Copy menu item).
    public static let pasteboardGrabBundleIDs: Set<String> = [
        "net.sourceforge.skim-app.skim",
        "md.obsidian",
        "com.evernote.evernote"
    ]

    /// Apps requiring `keyboardCopy` grab (`grab-kb`: simulated Cmd+C when Edit->Copy exists).
    public static let keyboardCopyGrabBundleIDs: Set<String> = [
        "com.softwareambience.unclutter",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "com.figma.desktop"
    ]

    public static let keyboardCopyGrabPrefixes: [String] = [
        "com.jetbrains."
    ]

    /// Apps requiring `blindKeyboard` grab (`grab-blind`: simulated Cmd+C without Edit->Copy menu item).
    public static let blindKeyboardGrabBundleIDs: Set<String> = [
        "com.apple.spotlight",
        "net.ankiweb.dtop",
        "com.mitchellh.ghostty",
        "tv.plex.player",
        "tv.plex.desktop",
        "com.plexapp.plexmediaplayer",
        "org.squidowl.halloy"
    ]

    /// Apps whose pasteboard contents must NOT be archived/restored (VMs, games, password vaults).
    public static let noArchiveBundleIDs: Set<String> = [
        "com.parallels.desktop.console",
        "com.vmware.fusion",
        "com.utmapp.utm",
        "org.virtualbox.app.virtualbox",
        "org.keepassx.keepassx",
        "org.keepassxc.keepassxc",
        "com.valvesoftware.steam",
        "com.epicgames.epicgameslauncher",
        "net.battle.app"
    ]

    public static let noArchivePrefixes: [String] = [
        "com.riotgames.",
        "com.blizzard."
    ]

    /// Built-in incompatible applications where BobClip stays dormant.
    public static let incompatibleBundleIDs: Set<String> = [
        "com.bobclip.app",
        "com.apple.loginwindow",
        "com.apple.securityagent",
        "com.apple.systempreferences",
        "com.apple.settings",
        "com.apple.universalaccessauthwarn",
        "com.apple.coreservices.uiagent",
        "com.apple.screencaptureui",
        "com.apple.screensharing",
        "com.microsoft.rdc.macos",
        "com.teamviewer.teamviewer",
        "com.realvnc.vncviewer",
        "org.tigervnc.tigervnc"
    ]

    /// Apple Books bundle IDs subject to `AXWebArea` trigger suppression.
    public static let appleBooksBundleIDs: Set<String> = [
        "com.apple.ibooksx",
        "com.apple.books"
    ]

    /// Terminal emulator bundle IDs where text selections represent read-only scrollback output
    /// (Cut is always disabled; Paste is suppressed during text selection and allowed only on
    /// empty-selection triggers such as Hold or Manual hotkey).
    public static let terminalBundleIDs: Set<String> = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.warp-stable",
        "dev.warp.warp-preview",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "io.alacritty",
        "com.github.wez.wezterm",
        "co.zeit.hyper",
        "com.raphaelamorim.rio",
        "com.termius-dmg.mac"
    ]

    /// Custom-rendered code editors that do not expose standard Accessibility editable input
    /// attributes (`AXTextArea` / settable `AXValue`) and may fall back to I-Beam cursor + menu state.
    public static let nonAXCodeEditorBundleIDs: Set<String> = [
        "com.sublimetext.4",
        "com.sublimetext.3",
        "com.sublimetext.2",
        "dev.zed.zed",
        "dev.zed.zed-preview",
        "com.macromates.textmate",
        "com.macromates.textmate.preview",
        "com.barebones.bbedit",
        "com.google.android.studio"
    ]

    public static let nonAXCodeEditorPrefixes: [String] = [
        "com.jetbrains."
    ]

    // MARK: - Queries

    public static func isKnownBrowser(bundleIdentifier: String?) -> Bool {
        guard let normalized = normalize(bundleIdentifier) else { return false }
        return knownBrowserBundleIDs.contains(normalized)
            || chromiumBundlePrefixes.contains { normalized.hasPrefix($0) }
    }

    public static func isChromiumApp(bundleIdentifier: String?) -> Bool {
        guard let normalized = normalize(bundleIdentifier) else { return false }
        return chromiumBundleIDs.contains(normalized)
            || chromiumBundlePrefixes.contains { normalized.hasPrefix($0) }
    }

    public static func isElectronApp(bundleIdentifier: String?) -> Bool {
        guard let normalized = normalize(bundleIdentifier) else { return false }
        return electronBundleIDs.contains(normalized)
            || electronBundlePrefixes.contains { normalized.hasPrefix($0) }
    }

    public static func requiresEnhancedAccessibilityActivation(bundleIdentifier: String?) -> Bool {
        isChromiumApp(bundleIdentifier: bundleIdentifier) || isElectronApp(bundleIdentifier: bundleIdentifier)
    }

    public static func isLenientCursorApp(bundleIdentifier: String?) -> Bool {
        guard let normalized = normalize(bundleIdentifier) else { return false }
        return isKnownBrowser(bundleIdentifier: normalized)
            || isElectronApp(bundleIdentifier: normalized)
            || isTerminalApp(bundleIdentifier: normalized)
            || isNonAXCodeEditor(bundleIdentifier: normalized)
            || lenientSelectBundleIDs.contains(normalized)
            || lenientSelectPrefixes.contains { normalized.hasPrefix($0) }
    }

    public static func isTerminalApp(bundleIdentifier: String?) -> Bool {
        guard let normalized = normalize(bundleIdentifier) else { return false }
        return terminalBundleIDs.contains(normalized)
    }

    public static func isNonAXCodeEditor(bundleIdentifier: String?) -> Bool {
        guard let normalized = normalize(bundleIdentifier) else { return false }
        return nonAXCodeEditorBundleIDs.contains(normalized)
            || nonAXCodeEditorPrefixes.contains { normalized.hasPrefix($0) }
    }

    public static func isPlainTextOrCodeApp(bundleIdentifier: String?) -> Bool {
        guard let normalized = normalize(bundleIdentifier) else { return false }
        if plainTextAndCodeBundleIDs.contains(normalized) {
            return true
        }
        return plainTextAndCodePrefixes.contains { normalized.hasPrefix($0) }
    }

    public static func isNoArchiveApp(bundleIdentifier: String?) -> Bool {
        guard let normalized = normalize(bundleIdentifier) else { return false }
        if noArchiveBundleIDs.contains(normalized) {
            return true
        }
        return noArchivePrefixes.contains { normalized.hasPrefix($0) }
    }

    public static func isIncompatibleApp(bundleIdentifier: String?) -> Bool {
        guard let normalized = normalize(bundleIdentifier) else { return false }
        return incompatibleBundleIDs.contains(normalized)
    }

    public static func isAppleBooks(bundleIdentifier: String?) -> Bool {
        guard let normalized = normalize(bundleIdentifier) else { return false }
        return appleBooksBundleIDs.contains(normalized)
    }

    public static func builtInGrabStrategyOverride(bundleIdentifier: String?) -> [GrabStrategy]? {
        guard let normalized = normalize(bundleIdentifier) else { return nil }
        if blindKeyboardGrabBundleIDs.contains(normalized) {
            return [.blindKeyboard]
        }
        if keyboardCopyGrabBundleIDs.contains(normalized)
            || keyboardCopyGrabPrefixes.contains(where: { normalized.hasPrefix($0) }) {
            return [.keyboardCopy]
        }
        if pasteboardGrabBundleIDs.contains(normalized) {
            return [.pasteboard]
        }
        return nil
    }

    /// Resolves the built-in manifest for `bundleIdentifier` and optional focused `axRole`.
    public static func manifest(
        for bundleIdentifier: String?,
        axRole: String? = nil
    ) -> AppPolicyManifest {
        let isBrowser = isKnownBrowser(bundleIdentifier: bundleIdentifier)
        let isLenient = isBrowser || isLenientCursorApp(bundleIdentifier: bundleIdentifier)
        let denyFormatting = (axRole == "AXTextField") || isPlainTextOrCodeApp(bundleIdentifier: bundleIdentifier)
        let grabOverride = builtInGrabStrategyOverride(bundleIdentifier: bundleIdentifier)
        let archivePasteboard = !isNoArchiveApp(bundleIdentifier: bundleIdentifier)
        let isIncompatible = isIncompatibleApp(bundleIdentifier: bundleIdentifier)
        let suppressBooksWebArea = isAppleBooks(bundleIdentifier: bundleIdentifier) && axRole == "AXWebArea"
        let needsEnhancedAX = requiresEnhancedAccessibilityActivation(bundleIdentifier: bundleIdentifier)

        return AppPolicyManifest(
            bundleIdentifier: bundleIdentifier,
            isKnownBrowser: isBrowser,
            isLenientCursorApp: isLenient,
            denyFormatting: denyFormatting,
            grabStrategyOverride: grabOverride,
            archivePasteboard: archivePasteboard,
            isIncompatibleApp: isIncompatible,
            suppressWebAreaInBooks: suppressBooksWebArea,
            requiresEnhancedAccessibilityActivation: needsEnhancedAX
        )
    }

    private static func normalize(_ bundleIdentifier: String?) -> String? {
        guard let bundleIdentifier else { return nil }
        let trimmed = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Evaluates user-defined `AppRule` and `WebsiteRule` policies using `WildcardMatcher`.
public struct RulesEngine: Sendable {
    public struct EvaluationOutcome: Sendable, Equatable, Hashable {
        public var allowed: Bool
        public var reason: String?
        public var grabStrategyOverride: GrabStrategy?

        public init(
            allowed: Bool,
            reason: String? = nil,
            grabStrategyOverride: GrabStrategy? = nil
        ) {
            self.allowed = allowed
            self.reason = reason
            self.grabStrategyOverride = grabStrategyOverride
        }
    }

    public init() {}

    /// Evaluates per-application rules under `mode` (`.exclude` vs `.includeOnly`).
    public func evaluateAppRules(
        bundleIdentifier: String?,
        mode: AppRuleMode,
        rules: [AppRule]
    ) -> EvaluationOutcome {
        let enabledRules = rules.filter(\.isEnabled)
        let matchingRule = bundleIdentifier.flatMap { bundleId in
            enabledRules.first { matchesBundleIdentifier(bundleId, pattern: $0.bundleIdentifier) }
        }

        switch mode {
        case .exclude:
            let excludedRules = enabledRules.filter { $0.mode == .exclude }
            if let bundleId = bundleIdentifier,
               let excludedMatch = excludedRules.first(where: { matchesBundleIdentifier(bundleId, pattern: $0.bundleIdentifier) }) {
                return EvaluationOutcome(
                    allowed: false,
                    reason: "Excluded by app rule: \(excludedMatch.bundleIdentifier)",
                    grabStrategyOverride: excludedMatch.grabStrategyOverride
                )
            }
            return EvaluationOutcome(
                allowed: true,
                grabStrategyOverride: matchingRule?.grabStrategyOverride
            )

        case .includeOnly:
            let includeRules = enabledRules.filter { $0.mode == .includeOnly }
            guard let bundleId = bundleIdentifier else {
                return EvaluationOutcome(
                    allowed: false,
                    reason: "App rule mode is includeOnly and bundleIdentifier is unknown"
                )
            }
            // Explicit exclude still blocks if both exist.
            if let excludedMatch = enabledRules.first(where: {
                $0.mode == .exclude && matchesBundleIdentifier(bundleId, pattern: $0.bundleIdentifier)
            }) {
                return EvaluationOutcome(
                    allowed: false,
                    reason: "Excluded by app rule: \(excludedMatch.bundleIdentifier)",
                    grabStrategyOverride: excludedMatch.grabStrategyOverride
                )
            }
            guard let includedMatch = includeRules.first(where: {
                matchesBundleIdentifier(bundleId, pattern: $0.bundleIdentifier)
            }) else {
                return EvaluationOutcome(
                    allowed: false,
                    reason: "Bundle \(bundleId) is not in includeOnly app rules"
                )
            }
            return EvaluationOutcome(
                allowed: true,
                grabStrategyOverride: includedMatch.grabStrategyOverride
            )
        }
    }

    /// Evaluates `WebsiteRule` entries against the active browser URL via `WildcardMatcher`.
    public func evaluateWebsiteRules(
        url: URL?,
        rules: [WebsiteRule]
    ) -> EvaluationOutcome {
        let enabledRules = rules.filter(\.isEnabled)
        guard !enabledRules.isEmpty else {
            return EvaluationOutcome(allowed: true)
        }

        let includeRules = enabledRules.filter { $0.mode == .includeOnly }
        let excludeRules = enabledRules.filter { $0.mode == .exclude }

        guard let url else {
            if !includeRules.isEmpty {
                return EvaluationOutcome(
                    allowed: false,
                    reason: "Website rules require an allowed URL but no browser URL is present"
                )
            }
            return EvaluationOutcome(allowed: true)
        }

        if let excluded = excludeRules.first(where: { WildcardMatcher.matchesWebsiteRule(url, pattern: $0.pattern) }) {
            return EvaluationOutcome(
                allowed: false,
                reason: "Excluded by website rule: \(excluded.pattern)"
            )
        }

        if !includeRules.isEmpty {
            let matchesInclude = includeRules.contains { WildcardMatcher.matchesWebsiteRule(url, pattern: $0.pattern) }
            if !matchesInclude {
                return EvaluationOutcome(
                    allowed: false,
                    reason: "URL \(url.absoluteString) does not match any includeOnly website rule"
                )
            }
        }

        return EvaluationOutcome(allowed: true)
    }

    public func matchesBundleIdentifier(_ bundleIdentifier: String, pattern: String) -> Bool {
        let normalizedID = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedID.isEmpty, !normalizedPattern.isEmpty else { return false }

        if normalizedPattern.contains("*") || normalizedPattern.contains("?") {
            return WildcardMatcher.matchesGlob(normalizedID, pattern: normalizedPattern, caseSensitive: false)
        }
        return normalizedID == normalizedPattern
    }
}
