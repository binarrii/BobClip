import AppKit
import BobClipCore
import ExtensionsRuntime
import Foundation

/// Classified payload dropped onto the BobClip status-bar item.
public enum StatusItemDropPayload: Sendable, Equatable {
    case extensionFiles([URL])
    case snippetText(String)
    case unsupported
}

/// Validates and routes extension packages or snippet headers dragged onto the menu bar status item.
public enum StatusItemDropHandler: Sendable {
    public static let supportedFileExtensions: Set<String> = [
        "bobclipext",
        "popclipext",
        "popclipextz",
        "bobclipextz",
        "bobcliptxt",
        "popcliptxt",
        "bobclipconfig",
        "popclipconfig",
        "js",
        "ts",
        "yaml",
        "yml",
        "json"
    ]

    public static func classify(urls: [URL], text: String?) -> StatusItemDropPayload {
        let matchingFiles = urls.filter { url in
            supportedFileExtensions.contains(url.pathExtension.lowercased())
        }
        if !matchingFiles.isEmpty {
            return .extensionFiles(matchingFiles)
        }

        if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty,
           (ExtensionParser.detectInceptionSnippet(in: text) != nil || (try? ExtensionParser.parseSnippet(text)) != nil) {
            return .snippetText(text)
        }

        return .unsupported
    }

    @MainActor
    public static func extractFromPasteboard(_ pasteboard: NSPasteboard) -> StatusItemDropPayload {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
        let text = pasteboard.string(forType: .string)
        return classify(urls: urls, text: text)
    }
}

/// Drag-and-drop overlay view attached to the status bar button while still forwarding clicks.
@MainActor
private final class StatusItemDropOverlayView: NSView {
    var onClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    var onDropPayload: ((StatusItemDropPayload) -> Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .string])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL, .string])
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let payload = StatusItemDropHandler.extractFromPasteboard(sender.draggingPasteboard)
        switch payload {
        case .extensionFiles, .snippetText:
            return .copy
        case .unsupported:
            return []
        }
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let payload = StatusItemDropHandler.extractFromPasteboard(sender.draggingPasteboard)
        return onDropPayload?(payload) ?? false
    }
}

/// Manages BobClip's toggleable menu-bar status item, menu actions, and drag-and-drop extension installer.
@MainActor
public final class StatusItemController: NSObject {
    public struct Callbacks: Sendable {
        public var onToggleEnabled: @MainActor @Sendable (Bool) -> Void
        public var onPopupAgain: @MainActor @Sendable () -> Void
        public var onOpenSettings: @MainActor @Sendable () -> Void
        public var onOpenAbout: @MainActor @Sendable () -> Void
        public var onOpenIconPicker: @MainActor @Sendable () -> Void
        public var onOpenDebugConsole: @MainActor @Sendable () -> Void
        public var onDropFiles: @MainActor @Sendable ([URL]) -> Void
        public var onDropSnippet: @MainActor @Sendable (String) -> Void
        public var onQuit: @MainActor @Sendable () -> Void

        public init(
            onToggleEnabled: @escaping @MainActor @Sendable (Bool) -> Void = { _ in },
            onPopupAgain: @escaping @MainActor @Sendable () -> Void = {},
            onOpenSettings: @escaping @MainActor @Sendable () -> Void = {},
            onOpenAbout: @escaping @MainActor @Sendable () -> Void = {},
            onOpenIconPicker: @escaping @MainActor @Sendable () -> Void = {},
            onOpenDebugConsole: @escaping @MainActor @Sendable () -> Void = {},
            onDropFiles: @escaping @MainActor @Sendable ([URL]) -> Void = { _ in },
            onDropSnippet: @escaping @MainActor @Sendable (String) -> Void = { _ in },
            onQuit: @escaping @MainActor @Sendable () -> Void = { NSApp.terminate(nil) }
        ) {
            self.onToggleEnabled = onToggleEnabled
            self.onPopupAgain = onPopupAgain
            self.onOpenSettings = onOpenSettings
            self.onOpenAbout = onOpenAbout
            self.onOpenIconPicker = onOpenIconPicker
            self.onOpenDebugConsole = onOpenDebugConsole
            self.onDropFiles = onDropFiles
            self.onDropSnippet = onDropSnippet
            self.onQuit = onQuit
        }
    }

    private let defaultsStore: DefaultsStore
    private var callbacks: Callbacks
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var enabledMenuItem: NSMenuItem?
    private var popupAgainMenuItem: NSMenuItem?
    private var settingsMenuItem: NSMenuItem?
    private var aboutMenuItem: NSMenuItem?
    private var iconPickerMenuItem: NSMenuItem?
    private var debugConsoleMenuItem: NSMenuItem?
    private var quitMenuItem: NSMenuItem?
    private var isEnabledState: Bool
    private nonisolated(unsafe) var languageObserver: NSObjectProtocol?

    public init(
        defaultsStore: DefaultsStore = .shared,
        callbacks: Callbacks = Callbacks()
    ) {
        self.defaultsStore = defaultsStore
        self.callbacks = callbacks
        self.isEnabledState = defaultsStore.isEnabled
        super.init()
        languageObserver = NotificationCenter.default.addObserver(
            forName: .bobClipLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshLocalizedTitles()
            }
        }
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    public var isVisible: Bool {
        statusItem != nil
    }

    public func setCallbacks(_ callbacks: Callbacks) {
        self.callbacks = callbacks
    }

    public func setVisible(_ visible: Bool) {
        if visible {
            installStatusItemIfNeeded()
        } else {
            removeStatusItem()
        }
    }

    public func updateEnabledState(_ enabled: Bool) {
        isEnabledState = enabled
        enabledMenuItem?.state = enabled ? .on : .off
        if let button = statusItem?.button {
            button.image = Self.makeMenuBarIcon(enabled: enabled)
            button.appearsDisabled = !enabled
        }
    }

    /// Renders a monochrome template menu bar icon (`18x18` pt) echoing the BobClip app icon:
    /// a floating capsule speech bubble with bottom caret and 3 action glyphs (copy, search, sparkle)
    /// hovering above a highlighted text selection pill and an I-beam cursor.
    public static func makeMenuBarIcon(enabled: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            // 1. Speech bubble capsule (top half: x 1.0..17.0, y 8.6..16.4) + bottom-center caret (tip at y=6.5)
            let bubbleMinX: CGFloat = 1.0
            let bubbleMaxX: CGFloat = 17.0
            let bubbleMinY: CGFloat = 8.6
            let bubbleMaxY: CGFloat = 16.4
            let radius: CGFloat = 3.8
            let caretHalfW: CGFloat = 1.7
            let caretTipY: CGFloat = 6.5
            let cx: CGFloat = 9.0

            let bubblePath = NSBezierPath()
            bubblePath.move(to: NSPoint(x: bubbleMinX + radius, y: bubbleMinY))
            bubblePath.line(to: NSPoint(x: cx - caretHalfW, y: bubbleMinY))
            bubblePath.line(to: NSPoint(x: cx, y: caretTipY))
            bubblePath.line(to: NSPoint(x: cx + caretHalfW, y: bubbleMinY))
            bubblePath.line(to: NSPoint(x: bubbleMaxX - radius, y: bubbleMinY))
            bubblePath.appendArc(
                withCenter: NSPoint(x: bubbleMaxX - radius, y: bubbleMinY + radius),
                radius: radius,
                startAngle: 270,
                endAngle: 0
            )
            bubblePath.line(to: NSPoint(x: bubbleMaxX, y: bubbleMaxY - radius))
            bubblePath.appendArc(
                withCenter: NSPoint(x: bubbleMaxX - radius, y: bubbleMaxY - radius),
                radius: radius,
                startAngle: 0,
                endAngle: 90
            )
            bubblePath.line(to: NSPoint(x: bubbleMinX + radius, y: bubbleMaxY))
            bubblePath.appendArc(
                withCenter: NSPoint(x: bubbleMinX + radius, y: bubbleMaxY - radius),
                radius: radius,
                startAngle: 90,
                endAngle: 180
            )
            bubblePath.line(to: NSPoint(x: bubbleMinX, y: bubbleMinY + radius))
            bubblePath.appendArc(
                withCenter: NSPoint(x: bubbleMinX + radius, y: bubbleMinY + radius),
                radius: radius,
                startAngle: 180,
                endAngle: 270
            )
            bubblePath.close()

            let cy: CGFloat = (bubbleMinY + bubbleMaxY) * 0.5

            if enabled {
                NSColor.black.setFill()
                bubblePath.fill()

                // Punch out 3 crisp mini-glyphs inside the bubble (Copy, Search, Sparkle)
                if let ctx = NSGraphicsContext.current {
                    ctx.saveGraphicsState()
                    ctx.compositingOperation = .clear
                    NSColor.black.setFill()
                    NSColor.black.setStroke()

                    // Left: Copy rounded square
                    let copyRect = NSRect(x: 4.9 - 1.25, y: cy - 1.25, width: 2.5, height: 2.5)
                    NSBezierPath(roundedRect: copyRect, xRadius: 0.6, yRadius: 0.6).fill()

                    // Center: Magnifying glass circle + diagonal handle
                    let searchCenter = NSPoint(x: 8.75, y: cy + 0.25)
                    let lens = NSBezierPath(
                        ovalIn: NSRect(x: searchCenter.x - 1.15, y: searchCenter.y - 1.15, width: 2.3, height: 2.3)
                    )
                    lens.lineWidth = 0.9
                    lens.stroke()
                    let handle = NSBezierPath()
                    handle.move(to: NSPoint(x: searchCenter.x + 0.75, y: searchCenter.y - 0.75))
                    handle.line(to: NSPoint(x: searchCenter.x + 1.65, y: searchCenter.y - 1.65))
                    handle.lineWidth = 0.95
                    handle.lineCapStyle = .round
                    handle.stroke()

                    // Right: 4-point Sparkle star
                    let sx: CGFloat = 13.15
                    let sy: CGFloat = cy
                    let outerR: CGFloat = 1.65
                    let innerR: CGFloat = 0.52
                    let sparkle = NSBezierPath()
                    sparkle.move(to: NSPoint(x: sx, y: sy + outerR))
                    sparkle.line(to: NSPoint(x: sx + innerR, y: sy + innerR))
                    sparkle.line(to: NSPoint(x: sx + outerR, y: sy))
                    sparkle.line(to: NSPoint(x: sx + innerR, y: sy - innerR))
                    sparkle.line(to: NSPoint(x: sx, y: sy - outerR))
                    sparkle.line(to: NSPoint(x: sx - innerR, y: sy - innerR))
                    sparkle.line(to: NSPoint(x: sx - outerR, y: sy))
                    sparkle.line(to: NSPoint(x: sx - innerR, y: sy + innerR))
                    sparkle.close()
                    sparkle.fill()

                    ctx.restoreGraphicsState()
                }
            } else {
                NSColor.black.setStroke()
                bubblePath.lineWidth = 1.25
                bubblePath.lineJoinStyle = .round
                bubblePath.stroke()

                NSColor.black.withAlphaComponent(0.7).setFill()
                for dotX in [4.9, 9.0, 13.1] as [CGFloat] {
                    NSBezierPath(ovalIn: NSRect(x: dotX - 0.75, y: cy - 0.75, width: 1.5, height: 1.5)).fill()
                }
            }

            // 2. Text selection highlight pill at bottom-left
            let selectionRect = NSRect(x: 1.5, y: 1.8, width: 11.2, height: 3.0)
            NSColor.black.withAlphaComponent(enabled ? 0.52 : 0.35).setFill()
            NSBezierPath(roundedRect: selectionRect, xRadius: 1.0, yRadius: 1.0).fill()

            // 3. Crisp I-beam cursor at bottom-right
            let ibeamX: CGFloat = 15.4
            let ibeamBottomY: CGFloat = 1.5
            let ibeamTopY: CGFloat = 5.1
            let serifHalfW: CGFloat = 1.3
            let ibeam = NSBezierPath()
            ibeam.move(to: NSPoint(x: ibeamX, y: ibeamBottomY))
            ibeam.line(to: NSPoint(x: ibeamX, y: ibeamTopY))
            ibeam.move(to: NSPoint(x: ibeamX - serifHalfW, y: ibeamBottomY))
            ibeam.line(to: NSPoint(x: ibeamX + serifHalfW, y: ibeamBottomY))
            ibeam.move(to: NSPoint(x: ibeamX - serifHalfW, y: ibeamTopY))
            ibeam.line(to: NSPoint(x: ibeamX + serifHalfW, y: ibeamTopY))
            ibeam.lineWidth = 1.15
            ibeam.lineCapStyle = .round
            NSColor.black.setStroke()
            ibeam.stroke()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "BobClip"
        return image
    }

    private func installStatusItemIfNeeded() {
        if statusItem != nil { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = buildMenu()
        self.menu = menu
        self.statusItem = item

        if let button = item.button {
            button.image = Self.makeMenuBarIcon(enabled: isEnabledState)
            button.toolTip = BobClipL10n.shared.string("menu.tooltip")

            let overlay = StatusItemDropOverlayView(frame: button.bounds)
            overlay.autoresizingMask = [.width, .height]
            overlay.onClick = { [weak self] in
                self?.presentMenu()
            }
            overlay.onRightClick = { [weak self] in
                self?.presentMenu()
            }
            overlay.onDropPayload = { [weak self] payload in
                guard let self else { return false }
                switch payload {
                case .extensionFiles(let urls):
                    self.callbacks.onDropFiles(urls)
                    return true
                case .snippetText(let snippet):
                    self.callbacks.onDropSnippet(snippet)
                    return true
                case .unsupported:
                    return false
                }
            }
            button.addSubview(overlay)
        }

        updateEnabledState(isEnabledState)
    }

    private func removeStatusItem() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
        menu = nil
        enabledMenuItem = nil
        popupAgainMenuItem = nil
        settingsMenuItem = nil
        aboutMenuItem = nil
        iconPickerMenuItem = nil
        debugConsoleMenuItem = nil
        quitMenuItem = nil
    }

    private func presentMenu() {
        guard let statusItem, let menu else { return }
        refreshLocalizedTitles()
        enabledMenuItem?.state = isEnabledState ? .on : .off
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let l10n = BobClipL10n.shared

        let enableItem = NSMenuItem(
            title: l10n.string("menu.enable"),
            action: #selector(handleToggleEnabled),
            keyEquivalent: ""
        )
        enableItem.target = self
        enableItem.state = isEnabledState ? .on : .off
        menu.addItem(enableItem)
        self.enabledMenuItem = enableItem

        let popupAgainItem = NSMenuItem(
            title: l10n.string("menu.popup_again"),
            action: #selector(handlePopupAgain),
            keyEquivalent: ""
        )
        popupAgainItem.target = self
        menu.addItem(popupAgainItem)
        self.popupAgainMenuItem = popupAgainItem

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: l10n.string("menu.settings"),
            action: #selector(handleOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)
        self.settingsMenuItem = settingsItem

        let aboutItem = NSMenuItem(
            title: l10n.string("menu.about"),
            action: #selector(handleOpenAbout),
            keyEquivalent: ""
        )
        aboutItem.target = self
        menu.addItem(aboutItem)
        self.aboutMenuItem = aboutItem

        let iconPickerItem = NSMenuItem(
            title: l10n.string("menu.icon_picker"),
            action: #selector(handleOpenIconPicker),
            keyEquivalent: ""
        )
        iconPickerItem.target = self
        menu.addItem(iconPickerItem)
        self.iconPickerMenuItem = iconPickerItem

        let debugConsoleItem = NSMenuItem(
            title: l10n.string("menu.debug_console"),
            action: #selector(handleOpenDebugConsole),
            keyEquivalent: ""
        )
        debugConsoleItem.target = self
        menu.addItem(debugConsoleItem)
        self.debugConsoleMenuItem = debugConsoleItem

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: l10n.string("menu.quit"),
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
        self.quitMenuItem = quitItem

        return menu
    }

    public func refreshLocalizedTitles() {
        let l10n = BobClipL10n.shared
        statusItem?.button?.toolTip = l10n.string("menu.tooltip")
        enabledMenuItem?.title = l10n.string("menu.enable")
        popupAgainMenuItem?.title = l10n.string("menu.popup_again")
        settingsMenuItem?.title = l10n.string("menu.settings")
        aboutMenuItem?.title = l10n.string("menu.about")
        iconPickerMenuItem?.title = l10n.string("menu.icon_picker")
        debugConsoleMenuItem?.title = l10n.string("menu.debug_console")
        quitMenuItem?.title = l10n.string("menu.quit")
    }

    // MARK: - Menu Actions

    @objc public func handleToggleEnabled() {
        let next = !isEnabledState
        updateEnabledState(next)
        callbacks.onToggleEnabled(next)
    }

    @objc public func handlePopupAgain() {
        callbacks.onPopupAgain()
    }

    @objc public func handleOpenSettings() {
        callbacks.onOpenSettings()
    }

    @objc public func handleOpenAbout() {
        callbacks.onOpenAbout()
    }

    @objc public func handleOpenIconPicker() {
        callbacks.onOpenIconPicker()
    }

    @objc public func handleOpenDebugConsole() {
        callbacks.onOpenDebugConsole()
    }

    @objc public func handleQuit() {
        callbacks.onQuit()
    }
}
