import AppKit
import BobClipCore
import SwiftUI

/// AppKit window controller presenting `SettingsView` and routing `"General"`, `"Actions"`, and `"App"` panes.
@MainActor
public final class SettingsWindowController: NSWindowController {
    public static let shared = SettingsWindowController()

    public let viewModel: SettingsViewModel
    private nonisolated(unsafe) var languageObserver: NSObjectProtocol?
    private nonisolated(unsafe) var appDidBecomeActiveObserver: NSObjectProtocol?
    private nonisolated(unsafe) var windowDidBecomeKeyObserver: NSObjectProtocol?

    public init(viewModel: SettingsViewModel = SettingsViewModel()) {
        self.viewModel = viewModel
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 580),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 780, height: 520)
        window.title = BobClipL10n.shared.string("settings.window.title")
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.contentViewController = NSHostingController(rootView: SettingsView(viewModel: viewModel))
        languageObserver = NotificationCenter.default.addObserver(
            forName: .bobClipLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.window?.title = BobClipL10n.shared.string("settings.window.title")
            }
        }
        windowDidBecomeKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.viewModel.refreshAccessibilityStatus()
            }
        }
        appDidBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.window?.isVisible == true else { return }
                self.viewModel.refreshAccessibilityStatus()
            }
        }
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
        if let windowDidBecomeKeyObserver {
            NotificationCenter.default.removeObserver(windowDidBecomeKeyObserver)
        }
        if let appDidBecomeActiveObserver {
            NotificationCenter.default.removeObserver(appDidBecomeActiveObserver)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Shows the Settings window, optionally switching to `"General"`, `"Actions"`, or `"App"`.
    public func showSettings(pane: String? = nil) {
        window?.title = BobClipL10n.shared.string("settings.window.title")
        if let pane {
            _ = viewModel.selectPane(pane)
        }
        viewModel.refreshAccessibilityStatus()
        viewModel.refreshRunningApps()
        if window?.contentViewController == nil {
            window?.contentViewController = NSHostingController(rootView: SettingsView(viewModel: viewModel))
        }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
