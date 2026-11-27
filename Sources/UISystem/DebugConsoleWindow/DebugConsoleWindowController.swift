import AppKit
import BobClipCore
import SwiftUI

/// Window controller hosting `DebugConsoleView`.
@MainActor
public final class DebugConsoleWindowController: NSWindowController {
    public static let shared = DebugConsoleWindowController()

    private let viewModel: DebugConsoleViewModel
    private nonisolated(unsafe) var languageObserver: NSObjectProtocol?

    public init(logger: DebugConsoleLogger = .shared) {
        self.viewModel = DebugConsoleViewModel(logger: logger)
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

    public func showDebugConsole() {
        window?.title = BobClipL10n.shared.string("debug.window.title")
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
