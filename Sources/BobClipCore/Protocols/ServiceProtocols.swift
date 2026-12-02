import Foundation

// MARK: - Supporting Transfer Models

/// Output returned by running an AppleScript, shell script, or Shortcut.
public struct ScriptRunResult: Codable, Sendable, Equatable, Hashable {
    public var exitCode: Int32
    public var standardOutput: String
    public var standardError: String
    public var timedOut: Bool

    public init(
        exitCode: Int32 = 0,
        standardOutput: String = "",
        standardError: String = "",
        timedOut: Bool = false
    ) {
        self.exitCode = exitCode
        self.standardOutput = standardOutput
        self.standardError = standardError
        self.timedOut = timedOut
    }

    public var succeeded: Bool {
        !timedOut && exitCode == 0
    }
}

/// Metadata obtained from the active browser tab.
public struct BrowserTabInfo: Codable, Sendable, Equatable, Hashable {
    public var url: URL?
    public var title: String?
    public var isAddressBarFocused: Bool

    public init(url: URL? = nil, title: String? = nil, isAddressBarFocused: Bool = false) {
        self.url = url
        self.title = title
        self.isAddressBarFocused = isAddressBarFocused
    }
}

/// Result of policy evaluation deciding whether a selection trigger may proceed.
public struct PolicyDecision: Codable, Sendable, Equatable, Hashable {
    public var allowed: Bool
    public var reason: String?
    public var grabStrategies: [GrabStrategy]

    public init(
        allowed: Bool,
        reason: String? = nil,
        grabStrategies: [GrabStrategy] = DefaultsStore.defaultGrabOrder
    ) {
        self.allowed = allowed
        self.reason = reason
        self.grabStrategies = grabStrategies
    }
}

/// Raw pasteboard item snapshot preserving type-indexed payloads.
public struct PasteboardItemSnapshot: Codable, Sendable, Equatable, Hashable {
    public var payloadsByType: [String: Data]

    public init(payloadsByType: [String: Data] = [:]) {
        self.payloadsByType = payloadsByType
    }
}

/// Point-in-time pasteboard snapshot used to preserve user clipboard contents across synthetic Copy/Paste.
public struct PasteboardSnapshot: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var changeCount: Int
    public var createdAt: Date
    public var items: [PasteboardItemSnapshot]

    public init(
        id: UUID = UUID(),
        changeCount: Int = 0,
        createdAt: Date = Date(),
        items: [PasteboardItemSnapshot] = []
    ) {
        self.id = id
        self.changeCount = changeCount
        self.createdAt = createdAt
        self.items = items
    }
}

/// Encoding format of a rendered icon asset.
public enum IconImageFormat: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case png
    case pdf
    case svg
}

/// Sendable rendered icon asset produced by `IconRendering`.
public struct RenderedIcon: Codable, Sendable, Equatable, Hashable {
    public var imageData: Data
    public var format: IconImageFormat
    public var isTemplate: Bool
    public var size: ScreenSize

    public init(
        imageData: Data,
        format: IconImageFormat = .png,
        isTemplate: Bool = true,
        size: ScreenSize = ScreenSize(width: 24, height: 24)
    ) {
        self.imageData = imageData
        self.format = format
        self.isTemplate = isTemplate
        self.size = size
    }
}

/// HTTP request method used by extension network requests.
public enum HTTPMethod: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
    case head = "HEAD"
}

/// Outbound HTTP request descriptor bridged through `ActionHostProviding`.
public struct HTTPRequestSpec: Codable, Sendable, Equatable, Hashable {
    public var url: URL
    public var method: HTTPMethod
    public var headers: [String: String]
    public var body: Data?
    public var timeout: TimeInterval

    public init(
        url: URL,
        method: HTTPMethod = .get,
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 20.0
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

/// HTTP response returned to extensions by `ActionHostProviding`.
public struct HTTPResponseSpec: Codable, Sendable, Equatable, Hashable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    public var textBody: String? {
        String(data: body, encoding: .utf8)
    }
}

/// Low-level input trigger event emitted by an `EventMonitoring` implementation.
public struct SelectionTriggerEvent: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var kind: TriggerKind
    public var location: ScreenPoint
    public var selectionBounds: ScreenRect?
    public var modifiers: ModifierFlags
    public var clickCount: Int
    public var timestamp: Date
    public var bundleIdentifier: String?
    public var startLocation: ScreenPoint?
    public var initialCursorCategory: CursorCategory?

    public init(
        id: UUID = UUID(),
        kind: TriggerKind,
        location: ScreenPoint = ScreenPoint(),
        selectionBounds: ScreenRect? = nil,
        modifiers: ModifierFlags = [],
        clickCount: Int = 1,
        timestamp: Date = Date(),
        bundleIdentifier: String? = nil,
        startLocation: ScreenPoint? = nil,
        initialCursorCategory: CursorCategory? = nil
    ) {
        self.id = id
        self.kind = kind
        self.location = location
        self.selectionBounds = selectionBounds
        self.modifiers = modifiers
        self.clickCount = clickCount
        self.timestamp = timestamp
        self.bundleIdentifier = bundleIdentifier
        self.startLocation = startLocation
        self.initialCursorCategory = initialCursorCategory
    }
}

/// Result of routing a BobClip custom URL invocation.
public struct URLSchemeRouteResult: Codable, Sendable, Equatable, Hashable {
    public var handled: Bool
    public var action: String
    public var message: String?

    public init(handled: Bool, action: String, message: String? = nil) {
        self.handled = handled
        self.action = action
        self.message = message
    }
}

// MARK: - Service Protocols

/// Executes AppleScripts, shell scripts, and Shortcuts (typically via XPC).
public protocol ScriptRunning: Sendable {
    func runAppleScript(
        source: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> ScriptRunResult

    func runShellScript(
        script: String,
        interpreter: String?,
        shellMode: ShellMode,
        environment: [String: String],
        standardInput: String?,
        workingDirectory: URL?,
        timeout: TimeInterval
    ) async throws -> ScriptRunResult

    func runShortcut(
        name: String,
        inputText: String?,
        timeout: TimeInterval
    ) async throws -> ScriptRunResult
}

/// Queries supported web browsers for the active tab URL and title.
public protocol BrowserQuerying: Sendable {
    func supportsBundleIdentifier(_ bundleIdentifier: String) -> Bool

    func queryActiveTab(
        bundleIdentifier: String,
        processIdentifier: Int32?
    ) async throws -> BrowserTabInfo?
}

/// Captures the active text selection from the frontmost application.
public protocol SelectionGrabbing: Sendable {
    func grabSelection(
        trigger: TriggerKind,
        preferredStrategies: [GrabStrategy],
        environment: EnvironmentContext,
        cancellation: CancellationToken
    ) async throws -> SelectionContext?
}

/// Evaluates app/website/trigger policies and filters candidate actions for a selection.
public protocol PolicyEvaluating: Sendable {
    func shouldTrigger(
        trigger: TriggerKind,
        environment: EnvironmentContext
    ) async -> PolicyDecision

    func filterActions(
        _ actions: [ActionDefinition],
        for context: SelectionContext,
        optionValuesByCanonical: [String: [String: OptionValueModel]]
    ) -> [ActionDefinition]
}

/// Reads, writes, snapshots, and restores the macOS pasteboard.
public protocol PasteboardControlling: Sendable {
    func snapshot() async -> PasteboardSnapshot
    func restore(_ snapshot: PasteboardSnapshot) async
    func readText() async -> String?
    func readHTML() async -> String?
    func writeText(_ text: String, plainTextOnly: Bool) async
    func changeCount() async -> Int
    func hasContent() async -> Bool
    func hasVisibleText() async -> Bool
}

public extension PasteboardControlling {
    func hasContent() async -> Bool {
        await readText() != nil
    }

    func hasVisibleText() async -> Bool {
        guard let text = await readText() else { return false }
        return SelectionContext.containsVisibleText(text)
    }
}

/// Renders `IconSpecifier` descriptors into display-ready icon assets.
public protocol IconRendering: Sendable {
    func renderIcon(
        _ specifier: IconSpecifier,
        targetSize: ScreenSize,
        scaleFactor: Double
    ) async throws -> RenderedIcon?
}

/// Host capabilities exposed to extensions during action execution.
public protocol ActionHostProviding: Sendable {
    var scriptRunner: any ScriptRunning { get }

    func copyText(_ text: String) async throws
    func pasteText(_ text: String, plainTextOnly: Bool) async throws
    func performKeyCombo(_ combo: KeyComboSpec) async throws
    func openURL(_ url: URL, bundleIdentifier: String?, inBackground: Bool) async throws
    func showFeedback(_ feedback: ExecutionFeedback) async
    func readSecret(extensionId: String, key: String, scope: AuthKeychainScope) async throws -> String?
    func writeSecret(_ value: String?, extensionId: String, key: String, scope: AuthKeychainScope) async throws
    func performHTTPRequest(_ request: HTTPRequestSpec) async throws -> HTTPResponseSpec
    func logMessage(_ message: String, privateDetail: String?) async
}

/// Executes an `ActionDefinition` for a given `SelectionContext`.
public protocol ActionExecuting: Sendable {
    func execute(
        action: ActionDefinition,
        context: SelectionContext,
        options: [String: OptionValueModel],
        host: any ActionHostProviding,
        cancellation: CancellationToken
    ) async throws -> ActionExecutionResult
}

/// Persists layout items, extension options, and app/website rules.
public protocol PersistenceStoring: Sendable {
    func loadLayoutItems() async throws -> [LayoutItemModel]
    func saveLayoutItems(_ items: [LayoutItemModel]) async throws

    func loadOptionValues(extensionIdentifier: String) async throws -> [String: OptionValueModel]
    func saveOptionValues(_ values: [String: OptionValueModel], extensionIdentifier: String) async throws

    func loadAppRules() async throws -> [AppRule]
    func saveAppRules(_ rules: [AppRule]) async throws

    func loadWebsiteRules() async throws -> [WebsiteRule]
    func saveWebsiteRules(_ rules: [WebsiteRule]) async throws
}

/// Stores and retrieves secret credentials in the Keychain.
public protocol KeychainStoring: Sendable {
    func getString(service: String, account: String, scope: AuthKeychainScope) throws -> String?
    func setString(_ value: String?, service: String, account: String, scope: AuthKeychainScope) throws
    func deleteAll(service: String, scope: AuthKeychainScope) throws
}

/// Monitors system input events and publishes selection trigger events.
public protocol EventMonitoring: Sendable {
    var events: AsyncStream<SelectionTriggerEvent> { get }
    var isRunning: Bool { get async }

    func start() async throws
    func stop() async
}

/// Routes incoming `bobclip://` (and legacy extension) URL scheme commands.
@MainActor
public protocol URLSchemeHandling: Sendable {
    func canHandle(_ url: URL) -> Bool
    func handle(_ url: URL) async throws -> URLSchemeRouteResult
}
