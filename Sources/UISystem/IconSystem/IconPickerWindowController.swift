import AppKit
import BobClipCore
import SwiftUI

/// Standalone window controller hosting `IconPickerView`.
@MainActor
public final class IconPickerWindowController: NSWindowController {
    public static let shared = IconPickerWindowController()

    private var viewModel: IconPickerViewModel?
    private nonisolated(unsafe) var languageObserver: NSObjectProtocol?

    public init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = BobClipL10n.shared.string("icon_picker.window.title")
        window.center()
        window.isReleasedWhenClosed = false
        super.init(window: window)
        languageObserver = NotificationCenter.default.addObserver(
            forName: .bobClipLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.window?.title = BobClipL10n.shared.string("icon_picker.window.title")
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

    /// Presents the standalone Icon Picker window, optionally pre-populated with an existing specifier string.
    public func showIconPicker(
        initialSpecifier: String? = nil,
        onSelect: ((ParsedIconSpecifier) -> Void)? = nil
    ) {
        window?.title = BobClipL10n.shared.string("icon_picker.window.title")
        let model = IconPickerViewModel(initialSpecifier: initialSpecifier)
        self.viewModel = model

        let rootView = IconPickerView(viewModel: model) { [weak self] parsed in
            onSelect?(parsed)
            self?.close()
        }
        window?.contentViewController = NSHostingController(rootView: rootView)
        window?.center()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
