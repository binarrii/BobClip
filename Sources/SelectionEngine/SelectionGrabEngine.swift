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

        let isEnhancedAXTarget = BuiltInPolicyCatalog.requiresEnhancedAccessibilityActivation(bundleIdentifier: effectiveBundleID)
        // Chromium/Electron AX trees serialize across renderer IPC; allow a modest extra budget
        // on initial activation without blocking native apps.
        let effectiveTimeout = isEnhancedAXTarget ? max(timeout, 0.45) : timeout
        AXUIElementSetMessagingTimeout(appElement, Float(effectiveTimeout))
        let deadline = CFAbsoluteTimeGetCurrent() + effectiveTimeout

        // Read `AXEnhancedUserInterface` from the target application.
        var hasEnhancedAX = copyBoolAttribute(appElement, attribute: AXAttr.enhancedUserInterface) ?? false

        // 1. Inspect focused UI element (plus its enclosing AXWebArea/ancestors and multi-point hit
        // targets `[mouseLocation, dragStartLocation, midpoint]`) FIRST so menu-heavy apps, Chrome's
        // deep toolbar/tab hierarchy, and out-of-bounds drag releases never starve selection extraction.
        var selectedElement: AXUIElement?
        var selectedText: String?
        var selectedRangeValue: AXValue?
        var selectedMarkerRange: CFTypeRef?
        var sawSecureField = false

        let candidatePoints = Self.hitTestCandidatePoints(
            mouseLocation: mouseLocation,
            dragStartLocation: dragStartLocation
        )

        let probeSelectionCandidates: () -> FocusedExtraction? = {
            var fallbackFocused: FocusedExtraction?
            var fallbackRole: String?
            var visitedAncestors: [AXUIElement] = []

            if let focused = self.copyElementAttribute(appElement, attribute: AXAttr.focusedUIElement) {
                AXUIElementSetMessagingTimeout(focused, Float(timeout))
                if self.copyStringAttribute(focused, attribute: AXAttr.subrole) == "AXSecureTextField" {
                    sawSecureField = true
                }
                let extracted = self.extractSelectedTextAndRange(from: focused)
                if let text = extracted.text, !text.isEmpty {
                    return FocusedExtraction(
                        element: focused,
                        text: text,
                        range: extracted.range,
                        markerRange: extracted.markerRange
                    )
                }
                fallbackFocused = FocusedExtraction(
                    element: focused,
                    text: nil,
                    range: extracted.range,
                    markerRange: extracted.markerRange
                )
                fallbackRole = self.copyStringAttribute(focused, attribute: AXAttr.role)
                // Walk up AXParent chain (e.g. focused AXLink/AXStaticText/AXGroup inside deep Chrome AXWebArea).
                if let ancestorMatch = self.extractSelectedTextFromAncestors(
                    startingAt: focused,
                    maxHops: 64,
                    deadline: deadline,
                    perElementTimeout: Float(timeout),
                    visitedAncestors: &visitedAncestors
                ) {
                    return ancestorMatch
                }
            }

            // O(1) hit-test along `[mouseLocation, dragStartLocation, midpoint]` — jumps straight into
            // Chrome/Electron AXWebArea and recovers when mouseUp drifted beyond text onto margins or
            // floating selection overlays (e.g. `Quote` buttons).
            for point in candidatePoints {
                guard CFAbsoluteTimeGetCurrent() < deadline else { break }
                let quartzPt = ScreenCoordinateConverter.appKitToQuartz(point: point)
                var hitElement: AXUIElement?
                guard AXUIElementCopyElementAtPosition(
                    appElement,
                    Float(quartzPt.x),
                    Float(quartzPt.y),
                    &hitElement
                ) == .success, let hit = hitElement else {
                    continue
                }
                AXUIElementSetMessagingTimeout(hit, Float(timeout))
                if self.copyStringAttribute(hit, attribute: AXAttr.subrole) == "AXSecureTextField" {
                    sawSecureField = true
                }
                let extracted = self.extractSelectedTextAndRange(from: hit)
                if let text = extracted.text, !text.isEmpty {
                    return FocusedExtraction(
                        element: hit,
                        text: text,
                        range: extracted.range,
                        markerRange: extracted.markerRange
                    )
                }
                if let ancestorMatch = self.extractSelectedTextFromAncestors(
                    startingAt: hit,
                    maxHops: 64,
                    deadline: deadline,
                    perElementTimeout: Float(timeout),
                    visitedAncestors: &visitedAncestors
                ) {
                    return ancestorMatch
                }
                let hitRole = self.copyStringAttribute(hit, attribute: AXAttr.role)
                if fallbackFocused == nil || Self.shouldPreferHitFallback(currentFallbackRole: fallbackRole, candidateHitRole: hitRole) {
                    fallbackFocused = FocusedExtraction(
                        element: hit,
                        text: nil,
                        range: extracted.range,
                        markerRange: extracted.markerRange
                    )
                    fallbackRole = hitRole
                }
            }

            return fallbackFocused
        }

        if let initial = probeSelectionCandidates() {
            selectedElement = initial.element
            selectedText = initial.text
            selectedRangeValue = initial.range
            selectedMarkerRange = initial.markerRange
        }

        // 2. For Chromium/Electron apps whose AX tree stays dormant until activated, enable
        // `AXManualAccessibility` first (preferred, zero VoiceOver animation side effects) and fall
        // back to `AXEnhancedUserInterface`, then re-probe focused + hit-tested AXWebArea within `deadline`.
        if (selectedText == nil || selectedText?.isEmpty == true),
           CFAbsoluteTimeGetCurrent() < deadline {
            let activation = await Self.activateEnhancedAccessibilityIfNeeded(
                bundleIdentifier: effectiveBundleID,
                initialSelectedText: selectedText,
                hasEnhancedUserInterface: hasEnhancedAX,
                readBool: { attr in
                    self.copyBoolAttribute(appElement, attribute: attr)
                },
                setBool: { attr, value in
                    self.setBoolAttribute(appElement, attribute: attr, value: value)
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
                selectedText = recovered.text
                selectedRangeValue = recovered.range
                selectedMarkerRange = recovered.markerRange
            } else if isEnhancedAXTarget,
                      activation.activatedAttribute == nil,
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
                        selectedText = text
                        selectedRangeValue = settled.range
                        selectedMarkerRange = settled.markerRange
                        break
                    }
                }
            }
        }

        // 3. Bounded breadth-first traversal (pruning toolbar/tab/menu chrome) when focused + hit-test
        // didn't expose selected text directly.
        if (selectedText == nil || selectedText?.isEmpty == true),
           CFAbsoluteTimeGetCurrent() < deadline {
            let rootElement = copyElementAttribute(appElement, attribute: AXAttr.focusedWindow)
                ?? copyElementAttribute(appElement, attribute: AXAttr.mainWindow)
                ?? appElement
            let effectiveMaxDepth = isEnhancedAXTarget ? max(maxDepth, 8) : maxDepth

            if let found = searchForSelectedText(
                root: rootElement,
                maxDepth: effectiveMaxDepth,
                maxVisits: maxElementVisits,
                deadline: deadline,
                perElementTimeout: Float(timeout)
            ) {
                selectedElement = found.element
                selectedText = found.text
                selectedRangeValue = found.range
                selectedMarkerRange = found.markerRange
            }
        }

        let windowTitle = resolveWindowTitle(appElement: appElement)
        let menuDeadline = max(deadline, CFAbsoluteTimeGetCurrent() + min(timeout, 0.2))
        let capabilities = inspectMenuBarCapabilities(appElement: appElement, deadline: menuDeadline)

        let target = selectedElement
        let role = target.flatMap { copyStringAttribute($0, attribute: AXAttr.role) }
        let subrole = target.flatMap { copyStringAttribute($0, attribute: AXAttr.subrole) }
        let isSecure = sawSecureField || (subrole == "AXSecureTextField")
        let isEditable = determineEditable(element: target, role: role, capabilities: capabilities)
        let isAddressBar = detectAddressBar(element: target, role: role)

        var bounds: ScreenRect?
        var hasRich = false
        if let target, !isSecure {
            if let selectedRangeValue {
                bounds = extractBounds(element: target, rangeValue: selectedRangeValue)
                hasRich = checkRichAttributes(element: target, rangeValue: selectedRangeValue)
            }
            if bounds == nil, let selectedMarkerRange {
                bounds = extractBounds(element: target, markerRange: selectedMarkerRange)
            }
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

        guard BuiltInPolicyCatalog.requiresEnhancedAccessibilityActivation(bundleIdentifier: bundleIdentifier),
              hasTimeRemaining() else {
            return EnhancedAccessibilityActivationResult(
                payload: nil,
                hasEnhancedUserInterface: hasEnhancedUserInterface,
                activatedAttribute: nil
            )
        }

        let isElectron = BuiltInPolicyCatalog.isElectronApp(bundleIdentifier: bundleIdentifier)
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
            if role == "AXWindow" {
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
            if role == "AXWindow" {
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

            let extracted = extractSelectedTextAndRange(from: current)
            if let text = extracted.text, !text.isEmpty {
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
        let cutEnabled = found.cut.map(isElementEnabled) ?? false
        let pasteEnabled = found.paste.map(isElementEnabled) ?? false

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

    private func determineEditable(
        element: AXUIElement?,
        role: String?,
        capabilities: AccessibilityCapabilities
    ) -> Bool {
        if capabilities.canCut || capabilities.canPaste {
            return true
        }
        guard let element else { return false }
        if role == "AXTextField" || role == "AXTextArea" || role == "AXComboBox" {
            var settable = DarwinBoolean(false)
            if AXUIElementIsAttributeSettable(element, AXAttr.value as CFString, &settable) == .success {
                return settable.boolValue
            }
            return true
        }
        return false
    }

    private func detectAddressBar(element: AXUIElement?, role: String?) -> Bool {
        guard let element, role == "AXTextField" || role == "AXComboBox" else {
            return false
        }
        let identifier = (copyStringAttribute(element, attribute: AXAttr.identifier) ?? "").lowercased()
        let desc = (copyStringAttribute(element, attribute: AXAttr.description) ?? "").lowercased()
        let title = (copyStringAttribute(element, attribute: AXAttr.title) ?? "").lowercased()
        let combined = "\(identifier) \(desc) \(title)"
        return combined.contains("address") || combined.contains("location") || combined.contains("url")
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

    public func grabSelection(
        trigger: TriggerKind,
        preferredStrategies: [GrabStrategy],
        environment: EnvironmentContext,
        cancellation: CancellationToken
    ) async throws -> SelectionContext? {
        try cancellation.throwIfCancelled()
        let config = configurationProvider()

        let probe = await accessibility.probeFocusedSelection(
            processIdentifier: environment.processIdentifier,
            bundleIdentifier: environment.bundleIdentifier,
            mouseLocation: environment.mouseLocation,
            dragStartLocation: environment.mouseDownLocation,
            timeout: config.axTimeout,
            maxDepth: config.axSearchDepth,
            maxElementVisits: config.axElementVisitLimit
        )
        try cancellation.throwIfCancelled()

        if environment.isSecureField || probe.isSecure {
            return nil
        }

        let hasDirectSelectedText = probe.selectedText.map { !$0.isEmpty } ?? false
        let hasBrowserEnabledCopy = BuiltInPolicyCatalog.isKnownBrowser(bundleIdentifier: environment.bundleIdentifier)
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

        var enrichedEnv = environment
        enrichedEnv.isEditableField = enrichedEnv.isEditableField || probe.isEditable
        enrichedEnv.isAddressBarFocused = enrichedEnv.isAddressBarFocused || probe.isAddressBarFocused
        if enrichedEnv.windowTitle == nil {
            enrichedEnv.windowTitle = probe.windowTitle
        }

        let strategies = preferredStrategies.isEmpty ? DefaultsStore.defaultGrabOrder : preferredStrategies

        for strategy in strategies {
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
                case .empty:
                    continue
                }

            case .blindKeyboard:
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
                case .empty:
                    continue
                }
            }
        }

        return nil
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
        guard let text = probe.selectedText, !text.isEmpty else {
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

        let context = SelectionContext(
            text: text,
            html: nil,
            rtfData: nil,
            trigger: trigger,
            grabStrategy: .accessibility,
            environment: environment,
            extracted: analysis.extracted,
            stats: analysis.stats,
            selectionBounds: probe.selectionBounds,
            anchorPoint: environment.mouseLocation,
            canCopy: effectiveCanCopy,
            canCut: probe.capabilities.canCut,
            canPaste: probe.capabilities.canPaste,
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

        if let savedSnapshot, shouldRestore {
            scheduleRestore(
                snapshot: savedSnapshot,
                capturedChangeCount: updatedChangeCount,
                delay: config.pasteboardRestoreDelay
            )
        }

        guard let text = rawText, !text.isEmpty else {
            return .empty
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

        let context = SelectionContext(
            text: text,
            html: analysis.sanitizedHTML,
            rtfData: analysis.sanitizedRTFData,
            trigger: trigger,
            grabStrategy: strategy,
            environment: environment,
            extracted: analysis.extracted,
            stats: analysis.stats,
            selectionBounds: probe.selectionBounds,
            anchorPoint: environment.mouseLocation,
            canCopy: true,
            canCut: probe.capabilities.canCut,
            canPaste: probe.capabilities.canPaste,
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
        let task = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            _ = await pasteboard.restoreIfUnchanged(snapshot, expectedChangeCount: capturedChangeCount)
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
