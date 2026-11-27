import AppKit
import BobClipCore
import Foundation

/// Transient floating HUD badge (`Copied`, checkmark, error cross, status text) with optional subtle audio cues.
@MainActor
public final class StatusHUDController: NSObject {
    public static let shared = StatusHUDController()

    public enum HUDStyle: Sendable, Equatable {
        case success(String?)
        case failure(String?)
        case status(String)
    }

    private final class HUDPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private var panel: HUDPanel?
    private var iconView: NSImageView?
    private var labelView: NSTextField?
    private var dismissTask: Task<Void, Never>?

    public var playSounds: Bool = true
    public var defaultDuration: TimeInterval = 1.1

    public override init() {
        super.init()
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// Presents HUD corresponding to `ExecutionFeedback`.
    public func show(feedback: ExecutionFeedback, duration: TimeInterval? = nil) {
        switch feedback {
        case .successTick(let message):
            show(style: .success(message ?? "Done"), duration: duration)
        case .failureCross(let message):
            show(style: .failure(message ?? "Failed"), duration: duration)
        case .shakeError(let reason):
            show(style: .failure(reason ?? "Error"), duration: duration)
        case .statusText(let text):
            show(style: .status(text), duration: duration)
        case .inlineResult(let text, let title, _):
            LargeTextWindowController.shared.show(text: text, title: title)
        case .previewResult(let text, let title, let actions):
            LargeTextWindowController.shared.show(text: text, title: title, actions: actions)
        case .spinner(let state):
            switch state {
            case .running(_, let message):
                SpinnerWindowController.shared.show(message: message)
            case .idle, .completed:
                SpinnerWindowController.shared.hide()
            }
        case .none, .openPopup:
            break
        }
    }

    /// Presents a transient status badge (`"Copied"`, checkmark, error cross, or arbitrary text).
    public func show(style: HUDStyle, near anchorPoint: CGPoint? = nil, duration: TimeInterval? = nil) {
        dismissTask?.cancel()
        let panel = ensurePanel()

        let text: String
        let symbolName: String
        let tintColor: NSColor
        let soundName: NSSound.Name?

        switch style {
        case .success(let message):
            text = (message?.isEmpty == false) ? message! : "Copied"
            symbolName = "checkmark.circle.fill"
            tintColor = .systemGreen
            soundName = NSSound.Name("Tink")
        case .failure(let message):
            text = (message?.isEmpty == false) ? message! : "Failed"
            symbolName = "xmark.circle.fill"
            tintColor = .systemRed
            soundName = NSSound.Name("Basso")
        case .status(let message):
            text = message
            symbolName = "info.circle.fill"
            tintColor = .controlAccentColor
            soundName = nil
        }

        iconView?.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: text)
        iconView?.contentTintColor = tintColor
        labelView?.stringValue = text

        let textWidth = (text as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold)
        ]).width
        let width = max(110, min(320, textWidth + 54))
        let height: CGFloat = 38

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let originX: CGFloat
        let originY: CGFloat
        if let anchorPoint {
            originX = max(screen.minX + 12, min(screen.maxX - width - 12, anchorPoint.x - width / 2))
            originY = max(screen.minY + 12, min(screen.maxY - height - 12, anchorPoint.y + 12))
        } else {
            originX = screen.midX - width / 2
            originY = screen.maxY - 120
        }

        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
        panel.orderFrontRegardless()

        if playSounds, let soundName {
            NSSound(named: soundName)?.play()
        }

        let lifetime = max(0.2, duration ?? defaultDuration)
        dismissTask = Task { [weak self] in
            let nanos = UInt64(lifetime * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    public func hide() {
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> HUDPanel {
        if let panel { return panel }

        let panel = HUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 140, height: 38),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 140, height: 38))
        container.wantsLayer = true
        container.layer?.cornerRadius = 19
        container.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.96).cgColor
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.separatorColor.cgColor

        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: "Copied")
        label.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(imageView)
        container.addSubview(label)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            imageView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 18),
            imageView.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])

        panel.contentView = container
        self.panel = panel
        self.iconView = imageView
        self.labelView = label
        return panel
    }
}
