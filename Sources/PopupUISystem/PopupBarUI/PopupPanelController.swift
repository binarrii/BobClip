import AppKit
import ApplicationServices
import BobClipCore
import CoreGraphics
import Foundation

/// Floating, non-activating `NSPanel` popup bar with speech-bubble caret, nested submenus,
/// live modifier tracking, hover-to-reveal folders, and full keyboard navigation.
@MainActor
public final class PopupPanelController: NSObject {
    public typealias ActionTriggerHandler = @MainActor @Sendable (PopupBarItemDescriptor, ModifierFlags) -> Void
    public typealias DismissHandler = @MainActor @Sendable () -> Void
    public typealias ItemEditHandler = @MainActor @Sendable (PopupBarItemDescriptor) -> Void

    private final class NonActivatingPopupPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let iconRenderer: IconRenderer
    private let accessibilityTrustProvider: @Sendable () -> Bool
    public var privilegedMonitorInstallerOverride: (@MainActor () -> (flags: Any?, key: Any?)?)?
    private var panel: NonActivatingPopupPanel?
    private var bubbleView: PopupBubbleView?

    private var navigationState: PopupMenuNavigationState?
    private var currentContext: SelectionContext?
    private var activeTheme: PopupTheme = .auto
    private var activePosition: PopupPosition = .above
    private var activeMetrics: PopupMetrics = PopupMetrics(size: .normal)
    private var activeModifiers: ModifierFlags = []
    private var activeCoordinateSpace: PopupCoordinateSpace = .appKit
    private weak var activeEditorPopover: LayoutItemEditorPopover?

    private var onTriggerAction: ActionTriggerHandler?
    private var onDismiss: DismissHandler?
    private var onEditItem: ItemEditHandler?

    nonisolated(unsafe) private var globalMouseMonitor: Any?
    nonisolated(unsafe) private var localMouseMonitor: Any?
    nonisolated(unsafe) private var globalKeyMonitor: Any?
    nonisolated(unsafe) private var localKeyMonitor: Any?
    nonisolated(unsafe) private var globalFlagsMonitor: Any?
    nonisolated(unsafe) private var localFlagsMonitor: Any?

    private var hoverTask: Task<Void, Never>?
    private var iconRenderTask: Task<Void, Never>?
    private var deferredOutsideDismissTask: Task<Void, Never>?
    private var renderedIconsBySlotID: [String: NSImage] = [:]

    public var dismissOnTyping: Bool = true
    public var folderHoverDwellDuration: TimeInterval = 0.22
    public var deferredMultiClickDismissDuration: TimeInterval = 0.35

    public init(
        iconRenderer: IconRenderer = IconRenderer(),
        accessibilityTrustProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() }
    ) {
        self.iconRenderer = iconRenderer
        self.accessibilityTrustProvider = accessibilityTrustProvider
        super.init()
    }

    deinit {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m) }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m) }
        if let m = globalKeyMonitor { NSEvent.removeMonitor(m) }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m) }
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m) }
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// Returns `true` when an outside multi-click continuation (`clickCount >= 2` near the active
    /// selection) has deferred panel dismissal so a follow-up `show(...)` can update in-place without flashing.
    public var hasPendingDeferredDismiss: Bool {
        deferredOutsideDismissTask != nil
    }

    /// Returns `true` when privileged global keyboard/modifier monitors are currently installed.
    public var hasPrivilegedGlobalKeyMonitor: Bool {
        globalKeyMonitor != nil || globalFlagsMonitor != nil
    }

    /// Screen-space frame of the popup panel while visible (AppKit coordinates).
    public var panelFrame: NSRect? {
        guard let panel, panel.isVisible else { return nil }
        return panel.frame
    }

    public var currentNavigationState: PopupMenuNavigationState? {
        navigationState
    }

    /// Shows the popup bar positioned above or below `context.selectionBounds`.
    public func show(
        items: [PopupBarItemDescriptor],
        for context: SelectionContext,
        coordinateSpace: PopupCoordinateSpace = .appKit,
        theme: PopupTheme = DefaultsStore.shared.popupTheme,
        position: PopupPosition = DefaultsStore.shared.popupPosition,
        size: PopupSize = DefaultsStore.shared.popupSize,
        presentation: PresentationMode = DefaultsStore.shared.presentationMode,
        showActionLabels: Bool = DefaultsStore.shared.showActionLabels,
        maxActionsPerRow: Int = DefaultsStore.shared.maxActionsPerRow,
        maxWidth: Double = 520,
        onTriggerAction: @escaping ActionTriggerHandler,
        onDismiss: DismissHandler? = nil,
        onEditItem: ItemEditHandler? = nil
    ) {
        deferredOutsideDismissTask?.cancel()
        deferredOutsideDismissTask = nil
        self.currentContext = context
        self.activeCoordinateSpace = coordinateSpace
        self.activeTheme = theme
        self.activePosition = position
        self.activeMetrics = PopupMetrics(size: size)
        self.activeModifiers = Self.currentModifierFlags()
        self.onTriggerAction = onTriggerAction
        self.onDismiss = onDismiss
        self.onEditItem = onEditItem

        let config = PopupLayoutConfiguration(
            maxWidth: maxWidth,
            maxActionsPerRow: maxActionsPerRow,
            popupSize: size,
            globalPresentation: presentation,
            showActionLabels: showActionLabels,
            itemSpacing: Double(activeMetrics.itemSpacing),
            horizontalPadding: Double(activeMetrics.padding),
            activeModifiers: activeModifiers
        )
        let state = PopupMenuNavigationState(rootItems: items, configuration: config)
        self.navigationState = state

        guard state.currentPage != nil else {
            dismiss()
            return
        }

        ensurePanel()
        renderedIconsBySlotID.removeAll()
        populateImmediateIconsForCurrentPage()
        rebuildContentAndPosition(preferredPosition: position)
        installEventMonitors()
        prefetchCurrentPageIcons()
    }

    /// Updates items or appearance while already visible.
    public func refreshLayout(preferredPosition: PopupPosition? = nil) {
        guard navigationState != nil else { return }
        if let preferredPosition {
            activePosition = preferredPosition
        }
        renderedIconsBySlotID.removeAll()
        populateImmediateIconsForCurrentPage()
        rebuildContentAndPosition(preferredPosition: activePosition)
        prefetchCurrentPageIcons()
    }

    /// Anchor view inside the floating popup panel for presenting popovers.
    public var contentAnchorView: NSView? {
        panel?.contentView
    }

    /// Returns the slot view and bounds rectangle for a given `layoutItemID`, falling back to the popup container view.
    public func anchorTarget(forLayoutItemID layoutItemID: UUID) -> (view: NSView, rect: NSRect)? {
        guard let bubbleView, let panel, panel.isVisible else { return nil }
        if let slotView = bubbleView.slotView(forLayoutItemID: layoutItemID) {
            return (slotView, slotView.bounds)
        }
        return (bubbleView, bubbleView.bounds)
    }

    /// Alias matching `AppCoordinator` inline popover anchoring.
    public func anchor(forLayoutItemID layoutItemID: UUID) -> (view: NSView, rect: NSRect)? {
        anchorTarget(forLayoutItemID: layoutItemID)
    }

    /// Presents `LayoutItemEditorPopover` anchored directly to the popup slot/container (works even when Settings is closed).
    @discardableResult
    public func showInlineEditor(
        _ editorPopover: LayoutItemEditorPopover = LayoutItemEditorPopover(),
        for item: LayoutItemModel,
        defaultTitle: String? = nil,
        preferredEdge: NSRectEdge = .minY,
        callbacks: LayoutItemEditorPopover.Callbacks
    ) -> Bool {
        guard let anchor = anchorTarget(forLayoutItemID: item.id) else {
            return false
        }
        activeEditorPopover = editorPopover
        editorPopover.show(
            for: item,
            defaultTitle: defaultTitle,
            relativeTo: anchor.rect,
            of: anchor.view,
            preferredEdge: preferredEdge,
            callbacks: callbacks
        )
        return true
    }

    /// Dismisses the popup bar and removes active monitors.
    public func dismiss() {
        deferredOutsideDismissTask?.cancel()
        deferredOutsideDismissTask = nil
        activeEditorPopover?.close()
        activeEditorPopover = nil
        hoverTask?.cancel()
        hoverTask = nil
        iconRenderTask?.cancel()
        iconRenderTask = nil
        removeEventMonitors()
        panel?.orderOut(nil)
        navigationState = nil
        renderedIconsBySlotID.removeAll()
        onDismiss?()
    }

    /// Dispatches a keyboard navigation command programmatically (useful for testing and accessibility).
    @discardableResult
    public func dispatchKeyCommand(_ command: PopupKeyboardCommand) -> PopupNavigationOutcome {
        guard var state = navigationState else { return .none }
        let outcome = state.handleKeyCommand(command)
        self.navigationState = state

        switch outcome {
        case .movedSelection:
            bubbleView?.updateSelection(selectedSlotID: state.currentLevel.selectedSlotId)
        case .openedFolder, .closedFolder, .changedPage:
            populateImmediateIconsForCurrentPage()
            rebuildContentAndPosition(preferredPosition: activePosition)
            prefetchCurrentPageIcons()
        case .triggerAction(let item):
            let modifiers = activeModifiers
            dismiss()
            onTriggerAction?(item, modifiers)
        case .dismiss:
            dismiss()
        case .none:
            break
        }
        return outcome
    }

    // MARK: - Panel Construction & Layout

    private func ensurePanel() {
        if panel != nil { return }
        let panel = NonActivatingPopupPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 48),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let container = PopupBubbleView(frame: NSRect(x: 0, y: 0, width: 200, height: 48))
        panel.contentView = container

        self.panel = panel
        self.bubbleView = container
    }

    private func rebuildContentAndPosition(preferredPosition: PopupPosition) {
        guard let panel,
              let bubbleView,
              let state = navigationState,
              let page = state.currentPage else {
            return
        }

        let palette = PopupPalette(theme: activeTheme, systemIsDark: PopupPalette.currentSystemIsDark())
        let bubbleSize = CGSize(width: page.width, height: page.height)

        let primaryHeight = PopupGeometry.primaryScreenHeight(screenFrames: NSScreen.screens.map(\.frame))
        let anchorCG = currentContext?.anchorPoint.map { point -> CGPoint in
            switch activeCoordinateSpace {
            case .appKit: return point.cgPoint
            case .quartz: return PopupGeometry.appKitPoint(fromQuartz: point.cgPoint, primaryScreenHeight: primaryHeight)
            }
        }
        let rawBoundsCG = currentContext?.selectionBounds.map { rect -> CGRect in
            switch activeCoordinateSpace {
            case .appKit: return rect.cgRect
            case .quartz: return PopupGeometry.appKitRect(fromQuartz: rect.cgRect, primaryScreenHeight: primaryHeight)
            }
        }
        let screenFrames = NSScreen.screens.map(\.frame)
        let boundsCG = Self.sanitizedSelectionBounds(
            rawBoundsCG,
            anchorPoint: anchorCG,
            screenFrames: screenFrames,
            hasVisibleText: currentContext?.hasVisibleText ?? true,
            trigger: currentContext?.trigger
        )
        let targetScreen = Self.screenContaining(rect: boundsCG, point: anchorCG) ?? NSScreen.main
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

        let isTripleOrHigherClick = currentContext?.trigger == .multiClick
            && (currentContext?.environment.clickCount ?? 2) >= 3
        let isEmptyPointerTrigger = (currentContext?.hasVisibleText == false) && (anchorCG != nil)
        let prefersPointerTracking = isTripleOrHigherClick || isEmptyPointerTrigger

        let placement = PopupGeometry.computePlacement(
            selectionBounds: boundsCG,
            anchorPoint: anchorCG,
            bubbleSize: bubbleSize,
            caretHeight: activeMetrics.caretHeight,
            preferredPosition: preferredPosition,
            visibleFrame: visibleFrame,
            cornerRadius: activeMetrics.cornerRadius,
            prefersPointerTracking: prefersPointerTracking
        )

        bubbleView.configure(
            page: page,
            selectedSlotID: state.currentLevel.selectedSlotId,
            activeModifiers: activeModifiers,
            metrics: activeMetrics,
            palette: palette,
            caretEdge: placement.caretEdge,
            caretOffsetX: placement.caretOffsetX,
            renderedIcons: renderedIconsBySlotID,
            onClickSlot: { [weak self] slot in
                self?.handleSlotClick(slot)
            },
            onHoverSlot: { [weak self] slot, entered in
                self?.handleSlotHover(slot, entered: entered)
            },
            onRightClickSlot: { [weak self] slot in
                if let item = slot.kind.itemDescriptor {
                    self?.onEditItem?(item)
                }
            }
        )

        panel.setFrame(placement.frame, display: true)
        panel.orderFrontRegardless()
    }

    private func populateImmediateIconsForCurrentPage() {
        guard let page = navigationState?.currentPage else { return }
        let pointSize = activeMetrics.iconPointSize
        let scaleFactor = panel?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0

        for slot in page.allSlots {
            guard renderedIconsBySlotID[slot.id] == nil,
                  let item = slot.kind.itemDescriptor,
                  slot.resolvedPresentation != .textOnly,
                  let icon = item.icon else {
                continue
            }
            let parsed = ParsedIconSpecifier(specifier: icon)
            let context = item.iconContext
            let assetLoader: PackageAssetLoader?
            if let context, !context.filesByRelativePath.isEmpty {
                assetLoader = { @Sendable relativePath in context.assetData(for: relativePath) }
            } else {
                assetLoader = nil
            }
            if let image = iconRenderer.renderImmediateNSImage(
                parsed,
                pointSize: pointSize,
                scaleFactor: scaleFactor,
                tintColorHex: item.colorHex,
                packageBaseURLOverride: context?.packageBaseURL,
                packageAssetLoaderOverride: assetLoader
            ) {
                renderedIconsBySlotID[slot.id] = image
            }
        }
    }

    private func prefetchCurrentPageIcons() {
        iconRenderTask?.cancel()
        guard let page = navigationState?.currentPage else { return }

        struct IconPrefetchRequest: Sendable {
            let slotId: String
            let specifier: IconSpecifier
            let colorHex: String?
            let iconContext: PopupPackageIconContext?
        }

        let iconRequests: [IconPrefetchRequest] = page.allSlots.compactMap { slot in
            guard renderedIconsBySlotID[slot.id] == nil,
                  let item = slot.kind.itemDescriptor,
                  slot.resolvedPresentation != .textOnly,
                  let icon = item.icon else {
                return nil
            }
            return IconPrefetchRequest(
                slotId: slot.id,
                specifier: icon,
                colorHex: item.colorHex,
                iconContext: item.iconContext
            )
        }
        guard !iconRequests.isEmpty else { return }

        let pointSize = activeMetrics.iconPointSize
        let scaleFactor = Double(panel?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)

        iconRenderTask = Task { [weak self, iconRenderer] in
            guard let self else { return }
            for req in iconRequests {
                if Task.isCancelled { return }
                let parsed = ParsedIconSpecifier(specifier: req.specifier)
                let context = req.iconContext
                let assetLoader: PackageAssetLoader?
                if let context, !context.filesByRelativePath.isEmpty {
                    assetLoader = { @Sendable relativePath in context.assetData(for: relativePath) }
                } else {
                    assetLoader = nil
                }
                if let image = try? await iconRenderer.renderNSImage(
                    parsed,
                    pointSize: pointSize,
                    scaleFactor: CGFloat(scaleFactor),
                    tintColorHex: req.colorHex,
                    packageBaseURLOverride: context?.packageBaseURL,
                    packageAssetLoaderOverride: assetLoader
                ) {
                    if Task.isCancelled { return }
                    self.renderedIconsBySlotID[req.slotId] = image
                    self.bubbleView?.updateIcon(image, forSlotID: req.slotId)
                }
            }
        }
    }

    // MARK: - Interaction

    private func handleSlotClick(_ slot: PopupRenderedSlot) {
        hoverTask?.cancel()
        guard var state = navigationState else { return }
        state.selectSlot(id: slot.id)
        self.navigationState = state

        switch slot.kind {
        case .action(let item):
            let modifiers = activeModifiers
            dismiss()
            onTriggerAction?(item, modifiers)

        case .folder(let folder):
            if state.pushFolder(id: folder.id) {
                self.navigationState = state
                populateImmediateIconsForCurrentPage()
                rebuildContentAndPosition(preferredPosition: activePosition)
                prefetchCurrentPageIcons()
            }

        case .backButton:
            if state.popFolder() {
                self.navigationState = state
                populateImmediateIconsForCurrentPage()
                rebuildContentAndPosition(preferredPosition: activePosition)
                prefetchCurrentPageIcons()
            }

        case .moreButton(let target, _), .previousPageButton(let target, _):
            if state.goToPage(target) {
                self.navigationState = state
                populateImmediateIconsForCurrentPage()
                rebuildContentAndPosition(preferredPosition: activePosition)
                prefetchCurrentPageIcons()
            }

        case .separator:
            break
        }
    }

    private func handleSlotHover(_ slot: PopupRenderedSlot, entered: Bool) {
        _ = slot
        _ = entered
        hoverTask?.cancel()
    }

    // MARK: - Event Monitoring

    private func installEventMonitors() {
        removeEventMonitors()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            let clickPoint = NSEvent.mouseLocation
            let eventType = event.type
            let clickCount = (eventType == .leftMouseDown) ? max(1, event.clickCount) : 1
            Task { @MainActor [weak self] in
                self?.handleOutsideMouseEvent(
                    screenPoint: clickPoint,
                    eventType: eventType,
                    clickCount: clickCount
                )
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self else { return event }
            let mousePoint = NSEvent.mouseLocation
            if self.isPointInsideActivePopover(mousePoint) {
                return event
            }
            if let panel = self.panel, !panel.frame.contains(mousePoint) {
                let eventType = event.type
                let clickCount = (eventType == .leftMouseDown) ? max(1, event.clickCount) : 1
                self.handleOutsideMouseEvent(
                    screenPoint: mousePoint,
                    eventType: eventType,
                    clickCount: clickCount
                )
            }
            return event
        }

        // Only install global keyboard/modifier monitors when live Accessibility trust is active
        // (never relying on cached `CGPreflightListenEventAccess()` which remains true after revocation).
        if accessibilityTrustProvider() {
            if let override = privilegedMonitorInstallerOverride {
                if let installed = override() {
                    globalFlagsMonitor = installed.flags
                    globalKeyMonitor = installed.key
                }
            } else if AXIsProcessTrusted() {
                globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                    let flags = Self.modifierFlags(from: event.modifierFlags)
                    Task { @MainActor [weak self] in
                        self?.updateActiveModifiers(flags)
                    }
                }

                globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    let keyCode = event.keyCode
                    let chars = event.charactersIgnoringModifiers
                    let modifiers = event.modifierFlags
                    Task { @MainActor [weak self] in
                        self?.handleGlobalKeyDown(keyCode: keyCode, characters: chars, modifierFlags: modifiers)
                    }
                }
            }
        }

        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = Self.modifierFlags(from: event.modifierFlags)
            Task { @MainActor [weak self] in
                self?.updateActiveModifiers(flags)
            }
            return event
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            if self.handleKeyDown(event) {
                return nil
            }
            return event
        }
    }

    /// Explicitly tears down global keyboard and modifier listeners (e.g. immediately upon TCC revocation).
    public func removePrivilegedGlobalMonitors() {
        if let m = globalKeyMonitor { NSEvent.removeMonitor(m); globalKeyMonitor = nil }
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m); globalFlagsMonitor = nil }
    }

    private func removeEventMonitors() {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m); globalMouseMonitor = nil }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m); localFlagsMonitor = nil }
        removePrivilegedGlobalMonitors()
    }

    private var isPopoverActive: Bool {
        if activeEditorPopover?.isShown == true {
            return true
        }
        return panel?.childWindows?.contains(where: \.isVisible) ?? false
    }

    private func isPointInsideActivePopover(_ screenPoint: NSPoint) -> Bool {
        if activeEditorPopover?.isShown == true,
           let popoverWindow = activeEditorPopover?.popoverWindow,
           popoverWindow.frame.contains(screenPoint) {
            return true
        }
        return panel?.childWindows?.contains(where: { $0.isVisible && $0.frame.contains(screenPoint) }) ?? false
    }

    public static func shouldDeferDismissForMultiClickContinuation(
        screenPoint: NSPoint,
        eventType: NSEvent.EventType,
        clickCount: Int,
        context: SelectionContext?,
        maxAnchorDistance: CGFloat = 20.0
    ) -> Bool {
        guard eventType == .leftMouseDown, clickCount >= 2, let context else {
            return false
        }
        if let anchor = context.anchorPoint {
            let distance = hypot(screenPoint.x - CGFloat(anchor.x), screenPoint.y - CGFloat(anchor.y))
            if distance <= maxAnchorDistance {
                return true
            }
        }
        if let bounds = context.selectionBounds {
            if bounds.cgRect.insetBy(dx: -maxAnchorDistance, dy: -maxAnchorDistance).contains(screenPoint) {
                return true
            }
        }
        return false
    }

    public func handleOutsideMouseEvent(
        screenPoint: NSPoint,
        eventType: NSEvent.EventType = .leftMouseDown,
        clickCount: Int = 1
    ) {
        guard let panel, panel.isVisible else { return }
        if isPopoverActive {
            return
        }
        guard !panel.frame.contains(screenPoint) else {
            return
        }
        if Self.shouldDeferDismissForMultiClickContinuation(
            screenPoint: screenPoint,
            eventType: eventType,
            clickCount: clickCount,
            context: currentContext
        ) {
            deferredOutsideDismissTask?.cancel()
            let delayNanos = UInt64(max(0.05, deferredMultiClickDismissDuration) * 1_000_000_000)
            deferredOutsideDismissTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delayNanos)
                guard !Task.isCancelled, let self, self.isVisible else { return }
                self.dismiss()
            }
            return
        }
        dismiss()
    }

    private func updateActiveModifiers(_ flags: ModifierFlags) {
        guard flags != activeModifiers else { return }
        activeModifiers = flags
        guard var state = navigationState else { return }
        state.configuration.activeModifiers = flags
        navigationState = state

        let needsRelayoutForAlternateLabel = state.currentPage?.allSlots.contains(where: { slot in
            guard slot.resolvedPresentation != .iconOnly,
                  let item = slot.kind.itemDescriptor,
                  let alt = item.alternateTitle,
                  !alt.isEmpty else {
                return false
            }
            return true
        }) ?? false

        if needsRelayoutForAlternateLabel {
            populateImmediateIconsForCurrentPage()
            rebuildContentAndPosition(preferredPosition: activePosition)
            prefetchCurrentPageIcons()
        } else {
            bubbleView?.updateModifiers(flags)
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        if isPopoverActive {
            return false
        }
        guard let command = Self.keyboardCommand(
            keyCode: event.keyCode,
            characters: event.charactersIgnoringModifiers,
            modifierFlags: event.modifierFlags
        ) else {
            if dismissOnTyping && isPrintableTypingEvent(keyCode: event.keyCode, modifierFlags: event.modifierFlags) {
                dismiss()
            }
            return false
        }
        _ = dispatchKeyCommand(command)
        return true
    }

    private func handleGlobalKeyDown(keyCode: UInt16, characters: String?, modifierFlags: NSEvent.ModifierFlags) {
        guard isVisible else { return }
        if isPopoverActive {
            return
        }
        if let command = Self.keyboardCommand(keyCode: keyCode, characters: characters, modifierFlags: modifierFlags) {
            _ = dispatchKeyCommand(command)
        } else if dismissOnTyping && isPrintableTypingEvent(keyCode: keyCode, modifierFlags: modifierFlags) {
            dismiss()
        }
    }

    private func isPrintableTypingEvent(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        // Ignore pure modifier or function keys; dismiss on normal text typing
        let cleanMods = modifierFlags.intersection([.command, .control, .option])
        if !cleanMods.isEmpty { return false }
        return keyCode != 53 // Escape handled explicitly
    }

    private static func keyboardCommand(
        keyCode: UInt16,
        characters: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> PopupKeyboardCommand? {
        switch keyCode {
        case 123: return .moveLeft
        case 124: return .moveRight
        case 126: return .moveUp
        case 125: return .moveDown
        case 36, 76: return .selectCurrent // Return / Keypad Enter
        case 53: return .escape
        case 48:
            return modifierFlags.contains(.shift) ? .backtab : .tab
        default:
            if modifierFlags.intersection([.command, .control, .option]).isEmpty,
               let char = characters?.first,
               let digit = Int(String(char)),
               (1...9).contains(digit) {
                return .number(digit)
            }
            return nil
        }
    }

    private static func modifierFlags(from nsFlags: NSEvent.ModifierFlags) -> ModifierFlags {
        var flags: ModifierFlags = []
        if nsFlags.contains(.shift) { flags.insert(.shift) }
        if nsFlags.contains(.control) { flags.insert(.control) }
        if nsFlags.contains(.option) { flags.insert(.option) }
        if nsFlags.contains(.command) { flags.insert(.command) }
        return flags
    }

    private static func currentModifierFlags() -> ModifierFlags {
        modifierFlags(from: NSEvent.modifierFlags)
    }

    /// Rejects malformed, zero-sized, off-screen, or wildly oversized AX selection rectangles
    /// (e.g. Chromium `AXBoundsForTextMarkerRange` artifacts on scrolled/zoomed pages) so
    /// popup placement reliably falls back to `anchorPoint` near the mouse cursor.
    public static func sanitizedSelectionBounds(
        _ rect: CGRect?,
        anchorPoint: CGPoint?,
        screenFrames: [CGRect],
        hasVisibleText: Bool = true,
        trigger: TriggerKind? = nil
    ) -> CGRect? {
        guard let rect,
              !rect.isNull,
              !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.width > 0, rect.height > 0 else {
            return nil
        }
        // When no text is selected (collapsed caret / Paste-only mode) and a pointer anchor exists,
        // reject wide container frames (> 40pt) so the popup never centers over an entire input box.
        if !hasVisibleText, anchorPoint != nil, rect.width > 40 {
            return nil
        }
        if let anchorPoint {
            // Reject tiny hidden proxy rects (e.g. 1x1 / 1x16 Monaco/CodeMirror hidden textarea)
            // far from the pointer while preserving collapsed carets (`hasVisibleText == false`).
            if rect.width <= 2 && rect.height <= 4 && !rect.insetBy(dx: -24, dy: -24).contains(anchorPoint) {
                return nil
            }
            if hasVisibleText && rect.width <= 2 && !rect.insetBy(dx: -24, dy: -24).contains(anchorPoint) {
                return nil
            }
            // On stationary single-point pointer triggers, reject rects vertically disjoint from the
            // click point (e.g. Chromium/Blink Quartz (0, 0) or off-scroll DOM bounds on the same screen).
            if let trigger,
               (trigger == .multiClick || trigger == .hold || trigger == .addressBar),
               (anchorPoint.y < rect.minY - 64 || anchorPoint.y > rect.maxY + 64) {
                return nil
            }
        }
        guard !screenFrames.isEmpty else {
            return rect
        }
        guard let matchingScreen = screenFrames.first(where: { $0.intersects(rect) }) else {
            return nil
        }
        // Reject absurdly huge rects (e.g. entire AXWebArea/window bounds returned as selection bounds).
        if rect.width > matchingScreen.width * 1.1 && rect.height > matchingScreen.height * 0.85 {
            return nil
        }
        // If we have an anchor point on a specific screen and the AX bounds landed on a completely
        // different display or far away from the mouse, prefer the mouse anchor point.
        if let anchorPoint,
           let anchorScreen = screenFrames.first(where: { $0.contains(anchorPoint) }),
           !anchorScreen.intersects(rect) {
            return nil
        }
        return rect
    }

    private static func screenContaining(rect: CGRect?, point: CGPoint?) -> NSScreen? {
        if let rect, !rect.isNull {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                return screen
            }
            if let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) {
                return screen
            }
        }
        if let point {
            return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        }
        return NSScreen.main
    }
}

// MARK: - Speech-Bubble View & Slot Buttons

@MainActor
private final class PopupBubbleView: NSView {
    private var caretEdge: PopupCaretEdge = .bottom
    private var caretOffsetX: CGFloat = 40
    private var metrics: PopupMetrics = PopupMetrics(size: .normal)
    private var palette: PopupPalette = PopupPalette(theme: .auto, systemIsDark: false)
    private var slotButtons: [String: PopupSlotView] = [:]

    func configure(
        page: PopupPageLayout,
        selectedSlotID: String?,
        activeModifiers: ModifierFlags,
        metrics: PopupMetrics,
        palette: PopupPalette,
        caretEdge: PopupCaretEdge,
        caretOffsetX: CGFloat,
        renderedIcons: [String: NSImage],
        onClickSlot: @escaping @MainActor (PopupRenderedSlot) -> Void,
        onHoverSlot: @escaping @MainActor (PopupRenderedSlot, Bool) -> Void,
        onRightClickSlot: @escaping @MainActor (PopupRenderedSlot) -> Void
    ) {
        self.metrics = metrics
        self.palette = palette
        self.caretEdge = caretEdge
        self.caretOffsetX = caretOffsetX

        subviews.forEach { $0.removeFromSuperview() }
        slotButtons.removeAll()

        let caretHeight = caretEdge == .none ? 0 : metrics.caretHeight
        let bodyOriginY: CGFloat = caretEdge == .bottom ? caretHeight : 0
        let contentTopY = bodyOriginY + CGFloat(page.height) - metrics.padding

        var currentY = contentTopY
        for row in page.rows {
            let rowY = currentY - metrics.buttonHeight
            var currentX = metrics.padding

            for slot in row.slots {
                let slotFrame = NSRect(
                    x: currentX,
                    y: rowY,
                    width: CGFloat(slot.estimatedWidth),
                    height: metrics.buttonHeight
                )

                if slot.kind == .separator {
                    let sep = NSView(frame: NSRect(
                        x: slotFrame.midX - 0.5,
                        y: slotFrame.minY + 4,
                        width: 1,
                        height: max(8, slotFrame.height - 8)
                    ))
                    sep.wantsLayer = true
                    sep.layer?.backgroundColor = palette.separatorColor.cgColor
                    addSubview(sep)
                } else {
                    let slotView = PopupSlotView(
                        frame: slotFrame,
                        slot: slot,
                        metrics: metrics,
                        palette: palette,
                        activeModifiers: activeModifiers,
                        iconImage: renderedIcons[slot.id],
                        isSelected: slot.id == selectedSlotID,
                        onClick: { onClickSlot(slot) },
                        onHover: { entered in onHoverSlot(slot, entered) },
                        onRightClick: { onRightClickSlot(slot) }
                    )
                    addSubview(slotView)
                    slotButtons[slot.id] = slotView
                }

                currentX += CGFloat(slot.estimatedWidth) + metrics.itemSpacing
            }

            currentY = rowY - metrics.itemSpacing
        }

        needsDisplay = true
    }

    func updateSelection(selectedSlotID: String?) {
        for (id, view) in slotButtons {
            view.setSelected(id == selectedSlotID)
        }
    }

    func updateModifiers(_ modifiers: ModifierFlags) {
        for view in slotButtons.values {
            view.updateModifiers(modifiers)
        }
    }

    func updateIcon(_ image: NSImage, forSlotID id: String) {
        slotButtons[id]?.setIconImage(image)
    }

    func slotView(forLayoutItemID layoutItemID: UUID) -> NSView? {
        slotButtons.values.first { view in
            view.slot.kind.itemDescriptor?.layoutItemId == layoutItemID
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let caretH = caretEdge == .none ? 0 : metrics.caretHeight
        let caretW = metrics.caretWidth
        let r = metrics.cornerRadius

        let bodyRect: NSRect
        switch caretEdge {
        case .bottom:
            bodyRect = NSRect(x: 0.5, y: caretH + 0.5, width: bounds.width - 1, height: bounds.height - caretH - 1)
        case .top:
            bodyRect = NSRect(x: 0.5, y: 0.5, width: bounds.width - 1, height: bounds.height - caretH - 1)
        case .none:
            bodyRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        }

        let path = NSBezierPath()
        let minX = bodyRect.minX
        let maxX = bodyRect.maxX
        let minY = bodyRect.minY
        let maxY = bodyRect.maxY

        let cx = max(minX + r + caretW / 2, min(maxX - r - caretW / 2, caretOffsetX))

        path.move(to: NSPoint(x: minX + r, y: minY))
        if caretEdge == .bottom {
            path.line(to: NSPoint(x: cx - caretW / 2, y: minY))
            path.line(to: NSPoint(x: cx, y: minY - caretH))
            path.line(to: NSPoint(x: cx + caretW / 2, y: minY))
        }
        path.line(to: NSPoint(x: maxX - r, y: minY))
        path.appendArc(withCenter: NSPoint(x: maxX - r, y: minY + r), radius: r, startAngle: 270, endAngle: 0)
        path.line(to: NSPoint(x: maxX, y: maxY - r))
        path.appendArc(withCenter: NSPoint(x: maxX - r, y: maxY - r), radius: r, startAngle: 0, endAngle: 90)
        if caretEdge == .top {
            path.line(to: NSPoint(x: cx + caretW / 2, y: maxY))
            path.line(to: NSPoint(x: cx, y: maxY + caretH))
            path.line(to: NSPoint(x: cx - caretW / 2, y: maxY))
        }
        path.line(to: NSPoint(x: minX + r, y: maxY))
        path.appendArc(withCenter: NSPoint(x: minX + r, y: maxY - r), radius: r, startAngle: 90, endAngle: 180)
        path.line(to: NSPoint(x: minX, y: minY + r))
        path.appendArc(withCenter: NSPoint(x: minX + r, y: minY + r), radius: r, startAngle: 180, endAngle: 270)
        path.close()

        palette.backgroundColor.setFill()
        path.fill()
        palette.borderColor.setStroke()
        path.lineWidth = 1.0
        path.stroke()
    }
}

@MainActor
private final class PopupSlotView: NSView {
    let slot: PopupRenderedSlot
    private let metrics: PopupMetrics
    private let palette: PopupPalette
    private var activeModifiers: ModifierFlags
    private var isHovered: Bool = false
    private var isSelected: Bool

    private let onClick: @MainActor () -> Void
    private let onHover: @MainActor (Bool) -> Void
    private let onRightClick: @MainActor () -> Void

    private let imageView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?

    init(
        frame: NSRect,
        slot: PopupRenderedSlot,
        metrics: PopupMetrics,
        palette: PopupPalette,
        activeModifiers: ModifierFlags,
        iconImage: NSImage?,
        isSelected: Bool,
        onClick: @escaping @MainActor () -> Void,
        onHover: @escaping @MainActor (Bool) -> Void,
        onRightClick: @escaping @MainActor () -> Void
    ) {
        self.slot = slot
        self.metrics = metrics
        self.palette = palette
        self.activeModifiers = activeModifiers
        self.isSelected = isSelected
        self.onClick = onClick
        self.onHover = onHover
        self.onRightClick = onRightClick
        super.init(frame: frame)

        wantsLayer = true
        layer?.cornerRadius = max(4, metrics.cornerRadius - 2)

        setupSubviews(iconImage: iconImage)
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard slot.isSelectable else { return }
        isHovered = true
        refreshAppearance()
        onHover(true)
    }

    override func mouseExited(with event: NSEvent) {
        guard slot.isSelectable else { return }
        isHovered = false
        refreshAppearance()
        onHover(false)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let localPoint = convert(point, from: superview)
        return bounds.contains(localPoint) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        // Claim mouseDown in the non-activating floating panel so mouseUp triggers this slot.
    }

    override func mouseUp(with event: NSEvent) {
        guard slot.isSelectable else { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        // Claim rightMouseDown so rightMouseUp triggers inline item editing.
    }

    override func rightMouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onRightClick()
        }
    }

    func setSelected(_ selected: Bool) {
        isSelected = selected
        refreshAppearance()
    }

    func updateModifiers(_ modifiers: ModifierFlags) {
        activeModifiers = modifiers
        refreshLabels()
    }

    func setIconImage(_ image: NSImage) {
        imageView.image = image
        imageView.isHidden = false
    }

    private func setupSubviews(iconImage: NSImage?) {
        let tint = customTintColor ?? palette.foregroundColor

        imageView.imageScaling = .scaleProportionallyDown
        imageView.contentTintColor = tint
        imageView.translatesAutoresizingMaskIntoConstraints = false

        let isDisabledHeading = slot.kind.itemDescriptor?.isEnabled == false
        titleLabel.font = isDisabledHeading
            ? NSFont.systemFont(ofSize: max(10, metrics.fontSize - 1), weight: .semibold)
            : NSFont.systemFont(ofSize: metrics.fontSize, weight: .medium)
        titleLabel.textColor = isDisabledHeading ? palette.secondaryForegroundColor : tint
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        badgeLabel.font = NSFont.systemFont(ofSize: max(9, metrics.fontSize - 3), weight: .bold)
        badgeLabel.textColor = palette.secondaryForegroundColor
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false

        switch slot.kind {
        case .backButton:
            imageView.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")
            stack.addArrangedSubview(imageView)
        case .moreButton:
            imageView.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "More")
            stack.addArrangedSubview(imageView)
        case .previousPageButton:
            imageView.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous")
            stack.addArrangedSubview(imageView)
        case .action(let item), .folder(let item):
            let showsIcon = slot.resolvedPresentation != .textOnly
            let showsText = slot.resolvedPresentation != .iconOnly
            if showsIcon {
                imageView.image = iconImage ?? NSImage(systemSymbolName: item.kind == .folder ? "folder" : "sparkles", accessibilityDescription: item.title)
                stack.addArrangedSubview(imageView)
            }
            if showsText {
                stack.addArrangedSubview(titleLabel)
            }
            if item.kind == .folder {
                let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil) ?? NSImage())
                chevron.contentTintColor = palette.secondaryForegroundColor
                stack.addArrangedSubview(chevron)
            }
        case .separator:
            break
        }

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -3),
            imageView.widthAnchor.constraint(lessThanOrEqualToConstant: metrics.iconPointSize),
            imageView.heightAnchor.constraint(lessThanOrEqualToConstant: metrics.iconPointSize)
        ])

        refreshLabels()
    }

    private func refreshLabels() {
        guard let item = slot.kind.itemDescriptor else { return }
        let useAlternate = !activeModifiers.isEmpty && (activeModifiers.contains(.shift) || activeModifiers.contains(.option))
        let tooltipTitle = (useAlternate ? item.alternateTitle : nil) ?? item.title
        titleLabel.stringValue = PopupLayoutEngine.resolvedDisplayTitle(for: item, activeModifiers: activeModifiers)
        toolTip = tooltipTitle
    }

    private func refreshAppearance() {
        if isSelected || isHovered {
            layer?.backgroundColor = palette.highlightColor.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }

    private var customTintColor: NSColor? {
        slot.kind.itemDescriptor?.colorHex.flatMap(IconRenderer.nsColor(fromHex:))
    }
}
