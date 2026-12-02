import AppKit
import ApplicationServices
import BobClipCore
import CoreGraphics
import ExtensionsRuntime
import Foundation
import PlatformServices
import PopupUISystem
import Security
import SelectionEngine

/// Central application coordinator wiring `SelectionEngine`, `ExtensionsRuntime`,
/// `PlatformServices`, `PopupUISystem`, menu bar controls, hotkeys, out-of-process Settings IPC,
/// and local HTTP / URL routing.
@MainActor
public final class AppCoordinator: NSObject, ActionHostProviding, RichPasteboardActionHost {
    public typealias HTTPTransport = @Sendable (HTTPRequestSpec) async throws -> HTTPResponseSpec
    public typealias URLOpener = @MainActor @Sendable (URL, String?, Bool) async throws -> Void
    public typealias KeyComboPoster = @MainActor @Sendable (KeyComboSpec) async throws -> Void

    public static let inceptionExtensionIdentifier = "app.bobclip.inception"
    public static let inceptionActionIdentifier = "bobclip.inception.install"
    public static let seededBundledExtensionIDsKey = "BobClipSeededBundledExtensionIDs"

    private static let iconFileExtensions: Set<String> = [
        "png", "svg", "icns", "pdf", "jpg", "jpeg", "tiff", "tif", "webp", "gif", "ico"
    ]

    // MARK: - Subsystem Dependencies

    public let defaultsStore: DefaultsStore
    public let userDefaults: UserDefaults
    public let persistenceStore: CoreDataPersistenceStore
    public let keychainService: ExtensionKeychainService
    public nonisolated let scriptRunner: any ScriptRunning
    public let browserIntegration: any BrowserQuerying
    public let pasteboard: PasteboardController
    public let cursorDetector: any CursorDetecting
    public let selectionGrabber: any SelectionGrabbing
    public let policyPipeline: PolicyPipeline
    public let eventMonitor: EventMonitorService
    public let actionExecutor: ActionExecutor
    public let iconRenderer: IconRenderer
    public let authCallbackCoordinator: DefaultAuthCallbackCoordinator
    public let httpServer: LocalHTTPServer
    public let urlSchemeRouter: URLSchemeRouter
    public let popupController: PopupPanelController
    public let spinnerController: SpinnerWindowController
    public let largeTextController: LargeTextWindowController
    public let statusHUDController: StatusHUDController
    public let settingsPresenter: any SettingsUIPresenting
    public let layoutItemEditorPopover: LayoutItemEditorPopover
    public let statusItemController: StatusItemController
    public let loginItemController: LoginItemController
    public let hotKeyController: HotKeyController
    public let packageLoader: ExtensionPackageLoader
    public let updateController: UpdateController
    public let logger: DebugConsoleLogger

    private let httpTransport: HTTPTransport
    private let urlOpener: URLOpener
    private let keyComboPoster: KeyComboPoster
    private let accessibilityTrustProvider: @Sendable () -> Bool
    private let accessibilityPermissionResetter: @Sendable (String) async -> Bool
    private let accessibilityUpgradeRetryDelaysNanoseconds: [UInt64]
    private let accessibilityNotificationFollowUpDelaysNanoseconds: [UInt64]
    private let bundleIdentifier: String
    private let extensionsDirectory: URL
    private let bundledExtensionsDirectory: URL?
    private let startLocalHTTPServerOnLaunch: Bool
    private let startEventMonitorOnLaunch: Bool
    private let checkAccessibilityOnLaunch: Bool
    private let startUpdateChecksOnLaunch: Bool
    private let accessibilitySettingsOpener: @MainActor @Sendable () -> Void

    // MARK: - Runtime State

    public private(set) var isStarted = false
    public private(set) var isEnabled: Bool
    public private(set) var isAccessibilityTrusted: Bool
    public let isAdHocSigned: Bool
    public private(set) var lastSelectionContext: SelectionContext?
    public private(set) var installedPackagesByID: [String: ParsedExtensionPackage] = [:]
    private var activeActionsByDescriptorID: [UUID: (action: ActionDefinition, options: [String: OptionValueModel])] = [:]
    private var activeInceptionMatchesByDescriptorID: [UUID: InceptionSnippetMatch] = [:]
    private var eventStreamTask: Task<Void, Never>?
    private var activeTriggerTask: Task<Void, Never>?
    private var activeGrabToken: CancellationToken?
    private enum AccessibilityTransitionKind {
        case upgrade
        case downgrade
    }

    private var accessibilityTrustTask: Task<Void, Never>?
    private var accessibilityNotificationFollowUpTask: Task<Void, Never>?
    private var accessibilityTransitionTask: Task<Void, Never>?
    private var accessibilityTransitionKind: AccessibilityTransitionKind?
    private var accessibilityNotificationObserver: NSObjectProtocol?
    private var appDidBecomeActiveObserver: NSObjectProtocol?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var lastObservedSystemAccessibilityTrust: Bool
    private var isRestartingEventMonitor = false
    private var activeExecutionToken: CancellationToken?
    private var lastTriggerContext: SelectionContext?
    private var settingsMessageQueueTail: Task<Void, Never>?

    // MARK: - Initialization

    public init(
        defaultsStore: DefaultsStore = .shared,
        userDefaults: UserDefaults = .standard,
        persistenceStore: CoreDataPersistenceStore? = nil,
        keychainService: ExtensionKeychainService = ExtensionKeychainService(),
        scriptRunner: (any ScriptRunning)? = nil,
        browserIntegration: (any BrowserQuerying)? = nil,
        pasteboard: PasteboardController = PasteboardController(),
        cursorDetector: any CursorDetecting = CursorDetector(),
        selectionGrabber: (any SelectionGrabbing)? = nil,
        policyPipeline: PolicyPipeline? = nil,
        eventMonitor: EventMonitorService? = nil,
        actionExecutor: ActionExecutor? = nil,
        iconRenderer: IconRenderer? = nil,
        authCallbackCoordinator: DefaultAuthCallbackCoordinator? = nil,
        httpServer: LocalHTTPServer? = nil,
        urlSchemeRouter: URLSchemeRouter? = nil,
        popupController: PopupPanelController? = nil,
        spinnerController: SpinnerWindowController = .shared,
        largeTextController: LargeTextWindowController = .shared,
        statusHUDController: StatusHUDController = .shared,
        settingsPresenter: (any SettingsUIPresenting)? = nil,
        layoutItemEditorPopover: LayoutItemEditorPopover = LayoutItemEditorPopover(),
        statusItemController: StatusItemController? = nil,
        loginItemController: LoginItemController? = nil,
        hotKeyController: HotKeyController? = nil,
        packageLoader: ExtensionPackageLoader = ExtensionPackageLoader(),
        updateController: UpdateController? = nil,
        extensionsDirectory: URL = AppInfo.extensionsDirectory,
        bundledExtensionsDirectory: URL? = Bundle.main.resourceURL?.appendingPathComponent("Extensions", isDirectory: true),
        logger: DebugConsoleLogger = .shared,
        httpTransport: HTTPTransport? = nil,
        urlOpener: URLOpener? = nil,
        keyComboPoster: KeyComboPoster? = nil,
        accessibilityTrustProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        adHocSignatureProvider: @escaping @Sendable () -> Bool = { AppCoordinator.currentProcessIsAdHocSigned() },
        accessibilityPermissionResetter: (@Sendable (String) async -> Bool)? = nil,
        bundleIdentifier: String = AppInfo.bundleIdentifier,
        accessibilityUpgradeRetryDelaysNanoseconds: [UInt64] = [200_000_000, 400_000_000, 800_000_000, 1_200_000_000],
        accessibilityNotificationFollowUpDelaysNanoseconds: [UInt64] = [200_000_000, 600_000_000],
        startLocalHTTPServerOnLaunch: Bool = true,
        startEventMonitorOnLaunch: Bool = true,
        checkAccessibilityOnLaunch: Bool = true,
        startUpdateChecksOnLaunch: Bool = true,
        accessibilitySettingsOpener: (@MainActor @Sendable () -> Void)? = nil
    ) throws {
        let weakSelfBox = UncheckedBox<AppCoordinator>()
        let resolvedPersistence = try persistenceStore ?? CoreDataPersistenceStore(defaults: defaultsStore)
        let resolvedScriptRunner = scriptRunner ?? ScriptRunnerService(defaults: defaultsStore)
        let resolvedBrowser = browserIntegration ?? BrowserIntegration(scriptRunner: resolvedScriptRunner, timeout: 1.0)
        let resolvedGrabber = selectionGrabber ?? SelectionGrabEngine(
            pasteboard: pasteboard,
            configurationProvider: {
                SelectionGrabEngine.Configuration(
                    pasteboardRestoreDelay: defaultsStore.pasteboardRestoreDelay,
                    maxSelectionTextLength: defaultsStore.maxSelectionTextLength
                )
            }
        )
        let resolvedEventMonitor = eventMonitor ?? EventMonitorService(
            defaultsStore: defaultsStore,
            inProcessBackendFactory: {
                InProcessEventMonitorBackend(
                    accessibilityTrustProvider: accessibilityTrustProvider,
                    cursorCategoryProvider: { cursorDetector.currentCursorCategory() }
                )
            }
        )
        let resolvedSystemServices = RuntimeSystemServices(
            pasteboard: pasteboard,
            onOpenSettings: {
                Task { @MainActor in
                    weakSelfBox.value?.showSettings(pane: nil)
                }
            }
        )
        let resolvedActionExecutor = actionExecutor ?? ActionExecutor(systemServices: resolvedSystemServices)
        let resolvedIconRenderer = iconRenderer ?? IconRenderer(userDefaults: userDefaults, maxMemoryCacheEntries: 64)
        let resolvedAuthCoordinator = authCallbackCoordinator ?? DefaultAuthCallbackCoordinator(keychain: keychainService)
        let resolvedSettingsPresenter = settingsPresenter ?? OutOfProcessSettingsPresenter(logger: logger)
        let initialTrust = accessibilityTrustProvider()

        self.defaultsStore = defaultsStore
        self.userDefaults = userDefaults
        self.persistenceStore = resolvedPersistence
        self.keychainService = keychainService
        self.scriptRunner = resolvedScriptRunner
        self.browserIntegration = resolvedBrowser
        self.pasteboard = pasteboard
        self.cursorDetector = cursorDetector
        self.selectionGrabber = resolvedGrabber
        self.eventMonitor = resolvedEventMonitor
        self.actionExecutor = resolvedActionExecutor
        self.iconRenderer = resolvedIconRenderer
        self.authCallbackCoordinator = resolvedAuthCoordinator
        self.popupController = popupController ?? PopupPanelController(
            iconRenderer: resolvedIconRenderer,
            accessibilityTrustProvider: accessibilityTrustProvider
        )
        self.spinnerController = spinnerController
        self.largeTextController = largeTextController
        self.statusHUDController = statusHUDController
        self.settingsPresenter = resolvedSettingsPresenter
        self.layoutItemEditorPopover = layoutItemEditorPopover
        self.statusItemController = statusItemController ?? StatusItemController(defaultsStore: defaultsStore)
        self.loginItemController = loginItemController ?? LoginItemController(defaultsStore: defaultsStore, logger: logger)
        self.hotKeyController = hotKeyController ?? HotKeyController(logger: logger)
        self.packageLoader = packageLoader
        self.updateController = updateController ?? UpdateController(defaultsStore: defaultsStore, logger: logger)
        self.extensionsDirectory = extensionsDirectory
        self.bundledExtensionsDirectory = bundledExtensionsDirectory
        self.logger = logger
        self.isEnabled = defaultsStore.isEnabled
        self.isAccessibilityTrusted = initialTrust
        self.isAdHocSigned = adHocSignatureProvider()
        self.startLocalHTTPServerOnLaunch = startLocalHTTPServerOnLaunch
        self.startEventMonitorOnLaunch = startEventMonitorOnLaunch
        self.startUpdateChecksOnLaunch = startUpdateChecksOnLaunch

        self.policyPipeline = policyPipeline ?? PolicyPipeline(
            configurationProvider: {
                await weakSelfBox.value?.currentPolicyConfiguration() ?? PolicyConfiguration(defaults: defaultsStore)
            },
            cursorDetector: cursorDetector
        )

        self.httpServer = httpServer ?? LocalHTTPServer(
            userDefaults: userDefaults,
            iconRenderer: resolvedIconRenderer,
            authCallbackCoordinator: resolvedAuthCoordinator,
            parseConfigHandler: { rawInput in
                try Self.encodeParsedConfigResponse(from: rawInput)
            }
        )

        self.urlSchemeRouter = urlSchemeRouter ?? URLSchemeRouter(
            authCallbackCoordinator: resolvedAuthCoordinator,
            installZipHandler: { data, url in
                guard let coordinator = weakSelfBox.value else { return nil }
                return try await coordinator.installExtensionArchive(data: data, sourceURL: url)
            },
            launchHandler: {
                MainActor.assumeIsolated {
                    weakSelfBox.value?.showSettings(pane: nil)
                }
            }
        )

        self.httpTransport = httpTransport ?? Self.defaultHTTPTransport
        self.urlOpener = urlOpener ?? { url, bundleID, inBackground in
            try await Self.defaultOpenURL(
                url,
                bundleIdentifier: bundleID,
                inBackground: inBackground,
                browserIntegration: resolvedBrowser
            )
        }
        self.keyComboPoster = keyComboPoster ?? Self.defaultPostKeyCombo
        self.accessibilityTrustProvider = accessibilityTrustProvider
        self.accessibilityPermissionResetter = accessibilityPermissionResetter ?? Self.defaultResetAccessibilityPermission
        self.bundleIdentifier = bundleIdentifier
        self.accessibilityUpgradeRetryDelaysNanoseconds = accessibilityUpgradeRetryDelaysNanoseconds
        self.accessibilityNotificationFollowUpDelaysNanoseconds = accessibilityNotificationFollowUpDelaysNanoseconds
        self.lastObservedSystemAccessibilityTrust = initialTrust
        self.checkAccessibilityOnLaunch = checkAccessibilityOnLaunch
        self.accessibilitySettingsOpener = accessibilitySettingsOpener ?? {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }

        super.init()
        weakSelfBox.value = self
        wireInternalCallbacks()
    }

    // MARK: - Lifecycle

    /// Hydrates persistence, seeds built-in layout, starts HTTP server and event monitoring.
    public func start() async {
        guard !isStarted else { return }
        isStarted = true

        logger.isPaused = false
        logger.showPrivateData = defaultsStore.debugShowPrivateData
        BobClipL10n.shared.setLanguage(defaultsStore.appLanguage)
        statusItemController.refreshLocalizedTitles()
        if let cursor = cursorDetector as? CursorDetector {
            cursor.preloadSystemCursorDigests()
        }

        do {
            try await persistenceStore.seedDefaultLayoutIfNeeded()
        } catch {
            logger.log(level: .error, category: "Persistence", message: "Failed to seed default layout: \(error.localizedDescription)")
        }

        await seedBundledExtensionsIfNeeded()
        await reloadInstalledExtensionsAndSettings()

        if startLocalHTTPServerOnLaunch {
            do {
                let port = try httpServer.start()
                logger.log(level: .info, category: "HTTPServer", message: "Listening on 127.0.0.1:\(port)")
            } catch {
                logger.log(level: .warning, category: "HTTPServer", message: "Could not start local HTTP server: \(error.localizedDescription)")
            }
        }

        statusItemController.updateEnabledState(isEnabled)
        statusItemController.setVisible(defaultsStore.showMenuBarIcon)

        hotKeyController.configure(
            appear: HotkeyShortcut.load(from: userDefaults, key: HotkeyShortcut.appearDefaultsKey),
            popupAgain: HotkeyShortcut.load(from: userDefaults, key: HotkeyShortcut.popupAgainDefaultsKey)
        )

        installMemoryPressureHandler()

        if startEventMonitorOnLaunch {
            startEventStreamLoop()
            do {
                try await eventMonitor.start()
                logger.log(
                    level: .info,
                    category: "EventMonitor",
                    message: "Event monitor started (backend=\(eventMonitor.activeBackendKind.rawValue), capture=\(eventMonitor.activeCaptureMode.rawValue), axTrusted=\(accessibilityTrustProvider()))"
                )
            } catch {
                logger.log(level: .warning, category: "EventMonitor", message: "Event monitor failed to start: \(error.localizedDescription)")
            }
        }

        startAccessibilityTrustMonitoring()

        if checkAccessibilityOnLaunch {
            handleLaunchAccessibilityPermissionCheck()
        }

        if startUpdateChecksOnLaunch {
            updateController.startAutomaticChecksIfNeeded()
        }
    }

    private func installMemoryPressureHandler() {
        memoryPressureSource?.cancel()
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.iconRenderer.clearMemoryCache()
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    /// Stops event monitoring, HTTP server, and dismisses any active popup/overlays.
    public func stop() async {
        stopLocalServicesImmediately()
        await eventMonitor.stop()
    }

    /// Performs immediate synchronous teardown of local sockets, hotkeys, and UI overlays
    /// for use inside `applicationWillTerminate`.
    public func stopLocalServicesImmediately() {
        isStarted = false
        eventStreamTask?.cancel()
        eventStreamTask = nil
        activeTriggerTask?.cancel()
        activeTriggerTask = nil
        activeGrabToken?.cancel()
        activeGrabToken = nil
        accessibilityTrustTask?.cancel()
        accessibilityTrustTask = nil
        accessibilityNotificationFollowUpTask?.cancel()
        accessibilityNotificationFollowUpTask = nil
        accessibilityTransitionTask?.cancel()
        accessibilityTransitionTask = nil
        accessibilityTransitionKind = nil
        isRestartingEventMonitor = false
        if let observer = accessibilityNotificationObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            accessibilityNotificationObserver = nil
        }
        if let observer = appDidBecomeActiveObserver {
            NotificationCenter.default.removeObserver(observer)
            appDidBecomeActiveObserver = nil
        }
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        settingsMessageQueueTail?.cancel()
        settingsMessageQueueTail = nil
        activeExecutionToken?.cancel()
        activeExecutionToken = nil
        hotKeyController.unregisterAll()
        updateController.stopAutomaticChecks()
        httpServer.stop()
        settingsPresenter.stop()
        popupController.dismiss()
        spinnerController.hide()
    }

    public func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaultsStore.isEnabled = enabled
        statusItemController.updateEnabledState(enabled)
        settingsPresenter.notifyEnabledChanged(enabled)
        if !enabled {
            popupController.dismiss()
        }
    }

    public func setAppLanguage(_ language: AppLanguage) {
        defaultsStore.appLanguage = language
        BobClipL10n.shared.setLanguage(language)
        statusItemController.refreshLocalizedTitles()
        settingsPresenter.notifyLanguageChanged(language)
    }

    // MARK: - User & Scripting Actions

    public func showSettings(pane: String? = nil) {
        settingsPresenter.showSettings(pane: pane)
    }

    public func showIconPicker(
        initialSpecifier: String? = nil,
        targetItemID: UUID? = nil,
        onSelect: (@MainActor @Sendable (ParsedIconSpecifier) -> Void)? = nil
    ) {
        settingsPresenter.showIconPicker(
            initialSpecifier: initialSpecifier,
            targetItemID: targetItemID,
            onSelect: onSelect
        )
    }

    public func showDebugConsole() {
        settingsPresenter.showDebugConsole()
    }

    public func showSoftwareUpdate() {
        settingsPresenter.showSoftwareUpdate()
    }

    public func triggerAppear(overrideText: String? = nil) async {
        if let overrideText, !overrideText.isEmpty {
            let analysis = ContentIntelligence.analyze(text: overrideText)
            let context = SelectionContext(
                text: overrideText,
                trigger: .appleScript,
                grabStrategy: .accessibility,
                environment: await captureEnvironmentContext(location: nil),
                extracted: analysis.extracted,
                stats: analysis.stats,
                canCopy: true,
                canCut: false,
                canPaste: false,
                hasFormatting: analysis.hasFormatting
            )
            await presentPopup(for: context)
            return
        }

        let triggerEvent = SelectionTriggerEvent(
            kind: .manual,
            location: ScreenPoint(NSEvent.mouseLocation),
            modifiers: currentModifierFlags(),
            bundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        )
        await handleTriggerEvent(triggerEvent)
    }

    public func popupAgain() async {
        guard let lastSelectionContext else {
            await triggerAppear()
            return
        }
        await presentPopup(for: lastSelectionContext)
    }

    @discardableResult
    public func handleIncomingURL(_ url: URL) async -> URLSchemeRouteResult? {
        guard urlSchemeRouter.canHandle(url) else { return nil }
        do {
            let result = try await urlSchemeRouter.handle(url)
            if let message = result.message {
                statusHUDController.show(style: result.handled ? .success(message) : .failure(message))
            }
            return result
        } catch {
            logger.log(level: .error, category: "URLScheme", message: "URL routing failed: \(error.localizedDescription)")
            statusHUDController.show(style: .failure(error.localizedDescription))
            return URLSchemeRouteResult(handled: false, action: "error", message: error.localizedDescription)
        }
    }

    // MARK: - Extension Installation & Persistence

    @discardableResult
    public func installExtension(at url: URL) async throws -> ParsedExtensionPackage {
        let parsed = try packageLoader.loadExtension(at: url)
        try await persistInstalledPackage(parsed, installMethod: installMethod(for: parsed.format))
        await reloadInstalledExtensionsAndSettings()
        let localizedName = BobClipL10n.resolveLocalizedName(defaultName: parsed.summary.name, localizedNames: parsed.summary.localizedNames)
        statusHUDController.show(style: .success(BobClipL10n.shared.format("hud.installed_format", localizedName)))
        return parsed
    }

    @discardableResult
    public func installSnippet(_ snippetText: String) async throws -> ParsedExtensionPackage {
        let parsed = try ExtensionParser.parseSnippet(snippetText)
        try await persistInstalledPackage(parsed, installMethod: .snippet)
        await reloadInstalledExtensionsAndSettings()
        let localizedName = BobClipL10n.resolveLocalizedName(defaultName: parsed.summary.name, localizedNames: parsed.summary.localizedNames)
        statusHUDController.show(style: .success(BobClipL10n.shared.format("hud.installed_format", localizedName)))
        return parsed
    }

    @discardableResult
    public func installExtensionArchive(data: Data, sourceURL: URL? = nil) async throws -> String {
        let archiveName = sourceURL?.lastPathComponent.isEmpty == false ? sourceURL!.lastPathComponent : "Extension.bobclipextz"
        let parsed = try packageLoader.loadExtension(fromArchiveData: data, archiveName: archiveName)
        try await persistInstalledPackage(parsed, installMethod: sourceURL != nil ? .urlScheme : .zipArchive)
        await reloadInstalledExtensionsAndSettings()
        let localizedName = BobClipL10n.resolveLocalizedName(defaultName: parsed.summary.name, localizedNames: parsed.summary.localizedNames)
        statusHUDController.show(style: .success(BobClipL10n.shared.format("hud.installed_format", localizedName)))
        return parsed.summary.name
    }

    public func reloadInstalledExtensionsAndSettings() async {
        var parsedMap: [String: ParsedExtensionPackage] = [:]

        do {
            let storedPackages = try await persistenceStore.loadAllPackages()
            for stored in storedPackages {
                if let parsed = parseStoredPackage(stored) {
                    parsedMap[parsed.summary.id] = parsed
                    actionExecutor.registerPackage(parsed)
                }
            }
        } catch {
            logger.log(level: .error, category: "Extensions", message: "Failed to load persisted packages: \(error.localizedDescription)")
        }

        installedPackagesByID = parsedMap
        await notifySettingsPersistenceUpdated()
    }

    public func buildHostSnapshot() async -> SettingsHostSnapshot {
        let general = SettingsGeneralSnapshot(
            isEnabled: isEnabled,
            appLanguage: defaultsStore.appLanguage,
            showMenuBarIcon: defaultsStore.showMenuBarIcon,
            launchAtLogin: defaultsStore.launchAtLogin,
            appearHotkey: HotkeyShortcut.load(from: userDefaults, key: HotkeyShortcut.appearDefaultsKey),
            popupAgainHotkey: HotkeyShortcut.load(from: userDefaults, key: HotkeyShortcut.popupAgainDefaultsKey),
            popupPosition: defaultsStore.popupPosition,
            popupTheme: defaultsStore.popupTheme,
            popupSize: defaultsStore.popupSize,
            presentationMode: defaultsStore.presentationMode,
            dragTriggerEnabled: defaultsStore.dragTriggerEnabled,
            doubleClickTriggerEnabled: defaultsStore.doubleClickTriggerEnabled,
            shiftClickTriggerEnabled: defaultsStore.shiftClickTriggerEnabled,
            holdTriggerEnabled: defaultsStore.holdTriggerEnabled,
            addressBarTriggerEnabled: defaultsStore.addressBarTriggerEnabled,
            appRuleMode: defaultsStore.appRuleMode,
            isAccessibilityTrusted: isAccessibilityTrusted,
            isAdHocSigned: isAdHocSigned,
            automaticallyInstallUpdates: defaultsStore.automaticallyInstallUpdates,
            checkForUpdatesAutomatically: defaultsStore.checkForUpdatesAutomatically
        )
        let persistence = await buildPersistenceSnapshot()
        return SettingsHostSnapshot(
            metadata: HostAppMetadata.current(isAdHocSigned: isAdHocSigned),
            general: general,
            persistence: persistence,
            updateStatus: updateController.currentStatus
        )
    }

    public func buildPersistenceSnapshot() async -> SettingsPersistenceSnapshot {
        let layoutItems = (try? await persistenceStore.loadLayoutItems()) ?? []
        let appRules = (try? await persistenceStore.loadAppRules()) ?? []
        let websiteRules = (try? await persistenceStore.loadWebsiteRules()) ?? []

        var packagesByID: [String: ExtensionPackageSummary] = Dictionary(
            uniqueKeysWithValues: BuiltInExtensionsCatalog.allPackages.map { ($0.id, $0) }
        )
        var iconFilesByID: [String: [LoadedPackageFileDTO]] = [:]

        for (extID, parsed) in installedPackagesByID {
            packagesByID[extID] = parsed.summary
            let iconDTOs = parsed.files
                .filter { file in
                    guard !file.isDirectory else { return false }
                    let ext = (file.relativePath as NSString).pathExtension.lowercased()
                    return Self.iconFileExtensions.contains(ext)
                }
                .map { LoadedPackageFileDTO($0) }
            if !iconDTOs.isEmpty {
                iconFilesByID[extID] = iconDTOs
            }
        }

        var optionValuesByID: [String: [String: OptionValueModel]] = [:]
        for extID in packagesByID.keys {
            if let opts = try? await persistenceStore.loadOptionValues(extensionIdentifier: extID), !opts.isEmpty {
                optionValuesByID[extID] = opts
            }
        }

        return SettingsPersistenceSnapshot(
            layoutItems: layoutItems.sorted { $0.sortKey < $1.sortKey },
            packages: Array(packagesByID.values).sorted { $0.id < $1.id },
            optionValuesByExtensionID: optionValuesByID,
            appRules: appRules,
            websiteRules: websiteRules,
            iconFilesByExtensionID: iconFilesByID
        )
    }

    private func notifySettingsPersistenceUpdated() async {
        let snapshot = await buildPersistenceSnapshot()
        settingsPresenter.notifyPersistenceUpdated(snapshot)
    }

    private func seedBundledExtensionsIfNeeded() async {
        guard let dir = bundledExtensionsDirectory,
              FileManager.default.fileExists(atPath: dir.path) else {
            return
        }

        let supportedExtensions: Set<String> = [
            "bobclipextz",
            "popclipextz",
            "bobclipext",
            "popclipext",
            "bobcliptxt",
            "popcliptxt",
            "bobclipconfig",
            "popclipconfig"
        ]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let candidateURLs = entries
            .filter { supportedExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var seededIDs = Set(userDefaults.stringArray(forKey: Self.seededBundledExtensionIDsKey) ?? [])
        var didUpdateSeededList = false

        for url in candidateURLs {
            do {
                let parsed = try packageLoader.loadExtension(at: url)
                let id = parsed.summary.id
                guard !seededIDs.contains(id) else { continue }
                try await persistInstalledPackage(parsed, installMethod: installMethod(for: parsed.format))
                seededIDs.insert(id)
                didUpdateSeededList = true
                logger.log(level: .info, category: "Extensions", message: "Seeded bundled extension: \(parsed.summary.name)")
            } catch {
                logger.log(
                    level: .warning,
                    category: "Extensions",
                    message: "Failed to seed bundled extension \(url.lastPathComponent): \(error.localizedDescription)"
                )
            }
        }

        if didUpdateSeededList {
            userDefaults.set(Array(seededIDs).sorted(), forKey: Self.seededBundledExtensionIDsKey)
        }
    }

    // MARK: - Selection Handling & Popup Assembly

    public func handleTriggerEvent(_ event: SelectionTriggerEvent) async {
        // Ignore mouse-initiated triggers originating inside BobClip's own visible non-activating
        // popup panel while the same target app remains frontmost (clicking, shift-clicking,
        // double-clicking, or holding a popup button must not re-grab).
        let isPopupClickTrigger = event.kind == .hold
            || event.kind == .drag
            || event.kind == .multiClick
            || event.kind == .shiftClick
        let sameTargetApp = event.bundleIdentifier == nil
            || lastSelectionContext?.environment.bundleIdentifier == nil
            || event.bundleIdentifier?.caseInsensitiveCompare(lastSelectionContext?.environment.bundleIdentifier ?? "") == .orderedSame
        if isPopupClickTrigger,
           sameTargetApp,
           let panelFrame = popupController.panelFrame,
           panelFrame.contains((event.startLocation ?? event.location).cgPoint) {
            return
        }

        // Capture cursor, modifiers, and frontmost app synchronously BEFORE any async IPC.
        var env = captureSynchronousEnvironmentContext(
            location: event.location,
            mouseDownLocation: event.startLocation,
            initialCursorCategory: event.initialCursorCategory,
            clickCount: event.clickCount,
            bundleIdentifierOverride: event.bundleIdentifier,
            modifiersOverride: event.modifiers,
            isAddressBarTrigger: event.kind == .addressBar
        )

        let initialCursorSuffix = env.initialCursorCategory.map { ", initialCursor=\($0.rawValue)" } ?? ""
        logger.log(
            level: .debug,
            category: "Selection",
            message: "Trigger \(event.kind.rawValue) in \(env.bundleIdentifier ?? "<unknown>") (cursor=\(env.cursorCategory.rawValue)\(initialCursorSuffix))"
        )

        let shouldQueryBrowser = defaultsStore.enableBrowserURLDetection
            && env.bundleIdentifier.map { browserIntegration.supportsBundleIdentifier($0) } == true

        let browserTabTask: Task<BrowserTabInfo?, Never>?
        if shouldQueryBrowser, let bundleId = env.bundleIdentifier {
            let pid = env.processIdentifier
            let browser = browserIntegration
            browserTabTask = Task {
                try? await browser.queryActiveTab(bundleIdentifier: bundleId, processIdentifier: pid)
            }
        } else {
            browserTabTask = nil
        }

        let token = CancellationToken()
        activeGrabToken?.cancel()
        activeGrabToken = token
        defer {
            if activeGrabToken === token {
                activeGrabToken = nil
            }
        }

        // Only block before policy/grab when website rules are actually configured.
        // Otherwise let browser AppleScript run in parallel so slow or denied Automation
        // never delays or blocks Chrome word-selection grabbing.
        var awaitedTabBeforeGrab = false
        if let browserTabTask {
            let policyConfig = await currentPolicyConfiguration()
            if token.isCancelled || Task.isCancelled {
                browserTabTask.cancel()
                return
            }
            let hasEnabledWebsiteRules = policyConfig.websiteRules.contains(where: \.isEnabled)
            if hasEnabledWebsiteRules {
                if let tabInfo = await browserTabTask.value {
                    env.browserURL = tabInfo.url
                    env.browserPageTitle = tabInfo.title
                    env.isAddressBarFocused = env.isAddressBarFocused || tabInfo.isAddressBarFocused
                }
                awaitedTabBeforeGrab = true
            }
        }

        if token.isCancelled || Task.isCancelled {
            browserTabTask?.cancel()
            return
        }

        let evaluation = await policyPipeline.evaluate(trigger: event.kind, environment: env, axRole: nil)
        guard !token.isCancelled && !Task.isCancelled else {
            browserTabTask?.cancel()
            return
        }
        guard evaluation.decision.allowed else {
            browserTabTask?.cancel()
            dismissPendingPopupIfNeeded()
            logger.log(
                level: .debug,
                category: "Policy",
                message: "Trigger \(event.kind.rawValue) suppressed: \(evaluation.decision.reason ?? "denied")"
            )
            return
        }

        do {
            guard var context = try await selectionGrabber.grabSelection(
                trigger: event.kind,
                preferredStrategies: evaluation.decision.grabStrategies,
                environment: env,
                cancellation: token
            ) else {
                browserTabTask?.cancel()
                dismissPendingPopupIfNeeded()
                logger.log(
                    level: .debug,
                    category: "Grab",
                    message: "No selection captured for \(event.kind.rawValue) in \(env.bundleIdentifier ?? "<unknown>") (axTrusted=\(accessibilityTrustProvider()))"
                )
                return
            }

            if token.isCancelled || Task.isCancelled {
                browserTabTask?.cancel()
                return
            }

            if let browserTabTask, !awaitedTabBeforeGrab {
                if let tabInfo = await Self.awaitWithTimeout(browserTabTask, timeoutSeconds: 0.25) {
                    context.environment.browserURL = tabInfo.url
                    context.environment.browserPageTitle = tabInfo.title
                    context.environment.isAddressBarFocused = context.environment.isAddressBarFocused || tabInfo.isAddressBarFocused
                }
            }

            guard !token.isCancelled && !Task.isCancelled else {
                return
            }

            logger.log(
                level: .debug,
                category: "Grab",
                message: "Captured \(context.text.count) chars via \(context.grabStrategy.rawValue) in \(context.environment.bundleIdentifier ?? "<unknown>")",
                privateDetail: context.text
            )
            await presentPopup(for: context)
        } catch is CancellationError {
            browserTabTask?.cancel()
            return
        } catch {
            browserTabTask?.cancel()
            dismissPendingPopupIfNeeded()
            logger.log(level: .error, category: "Grab", message: "Selection grab failed: \(error.localizedDescription)")
        }
    }

    private func dismissPendingPopupIfNeeded() {
        if popupController.hasPendingDeferredDismiss {
            popupController.dismiss()
        }
    }

    /// Evaluates Inception + visible layout actions for `context` and displays the popup bar.
    public func presentPopup(for context: SelectionContext) async {
        lastSelectionContext = context
        lastTriggerContext = context

        let descriptors = await buildPopupDescriptors(for: context)
        guard !descriptors.isEmpty else {
            logger.log(
                level: .debug,
                category: "Popup",
                message: "No matching popup actions for selection in \(context.environment.bundleIdentifier ?? "<unknown>")"
            )
            popupController.dismiss()
            return
        }

        popupController.show(
            items: descriptors,
            for: context,
            theme: defaultsStore.popupTheme,
            position: defaultsStore.popupPosition,
            size: defaultsStore.popupSize,
            presentation: defaultsStore.presentationMode,
            showActionLabels: defaultsStore.showActionLabels,
            maxActionsPerRow: defaultsStore.maxActionsPerRow,
            onTriggerAction: { [weak self] descriptor, modifiers in
                guard let self else { return }
                Task { @MainActor in
                    await self.executePopupDescriptor(descriptor, modifiers: modifiers, context: context)
                }
            },
            onDismiss: nil,
            onEditItem: { [weak self] descriptor in
                self?.presentInlineEditor(for: descriptor)
            }
        )
    }

    /// Computes filtered, dynamic, and Inception `PopupBarItemDescriptor`s without requiring a visible window.
    public func buildPopupDescriptors(for context: SelectionContext) async -> [PopupBarItemDescriptor] {
        activeActionsByDescriptorID.removeAll()
        activeInceptionMatchesByDescriptorID.removeAll()

        let layoutItems = (try? await persistenceStore.loadLayoutItems()) ?? []

        var optionCache: [String: [String: OptionValueModel]] = [:]
        var descriptors: [PopupBarItemDescriptor] = []

        // 1. Inception snippet detection: offer one-click inline install when selected text is an extension snippet.
        if context.hasVisibleText, let inceptionMatch = ExtensionParser.detectInceptionSnippet(in: context.text) {
            let id = UUID()
            activeInceptionMatchesByDescriptorID[id] = inceptionMatch
            let localizedPkgName = BobClipL10n.resolveLocalizedName(
                defaultName: inceptionMatch.package.summary.name,
                localizedNames: inceptionMatch.package.summary.localizedNames
            )
            descriptors.append(
                PopupBarItemDescriptor(
                    id: id,
                    layoutItemId: id,
                    kind: .action,
                    title: BobClipL10n.shared.format("inception.install_format", localizedPkgName),
                    icon: .symbol(name: "plus.square.on.square"),
                    presentation: .iconAndText,
                    showAsText: true
                )
            )
        }

        // 2. Walk persisted layout items in sortKey order.
        let sortedRoots = layoutItems
            .filter { $0.enabled && !$0.isTrashed }
            .sorted { $0.sortKey < $1.sortKey }

        for item in sortedRoots {
            let built = await buildDescriptors(
                for: item,
                context: context,
                optionCache: &optionCache
            )
            descriptors.append(contentsOf: built)
        }

        return normalizeSeparators(descriptors)
    }

    private func buildDescriptors(
        for item: LayoutItemModel,
        context: SelectionContext,
        optionCache: inout [String: [String: OptionValueModel]]
    ) async -> [PopupBarItemDescriptor] {
        switch item.kind {
        case .separator, .sectionBreak, .pageBreak:
            return [PopupBarItemDescriptor(from: item)]

        case .folder:
            var childDescriptors: [PopupBarItemDescriptor] = []
            for child in item.children.filter({ $0.enabled && !$0.isTrashed }).sorted(by: { $0.sortKey < $1.sortKey }) {
                let built = await buildDescriptors(for: child, context: context, optionCache: &optionCache)
                childDescriptors.append(contentsOf: built)
            }
            let normalizedChildren = normalizeSeparators(childDescriptors)
            guard !normalizedChildren.isEmpty else { return [] }
            return [
                PopupBarItemDescriptor(
                    id: item.id,
                    layoutItemId: item.id,
                    kind: .folder,
                    title: item.customTitle ?? item.canonical,
                    icon: item.customIcon ?? .symbol(name: "folder"),
                    colorHex: item.options["colorHex"]?.stringValue,
                    presentation: item.presentation,
                    children: normalizedChildren
                )
            ]

        case .action:
            if !context.hasVisibleText,
               item.canonical != BuiltInExtensionsCatalog.pasteIdentifier,
               item.canonical != "\(BuiltInExtensionsCatalog.pasteIdentifier).action" {
                return []
            }
            guard let package = resolvePackage(forCanonical: item.canonical) else {
                return []
            }
            let mergedOptions = await resolvedOptions(for: item, package: package, cache: &optionCache)
            let pkgFiles = installedPackagesByID[package.id]?.files ?? []
            let iconContext = makeIconContext(for: package, files: pkgFiles)
            let dynamicActions = (try? await actionExecutor.resolveDynamicActions(
                for: package,
                files: pkgFiles,
                context: context,
                options: mergedOptions,
                host: self,
                cancellation: .neverCancelled
            )) ?? package.actions

            var optionMapByCanonical = optionCache
            optionMapByCanonical[package.id] = mergedOptions
            for action in dynamicActions {
                optionMapByCanonical[action.id] = mergedOptions
            }

            let visibleActions = policyPipeline.filterActions(
                dynamicActions,
                for: context,
                optionValuesByCanonical: optionMapByCanonical
            )

            return visibleActions.compactMap { action -> PopupBarItemDescriptor? in
                if action.isSubmenu {
                    let subChildren = action.submenuItems.map { subAction -> PopupBarItemDescriptor in
                        let subID = UUID()
                        if subAction.isSeparator {
                            return PopupBarItemDescriptor(
                                id: subID,
                                layoutItemId: item.id,
                                kind: .separator,
                                title: ""
                            )
                        }
                        if subAction.isHeading {
                            return PopupBarItemDescriptor(
                                id: subID,
                                layoutItemId: item.id,
                                kind: .action,
                                title: subAction.title,
                                icon: nil,
                                presentation: .textOnly,
                                showAsText: true,
                                isEnabled: false
                            )
                        }
                        activeActionsByDescriptorID[subID] = (subAction, mergedOptions)
                        return submenuChildDescriptor(
                            id: subID,
                            layoutItem: item,
                            action: subAction,
                            iconContext: iconContext
                        )
                    }
                    guard !subChildren.isEmpty else { return nil }
                    let localizedSubmenuTitle = BobClipL10n.resolveLocalizedName(
                        defaultName: action.title,
                        localizedNames: action.localizedTitles
                    )
                    let effectiveCustomTitle = item.customTitle.flatMap { !$0.isEmpty && $0 != action.title ? $0 : nil }
                    return PopupBarItemDescriptor(
                        id: UUID(),
                        layoutItemId: item.id,
                        kind: .folder,
                        title: effectiveCustomTitle ?? localizedSubmenuTitle,
                        icon: item.customIcon ?? action.icon ?? package.icon,
                        iconContext: iconContext,
                        colorHex: item.options["colorHex"]?.stringValue,
                        presentation: item.presentation,
                        children: subChildren
                    )
                }

                let descriptorID = visibleActions.count == 1 ? item.id : UUID()
                activeActionsByDescriptorID[descriptorID] = (action, mergedOptions)
                return descriptor(
                    id: descriptorID,
                    layoutItem: item,
                    action: action,
                    defaultIcon: package.icon,
                    iconContext: iconContext
                )
            }
        }
    }

    private func makeIconContext(
        for package: ExtensionPackageSummary,
        files: [LoadedPackageFile]
    ) -> PopupPackageIconContext? {
        guard !package.isBuiltIn else { return nil }
        var filesMap: [String: Data] = [:]
        for file in files where !file.isDirectory {
            filesMap[file.relativePath] = file.data
        }
        return PopupPackageIconContext(
            packageBaseURL: package.packageURL,
            filesByRelativePath: filesMap
        )
    }

    private func descriptor(
        id: UUID,
        layoutItem: LayoutItemModel,
        action: ActionDefinition,
        defaultIcon: IconSpecifier?,
        iconContext: PopupPackageIconContext? = nil
    ) -> PopupBarItemDescriptor {
        let builtInAlt = BuiltInExtensionsCatalog.localizedAlternateTitle(for: action)
        let shiftAlt = action.metadata[ActionDefinition.shiftTitleMetadataKey]
        let optionAlt = action.metadata[ActionDefinition.optionTitleMetadataKey]
        let alternateTitle = builtInAlt?.title ?? shiftAlt ?? optionAlt
        let badge: String? = builtInAlt?.badge ?? (shiftAlt != nil ? "⇧" : (optionAlt != nil ? "⌥" : nil))
        let localizedActionTitle = BobClipL10n.resolveLocalizedName(
            defaultName: action.title,
            localizedNames: action.localizedTitles
        )
        let effectiveCustomTitle = layoutItem.customTitle.flatMap { !$0.isEmpty && $0 != action.title ? $0 : nil }

        return PopupBarItemDescriptor(
            id: id,
            layoutItemId: layoutItem.id,
            kind: .action,
            title: effectiveCustomTitle ?? localizedActionTitle,
            alternateTitle: alternateTitle,
            modifierBadge: badge,
            icon: layoutItem.customIcon ?? action.icon ?? defaultIcon,
            iconContext: iconContext,
            colorHex: layoutItem.options["colorHex"]?.stringValue,
            presentation: layoutItem.presentation,
            showAsText: action.showAsText
        )
    }

    private func submenuChildDescriptor(
        id: UUID,
        layoutItem: LayoutItemModel,
        action: ActionDefinition,
        iconContext: PopupPackageIconContext? = nil
    ) -> PopupBarItemDescriptor {
        let shiftAlt = action.metadata[ActionDefinition.shiftTitleMetadataKey]
        let optionAlt = action.metadata[ActionDefinition.optionTitleMetadataKey]
        let alternateTitle = shiftAlt ?? optionAlt
        let badge: String? = shiftAlt != nil ? "⇧" : (optionAlt != nil ? "⌥" : nil)
        let localizedActionTitle = BobClipL10n.resolveLocalizedName(
            defaultName: action.title,
            localizedNames: action.localizedTitles
        )
        let childIcon = action.icon
        let presentation: PresentationMode = childIcon == nil
            ? .textOnly
            : (action.showAsText ? .iconAndText : layoutItem.presentation)
        return PopupBarItemDescriptor(
            id: id,
            layoutItemId: layoutItem.id,
            kind: .action,
            title: localizedActionTitle,
            alternateTitle: alternateTitle,
            modifierBadge: badge,
            icon: childIcon,
            iconContext: iconContext,
            colorHex: layoutItem.options["colorHex"]?.stringValue,
            presentation: presentation,
            showAsText: action.showAsText || childIcon == nil
        )
    }

    /// Executes a resolved popup descriptor directly (useful for programmatic triggers and tests).
    @discardableResult
    public func executeDescriptor(
        id descriptorID: UUID,
        modifiers: ModifierFlags = [],
        context: SelectionContext
    ) async throws -> ActionExecutionResult? {
        if let inceptionMatch = activeInceptionMatchesByDescriptorID[descriptorID] {
            _ = try await installSnippet(inceptionMatch.snippetText)
            let localizedPkgName = BobClipL10n.resolveLocalizedName(
                defaultName: inceptionMatch.package.summary.name,
                localizedNames: inceptionMatch.package.summary.localizedNames
            )
            return ActionExecutionResult(
                succeeded: true,
                outputText: inceptionMatch.package.summary.id,
                feedback: .successTick(message: BobClipL10n.shared.format("hud.installed_format", localizedPkgName)),
                shouldDismissPopup: true,
                shouldRestorePasteboard: true
            )
        }

        guard let entry = activeActionsByDescriptorID[descriptorID] else {
            return nil
        }

        var executionContext = context
        executionContext.environment.modifiers = modifiers
        let token = CancellationToken()
        return try await actionExecutor.execute(
            action: entry.action,
            context: executionContext,
            options: entry.options,
            host: self,
            cancellation: token
        )
    }

    private func executePopupDescriptor(
        _ descriptor: PopupBarItemDescriptor,
        modifiers: ModifierFlags,
        context: SelectionContext
    ) async {
        if let inceptionMatch = activeInceptionMatchesByDescriptorID[descriptor.id] {
            do {
                _ = try await installSnippet(inceptionMatch.snippetText)
            } catch {
                statusHUDController.show(style: .failure(error.localizedDescription))
            }
            return
        }

        guard let entry = activeActionsByDescriptorID[descriptor.id] else {
            return
        }

        var executionContext = context
        executionContext.environment.modifiers = modifiers

        let token = CancellationToken()
        activeExecutionToken?.cancel()
        activeExecutionToken = token

        spinnerController.show(
            message: descriptor.title,
            near: context.anchorPoint?.cgPoint,
            cancellation: token
        )

        defer {
            spinnerController.hide()
            if activeExecutionToken === token {
                activeExecutionToken = nil
            }
        }

        do {
            let result = try await actionExecutor.execute(
                action: entry.action,
                context: executionContext,
                options: entry.options,
                host: self,
                cancellation: token
            )
            if case .openPopup = result.feedback {
                await presentPopup(for: context)
            }
        } catch is CancellationError {
            statusHUDController.show(style: .status(BobClipL10n.shared.string("hud.cancelled")))
        } catch {
            statusHUDController.show(style: .failure(error.localizedDescription))
        }
    }

    // MARK: - ActionHostProviding & RichPasteboardActionHost

    public func copyText(_ text: String) async throws {
        await pasteboard.writeText(text, plainTextOnly: true)
    }

    public func copyRichText(_ text: String, html: String?, rtfData: Data?, plainTextOnly: Bool) async throws {
        await pasteboard.writeRichText(text, html: html, rtfData: rtfData, plainTextOnly: plainTextOnly)
    }

    public func pasteText(_ text: String, plainTextOnly: Bool) async throws {
        let snapshot = defaultsStore.restorePasteboardAfterAction ? await pasteboard.snapshot() : nil
        await pasteboard.writeText(text, plainTextOnly: plainTextOnly)
        let expectedChangeCount = await pasteboard.changeCount()
        try await keyComboPoster(KeyComboSpec(keyCode: 9, key: "v", modifiers: .command))

        if let snapshot {
            let delay = defaultsStore.pasteboardRestoreDelay
            Task { [pasteboard] in
                if delay > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                }
                _ = await pasteboard.restoreIfUnchanged(snapshot, expectedChangeCount: expectedChangeCount)
            }
        }
    }

    public func performKeyCombo(_ combo: KeyComboSpec) async throws {
        try await keyComboPoster(combo)
    }

    public func openURL(_ url: URL, bundleIdentifier: String?, inBackground: Bool) async throws {
        try await urlOpener(url, bundleIdentifier, inBackground)
    }

    public func showFeedback(_ feedback: ExecutionFeedback) async {
        switch feedback {
        case .inlineResult(let text, let title, _):
            largeTextController.show(text: text, title: title) { [weak self] action in
                self?.handleLargeTextOverlayAction(action)
            }
        case .previewResult(let text, let title, let actions):
            largeTextController.show(text: text, title: title, actions: actions) { [weak self] action in
                self?.handleLargeTextOverlayAction(action)
            }
        case .openPopup:
            if let ctx = lastTriggerContext {
                await presentPopup(for: ctx)
            }
        default:
            statusHUDController.show(feedback: feedback)
        }
    }

    public func readSecret(extensionId: String, key: String, scope: AuthKeychainScope) async throws -> String? {
        try keychainService.readSecret(extensionIdentifier: extensionId, key: key, scope: scope)
    }

    public func writeSecret(_ value: String?, extensionId: String, key: String, scope: AuthKeychainScope) async throws {
        try keychainService.writeSecret(value, extensionIdentifier: extensionId, key: key, scope: scope)
    }

    public func performHTTPRequest(_ request: HTTPRequestSpec) async throws -> HTTPResponseSpec {
        try await httpTransport(request)
    }

    public func logMessage(_ message: String, privateDetail: String?) async {
        logger.log(level: .info, category: "Extension", message: message, privateDetail: privateDetail)
    }

    // MARK: - Private Wiring & Helpers

    private func wireInternalCallbacks() {
        statusItemController.setCallbacks(
            StatusItemController.Callbacks(
                onToggleEnabled: { [weak self] enabled in
                    self?.setEnabled(enabled)
                },
                onPopupAgain: { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        await self.popupAgain()
                    }
                },
                onOpenSettings: { [weak self] in
                    self?.showSettings(pane: nil)
                },
                onOpenAbout: { [weak self] in
                    self?.showSettings(pane: "About")
                },
                onOpenIconPicker: { [weak self] in
                    self?.showIconPicker()
                },
                onOpenDebugConsole: { [weak self] in
                    self?.showDebugConsole()
                },
                onDropFiles: { [weak self] urls in
                    guard let self else { return }
                    Task { @MainActor in
                        for url in urls {
                            do {
                                _ = try await self.installExtension(at: url)
                            } catch {
                                self.statusHUDController.show(style: .failure(error.localizedDescription))
                            }
                        }
                    }
                },
                onDropSnippet: { [weak self] snippet in
                    guard let self else { return }
                    Task { @MainActor in
                        do {
                            _ = try await self.installSnippet(snippet)
                        } catch {
                            self.statusHUDController.show(style: .failure(error.localizedDescription))
                        }
                    }
                },
                onQuit: {
                    NSApp.terminate(nil)
                }
            )
        )

        hotKeyController.onAppearHotKey = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.triggerAppear()
            }
        }
        hotKeyController.onPopupAgainHotKey = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.popupAgain()
            }
        }

        settingsPresenter.snapshotProvider = { [weak self] in
            guard let self else {
                return SettingsHostSnapshot(
                    metadata: HostAppMetadata.current(),
                    general: SettingsGeneralSnapshot(),
                    persistence: SettingsPersistenceSnapshot()
                )
            }
            return await self.buildHostSnapshot()
        }

        settingsPresenter.onClientMessage = { [weak self] clientID, message in
            guard let self else { return }
            let previousTask = self.settingsMessageQueueTail
            var createdTask: Task<Void, Never>?
            let nextTask = Task { @MainActor [weak self] in
                await previousTask?.value
                guard let self else { return }
                defer {
                    if self.settingsMessageQueueTail == createdTask {
                        self.settingsMessageQueueTail = nil
                    }
                }
                await self.handleSettingsClientMessage(message, from: clientID)
            }
            createdTask = nextTask
            self.settingsMessageQueueTail = nextTask
        }

        updateController.onStatusChanged = { [weak self] status in
            self?.settingsPresenter.notifyUpdateStatusChanged(status)
        }
        updateController.onPresentSoftwareUpdate = { [weak self] in
            self?.settingsPresenter.showSoftwareUpdate()
        }
        updateController.onCheckCompleted = { [weak self] userInitiated, outcome in
            self?.settingsPresenter.notifyCheckForUpdatesCompleted(userInitiated: userInitiated, outcome: outcome)
        }
        updateController.canAutoRelaunchNow = { [weak self] in
            guard let self else { return false }
            return !self.popupController.isVisible && self.activeExecutionToken == nil
        }
        if updateController.requestApplicationTermination == nil {
            updateController.requestApplicationTermination = {
                NSApp.terminate(nil)
            }
        }
    }

    private func handleSettingsClientMessage(_ message: SettingsUIToHostMessage, from clientID: UUID) async {
        switch message {
        case .ready, .setDebugConsoleSubscribed:
            break

        case .ping(let requestID):
            settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)

        case .updateGeneral(let patch, let requestID):
            await applyGeneralPatch(patch)
            settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)

        case .saveLayoutItems(let items, let requestID):
            do {
                try await persistenceStore.saveLayoutItems(items)
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)
            } catch {
                logger.log(level: .error, category: "Persistence", message: "Failed to save layout items: \(error.localizedDescription)")
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: error.localizedDescription), to: clientID)
            }

        case .saveOptionValues(let extensionID, let values, let requestID):
            do {
                try await persistenceStore.saveOptionValues(values, extensionIdentifier: extensionID)
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)
            } catch {
                logger.log(level: .error, category: "Persistence", message: "Failed to save option values: \(error.localizedDescription)")
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: error.localizedDescription), to: clientID)
            }

        case .saveAppRules(let rules, let requestID):
            do {
                try await persistenceStore.saveAppRules(rules)
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)
            } catch {
                logger.log(level: .error, category: "Persistence", message: "Failed to save app rules: \(error.localizedDescription)")
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: error.localizedDescription), to: clientID)
            }

        case .saveWebsiteRules(let rules, let requestID):
            do {
                try await persistenceStore.saveWebsiteRules(rules)
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)
            } catch {
                logger.log(level: .error, category: "Persistence", message: "Failed to save website rules: \(error.localizedDescription)")
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: error.localizedDescription), to: clientID)
            }

        case .installFromFile(let path, let requestID):
            do {
                _ = try await installExtension(at: URL(fileURLWithPath: path))
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)
            } catch {
                statusHUDController.show(style: .failure(error.localizedDescription))
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: error.localizedDescription), to: clientID)
            }

        case .installFromSnippet(let snippet, let requestID):
            do {
                _ = try await installSnippet(snippet)
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)
            } catch {
                statusHUDController.show(style: .failure(error.localizedDescription))
                settingsPresenter.send(.ack(requestID: requestID, errorMessage: error.localizedDescription), to: clientID)
            }

        case .requestPackageFiles(let extensionID, let requestID):
            let fileDTOs: [LoadedPackageFileDTO]
            if let parsed = installedPackagesByID[extensionID] {
                fileDTOs = parsed.files.map { LoadedPackageFileDTO($0) }
            } else if let stored = try? await persistenceStore.loadPackage(identifier: extensionID) {
                fileDTOs = stored.files.map { LoadedPackageFileDTO(relativePath: $0.path, data: $0.data, isDirectory: false) }
            } else {
                fileDTOs = []
            }
            settingsPresenter.send(
                .packageFilesResponse(requestID: requestID, extensionID: extensionID, files: fileDTOs),
                to: clientID
            )

        case .refreshAccessibility(let requestID):
            reconcileAccessibilityTrust()
            settingsPresenter.send(
                .accessibilityChanged(isTrusted: isAccessibilityTrusted, isAdHocSigned: isAdHocSigned),
                to: clientID
            )
            settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)

        case .resetAccessibilityPermission(let requestID):
            let trimmedID = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            let didReset: Bool
            if trimmedID.isEmpty {
                didReset = false
            } else {
                didReset = await accessibilityPermissionResetter(trimmedID)
            }
            reconcileAccessibilityTrust()
            accessibilitySettingsOpener()
            settingsPresenter.send(
                .resetAccessibilityResponse(
                    requestID: requestID,
                    didReset: didReset,
                    isTrusted: isAccessibilityTrusted
                ),
                to: clientID
            )

        case .debugConsoleCommand(let command):
            switch command {
            case .setPaused(let paused):
                logger.isPaused = paused
            case .setShowPrivateData(let showPrivateData):
                logger.showPrivateData = showPrivateData
                defaultsStore.debugShowPrivateData = showPrivateData
            case .clear:
                logger.clear()
            }

        case .iconPickerSelected(_, let targetItemID, let specifier, let colorHex):
            guard let targetItemID else { return }
            do {
                var items = try await persistenceStore.loadLayoutItems()
                LayoutTreeMutator.updateItem(
                    id: targetItemID,
                    title: nil,
                    presentation: nil,
                    normalizedColorHex: colorHex,
                    updateColorHex: colorHex != nil,
                    kind: nil,
                    customIcon: specifier,
                    in: &items
                )
                try await persistenceStore.saveLayoutItems(items)
                await notifySettingsPersistenceUpdated()
            } catch {
                logger.log(level: .error, category: "Persistence", message: "Failed to update item icon: \(error.localizedDescription)")
            }

        case .checkForUpdates(let userInitiated, let requestID):
            Task { @MainActor [weak self] in
                _ = await self?.updateController.checkForUpdates(userInitiated: userInitiated)
            }
            settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)

        case .performUpdateAction(let action, let requestID):
            updateController.performUserAction(action)
            settingsPresenter.send(.ack(requestID: requestID, errorMessage: nil), to: clientID)
        }
    }

    private func applyGeneralPatch(_ patch: SettingsGeneralPatch) async {
        if let enabled = patch.isEnabled, enabled != isEnabled {
            setEnabled(enabled)
        }
        if let language = patch.appLanguage {
            defaultsStore.appLanguage = language
            BobClipL10n.shared.setLanguage(language)
            statusItemController.refreshLocalizedTitles()
        }
        if let showMenuBarIcon = patch.showMenuBarIcon {
            defaultsStore.showMenuBarIcon = showMenuBarIcon
            statusItemController.setVisible(showMenuBarIcon)
        }
        if let launchAtLogin = patch.launchAtLogin {
            defaultsStore.launchAtLogin = launchAtLogin
            _ = loginItemController.sync(enabled: launchAtLogin)
        }
        if case .set(let shortcut) = patch.appearHotkey {
            HotkeyShortcut.save(shortcut, to: userDefaults, key: HotkeyShortcut.appearDefaultsKey)
            _ = hotKeyController.register(hotkey: shortcut, kind: .appear)
        }
        if case .set(let shortcut) = patch.popupAgainHotkey {
            HotkeyShortcut.save(shortcut, to: userDefaults, key: HotkeyShortcut.popupAgainDefaultsKey)
            _ = hotKeyController.register(hotkey: shortcut, kind: .popupAgain)
        }
        if let popupPosition = patch.popupPosition {
            defaultsStore.popupPosition = popupPosition
        }
        if let popupTheme = patch.popupTheme {
            defaultsStore.popupTheme = popupTheme
        }
        if let popupSize = patch.popupSize {
            defaultsStore.popupSize = popupSize
        }
        if let presentationMode = patch.presentationMode {
            defaultsStore.presentationMode = presentationMode
        }
        if let appRuleMode = patch.appRuleMode {
            defaultsStore.appRuleMode = appRuleMode
        }
        if let automaticallyInstallUpdates = patch.automaticallyInstallUpdates {
            defaultsStore.automaticallyInstallUpdates = automaticallyInstallUpdates
        }
        if let checkForUpdatesAutomatically = patch.checkForUpdatesAutomatically {
            defaultsStore.checkForUpdatesAutomatically = checkForUpdatesAutomatically
            if startUpdateChecksOnLaunch && isStarted {
                if checkForUpdatesAutomatically {
                    updateController.startAutomaticChecksIfNeeded()
                } else {
                    updateController.stopAutomaticChecks()
                }
            }
        }

        var triggersChanged = false
        if let drag = patch.dragTriggerEnabled {
            defaultsStore.dragTriggerEnabled = drag
            triggersChanged = true
        }
        if let dbl = patch.doubleClickTriggerEnabled {
            defaultsStore.doubleClickTriggerEnabled = dbl
            triggersChanged = true
        }
        if let shift = patch.shiftClickTriggerEnabled {
            defaultsStore.shiftClickTriggerEnabled = shift
            triggersChanged = true
        }
        if let hold = patch.holdTriggerEnabled {
            defaultsStore.holdTriggerEnabled = hold
            triggersChanged = true
        }
        if let addr = patch.addressBarTriggerEnabled {
            defaultsStore.addressBarTriggerEnabled = addr
            triggersChanged = true
        }
        if triggersChanged {
            await eventMonitor.applyDefaults(defaultsStore)
        }
    }

    private func startEventStreamLoop() {
        eventStreamTask?.cancel()
        let stream = eventMonitor.events
        eventStreamTask = Task { [weak self] in
            for await event in stream {
                if Task.isCancelled { break }
                guard let self else { break }
                // Cancel any slow/stale in-flight grab (e.g. pasteboard poll from an earlier click)
                // so a fresh Chrome double-click or drag selection is never queued behind it.
                self.activeGrabToken?.cancel()
                self.activeTriggerTask?.cancel()
                self.activeTriggerTask = Task { @MainActor [weak self] in
                    await self?.handleTriggerEvent(event)
                }
            }
        }
    }

    private func currentPolicyConfiguration() async -> PolicyConfiguration {
        let appRules = (try? await persistenceStore.loadAppRules()) ?? []
        let websiteRules = (try? await persistenceStore.loadWebsiteRules()) ?? []
        return PolicyConfiguration(defaults: defaultsStore, appRules: appRules, websiteRules: websiteRules)
    }

    private func startAccessibilityTrustMonitoring() {
        lastObservedSystemAccessibilityTrust = accessibilityTrustProvider()

        if let existing = accessibilityNotificationObserver {
            DistributedNotificationCenter.default().removeObserver(existing)
            accessibilityNotificationObserver = nil
        }
        accessibilityNotificationObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAccessibilitySystemNotification()
            }
        }

        if let existing = appDidBecomeActiveObserver {
            NotificationCenter.default.removeObserver(existing)
            appDidBecomeActiveObserver = nil
        }
        appDidBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileAccessibilityTrust()
            }
        }

        accessibilityTrustTask?.cancel()
        accessibilityTrustTask = nil
        ensureAccessibilityPollingLoopRunning()
    }

    /// Handles a system Accessibility change notification (`com.apple.accessibility.api`),
    /// reconciling immediately and scheduling short follow-up checks to absorb macOS `TCC.db` commit lag.
    public func handleAccessibilitySystemNotification() {
        reconcileAccessibilityTrust()

        accessibilityNotificationFollowUpTask?.cancel()
        let delays = accessibilityNotificationFollowUpDelaysNanoseconds
        guard !delays.isEmpty else { return }

        accessibilityNotificationFollowUpTask = Task { [weak self] in
            defer {
                if !Task.isCancelled, let self {
                    self.accessibilityNotificationFollowUpTask = nil
                }
            }
            for delay in delays {
                if delay > 0 {
                    try? await Task.sleep(nanoseconds: delay)
                }
                guard !Task.isCancelled, let self, self.isStarted else { return }
                self.reconcileAccessibilityTrust()
            }
        }
    }

    private func ensureAccessibilityPollingLoopRunning() {
        guard isStarted, startEventMonitorOnLaunch else { return }
        guard !accessibilityTrustProvider() || !eventMonitor.hasPrivilegedEventAccess else {
            return
        }
        if accessibilityTrustTask != nil {
            return
        }

        accessibilityTrustTask = Task { [weak self] in
            defer {
                if !Task.isCancelled, let self {
                    self.accessibilityTrustTask = nil
                }
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled, let self, self.isStarted else { break }
                self.reconcileAccessibilityTrust()
                if self.accessibilityTrustProvider() && self.eventMonitor.hasPrivilegedEventAccess {
                    break
                }
            }
        }
    }

    public enum LaunchAccessibilityAction: Sendable, Equatable {
        case alreadyTrusted
        case openedSystemSettings
    }

    /// Checks Accessibility trust at cold launch and opens System Settings → Privacy & Security →
    /// Accessibility directly when unauthorized, always skipping the intermediate macOS alert dialog.
    @discardableResult
    public func handleLaunchAccessibilityPermissionCheck() -> LaunchAccessibilityAction {
        let isTrusted = accessibilityTrustProvider()
        lastObservedSystemAccessibilityTrust = isTrusted
        if isAccessibilityTrusted != isTrusted {
            isAccessibilityTrusted = isTrusted
        }
        settingsPresenter.notifyAccessibilityChanged(isTrusted: isTrusted, isAdHocSigned: isAdHocSigned)

        if isTrusted {
            return .alreadyTrusted
        }

        logger.log(
            level: .warning,
            category: "Permissions",
            message: "Accessibility permission not granted at launch; opening System Settings directly."
        )
        accessibilitySettingsOpener()
        return .openedSystemSettings
    }

    /// Synchronizes live Accessibility trust state bidirectionally (handling `true -> false -> true`
    /// TCC re-toggles as well as upgrading from degraded capture and downgrading immediately upon revocation).
    public func reconcileAccessibilityTrust() {
        let nowTrusted = accessibilityTrustProvider()
        let transitionedToTrusted = !lastObservedSystemAccessibilityTrust && nowTrusted
        let transitionedToUntrusted = lastObservedSystemAccessibilityTrust && !nowTrusted
        lastObservedSystemAccessibilityTrust = nowTrusted

        let wasTrusted = isAccessibilityTrusted
        if wasTrusted != nowTrusted {
            isAccessibilityTrusted = nowTrusted
            settingsPresenter.notifyAccessibilityChanged(isTrusted: nowTrusted, isAdHocSigned: isAdHocSigned)
        }

        if nowTrusted && isStarted && startEventMonitorOnLaunch
            && (transitionedToTrusted || !eventMonitor.hasPrivilegedEventAccess) {
            scheduleEventMonitorAccessibilityUpgrade(reason: "Accessibility capture upgrade")
        } else if !nowTrusted {
            let needsDowngrade = transitionedToUntrusted || wasTrusted || eventMonitor.hasPrivilegedEventAccess
            handleAccessibilityRevoked(
                reason: "Accessibility capture downgrade",
                shouldRestartMonitor: needsDowngrade
            )
        }

        ensureAccessibilityPollingLoopRunning()
    }

    private func handleAccessibilityRevoked(reason: String, shouldRestartMonitor: Bool) {
        if accessibilityTransitionKind == .upgrade {
            accessibilityTransitionTask?.cancel()
        }
        activeGrabToken?.cancel()
        activeTriggerTask?.cancel()
        popupController.removePrivilegedGlobalMonitors()
        if popupController.isVisible {
            popupController.dismiss()
        }
        if shouldRestartMonitor && isStarted && startEventMonitorOnLaunch {
            scheduleEventMonitorAccessibilityDowngrade(reason: reason)
        }
    }

    private func scheduleEventMonitorAccessibilityUpgrade(reason: String) {
        guard isStarted, startEventMonitorOnLaunch else { return }
        if accessibilityTransitionKind == .upgrade && accessibilityTransitionTask != nil {
            return
        }
        let previousTask = accessibilityTransitionTask
        previousTask?.cancel()
        accessibilityTransitionKind = .upgrade
        var createdTask: Task<Void, Never>?
        let task = Task { @MainActor [weak self] in
            if let previousTask {
                _ = await previousTask.result
            }
            guard !Task.isCancelled, let self else { return }
            defer {
                if let current = self.accessibilityTransitionTask, current == createdTask {
                    self.accessibilityTransitionTask = nil
                    self.accessibilityTransitionKind = nil
                }
            }
            await self.restartEventMonitorForAccessibilityUpgrade(reason: reason)
        }
        createdTask = task
        accessibilityTransitionTask = task
    }

    private func scheduleEventMonitorAccessibilityDowngrade(reason: String) {
        guard isStarted, startEventMonitorOnLaunch else { return }
        if accessibilityTransitionKind == .downgrade && accessibilityTransitionTask != nil {
            return
        }
        let previousTask = accessibilityTransitionTask
        previousTask?.cancel()
        accessibilityTransitionKind = .downgrade
        var createdTask: Task<Void, Never>?
        let task = Task { @MainActor [weak self] in
            if let previousTask {
                _ = await previousTask.result
            }
            guard !Task.isCancelled, let self, self.isStarted, self.startEventMonitorOnLaunch else { return }
            defer {
                if let current = self.accessibilityTransitionTask, current == createdTask {
                    self.accessibilityTransitionTask = nil
                    self.accessibilityTransitionKind = nil
                }
            }
            guard !self.accessibilityTrustProvider() else { return }
            await self.eventMonitor.stop()
            guard !Task.isCancelled, self.isStarted, self.startEventMonitorOnLaunch, !self.accessibilityTrustProvider() else {
                return
            }
            do {
                try await self.eventMonitor.start()
                self.logger.log(
                    level: .info,
                    category: "EventMonitor",
                    message: "Event monitor downgraded after \(reason) (backend=\(self.eventMonitor.activeBackendKind.rawValue), capture=\(self.eventMonitor.activeCaptureMode.rawValue))"
                )
            } catch {
                self.logger.log(
                    level: .warning,
                    category: "EventMonitor",
                    message: "Failed to restart event monitor after \(reason): \(error.localizedDescription)"
                )
            }
        }
        createdTask = task
        accessibilityTransitionTask = task
    }

    private func restartEventMonitorForAccessibilityUpgrade(reason: String) async {
        guard isStarted, startEventMonitorOnLaunch, !isRestartingEventMonitor else { return }
        isRestartingEventMonitor = true
        defer { isRestartingEventMonitor = false }

        let retrySchedule: [UInt64] = [0] + accessibilityUpgradeRetryDelaysNanoseconds
        for (index, delay) in retrySchedule.enumerated() {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled, isStarted, startEventMonitorOnLaunch,
                  (accessibilityTrustProvider() || isAccessibilityTrusted) else {
                return
            }

            await eventMonitor.stop()
            do {
                try await eventMonitor.start()
                let attempt = index + 1
                if eventMonitor.hasPrivilegedEventAccess {
                    logger.log(
                        level: .info,
                        category: "EventMonitor",
                        message: "Event monitor upgraded after \(reason) (backend=\(eventMonitor.activeBackendKind.rawValue), capture=\(eventMonitor.activeCaptureMode.rawValue), attempt=\(attempt))"
                    )
                    return
                }
                logger.log(
                    level: .warning,
                    category: "EventMonitor",
                    message: "Event monitor still unprivileged (\(eventMonitor.activeCaptureMode.rawValue)) after \(reason) (attempt=\(attempt))"
                )
            } catch {
                logger.log(
                    level: .warning,
                    category: "EventMonitor",
                    message: "Failed to restart event monitor after \(reason): \(error.localizedDescription)"
                )
            }
        }
    }

    private static func awaitWithTimeout<T: Sendable>(
        _ task: Task<T?, Never>,
        timeoutSeconds: TimeInterval
    ) async -> T? {
        let nanos = UInt64(max(0.01, timeoutSeconds) * 1_000_000_000)
        return await withTaskGroup(of: T?.self) { group in
            group.addTask {
                await task.value
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: nanos)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            if first == nil {
                task.cancel()
            }
            return first
        }
    }

    private func captureSynchronousEnvironmentContext(
        location: ScreenPoint?,
        mouseDownLocation: ScreenPoint? = nil,
        initialCursorCategory: CursorCategory? = nil,
        clickCount: Int? = nil,
        bundleIdentifierOverride: String? = nil,
        modifiersOverride: ModifierFlags? = nil,
        isAddressBarTrigger: Bool = false
    ) -> EnvironmentContext {
        let cursor = cursorDetector.currentCursorCategory()
        let modifiers = modifiersOverride ?? currentModifierFlags()
        let frontApp = NSWorkspace.shared.frontmostApplication
        let frontBundle = frontApp?.bundleIdentifier

        // If the event's override captured BobClip's own bundle ID right as the user clicked out
        // of BobClip Settings/Debug Console into Chrome, prefer the live frontmost application.
        let effectiveOverride: String?
        if let override = bundleIdentifierOverride,
           override.caseInsensitiveCompare(AppInfo.bundleIdentifier) == .orderedSame,
           let frontBundle,
           frontBundle.caseInsensitiveCompare(AppInfo.bundleIdentifier) != .orderedSame {
            effectiveOverride = nil
        } else {
            effectiveOverride = bundleIdentifierOverride
        }

        let bundleId = effectiveOverride ?? frontBundle
        let matchesFrontApp = (effectiveOverride == nil)
            || (frontBundle?.caseInsensitiveCompare(effectiveOverride ?? "") == .orderedSame)
        let pid = matchesFrontApp ? frontApp?.processIdentifier : nil
        let appName = matchesFrontApp ? frontApp?.localizedName : nil

        return EnvironmentContext(
            bundleIdentifier: bundleId,
            appName: appName,
            processIdentifier: pid,
            windowTitle: nil,
            browserURL: nil,
            browserPageTitle: nil,
            isAddressBarFocused: isAddressBarTrigger,
            isEditableField: false,
            isSecureField: false,
            isFullscreen: false,
            cursorCategory: cursor,
            modifiers: modifiers,
            mouseLocation: location ?? ScreenPoint(NSEvent.mouseLocation),
            mouseDownLocation: mouseDownLocation,
            initialCursorCategory: initialCursorCategory,
            clickCount: clickCount
        )
    }

    private func captureEnvironmentContext(
        location: ScreenPoint?,
        bundleIdentifierOverride: String? = nil,
        modifiersOverride: ModifierFlags? = nil,
        isAddressBarTrigger: Bool = false
    ) async -> EnvironmentContext {
        // Capture cursor and modifiers synchronously BEFORE any async AppleScript browser query,
        // so mouse movement or slow/blocked Automation cannot corrupt cursor classification.
        var env = captureSynchronousEnvironmentContext(
            location: location,
            bundleIdentifierOverride: bundleIdentifierOverride,
            modifiersOverride: modifiersOverride,
            isAddressBarTrigger: isAddressBarTrigger
        )

        if defaultsStore.enableBrowserURLDetection,
           let bundleId = env.bundleIdentifier,
           browserIntegration.supportsBundleIdentifier(bundleId),
           let tabInfo = try? await browserIntegration.queryActiveTab(bundleIdentifier: bundleId, processIdentifier: env.processIdentifier) {
            env.browserURL = tabInfo.url
            env.browserPageTitle = tabInfo.title
            env.isAddressBarFocused = env.isAddressBarFocused || tabInfo.isAddressBarFocused
        }

        return env
    }

    private func presentInlineEditor(for descriptor: PopupBarItemDescriptor) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let items = (try? await self.persistenceStore.loadLayoutItems()) ?? []
            guard let item = LayoutTreeMutator.findItem(id: descriptor.layoutItemId, in: items) else {
                return
            }

            let callbacks = LayoutItemEditorPopover.Callbacks(
                onUpdate: { [weak self] title, presentation, colorHex, kind in
                    guard let self else { return }
                    Task { @MainActor in
                        var current = (try? await self.persistenceStore.loadLayoutItems()) ?? []
                        LayoutTreeMutator.updateItem(
                            id: item.id,
                            title: title,
                            presentation: presentation,
                            normalizedColorHex: colorHex,
                            updateColorHex: colorHex != nil,
                            kind: kind,
                            in: &current
                        )
                        try? await self.persistenceStore.saveLayoutItems(current)
                        await self.notifySettingsPersistenceUpdated()
                    }
                },
                onDuplicate: { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        var current = (try? await self.persistenceStore.loadLayoutItems()) ?? []
                        _ = LayoutTreeMutator.duplicateItem(id: item.id, in: &current)
                        try? await self.persistenceStore.saveLayoutItems(current)
                        await self.notifySettingsPersistenceUpdated()
                    }
                },
                onRemove: { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        var current = (try? await self.persistenceStore.loadLayoutItems()) ?? []
                        LayoutTreeMutator.deleteItem(id: item.id, from: &current)
                        try? await self.persistenceStore.saveLayoutItems(current)
                        await self.notifySettingsPersistenceUpdated()
                    }
                }
            )

            if self.popupController.showInlineEditor(
                self.layoutItemEditorPopover,
                for: item,
                defaultTitle: descriptor.title,
                callbacks: callbacks
            ) {
                return
            }

            guard let anchorView = NSApp.keyWindow?.contentView else {
                return
            }
            let rect = NSRect(x: anchorView.bounds.midX - 10, y: anchorView.bounds.midY - 10, width: 20, height: 20)
            self.layoutItemEditorPopover.show(
                for: item,
                defaultTitle: descriptor.title,
                relativeTo: rect,
                of: anchorView,
                callbacks: callbacks
            )
        }
    }

    private func handleLargeTextOverlayAction(_ action: OverlayAction) {
        switch action {
        case .copyToPasteboard(let text):
            Task { try? await copyText(text) }
        case .pasteText(let text):
            Task { try? await pasteText(text, plainTextOnly: true) }
        case .openURL(let url):
            Task { try? await openURL(url, bundleIdentifier: nil, inBackground: false) }
        case .dismiss:
            break
        }
    }

    private func persistInstalledPackage(
        _ parsed: ParsedExtensionPackage,
        installMethod: PackageInstallMethod
    ) async throws {
        let storedFiles = parsed.files.map { file in
            StoredPackageFile(path: file.relativePath, executable: false, data: file.data)
        }
        let stored = StoredPackage(
            identifier: parsed.summary.id,
            recordIdentifier: parsed.summary.id,
            packageName: parsed.summary.name,
            fileName: parsed.summary.packageURL.lastPathComponent,
            installMethod: installMethod,
            files: storedFiles
        )
        try await persistenceStore.savePackage(stored)
        let materialized = materializePackageDirectory(for: stored)
        let registeredPackage = materialized.flatMap { parseStoredPackage(stored, materializedURL: $0) } ?? parsed
        actionExecutor.registerPackage(registeredPackage)

        var layoutItems = try await persistenceStore.loadLayoutItems()
        if let idx = layoutItems.firstIndex(where: { $0.canonical == registeredPackage.summary.id }) {
            layoutItems[idx].trashedAt = nil
            layoutItems[idx].enabled = true
        } else {
            let nextSort = (layoutItems.map(\.sortKey).max() ?? 0) + 1
            let newItem = LayoutItemModel(
                kind: .action,
                canonical: registeredPackage.summary.id,
                sortKey: nextSort,
                enabled: true,
                presentation: .automatic,
                customTitle: nil,
                customIcon: nil
            )
            layoutItems.append(newItem)
        }
        try await persistenceStore.saveLayoutItems(layoutItems)
    }

    private func parseStoredPackage(_ stored: StoredPackage, materializedURL: URL? = nil) -> ParsedExtensionPackage? {
        let baseURL = materializedURL
            ?? materializePackageDirectory(for: stored)
            ?? packageDirectoryURL(forIdentifier: stored.identifier)
        let loadedFiles = stored.files.map { file in
            LoadedPackageFile(
                relativePath: file.path,
                absoluteURL: baseURL.appendingPathComponent(file.path),
                data: file.data,
                isDirectory: false
            )
        }
        if let parsed = try? ExtensionParser.parseBundle(files: loadedFiles, packageURL: baseURL) {
            return parsed
        }
        if let snippetFile = loadedFiles.first(where: { $0.relativePath == "Snippet.txt" }),
           let text = snippetFile.textContent,
           let parsed = try? ExtensionParser.parseSnippet(text, sourceURL: baseURL) {
            return parsed
        }
        return nil
    }

    private func packageDirectoryURL(forIdentifier identifier: String) -> URL {
        let safeFolderName = identifier
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
        return extensionsDirectory.appendingPathComponent("\(safeFolderName).bobclipext", isDirectory: true)
    }

    @discardableResult
    private func materializePackageDirectory(for stored: StoredPackage) -> URL? {
        let targetDir = packageDirectoryURL(forIdentifier: stored.identifier).standardizedFileURL
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            let rootPrefix = targetDir.path.hasSuffix("/") ? targetDir.path : targetDir.path + "/"
            for file in stored.files where !file.path.isEmpty {
                let cleanRelative = file.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                guard !cleanRelative.isEmpty else { continue }
                let destURL = targetDir.appendingPathComponent(cleanRelative, isDirectory: false).standardizedFileURL
                guard destURL.path.hasPrefix(rootPrefix) else { continue }
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.data.write(to: destURL, options: .atomic)
            }
            return targetDir
        } catch {
            logger.log(
                level: .warning,
                category: "Extensions",
                message: "Could not materialize package files for \(stored.identifier): \(error.localizedDescription)"
            )
            return nil
        }
    }

    private func installMethod(for format: ExtensionInstallFormat) -> PackageInstallMethod {
        switch format {
        case .snippet, .textConfig: return .snippet
        case .zipArchive: return .zipArchive
        case .directory, .plistConfig: return .folder
        }
    }

    private func resolvePackage(forCanonical canonical: String) -> ExtensionPackageSummary? {
        if let builtIn = BuiltInExtensionsCatalog.package(forIdentifier: canonical) {
            return builtIn
        }
        return installedPackagesByID[canonical]?.summary
    }

    private func resolvedOptions(
        for item: LayoutItemModel,
        package: ExtensionPackageSummary,
        cache: inout [String: [String: OptionValueModel]]
    ) async -> [String: OptionValueModel] {
        var resolved: [String: OptionValueModel] = [:]
        for def in package.options {
            if let defVal = def.defaultValue {
                resolved[def.id] = defVal
            }
        }
        let persisted: [String: OptionValueModel]
        if let cached = cache[package.id] {
            persisted = cached
        } else {
            persisted = (try? await persistenceStore.loadOptionValues(extensionIdentifier: package.id)) ?? [:]
            cache[package.id] = persisted
        }
        for (k, v) in persisted {
            resolved[k] = v
        }
        for (k, v) in item.options {
            resolved[k] = v
        }
        return resolved
    }

    private func normalizeSeparators(_ items: [PopupBarItemDescriptor]) -> [PopupBarItemDescriptor] {
        var result: [PopupBarItemDescriptor] = []
        for item in items {
            let isDivider = item.kind == .separator || item.kind == .sectionBreak || item.kind == .pageBreak
            if isDivider {
                if result.isEmpty { continue }
                let prev = result[result.count - 1].kind
                if prev == .separator || prev == .sectionBreak || prev == .pageBreak {
                    continue
                }
            }
            result.append(item)
        }
        while let last = result.last,
              last.kind == .separator || last.kind == .sectionBreak || last.kind == .pageBreak {
            result.removeLast()
        }
        return result
    }

    private func currentModifierFlags() -> ModifierFlags {
        var flags: ModifierFlags = []
        let nsFlags = NSEvent.modifierFlags
        if nsFlags.contains(.shift) { flags.insert(.shift) }
        if nsFlags.contains(.control) { flags.insert(.control) }
        if nsFlags.contains(.option) { flags.insert(.option) }
        if nsFlags.contains(.command) { flags.insert(.command) }
        return flags
    }

    // MARK: - Code Signature & TCC Helpers

    private nonisolated static let cachedCurrentProcessIsAdHocSigned: Bool = computeCurrentProcessIsAdHocSigned()

    public nonisolated static func currentProcessIsAdHocSigned() -> Bool {
        cachedCurrentProcessIsAdHocSigned
    }

    private nonisolated static func computeCurrentProcessIsAdHocSigned() -> Bool {
        var selfCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &selfCode) == errSecSuccess, let selfCode else {
            return false
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else {
            return false
        }
        var infoCF: CFDictionary?
        let status = SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &infoCF
        )
        guard status == errSecSuccess,
              let info = infoCF as? [String: Any],
              let flagsRaw = info[kSecCodeInfoFlags as String] as? UInt32 else {
            return false
        }
        return SecCodeSignatureFlags(rawValue: flagsRaw).contains(.adhoc)
    }

    private nonisolated static func defaultResetAccessibilityPermission(bundleIdentifier: String) async -> Bool {
        await runProcessWithTimeout(
            executablePath: "/usr/bin/tccutil",
            arguments: ["reset", "Accessibility", bundleIdentifier],
            timeoutSeconds: 5.0
        )
    }

    private nonisolated static func runProcessWithTimeout(
        executablePath: String,
        arguments: [String],
        timeoutSeconds: TimeInterval = 5.0
    ) async -> Bool {
        final class ProcessCompletionState: @unchecked Sendable {
            private let lock = NSLock()
            private var finished = false
            private var timeoutTask: Task<Void, Never>?
            private var stderrBytes = Data()
            private let maxStderrBytes = 4096

            func setTimeoutTask(_ task: Task<Void, Never>) {
                let alreadyFinished: Bool = lock.withLock {
                    if finished { return true }
                    timeoutTask = task
                    return false
                }
                if alreadyFinished {
                    task.cancel()
                }
            }

            func appendStderr(_ data: Data) {
                guard !data.isEmpty else { return }
                lock.withLock {
                    guard stderrBytes.count < maxStderrBytes else { return }
                    let remaining = maxStderrBytes - stderrBytes.count
                    stderrBytes.append(data.prefix(remaining))
                }
            }

            func finishIfNeeded() -> (didClaim: Bool, stderrText: String) {
                let (claimed, text, taskToCancel): (Bool, String, Task<Void, Never>?) = lock.withLock {
                    guard !finished else { return (false, "", nil) }
                    finished = true
                    let task = timeoutTask
                    timeoutTask = nil
                    let text = String(data: stderrBytes, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return (true, text, task)
                }
                taskToCancel?.cancel()
                return (claimed, text)
            }
        }

        let boundedTimeout = max(0.05, timeoutSeconds)
        let timeoutNanoseconds = UInt64(boundedTimeout * 1_000_000_000)
        return await withCheckedContinuation { continuation in
            let state = ProcessCompletionState()
            let process = Process()
            let stderrPipe = Pipe()
            let stderrHandle = stderrPipe.fileHandleForReading

            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = stderrPipe

            stderrHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    state.appendStderr(chunk)
                }
            }

            process.terminationHandler = { proc in
                stderrHandle.readabilityHandler = nil
                let trailing = (try? stderrHandle.readToEnd()) ?? Data()
                state.appendStderr(trailing)
                try? stderrHandle.close()

                let outcome = state.finishIfNeeded()
                guard outcome.didClaim else { return }

                let succeeded = proc.terminationReason == .exit && proc.terminationStatus == 0
                if !succeeded {
                    let detail = outcome.stderrText.isEmpty ? "" : " (\(outcome.stderrText))"
                    DebugConsoleLogger.shared.log(
                        level: .warning,
                        category: "Permissions",
                        message: "Process \(executablePath) failed with status \(proc.terminationStatus)\(detail)"
                    )
                }
                continuation.resume(returning: succeeded)
            }

            do {
                try process.run()
                try? stderrPipe.fileHandleForWriting.close()
                let timer = Task.detached(priority: .utility) {
                    try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                    guard !Task.isCancelled else { return }
                    let outcome = state.finishIfNeeded()
                    guard outcome.didClaim else { return }
                    stderrHandle.readabilityHandler = nil
                    try? stderrHandle.close()
                    if process.isRunning {
                        process.terminate()
                    }
                    DebugConsoleLogger.shared.log(
                        level: .warning,
                        category: "Permissions",
                        message: "Process \(executablePath) timed out after \(String(format: "%.2f", boundedTimeout))s"
                    )
                    continuation.resume(returning: false)
                }
                state.setTimeoutTask(timer)
            } catch {
                stderrHandle.readabilityHandler = nil
                try? stderrHandle.close()
                let outcome = state.finishIfNeeded()
                if outcome.didClaim {
                    DebugConsoleLogger.shared.log(
                        level: .warning,
                        category: "Permissions",
                        message: "Failed to launch \(executablePath): \(error.localizedDescription)"
                    )
                    continuation.resume(returning: false)
                }
            }
        }
    }

    // MARK: - Default System Transports

    private nonisolated static func encodeParsedConfigResponse(from rawInput: String) throws -> Data {
        let syntheticURL = URL(fileURLWithPath: "/parse_config/Config.bobcliptxt")
        let parsed: ParsedExtensionPackage
        if let snippet = try? ExtensionParser.parseSnippet(rawInput, sourceURL: syntheticURL) {
            parsed = snippet
        } else {
            parsed = try ExtensionParser.parsePropertyListConfig(
                data: Data(rawInput.utf8),
                sourceURL: URL(fileURLWithPath: "/parse_config/Config.yaml")
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(parsed.summary)
    }

    private static let defaultHTTPTransport: HTTPTransport = { spec in
        var request = URLRequest(url: spec.url, timeoutInterval: spec.timeout)
        request.httpMethod = spec.method.rawValue
        request.httpBody = spec.body
        for (header, value) in spec.headers {
            request.setValue(value, forHTTPHeaderField: header)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            return HTTPResponseSpec(statusCode: 0, headers: [:], body: data)
        }
        var headers: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            headers[String(describing: k)] = String(describing: v)
        }
        return HTTPResponseSpec(statusCode: http.statusCode, headers: headers, body: data)
    }

    private static func defaultOpenURL(
        _ url: URL,
        bundleIdentifier: String?,
        inBackground: Bool,
        browserIntegration: any BrowserQuerying
    ) async throws {
        if let bundleIdentifier,
           let browser = browserIntegration as? BrowserIntegration,
           browser.supportsBundleIdentifier(bundleIdentifier) {
            let opened = try await browser.openTab(
                url: url,
                bundleIdentifier: bundleIdentifier,
                inBackground: inBackground
            )
            if opened { return }
        }

        if let bundleIdentifier,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = !inBackground
            try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config)
            return
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = !inBackground
        try await NSWorkspace.shared.open(url, configuration: config)
    }

    private static let defaultPostKeyCombo: KeyComboPoster = { combo in
        guard AXIsProcessTrusted() else { return }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let virtualKey: CGKeyCode = combo.keyCode
            ?? keyCodeForString(combo.key)
            ?? 8

        guard let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) else {
            return
        }

        var flags: CGEventFlags = []
        if combo.modifiers.contains(.command) { flags.insert(.maskCommand) }
        if combo.modifiers.contains(.shift) { flags.insert(.maskShift) }
        if combo.modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if combo.modifiers.contains(.control) { flags.insert(.maskControl) }
        down.flags = flags
        up.flags = flags

        switch combo.target {
        case .hid:
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        case .session:
            down.post(tap: .cgSessionEventTap)
            up.post(tap: .cgSessionEventTap)
        case .app:
            if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
                down.postToPid(pid)
                up.postToPid(pid)
            } else {
                down.post(tap: .cgSessionEventTap)
                up.post(tap: .cgSessionEventTap)
            }
        }
    }

    private static func keyCodeForString(_ key: String?) -> CGKeyCode? {
        guard let key = key?.lowercased() else { return nil }
        switch key {
        case "a": return 0
        case "s": return 1
        case "d": return 2
        case "f": return 3
        case "c": return 8
        case "v": return 9
        case "x": return 7
        case "z": return 6
        case "return", "enter": return 36
        case "tab": return 48
        case "space": return 49
        case "escape", "esc": return 53
        default: return nil
        }
    }
}

private final class UncheckedBox<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
}
