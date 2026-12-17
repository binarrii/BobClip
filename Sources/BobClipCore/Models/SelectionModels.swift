import CoreGraphics
import Foundation

/// How a selection event was initiated.
public enum TriggerKind: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case drag
    case multiClick
    case shiftClick
    case hold
    case addressBar
    case manual
    case appleScript
    case urlScheme
}

/// Strategy used to obtain the active selection from the target application.
public enum GrabStrategy: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case accessibility
    case pasteboard
    case keyboardCopy
    case blindKeyboard
}

/// Filtering mode for per-application exclusion/inclusion rules.
public enum AppRuleMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case exclude
    case includeOnly
}

/// Per-application rule overriding whether BobClip activates or which grab strategy it uses.
public struct AppRule: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var bundleIdentifier: String
    public var displayName: String?
    public var mode: AppRuleMode
    public var isEnabled: Bool
    public var grabStrategyOverride: GrabStrategy?

    public init(
        id: UUID = UUID(),
        bundleIdentifier: String,
        displayName: String? = nil,
        mode: AppRuleMode = .exclude,
        isEnabled: Bool = true,
        grabStrategyOverride: GrabStrategy? = nil
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.mode = mode
        self.isEnabled = isEnabled
        self.grabStrategyOverride = grabStrategyOverride
    }
}

/// Domain or URL pattern rule for excluding or including specific websites.
public struct WebsiteRule: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var pattern: String
    public var mode: AppRuleMode
    public var isEnabled: Bool
    public var note: String?

    public init(
        id: UUID = UUID(),
        pattern: String,
        mode: AppRuleMode = .exclude,
        isEnabled: Bool = true,
        note: String? = nil
    ) {
        self.id = id
        self.pattern = pattern
        self.mode = mode
        self.isEnabled = isEnabled
        self.note = note
    }
}

/// Classification of the active system cursor shape used for trigger heuristics.
public enum CursorCategory: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case iBeam
    case arrow
    case pointingHand
    case crosshair
    case openHand
    case closedHand
    case resize
    case unknown
}

/// Sendable, Hashable representation of a 2D point in screen coordinates.
public struct ScreenPoint: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double = 0, y: Double = 0) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        self.x = Double(point.x)
        self.y = Double(point.y)
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

/// Sendable, Hashable representation of a 2D size.
public struct ScreenSize: Codable, Sendable, Equatable, Hashable {
    public var width: Double
    public var height: Double

    public init(width: Double = 0, height: Double = 0) {
        self.width = width
        self.height = height
    }

    public init(_ size: CGSize) {
        self.width = Double(size.width)
        self.height = Double(size.height)
    }

    public var cgSize: CGSize {
        CGSize(width: width, height: height)
    }
}

/// Sendable, Hashable representation of a rectangle in screen coordinates.
public struct ScreenRect: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double = 0, y: Double = 0, width: Double = 0, height: Double = 0) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(_ rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    public var origin: ScreenPoint {
        ScreenPoint(x: x, y: y)
    }

    public var size: ScreenSize {
        ScreenSize(width: width, height: height)
    }
}

/// Keyboard modifier flags captured during selection or key combo actions.
public struct ModifierFlags: OptionSet, Codable, Sendable, Equatable, Hashable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let shift = ModifierFlags(rawValue: 1 << 0)
    public static let control = ModifierFlags(rawValue: 1 << 1)
    public static let option = ModifierFlags(rawValue: 1 << 2)
    public static let command = ModifierFlags(rawValue: 1 << 3)
    public static let capsLock = ModifierFlags(rawValue: 1 << 4)
    public static let function = ModifierFlags(rawValue: 1 << 5)

    public static let standardModifiers: ModifierFlags = [.shift, .control, .option, .command]
}

/// Structured entities extracted from the selected text.
public struct ExtractedData: Codable, Sendable, Equatable, Hashable {
    public var urls: [URL]
    public var nonHttpUrls: [URL]
    public var emails: [String]
    public var paths: [String]
    public var isUrl: Bool

    public init(
        urls: [URL] = [],
        nonHttpUrls: [URL] = [],
        emails: [String] = [],
        paths: [String] = [],
        isUrl: Bool = false
    ) {
        self.urls = urls
        self.nonHttpUrls = nonHttpUrls
        self.emails = emails
        self.paths = paths
        self.isUrl = isUrl
    }

    /// HTTP and HTTPS URLs contained in `urls`.
    public var httpUrls: [URL] {
        urls.filter {
            guard let scheme = $0.scheme?.lowercased() else { return false }
            return scheme == "http" || scheme == "https"
        }
    }

    /// True when the entire selection is a URL whose scheme is HTTP or HTTPS.
    public var isHttpUrl: Bool {
        isUrl && !httpUrls.isEmpty
    }
}

/// Basic measurements of the selected text.
public struct TextStats: Codable, Sendable, Equatable, Hashable {
    public var characterCount: Int
    public var trimmedCharacterCount: Int
    public var wordCount: Int
    public var lineCount: Int
    public var isWhitespaceOnly: Bool
    public var containsNewlines: Bool

    public init(
        characterCount: Int = 0,
        trimmedCharacterCount: Int = 0,
        wordCount: Int = 0,
        lineCount: Int = 0,
        isWhitespaceOnly: Bool = true,
        containsNewlines: Bool = false
    ) {
        self.characterCount = characterCount
        self.trimmedCharacterCount = trimmedCharacterCount
        self.wordCount = wordCount
        self.lineCount = lineCount
        self.isWhitespaceOnly = isWhitespaceOnly
        self.containsNewlines = containsNewlines
    }

    public init(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let whitespaceOnly = !SelectionContext.containsVisibleText(text)
        self.characterCount = text.count
        self.trimmedCharacterCount = whitespaceOnly ? 0 : trimmed.count
        self.isWhitespaceOnly = whitespaceOnly
        self.containsNewlines = text.contains(where: \.isNewline)

        if text.isEmpty {
            self.wordCount = 0
            self.lineCount = 0
        } else {
            var words = 0
            text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { _, _, _, _ in
                words += 1
            }
            self.wordCount = words
            self.lineCount = text.components(separatedBy: .newlines).count
        }
    }
}

/// Active application, browser, cursor, and modifier environment at trigger time.
public struct EnvironmentContext: Codable, Sendable, Equatable, Hashable {
    public var bundleIdentifier: String?
    public var appName: String?
    public var processIdentifier: Int32?
    public var windowTitle: String?
    public var browserURL: URL?
    public var browserPageTitle: String?
    public var isAddressBarFocused: Bool
    public var isEditableField: Bool
    public var isSecureField: Bool
    public var isFullscreen: Bool
    public var cursorCategory: CursorCategory
    public var modifiers: ModifierFlags
    public var mouseLocation: ScreenPoint?
    public var mouseDownLocation: ScreenPoint?
    public var initialCursorCategory: CursorCategory?
    public var clickCount: Int?

    public init(
        bundleIdentifier: String? = nil,
        appName: String? = nil,
        processIdentifier: Int32? = nil,
        windowTitle: String? = nil,
        browserURL: URL? = nil,
        browserPageTitle: String? = nil,
        isAddressBarFocused: Bool = false,
        isEditableField: Bool = false,
        isSecureField: Bool = false,
        isFullscreen: Bool = false,
        cursorCategory: CursorCategory = .unknown,
        modifiers: ModifierFlags = [],
        mouseLocation: ScreenPoint? = nil,
        mouseDownLocation: ScreenPoint? = nil,
        initialCursorCategory: CursorCategory? = nil,
        clickCount: Int? = nil
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.processIdentifier = processIdentifier
        self.windowTitle = windowTitle
        self.browserURL = browserURL
        self.browserPageTitle = browserPageTitle
        self.isAddressBarFocused = isAddressBarFocused
        self.isEditableField = isEditableField
        self.isSecureField = isSecureField
        self.isFullscreen = isFullscreen
        self.cursorCategory = cursorCategory
        self.modifiers = modifiers
        self.mouseLocation = mouseLocation
        self.mouseDownLocation = mouseDownLocation
        self.initialCursorCategory = initialCursorCategory
        self.clickCount = clickCount
    }
}

/// Complete snapshot of a grabbed text selection and its surrounding environment.
public struct SelectionContext: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var text: String
    public var html: String?
    public var rtfData: Data?
    public var trigger: TriggerKind
    public var grabStrategy: GrabStrategy
    public var environment: EnvironmentContext
    public var extracted: ExtractedData
    public var stats: TextStats
    public var selectionBounds: ScreenRect?
    public var anchorPoint: ScreenPoint?
    public var canCopy: Bool
    public var canCut: Bool
    public var canPaste: Bool
    public var hasFormatting: Bool
    public var capturedAt: Date

    public init(
        id: UUID = UUID(),
        text: String,
        html: String? = nil,
        rtfData: Data? = nil,
        trigger: TriggerKind = .manual,
        grabStrategy: GrabStrategy = .accessibility,
        environment: EnvironmentContext = EnvironmentContext(),
        extracted: ExtractedData = ExtractedData(),
        stats: TextStats? = nil,
        selectionBounds: ScreenRect? = nil,
        anchorPoint: ScreenPoint? = nil,
        canCopy: Bool = true,
        canCut: Bool = false,
        canPaste: Bool = false,
        hasFormatting: Bool = false,
        capturedAt: Date = Date()
    ) {
        self.id = id
        self.text = text
        self.html = html
        self.rtfData = rtfData
        self.trigger = trigger
        self.grabStrategy = grabStrategy
        self.environment = environment
        self.extracted = extracted
        self.stats = stats ?? TextStats(text: text)
        self.selectionBounds = selectionBounds
        self.anchorPoint = anchorPoint
        self.canCopy = canCopy
        self.canCut = canCut
        self.canPaste = canPaste
        self.hasFormatting = hasFormatting
        self.capturedAt = capturedAt
    }

    public var isEmpty: Bool {
        text.isEmpty
    }

    public var isEditable: Bool {
        environment.isEditableField || canCut || canPaste
    }
}

public extension SelectionContext {
    /// Scalar set of zero-width format characters and `U+FFFC` (`NSAttachmentCharacter`)
    /// that carry no visible selectable text.
    static let invisibleOrAttachmentScalars: Set<Unicode.Scalar> = [
        "\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}",
        "\u{200E}", "\u{200F}", "\u{2060}", "\u{FEFF}", "\u{FFFC}"
    ]

    /// Unified definition of "has text" (for both selected text and clipboard text):
    /// returns `true` iff `string` contains at least one visible, non-whitespace,
    /// non-control, non-attachment Unicode scalar.
    static func containsVisibleText(_ string: String) -> Bool {
        for scalar in string.unicodeScalars {
            if scalar.properties.isWhitespace
                || CharacterSet.whitespacesAndNewlines.contains(scalar)
                || CharacterSet.controlCharacters.contains(scalar)
                || invisibleOrAttachmentScalars.contains(scalar) {
                continue
            }
            return true
        }
        return false
    }

    /// True when `self.text` contains at least one visible, non-whitespace character.
    var hasVisibleText: Bool {
        Self.containsVisibleText(text)
    }
}

/// Canonical, single-source-of-truth Accessibility role and geometry validation policy for
/// browser address-bar single-clicks across `BobClipEventMonitor`, `InProcessEventMonitorBackend`,
/// and `SystemAccessibilityInspector`.
public enum AddressBarClickPolicy: Sendable {
    /// Horizontal pill-padding tolerance (in points) around the address bar's `AXTextField` frame.
    public static let pillHorizontalPadding: Double = 6.0

    /// Vertical pill-padding tolerance (in points) around the address bar's `AXTextField` frame.
    public static let pillVerticalPadding: Double = 5.0

    /// Maximum stationary pointer movement (in points) permitted for `.addressBar` / `.hold` clicks.
    public static let maximumStationaryMovement: Double = 6.0

    /// Accessibility roles corresponding to non-text chrome where selection/paste triggers are blocked.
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

    /// Interactive blocked control/tab roles that must still block triggers when hit-testing lands
    /// on a presentational child (`AXGroup`, `AXStaticText`) inside the control.
    ///
    /// Deliberately excludes `"AXToolbar"` (which encloses the browser's own address bar and pill)
    /// and `"AXImage"` (leaf role).
    public static let interactiveBlockedAncestorRoles: Set<String> = [
        "AXButton",
        "AXPopUpButton",
        "AXMenuButton",
        "AXRadioButton",
        "AXTab",
        "AXTabGroup",
        "AXCheckBox",
        "AXMenu",
        "AXMenuBar",
        "AXMenuItem",
        "AXDisclosureTriangle",
        "AXIncrementor",
        "AXColorWell",
        "AXSlider",
        "AXScrollBar",
        "AXSplitter",
        "AXGrowArea"
    ]

    /// Standard editable text-input Accessibility roles that terminate blocked-ancestor traversal.
    public static let editableTextControlRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXComboBox",
        "AXSearchField"
    ]

    /// Returns `true` when `role` is an ancestor traversal boundary (editable text control,
    /// `AXWebArea`, `AXWindow`, or `AXApplication`).
    public static func isAncestorTraversalBoundaryRole(_ role: String?) -> Bool {
        guard let role else { return false }
        return editableTextControlRoles.contains(role)
            || role == "AXWebArea"
            || role == "AXWindow"
            || role == "AXApplication"
    }

    /// Returns `true` when an Accessibility element's role and identifier/description/title match
    /// a browser address bar (`AXTextField` / `AXComboBox` labeled with address/location/url).
    public static func isAddressBarElement(
        role: String?,
        identifier: String?,
        description: String?,
        title: String?
    ) -> Bool {
        guard role == "AXTextField" || role == "AXComboBox" else {
            return false
        }
        let id = (identifier ?? "").lowercased()
        let desc = (description ?? "").lowercased()
        let ttl = (title ?? "").lowercased()
        let combined = "\(id) \(desc) \(ttl)"
        return combined.contains("address") || combined.contains("location") || combined.contains("url")
    }

    /// Resolves the effective blocked Accessibility role for a hit-tested leaf element, accounting
    /// for presentational children (`AXGroup` / `AXStaticText`) inside blocked interactive controls
    /// as well as Chromium 159's childless tab-strip overlay `AXGroup` covering a sibling `AXTabGroup`.
    public static func resolveEffectiveBlockedHitRole(
        directRole: String?,
        ancestorRolesBeforeBoundary: [String] = [],
        overlaysTabGroupSibling: Bool = false
    ) -> String? {
        if let directRole, blockedAXRoles.contains(directRole) {
            return directRole
        }
        if overlaysTabGroupSibling {
            return "AXTabGroup"
        }
        for ancestorRole in ancestorRolesBeforeBoundary where interactiveBlockedAncestorRoles.contains(ancestorRole) {
            return ancestorRole
        }
        return nil
    }

    /// Pure geometric and role gate determining whether a single-click at `quartzClickLocation`
    /// (and optional `quartzDownLocation`) genuinely targeted a focused browser address bar.
    public static func isClickTargetValid(
        quartzClickLocation: CGPoint,
        quartzDownLocation: CGPoint? = nil,
        addressBarQuartzFrame: CGRect?,
        effectiveClickBlockedRole: String?,
        effectiveDownBlockedRole: String? = nil,
        hitMatchesOrDescendsFromAddressBar: Bool
    ) -> Bool {
        if let clickRole = effectiveClickBlockedRole, blockedAXRoles.contains(clickRole) {
            return false
        }
        if let downRole = effectiveDownBlockedRole, blockedAXRoles.contains(downRole) {
            return false
        }
        if let frame = addressBarQuartzFrame,
           frame.origin.x.isFinite, frame.origin.y.isFinite,
           frame.size.width.isFinite, frame.size.height.isFinite,
           frame.width > 0, frame.height > 0 {
            let hitBounds = frame.insetBy(
                dx: -CGFloat(pillHorizontalPadding),
                dy: -CGFloat(pillVerticalPadding)
            )
            guard hitBounds.contains(quartzClickLocation) else {
                return false
            }
            if let down = quartzDownLocation, !hitBounds.contains(down) {
                return false
            }
            return true
        }
        if let down = quartzDownLocation,
           hypot(quartzClickLocation.x - down.x, quartzClickLocation.y - down.y) > maximumStationaryMovement {
            return false
        }
        return hitMatchesOrDescendsFromAddressBar
    }
}
