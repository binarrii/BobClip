import AppKit
import BobClipCore
import SwiftUI

/// Window controller hosting `DebugConsoleView`.
@MainActor
public final class DebugConsoleWindowController: NSWindowController {
    public static let shared = DebugConsoleWindowController()

    public let viewModel: DebugConsoleViewModel
    public var onVisibilityChanged: (@MainActor @Sendable (Bool) -> Void)?
    private nonisolated(unsafe) var languageObserver: NSObjectProtocol?
    private nonisolated(unsafe) var willCloseObserver: NSObjectProtocol?

    public convenience init(logger: DebugConsoleLogger = .shared) {
        self.init(viewModel: DebugConsoleViewModel(logger: logger))
    }

    public init(viewModel: DebugConsoleViewModel) {
        self.viewModel = viewModel
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 460),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = BobClipL10n.shared.string("debug.window.title")
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.contentViewController = NSHostingController(rootView: DebugConsoleView(viewModel: viewModel))
        languageObserver = NotificationCenter.default.addObserver(
            forName: .bobClipLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.window?.title = BobClipL10n.shared.string("debug.window.title")
            }
        }
        willCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onVisibilityChanged?(false)
            }
        }
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
        if let willCloseObserver {
            NotificationCenter.default.removeObserver(willCloseObserver)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func showDebugConsole() {
        window?.title = BobClipL10n.shared.string("debug.window.title")
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        onVisibilityChanged?(true)
    }
}
