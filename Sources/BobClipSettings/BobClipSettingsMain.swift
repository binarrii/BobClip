import AppKit
import BobClipCore
import Darwin
import Foundation
import PopupUISystem
import UISystem

@main
@MainActor
struct BobClipSettingsMain {
    private static var retainedDelegate: BobClipSettingsAppDelegate?

    static func main() {
        let args = CommandLine.arguments
        if args.contains("--version") {
            print("\(AppInfo.settingsExecutableName) \(AppInfo.version) (\(AppInfo.buildNumber))")
            return
        }

        let config = SettingsHelperCLIOptions.parse(arguments: args)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        installStandardMainMenu(on: app)

        let delegate = BobClipSettingsAppDelegate(options: config)
        retainedDelegate = delegate
        app.delegate = delegate
        app.run()
    }

    private static func installStandardMainMenu(on app: NSApplication) {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: AppInfo.appName)
        appMenu.addItem(
            withTitle: "Hide \(AppInfo.appName)",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit \(AppInfo.appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        app.mainMenu = mainMenu
        app.windowsMenu = windowMenu
    }
}

private struct SettingsHelperCLIOptions: Sendable {
    var socketPath: String?
    var parentPID: pid_t?
    var idleExitDelay: TimeInterval
    var autoExitIfIdle: Bool

    static func parse(arguments: [String]) -> SettingsHelperCLIOptions {
        var socketPath: String?
        var parentPID: pid_t?
        var idleExitDelay: TimeInterval = 1.5
        var autoExitIfIdle = false

        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--socket":
                if index + 1 < arguments.count {
                    socketPath = arguments[index + 1]
                    index += 1
                }
            case "--parent-pid":
                if index + 1 < arguments.count, let parsed = Int32(arguments[index + 1]), parsed > 0 {
                    parentPID = parsed
                    index += 1
                }
            case "--idle-exit-delay":
                if index + 1 < arguments.count, let parsed = TimeInterval(arguments[index + 1]) {
                    idleExitDelay = max(0.05, parsed)
                    index += 1
                }
            case "--auto-exit-if-idle":
                autoExitIfIdle = true
            default:
                break
            }
            index += 1
        }

        return SettingsHelperCLIOptions(
            socketPath: socketPath,
            parentPID: parentPID,
            idleExitDelay: idleExitDelay,
            autoExitIfIdle: autoExitIfIdle
        )
    }
}

@MainActor
private final class BobClipSettingsAppDelegate: NSObject, NSApplicationDelegate {
    private let options: SettingsHelperCLIOptions
    private var client: SettingsUnixSocketClient?
    private var parentExitSource: DispatchSourceProcess?
    private var windowWillCloseObserver: NSObjectProtocol?
    private var idleExitTimer: Timer?
    private var isShuttingDown = false

    private lazy var settingsViewModel: SettingsViewModel = {
        let sharedDefaults = AppInfo.sharedUserDefaults
        let defaultsStore = DefaultsStore(defaults: sharedDefaults)
        let vm = SettingsViewModel(
            defaultsStore: defaultsStore,
            userDefaults: sharedDefaults,
            bundleIdentifier: AppInfo.defaultBundleIdentifier,
            iconRenderer: IconRenderer(userDefaults: sharedDefaults, maxMemoryCacheEntries: 128),
            isRemoteMode: true
        )
        wireSettingsViewModelHooks(vm)
        return vm
    }()

    private var settingsWindowController: SettingsWindowController?
    private var iconPickerWindowController: IconPickerWindowController?
    private var sourceViewerWindowController: SourceViewerWindowController?
    private var debugConsoleViewModel: DebugConsoleViewModel?
    private var debugConsoleWindowController: DebugConsoleWindowController?
    private var softwareUpdateViewModel: SoftwareUpdateViewModel?
    private var softwareUpdateWindowController: SoftwareUpdateWindowController?
    private var latestUpdateStatus: UpdateStatusSnapshot = .idle

    private var pendingPackageFileRequests: [UUID: CheckedContinuation<[LoadedPackageFile], Never>] = [:]
    private var pendingResetAccessibilityRequests: [UUID: CheckedContinuation<(didReset: Bool, isTrusted: Bool), Never>] = [:]

    init(options: SettingsHelperCLIOptions) {
        self.options = options
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installParentExitWatchdog()
        installWindowCloseObserver()

        guard let socketPath = options.socketPath, !socketPath.isEmpty else {
            // Standalone fallback if launched manually without IPC socket: show Settings directly.
            presentTarget(.settings(pane: nil))
            return
        }

        let ipcClient = SettingsUnixSocketClient(socketPath: socketPath)
        self.client = ipcClient

        ipcClient.onMessage = { [weak self] message in
            Task { @MainActor [weak self] in
                self?.handleHostMessage(message)
            }
        }
        ipcClient.onDisconnect = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleHostDisconnect()
            }
        }

        do {
            try ipcClient.connect()
            ipcClient.send(.ready(pid: Darwin.getpid()))
            if options.autoExitIfIdle {
                scheduleIdleExitCheck(after: 0.05)
            }
        } catch {
            fputs("BobClipSettings failed to connect to socket \(socketPath): \(error.localizedDescription)\n", stderr)
            Foundation.exit(1)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Managed by the idle-exit timer so pending IPC writes flush cleanly before exiting.
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        isShuttingDown = true
        idleExitTimer?.invalidate()
        idleExitTimer = nil
        parentExitSource?.cancel()
        parentExitSource = nil
        if let windowWillCloseObserver {
            NotificationCenter.default.removeObserver(windowWillCloseObserver)
            self.windowWillCloseObserver = nil
        }
        failAllPendingRequests()
        client?.close()
    }

    // MARK: - Watchdogs & Idle Exit

    private func installParentExitWatchdog() {
        guard let parentPID = options.parentPID, parentPID > 0 else { return }
        if Darwin.kill(parentPID, 0) != 0 && errno == ESRCH {
            Foundation.exit(0)
        }
        let source = DispatchSource.makeProcessSource(
            identifier: parentPID,
            eventMask: .exit,
            queue: .main
        )
        source.setEventHandler {
            Foundation.exit(0)
        }
        source.resume()
        self.parentExitSource = source
    }

    private func installWindowCloseObserver() {
        windowWillCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleIdleExitCheck(after: 0.05)
            }
        }
    }

    private func scheduleIdleExitCheck(after delay: TimeInterval) {
        guard !isShuttingDown else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.isShuttingDown else { return }
            if self.hasVisibleNormalWindow() {
                self.cancelIdleExitTimer()
            } else {
                self.startIdleExitTimer()
            }
        }
    }

    private func hasVisibleNormalWindow() -> Bool {
        NSApp.windows.contains { window in
            window.isVisible
                && (window is NSPanel == false || window.canBecomeKey)
                && window.level == .normal
        }
    }

    private func startIdleExitTimer() {
        guard idleExitTimer == nil, !isShuttingDown else { return }
        let delay = options.idleExitDelay
        idleExitTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }
                if self.hasVisibleNormalWindow() {
                    self.cancelIdleExitTimer()
                    return
                }
                await self.flushAndExit()
            }
        }
    }

    private func cancelIdleExitTimer() {
        idleExitTimer?.invalidate()
        idleExitTimer = nil
    }

    private func handleHostDisconnect() {
        guard !isShuttingDown else { return }
        isShuttingDown = true
        failAllPendingRequests()
        Foundation.exit(0)
    }

    private func flushAndExit() async {
        guard !isShuttingDown else { return }
        isShuttingDown = true
        cancelIdleExitTimer()
        if let client, client.isConnected {
            _ = await client.flushBarrier(timeout: 2.0)
            client.close()
        }
        failAllPendingRequests()
        Foundation.exit(0)
    }

    private func failAllPendingRequests() {
        let fileContinuations = pendingPackageFileRequests.values
        pendingPackageFileRequests.removeAll()
        for continuation in fileContinuations {
            continuation.resume(returning: [])
        }
        let resetContinuations = pendingResetAccessibilityRequests.values
        pendingResetAccessibilityRequests.removeAll()
        for continuation in resetContinuations {
            continuation.resume(returning: (didReset: false, isTrusted: settingsViewModel.isAccessibilityTrusted))
        }
    }

    // MARK: - ViewModel Wiring

    private func wireSettingsViewModelHooks(_ vm: SettingsViewModel) {
        vm.onUpdateGeneral = { [weak self] patch in
            self?.client?.send(.updateGeneral(patch, requestID: UUID()))
        }
        vm.onSaveLayoutItems = { [weak self] items in
            self?.client?.send(.saveLayoutItems(items, requestID: UUID()))
        }
        vm.onSaveOptionValues = { [weak self] extensionID, values in
            self?.client?.send(.saveOptionValues(extensionID: extensionID, values: values, requestID: UUID()))
        }
        vm.onSaveAppRules = { [weak self] rules in
            self?.client?.send(.saveAppRules(rules, requestID: UUID()))
        }
        vm.onSaveWebsiteRules = { [weak self] rules in
            self?.client?.send(.saveWebsiteRules(rules, requestID: UUID()))
        }
        vm.onInstallFromFile = { [weak self] url in
            self?.client?.send(.installFromFile(path: url.path, requestID: UUID()))
        }
        vm.onInstallFromSnippet = { [weak self] snippet in
            self?.client?.send(.installFromSnippet(snippet: snippet, requestID: UUID()))
        }
        vm.onRefreshAccessibility = { [weak self] in
            self?.client?.send(.refreshAccessibility(requestID: UUID()))
        }
        vm.onResetAccessibilityPermission = { [weak self] in
            guard let self else { return (didReset: false, isTrusted: false) }
            return await self.requestResetAccessibilityPermission()
        }
        vm.onRequestPackageFiles = { [weak self] extensionID in
            guard let self else { return [] }
            return await self.requestPackageFiles(extensionID: extensionID)
        }
        vm.onOpenIconPicker = { [weak self] itemID in
            guard let self else { return }
            let existing = LayoutTreeMutator.findItem(id: itemID, in: self.settingsViewModel.layoutItems)
            let initialSpec = existing
                .flatMap { self.settingsViewModel.effectiveIcon(for: $0) }
                .map {
                    IconSpecifierParser.format(
                        ParsedIconSpecifier(
                            specifier: $0,
                            extra: IconExtraModifiers(colorHex: existing?.options["colorHex"]?.stringValue)
                        )
                    )
                }
            self.presentIconPicker(
                initialSpecifier: initialSpec,
                targetItemID: itemID,
                requestID: nil,
                updateLocalViewModel: true
            )
        }
        vm.onOpenDebugConsole = { [weak self] in
            self?.presentDebugConsole()
        }
        vm.onViewSource = { [weak self] package, files in
            self?.presentSourceViewer(package: package, files: files)
        }
        vm.onCheckForUpdates = { [weak self] in
            guard let self, let client = self.client, client.isConnected else { return }
            self.settingsViewModel.isCheckingForUpdates = true
            client.send(.checkForUpdates(userInitiated: true, requestID: UUID()))
        }
        vm.onOpenSoftwareUpdate = { [weak self] in
            self?.presentSoftwareUpdate()
        }
        vm.onSetAutomaticallyInstallUpdates = { [weak self] value in
            self?.softwareUpdateViewModel?.applyRemoteAutomaticallyInstallUpdates(value)
        }
    }

    // MARK: - Host Message Dispatch

    private func handleHostMessage(_ message: SettingsHostToUIMessage) {
        switch message {
        case .hostSnapshot(let snapshot):
            latestUpdateStatus = snapshot.updateStatus
            settingsViewModel.applyHostSnapshot(snapshot)
            if let vm = softwareUpdateViewModel {
                vm.applyRemoteAutomaticallyInstallUpdates(snapshot.general.automaticallyInstallUpdates)
                vm.apply(status: snapshot.updateStatus, currentVersion: snapshot.metadata.version)
            }

        case .present(let target):
            presentTarget(target)

        case .accessibilityChanged(let isTrusted, let isAdHocSigned):
            settingsViewModel.applyRemoteAccessibility(isTrusted: isTrusted, isAdHocSigned: isAdHocSigned)

        case .enabledChanged(let enabled):
            settingsViewModel.applyRemoteEnabled(enabled)

        case .languageChanged(let language):
            settingsViewModel.applyRemoteLanguage(language)

        case .persistenceUpdated(let snapshot):
            settingsViewModel.applyPersistenceSnapshot(snapshot)

        case .packageFilesResponse(let requestID, let extensionID, let fileDTOs):
            let baseURL = settingsViewModel.packagesByExtensionID[extensionID]?.packageURL
                ?? AppInfo.extensionsDirectory.appendingPathComponent(extensionID, isDirectory: true)
            let loaded = fileDTOs.map { $0.toLoadedPackageFile(baseURL: baseURL) }
            if let continuation = pendingPackageFileRequests.removeValue(forKey: requestID) {
                continuation.resume(returning: loaded)
            }

        case .resetAccessibilityResponse(let requestID, let didReset, let isTrusted):
            settingsViewModel.applyRemoteAccessibility(
                isTrusted: isTrusted,
                isAdHocSigned: settingsViewModel.isAdHocSigned
            )
            if let continuation = pendingResetAccessibilityRequests.removeValue(forKey: requestID) {
                continuation.resume(returning: (didReset: didReset, isTrusted: isTrusted))
            }

        case .debugConsoleSnapshot(let entries, let isPaused, let showPrivateData):
            debugConsoleViewModel?.applyRemoteSnapshot(
                entries: entries,
                isPaused: isPaused,
                showPrivateData: showPrivateData
            )

        case .debugConsoleEntry(let entry):
            debugConsoleViewModel?.appendRemoteEntry(entry)

        case .updateStatusChanged(let status):
            latestUpdateStatus = status
            settingsViewModel.apply(updateStatus: status)
            let currentVersion = settingsViewModel.hostMetadata?.version ?? AppInfo.version
            softwareUpdateViewModel?.apply(status: status, currentVersion: currentVersion)

        case .checkForUpdatesCompleted(let userInitiated, let outcome):
            settingsViewModel.apply(checkOutcome: outcome, userInitiated: userInitiated)

        case .ack:
            break

        case .shutdown:
            Task { @MainActor [weak self] in
                await self?.flushAndExit()
            }
        }
    }

    // MARK: - Lazy Window Presentation

    private func presentTarget(_ target: SettingsPresentTarget) {
        cancelIdleExitTimer()
        switch target {
        case .settings(let pane):
            let controller = settingsWindowController ?? {
                let created = SettingsWindowController(viewModel: settingsViewModel)
                settingsWindowController = created
                return created
            }()
            controller.showSettings(pane: pane)

        case .iconPicker(let initialSpecifier, let targetItemID, let requestID):
            presentIconPicker(
                initialSpecifier: initialSpecifier,
                targetItemID: targetItemID,
                requestID: requestID,
                updateLocalViewModel: false
            )

        case .debugConsole:
            presentDebugConsole()

        case .sourceViewer(let extensionID):
            guard let pkg = settingsViewModel.packagesByExtensionID[extensionID] else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let files = await self.requestPackageFiles(extensionID: extensionID)
                self.presentSourceViewer(package: pkg, files: files)
            }

        case .softwareUpdate:
            presentSoftwareUpdate()
        }
    }

    private func presentIconPicker(
        initialSpecifier: String?,
        targetItemID: UUID?,
        requestID: UUID?,
        updateLocalViewModel: Bool
    ) {
        cancelIdleExitTimer()
        let controller = iconPickerWindowController ?? {
            let created = IconPickerWindowController()
            iconPickerWindowController = created
            return created
        }()
        controller.showIconPicker(initialSpecifier: initialSpecifier) { [weak self] parsed in
            guard let self else { return }
            if updateLocalViewModel, let targetItemID {
                self.settingsViewModel.updateItem(
                    id: targetItemID,
                    title: nil,
                    presentation: nil,
                    colorHex: parsed.extra.colorHex,
                    customIcon: parsed.specifier
                )
            } else {
                self.client?.send(
                    .iconPickerSelected(
                        requestID: requestID,
                        targetItemID: targetItemID,
                        specifier: parsed.specifier,
                        colorHex: parsed.extra.colorHex
                    )
                )
            }
        }
    }

    private func presentDebugConsole() {
        cancelIdleExitTimer()
        let vm = debugConsoleViewModel ?? {
            let created = DebugConsoleViewModel(
                isRemoteMode: true,
                capacity: 500,
                onRemoteCommand: { [weak self] command in
                    self?.client?.send(.debugConsoleCommand(command))
                }
            )
            debugConsoleViewModel = created
            return created
        }()
        let controller = debugConsoleWindowController ?? {
            let created = DebugConsoleWindowController(viewModel: vm)
            created.onVisibilityChanged = { [weak self] isVisible in
                self?.client?.send(.setDebugConsoleSubscribed(isVisible))
            }
            debugConsoleWindowController = created
            return created
        }()
        controller.showDebugConsole()
    }

    private func presentSourceViewer(package: ExtensionPackageSummary, files: [LoadedPackageFile]) {
        cancelIdleExitTimer()
        let controller = sourceViewerWindowController ?? {
            let created = SourceViewerWindowController()
            sourceViewerWindowController = created
            return created
        }()
        controller.showSource(for: package, files: files)
    }

    private func resolvedSoftwareUpdateViewModel() -> SoftwareUpdateViewModel {
        if let existing = softwareUpdateViewModel {
            return existing
        }
        let currentVersion = settingsViewModel.hostMetadata?.version ?? AppInfo.version
        let vm = SoftwareUpdateViewModel(
            appName: AppInfo.appName,
            currentVersion: currentVersion,
            automaticallyInstallUpdates: settingsViewModel.automaticallyInstallUpdates
        )
        vm.apply(status: latestUpdateStatus, currentVersion: currentVersion)
        vm.onInstallAndRelaunch = { [weak self] in
            self?.client?.send(.performUpdateAction(.installAndRelaunch, requestID: UUID()))
        }
        vm.onSkipVersion = { [weak self] version in
            guard let self else { return }
            self.client?.send(.performUpdateAction(.skipVersion(version), requestID: UUID()))
            self.softwareUpdateWindowController?.close()
        }
        vm.onCancelDownload = { [weak self] in
            self?.client?.send(.performUpdateAction(.cancelDownload, requestID: UUID()))
        }
        vm.onSetAutomaticallyInstallUpdates = { [weak self] value in
            guard let self else { return }
            self.settingsViewModel.applyRemoteAutomaticallyInstallUpdates(value)
            self.client?.send(
                .updateGeneral(
                    SettingsGeneralPatch(automaticallyInstallUpdates: value),
                    requestID: UUID()
                )
            )
        }
        softwareUpdateViewModel = vm
        return vm
    }

    private func presentSoftwareUpdate() {
        cancelIdleExitTimer()
        let vm = resolvedSoftwareUpdateViewModel()
        let currentVersion = settingsViewModel.hostMetadata?.version ?? AppInfo.version
        vm.applyRemoteAutomaticallyInstallUpdates(settingsViewModel.automaticallyInstallUpdates)
        vm.apply(status: latestUpdateStatus, currentVersion: currentVersion)
        let controller = softwareUpdateWindowController ?? {
            let created = SoftwareUpdateWindowController(viewModel: vm)
            softwareUpdateWindowController = created
            return created
        }()
        controller.showSoftwareUpdate()
    }

    // MARK: - Async Request Helpers

    private func requestPackageFiles(extensionID: String) async -> [LoadedPackageFile] {
        guard let client, client.isConnected else { return [] }
        let requestID = UUID()
        return await withCheckedContinuation { continuation in
            pendingPackageFileRequests[requestID] = continuation
            client.send(.requestPackageFiles(extensionID: extensionID, requestID: requestID))
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if let pending = self?.pendingPackageFileRequests.removeValue(forKey: requestID) {
                    pending.resume(returning: [])
                }
            }
        }
    }

    private func requestResetAccessibilityPermission() async -> (didReset: Bool, isTrusted: Bool) {
        guard let client, client.isConnected else {
            return (didReset: false, isTrusted: settingsViewModel.isAccessibilityTrusted)
        }
        let requestID = UUID()
        return await withCheckedContinuation { continuation in
            pendingResetAccessibilityRequests[requestID] = continuation
            client.send(.resetAccessibilityPermission(requestID: requestID))
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if let pending = self?.pendingResetAccessibilityRequests.removeValue(forKey: requestID) {
                    pending.resume(returning: (didReset: false, isTrusted: self?.settingsViewModel.isAccessibilityTrusted ?? false))
                }
            }
        }
    }
}
