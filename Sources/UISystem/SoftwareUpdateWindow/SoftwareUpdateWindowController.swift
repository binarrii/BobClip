import AppKit
import BobClipCore
import SwiftUI

/// AppKit window controller presenting `SoftwareUpdateView` with live localized window title updates.
@MainActor
public final class SoftwareUpdateWindowController: NSWindowController {
    public static let shared = SoftwareUpdateWindowController()

    public let viewModel: SoftwareUpdateViewModel
    private var hasCenteredWindow = false
    private nonisolated(unsafe) var languageObserver: NSObjectProtocol?

    public init(viewModel: SoftwareUpdateViewModel = SoftwareUpdateViewModel()) {
        self.viewModel = viewModel
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 400),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 520, height: 360)
        window.title = BobClipL10n.shared.string("update.window.title")
        window.isReleasedWhenClosed = false
        window.level = .normal
        super.init(window: window)
        window.contentViewController = NSHostingController(
            rootView: SoftwareUpdateView(viewModel: viewModel)
        )
        window.setContentSize(NSSize(width: 580, height: 400))
        languageObserver = NotificationCenter.default.addObserver(
            forName: .bobClipLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.window?.title = BobClipL10n.shared.string("update.window.title")
            }
        }
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Presents the Software Update window, centering it once on first display.
    public func showSoftwareUpdate() {
        window?.title = BobClipL10n.shared.string("update.window.title")
        if window?.contentViewController == nil {
            window?.contentViewController = NSHostingController(
                rootView: SoftwareUpdateView(viewModel: viewModel)
            )
        }
        if !hasCenteredWindow {
            window?.center()
            hasCenteredWindow = true
        }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
