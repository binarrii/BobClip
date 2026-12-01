import AppKit
import BobClipCore
import ExtensionsRuntime
import Foundation
import PlatformServices
import PopupUISystem
import SelectionEngine

/// AppKit application delegate forwarding launch, URL scheme, and termination lifecycle to `AppCoordinator`.
@MainActor
public final class BobClipAppDelegate: NSObject, NSApplicationDelegate {
    public private(set) var coordinator: AppCoordinator?
    private var isCoordinatorStarted = false
    private var pendingOpenURLs: [URL] = []

    public func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let coordinator = try AppCoordinator()
            self.coordinator = coordinator
            if let app = NSApp as? BobClipApplication {
                app.coordinator = coordinator
            }
            Task { @MainActor in
                await coordinator.start()
                self.isCoordinatorStarted = true
                if !self.pendingOpenURLs.isEmpty {
                    let queued = self.pendingOpenURLs
                    self.pendingOpenURLs.removeAll()
                    await self.handleOpenURLs(queued)
                }
            }
        } catch {
            DebugConsoleLogger.shared.log(
                level: .error,
                category: "Bootstrap",
                message: "Failed to initialize AppCoordinator: \(error.localizedDescription)"
            )
        }
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard coordinator != nil && isCoordinatorStarted else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        Task { @MainActor in
            await handleOpenURLs(urls)
        }
    }

    public func handleOpenURLs(_ urls: [URL], using overrideCoordinator: AppCoordinator? = nil) async {
        guard let targetCoordinator = overrideCoordinator ?? coordinator else { return }
        for url in urls {
            if url.isFileURL {
                do {
                    _ = try await targetCoordinator.installExtension(at: url)
                } catch {
                    DebugConsoleLogger.shared.log(
                        level: .error,
                        category: "Extensions",
                        message: "Failed to install extension at \(url.lastPathComponent): \(error.localizedDescription)"
                    )
                    targetCoordinator.statusHUDController.show(style: .failure(error.localizedDescription))
                }
            } else {
                _ = await targetCoordinator.handleIncomingURL(url)
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if isCoordinatorStarted {
            handleReopen()
        }
        return true
    }

    public func handleReopen(using overrideCoordinator: AppCoordinator? = nil) {
        guard let targetCoordinator = overrideCoordinator ?? coordinator else { return }
        targetCoordinator.showSettings(pane: nil)
    }

    public func applicationWillTerminate(_ notification: Notification) {
        guard let coordinator else { return }
        coordinator.stopLocalServicesImmediately()
        var finished = false
        Task { @MainActor in
            await coordinator.eventMonitor.stop()
            finished = true
        }
        let deadline = Date(timeIntervalSinceNow: 0.3)
        while !finished && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
    }
}

/// Top-level application bootstrap wiring BobClip's modules together for both `.app` and SPM CLI targets.
@MainActor
public enum AppShellBootstrap {
    public static let moduleNames: [String] = [
        AppInfo.appName,
        SelectionEngineModule.moduleName,
        ExtensionsRuntimeModule.moduleName,
        PlatformServicesModule.moduleName,
        PopupUISystemModule.moduleName
    ]

    private static var retainedDelegate: BobClipAppDelegate?

    public static func run(arguments: [String] = CommandLine.arguments) {
        if arguments.contains("--version") {
            print("\(AppInfo.appName) \(AppInfo.version) (\(AppInfo.buildNumber))")
            return
        }

        if arguments.contains("--headless-smoke") {
            let exitCode = runHeadlessSmokeTest()
            if exitCode != 0 {
                Foundation.exit(exitCode)
            }
            return
        }

        let app = BobClipApplication.shared
        let delegate = BobClipAppDelegate()
        retainedDelegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    /// Verifies in-memory initialization across CoreData, built-in extensions, parser, and policy pipeline.
    public static func runHeadlessSmokeTest() -> Int32 {
        do {
            let stack = try CoreDataStack(mode: .inMemory)
            let store = CoreDataPersistenceStore(stack: stack)
            let coordinator = try AppCoordinator(
                persistenceStore: store,
                keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
                startLocalHTTPServerOnLaunch: false,
                startEventMonitorOnLaunch: false,
                checkAccessibilityOnLaunch: false,
                startUpdateChecksOnLaunch: false
            )
            let builtInCount = BuiltInExtensionsCatalog.allPackages.count
            let sampleSnippet = "// #bobclip\n// name: Smoke\nreturn bobclip.input.text.toUpperCase();"
            let parsed = try ExtensionParser.parseSnippet(sampleSnippet)
            _ = coordinator
            print("BobClip headless smoke OK (builtIns=\(builtInCount), parsed=\(parsed.summary.id))")
            return 0
        } catch {
            fputs("BobClip headless smoke FAILED: \(error)\n", stderr)
            return 1
        }
    }
}
