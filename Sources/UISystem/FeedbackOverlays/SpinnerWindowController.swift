import AppKit
import BobClipCore
import Foundation

/// Delayed non-activating floating spinner pill clickable to cancel an in-flight action.
@MainActor
public final class SpinnerWindowController: NSObject {
    public static let shared = SpinnerWindowController()

    private final class NonActivatingSpinnerPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private var panel: NonActivatingSpinnerPanel?
    private var indicator: NSProgressIndicator?
    private var messageLabel: NSTextField?
    private var showTask: Task<Void, Never>?
    private var currentToken: CancellationToken?
    private var isCancelledByUser = false

    public var defaultDelay: TimeInterval = 0.25

    public override init() {
        super.init()
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public var isPendingOrVisible: Bool {
        showTask != nil || isVisible
    }

    /// Schedules showing the spinner pill after `delay` seconds (default `0.25s`).
    public func show(
        message: String? = nil,
        near anchorPoint: CGPoint? = nil,
        cancellation: CancellationToken? = nil,
        delay: TimeInterval? = nil
    ) {
        hide()
        currentToken = cancellation
        isCancelledByUser = false
        let effectiveDelay = max(0, delay ?? defaultDelay)

        if effectiveDelay == 0 {
            presentPanel(message: message, near: anchorPoint)
            return
        }

        showTask = Task { [weak self] in
            let nanos = UInt64(effectiveDelay * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self else { return }
            self.showTask = nil
            if self.currentToken?.isCancelled == true {
                return
            }
            self.presentPanel(message: message, near: anchorPoint)
        }
    }

    /// Dismisses the spinner or cancels its delayed presentation if it has not yet appeared.
    public func hide() {
        showTask?.cancel()
        showTask = nil
        indicator?.stopAnimation(nil)
        panel?.orderOut(nil)
        currentToken = nil
    }

    /// Invokes cancellation on the bound `CancellationToken` and dismisses the pill.
    @objc public func cancelTapped() {
        guard !isCancelledByUser else { return }
        isCancelledByUser = true
        currentToken?.cancel()
        hide()
    }

    private func presentPanel(message: String?, near anchorPoint: CGPoint?) {
        let panel = ensurePanel()
        let displayText = message?.isEmpty == false ? message! : "Working…"
        messageLabel?.stringValue = displayText
        indicator?.startAnimation(nil)

        let textWidth = (displayText as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium)
        ]).width
        let width = max(110, min(280, textWidth + 64))
        let height: CGFloat = 34

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let originX: CGFloat
        let originY: CGFloat
        if let anchorPoint {
            originX = max(screen.minX + 12, min(screen.maxX - width - 12, anchorPoint.x - width / 2))
            originY = max(screen.minY + 12, min(screen.maxY - height - 12, anchorPoint.y + 12))
        } else {
            originX = screen.midX - width / 2
            originY = screen.maxY - 96
        }

        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
        panel.orderFrontRegardless()
    }

    private func ensurePanel() -> NonActivatingSpinnerPanel {
        if let panel { return panel }

        let panel = NonActivatingSpinnerPanel(
            contentRect: NSRect(x: 0, y: 0, width: 140, height: 34),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let pill = ClickableSpinnerContainerView(frame: NSRect(x: 0, y: 0, width: 140, height: 34))
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 17
        pill.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.95).cgColor
        pill.layer?.borderWidth = 1
        pill.layer?.borderColor = NSColor.separatorColor.cgColor
        pill.toolTip = "Click to cancel"
        pill.onClick = { [weak self] in
            self?.cancelTapped()
        }

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: "Working…")
        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        let cancelIcon = NSImageView(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Cancel") ?? NSImage())
        cancelIcon.contentTintColor = .secondaryLabelColor
        cancelIcon.translatesAutoresizingMaskIntoConstraints = false

        pill.addSubview(spinner)
        pill.addSubview(label)
        pill.addSubview(cancelIcon)

        NSLayoutConstraint.activate([
            spinner.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            spinner.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            cancelIcon.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 8),
            cancelIcon.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10),
            cancelIcon.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            cancelIcon.widthAnchor.constraint(equalToConstant: 14),
            cancelIcon.heightAnchor.constraint(equalToConstant: 14)
        ])

        panel.contentView = pill
        self.panel = panel
        self.indicator = spinner
        self.messageLabel = label
        return panel
    }
}

@MainActor
private final class ClickableSpinnerContainerView: NSView {
    var onClick: (@MainActor () -> Void)?

    override func mouseUp(with event: NSEvent) {
        onClick?()
    }
}
