import AppKit
import ApplicationServices
import BobClipCore
import CoreGraphics
import Foundation
import os

/// Menu-bar and selection capabilities detected for the active application.
public struct AccessibilityCapabilities: Sendable, Equatable, Hashable {
    public var canCopy: Bool
    public var canCut: Bool
    public var canPaste: Bool
    public var hasEditCopyMenuItem: Bool
    public var editCopyMenuItemEnabled: Bool

    public init(
        canCopy: Bool = true,
        canCut: Bool = false,
        canPaste: Bool = false,
        hasEditCopyMenuItem: Bool = false,
        editCopyMenuItemEnabled: Bool = false
    ) {
        self.canCopy = canCopy
        self.canCut = canCut
        self.canPaste = canPaste
        self.hasEditCopyMenuItem = hasEditCopyMenuItem
        self.editCopyMenuItemEnabled = editCopyMenuItemEnabled
    }
}

/// Snapshot obtained from inspecting the focused AXUIElement hierarchy.
public struct AccessibilityProbeResult: Sendable, Equatable, Hashable {
    public var selectedText: String?
    public var selectionBounds: ScreenRect?
    public var axRole: String?
    public var axSubrole: String?
    public var isEditable: Bool
    public var isSecure: Bool
    public var isAddressBarFocused: Bool
    public var windowTitle: String?
    public var hasRichAttributes: Bool
    public var hasEnhancedAccessibility: Bool
    public var confirmedEmptySelection: Bool
    public var capabilities: AccessibilityCapabilities

    public init(
        selectedText: String? = nil,
        selectionBounds: ScreenRect? = nil,
        axRole: String? = nil,
        axSubrole: String? = nil,
        isEditable: Bool = false,
        isSecure: Bool = false,
        isAddressBarFocused: Bool = false,
        windowTitle: String? = nil,
        hasRichAttributes: Bool = false,
        hasEnhancedAccessibility: Bool = false,
        confirmedEmptySelection: Bool = false,
        capabilities: AccessibilityCapabilities = AccessibilityCapabilities()
    ) {
        self.selectedText = selectedText
        self.selectionBounds = selectionBounds
        self.axRole = axRole
        self.axSubrole = axSubrole
        self.isEditable = isEditable
        self.isSecure = isSecure
        self.isAddressBarFocused = isAddressBarFocused
        self.windowTitle = windowTitle
        self.hasRichAttributes = hasRichAttributes
        self.hasEnhancedAccessibility = hasEnhancedAccessibility
        self.confirmedEmptySelection = confirmedEmptySelection
        self.capabilities = capabilities
    }
}

/// Abstraction over macOS Accessibility inspection for deterministic unit testing.
public protocol AccessibilityInspecting: Sendable {
    func probeFocusedSelection(
        processIdentifier: Int32?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult

    func probeFocusedSelection(
        processIdentifier: Int32?,
        bundleIdentifier: String?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult

    func probeFocusedSelection(
        processIdentifier: Int32?,
        bundleIdentifier: String?,
        mouseLocation: ScreenPoint?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult

    func probeFocusedSelection(
        processIdentifier: Int32?,
        bundleIdentifier: String?,
        mouseLocation: ScreenPoint?,
        dragStartLocation: ScreenPoint?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult

    func triggerEditCopyMenuItem(processIdentifier: Int32?) async -> Bool
}

public extension AccessibilityInspecting {
    func probeFocusedSelection(
        processIdentifier: Int32?,
        bundleIdentifier: String?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult {
        _ = bundleIdentifier
        return await probeFocusedSelection(
            processIdentifier: processIdentifier,
            timeout: timeout,
            maxDepth: maxDepth,
            maxElementVisits: maxElementVisits
        )
    }

    func probeFocusedSelection(
        processIdentifier: Int32?,
        bundleIdentifier: String?,
        mouseLocation: ScreenPoint?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult {
        _ = mouseLocation
        return await probeFocusedSelection(
            processIdentifier: processIdentifier,
            bundleIdentifier: bundleIdentifier,
            timeout: timeout,
            maxDepth: maxDepth,
            maxElementVisits: maxElementVisits
        )
    }

    func probeFocusedSelection(
        processIdentifier: Int32?,
        bundleIdentifier: String?,
        mouseLocation: ScreenPoint?,
        dragStartLocation: ScreenPoint?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult {
        _ = dragStartLocation
        return await probeFocusedSelection(
            processIdentifier: processIdentifier,
            bundleIdentifier: bundleIdentifier,
            mouseLocation: mouseLocation,
            timeout: timeout,
            maxDepth: maxDepth,
            maxElementVisits: maxElementVisits
        )
    }
}

/// Abstraction over synthetic keyboard event posting (`⌘C`).
public protocol KeyEventPosting: Sendable {
    func postCopyShortcut() async -> Bool
}

/// Live `CGEvent` keyboard shortcut poster.
public struct SystemKeyEventPoster: KeyEventPosting, Sendable {
    public init() {}

    public func postCopyShortcut() async -> Bool {
        guard AXIsProcessTrusted() else { return false }
        // Use `.privateState` so physically held Shift/Option/Control keys (e.g. Shift+Click selection)
        // cannot leak into synthetic Cmd+C and accidentally trigger Cmd+Shift+C (Chrome DevTools).
        guard let source = CGEventSource(stateID: .privateState) ?? CGEventSource(stateID: .hidSystemState) else {
            return false
        }
        let keyCodeC: CGKeyCode = 8 // kVK_ANSI_C
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCodeC, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCodeC, keyDown: false) else {
            return false
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}

/// Live macOS `AXUIElement` accessibility inspector enforcing `0.3s` timeout,
/// depth `5`, and visit limit `100`.
public final class SystemAccessibilityInspector: AccessibilityInspecting, Sendable {
    private enum AXAttr {
        static let focusedApplication = "AXFocusedApplication"
        static let focusedUIElement = "AXFocusedUIElement"
        static let focusedWindow = "AXFocusedWindow"
        static let mainWindow = "AXMainWindow"
        static let role = "AXRole"
        static let subrole = "AXSubrole"
        static let identifier = "AXIdentifier"
        static let title = "AXTitle"
        static let description = "AXDescription"
        static let selectedText = "AXSelectedText"
        static let selectedTextRange = "AXSelectedTextRange"
        static let stringForRange = "AXStringForRange"
        static let boundsForRange = "AXBoundsForRange"
        static let attributedStringForRange = "AXAttributedStringForRange"
        static let selectedTextMarkerRange = "AXSelectedTextMarkerRange"
        static let stringForTextMarkerRange = "AXStringForTextMarkerRange"
        static let attributedStringForTextMarkerRange = "AXAttributedStringForTextMarkerRange"
        static let boundsForTextMarkerRange = "AXBoundsForTextMarkerRange"
        static let value = "AXValue"
        static let parent = "AXParent"
        static let children = "AXChildren"
        static let menuBar = "AXMenuBar"
        static let enabled = "AXEnabled"
        static let cmdChar = "AXMenuItemCmdChar"
        static let cmdModifiers = "AXMenuItemCmdModifiers"
        static let pressAction = "AXPress"
        static let enhancedUserInterface = "AXEnhancedUserInterface"
        static let manualAccessibility = "AXManualAccessibility"
        static let editableAncestor = "AXEditableAncestor"
        static let highestEditableAncestor = "AXHighestEditableAncestor"
        static let domEditable = "AXDOMEditable"
        static let editable = "AXEditable"
        static let position = "AXPosition"
        static let size = "AXSize"
    }

    /// Outcome of attempting Chromium/Electron accessibility activation (`AXManualAccessibility`
    /// followed by `AXEnhancedUserInterface`) when the initial focused-element probe yields no text.
    internal struct EnhancedAccessibilityActivationResult<Payload> {
        let payload: Payload?
        let hasEnhancedUserInterface: Bool
        let activatedAttribute: String?
    }

    private struct FocusedExtraction {
        let element: AXUIElement
        let text: String?
        let range: AXValue?
        let markerRange: CFTypeRef?
        var effectiveRoleOverride: String? = nil
    }

    private static let editMenuTitles: Set<String> = [
        "edit", "编辑", "編輯", "edición", "édition", "bearbeiten", "編集", "편집"
    ]
    private static let copyFallbackTitles: Set<String> = [
        "copy", "拷贝", "复制", "拷貝", "複製", "copiar", "copier", "kopieren", "コピー", "복사하기"
    ]
    private static let cutFallbackTitles: Set<String> = [
        "cut", "剪切", "剪下", "cortar", "couper", "ausschneiden", "カット", "오려두기"
    ]
    private static let pasteFallbackTitles: Set<String> = [
        "paste", "粘贴", "貼上", "pegar", "coller", "einsetzen", "ペースト", "붙여넣기"
    ]

    private let electronBundleCache = OSAllocatedUnfairLock<[String: Bool]>(initialState: [:])
    private let activatedManualAccessibilityPIDs = OSAllocatedUnfairLock<Set<Int32>>(initialState: [])

    public init() {}

    public func probeFocusedSelection(
        processIdentifier: Int32?,
        timeout: TimeInterval = 0.3,
        maxDepth: Int = 5,
        maxElementVisits: Int = 100
    ) async -> AccessibilityProbeResult {
        await probeFocusedSelection(
            processIdentifier: processIdentifier,
            bundleIdentifier: nil,
            mouseLocation: nil,
            timeout: timeout,
            maxDepth: maxDepth,
            maxElementVisits: maxElementVisits
        )
    }

    public func probeFocusedSelection(
        processIdentifier: Int32?,
        bundleIdentifier: String?,
        timeout: TimeInterval = 0.3,
        maxDepth: Int = 5,
        maxElementVisits: Int = 100
    ) async -> AccessibilityProbeResult {
        await probeFocusedSelection(
            processIdentifier: processIdentifier,
            bundleIdentifier: bundleIdentifier,
            mouseLocation: nil,
            timeout: timeout,
            maxDepth: maxDepth,
            maxElementVisits: maxElementVisits
        )
    }

    public func probeFocusedSelection(
        processIdentifier: Int32?,
        bundleIdentifier: String?,
        mouseLocation: ScreenPoint?,
        timeout: TimeInterval = 0.3,
        maxDepth: Int = 5,
        maxElementVisits: Int = 100
    ) async -> AccessibilityProbeResult {
        await probeFocusedSelection(
            processIdentifier: processIdentifier,
            bundleIdentifier: bundleIdentifier,
            mouseLocation: mouseLocation,
            dragStartLocation: nil,
            timeout: timeout,
            maxDepth: maxDepth,
            maxElementVisits: maxElementVisits
        )
    }

    public func probeFocusedSelection(
        processIdentifier: Int32?,
        bundleIdentifier: String?,
        mouseLocation: ScreenPoint?,
        dragStartLocation: ScreenPoint?,
        timeout: TimeInterval = 0.3,
        maxDepth: Int = 5,
        maxElementVisits: Int = 100
    ) async -> AccessibilityProbeResult {
        guard AXIsProcessTrusted() else {
            return AccessibilityProbeResult()
        }

        let appElement: AXUIElement
        var resolvedPID = processIdentifier
        if let pid = processIdentifier {
            appElement = AXUIElementCreateApplication(pid)
        } else {
            let systemWide = AXUIElementCreateSystemWide()
            guard let focusedApp = copyElementAttribute(systemWide, attribute: AXAttr.focusedApplication) else {
                return AccessibilityProbeResult()
            }
            appElement = focusedApp
            var pid: pid_t = 0
            if AXUIElementGetPid(appElement, &pid) == .success, pid > 0 {
                resolvedPID = pid
            }
        }

        let effectiveBundleID = bundleIdentifier
            ?? resolvedPID.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }

        AXUIElementSetMessagingTimeout(appElement, Float(timeout))
        let initialManualAXValue = copyBoolAttribute(appElement, attribute: AXAttr.manualAccessibility)
        let isRuntimeElectron = BuiltInPolicyCatalog.isElectronApp(bundleIdentifier: effectiveBundleID)
            || hasElectronFramework(processIdentifier: resolvedPID, bundleIdentifier: effectiveBundleID)
            || (initialManualAXValue != nil)
        let isEnhancedAXTarget = BuiltInPolicyCatalog.requiresEnhancedAccessibilityActivation(bundleIdentifier: effectiveBundleID)
            || isRuntimeElectron
        // Chromium/Electron AX trees serialize across renderer IPC; allow a modest extra budget
        // on initial activation without blocking native apps.
        let effectiveTimeout = isEnhancedAXTarget ? max(timeout, 0.45) : timeout
        if effectiveTimeout != timeout {
            AXUIElementSetMessagingTimeout(appElement, Float(effectiveTimeout))
        }
        let deadline = CFAbsoluteTimeGetCurrent() + effectiveTimeout

        // Read `AXEnhancedUserInterface` from the target application.
        var hasEnhancedAX = copyBoolAttribute(appElement, attribute: AXAttr.enhancedUserInterface) ?? false

        // 1. Inspect focused UI element (plus its enclosing AXWebArea/ancestors and multi-point hit
        // targets `[mouseLocation, dragStartLocation, midpoint]`) FIRST so menu-heavy apps, Chrome's
        // deep toolbar/tab hierarchy, and out-of-bounds drag releases never starve selection extraction.
        var selectedElement: AXUIElement?
        var selectedEffectiveRoleOverride: String?
        var selectedText: String?
        var selectedRangeValue: AXValue?
        var selectedMarkerRange: CFTypeRef?
        var focusedUIElement: AXUIElement?
        var hitElements: [AXUIElement] = []
        var sawSecureField = false

        let candidatePoints = Self.hitTestCandidatePoints(
            mouseLocation: mouseLocation,
            dragStartLocation: dragStartLocation
        )
        let isSinglePointClick: Bool = {
            guard let end = mouseLocation else { return false }
            guard let start = dragStartLocation else { return true }
            return hypot(end.x - start.x, end.y - start.y) <= 12.0
        }()

        let probeSelectionCandidates: () -> FocusedExtraction? = {
            var fallbackFocused: FocusedExtraction?
            var fallbackRole: String?
            var visitedAncestors: [AXUIElement] = []
            var currentHits: [AXUIElement] = []
            var precheckedFirstHit: (
                element: AXUIElement,
                role: String?,
                extracted: (text: String?, range: AXValue?, markerRange: CFTypeRef?)
            )?
            var isSinglePointBlockedButtonHit = false

            // On single-point clicks (`.multiClick`, `.hold`, `.shiftClick`, `.addressBar`),
            // inspect the element directly under the pointer first so clicking non-text UI chrome
            // (`AXTab`, `AXImage`, `AXDisclosureTriangle`, `AXToolbar`, etc.) never steals a stale
            // selection from `AXFocusedUIElement` or an enclosing `AXWebArea`.
            if isSinglePointClick,
               let clickPoint = mouseLocation,
               CFAbsoluteTimeGetCurrent() < deadline {
                let quartzPt = ScreenCoordinateConverter.appKitToQuartz(point: clickPoint)
                var hitElement: AXUIElement?
                if AXUIElementCopyElementAtPosition(
                    appElement,
                    Float(quartzPt.x),
                    Float(quartzPt.y),
                    &hitElement
                ) == .success, let directHit = hitElement {
                    currentHits.append(directHit)
                    AXUIElementSetMessagingTimeout(directHit, Float(timeout))
                    if self.copyStringAttribute(directHit, attribute: AXAttr.subrole) == "AXSecureTextField" {
                        sawSecureField = true
                    }
                    let directExtracted = self.extractSelectedTextAndRange(from: directHit)
                    if let text = directExtracted.text, !text.isEmpty {
                        hitElements = currentHits
                        return FocusedExtraction(
                            element: directHit,
                            text: text,
                            range: directExtracted.range,
                            markerRange: directExtracted.markerRange
                        )
                    }
                    let rawDirectRole = self.copyStringAttribute(directHit, attribute: AXAttr.role)
                    let resolvedBlockedDirectRole = self.resolveEffectiveBlockedHitRole(
                        for: directHit,
                        quartzPoint: quartzPt,
                        stopAt: nil,
                        deadline: deadline,
                        perElementTimeout: Float(timeout)
                    )
                    let directRole = resolvedBlockedDirectRole ?? rawDirectRole
                    if let directRole, BuiltInPolicyCatalog.blockedAXRoles.contains(directRole) {
                        if directRole != "AXButton" {
                            if let focused = self.copyElementAttribute(appElement, attribute: AXAttr.focusedUIElement) {
                                focusedUIElement = focused
                                if self.copyStringAttribute(focused, attribute: AXAttr.subrole) == "AXSecureTextField" {
                                    sawSecureField = true
                                }
                            }
                            hitElements = currentHits
                            return FocusedExtraction(
                                element: directHit,
                                text: nil,
                                range: directExtracted.range,
                                markerRange: directExtracted.markerRange,
                                effectiveRoleOverride: resolvedBlockedDirectRole
                            )
                        }
                        isSinglePointBlockedButtonHit = true
                    }
                    precheckedFirstHit = (element: directHit, role: directRole, extracted: directExtracted)
                }
            }

            let isPlausibleForDirectHit: (FocusedExtraction) -> Bool = { candidate in
                guard isSinglePointBlockedButtonHit, let clickPoint = mouseLocation else {
                    return true
                }
                var candidateBounds: ScreenRect?
                if let range = candidate.range {
                    candidateBounds = self.extractBounds(element: candidate.element, rangeValue: range)
                }
                if candidateBounds == nil, let markerRange = candidate.markerRange {
                    candidateBounds = self.extractBounds(element: candidate.element, markerRange: markerRange)
                }
                guard let candidateBounds else { return false }
                return candidateBounds.cgRect.insetBy(dx: -24, dy: -24).contains(clickPoint.cgPoint)
            }

            if let focused = self.copyElementAttribute(appElement, attribute: AXAttr.focusedUIElement) {
                focusedUIElement = focused
                AXUIElementSetMessagingTimeout(focused, Float(timeout))
                let focusedRole = self.copyStringAttribute(focused, attribute: AXAttr.role)

                // For single-point triggers (`.hold`, `.shiftClick`, `.multiClick`, `.addressBar`,
                // including double-clicks with up to 12pt pointer jitter), verify `focused` plausibly
                // contains the click point before extracting its selection, so a stale selection in
                // an unfocused-location composer cannot hijack a click elsewhere.
                let focusedPlausiblyContainsPoint: Bool
                if isSinglePointClick, let point = mouseLocation {
                    if currentHits.contains(where: { CFEqual($0, focused) }) {
                        focusedPlausiblyContainsPoint = true
                    } else if let focusedBounds = self.extractElementBounds(from: focused) {
                        if focusedBounds.width <= 8 || focusedBounds.height <= 8 {
                            focusedPlausiblyContainsPoint = self.isPointWithinTinyProxyEditorPane(
                                point,
                                proxyElement: focused,
                                deadline: deadline,
                                perElementTimeout: Float(timeout)
                            )
                        } else {
                            let inset: CGFloat = (
                                focusedRole == "AXWebArea"
                                    || focusedRole == "AXWindow"
                                    || focusedRole == "AXScrollArea"
                            ) ? -32 : -8
                            focusedPlausiblyContainsPoint = focusedBounds.cgRect
                                .insetBy(dx: inset, dy: inset)
                                .contains(point.cgPoint)
                        }
                    } else {
                        focusedPlausiblyContainsPoint = true
                    }
                } else {
                    focusedPlausiblyContainsPoint = true
                }

                if focusedPlausiblyContainsPoint {
                    if self.copyStringAttribute(focused, attribute: AXAttr.subrole) == "AXSecureTextField" {
                        sawSecureField = true
                    }
                    let extracted = self.extractSelectedTextAndRange(from: focused)
                    if let text = extracted.text, !text.isEmpty {
                        let match = FocusedExtraction(
                            element: focused,
                            text: text,
                            range: extracted.range,
                            markerRange: extracted.markerRange
                        )
                        if isPlausibleForDirectHit(match) {
                            if !currentHits.isEmpty {
                                hitElements = currentHits
                            }
                            return match
                        }
                    }
                    fallbackFocused = FocusedExtraction(
                        element: focused,
                        text: nil,
                        range: extracted.range,
                        markerRange: extracted.markerRange
                    )
                    fallbackRole = focusedRole
                    // Walk up AXParent chain (e.g. focused AXLink/AXStaticText/AXGroup inside deep Chrome AXWebArea).
                    if let ancestorMatch = self.extractSelectedTextFromAncestors(
                        startingAt: focused,
                        maxHops: 64,
                        deadline: deadline,
                        perElementTimeout: Float(timeout),
                        visitedAncestors: &visitedAncestors
                    ), isPlausibleForDirectHit(ancestorMatch) {
                        if !currentHits.isEmpty {
                            hitElements = currentHits
                        }
                        return ancestorMatch
                    }
                }
            }

            // O(1) hit-test along `[mouseLocation, dragStartLocation, midpoint]` — jumps straight into
            // Chrome/Electron AXWebArea and recovers when mouseUp drifted beyond text onto margins or
            // floating selection overlays (e.g. `Quote` buttons).
            for (index, point) in candidatePoints.enumerated() {
                guard CFAbsoluteTimeGetCurrent() < deadline else { break }
                let hit: AXUIElement
                let extracted: (text: String?, range: AXValue?, markerRange: CFTypeRef?)
                let hitRole: String?

                if index == 0, let pre = precheckedFirstHit {
                    hit = pre.element
                    extracted = pre.extracted
                    hitRole = pre.role
                } else {
                    let quartzPt = ScreenCoordinateConverter.appKitToQuartz(point: point)
                    var hitElement: AXUIElement?
                    guard AXUIElementCopyElementAtPosition(
                        appElement,
                        Float(quartzPt.x),
                        Float(quartzPt.y),
                        &hitElement
                    ) == .success, let resolvedHit = hitElement else {
                        continue
                    }
                    hit = resolvedHit
                    if !currentHits.contains(where: { CFEqual($0, hit) }) {
                        currentHits.append(hit)
                    }
                    AXUIElementSetMessagingTimeout(hit, Float(timeout))
                    if self.copyStringAttribute(hit, attribute: AXAttr.subrole) == "AXSecureTextField" {
                        sawSecureField = true
                    }
                    extracted = self.extractSelectedTextAndRange(from: hit)
                    if let text = extracted.text, !text.isEmpty {
                        hitElements = currentHits
                        return FocusedExtraction(
                            element: hit,
                            text: text,
                            range: extracted.range,
                            markerRange: extracted.markerRange
                        )
                    }
                    let rawHitRole = self.copyStringAttribute(hit, attribute: AXAttr.role)
                    if isSinglePointClick {
                        let resolvedBlocked = self.resolveEffectiveBlockedHitRole(
                            for: hit,
                            quartzPoint: quartzPt,
                            stopAt: focusedUIElement,
                            deadline: deadline,
                            perElementTimeout: Float(timeout)
                        )
                        hitRole = resolvedBlocked ?? rawHitRole
                    } else {
                        hitRole = rawHitRole
                    }
                }

                if let ancestorMatch = self.extractSelectedTextFromAncestors(
                    startingAt: hit,
                    maxHops: 64,
                    deadline: deadline,
                    perElementTimeout: Float(timeout),
                    visitedAncestors: &visitedAncestors
                ), isPlausibleForDirectHit(ancestorMatch) {
                    hitElements = currentHits
                    return ancestorMatch
                }
                let preferHit = fallbackFocused == nil
                    || (isSinglePointClick
                        ? Self.shouldPreferSinglePointHitFallback(currentFallbackRole: fallbackRole, candidateHitRole: hitRole)
                        : Self.shouldPreferHitFallback(currentFallbackRole: fallbackRole, candidateHitRole: hitRole))
                if preferHit {
                    let roleOverride: String? = (isSinglePointClick && hitRole.map { BuiltInPolicyCatalog.blockedAXRoles.contains($0) } == true)
                        ? hitRole
                        : nil
                    fallbackFocused = FocusedExtraction(
                        element: hit,
                        text: nil,
                        range: extracted.range,
                        markerRange: extracted.markerRange,
                        effectiveRoleOverride: roleOverride
                    )
                    fallbackRole = hitRole
                }
            }

            if !currentHits.isEmpty {
                hitElements = currentHits
            }
            return fallbackFocused
        }

        if let initial = probeSelectionCandidates() {
            selectedElement = initial.element
            selectedEffectiveRoleOverride = initial.effectiveRoleOverride
            selectedText = initial.text
            selectedRangeValue = initial.range
            selectedMarkerRange = initial.markerRange
        }

        let isNonButtonBlockedChromeSingleClick: () -> Bool = {
            guard isSinglePointClick,
                  selectedText == nil || selectedText?.isEmpty == true else {
                return false
            }
            let candidateRole = selectedEffectiveRoleOverride
                ?? selectedElement.flatMap { self.copyStringAttribute($0, attribute: AXAttr.role) }
            guard let candidateRole else { return false }
            return BuiltInPolicyCatalog.blockedAXRoles.contains(candidateRole) && candidateRole != "AXButton"
        }

        // 2. For Chromium/Electron apps whose AX tree stays dormant until activated, enable
        // `AXManualAccessibility` first (preferred, zero VoiceOver animation side effects) and fall
        // back to `AXEnhancedUserInterface`, then re-probe focused + hit-tested AXWebArea within `deadline`.
        if (selectedText == nil || selectedText?.isEmpty == true),
           CFAbsoluteTimeGetCurrent() < deadline {
            let pidAlreadyManualActivated: Bool = resolvedPID.map { pid in
                activatedManualAccessibilityPIDs.withLock { $0.contains(pid) }
            } ?? false
            let activation = await Self.activateEnhancedAccessibilityIfNeeded(
                bundleIdentifier: effectiveBundleID,
                initialSelectedText: selectedText,
                hasEnhancedUserInterface: hasEnhancedAX,
                isElectronAppOverride: isRuntimeElectron,
                readBool: { attr in
                    if attr == AXAttr.manualAccessibility, pidAlreadyManualActivated {
                        return true
                    }
                    return self.copyBoolAttribute(appElement, attribute: attr)
                },
                setBool: { attr, value in
                    let ok = self.setBoolAttribute(appElement, attribute: attr, value: value)
                    if ok, value, attr == AXAttr.manualAccessibility, let pid = resolvedPID {
                        self.activatedManualAccessibilityPIDs.withLock { set in
                            if set.count >= 64 {
                                set.removeAll(keepingCapacity: true)
                            }
                            set.insert(pid)
                        }
                    }
                    return ok
                },
                reprobe: { () -> FocusedExtraction? in
                    guard let updated = probeSelectionCandidates(),
                          let text = updated.text,
                          !text.isEmpty else {
                        return nil
                    }
                    return updated
                },
                retryWait: { attempt in
                    let delaysSeconds: [TimeInterval] = [0.020, 0.035, 0.055]
                    let delay = delaysSeconds[min(attempt, delaysSeconds.count - 1)]
                    let remaining = deadline - CFAbsoluteTimeGetCurrent()
                    guard remaining > delay + 0.010 else {
                        return false
                    }
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    return true
                },
                hasTimeRemaining: {
                    CFAbsoluteTimeGetCurrent() < deadline
                }
            )
            hasEnhancedAX = activation.hasEnhancedUserInterface
            if let recovered = activation.payload {
                selectedElement = recovered.element
                selectedEffectiveRoleOverride = nil
                selectedText = recovered.text
                selectedRangeValue = recovered.range
                selectedMarkerRange = recovered.markerRange
            } else if activation.activatedAttribute != nil,
                      CFAbsoluteTimeGetCurrent() < deadline {
                // Newly activated Chromium/Electron AX tree may now expose focused/hit editable elements
                // even when no text is selected (e.g. first empty-input Hold or Address Bar click).
                if let refreshed = probeSelectionCandidates() {
                    selectedElement = refreshed.element
                    selectedEffectiveRoleOverride = refreshed.effectiveRoleOverride
                    selectedText = refreshed.text
                    selectedRangeValue = refreshed.range
                    selectedMarkerRange = refreshed.markerRange
                }
            } else if isEnhancedAXTarget,
                      activation.activatedAttribute == nil,
                      !isNonButtonBlockedChromeSingleClick(),
                      CFAbsoluteTimeGetCurrent() < deadline {
                // Enhanced AX was already active, but the event monitor can deliver `mouseUp`
                // milliseconds before Chrome's Blink renderer finishes committing double-click
                // word selection over Mojo IPC. Allow up to two short settle retries.
                for settleDelay in [0.025, 0.040] {
                    let remaining = deadline - CFAbsoluteTimeGetCurrent()
                    guard remaining > settleDelay + 0.015 else { break }
                    try? await Task.sleep(nanoseconds: UInt64(settleDelay * 1_000_000_000))
                    if let settled = probeSelectionCandidates(),
                       let text = settled.text,
                       !text.isEmpty {
                        selectedElement = settled.element
                        selectedEffectiveRoleOverride = nil
                        selectedText = text
                        selectedRangeValue = settled.range
                        selectedMarkerRange = settled.markerRange
                        break
                    }
                }
            }
        }

        let confirmDeadline = max(deadline, CFAbsoluteTimeGetCurrent() + min(timeout, 0.12))
        let preBFSConfirmedEmpty: Bool
        if !sawSecureField, (selectedText == nil || selectedText?.isEmpty == true) {
            preBFSConfirmedEmpty = isSelectionConfirmedEmpty(
                primary: selectedElement ?? focusedUIElement,
                focused: focusedUIElement,
                hitElements: hitElements,
                mouseLocation: mouseLocation,
                deadline: confirmDeadline,
                perElementTimeout: Float(timeout)
            )
        } else {
            preBFSConfirmedEmpty = false
        }

        // 3. Bounded breadth-first traversal (pruning toolbar/tab/menu chrome) when focused + hit-test
        // didn't expose selected text directly and the targeted element has not already confirmed an
        // empty selection (preventing stale selections in unfocused panes from being captured).
        if (selectedText == nil || selectedText?.isEmpty == true),
           !preBFSConfirmedEmpty,
           !isNonButtonBlockedChromeSingleClick(),
           CFAbsoluteTimeGetCurrent() < deadline {
            let rootElement = copyElementAttribute(appElement, attribute: AXAttr.focusedWindow)
                ?? copyElementAttribute(appElement, attribute: AXAttr.mainWindow)
                ?? appElement
            let effectiveMaxDepth = isEnhancedAXTarget ? max(maxDepth, 8) : maxDepth

            if let found = searchForSelectedText(
                root: rootElement,
                maxDepth: effectiveMaxDepth,
                maxVisits: maxElementVisits,
                singlePointFilter: isSinglePointClick ? mouseLocation : nil,
                deadline: deadline,
                perElementTimeout: Float(timeout)
            ) {
                selectedElement = found.element
                selectedEffectiveRoleOverride = nil
                selectedText = found.text
                selectedRangeValue = found.range
                selectedMarkerRange = found.markerRange
            }
        }

        let windowTitle = resolveWindowTitle(appElement: appElement)
        let menuDeadline = max(deadline, CFAbsoluteTimeGetCurrent() + min(timeout, 0.2))
        let capabilities = inspectMenuBarCapabilities(appElement: appElement, deadline: menuDeadline)

        let target = selectedElement ?? focusedUIElement
        let rawRole = target.flatMap { copyStringAttribute($0, attribute: AXAttr.role) }
        let role = ((selectedText == nil || selectedText?.isEmpty == true) ? selectedEffectiveRoleOverride : nil) ?? rawRole
        let subrole = target.flatMap { copyStringAttribute($0, attribute: AXAttr.subrole) }
        let isSecure = sawSecureField || (subrole == "AXSecureTextField")
        var hasNonEmptySelection = selectedText.map { !$0.isEmpty } ?? false
        var zeroVisualBoundsCleared = false

        var bounds: ScreenRect?
        var hasRich = false
        if let target, !isSecure {
            if let selectedRangeValue {
                bounds = extractBounds(element: target, rangeValue: selectedRangeValue)
                hasRich = checkRichAttributes(element: target, rangeValue: selectedRangeValue)
            }
            if bounds == nil, let selectedMarkerRange {
                bounds = extractBounds(element: target, markerRange: selectedMarkerRange)
                if isSinglePointClick,
                   hasNonEmptySelection,
                   role == "AXWebArea",
                   bounds == nil,
                   isMarkerRangeZeroVisualBounds(element: target, markerRange: selectedMarkerRange) {
                    selectedText = nil
                    hasNonEmptySelection = false
                    zeroVisualBoundsCleared = true
                }
            }
            if hasNonEmptySelection,
               bounds != nil,
               Self.shouldDiscardProxySelectionBounds(
                   selectionBounds: bounds,
                   targetElementBounds: extractElementBounds(from: target),
                   mouseLocation: mouseLocation,
                   hasNonEmptySelection: hasNonEmptySelection
               ) {
                bounds = nil
            }
        }

        let editDeadline = max(deadline, CFAbsoluteTimeGetCurrent() + min(timeout, 0.15))
        let isEditable = !isSecure && determineAXEditable(
            appElement: appElement,
            selectedElement: selectedElement,
            focusedElement: focusedUIElement,
            hitElements: hitElements,
            candidatePoints: candidatePoints,
            hasDistinctDragStart: candidatePoints.count >= 2 && dragStartLocation != nil,
            isSinglePointClick: isSinglePointClick,
            selectionBounds: bounds,
            hasNonEmptySelection: hasNonEmptySelection,
            mouseLocation: mouseLocation,
            dragStartLocation: dragStartLocation,
            deadline: editDeadline,
            perElementTimeout: Float(timeout)
        )
        let isAddressBar = !isSecure && resolveAddressBarFocused(
            appElement: appElement,
            target: target,
            targetRole: role,
            selectedElement: selectedElement,
            focusedElement: focusedUIElement,
            hitElements: hitElements,
            hasNonEmptySelection: hasNonEmptySelection,
            mouseLocation: mouseLocation,
            dragStartLocation: dragStartLocation,
            isSinglePointClick: isSinglePointClick,
            deadline: editDeadline,
            perElementTimeout: Float(timeout)
        )
        let confirmedEmptySelection = !isSecure && !hasNonEmptySelection && (preBFSConfirmedEmpty || zeroVisualBoundsCleared)

        if target != nil, !isSecure, bounds == nil, !hasNonEmptySelection,
           (isEditable || BuiltInPolicyCatalog.isTerminalApp(bundleIdentifier: effectiveBundleID)) {
            bounds = resolveCollapsedCaretBounds(
                focusedElement: focusedUIElement,
                selectedElement: selectedElement,
                hitElements: hitElements,
                mouseLocation: mouseLocation,
                deadline: max(editDeadline, CFAbsoluteTimeGetCurrent() + 0.08),
                perElementTimeout: Float(timeout)
            )
        }

        return AccessibilityProbeResult(
            selectedText: isSecure ? nil : selectedText,
            selectionBounds: bounds,
            axRole: role,
            axSubrole: subrole,
            isEditable: isEditable,
            isSecure: isSecure,
            isAddressBarFocused: isAddressBar,
            windowTitle: windowTitle,
            hasRichAttributes: hasRich,
            hasEnhancedAccessibility: hasEnhancedAX,
            confirmedEmptySelection: confirmedEmptySelection,
            capabilities: capabilities
        )
    }

    /// Lazily activates Chromium/Electron accessibility (`AXManualAccessibility` preferred,
    /// falling back to `AXEnhancedUserInterface`) ONLY when the target app requires it and
    /// initial AX extraction returned no text. Native macOS apps are never mutated, and Electron
    /// apps that accept `AXManualAccessibility` are not escalated to `AXEnhancedUserInterface`.
    internal static func activateEnhancedAccessibilityIfNeeded<Payload>(
        bundleIdentifier: String?,
        initialSelectedText: String?,
        hasEnhancedUserInterface: Bool,
        maxRetryAttempts: Int = 3,
        isElectronAppOverride: Bool? = nil,
        readBool: (String) -> Bool?,
        setBool: (String, Bool) -> Bool,
        reprobe: () -> Payload?,
        retryWait: (Int) async -> Bool,
        hasTimeRemaining: () -> Bool
    ) async -> EnhancedAccessibilityActivationResult<Payload> {
        if let initialSelectedText, !initialSelectedText.isEmpty {
            return EnhancedAccessibilityActivationResult(
                payload: nil,
                hasEnhancedUserInterface: hasEnhancedUserInterface,
                activatedAttribute: nil
            )
        }

        let isElectron = isElectronAppOverride ?? BuiltInPolicyCatalog.isElectronApp(bundleIdentifier: bundleIdentifier)
        let requiresActivation = isElectron
            || BuiltInPolicyCatalog.requiresEnhancedAccessibilityActivation(bundleIdentifier: bundleIdentifier)
        guard requiresActivation,
              hasTimeRemaining() else {
            return EnhancedAccessibilityActivationResult(
                payload: nil,
                hasEnhancedUserInterface: hasEnhancedUserInterface,
                activatedAttribute: nil
            )
        }

        var enhancedState = hasEnhancedUserInterface
        var newlyActivatedAttribute: String?

        func pollReprobe() async -> Payload? {
            if let immediate = reprobe() {
                return immediate
            }
            let attempts = max(0, maxRetryAttempts)
            for attempt in 0..<attempts {
                guard hasTimeRemaining() else { return nil }
                let didWait = await retryWait(attempt)
                guard didWait, hasTimeRemaining() else { return nil }
                if let recovered = reprobe() {
                    return recovered
                }
            }
            return nil
        }

        // Step 1: Prefer `AXManualAccessibility` (Electron & modern Chromium).
        let manualAlreadyEnabled = readBool(AXAttr.manualAccessibility) == true
        var manualSupported = manualAlreadyEnabled
        if !manualAlreadyEnabled && hasTimeRemaining() {
            if setBool(AXAttr.manualAccessibility, true) {
                manualSupported = true
                newlyActivatedAttribute = AXAttr.manualAccessibility
                if let payload = await pollReprobe() {
                    return EnhancedAccessibilityActivationResult(
                        payload: payload,
                        hasEnhancedUserInterface: enhancedState,
                        activatedAttribute: AXAttr.manualAccessibility
                    )
                }
            }
        }

        // Electron apps with working `AXManualAccessibility` must not be escalated to
        // `AXEnhancedUserInterface` (avoiding VoiceOver / window-animation side effects on empty clicks).
        if isElectron && manualSupported {
            return EnhancedAccessibilityActivationResult(
                payload: nil,
                hasEnhancedUserInterface: enhancedState,
                activatedAttribute: newlyActivatedAttribute
            )
        }

        // Step 2: Fall back to `AXEnhancedUserInterface` (Chromium browsers / legacy Electron).
        let enhancedAlreadyEnabled = enhancedState || (readBool(AXAttr.enhancedUserInterface) == true)
        enhancedState = enhancedAlreadyEnabled
        if !enhancedAlreadyEnabled && hasTimeRemaining() {
            if setBool(AXAttr.enhancedUserInterface, true) {
                enhancedState = true
                newlyActivatedAttribute = AXAttr.enhancedUserInterface
                if let payload = await pollReprobe() {
                    return EnhancedAccessibilityActivationResult(
                        payload: payload,
                        hasEnhancedUserInterface: enhancedState,
                        activatedAttribute: AXAttr.enhancedUserInterface
                    )
                }
            }
        }

        return EnhancedAccessibilityActivationResult(
            payload: nil,
            hasEnhancedUserInterface: enhancedState,
            activatedAttribute: newlyActivatedAttribute
        )
    }

    public func triggerEditCopyMenuItem(processIdentifier: Int32?) async -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let appElement: AXUIElement
        if let pid = processIdentifier {
            appElement = AXUIElementCreateApplication(pid)
        } else {
            let systemWide = AXUIElementCreateSystemWide()
            guard let focusedApp = copyElementAttribute(systemWide, attribute: AXAttr.focusedApplication) else {
                return false
            }
            appElement = focusedApp
        }
        AXUIElementSetMessagingTimeout(appElement, 0.3)
        let items = findEditMenuItems(
            appElement: appElement,
            deadline: CFAbsoluteTimeGetCurrent() + 0.3,
            onlyCopy: true
        )
        guard let copyItem = items.copy else {
            return false
        }
        guard isElementEnabled(copyItem) else { return false }
        return AXUIElementPerformAction(copyItem, AXAttr.pressAction as CFString) == .success
    }

    // MARK: - Private AX Helpers

    private func extractSelectedTextAndRange(
        from element: AXUIElement
    ) -> (text: String?, range: AXValue?, markerRange: CFTypeRef?) {
        let rawRangeValue = copyAXValueAttribute(element, attribute: AXAttr.selectedTextRange)
        let nonEmptyRangeValue: AXValue? = rawRangeValue.flatMap { value in
            var cfRange = CFRange(location: 0, length: 0)
            return (AXValueGetValue(value, .cfRange, &cfRange) && cfRange.length > 0) ? value : nil
        }

        if let direct = copyStringAttribute(element, attribute: AXAttr.selectedText), !direct.isEmpty {
            // Only skip AXSelectedTextMarkerRange when AXSelectedTextRange has a non-empty CFRange;
            // Chromium often returns a zero-length CFRange alongside AXSelectedText on AXWebArea.
            let markerRange = nonEmptyRangeValue == nil
                ? copyRawAttribute(element, attribute: AXAttr.selectedTextMarkerRange)
                : nil
            return (direct, nonEmptyRangeValue, markerRange)
        }

        if let rangeValue = nonEmptyRangeValue {
            var cfRange = CFRange(location: 0, length: 0)
            if AXValueGetValue(rangeValue, .cfRange, &cfRange), cfRange.length > 0 {
                var paramResult: CFTypeRef?
                if AXUIElementCopyParameterizedAttributeValue(
                    element,
                    AXAttr.stringForRange as CFString,
                    rangeValue,
                    &paramResult
                ) == .success, let str = paramResult as? String, !str.isEmpty {
                    return (str, rangeValue, nil)
                }

                if let fullText = copyStringAttribute(element, attribute: AXAttr.value) {
                    let ns = fullText as NSString
                    if cfRange.location >= 0 && cfRange.location + cfRange.length <= ns.length {
                        let slice = ns.substring(with: NSRange(location: cfRange.location, length: cfRange.length))
                        if !slice.isEmpty {
                            return (slice, rangeValue, nil)
                        }
                    }
                }
            }
        }

        // WebKit / Safari / Chromium AXWebArea fallback using AXSelectedTextMarkerRange
        if let markerRange = copyRawAttribute(element, attribute: AXAttr.selectedTextMarkerRange) {
            var paramResult: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                AXAttr.stringForTextMarkerRange as CFString,
                markerRange,
                &paramResult
            ) == .success, let str = paramResult as? String, !str.isEmpty {
                return (str, nonEmptyRangeValue, markerRange)
            }

            var attrResult: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                AXAttr.attributedStringForTextMarkerRange as CFString,
                markerRange,
                &attrResult
            ) == .success, let attrStr = attrResult as? NSAttributedString, !attrStr.string.isEmpty {
                return (attrStr.string, nonEmptyRangeValue, markerRange)
            }
        }

        return (nil, nonEmptyRangeValue, nil)
    }

    internal static let selectionCapableAncestorRoles: Set<String> = [
        "AXWebArea",
        "AXTextArea",
        "AXTextField",
        "AXComboBox",
        "AXStaticText",
        "AXLink",
        "AXHeading"
    ]

    /// Generic, deadline-bounded ancestor walk that traverses deep DOM containers (e.g. 20-50 nested
    /// Chrome `AXGroup` wrappers) without wasting `AXSelectedText*` IPC calls on non-text containers,
    /// probing selection attributes once it reaches a text-capable ancestor such as `AXWebArea`.
    internal static func findSelectionInAncestors<Node, Payload>(
        startingAt start: Node,
        maxHops: Int,
        hasTimeRemaining: () -> Bool,
        parentOf: (Node) -> Node?,
        roleOf: (Node) -> String?,
        extractFrom: (Node) -> Payload?
    ) -> Payload? {
        var current = start
        for _ in 0..<maxHops {
            guard hasTimeRemaining(), let parent = parentOf(current) else {
                return nil
            }
            let role = roleOf(parent)
            if role == "AXApplication" {
                return nil
            }
            if role == nil || role.map({ selectionCapableAncestorRoles.contains($0) }) == true {
                if let match = extractFrom(parent) {
                    return match
                }
            }
            if role == "AXWindow" || role == "AXWebArea" {
                return nil
            }
            current = parent
        }
        return nil
    }

    /// Computes ordered Accessibility hit-test points `[mouseLocation, dragStartLocation, midpoint]`,
    /// omitting duplicate points for clicks/tiny movements and omitting midpoint for short drags.
    internal static func hitTestCandidatePoints(
        mouseLocation: ScreenPoint?,
        dragStartLocation: ScreenPoint?,
        minimumSeparation: Double = 4.0,
        minimumMidpointSpan: Double = 12.0
    ) -> [ScreenPoint] {
        switch (mouseLocation, dragStartLocation) {
        case let (end?, start?):
            var points: [ScreenPoint] = [end]
            let distance = hypot(end.x - start.x, end.y - start.y)
            if distance >= minimumSeparation {
                points.append(start)
            }
            if distance >= minimumMidpointSpan {
                points.append(ScreenPoint(
                    x: (start.x + end.x) / 2.0,
                    y: (start.y + end.y) / 2.0
                ))
            }
            return points
        case let (end?, nil):
            return [end]
        case let (nil, start?):
            return [start]
        case (nil, nil):
            return []
        }
    }

    /// Returns `true` when `candidateHitRole` should replace `currentFallbackRole` as the fallback
    /// probe element: upgrades `nil` or a blocked chrome role (e.g. a floating `AXButton` under
    /// `mouseUp`) to a non-blocked content element hit at `dragStartLocation` or `midpoint`.
    internal static func shouldPreferHitFallback(
        currentFallbackRole: String?,
        candidateHitRole: String?
    ) -> Bool {
        guard let candidateHitRole,
              !BuiltInPolicyCatalog.blockedAXRoles.contains(candidateHitRole) else {
            return false
        }
        guard let currentFallbackRole else {
            return true
        }
        return BuiltInPolicyCatalog.blockedAXRoles.contains(currentFallbackRole)
    }

    /// Single-point click variant of `shouldPreferHitFallback`: when no text was selected on a
    /// stationary click/multi-click and the pointer directly hit a blocked non-text chrome element
    /// (e.g. `AXButton`, `AXImage`, `AXRadioButton`, `AXTab`), prefer that blocked hit role over an
    /// enclosing `AXWebArea` / `AXGroup` / `AXWindow` container so blocked chrome is never masked.
    internal static func shouldPreferSinglePointHitFallback(
        currentFallbackRole: String?,
        candidateHitRole: String?
    ) -> Bool {
        if let candidateHitRole,
           BuiltInPolicyCatalog.blockedAXRoles.contains(candidateHitRole) {
            return true
        }
        return shouldPreferHitFallback(
            currentFallbackRole: currentFallbackRole,
            candidateHitRole: candidateHitRole
        )
    }

    private func extractSelectedTextFromAncestors(
        startingAt element: AXUIElement,
        maxHops: Int,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float,
        visitedAncestors: inout [AXUIElement]
    ) -> FocusedExtraction? {
        var current = element
        for _ in 0..<maxHops {
            guard CFAbsoluteTimeGetCurrent() < deadline,
                  let parent = copyElementAttribute(current, attribute: AXAttr.parent) else {
                return nil
            }
            if visitedAncestors.contains(where: { CFEqual($0, parent) }) {
                return nil
            }
            visitedAncestors.append(parent)
            AXUIElementSetMessagingTimeout(parent, perElementTimeout)
            let role = copyStringAttribute(parent, attribute: AXAttr.role)
            if role == "AXApplication" {
                return nil
            }
            if role == nil || role.map({ Self.selectionCapableAncestorRoles.contains($0) }) == true {
                let extracted = extractSelectedTextAndRange(from: parent)
                if let text = extracted.text, !text.isEmpty {
                    return FocusedExtraction(
                        element: parent,
                        text: text,
                        range: extracted.range,
                        markerRange: extracted.markerRange
                    )
                }
            }
            if role == "AXWindow" || role == "AXWebArea" {
                return nil
            }
            current = parent
        }
        return nil
    }

    private static let nonContentSubtreeRoles: Set<String> = [
        "AXMenuBar",
        "AXMenu",
        "AXToolbar",
        "AXTabGroup",
        "AXScrollBar"
    ]

    private func searchForSelectedText(
        root: AXUIElement,
        maxDepth: Int,
        maxVisits: Int,
        singlePointFilter: ScreenPoint? = nil,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float
    ) -> (element: AXUIElement, text: String, range: AXValue?, markerRange: CFTypeRef?)? {
        var queue: [(element: AXUIElement, depth: Int)] = [(root, 0)]
        var visits = 0
        var head = 0

        while head < queue.count && visits < maxVisits && CFAbsoluteTimeGetCurrent() < deadline {
            let (current, depth) = queue[head]
            head += 1
            visits += 1

            AXUIElementSetMessagingTimeout(current, perElementTimeout)
            let role = copyStringAttribute(current, attribute: AXAttr.role)
            if depth > 0, let role, Self.nonContentSubtreeRoles.contains(role) {
                continue
            }

            if let point = singlePointFilter,
               depth > 0,
               role != "AXWindow",
               role != "AXApplication",
               let elemBounds = extractElementBounds(from: current),
               elemBounds.width > 24 && elemBounds.height > 24,
               !elemBounds.cgRect.insetBy(dx: -32, dy: -32).contains(point.cgPoint) {
                continue
            }

            let extracted = extractSelectedTextAndRange(from: current)
            if let text = extracted.text, !text.isEmpty {
                if let point = singlePointFilter,
                   let elemBounds = extractElementBounds(from: current) {
                    let containsPoint: Bool
                    if elemBounds.width <= 8 || elemBounds.height <= 8 {
                        containsPoint = isPointWithinTinyProxyEditorPane(
                            point,
                            proxyElement: current,
                            deadline: deadline,
                            perElementTimeout: perElementTimeout
                        )
                    } else {
                        containsPoint = elemBounds.cgRect.insetBy(dx: -32, dy: -32).contains(point.cgPoint)
                    }
                    if !containsPoint {
                        continue
                    }
                }
                return (current, text, extracted.range, extracted.markerRange)
            }

            guard depth < maxDepth else { continue }
            for child in copyChildren(current) {
                if queue.count >= maxVisits * 2 { break }
                queue.append((child, depth + 1))
            }
        }

        return nil
    }

    private func extractBounds(element: AXUIElement, rangeValue: AXValue) -> ScreenRect? {
        var cfBounds: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            AXAttr.boundsForRange as CFString,
            rangeValue,
            &cfBounds
        )
        guard status == .success, let boundsRef = cfBounds, CFGetTypeID(boundsRef) == AXValueGetTypeID() else {
            return nil
        }
        let axBounds = unsafeDowncast(boundsRef, to: AXValue.self)
        var rect = CGRect.zero
        guard AXValueGetValue(axBounds, .cgRect, &rect),
              !rect.isEmpty,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite else {
            return nil
        }
        return ScreenCoordinateConverter.quartzToAppKit(rect: rect)
    }

    private func extractBounds(element: AXUIElement, markerRange: CFTypeRef) -> ScreenRect? {
        var cfBounds: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            AXAttr.boundsForTextMarkerRange as CFString,
            markerRange,
            &cfBounds
        )
        guard status == .success, let boundsRef = cfBounds, CFGetTypeID(boundsRef) == AXValueGetTypeID() else {
            return nil
        }
        let axBounds = unsafeDowncast(boundsRef, to: AXValue.self)
        var rect = CGRect.zero
        guard AXValueGetValue(axBounds, .cgRect, &rect),
              !rect.isEmpty,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite else {
            return nil
        }
        return ScreenCoordinateConverter.quartzToAppKit(rect: rect)
    }

    /// Returns `true` when `AXBoundsForTextMarkerRange` explicitly succeeds with a finite `0x0`
    /// rect (meaning the selected DOM range is inside a collapsed/hidden container with zero
    /// visual presence on screen).
    private func isMarkerRangeZeroVisualBounds(element: AXUIElement, markerRange: CFTypeRef) -> Bool {
        var cfBounds: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            AXAttr.boundsForTextMarkerRange as CFString,
            markerRange,
            &cfBounds
        )
        guard status == .success, let boundsRef = cfBounds, CFGetTypeID(boundsRef) == AXValueGetTypeID() else {
            return false
        }
        let axBounds = unsafeDowncast(boundsRef, to: AXValue.self)
        var rect = CGRect.zero
        guard AXValueGetValue(axBounds, .cgRect, &rect),
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite else {
            return false
        }
        return rect.size.width <= 0 && rect.size.height <= 0
    }

    private func checkRichAttributes(element: AXUIElement, rangeValue: AXValue) -> Bool {
        var cfAttributed: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element,
            AXAttr.attributedStringForRange as CFString,
            rangeValue,
            &cfAttributed
        )
        guard status == .success, let attrString = cfAttributed as? NSAttributedString, attrString.length > 0 else {
            return false
        }
        var hasRich = false
        let range = NSRange(location: 0, length: min(attrString.length, 4096))
        attrString.enumerateAttributes(in: range, options: []) { attrs, _, stop in
            if attrs[.link] != nil || attrs[.underlineStyle] != nil || attrs[.strikethroughStyle] != nil {
                hasRich = true
                stop.pointee = true
            } else if let font = attrs[.font] as? NSFont {
                let traits = font.fontDescriptor.symbolicTraits
                if traits.contains(.bold) || traits.contains(.italic) {
                    hasRich = true
                    stop.pointee = true
                }
            }
        }
        return hasRich
    }

    private func inspectMenuBarCapabilities(appElement: AXUIElement, deadline: CFAbsoluteTime) -> AccessibilityCapabilities {
        guard CFAbsoluteTimeGetCurrent() < deadline else {
            return AccessibilityCapabilities()
        }
        let found = findEditMenuItems(appElement: appElement, deadline: deadline, onlyCopy: false)

        let hasCopy = found.copy != nil
        let copyEnabled = found.copy.map(isElementEnabled) ?? true
        let cutEnabled = found.cut.map(isMenuItemExplicitlyEnabled) ?? false
        let pasteEnabled = found.paste.map(isMenuItemExplicitlyEnabled) ?? false

        return AccessibilityCapabilities(
            canCopy: copyEnabled,
            canCut: cutEnabled,
            canPaste: pasteEnabled,
            hasEditCopyMenuItem: hasCopy,
            editCopyMenuItemEnabled: hasCopy && copyEnabled
        )
    }

    /// Single-pass, deadline-bounded menu bar scan prioritizing the Edit menu so Copy/Cut/Paste
    /// are resolved in minimal AX IPC round-trips across all macOS system locales.
    private func findEditMenuItems(
        appElement: AXUIElement,
        deadline: CFAbsoluteTime,
        onlyCopy: Bool
    ) -> (copy: AXUIElement?, cut: AXUIElement?, paste: AXUIElement?) {
        guard CFAbsoluteTimeGetCurrent() < deadline,
              let menuBar = copyElementAttribute(appElement, attribute: AXAttr.menuBar) else {
            return (nil, nil, nil)
        }

        let topItems = copyChildren(menuBar)
        // Prioritize top-level menus titled "Edit" (any supported locale) or standard index 3 (Apple, App, File, Edit).
        var prioritized: [AXUIElement] = []
        var remainder: [AXUIElement] = []
        for (idx, topItem) in topItems.enumerated() {
            let title = copyStringAttribute(topItem, attribute: AXAttr.title)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if (title.map { Self.editMenuTitles.contains($0) } == true) || idx == 3 {
                prioritized.append(topItem)
            } else if idx > 0 { // Skip Apple menu (index 0)
                remainder.append(topItem)
            }
        }

        var copyItem: AXUIElement?
        var cutItem: AXUIElement?
        var pasteItem: AXUIElement?

        for topItem in prioritized + remainder {
            guard CFAbsoluteTimeGetCurrent() < deadline else { break }
            for submenu in copyChildren(topItem) {
                guard CFAbsoluteTimeGetCurrent() < deadline else { break }
                for menuItem in copyChildren(submenu) {
                    if let cmdChar = copyStringAttribute(menuItem, attribute: AXAttr.cmdChar)?.uppercased() {
                        let mods = copyIntAttribute(menuItem, attribute: AXAttr.cmdModifiers) ?? 0
                        if mods == 0 {
                            if copyItem == nil && cmdChar == "C" {
                                copyItem = menuItem
                            } else if !onlyCopy && cutItem == nil && cmdChar == "X" {
                                cutItem = menuItem
                            } else if !onlyCopy && pasteItem == nil && cmdChar == "V" {
                                pasteItem = menuItem
                            }
                        }
                    }

                    if copyItem == nil || (!onlyCopy && (cutItem == nil || pasteItem == nil)) {
                        if let title = copyStringAttribute(menuItem, attribute: AXAttr.title)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .lowercased() {
                            if copyItem == nil && Self.copyFallbackTitles.contains(title) {
                                copyItem = menuItem
                            } else if !onlyCopy && cutItem == nil && Self.cutFallbackTitles.contains(title) {
                                cutItem = menuItem
                            } else if !onlyCopy && pasteItem == nil && Self.pasteFallbackTitles.contains(title) {
                                pasteItem = menuItem
                            }
                        }
                    }

                    if onlyCopy && copyItem != nil {
                        return (copyItem, nil, nil)
                    }
                    if !onlyCopy && copyItem != nil && cutItem != nil && pasteItem != nil {
                        return (copyItem, cutItem, pasteItem)
                    }
                }
            }
        }

        return (copyItem, cutItem, pasteItem)
    }

    private func copyRawAttribute(_ element: AXUIElement, attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private func resolveWindowTitle(appElement: AXUIElement) -> String? {
        if let focusedWindow = copyElementAttribute(appElement, attribute: AXAttr.focusedWindow),
           let title = copyStringAttribute(focusedWindow, attribute: AXAttr.title) {
            return title
        }
        if let mainWindow = copyElementAttribute(appElement, attribute: AXAttr.mainWindow),
           let title = copyStringAttribute(mainWindow, attribute: AXAttr.title) {
            return title
        }
        return nil
    }

    private static let editableTextControlRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXComboBox",
        "AXSearchField"
    ]

    internal struct AXElementEditabilitySnapshot: Sendable, Equatable {
        let role: String?
        let subrole: String?
        let isEnabled: Bool?
        let axEditable: Bool?
        let axDOMEditable: Bool?
        let hasValidEditableAncestor: Bool
        let isValueSettable: Bool?
        let isSelectedTextSettable: Bool?
    }

    internal struct AXTargetEditabilityInput: Sendable, Equatable {
        let hasNonEmptySelection: Bool
        let selectedElementEditable: Bool
        let selectionBoundsHitEditable: Bool?
        let pointerHitEditabilities: [Bool]
        let dragStartHitEditable: Bool?
        let focusedEditable: Bool
        let focusedEqualsSelected: Bool
        let focusedHasConfirmedEmptySelection: Bool
        let focusedBoundsIntersectsSelectionBounds: Bool?
        let focusedMatchesAnyPointerHit: Bool
        let candidatePointsEmpty: Bool
        let focusedContainsMouseLocation: Bool
        var focusedExcludesMouseLocation: Bool = false
        let focusedIsTinyProxyWithNonBlockedHit: Bool
    }

    /// Pure single-node editability evaluation. Strictly requires explicit AX editability
    /// metadata (`AXEditable`, `AXDOMEditable`, valid `AXEditableAncestor`/`AXHighestEditableAncestor`)
    /// or a standard editable text control role (`AXTextField`/`AXTextArea`/`AXComboBox`/`AXSearchField`)
    /// with settable `AXValue` / `AXSelectedText`. Never treats arbitrary `AXGroup` / `AXScrollArea`
    /// containers as editable merely because Chromium/Electron Views reports `AXValue` as settable.
    internal static func evaluateDirectEditability(_ snapshot: AXElementEditabilitySnapshot) -> Bool {
        if snapshot.subrole == "AXSecureTextField" {
            return false
        }
        if snapshot.isEnabled == false {
            return false
        }
        if let role = snapshot.role, BuiltInPolicyCatalog.blockedAXRoles.contains(role) {
            return false
        }
        if snapshot.axEditable == false || snapshot.axDOMEditable == false {
            return false
        }
        if snapshot.axEditable == true || snapshot.axDOMEditable == true {
            return true
        }
        if snapshot.hasValidEditableAncestor {
            return true
        }
        if let role = snapshot.role, editableTextControlRoles.contains(role) {
            if let isValueSettable = snapshot.isValueSettable {
                return isValueSettable
            }
            if let isSelectedTextSettable = snapshot.isSelectedTextSettable {
                return isSelectedTextSettable
            }
            return false
        }
        return false
    }

    /// Pure target-level editability evaluation combining direct selected-element editability,
    /// `selectionBounds` hit-test measurement, drag-start / pointer hit-test results, and
    /// validated `focusedElement` fallbacks.
    internal static func evaluateTargetEditability(_ input: AXTargetEditabilityInput) -> Bool {
        if input.hasNonEmptySelection {
            if input.selectedElementEditable {
                return true
            }
            if let selectionBoundsHitEditable = input.selectionBoundsHitEditable {
                return selectionBoundsHitEditable
            }
            if let dragStartHitEditable = input.dragStartHitEditable {
                return dragStartHitEditable
            }
            if input.pointerHitEditabilities.contains(true) {
                return true
            }
            if input.focusedEditable,
               !input.focusedHasConfirmedEmptySelection,
               input.focusedBoundsIntersectsSelectionBounds != false {
                let focusedMatchesSelection =
                    input.focusedEqualsSelected
                    || input.focusedMatchesAnyPointerHit
                    || (input.candidatePointsEmpty && input.pointerHitEditabilities.isEmpty)
                if focusedMatchesSelection {
                    return true
                }
            }
            return false
        }

        // Empty selection: verify pointer hit or focused editable target (with proxy-input support
        // for editors like Monaco/CodeMirror whose hidden textarea has tiny bounds).
        if input.pointerHitEditabilities.contains(true) {
            return true
        }
        guard input.focusedEditable else {
            return false
        }
        if input.candidatePointsEmpty || (input.pointerHitEditabilities.isEmpty && !input.focusedExcludesMouseLocation) {
            return true
        }
        if input.focusedMatchesAnyPointerHit {
            return true
        }
        if input.focusedContainsMouseLocation {
            return true
        }
        if input.focusedIsTinyProxyWithNonBlockedHit {
            return true
        }
        return false
    }

    /// Evaluates whether the targeted Accessibility element(s) represent an editable input control
    /// (native text field/area, web `<input>`/`<textarea>`/`contenteditable`, or editor proxy),
    /// strictly without trusting unvalidated macOS Edit menu item `AXEnabled` state.
    private func determineAXEditable(
        appElement: AXUIElement,
        selectedElement: AXUIElement?,
        focusedElement: AXUIElement?,
        hitElements: [AXUIElement],
        candidatePoints: [ScreenPoint],
        hasDistinctDragStart: Bool,
        isSinglePointClick: Bool,
        selectionBounds: ScreenRect?,
        hasNonEmptySelection: Bool,
        mouseLocation: ScreenPoint?,
        dragStartLocation: ScreenPoint?,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float
    ) -> Bool {
        if hasNonEmptySelection {
            let selectedEditable: Bool = selectedElement.map {
                isElementOrAncestorEditable($0, deadline: deadline, perElementTimeout: perElementTimeout)
            } ?? false
            if selectedEditable {
                return true
            }

            // Selection came from a non-editable container (e.g. Chromium/Electron/WebKit AXWebArea).
            // Hit-test the actual selection rectangle first when available; also ensure pointer
            // candidate points (especially dragStartLocation) are probed even when
            // `probeSelectionCandidates()` returned early via focused-element ancestor traversal.
            let selectionBoundsHitEditable = hitTestSelectionBoundsEditable(
                appElement: appElement,
                selectionBounds: selectionBounds,
                deadline: deadline,
                perElementTimeout: perElementTimeout
            )

            var resolvedHits = hitElements
            var dragStartHitElement: AXUIElement?
            if selectionBoundsHitEditable == nil && !candidatePoints.isEmpty {
                if resolvedHits.isEmpty {
                    for (idx, point) in candidatePoints.enumerated() {
                        guard CFAbsoluteTimeGetCurrent() < deadline else { break }
                        if let hit = hitTestPoint(appElement: appElement, point: point, perElementTimeout: perElementTimeout) {
                            if idx == 1 && hasDistinctDragStart {
                                dragStartHitElement = hit
                            }
                            if !resolvedHits.contains(where: { CFEqual($0, hit) }) {
                                resolvedHits.append(hit)
                            }
                        }
                    }
                } else if hasDistinctDragStart, candidatePoints.count >= 2, CFAbsoluteTimeGetCurrent() < deadline {
                    if let startHit = hitTestPoint(appElement: appElement, point: candidatePoints[1], perElementTimeout: perElementTimeout) {
                        dragStartHitElement = startHit
                        if !resolvedHits.contains(where: { CFEqual($0, startHit) }) {
                            resolvedHits.append(startHit)
                        }
                    }
                }
            }

            let dragStartHitEditable: Bool? = dragStartHitElement.map {
                isElementOrAncestorEditable($0, deadline: deadline, perElementTimeout: perElementTimeout)
            }

            var pointerHitEditabilities: [Bool] = []
            if selectionBoundsHitEditable == nil && dragStartHitEditable == nil {
                for hit in resolvedHits {
                    guard CFAbsoluteTimeGetCurrent() < deadline else { break }
                    pointerHitEditabilities.append(
                        isElementOrAncestorEditable(hit, deadline: deadline, perElementTimeout: perElementTimeout)
                    )
                }
            }

            let focusedEditable: Bool
            let focusedEqualsSelected: Bool
            let focusedHasConfirmedEmptySelection: Bool
            let focusedBoundsIntersectsSelectionBounds: Bool?
            let focusedMatchesAnyPointerHit: Bool
            if let focusedElement,
               selectionBoundsHitEditable == nil,
               dragStartHitEditable == nil,
               !pointerHitEditabilities.contains(true),
               CFAbsoluteTimeGetCurrent() < deadline {
                focusedEditable = isElementOrAncestorEditable(
                    focusedElement,
                    deadline: deadline,
                    perElementTimeout: perElementTimeout
                )
                focusedEqualsSelected = selectedElement.map { CFEqual($0, focusedElement) } ?? false
                focusedHasConfirmedEmptySelection = isElementSelectionConfirmedEmpty(focusedElement)
                if let selectionBounds,
                   let focusedBounds = extractElementBounds(from: focusedElement),
                   focusedBounds.width > 8,
                   focusedBounds.height > 8 {
                    focusedBoundsIntersectsSelectionBounds = focusedBounds.cgRect
                        .insetBy(dx: -8, dy: -8)
                        .intersects(selectionBounds.cgRect)
                } else {
                    focusedBoundsIntersectsSelectionBounds = nil
                }
                focusedMatchesAnyPointerHit = resolvedHits.contains {
                    CFEqual($0, focusedElement) || isAncestor(focusedElement, of: $0, deadline: deadline)
                }
            } else {
                focusedEditable = false
                focusedEqualsSelected = false
                focusedHasConfirmedEmptySelection = false
                focusedBoundsIntersectsSelectionBounds = nil
                focusedMatchesAnyPointerHit = false
            }

            return Self.evaluateTargetEditability(
                AXTargetEditabilityInput(
                    hasNonEmptySelection: true,
                    selectedElementEditable: false,
                    selectionBoundsHitEditable: selectionBoundsHitEditable,
                    pointerHitEditabilities: pointerHitEditabilities,
                    dragStartHitEditable: dragStartHitEditable,
                    focusedEditable: focusedEditable,
                    focusedEqualsSelected: focusedEqualsSelected,
                    focusedHasConfirmedEmptySelection: focusedHasConfirmedEmptySelection,
                    focusedBoundsIntersectsSelectionBounds: focusedBoundsIntersectsSelectionBounds,
                    focusedMatchesAnyPointerHit: focusedMatchesAnyPointerHit,
                    candidatePointsEmpty: candidatePoints.isEmpty,
                    focusedContainsMouseLocation: false,
                    focusedIsTinyProxyWithNonBlockedHit: false
                )
            )
        }

        // Empty selection / AX-miss fallback path:
        // If this is a drag with a distinct start point (and AX missed selectedText, falling back
        // to pasteboard/Cmd+C), check drag-start editability so dragging from read-only text and
        // releasing over an input box cannot falsely mark the selection editable.
        if hasDistinctDragStart, candidatePoints.count >= 2, CFAbsoluteTimeGetCurrent() < deadline,
           let startHit = hitTestPoint(appElement: appElement, point: candidatePoints[1], perElementTimeout: perElementTimeout) {
            if isElementOrAncestorEditable(startHit, deadline: deadline, perElementTimeout: perElementTimeout) {
                return true
            }
            // Only fall through to tiny proxy editor check (e.g. Monaco/CodeMirror hidden textarea)
            // when drag started over a non-blocked element inside the proxy's enclosing editor pane;
            // never let a regular visible composer or an adjacent editor pane trigger editability.
            if let focusedElement,
               isElementOrAncestorEditable(focusedElement, deadline: deadline, perElementTimeout: perElementTimeout),
               let focusedBounds = extractElementBounds(from: focusedElement),
               (focusedBounds.width <= 8 || focusedBounds.height <= 8),
               isPointWithinTinyProxyEditorPane(
                   candidatePoints[1],
                   proxyElement: focusedElement,
                   deadline: deadline,
                   perElementTimeout: perElementTimeout
               ) {
                let startRole = copyStringAttribute(startHit, attribute: AXAttr.role)
                if startRole.map({ !BuiltInPolicyCatalog.blockedAXRoles.contains($0) }) != false {
                    return true
                }
            }
            return false
        }

        var pointerHitEditabilities: [Bool] = []
        for hit in hitElements {
            guard CFAbsoluteTimeGetCurrent() < deadline else { break }
            let editable = isElementOrAncestorEditable(hit, deadline: deadline, perElementTimeout: perElementTimeout)
            pointerHitEditabilities.append(editable)
            if editable {
                return true
            }
        }
        guard let focusedElement, CFAbsoluteTimeGetCurrent() < deadline else {
            return false
        }
        let focusedEditable = isElementOrAncestorEditable(
            focusedElement,
            deadline: deadline,
            perElementTimeout: perElementTimeout
        )
        guard focusedEditable else {
            return false
        }
        let focusedMatchesAnyPointerHit = hitElements.contains {
            CFEqual($0, focusedElement) || isAncestor(focusedElement, of: $0, deadline: deadline)
        }
        var focusedContainsMouseLocation = false
        var focusedExcludesMouseLocation = false
        var focusedIsTinyProxyWithNonBlockedHit = false
        let clickQuartzPt = mouseLocation.map { ScreenCoordinateConverter.appKitToQuartz(point: $0) }
        let primaryHitBlockedRole = hitElements.first.flatMap { firstHit in
            resolveEffectiveBlockedHitRole(
                for: firstHit,
                quartzPoint: clickQuartzPt,
                stopAt: focusedElement,
                deadline: deadline,
                perElementTimeout: perElementTimeout
            )
        }
        var hasBlockedPrimaryHit = primaryHitBlockedRole.map { BuiltInPolicyCatalog.blockedAXRoles.contains($0) } ?? false
        if !hasBlockedPrimaryHit,
           isSinglePointClick,
           let clickPt = mouseLocation,
           let startPt = dragStartLocation,
           hypot(clickPt.x - startPt.x, clickPt.y - startPt.y) >= 1.0,
           CFAbsoluteTimeGetCurrent() < deadline,
           let downHit = hitTestPoint(appElement: appElement, point: startPt, perElementTimeout: perElementTimeout) {
            let downQuartzPt = ScreenCoordinateConverter.appKitToQuartz(point: startPt)
            if let downBlockedRole = resolveEffectiveBlockedHitRole(
                for: downHit,
                quartzPoint: downQuartzPt,
                stopAt: focusedElement,
                deadline: deadline,
                perElementTimeout: perElementTimeout
            ), BuiltInPolicyCatalog.blockedAXRoles.contains(downBlockedRole) {
                hasBlockedPrimaryHit = true
            }
        }
        if !candidatePoints.isEmpty, !focusedMatchesAnyPointerHit {
            if let bounds = extractElementBounds(from: focusedElement) {
                let hitRect = bounds.cgRect.insetBy(
                    dx: -CGFloat(AddressBarClickPolicy.pillHorizontalPadding),
                    dy: -CGFloat(AddressBarClickPolicy.pillVerticalPadding)
                )
                let startInsideOrAbsent = !isSinglePointClick
                    || dragStartLocation.map { hitRect.contains($0.cgPoint) } != false
                if let mouseLocation,
                   hitRect.contains(mouseLocation.cgPoint) {
                    if !hasBlockedPrimaryHit && startInsideOrAbsent {
                        focusedContainsMouseLocation = true
                    } else {
                        focusedExcludesMouseLocation = true
                    }
                } else if bounds.width <= 8 || bounds.height <= 8 {
                    if isPointWithinTinyProxyEditorPane(
                        mouseLocation,
                        proxyElement: focusedElement,
                        deadline: deadline,
                        perElementTimeout: perElementTimeout
                    ) {
                        if !hasBlockedPrimaryHit {
                            focusedIsTinyProxyWithNonBlockedHit = true
                        } else {
                            focusedExcludesMouseLocation = true
                        }
                    } else {
                        focusedExcludesMouseLocation = true
                    }
                } else if mouseLocation != nil {
                    focusedExcludesMouseLocation = true
                }
            } else if mouseLocation != nil {
                focusedExcludesMouseLocation = true
            }
        }
        return Self.evaluateTargetEditability(
            AXTargetEditabilityInput(
                hasNonEmptySelection: false,
                selectedElementEditable: false,
                selectionBoundsHitEditable: nil,
                pointerHitEditabilities: pointerHitEditabilities,
                dragStartHitEditable: nil,
                focusedEditable: true,
                focusedEqualsSelected: false,
                focusedHasConfirmedEmptySelection: false,
                focusedBoundsIntersectsSelectionBounds: nil,
                focusedMatchesAnyPointerHit: focusedMatchesAnyPointerHit,
                candidatePointsEmpty: candidatePoints.isEmpty,
                focusedContainsMouseLocation: focusedContainsMouseLocation,
                focusedExcludesMouseLocation: focusedExcludesMouseLocation,
                focusedIsTinyProxyWithNonBlockedHit: focusedIsTinyProxyWithNonBlockedHit
            )
        )
    }

    private func isPointWithinTinyProxyEditorPane(
        _ point: ScreenPoint?,
        proxyElement: AXUIElement,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float
    ) -> Bool {
        guard let point else { return true }
        var current = proxyElement
        for _ in 0..<8 {
            guard CFAbsoluteTimeGetCurrent() < deadline,
                  let parent = copyElementAttribute(current, attribute: AXAttr.parent) else {
                break
            }
            AXUIElementSetMessagingTimeout(parent, perElementTimeout)
            let parentRole = copyStringAttribute(parent, attribute: AXAttr.role)
            if parentRole == "AXApplication" {
                break
            }
            if let ancestorBounds = extractElementBounds(from: parent),
               ancestorBounds.width > 24 && ancestorBounds.height > 24 {
                return ancestorBounds.cgRect.insetBy(dx: -8, dy: -8).contains(point.cgPoint)
            }
            if parentRole == "AXWebArea" || parentRole == "AXWindow" {
                break
            }
            current = parent
        }
        return true
    }

    private func hitTestPoint(
        appElement: AXUIElement,
        point: ScreenPoint,
        perElementTimeout: Float
    ) -> AXUIElement? {
        let quartzPt = ScreenCoordinateConverter.appKitToQuartz(point: point)
        var hitElement: AXUIElement?
        guard AXUIElementCopyElementAtPosition(
            appElement,
            Float(quartzPt.x),
            Float(quartzPt.y),
            &hitElement
        ) == .success, let hit = hitElement else {
            return nil
        }
        AXUIElementSetMessagingTimeout(hit, perElementTimeout)
        return hit
    }

    private func hitTestSelectionBoundsEditable(
        appElement: AXUIElement,
        selectionBounds: ScreenRect?,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float
    ) -> Bool? {
        guard let bounds = selectionBounds,
              bounds.width > 0,
              bounds.height > 0,
              CFAbsoluteTimeGetCurrent() < deadline else {
            return nil
        }
        let centerPoint = ScreenPoint(
            x: bounds.x + bounds.width / 2.0,
            y: bounds.y + bounds.height / 2.0
        )
        let topLeftInsetPoint = ScreenPoint(
            x: bounds.x + min(8.0, bounds.width / 2.0),
            y: bounds.y + bounds.height - min(8.0, bounds.height / 2.0)
        )
        let probePoints = [centerPoint, topLeftInsetPoint]
        var fallbackHit: AXUIElement?
        for point in probePoints {
            guard CFAbsoluteTimeGetCurrent() < deadline else { break }
            guard let hit = hitTestPoint(appElement: appElement, point: point, perElementTimeout: perElementTimeout) else {
                continue
            }
            let hitRole = copyStringAttribute(hit, attribute: AXAttr.role)
            if let hitRole, BuiltInPolicyCatalog.blockedAXRoles.contains(hitRole) {
                if fallbackHit == nil {
                    fallbackHit = hit
                }
                continue
            }
            return isElementOrAncestorEditable(hit, deadline: deadline, perElementTimeout: perElementTimeout)
        }
        if let fallbackHit {
            return isElementOrAncestorEditable(fallbackHit, deadline: deadline, perElementTimeout: perElementTimeout)
        }
        return nil
    }

    internal static func bundleContainsElectronFramework(at bundleURL: URL) -> Bool {
        let electronFrameworkPath = bundleURL
            .appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
            .path
        return FileManager.default.fileExists(atPath: electronFrameworkPath)
    }

    private func hasElectronFramework(processIdentifier: Int32?, bundleIdentifier: String?) -> Bool {
        guard let pid = processIdentifier else { return false }
        let cacheKey = bundleIdentifier?.lowercased() ?? "pid:\(pid)"
        if let cached = electronBundleCache.withLock({ $0[cacheKey] }) {
            return cached
        }
        let detected = NSRunningApplication(processIdentifier: pid)?.bundleURL
            .map { Self.bundleContainsElectronFramework(at: $0) } ?? false
        electronBundleCache.withLock { cache in
            if cache.count >= 128 {
                cache.removeAll(keepingCapacity: true)
            }
            cache[cacheKey] = detected
        }
        return detected
    }

    private func isElementDirectlyEditable(
        _ element: AXUIElement,
        role: String?,
        subrole: String?
    ) -> Bool {
        if subrole == "AXSecureTextField" {
            return false
        }
        let isEnabled = copyBoolAttribute(element, attribute: AXAttr.enabled)
        if isEnabled == false {
            return false
        }
        if let role, BuiltInPolicyCatalog.blockedAXRoles.contains(role) {
            return false
        }
        let axEditable = copyBoolAttribute(element, attribute: AXAttr.editable)
        let axDOMEditable = copyBoolAttribute(element, attribute: AXAttr.domEditable)
        if axEditable == false || axDOMEditable == false {
            return false
        }
        if axEditable == true || axDOMEditable == true {
            return true
        }
        let editableAncestor = copyElementAttribute(element, attribute: AXAttr.editableAncestor)
            ?? copyElementAttribute(element, attribute: AXAttr.highestEditableAncestor)
        let hasValidEditableAncestor: Bool = editableAncestor.map { ancestor in
            copyStringAttribute(ancestor, attribute: AXAttr.subrole) != "AXSecureTextField"
                && copyBoolAttribute(ancestor, attribute: AXAttr.enabled) != false
        } ?? false
        if hasValidEditableAncestor {
            return true
        }
        var isValueSettable: Bool?
        var isSelectedTextSettable: Bool?
        if let role, Self.editableTextControlRoles.contains(role) {
            var settable = DarwinBoolean(false)
            if AXUIElementIsAttributeSettable(element, AXAttr.value as CFString, &settable) == .success {
                isValueSettable = settable.boolValue
            } else {
                var selectedSettable = DarwinBoolean(false)
                if AXUIElementIsAttributeSettable(element, AXAttr.selectedText as CFString, &selectedSettable) == .success {
                    isSelectedTextSettable = selectedSettable.boolValue
                }
            }
        }
        return Self.evaluateDirectEditability(
            AXElementEditabilitySnapshot(
                role: role,
                subrole: subrole,
                isEnabled: isEnabled,
                axEditable: axEditable,
                axDOMEditable: axDOMEditable,
                hasValidEditableAncestor: hasValidEditableAncestor,
                isValueSettable: isValueSettable,
                isSelectedTextSettable: isSelectedTextSettable
            )
        )
    }

    private func isElementOrAncestorEditable(
        _ start: AXUIElement,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float
    ) -> Bool {
        AXUIElementSetMessagingTimeout(start, perElementTimeout)
        let startRole = copyStringAttribute(start, attribute: AXAttr.role)
        let startSubrole = copyStringAttribute(start, attribute: AXAttr.subrole)
        if isElementDirectlyEditable(start, role: startRole, subrole: startSubrole) {
            return true
        }
        if startRole == "AXWindow" || startRole == "AXApplication" || startRole == "AXWebArea" {
            return false
        }

        var current = start
        for _ in 0..<16 {
            guard CFAbsoluteTimeGetCurrent() < deadline,
                  let parent = copyElementAttribute(current, attribute: AXAttr.parent) else {
                return false
            }
            AXUIElementSetMessagingTimeout(parent, perElementTimeout)
            let parentRole = copyStringAttribute(parent, attribute: AXAttr.role)
            if parentRole == "AXApplication" || parentRole == "AXWindow" {
                return false
            }
            let parentSubrole = copyStringAttribute(parent, attribute: AXAttr.subrole)
            if isElementDirectlyEditable(parent, role: parentRole, subrole: parentSubrole) {
                return true
            }
            if parentRole == "AXWebArea" {
                return false
            }
            current = parent
        }
        return false
    }

    private func isAncestor(
        _ candidateAncestor: AXUIElement,
        of descendant: AXUIElement,
        deadline: CFAbsoluteTime,
        maxHops: Int = 24
    ) -> Bool {
        var current = descendant
        for _ in 0..<maxHops {
            guard CFAbsoluteTimeGetCurrent() < deadline,
                  let parent = copyElementAttribute(current, attribute: AXAttr.parent) else {
                return false
            }
            if CFEqual(parent, candidateAncestor) {
                return true
            }
            let role = copyStringAttribute(parent, attribute: AXAttr.role)
            if role == "AXWindow" || role == "AXApplication" {
                return false
            }
            current = parent
        }
        return false
    }

    internal struct AXEmptySelectionSnapshot: Sendable, Equatable {
        let role: String?
        let selectedRangeLength: Int?
        let hasMarkerRange: Bool
        let markerRangeConfirmedEmpty: Bool
        let markerRangeExplicitlyNoValue: Bool
        let selectedText: String?
        let value: String?
        let isExplicitlyEditable: Bool

        init(
            role: String?,
            selectedRangeLength: Int?,
            hasMarkerRange: Bool,
            markerRangeConfirmedEmpty: Bool,
            markerRangeExplicitlyNoValue: Bool = false,
            selectedText: String?,
            value: String?,
            isExplicitlyEditable: Bool
        ) {
            self.role = role
            self.selectedRangeLength = selectedRangeLength
            self.hasMarkerRange = hasMarkerRange
            self.markerRangeConfirmedEmpty = markerRangeConfirmedEmpty
            self.markerRangeExplicitlyNoValue = markerRangeExplicitlyNoValue
            self.selectedText = selectedText
            self.value = value
            self.isExplicitlyEditable = isExplicitlyEditable
        }
    }

    /// Pure single-node empty-selection check covering native `AXTextField`/`AXTextArea`,
    /// WebKit/Chromium/Electron `AXWebArea`, and `contenteditable` controls.
    internal static func evaluateElementSelectionConfirmedEmpty(_ snapshot: AXEmptySelectionSnapshot) -> Bool {
        if let selectedText = snapshot.selectedText, !selectedText.isEmpty {
            return false
        }
        if let selectedRangeLength = snapshot.selectedRangeLength, selectedRangeLength > 0 {
            return false
        }
        if snapshot.selectedRangeLength == 0 {
            if snapshot.role != "AXWebArea"
                || !snapshot.hasMarkerRange
                || snapshot.markerRangeConfirmedEmpty
                || snapshot.selectedText == "" {
                return true
            }
        }
        if snapshot.markerRangeConfirmedEmpty {
            return true
        }
        if snapshot.role == "AXWebArea" && snapshot.markerRangeExplicitlyNoValue {
            return true
        }
        if let role = snapshot.role, editableTextControlRoles.contains(role) {
            if snapshot.value == "" || snapshot.selectedText == "" {
                return true
            }
        } else if snapshot.role == "AXWebArea"
                    || snapshot.role == "AXStaticText"
                    || snapshot.role == "AXLink"
                    || snapshot.role == "AXHeading"
                    || snapshot.isExplicitlyEditable {
            if snapshot.selectedText == "" {
                return true
            }
        }
        return false
    }

    private func isMarkerRangeConfirmedEmpty(_ element: AXUIElement, markerRange: CFTypeRef) -> Bool {
        var paramResult: CFTypeRef?
        let strStatus = AXUIElementCopyParameterizedAttributeValue(
            element,
            AXAttr.stringForTextMarkerRange as CFString,
            markerRange,
            &paramResult
        )
        if strStatus == .success, let str = paramResult as? String {
            return str.isEmpty
        }

        var attrResult: CFTypeRef?
        let attrStatus = AXUIElementCopyParameterizedAttributeValue(
            element,
            AXAttr.attributedStringForTextMarkerRange as CFString,
            markerRange,
            &attrResult
        )
        if attrStatus == .success, let attrStr = attrResult as? NSAttributedString {
            return attrStr.string.isEmpty
        }

        if strStatus == .noValue && (attrStatus == .noValue || attrStatus == .attributeUnsupported) {
            return true
        }

        return false
    }

    private func isElementSelectionConfirmedEmpty(_ element: AXUIElement) -> Bool {
        let role = copyStringAttribute(element, attribute: AXAttr.role)
        var selectedRangeLength: Int?
        if let rangeValue = copyAXValueAttribute(element, attribute: AXAttr.selectedTextRange) {
            var cfRange = CFRange(location: 0, length: 0)
            if AXValueGetValue(rangeValue, .cfRange, &cfRange) {
                selectedRangeLength = cfRange.length
            }
        }
        var rawMarkerRange: CFTypeRef?
        let markerStatus = AXUIElementCopyAttributeValue(
            element,
            AXAttr.selectedTextMarkerRange as CFString,
            &rawMarkerRange
        )
        let markerRange: CFTypeRef? = (markerStatus == .success) ? rawMarkerRange : nil
        let markerExplicitlyNoValue = (markerStatus == .noValue)
        let markerConfirmedEmpty = markerRange.map { isMarkerRangeConfirmedEmpty(element, markerRange: $0) } ?? false
        let selectedText = copyStringAttribute(element, attribute: AXAttr.selectedText)
        let isEditableControl = role.map { Self.editableTextControlRoles.contains($0) } ?? false
        let value = isEditableControl ? copyStringAttribute(element, attribute: AXAttr.value) : nil
        let isExplicitlyEditable = !isEditableControl && role != "AXWebArea" && (
            copyBoolAttribute(element, attribute: AXAttr.editable) == true
                || copyBoolAttribute(element, attribute: AXAttr.domEditable) == true
        )
        return Self.evaluateElementSelectionConfirmedEmpty(
            AXEmptySelectionSnapshot(
                role: role,
                selectedRangeLength: selectedRangeLength,
                hasMarkerRange: markerRange != nil,
                markerRangeConfirmedEmpty: markerConfirmedEmpty,
                markerRangeExplicitlyNoValue: markerExplicitlyNoValue,
                selectedText: selectedText,
                value: value,
                isExplicitlyEditable: isExplicitlyEditable
            )
        )
    }

    private func isElementOrAncestorSelectionConfirmedEmpty(
        _ start: AXUIElement,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float
    ) -> Bool {
        AXUIElementSetMessagingTimeout(start, perElementTimeout)
        if isElementSelectionConfirmedEmpty(start) {
            return true
        }
        let startRole = copyStringAttribute(start, attribute: AXAttr.role)
        if startRole == "AXWindow" || startRole == "AXApplication" || startRole == "AXWebArea" {
            return false
        }

        var current = start
        for _ in 0..<64 {
            guard CFAbsoluteTimeGetCurrent() < deadline,
                  let parent = copyElementAttribute(current, attribute: AXAttr.parent) else {
                return false
            }
            AXUIElementSetMessagingTimeout(parent, perElementTimeout)
            let parentRole = copyStringAttribute(parent, attribute: AXAttr.role)
            if parentRole == "AXApplication" || parentRole == "AXWindow" {
                return false
            }
            if parentRole == nil
                || parentRole == "AXWebArea"
                || parentRole.map({ Self.editableTextControlRoles.contains($0) }) == true {
                if isElementSelectionConfirmedEmpty(parent) {
                    return true
                }
            }
            if parentRole == "AXWebArea" {
                return false
            }
            current = parent
        }
        return false
    }

    private func isSelectionConfirmedEmpty(
        primary: AXUIElement?,
        focused: AXUIElement?,
        hitElements: [AXUIElement],
        mouseLocation: ScreenPoint?,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float
    ) -> Bool {
        var checkedElements: [AXUIElement] = []

        func checkOnce(_ element: AXUIElement) -> Bool {
            if checkedElements.contains(where: { CFEqual($0, element) }) {
                return false
            }
            checkedElements.append(element)
            return isElementOrAncestorSelectionConfirmedEmpty(
                element,
                deadline: deadline,
                perElementTimeout: perElementTimeout
            )
        }

        // 1. Check hit elements under the pointer and their enclosing text/web containers.
        for hit in hitElements {
            guard CFAbsoluteTimeGetCurrent() < deadline else { break }
            if checkOnce(hit) {
                return true
            }
        }

        // 2. Check primary element when there were no pointer hits or primary relates to hits/pointer.
        if let primary, CFAbsoluteTimeGetCurrent() < deadline {
            let primaryRelatesToTarget = hitElements.isEmpty
                || hitElements.contains { CFEqual($0, primary) || isAncestor(primary, of: $0, deadline: deadline) }
                || mouseLocation.flatMap { pt in
                    extractElementBounds(from: primary)?.cgRect.insetBy(dx: -4, dy: -4).contains(pt.cgPoint)
                } == true
            if primaryRelatesToTarget, checkOnce(primary) {
                return true
            }
        }

        // 3. Check focused element when it is the active target (no pointer hits, matches hit/pointer,
        //    or is a tiny hidden proxy textarea like Monaco/CodeMirror inside the clicked editor pane).
        if let focused, CFAbsoluteTimeGetCurrent() < deadline {
            let focusedRelatesToTarget: Bool
            if hitElements.isEmpty {
                focusedRelatesToTarget = true
            } else if hitElements.contains(where: { CFEqual($0, focused) || isAncestor(focused, of: $0, deadline: deadline) }) {
                focusedRelatesToTarget = true
            } else if let bounds = extractElementBounds(from: focused) {
                if let mouseLocation,
                   bounds.cgRect.insetBy(dx: -4, dy: -4).contains(mouseLocation.cgPoint) {
                    focusedRelatesToTarget = true
                } else if (bounds.width <= 8 || bounds.height <= 8),
                          isPointWithinTinyProxyEditorPane(
                              mouseLocation,
                              proxyElement: focused,
                              deadline: deadline,
                              perElementTimeout: perElementTimeout
                          ) {
                    focusedRelatesToTarget = true
                } else {
                    focusedRelatesToTarget = false
                }
            } else {
                focusedRelatesToTarget = false
            }

            if focusedRelatesToTarget, checkOnce(focused) {
                return true
            }
        }

        return false
    }

    /// Returns `true` when `selectionBounds` belongs to a hidden proxy editor `<textarea>`
    /// (such as Monaco or CodeMirror's `1x1` / `1x16` off-pointer proxy element) so callers
    /// clear `bounds` and anchor the popup to `mouseLocation` instead of the hidden proxy.
    internal static func shouldDiscardProxySelectionBounds(
        selectionBounds: ScreenRect?,
        targetElementBounds: ScreenRect?,
        mouseLocation: ScreenPoint?,
        hasNonEmptySelection: Bool
    ) -> Bool {
        guard hasNonEmptySelection, let bounds = selectionBounds else {
            return false
        }
        if bounds.width <= 2.0 && bounds.height <= 4.0 {
            return true
        }
        if let point = mouseLocation,
           bounds.width <= 2.0,
           !bounds.cgRect.insetBy(dx: -24, dy: -24).contains(point.cgPoint) {
            return true
        }
        if let elem = targetElementBounds {
            if elem.width <= 4.0 && elem.height <= 4.0 {
                return true
            }
            if (elem.width <= 8.0 || elem.height <= 8.0),
               let point = mouseLocation,
               !elem.cgRect.insetBy(dx: -16, dy: -16).contains(point.cgPoint) {
                return true
            }
        }
        return false
    }

    /// Validates and normalizes a raw Quartz `CGRect` returned for a collapsed insertion caret
    /// (`AXBoundsForRange` or `AXBoundsForTextMarkerRange`). Rejects wide container rects and
    /// off-element `(0, 0)` rects, while preserving zero-width carets (`width == 0, height > 0`)
    /// and Blink's zero-size empty-input caret origin (`width == 0, height == 0` inside `elementQuartzFrame`).
    internal static func normalizeCollapsedCaretQuartzRect(
        _ rect: CGRect,
        elementQuartzFrame: CGRect?
    ) -> CGRect? {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.size.width >= 0, rect.size.width <= 24,
              rect.size.height >= 0 else {
            return nil
        }

        if rect.size.height > 0 && rect.size.height <= 120 {
            if rect.origin == .zero,
               let elem = elementQuartzFrame,
               !elem.insetBy(dx: -8, dy: -8).contains(rect.origin) {
                return nil
            }
            return CGRect(
                x: rect.origin.x,
                y: rect.origin.y,
                width: max(rect.size.width, 2.0),
                height: rect.size.height
            )
        }

        if rect.size.width == 0 && rect.size.height == 0 && (rect.origin.x != 0 || rect.origin.y != 0) {
            guard let elem = elementQuartzFrame,
                  elem.width > 0, elem.height > 0,
                  elem.insetBy(dx: -4, dy: -4).contains(rect.origin),
                  elem.height <= 48 || rect.origin != elem.origin else {
                return nil
            }
            let lineHeight = min(22.0, max(16.0, elem.height))
            return CGRect(
                x: rect.origin.x,
                y: rect.origin.y,
                width: 2.0,
                height: lineHeight
            )
        }

        return nil
    }

    /// Synthesizes a narrow 2pt caret rect at the top-leading text origin of an explicitly empty
    /// editable input box (never returning the full container frame whose `midX` sits in the middle).
    internal static func leadingCaretRectForEmptyInput(
        elementAppKitFrame: ScreenRect,
        firstTextChildAppKitFrame: ScreenRect?
    ) -> ScreenRect? {
        let elem = elementAppKitFrame.cgRect
        guard elem.origin.x.isFinite, elem.origin.y.isFinite,
              elem.width > 0, elem.width <= 1600,
              elem.height > 0, elem.height <= 240 else {
            return nil
        }

        if let child = firstTextChildAppKitFrame?.cgRect,
           child.origin.x.isFinite, child.origin.y.isFinite,
           child.width > 0, child.height > 0, child.height <= 60,
           elem.insetBy(dx: -4, dy: -4).contains(CGPoint(x: child.minX, y: child.midY)) {
            let caretHeight = min(24.0, max(14.0, child.height))
            return ScreenRect(
                x: Double(child.minX),
                y: Double(child.maxY - caretHeight),
                width: 2.0,
                height: Double(caretHeight)
            )
        }

        let lineHeight = min(22.0, max(16.0, min(elem.height, 24.0)))
        let insetX = min(4.0, elem.width * 0.1)
        let insetY = elem.height > 32
            ? min(8.0, (elem.height - lineHeight) * 0.5)
            : max(0.0, (elem.height - lineHeight) * 0.5)
        return ScreenRect(
            x: Double(elem.minX + insetX),
            y: Double(elem.maxY - insetY - lineHeight),
            width: 2.0,
            height: Double(lineHeight)
        )
    }

    private func resolveCollapsedCaretBounds(
        focusedElement: AXUIElement?,
        selectedElement: AXUIElement?,
        hitElements: [AXUIElement],
        mouseLocation: ScreenPoint?,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float
    ) -> ScreenRect? {
        var candidates: [AXUIElement] = []
        func appendUnique(_ element: AXUIElement?) {
            guard let element else { return }
            if !candidates.contains(where: { CFEqual($0, element) }) {
                candidates.append(element)
            }
        }

        appendUnique(focusedElement)
        appendUnique(selectedElement)
        for hit in hitElements {
            appendUnique(hit)
        }

        // Expand with editable ancestors and enclosing text/web containers (bounded).
        let seeds = candidates
        for seed in seeds {
            guard CFAbsoluteTimeGetCurrent() < deadline else { break }
            appendUnique(copyElementAttribute(seed, attribute: AXAttr.editableAncestor))
            appendUnique(copyElementAttribute(seed, attribute: AXAttr.highestEditableAncestor))
            var current = seed
            for _ in 0..<6 {
                guard CFAbsoluteTimeGetCurrent() < deadline,
                      let parent = copyElementAttribute(current, attribute: AXAttr.parent) else {
                    break
                }
                AXUIElementSetMessagingTimeout(parent, perElementTimeout)
                let parentRole = copyStringAttribute(parent, attribute: AXAttr.role)
                if parentRole == "AXWindow" || parentRole == "AXApplication" {
                    break
                }
                if parentRole == "AXWebArea"
                    || parentRole.map({ Self.editableTextControlRoles.contains($0) }) == true
                    || copyBoolAttribute(parent, attribute: AXAttr.editable) == true
                    || copyBoolAttribute(parent, attribute: AXAttr.domEditable) == true {
                    appendUnique(parent)
                }
                if parentRole == "AXWebArea" {
                    break
                }
                current = parent
            }
        }

        // Pass 1: Extract exact collapsed caret rect via AXSelectedTextRange or AXSelectedTextMarkerRange.
        for candidate in candidates {
            guard CFAbsoluteTimeGetCurrent() < deadline else { break }
            AXUIElementSetMessagingTimeout(candidate, perElementTimeout)
            if let caret = extractExactCollapsedCaretBounds(from: candidate) {
                return caret
            }
        }

        // Pass 2: For a confirmed-empty editable text control (AXValue == ""), anchor at the
        // top-leading text origin (using placeholder child bounds if present) rather than box midX.
        var fallbackCompactFrame: ScreenRect?
        for candidate in candidates {
            guard CFAbsoluteTimeGetCurrent() < deadline else { break }
            let role = copyStringAttribute(candidate, attribute: AXAttr.role)
            guard role != "AXWebArea", role != "AXWindow", role != "AXApplication" else {
                continue
            }
            let isEditableControl = role.map({ Self.editableTextControlRoles.contains($0) }) == true
                || copyBoolAttribute(candidate, attribute: AXAttr.editable) == true
                || copyBoolAttribute(candidate, attribute: AXAttr.domEditable) == true
            guard isEditableControl,
                  let controlFrame = extractElementBounds(from: candidate),
                  controlFrame.width > 0, controlFrame.width <= 1600,
                  controlFrame.height > 0, controlFrame.height <= 240 else {
                continue
            }
            if fallbackCompactFrame == nil,
               controlFrame.width <= 1200,
               controlFrame.height <= 200 {
                fallbackCompactFrame = controlFrame
            }
            if let value = copyStringAttribute(candidate, attribute: AXAttr.value), value.isEmpty {
                var firstTextChildFrame: ScreenRect?
                for child in copyChildren(candidate).prefix(4) {
                    let childRole = copyStringAttribute(child, attribute: AXAttr.role)
                    if childRole == "AXStaticText" || childRole == "AXGroup",
                       let cf = extractElementBounds(from: child),
                       cf.width > 0, cf.height > 0, cf.height <= 60 {
                        firstTextChildFrame = cf
                        break
                    }
                }
                if let leading = Self.leadingCaretRectForEmptyInput(
                    elementAppKitFrame: controlFrame,
                    firstTextChildAppKitFrame: firstTextChildFrame
                ) {
                    return leading
                }
            }
        }

        // Pass 3: When no exact caret or confirmed-empty field could be resolved:
        // - For pointer triggers (`mouseLocation != nil`, e.g. `.hold`), return `nil` so the popup
        //   anchors directly at `mouseLocation` instead of the center of a wide container.
        // - For keyboard/programmatic triggers (`mouseLocation == nil`), anchor at the leading edge.
        guard mouseLocation == nil, let compact = fallbackCompactFrame else {
            return nil
        }
        return Self.leadingCaretRectForEmptyInput(
            elementAppKitFrame: compact,
            firstTextChildAppKitFrame: nil
        )
    }

    private func extractExactCollapsedCaretBounds(from element: AXUIElement) -> ScreenRect? {
        let elemQuartzFrame = extractElementQuartzBounds(from: element)

        if let rawRange = copyAXValueAttribute(element, attribute: AXAttr.selectedTextRange) {
            var cfRange = CFRange(location: 0, length: 0)
            if AXValueGetValue(rawRange, .cfRange, &cfRange), cfRange.length == 0 {
                var cfBounds: CFTypeRef?
                if AXUIElementCopyParameterizedAttributeValue(
                    element,
                    AXAttr.boundsForRange as CFString,
                    rawRange,
                    &cfBounds
                ) == .success,
                   let boundsRef = cfBounds,
                   CFGetTypeID(boundsRef) == AXValueGetTypeID() {
                    let axBounds = unsafeDowncast(boundsRef, to: AXValue.self)
                    var rect = CGRect.zero
                    if AXValueGetValue(axBounds, .cgRect, &rect),
                       let normalized = Self.normalizeCollapsedCaretQuartzRect(
                           rect,
                           elementQuartzFrame: elemQuartzFrame
                       ) {
                        return ScreenCoordinateConverter.quartzToAppKit(rect: normalized)
                    }
                }
            }
        }

        if let markerRange = copyRawAttribute(element, attribute: AXAttr.selectedTextMarkerRange) {
            var cfBounds: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                AXAttr.boundsForTextMarkerRange as CFString,
                markerRange,
                &cfBounds
            ) == .success,
               let boundsRef = cfBounds,
               CFGetTypeID(boundsRef) == AXValueGetTypeID() {
                let axBounds = unsafeDowncast(boundsRef, to: AXValue.self)
                var rect = CGRect.zero
                if AXValueGetValue(axBounds, .cgRect, &rect),
                   let normalized = Self.normalizeCollapsedCaretQuartzRect(
                       rect,
                       elementQuartzFrame: elemQuartzFrame
                   ) {
                    return ScreenCoordinateConverter.quartzToAppKit(rect: normalized)
                }
            }
        }

        return nil
    }

    private func extractElementQuartzBounds(from element: AXUIElement) -> CGRect? {
        guard let posVal = copyAXValueAttribute(element, attribute: AXAttr.position),
              let sizeVal = copyAXValueAttribute(element, attribute: AXAttr.size) else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal, .cgPoint, &point),
              AXValueGetValue(sizeVal, .cgSize, &size),
              point.x.isFinite, point.y.isFinite,
              size.width.isFinite, size.height.isFinite,
              size.width >= 0, size.height >= 0 else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }

    private func extractElementBounds(from element: AXUIElement) -> ScreenRect? {
        guard let quartzRect = extractElementQuartzBounds(from: element) else {
            return nil
        }
        return ScreenCoordinateConverter.quartzToAppKit(rect: quartzRect)
    }

    /// Pure geometric and hit-role gate verifying whether a detected address-bar element is
    /// genuinely targeted by the current trigger (preventing an auto-focused or previously focused
    /// browser address bar from hijacking clicks/holds on tabs, the `+` New Tab button, or other chrome).
    internal static func evaluateAddressBarTargeting(
        hasNonEmptySelection: Bool,
        selectedElementMatchesAddressBar: Bool,
        mouseLocation: ScreenPoint?,
        dragStartLocation: ScreenPoint?,
        isSinglePointClick: Bool,
        addressBarAppKitBounds: ScreenRect?,
        primaryHitRole: String?,
        effectiveDownBlockedRole: String? = nil,
        anyHitMatchesAddressBar: Bool,
        hasAnyPointerHits: Bool
    ) -> Bool {
        _ = hasAnyPointerHits
        if hasNonEmptySelection {
            return selectedElementMatchesAddressBar
        }
        guard let clickPoint = mouseLocation else {
            return true
        }
        if let primaryHitRole, BuiltInPolicyCatalog.blockedAXRoles.contains(primaryHitRole) {
            return false
        }
        if let effectiveDownBlockedRole, BuiltInPolicyCatalog.blockedAXRoles.contains(effectiveDownBlockedRole) {
            return false
        }
        if let bounds = addressBarAppKitBounds,
           bounds.width > 0,
           bounds.height > 0 {
            let hitRect = bounds.cgRect.insetBy(
                dx: -CGFloat(AddressBarClickPolicy.pillHorizontalPadding),
                dy: -CGFloat(AddressBarClickPolicy.pillVerticalPadding)
            )
            guard hitRect.contains(clickPoint.cgPoint) else {
                return false
            }
            if isSinglePointClick, let startPoint = dragStartLocation, !hitRect.contains(startPoint.cgPoint) {
                return false
            }
            return true
        }
        if isSinglePointClick,
           let startPoint = dragStartLocation,
           hypot(clickPoint.x - startPoint.x, clickPoint.y - startPoint.y) > AddressBarClickPolicy.maximumStationaryMovement {
            return false
        }
        return anyHitMatchesAddressBar
    }

    private func resolveAddressBarFocused(
        appElement: AXUIElement,
        target: AXUIElement?,
        targetRole: String?,
        selectedElement: AXUIElement?,
        focusedElement: AXUIElement?,
        hitElements: [AXUIElement],
        hasNonEmptySelection: Bool,
        mouseLocation: ScreenPoint?,
        dragStartLocation: ScreenPoint?,
        isSinglePointClick: Bool,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float
    ) -> Bool {
        let addressBarElement: AXUIElement?
        if detectAddressBar(element: target, role: targetRole) {
            addressBarElement = target
        } else if let focusedElement,
                  detectAddressBar(element: focusedElement, role: copyStringAttribute(focusedElement, attribute: AXAttr.role)) {
            addressBarElement = focusedElement
        } else {
            return false
        }
        guard let addressBarElement else {
            return false
        }

        let selectedMatches: Bool
        if hasNonEmptySelection, let selectedElement {
            selectedMatches = CFEqual(selectedElement, addressBarElement)
                || isAncestor(addressBarElement, of: selectedElement, deadline: deadline)
        } else {
            selectedMatches = false
        }

        let clickQuartzPt = mouseLocation.map { ScreenCoordinateConverter.appKitToQuartz(point: $0) }
        let primaryHitRole = hitElements.first.flatMap { firstHit in
            resolveEffectiveBlockedHitRole(
                for: firstHit,
                quartzPoint: clickQuartzPt,
                stopAt: addressBarElement,
                deadline: deadline,
                perElementTimeout: perElementTimeout
            ) ?? copyStringAttribute(firstHit, attribute: AXAttr.role)
        }
        var effectiveDownBlockedRole: String?
        if isSinglePointClick,
           let clickPt = mouseLocation,
           let startPt = dragStartLocation,
           hypot(clickPt.x - startPt.x, clickPt.y - startPt.y) >= 1.0,
           CFAbsoluteTimeGetCurrent() < deadline,
           let downHit = hitTestPoint(appElement: appElement, point: startPt, perElementTimeout: perElementTimeout) {
            let downQuartzPt = ScreenCoordinateConverter.appKitToQuartz(point: startPt)
            effectiveDownBlockedRole = resolveEffectiveBlockedHitRole(
                for: downHit,
                quartzPoint: downQuartzPt,
                stopAt: addressBarElement,
                deadline: deadline,
                perElementTimeout: perElementTimeout
            )
        }
        let anyHitMatches = hitElements.contains {
            CFEqual($0, addressBarElement) || isAncestor(addressBarElement, of: $0, deadline: deadline)
        }
        let addrBounds = extractElementBounds(from: addressBarElement)

        return Self.evaluateAddressBarTargeting(
            hasNonEmptySelection: hasNonEmptySelection,
            selectedElementMatchesAddressBar: selectedMatches,
            mouseLocation: mouseLocation,
            dragStartLocation: dragStartLocation,
            isSinglePointClick: isSinglePointClick,
            addressBarAppKitBounds: addrBounds,
            primaryHitRole: primaryHitRole,
            effectiveDownBlockedRole: effectiveDownBlockedRole,
            anyHitMatchesAddressBar: anyHitMatches,
            hasAnyPointerHits: !hitElements.isEmpty
        )
    }

    private func resolveEffectiveBlockedHitRole(
        for hit: AXUIElement,
        quartzPoint: CGPoint?,
        stopAt boundaryElement: AXUIElement?,
        deadline: CFAbsoluteTime,
        perElementTimeout: Float
    ) -> String? {
        AXUIElementSetMessagingTimeout(hit, perElementTimeout)
        let directRole = copyStringAttribute(hit, attribute: AXAttr.role)
        if let directRole, AddressBarClickPolicy.blockedAXRoles.contains(directRole) {
            return directRole
        }
        if let boundaryElement, CFEqual(hit, boundaryElement) {
            return nil
        }
        if AddressBarClickPolicy.isAncestorTraversalBoundaryRole(directRole) {
            return nil
        }

        var ancestorRoles: [String] = []
        var overlaysTabGroupSibling = false
        var current = hit

        for hop in 0..<8 {
            guard CFAbsoluteTimeGetCurrent() < deadline,
                  let parent = copyElementAttribute(current, attribute: AXAttr.parent) else {
                break
            }
            AXUIElementSetMessagingTimeout(parent, perElementTimeout)
            if let boundaryElement, CFEqual(parent, boundaryElement) {
                break
            }
            let parentRole = copyStringAttribute(parent, attribute: AXAttr.role)
            if hop == 0,
               directRole == "AXGroup",
               parentRole == "AXGroup",
               copyChildren(hit).isEmpty {
                let hitQuartzRect = quartzPoint == nil ? extractElementQuartzBounds(from: hit) : nil
                for sibling in copyChildren(parent).prefix(8) where !CFEqual(sibling, hit) {
                    guard CFAbsoluteTimeGetCurrent() < deadline else { break }
                    AXUIElementSetMessagingTimeout(sibling, perElementTimeout)
                    guard copyStringAttribute(sibling, attribute: AXAttr.role) == "AXTabGroup",
                          let tabGroupRect = extractElementQuartzBounds(from: sibling),
                          tabGroupRect.width > 0, tabGroupRect.height > 0 else {
                        continue
                    }
                    if let pt = quartzPoint, tabGroupRect.insetBy(dx: -2.0, dy: -2.0).contains(pt) {
                        overlaysTabGroupSibling = true
                        break
                    } else if let hitRect = hitQuartzRect, tabGroupRect.intersects(hitRect) {
                        overlaysTabGroupSibling = true
                        break
                    }
                }
                if overlaysTabGroupSibling {
                    break
                }
            }
            if let parentRole {
                if AddressBarClickPolicy.interactiveBlockedAncestorRoles.contains(parentRole) {
                    ancestorRoles.append(parentRole)
                    break
                }
                if AddressBarClickPolicy.isAncestorTraversalBoundaryRole(parentRole) {
                    break
                }
            }
            current = parent
        }

        return AddressBarClickPolicy.resolveEffectiveBlockedHitRole(
            directRole: directRole,
            ancestorRolesBeforeBoundary: ancestorRoles,
            overlaysTabGroupSibling: overlaysTabGroupSibling
        )
    }

    private func detectAddressBar(element: AXUIElement?, role: String?) -> Bool {
        guard let element else {
            return false
        }
        return AddressBarClickPolicy.isAddressBarElement(
            role: role,
            identifier: copyStringAttribute(element, attribute: AXAttr.identifier),
            description: copyStringAttribute(element, attribute: AXAttr.description),
            title: copyStringAttribute(element, attribute: AXAttr.title)
        )
    }

    private func copyElementAttribute(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let ref = value,
              CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(ref, to: AXUIElement.self)
    }

    private func copyAXValueAttribute(_ element: AXUIElement, attribute: String) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let ref = value,
              CFGetTypeID(ref) == AXValueGetTypeID() else {
            return nil
        }
        return unsafeDowncast(ref, to: AXValue.self)
    }

    private func copyStringAttribute(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private func copyIntAttribute(_ element: AXUIElement, attribute: String) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return (value as? NSNumber)?.intValue
    }

    private func copyBoolAttribute(_ element: AXUIElement, attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let boolNum = value as? NSNumber else {
            return nil
        }
        return boolNum.boolValue
    }

    private func setBoolAttribute(_ element: AXUIElement, attribute: String, value: Bool) -> Bool {
        let cfBool: CFBoolean = value ? kCFBooleanTrue : kCFBooleanFalse
        return AXUIElementSetAttributeValue(element, attribute as CFString, cfBool) == .success
    }

    private func copyChildren(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, AXAttr.children as CFString, &value) == .success,
              let children = value as? [AXUIElement] else {
            return []
        }
        return children
    }

    private func isElementEnabled(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, AXAttr.enabled as CFString, &value) == .success,
              let boolNum = value as? NSNumber else {
            return true
        }
        return boolNum.boolValue
    }

    private func isMenuItemExplicitlyEnabled(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, AXAttr.enabled as CFString, &value) == .success,
              let boolNum = value as? NSNumber else {
            return false
        }
        return boolNum.boolValue
    }
}

/// Captures the active selection using up to 4 strategies (`accessibility`, `pasteboard`,
/// `keyboardCopy`, `blindKeyboard`), respecting policy manifests, `maxSelectionTextLength`,
/// and cooperative `CancellationToken`.
public final class SelectionGrabEngine: SelectionGrabbing, Sendable {
    public struct Configuration: Sendable, Equatable {
        /// Hard upper safety cap of 10 MiB.
        public static let hardMaxSelectionLengthBytes = 10 * 1024 * 1024

        public var axTimeout: TimeInterval
        public var axSearchDepth: Int
        public var axElementVisitLimit: Int
        public var pasteboardPollTimeout: TimeInterval
        public var pasteboardPollInterval: TimeInterval
        public var pasteboardRestoreDelay: TimeInterval
        public var maxSelectionTextLength: Int

        public init(
            axTimeout: TimeInterval = 0.3,
            axSearchDepth: Int = 5,
            axElementVisitLimit: Int = 100,
            pasteboardPollTimeout: TimeInterval = 0.6,
            pasteboardPollInterval: TimeInterval = 0.015,
            pasteboardRestoreDelay: TimeInterval = DefaultsStore.shared.pasteboardRestoreDelay,
            maxSelectionTextLength: Int = DefaultsStore.shared.maxSelectionTextLength
        ) {
            self.axTimeout = axTimeout
            self.axSearchDepth = axSearchDepth
            self.axElementVisitLimit = axElementVisitLimit
            self.pasteboardPollTimeout = pasteboardPollTimeout
            self.pasteboardPollInterval = pasteboardPollInterval
            self.pasteboardRestoreDelay = max(0, pasteboardRestoreDelay)
            let requested = max(1, maxSelectionTextLength)
            self.maxSelectionTextLength = min(requested, Self.hardMaxSelectionLengthBytes)
        }
    }

    private let pasteboard: PasteboardController
    private let accessibility: any AccessibilityInspecting
    private let keyPoster: any KeyEventPosting
    private let configurationProvider: @Sendable () -> Configuration
    private let restoreTasksLock = OSAllocatedUnfairLock<[UUID: Task<Void, Never>]>(initialState: [:])

    public init(
        pasteboard: PasteboardController = PasteboardController(),
        accessibility: any AccessibilityInspecting = SystemAccessibilityInspector(),
        keyPoster: any KeyEventPosting = SystemKeyEventPoster(),
        configurationProvider: @escaping @Sendable () -> Configuration = { Configuration() }
    ) {
        self.pasteboard = pasteboard
        self.accessibility = accessibility
        self.keyPoster = keyPoster
        self.configurationProvider = configurationProvider
    }

    public convenience init(
        pasteboard: PasteboardController = PasteboardController(),
        accessibility: any AccessibilityInspecting = SystemAccessibilityInspector(),
        keyPoster: any KeyEventPosting = SystemKeyEventPoster(),
        configuration: Configuration
    ) {
        self.init(
            pasteboard: pasteboard,
            accessibility: accessibility,
            keyPoster: keyPoster,
            configurationProvider: { configuration }
        )
    }

    /// Trigger kinds allowed to emit an empty-selection context (`text == ""`, `canPaste == true`)
    /// when invoked inside an editable input target (or terminal prompt) without selected text.
    public static let emptySelectionEligibleTriggers: Set<TriggerKind> = [
        .hold,
        .addressBar,
        .manual,
        .appleScript,
        .urlScheme
    ]

    /// Computes effective target editability and `canCut` / `canPaste` permissions from the
    /// AX probe, app classification (terminal vs. non-AX code editor vs. standard/browser/Electron),
    /// trigger kind, and whether non-empty text was captured.
    internal static func resolveSelectionPermissions(
        hasSelectedText: Bool,
        trigger: TriggerKind,
        probe: AccessibilityProbeResult,
        environment: EnvironmentContext
    ) -> (isEditable: Bool, canCut: Bool, canPaste: Bool) {
        let isBlockedRole = probe.axRole.map { BuiltInPolicyCatalog.blockedAXRoles.contains($0) } ?? false

        if BuiltInPolicyCatalog.isTerminalApp(bundleIdentifier: environment.bundleIdentifier) {
            if hasSelectedText {
                return (isEditable: false, canCut: false, canPaste: false)
            }
            if emptySelectionEligibleTriggers.contains(trigger), !isBlockedRole {
                return (isEditable: true, canCut: false, canPaste: true)
            }
            return (isEditable: false, canCut: false, canPaste: false)
        }

        let isNonAXEditor = BuiltInPolicyCatalog.isNonAXCodeEditor(bundleIdentifier: environment.bundleIdentifier)
        let hasIBeamOrSynthetic = environment.cursorCategory == .iBeam
            || environment.initialCursorCategory == .iBeam
            || trigger == .manual
            || trigger == .appleScript
            || trigger == .urlScheme

        let isEditableTarget: Bool
        if probe.isEditable || environment.isEditableField || probe.isAddressBarFocused || environment.isAddressBarFocused {
            isEditableTarget = true
        } else if isNonAXEditor,
                  !isBlockedRole,
                  hasIBeamOrSynthetic,
                  (probe.capabilities.canCut || probe.capabilities.canPaste || !probe.capabilities.hasEditCopyMenuItem) {
            isEditableTarget = true
        } else {
            isEditableTarget = false
        }

        guard isEditableTarget else {
            return (isEditable: false, canCut: false, canPaste: false)
        }
        return (isEditable: true, canCut: hasSelectedText, canPaste: true)
    }

    /// Validates that an AX selection's bounding box plausibly corresponds to a `.multiClick`
    /// location so stale selections elsewhere in a shared `AXWebArea` or window cannot hijack
    /// double/triple-clicks that selected nothing.
    internal static func isSelectionBoundsPlausibleForMultiClick(
        selectionBounds: ScreenRect?,
        mouseLocation: ScreenPoint?,
        clickCount: Int?
    ) -> Bool {
        guard let bounds = selectionBounds,
              let point = mouseLocation,
              bounds.width > 2.0,
              bounds.height > 4.0 else {
            return true
        }

        let verticalTolerance = 48.0
        guard point.y >= bounds.y - verticalTolerance,
              point.y <= bounds.y + bounds.height + verticalTolerance else {
            return false
        }

        if clickCount == 2 {
            let horizontalTolerance = 80.0
            return point.x >= bounds.x - horizontalTolerance
                && point.x <= bounds.x + bounds.width + horizontalTolerance
        }

        // Triple-click (or unspecified click count) may click past the right end of a short line,
        // but never far to the left of the selected line/paragraph (e.g. left sidebar vs right pane).
        let leftTolerance = 120.0
        return point.x >= bounds.x - leftTolerance
    }

    internal static let invisibleOrAttachmentScalars: Set<Unicode.Scalar> = SelectionContext.invisibleOrAttachmentScalars

    /// Returns `true` when `text` contains at least one visible, non-whitespace, non-control,
    /// non-attachment character.
    internal static func containsVisibleSelectableText(_ text: String) -> Bool {
        SelectionContext.containsVisibleText(text)
    }

    /// Returns `true` when non-empty `text` consists solely of zero-width/format characters,
    /// non-whitespace control characters, or `U+FFFC` (`NSAttachmentCharacter`), with zero
    /// regular spaces or visible glyphs.
    internal static func containsOnlyInvisibleOrAttachmentScalars(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let nonWhitespaceControls = CharacterSet.controlCharacters.subtracting(.whitespacesAndNewlines)
        return text.unicodeScalars.allSatisfy { scalar in
            invisibleOrAttachmentScalars.contains(scalar) || nonWhitespaceControls.contains(scalar)
        }
    }

    public func grabSelection(
        trigger: TriggerKind,
        preferredStrategies: [GrabStrategy],
        environment: EnvironmentContext,
        cancellation: CancellationToken
    ) async throws -> SelectionContext? {
        try cancellation.throwIfCancelled()
        let config = configurationProvider()

        let isPointerTrigger = trigger != .manual && trigger != .appleScript && trigger != .urlScheme
        let probe = await accessibility.probeFocusedSelection(
            processIdentifier: environment.processIdentifier,
            bundleIdentifier: environment.bundleIdentifier,
            mouseLocation: isPointerTrigger ? environment.mouseLocation : nil,
            dragStartLocation: isPointerTrigger ? environment.mouseDownLocation : nil,
            timeout: config.axTimeout,
            maxDepth: config.axSearchDepth,
            maxElementVisits: config.axElementVisitLimit
        )
        try cancellation.throwIfCancelled()

        if environment.isSecureField || probe.isSecure {
            return nil
        }

        var enrichedEnv = environment
        if probe.isAddressBarFocused {
            enrichedEnv.isAddressBarFocused = true
        } else if isPointerTrigger && !probe.isEditable {
            enrichedEnv.isAddressBarFocused = false
        }
        if enrichedEnv.windowTitle == nil {
            enrichedEnv.windowTitle = probe.windowTitle
        }

        if trigger == .addressBar,
           !probe.isAddressBarFocused,
           !probe.isEditable,
           !environment.isEditableField {
            if probe.axRole != nil
                || !(probe.capabilities.hasEditCopyMenuItem && probe.capabilities.editCopyMenuItemEnabled) {
                return nil
            }
        }

        let isEmptySelectionEligible = Self.emptySelectionEligibleTriggers.contains(trigger)
        let hasDirectSelectedText = probe.selectedText.map(SelectionContext.containsVisibleText) ?? false
        if let directText = probe.selectedText, !directText.isEmpty, !SelectionContext.containsVisibleText(directText) {
            // Pure whitespace / zero-width / attachment-only AX selection counts as no selected text:
            // never synthesize Copy; only eligible empty-selection triggers may evaluate Paste.
            if isEmptySelectionEligible {
                return makeEmptySelectionContextIfPasteable(
                    trigger: trigger,
                    probe: probe,
                    environment: enrichedEnv
                )
            }
            return nil
        }
        if trigger == .multiClick,
           hasDirectSelectedText,
           !Self.isSelectionBoundsPlausibleForMultiClick(
               selectionBounds: probe.selectionBounds,
               mouseLocation: environment.mouseLocation,
               clickCount: environment.clickCount
           ) {
            // AX exposed a stale selection far from the click point; abort immediately without
            // falling back to synthetic Copy (which would copy that same stale selection).
            return nil
        }

        let hasBrowserEnabledCopy = (trigger == .drag)
            && BuiltInPolicyCatalog.isKnownBrowser(bundleIdentifier: environment.bundleIdentifier)
            && probe.capabilities.hasEditCopyMenuItem
            && probe.capabilities.editCopyMenuItemEnabled
        let hasIBeamDragEnabledCopy = (trigger == .drag)
            && (environment.initialCursorCategory == .iBeam)
            && probe.capabilities.hasEditCopyMenuItem
            && probe.capabilities.editCopyMenuItemEnabled

        if let axRole = probe.axRole,
           trigger != .manual && trigger != .appleScript && trigger != .urlScheme {
            if BuiltInPolicyCatalog.blockedAXRoles.contains(axRole),
               !hasDirectSelectedText,
               !hasBrowserEnabledCopy,
               !hasIBeamDragEnabledCopy {
                return nil
            }
            if BuiltInPolicyCatalog.isAppleBooks(bundleIdentifier: environment.bundleIdentifier),
               axRole == "AXWebArea" {
                return nil
            }
        }

        let manifest = BuiltInPolicyCatalog.manifest(
            for: environment.bundleIdentifier,
            axRole: probe.axRole
        )

        let strategies = preferredStrategies.isEmpty ? DefaultsStore.defaultGrabOrder : preferredStrategies

        // Authoritative empty-selection gate:
        // When AX confirms the target has no selected text, never synthesize Edit->Copy / Cmd+C
        // on empty-selection-eligible triggers (.hold / .addressBar / .manual / .appleScript / .urlScheme),
        // .shiftClick, or .multiClick (avoiding empty-line copies or focused-item copies that falsely
        // trigger Copy/Search/Cut when nothing was selected).
        let shouldHonorConfirmedEmptySelection = !hasDirectSelectedText
            && probe.confirmedEmptySelection
            && (
                isEmptySelectionEligible
                || ((trigger == .shiftClick || trigger == .multiClick) && strategies.contains(.accessibility))
            )
        if shouldHonorConfirmedEmptySelection {
            if isEmptySelectionEligible {
                return makeEmptySelectionContextIfPasteable(
                    trigger: trigger,
                    probe: probe,
                    environment: enrichedEnv
                )
            }
            return nil
        }

        // Stationary click-and-hold (`.hold`) never creates a new selection, `.shiftClick` in
        // AX-capable apps/editors/terminals must never synthesize Copy, and `.multiClick` in
        // AX-capable apps over a positively non-text cursor (`.arrow`, `.pointingHand`, etc.
        // without an `.iBeam` start) must not fall back to synthetic Copy when AX found no
        // selection (avoiding copying files/tabs/rows/cards while preserving explicit non-AX
        // app overrides such as Obsidian `[.pasteboard]` and JetBrains `[.keyboardCopy]`).
        let suppressSyntheticCopyOnShiftClick = trigger == .shiftClick
            && (
                strategies.contains(.accessibility)
                || BuiltInPolicyCatalog.isNonAXCodeEditor(bundleIdentifier: environment.bundleIdentifier)
                || BuiltInPolicyCatalog.isTerminalApp(bundleIdentifier: environment.bundleIdentifier)
            )
        let suppressSyntheticCopyOnNonTextMultiClick: Bool = {
            guard trigger == .multiClick, strategies.contains(.accessibility) else { return false }
            if environment.initialCursorCategory == .iBeam {
                return false
            }
            switch environment.cursorCategory {
            case .arrow, .pointingHand, .crosshair, .openHand, .closedHand, .resize:
                return true
            case .iBeam, .unknown:
                return false
            }
        }()
        let effectiveStrategies: [GrabStrategy] = (
            trigger == .hold
                || suppressSyntheticCopyOnShiftClick
                || suppressSyntheticCopyOnNonTextMultiClick
        )
            ? strategies.filter { $0 == .accessibility }
            : strategies

        strategyLoop: for strategy in effectiveStrategies {
            try cancellation.throwIfCancelled()

            switch strategy {
            case .accessibility:
                switch try grabViaAccessibility(
                    probe: probe,
                    trigger: trigger,
                    environment: enrichedEnv,
                    manifest: manifest,
                    config: config,
                    cancellation: cancellation
                ) {
                case .captured(let context):
                    return context
                case .oversized:
                    return nil
                case .rejected:
                    break strategyLoop
                case .empty:
                    continue
                }

            case .pasteboard:
                guard probe.capabilities.hasEditCopyMenuItem && probe.capabilities.editCopyMenuItemEnabled else {
                    continue
                }
                switch try await grabViaPasteboardTrigger(
                    strategy: .pasteboard,
                    probe: probe,
                    trigger: trigger,
                    environment: enrichedEnv,
                    manifest: manifest,
                    config: config,
                    cancellation: cancellation
                ) {
                case .captured(let context):
                    return context
                case .oversized:
                    return nil
                case .rejected:
                    break strategyLoop
                case .empty:
                    continue
                }

            case .keyboardCopy:
                guard probe.capabilities.hasEditCopyMenuItem && probe.capabilities.editCopyMenuItemEnabled else {
                    continue
                }
                switch try await grabViaPasteboardTrigger(
                    strategy: .keyboardCopy,
                    probe: probe,
                    trigger: trigger,
                    environment: enrichedEnv,
                    manifest: manifest,
                    config: config,
                    cancellation: cancellation
                ) {
                case .captured(let context):
                    return context
                case .oversized:
                    return nil
                case .rejected:
                    break strategyLoop
                case .empty:
                    continue
                }

            case .blindKeyboard:
                if (trigger == .shiftClick
                    || (trigger == .multiClick && !BuiltInPolicyCatalog.isKnownBrowser(bundleIdentifier: environment.bundleIdentifier))),
                   strategies.contains(.accessibility),
                   probe.capabilities.hasEditCopyMenuItem,
                   !probe.capabilities.editCopyMenuItemEnabled {
                    continue
                }
                switch try await grabViaPasteboardTrigger(
                    strategy: .blindKeyboard,
                    probe: probe,
                    trigger: trigger,
                    environment: enrichedEnv,
                    manifest: manifest,
                    config: config,
                    cancellation: cancellation
                ) {
                case .captured(let context):
                    return context
                case .oversized:
                    return nil
                case .rejected:
                    break strategyLoop
                case .empty:
                    continue
                }
            }
        }

        if isEmptySelectionEligible {
            return makeEmptySelectionContextIfPasteable(
                trigger: trigger,
                probe: probe,
                environment: enrichedEnv
            )
        }

        return nil
    }

    private func makeEmptySelectionContextIfPasteable(
        trigger: TriggerKind,
        probe: AccessibilityProbeResult,
        environment: EnvironmentContext
    ) -> SelectionContext? {
        let emptyPerms = Self.resolveSelectionPermissions(
            hasSelectedText: false,
            trigger: trigger,
            probe: probe,
            environment: environment
        )
        guard emptyPerms.canPaste else {
            return nil
        }
        var resolvedEnv = environment
        resolvedEnv.isEditableField = emptyPerms.isEditable
        return SelectionContext(
            text: "",
            html: nil,
            rtfData: nil,
            trigger: trigger,
            grabStrategy: .accessibility,
            environment: resolvedEnv,
            extracted: ExtractedData(),
            stats: TextStats(text: ""),
            selectionBounds: probe.selectionBounds,
            anchorPoint: resolvedEnv.mouseLocation,
            canCopy: false,
            canCut: false,
            canPaste: true,
            hasFormatting: false
        )
    }

    /// Awaits completion of any scheduled asynchronous pasteboard restorations.
    public func waitForPendingPasteboardRestores() async {
        let tasks = restoreTasksLock.withLock { Array($0.values) }
        for task in tasks {
            await task.value
        }
    }

    // MARK: - Strategy Implementations

    private enum GrabAttemptOutcome {
        case captured(SelectionContext)
        case empty
        case rejected
        case oversized
    }

    private func grabViaAccessibility(
        probe: AccessibilityProbeResult,
        trigger: TriggerKind,
        environment: EnvironmentContext,
        manifest: AppPolicyManifest,
        config: Configuration,
        cancellation: CancellationToken
    ) throws -> GrabAttemptOutcome {
        try cancellation.throwIfCancelled()
        guard let text = probe.selectedText, SelectionContext.containsVisibleText(text) else {
            return .empty
        }
        guard !exceedsLengthGuard(text, config: config) else {
            return .oversized
        }

        let analysis = ContentIntelligence.analyze(
            text: text,
            html: nil,
            rtfData: nil,
            denyFormatting: manifest.denyFormatting
        )
        let hasFormatting = !manifest.denyFormatting && (probe.hasRichAttributes || analysis.hasFormatting)

        let effectiveCanCopy = probe.capabilities.canCopy
            || BuiltInPolicyCatalog.isKnownBrowser(bundleIdentifier: environment.bundleIdentifier)
        let perms = Self.resolveSelectionPermissions(
            hasSelectedText: true,
            trigger: trigger,
            probe: probe,
            environment: environment
        )
        var resolvedEnv = environment
        resolvedEnv.isEditableField = perms.isEditable

        let context = SelectionContext(
            text: text,
            html: nil,
            rtfData: nil,
            trigger: trigger,
            grabStrategy: .accessibility,
            environment: resolvedEnv,
            extracted: analysis.extracted,
            stats: analysis.stats,
            selectionBounds: probe.selectionBounds,
            anchorPoint: resolvedEnv.mouseLocation,
            canCopy: effectiveCanCopy,
            canCut: perms.canCut,
            canPaste: perms.canPaste,
            hasFormatting: hasFormatting
        )
        return .captured(context)
    }

    private func grabViaPasteboardTrigger(
        strategy: GrabStrategy,
        probe: AccessibilityProbeResult,
        trigger: TriggerKind,
        environment: EnvironmentContext,
        manifest: AppPolicyManifest,
        config: Configuration,
        cancellation: CancellationToken
    ) async throws -> GrabAttemptOutcome {
        try cancellation.throwIfCancelled()

        let shouldRestore = manifest.archivePasteboard
        let savedSnapshot: PasteboardSnapshot? = shouldRestore ? await pasteboard.snapshot() : nil
        let initialChangeCount = await pasteboard.changeCount()

        let triggered: Bool
        switch strategy {
        case .pasteboard:
            triggered = await accessibility.triggerEditCopyMenuItem(processIdentifier: environment.processIdentifier)
        case .keyboardCopy, .blindKeyboard:
            triggered = await keyPoster.postCopyShortcut()
        case .accessibility:
            triggered = false
        }

        guard triggered else {
            return .empty
        }

        guard let updatedChangeCount = try await pollForChangeCount(
            initial: initialChangeCount,
            timeout: config.pasteboardPollTimeout,
            interval: config.pasteboardPollInterval,
            cancellation: cancellation
        ) else {
            return .empty
        }

        try cancellation.throwIfCancelled()

        let rawText = await pasteboard.readText()
        let rawHTML = manifest.denyFormatting ? nil : await pasteboard.readHTML()
        let rawRTF = manifest.denyFormatting ? nil : await pasteboard.readRTF()
        let isEmptySelectionLineCopy = await pasteboard.hasEmptySelectionCopyMarker()
        let isFileObjectCopy = await pasteboard.hasFileObjectPayload()

        if let savedSnapshot, shouldRestore {
            scheduleRestore(
                snapshot: savedSnapshot,
                capturedChangeCount: updatedChangeCount,
                delay: config.pasteboardRestoreDelay
            )
        }

        if isEmptySelectionLineCopy || isFileObjectCopy {
            return .rejected
        }

        guard let text = rawText, SelectionContext.containsVisibleText(text) else {
            return .rejected
        }
        if trigger == .multiClick,
           environment.clickCount == 2,
           BuiltInPolicyCatalog.isNonAXCodeEditor(bundleIdentifier: environment.bundleIdentifier),
           (text.hasSuffix("\n") || text.hasSuffix("\r")) {
            return .rejected
        }
        guard !exceedsLengthGuard(text, config: config) else {
            return .oversized
        }

        let analysis = ContentIntelligence.analyze(
            text: text,
            html: rawHTML,
            rtfData: rawRTF,
            denyFormatting: manifest.denyFormatting
        )

        let perms = Self.resolveSelectionPermissions(
            hasSelectedText: true,
            trigger: trigger,
            probe: probe,
            environment: environment
        )
        var resolvedEnv = environment
        resolvedEnv.isEditableField = perms.isEditable

        let context = SelectionContext(
            text: text,
            html: analysis.sanitizedHTML,
            rtfData: analysis.sanitizedRTFData,
            trigger: trigger,
            grabStrategy: strategy,
            environment: resolvedEnv,
            extracted: analysis.extracted,
            stats: analysis.stats,
            selectionBounds: probe.selectionBounds,
            anchorPoint: resolvedEnv.mouseLocation,
            canCopy: true,
            canCut: perms.canCut,
            canPaste: perms.canPaste,
            hasFormatting: analysis.hasFormatting
        )
        return .captured(context)
    }

    private func pollForChangeCount(
        initial: Int,
        timeout: TimeInterval,
        interval: TimeInterval,
        cancellation: CancellationToken
    ) async throws -> Int? {
        let deadline = CFAbsoluteTimeGetCurrent() + max(0, timeout)
        let pollNs = UInt64(max(0.001, interval) * 1_000_000_000)

        while true {
            try cancellation.throwIfCancelled()
            let current = await pasteboard.changeCount()
            if current != initial {
                return current
            }
            if CFAbsoluteTimeGetCurrent() >= deadline {
                return nil
            }
            try await Task.sleep(nanoseconds: pollNs)
        }
    }

    private func scheduleRestore(
        snapshot: PasteboardSnapshot,
        capturedChangeCount: Int,
        delay: TimeInterval
    ) {
        let id = UUID()
        let pasteboard = self.pasteboard
        pasteboard.markPendingRestore(snapshot: snapshot, expectedChangeCount: capturedChangeCount)
        let task = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            _ = await pasteboard.restoreIfUnchanged(snapshot, expectedChangeCount: capturedChangeCount)
            pasteboard.clearPendingRestore(expectedChangeCount: capturedChangeCount)
            self?.removeRestoreTask(id: id)
        }
        restoreTasksLock.withLock { $0[id] = task }
    }

    private func removeRestoreTask(id: UUID) {
        restoreTasksLock.withLock { _ = $0.removeValue(forKey: id) }
    }

    private func exceedsLengthGuard(_ text: String, config: Configuration) -> Bool {
        let effectiveMax = min(config.maxSelectionTextLength, Configuration.hardMaxSelectionLengthBytes)
        return text.count > effectiveMax || text.utf8.count > Configuration.hardMaxSelectionLengthBytes
    }
}
