import Foundation

/// All 14 requirement keywords supported by BobClip action filtering.
public enum RequirementKeyword: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case text
    case copy
    case cut
    case paste
    case formatting
    case url
    case isurl
    case httpurl
    case urls
    case httpurls
    case email
    case emails
    case path
    case html
}

/// Declarative requirement attached to an action or option.
/// Supports positive keywords (`text`), negated keywords (`!paste`),
/// option value predicates (`option-mode=fast`, `!option-mode=fast`),
/// and boolean option flags (`option-enabled`, `!option-enabled`).
public enum RequirementSpec: Codable, Sendable, Equatable, Hashable {
    case keyword(RequirementKeyword)
    case negatedKeyword(RequirementKeyword)
    case optionEquals(optionId: String, value: String, negated: Bool)
    case optionFlag(optionId: String, negated: Bool)

    public init?(rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isNegated = trimmed.hasPrefix("!")
        let body = isNegated ? String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
        guard !body.isEmpty else { return nil }

        if body.lowercased().hasPrefix("option-") {
            let optionExpr = String(body.dropFirst("option-".count))
            guard !optionExpr.isEmpty else { return nil }
            if let equalsIndex = optionExpr.firstIndex(of: "=") {
                let optionId = String(optionExpr[..<equalsIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                let expectedValue = String(optionExpr[optionExpr.index(after: equalsIndex)...])
                guard !optionId.isEmpty else { return nil }
                self = .optionEquals(optionId: optionId, value: expectedValue, negated: isNegated)
            } else {
                self = .optionFlag(optionId: optionExpr, negated: isNegated)
            }
            return
        }

        guard let keyword = RequirementKeyword(rawValue: body.lowercased()) else {
            return nil
        }
        self = isNegated ? .negatedKeyword(keyword) : .keyword(keyword)
    }

    public var rawValue: String {
        switch self {
        case .keyword(let keyword):
            return keyword.rawValue
        case .negatedKeyword(let keyword):
            return "!\(keyword.rawValue)"
        case .optionEquals(let optionId, let value, let negated):
            let prefix = negated ? "!" : ""
            return "\(prefix)option-\(optionId)=\(value)"
        case .optionFlag(let optionId, let negated):
            let prefix = negated ? "!" : ""
            return "\(prefix)option-\(optionId)"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = RequirementSpec(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid RequirementSpec string: \(raw)"
            )
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// Evaluates this requirement against a selection context and resolved option values.
    public func isSatisfied(
        by context: SelectionContext,
        optionValues: [String: OptionValueModel] = [:]
    ) -> Bool {
        switch self {
        case .keyword(let keyword):
            return Self.matchesKeyword(keyword, context: context)
        case .negatedKeyword(let keyword):
            return !Self.matchesKeyword(keyword, context: context)
        case .optionEquals(let optionId, let expectedValue, let negated):
            let actual = optionValues[optionId]?.stringValue ?? ""
            let matches = actual.caseInsensitiveCompare(expectedValue) == .orderedSame
            return negated ? !matches : matches
        case .optionFlag(let optionId, let negated):
            let truthy = optionValues[optionId]?.isTruthy ?? false
            return negated ? !truthy : truthy
        }
    }

    private static func matchesKeyword(_ keyword: RequirementKeyword, context: SelectionContext) -> Bool {
        switch keyword {
        case .text:
            return context.hasVisibleText && !context.stats.isWhitespaceOnly
        case .copy:
            return context.canCopy && context.hasVisibleText
        case .cut:
            return context.canCut && context.hasVisibleText
        case .paste:
            return context.canPaste
        case .formatting:
            return context.hasFormatting
        case .url:
            let allURLs = Set(context.extracted.urls + context.extracted.nonHttpUrls)
            return allURLs.count == 1
        case .isurl:
            return context.extracted.isUrl
        case .httpurl:
            return context.extracted.httpUrls.count == 1
        case .urls:
            return !context.extracted.urls.isEmpty || !context.extracted.nonHttpUrls.isEmpty
        case .httpurls:
            return !context.extracted.httpUrls.isEmpty
        case .email:
            return context.extracted.emails.count == 1
        case .emails:
            return !context.extracted.emails.isEmpty
        case .path:
            return !context.extracted.paths.isEmpty
        case .html:
            guard let html = context.html else { return false }
            return !html.isEmpty
        }
    }
}

/// Capabilities declared by or granted to an extension.
public enum ExtensionEntitlement: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case network
    case script
    case dynamic
}

/// Hook run automatically before an action executes.
public enum BeforeHook: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case copy
    case cut
    case paste
    case pastePlain

    public init?(configValue: String) {
        switch configValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "copy": self = .copy
        case "cut": self = .cut
        case "paste": self = .paste
        case "pasteplain", "paste-plain": self = .pastePlain
        default: return nil
        }
    }
}

/// Hook run automatically after an action completes.
public enum AfterHook: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case copy
    case cut
    case paste
    case pastePlain
    case copyResult
    case pasteResult
    case showResult
    case previewResult
    case showStatus
    case copySelection
    case appearPopup

    public init?(configValue: String) {
        switch configValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "copy": self = .copy
        case "cut": self = .cut
        case "paste": self = .paste
        case "pasteplain", "paste-plain": self = .pastePlain
        case "copyresult", "copy-result": self = .copyResult
        case "pasteresult", "paste-result": self = .pasteResult
        case "showresult", "show-result": self = .showResult
        case "previewresult", "preview-result": self = .previewResult
        case "showstatus", "show-status": self = .showStatus
        case "copyselection", "copy-selection": self = .copySelection
        case "bobclipappear", "bobclip-appear", "appear", "popclipappear", "popclip-appear":
            self = .appearPopup
        default: return nil
        }
    }
}

/// Event posting tap/target for synthetic keyboard shortcuts.
public enum KeyComboTarget: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case session
    case app
    case hid
}

/// Shell invocation mode for shell-script actions.
public enum ShellMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case login
    case nonlogin
    case none
}

/// Background shape wrapper for rendered icons.
public enum IconShape: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case circle
    case square
    case search
}

/// Visual modifiers applied to an icon specifier.
public struct IconModifier: Codable, Sendable, Equatable, Hashable {
    public var shape: IconShape?
    public var isFilled: Bool
    public var preserveColor: Bool
    public var isMonochrome: Bool
    public var flipHorizontal: Bool
    public var flipVertical: Bool
    public var rotationDegrees: Double?
    public var scale: Double?
    public var badgeText: String?

    public init(
        shape: IconShape? = nil,
        isFilled: Bool = false,
        preserveColor: Bool = false,
        isMonochrome: Bool = false,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        rotationDegrees: Double? = nil,
        scale: Double? = nil,
        badgeText: String? = nil
    ) {
        self.shape = shape
        self.isFilled = isFilled
        self.preserveColor = preserveColor
        self.isMonochrome = isMonochrome
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
        self.rotationDegrees = rotationDegrees
        self.scale = scale
        self.badgeText = badgeText
    }
}

/// Source specification for an extension or action icon.
public enum IconSpecifier: Codable, Sendable, Equatable, Hashable {
    case bundle(path: String, modifiers: IconModifier = .init())
    case symbol(name: String, modifiers: IconModifier = .init())
    case text(String, modifiers: IconModifier = .init())
    case iconify(name: String, modifiers: IconModifier = .init())
    case localFile(path: String, modifiers: IconModifier = .init())
    case dataURI(String, modifiers: IconModifier = .init())
    case http(URL, modifiers: IconModifier = .init())

    public var modifiers: IconModifier {
        switch self {
        case .bundle(_, let modifiers),
             .symbol(_, let modifiers),
             .text(_, let modifiers),
             .iconify(_, let modifiers),
             .localFile(_, let modifiers),
             .dataURI(_, let modifiers),
             .http(_, let modifiers):
            return modifiers
        }
    }
}

public extension IconSpecifier {
    /// Returns the distinct default SF Symbol name for a built-in action canonical identifier
    /// (including `.action` suffixes and legacy aliases), or `nil` for non-built-in identifiers.
    static func defaultBuiltInSymbolName(forCanonical canonical: String) -> String? {
        let normalized = canonical
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "app.bobclip.builtin.copy", "app.bobclip.builtin.copy.action",
             "app.popclip.builtin.copy", "app.popclip.builtin.copy.action":
            return "doc.on.doc"
        case "app.bobclip.builtin.cut", "app.bobclip.builtin.cut.action":
            return "scissors"
        case "app.bobclip.builtin.paste", "app.bobclip.builtin.paste.action":
            return "doc.on.clipboard"
        case "app.bobclip.builtin.search", "app.bobclip.builtin.search.action":
            return "magnifyingglass"
        case "app.bobclip.builtin.openlink", "app.bobclip.builtin.openlink.action":
            return "link"
        case "app.bobclip.builtin.lookup", "app.bobclip.builtin.lookup.action":
            return "character.book.closed"
        case "app.bobclip.builtin.revealfile", "app.bobclip.builtin.revealfile.action":
            return "doc.viewfinder"
        case "app.bobclip.builtin.spelling", "app.bobclip.builtin.spelling.action":
            return "textformat.abc.dottedunderline"
        default:
            return nil
        }
    }

    /// Returns the distinct default `IconSpecifier` for a built-in action canonical identifier, or `nil`.
    static func defaultBuiltInIcon(forCanonical canonical: String) -> IconSpecifier? {
        defaultBuiltInSymbolName(forCanonical: canonical).map { .symbol(name: $0) }
    }
}

/// Input control type for an extension option.
public enum ExtensionOptionType: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case boolean
    case string
    case secret
    case multiple
    case integer
    case heading
}

/// Metadata describing a configurable option exposed by an extension.
public struct ExtensionOptionDefinition: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var label: String
    public var description: String?
    public var type: ExtensionOptionType
    public var defaultValue: OptionValueModel?
    public var values: [String]
    public var valueLabels: [String: String]
    public var isSecret: Bool
    public var dependsOn: [RequirementSpec]
    public var inset: Bool

    public init(
        id: String,
        label: String,
        description: String? = nil,
        type: ExtensionOptionType = .string,
        defaultValue: OptionValueModel? = nil,
        values: [String] = [],
        valueLabels: [String: String] = [:],
        isSecret: Bool? = nil,
        dependsOn: [RequirementSpec] = [],
        inset: Bool = false
    ) {
        self.id = id
        self.label = label
        self.description = description
        self.type = type
        self.defaultValue = defaultValue
        self.values = values
        self.valueLabels = valueLabels
        self.isSecret = isSecret ?? (type == .secret)
        self.dependsOn = dependsOn
        self.inset = inset
    }
}

/// Storage scope for extension authentication credentials in the Keychain.
public enum AuthKeychainScope: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case local
    case sync
}

/// Built-in core actions supplied directly by BobClip.
public enum BuiltInActionKind: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case copy
    case cut
    case paste
    case pastePlain
    case openURL
    case search
    case revealFile
    case composeEmail
    case dictionary
}

/// URL action payload.
public struct URLActionSpec: Codable, Sendable, Equatable, Hashable {
    public var urlTemplate: String
    public var bundleIdentifier: String?
    public var openInBackground: Bool

    public init(urlTemplate: String, bundleIdentifier: String? = nil, openInBackground: Bool = false) {
        self.urlTemplate = urlTemplate
        self.bundleIdentifier = bundleIdentifier
        self.openInBackground = openInBackground
    }
}

/// Synthetic keyboard shortcut payload.
public struct KeyComboSpec: Codable, Sendable, Equatable, Hashable {
    public var keyCode: UInt16?
    public var key: String?
    public var modifiers: ModifierFlags
    public var target: KeyComboTarget

    public init(
        keyCode: UInt16? = nil,
        key: String? = nil,
        modifiers: ModifierFlags = [],
        target: KeyComboTarget = .session
    ) {
        self.keyCode = keyCode
        self.key = key
        self.modifiers = modifiers
        self.target = target
    }
}

/// macOS NSServices action payload.
public struct ServiceActionSpec: Codable, Sendable, Equatable, Hashable {
    public var serviceName: String

    public init(serviceName: String) {
        self.serviceName = serviceName
    }
}

/// Shell script action payload.
public struct ShellScriptSpec: Codable, Sendable, Equatable, Hashable {
    public var script: String?
    public var scriptFile: String?
    public var interpreter: String?
    public var shellMode: ShellMode
    public var stdinMode: String?

    public init(
        script: String? = nil,
        scriptFile: String? = nil,
        interpreter: String? = nil,
        shellMode: ShellMode = .login,
        stdinMode: String? = nil
    ) {
        self.script = script
        self.scriptFile = scriptFile
        self.interpreter = interpreter
        self.shellMode = shellMode
        self.stdinMode = stdinMode
    }
}

/// AppleScript action payload.
public struct AppleScriptSpec: Codable, Sendable, Equatable, Hashable {
    public var script: String?
    public var scriptFile: String?

    public init(script: String? = nil, scriptFile: String? = nil) {
        self.script = script
        self.scriptFile = scriptFile
    }
}

/// JavaScript action payload executed via JavaScriptCore.
public struct JavaScriptActionSpec: Codable, Sendable, Equatable, Hashable {
    public var script: String?
    public var scriptFile: String?
    public var functionName: String?

    public init(script: String? = nil, scriptFile: String? = nil, functionName: String? = nil) {
        self.script = script
        self.scriptFile = scriptFile
        self.functionName = functionName
    }
}

/// Apple Shortcuts action payload.
public struct ShortcutActionSpec: Codable, Sendable, Equatable, Hashable {
    public var shortcutName: String

    public init(shortcutName: String) {
        self.shortcutName = shortcutName
    }
}

/// Execution mechanism for an `ActionDefinition`.
public enum ActionKind: Codable, Sendable, Equatable, Hashable {
    case url(URLActionSpec)
    case keyCombo(KeyComboSpec)
    case service(ServiceActionSpec)
    case shellScript(ShellScriptSpec)
    case appleScript(AppleScriptSpec)
    case javaScript(JavaScriptActionSpec)
    case shortcut(ShortcutActionSpec)
    case builtIn(BuiltInActionKind)
    case custom(name: String)
}

/// Complete definition of an executable action belonging to an extension or built-in suite.
public struct ActionDefinition: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var extensionIdentifier: String
    public var actionIdentifier: String
    public var title: String
    public var localizedTitles: [String: String]
    public var icon: IconSpecifier?
    public var kind: ActionKind
    public var requirements: [RequirementSpec]
    public var excludedApps: [String]
    public var includedApps: [String]
    public var beforeHook: BeforeHook?
    public var afterHook: AfterHook?
    public var entitlements: Set<ExtensionEntitlement>
    public var restorePasteboard: Bool
    public var preserveFormatting: Bool
    public var staysVisible: Bool
    public var allowMultipleInstances: Bool
    public var regularExpression: String?
    public var captureHtml: Bool
    public var isDynamic: Bool
    public var metadata: [String: String]

    public init(
        id: String,
        extensionIdentifier: String,
        actionIdentifier: String,
        title: String,
        localizedTitles: [String: String] = [:],
        icon: IconSpecifier? = nil,
        kind: ActionKind,
        requirements: [RequirementSpec] = [],
        excludedApps: [String] = [],
        includedApps: [String] = [],
        beforeHook: BeforeHook? = nil,
        afterHook: AfterHook? = nil,
        entitlements: Set<ExtensionEntitlement> = [],
        restorePasteboard: Bool = true,
        preserveFormatting: Bool = false,
        staysVisible: Bool = false,
        allowMultipleInstances: Bool = false,
        regularExpression: String? = nil,
        captureHtml: Bool = false,
        isDynamic: Bool = false,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.extensionIdentifier = extensionIdentifier
        self.actionIdentifier = actionIdentifier
        self.title = title
        self.localizedTitles = localizedTitles
        self.icon = icon
        self.kind = kind
        self.requirements = requirements
        self.excludedApps = excludedApps
        self.includedApps = includedApps
        self.beforeHook = beforeHook
        self.afterHook = afterHook
        self.entitlements = entitlements
        self.restorePasteboard = restorePasteboard
        self.preserveFormatting = preserveFormatting
        self.staysVisible = staysVisible
        self.allowMultipleInstances = allowMultipleInstances
        self.regularExpression = regularExpression
        self.captureHtml = captureHtml
        self.isDynamic = isDynamic
        self.metadata = metadata
    }
}

/// Summary metadata of a discovered and parsed extension package or snippet.
public struct ExtensionPackageSummary: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var localizedNames: [String: String]
    public var description: String?
    public var version: String?
    public var author: String?
    public var homepageURL: URL?
    public var icon: IconSpecifier?
    public var packageURL: URL
    public var isBuiltIn: Bool
    public var isSnippet: Bool
    public var entitlements: Set<ExtensionEntitlement>
    public var options: [ExtensionOptionDefinition]
    public var actions: [ActionDefinition]
    public var minHostVersion: String?
    public var minMacOSVersion: String?
    public var authScope: AuthKeychainScope?
    public var loadError: String?

    public init(
        id: String,
        name: String,
        localizedNames: [String: String] = [:],
        description: String? = nil,
        version: String? = nil,
        author: String? = nil,
        homepageURL: URL? = nil,
        icon: IconSpecifier? = nil,
        packageURL: URL,
        isBuiltIn: Bool = false,
        isSnippet: Bool = false,
        entitlements: Set<ExtensionEntitlement> = [],
        options: [ExtensionOptionDefinition] = [],
        actions: [ActionDefinition] = [],
        minHostVersion: String? = nil,
        minMacOSVersion: String? = nil,
        authScope: AuthKeychainScope? = nil,
        loadError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.localizedNames = localizedNames
        self.description = description
        self.version = version
        self.author = author
        self.homepageURL = homepageURL
        self.icon = icon
        self.packageURL = packageURL
        self.isBuiltIn = isBuiltIn
        self.isSnippet = isSnippet
        self.entitlements = entitlements
        self.options = options
        self.actions = actions
        self.minHostVersion = minHostVersion
        self.minMacOSVersion = minMacOSVersion
        self.authScope = authScope
        self.loadError = loadError
    }
}

/// In-memory representation of a file loaded from an extension bundle.
public struct LoadedPackageFile: Codable, Sendable, Equatable, Hashable {
    public var relativePath: String
    public var absoluteURL: URL
    public var data: Data
    public var isDirectory: Bool

    public init(
        relativePath: String,
        absoluteURL: URL,
        data: Data = Data(),
        isDirectory: Bool = false
    ) {
        self.relativePath = relativePath
        self.absoluteURL = absoluteURL
        self.data = data
        self.isDirectory = isDirectory
    }

    public var textContent: String? {
        guard !isDirectory else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
