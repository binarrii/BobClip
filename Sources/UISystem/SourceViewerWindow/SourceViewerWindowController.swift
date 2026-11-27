import AppKit
import BobClipCore
import SwiftUI

/// Window controller presenting `SourceViewerView` for an `ExtensionPackageSummary`.
@MainActor
public final class SourceViewerWindowController: NSWindowController {
    public static let shared = SourceViewerWindowController()

    private var viewModel: SourceViewerViewModel?
    private nonisolated(unsafe) var languageObserver: NSObjectProtocol?

    public init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = BobClipL10n.shared.string("source.window.title")
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        languageObserver = NotificationCenter.default.addObserver(
            forName: .bobClipLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let pkg = self.viewModel?.package {
                    let localizedName = BobClipL10n.resolveLocalizedName(defaultName: pkg.name, localizedNames: pkg.localizedNames)
                    self.window?.title = BobClipL10n.shared.format("source.window.title_format", localizedName)
                } else {
                    self.window?.title = BobClipL10n.shared.string("source.window.title")
                }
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

    public func showSource(for package: ExtensionPackageSummary, files: [LoadedPackageFile] = []) {
        let model = SourceViewerViewModel(package: package, files: files)
        self.viewModel = model
        let localizedName = BobClipL10n.resolveLocalizedName(defaultName: package.name, localizedNames: package.localizedNames)
        window?.title = BobClipL10n.shared.format("source.window.title_format", localizedName)
        window?.contentViewController = NSHostingController(rootView: SourceViewerView(viewModel: model))
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
