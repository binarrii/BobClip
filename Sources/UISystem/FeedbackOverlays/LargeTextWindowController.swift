import AppKit
import BobClipCore
import SwiftUI

/// Large Type translucent overlay window for `showResult` and `previewResult` feedback.
@MainActor
public final class LargeTextWindowController: NSObject {
    public static let shared = LargeTextWindowController()
    public typealias ActionCallback = @MainActor @Sendable (OverlayAction) -> Void

    private final class OverlayPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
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
        let view = LargeTextOverlayView(
            text: text,
            title: title,
            actions: effectiveActions,
            onAction: { [weak self] action in
                self?.handleOverlayAction(action)
            }
        )
        panel.contentViewController = NSHostingController(rootView: view)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        installMonitors()
    }

    public func dismiss() {
        removeMonitors()
        panel?.orderOut(nil)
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

private struct LargeTextOverlayView: View {
    let text: String
    let title: String?
    let actions: [OverlayAction]
    let onAction: (OverlayAction) -> Void
    @ObservedObject private var l10n = LocalizationStore.shared

    private var fontSize: CGFloat {
        if text.count <= 24 { return 48 }
        if text.count <= 80 { return 34 }
        return 24
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.headline)
                    .foregroundColor(.white.opacity(0.8))
            }

            ScrollView {
                Text(text)
                    .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                Spacer()
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    switch action {
                    case .copyToPasteboard:
                        Button(l10n.t("common.copy")) { onAction(action) }
                    case .pasteText:
                        Button(l10n.t("common.paste")) { onAction(action) }
                    case .openURL:
                        Button(l10n.t("common.open")) { onAction(action) }
                    case .dismiss:
                        Button(l10n.t("common.dismiss")) { onAction(action) }
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.84))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )
        )
    }
}
