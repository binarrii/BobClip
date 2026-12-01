import AppKit
import BobClipCore

/// Large Type translucent overlay window for `showResult` and `previewResult` feedback.
@MainActor
public final class LargeTextWindowController: NSObject {
    public static let shared = LargeTextWindowController()
    public typealias ActionCallback = @MainActor @Sendable (OverlayAction) -> Void

    private final class OverlayPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private final class OverlayActionButton: NSButton {
        let overlayAction: OverlayAction

        init(title: String, action overlayAction: OverlayAction, target: AnyObject?, selector: Selector?) {
            self.overlayAction = overlayAction
            super.init(frame: .zero)
            self.title = title
            self.bezelStyle = .rounded
            self.target = target
            self.action = selector
            self.contentTintColor = .white
            if case .dismiss = overlayAction {
                self.keyEquivalent = "\u{1b}"
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    private var panel: OverlayPanel?
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var onAction: ActionCallback?

    public override init() {
        super.init()
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func show(
        text: String,
        title: String? = nil,
        actions: [OverlayAction] = [],
        onAction: ActionCallback? = nil
    ) {
        self.onAction = onAction

        let effectiveActions = Self.resolvedActions(text: text, provided: actions)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let width = max(460, min(1100, screen.width * 0.88))
        let height: CGFloat = text.count > 240 ? 280 : 190
        let frame = NSRect(
            x: screen.midX - width / 2,
            y: screen.midY - height / 2,
            width: width,
            height: height
        )

        let panel = ensurePanel(frame: frame)
        panel.contentView = buildContentView(
            text: text,
            title: title,
            actions: effectiveActions,
            size: frame.size
        )
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        installMonitors()
    }

    public func dismiss() {
        removeMonitors()
        panel?.orderOut(nil)
    }

    @objc private func actionButtonTapped(_ sender: OverlayActionButton) {
        handleOverlayAction(sender.overlayAction)
    }

    private func buildContentView(
        text: String,
        title: String?,
        actions: [OverlayAction],
        size: NSSize
    ) -> NSView {
        let l10n = BobClipL10n.shared
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.appearance = NSAppearance(named: .darkAqua)
        container.wantsLayer = true
        container.layer?.cornerRadius = 18
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.84).cgColor
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 14
        rootStack.translatesAutoresizingMaskIntoConstraints = false

        if let title, !title.isEmpty {
            let titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .bold)
            titleLabel.textColor = NSColor.white.withAlphaComponent(0.8)
            titleLabel.lineBreakMode = .byTruncatingTail
            titleLabel.maximumNumberOfLines = 1
            titleLabel.translatesAutoresizingMaskIntoConstraints = false
            rootStack.addArrangedSubview(titleLabel)
            titleLabel.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        }

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let textWidth = max(100, size.width - 48)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: textWidth, height: 60))
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.textColor = .white
        textView.font = Self.resolvedTextFont(for: text)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.containerSize = NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.string = text
        scrollView.documentView = textView

        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        rootStack.addArrangedSubview(scrollView)
        scrollView.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        let actionsRow = NSStackView()
        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = 10
        actionsRow.translatesAutoresizingMaskIntoConstraints = false

        let leadingSpacer = NSView()
        leadingSpacer.translatesAutoresizingMaskIntoConstraints = false
        leadingSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        leadingSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        actionsRow.addArrangedSubview(leadingSpacer)

        for action in actions {
            let buttonTitle: String
            switch action {
            case .copyToPasteboard:
                buttonTitle = l10n.string("common.copy")
            case .pasteText:
                buttonTitle = l10n.string("common.paste")
            case .openURL:
                buttonTitle = l10n.string("common.open")
            case .dismiss:
                buttonTitle = l10n.string("common.dismiss")
            }
            let button = OverlayActionButton(
                title: buttonTitle,
                action: action,
                target: self,
                selector: #selector(actionButtonTapped(_:))
            )
            actionsRow.addArrangedSubview(button)
        }

        rootStack.addArrangedSubview(actionsRow)
        actionsRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        container.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 24),
            rootStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -24),
            rootStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            rootStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24)
        ])

        return container
    }

    private static func resolvedTextFont(for text: String) -> NSFont {
        let fontSize: CGFloat
        if text.count <= 24 {
            fontSize = 48
        } else if text.count <= 80 {
            fontSize = 34
        } else {
            fontSize = 24
        }
        let baseFont = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        if let descriptor = baseFont.fontDescriptor.withDesign(.rounded),
           let rounded = NSFont(descriptor: descriptor, size: fontSize) {
            return rounded
        }
        return baseFont
    }

    private func handleOverlayAction(_ action: OverlayAction) {
        switch action {
        case .copyToPasteboard(let string):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(string, forType: .string)
            onAction?(action)
            dismiss()
        case .pasteText:
            onAction?(action)
            dismiss()
        case .openURL(let url):
            if let onAction {
                onAction(action)
            } else {
                NSWorkspace.shared.open(url)
            }
            dismiss()
        case .dismiss:
            onAction?(.dismiss)
            dismiss()
        }
    }

    private func ensurePanel(frame: NSRect) -> OverlayPanel {
        if let panel { return panel }
        let panel = OverlayPanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.panel = panel
        return panel
    }

    private func installMonitors() {
        removeMonitors()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.dismiss()
                return nil
            }
            return event
        }

        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                if !panel.frame.contains(NSEvent.mouseLocation) {
                    self.dismiss()
                }
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor); self.mouseMonitor = nil }
    }

    private static func resolvedActions(text: String, provided: [OverlayAction]) -> [OverlayAction] {
        var result = provided
        if !result.contains(where: { if case .copyToPasteboard = $0 { return true }; return false }) {
            result.append(.copyToPasteboard(text))
        }
        if !result.contains(where: { if case .openURL = $0 { return true }; return false }),
           let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            result.append(.openURL(url))
        }
        if !result.contains(where: { if case .dismiss = $0 { return true }; return false }) {
            result.append(.dismiss)
        }
        return result
    }
}
