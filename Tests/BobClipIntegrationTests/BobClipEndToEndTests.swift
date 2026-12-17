import AppKit
import ApplicationServices
import XCTest
@testable import AppShell
import BobClipCore
import ExtensionsRuntime
import Foundation
import PlatformServices
@testable import SelectionEngine
@testable import UISystem

@MainActor
final class BobClipEndToEndTests: XCTestCase {
    func testMultiLanguageSwitchingUpdatesBuiltInPopupDescriptors() async throws {
        let suite = "com.bobclip.integration.l10n.\(UUID().uuidString)"
        let (coordinator, pasteboardBackend, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            appLanguage: .english
        )
        defer {
            userDefaults.removePersistentDomain(forName: suite)
            BobClipL10n.shared.setLanguage(.system)
        }

        await pasteboardBackend.simulateCopy(text: "clipboard-seed")
        await coordinator.start()

        let sampleText = "https://example.com hello"
        let analysis = ContentIntelligence.analyze(text: sampleText)
        let context = SelectionContext(
            text: sampleText,
            trigger: .manual,
            grabStrategy: .accessibility,
            extracted: analysis.extracted,
            stats: analysis.stats,
            canCopy: true,
            canCut: true,
            canPaste: true
        )

        func titles(for language: AppLanguage) async -> Set<String> {
            coordinator.setAppLanguage(language)
            XCTAssertEqual(BobClipL10n.shared.currentLanguage, language)
            let descriptors = await coordinator.buildPopupDescriptors(for: context)
            return Set(descriptors.map(\.title))
        }

        let enTitles = await titles(for: .english)
        XCTAssertTrue(enTitles.isSuperset(of: ["Copy", "Cut", "Paste", "Open Link", "Search"]))

        let esTitles = await titles(for: .spanish)
        XCTAssertTrue(esTitles.isSuperset(of: ["Copiar", "Cortar", "Pegar", "Abrir enlace", "Buscar"]))

        let zhHansTitles = await titles(for: .simplifiedChinese)
        XCTAssertTrue(zhHansTitles.isSuperset(of: ["拷贝", "剪切", "粘贴", "打开链接", "搜索"]))

        let zhHKTitles = await titles(for: .traditionalChineseHK)
        XCTAssertTrue(zhHKTitles.isSuperset(of: ["拷貝", "剪下", "貼上", "開啟連結", "搜尋"]))

        let rootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let plistURL = rootURL.appendingPathComponent("Resources/Info.plist")
        let plistData = try Data(contentsOf: plistURL)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        let localizations = try XCTUnwrap(plist["CFBundleLocalizations"] as? [String])
        XCTAssertEqual(Set(localizations), Set(["en", "es", "zh-Hans", "zh-Hant", "zh-HK"]))

        let statusController = StatusItemController()
        statusController.refreshLocalizedTitles()
        let settingsVM = SettingsViewModel(defaultsStore: coordinator.defaultsStore, userDefaults: userDefaults)
        let settingsController = SettingsWindowController(viewModel: settingsVM)
        XCTAssertEqual(settingsController.window?.title, BobClipL10n.shared.string("settings.window.title"))

        await coordinator.stop()
    }

    private func makeIsolatedCoordinator(
        suiteName: String = "com.bobclip.integration.\(UUID().uuidString)",
        startHTTPServer: Bool = false,
        scriptRunner: (any ScriptRunning)? = nil,
        browserIntegration: (any BrowserQuerying)? = nil,
        cursorDetector: (any CursorDetecting)? = nil,
        selectionGrabber: (any SelectionGrabbing)? = nil,
        pasteboardBackend: InMemoryPasteboardBackend? = nil,
        persistenceStore: CoreDataPersistenceStore? = nil,
        settingsPresenter: (any SettingsUIPresenting)? = nil,
        updateController: UpdateController? = nil,
        actionExecutor: ActionExecutor? = nil,
        bundledExtensionsDirectory: URL? = nil,
        recordedURLs: LockList<URL>? = nil,
        recordedCombos: LockList<KeyComboSpec>? = nil,
        appLanguage: AppLanguage = .english,
        accessibilityTrustProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        checkAccessibilityOnLaunch: Bool = false,
        startUpdateChecksOnLaunch: Bool = false,
        accessibilitySettingsOpener: (@MainActor @Sendable () -> Void)? = nil
    ) throws -> (
        coordinator: AppCoordinator,
        pasteboardBackend: InMemoryPasteboardBackend,
        keychainStore: InMemoryKeychainStore,
        userDefaults: UserDefaults
    ) {
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.appLanguage = appLanguage
        BobClipL10n.shared.setLanguage(appLanguage)
        let persistence: CoreDataPersistenceStore
        if let persistenceStore {
            persistence = persistenceStore
        } else {
            let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
            persistence = CoreDataPersistenceStore(stack: stack)
        }
        let keychainStore = InMemoryKeychainStore()
        let keychainService = ExtensionKeychainService(store: keychainStore)
        let resolvedPasteboardBackend = pasteboardBackend ?? InMemoryPasteboardBackend()
        let pasteboard = PasteboardController(backend: resolvedPasteboardBackend)

        let urlBox = recordedURLs ?? LockList<URL>()
        let comboBox = recordedCombos ?? LockList<KeyComboSpec>()
        let tempExtDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BobClipIntegrationExts-\(UUID().uuidString)", isDirectory: true)

        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: keychainService,
            scriptRunner: scriptRunner,
            browserIntegration: browserIntegration,
            pasteboard: pasteboard,
            cursorDetector: cursorDetector ?? CursorDetector(),
            selectionGrabber: selectionGrabber,
            actionExecutor: actionExecutor,
            iconRenderer: IconRenderer(userDefaults: userDefaults, allowHttpIcons: false),
            statusHUDController: StatusHUDController(),
            settingsPresenter: settingsPresenter ?? RecordingSettingsPresenter(),
            updateController: updateController,
            extensionsDirectory: tempExtDir,
            bundledExtensionsDirectory: bundledExtensionsDirectory,
            urlOpener: { url, _, _ in
                urlBox.append(url)
            },
            keyComboPoster: { combo in
                comboBox.append(combo)
            },
            accessibilityTrustProvider: accessibilityTrustProvider,
            startLocalHTTPServerOnLaunch: startHTTPServer,
            startEventMonitorOnLaunch: false,
            checkAccessibilityOnLaunch: checkAccessibilityOnLaunch,
            startUpdateChecksOnLaunch: startUpdateChecksOnLaunch,
            accessibilitySettingsOpener: accessibilitySettingsOpener
        )
        return (coordinator, resolvedPasteboardBackend, keychainStore, userDefaults)
    }

    func testHeadlessSmokeAndStartupSeeding() async throws {
        XCTAssertEqual(AppShellBootstrap.runHeadlessSmokeTest(), 0)

        let suite = "com.bobclip.integration.seed.\(UUID().uuidString)"
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(suiteName: suite)
        defer {
            userDefaults.removePersistentDomain(forName: suite)
        }

        await coordinator.start()
        defer {
            Task { await coordinator.stop() }
        }

        let items = try await coordinator.persistenceStore.loadLayoutItems()
        XCTAssertEqual(items.count, 8)
        let snapshot = await coordinator.buildPersistenceSnapshot()
        XCTAssertEqual(snapshot.layoutItems.count, 8)
        XCTAssertGreaterThanOrEqual(snapshot.packages.count, 8)
    }

    func testInceptionSnippetDetectionInstallPersistenceAndJSExecution() async throws {
        let suite = "com.bobclip.integration.inception.\(UUID().uuidString)"
        let (coordinator, pasteboardBackend, _, userDefaults) = try makeIsolatedCoordinator(suiteName: suite)
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()

        let snippet = """
        // #popclip
        // name: ShoutCase
        // after: copy-result
        return popclip.input.text.toUpperCase();
        """

        let analysis = ContentIntelligence.analyze(text: snippet)
        let selectionForSnippet = SelectionContext(
            text: snippet,
            trigger: .manual,
            grabStrategy: .accessibility,
            extracted: analysis.extracted,
            stats: analysis.stats,
            canCopy: true
        )

        let descriptors = await coordinator.buildPopupDescriptors(for: selectionForSnippet)
        let installDescriptor = try XCTUnwrap(
            descriptors.first { $0.title == "Install ShoutCase" }
        )

        // Execute inline Inception install action
        let installResult = try await coordinator.executeDescriptor(
            id: installDescriptor.id,
            context: selectionForSnippet
        )
        XCTAssertEqual(installResult?.succeeded, true)

        let storedPackages = try await coordinator.persistenceStore.loadAllPackages()
        XCTAssertEqual(storedPackages.count, 1)
        let installedID = try XCTUnwrap(storedPackages.first?.identifier)

        // Now select normal text and verify ShoutCase appears and executes via JSRuntimeEngine
        let plainText = "hello bobclip"
        let plainSelection = SelectionContext(
            text: plainText,
            trigger: .drag,
            grabStrategy: .accessibility,
            stats: ContentIntelligence.stats(for: plainText),
            canCopy: true
        )

        let plainDescriptors = await coordinator.buildPopupDescriptors(for: plainSelection)
        let shoutDescriptor = try XCTUnwrap(
            plainDescriptors.first { $0.title == "ShoutCase" }
        )

        let execResult = try await coordinator.executeDescriptor(
            id: shoutDescriptor.id,
            context: plainSelection
        )
        XCTAssertEqual(execResult?.succeeded, true)
        XCTAssertEqual(execResult?.outputText, "HELLO BOBCLIP")

        // after: copy-result writes result to pasteboard
        let copied = await coordinator.pasteboard.readText()
        XCTAssertEqual(copied, "HELLO BOBCLIP")
        _ = installedID
        _ = pasteboardBackend

        await coordinator.stop()
    }

    func testPolicyFilteringBuiltInsAndPopupLayoutPlan() async throws {
        let suite = "com.bobclip.integration.policy.\(UUID().uuidString)"
        let recordedURLs = LockList<URL>()
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            recordedURLs: recordedURLs
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()

        // Exclude Safari + blocked website rule
        try await coordinator.persistenceStore.saveAppRules([
            AppRule(bundleIdentifier: "com.apple.Safari", mode: .exclude, isEnabled: true)
        ])
        try await coordinator.persistenceStore.saveWebsiteRules([
            WebsiteRule(pattern: "*.blocked.example", mode: .exclude, isEnabled: true)
        ])

        let blockedDecision = await coordinator.policyPipeline.shouldTrigger(
            trigger: .drag,
            environment: EnvironmentContext(
                bundleIdentifier: "com.apple.Safari",
                cursorCategory: .iBeam
            )
        )
        XCTAssertFalse(blockedDecision.allowed)

        let blockedWebDecision = await coordinator.policyPipeline.shouldTrigger(
            trigger: .drag,
            environment: EnvironmentContext(
                bundleIdentifier: "com.apple.TextEdit",
                browserURL: URL(string: "https://app.blocked.example/page"),
                cursorCategory: .iBeam
            )
        )
        XCTAssertFalse(blockedWebDecision.allowed)

        // Valid URL selection in TextEdit
        let urlText = "https://swift.org"
        let urlContext = SelectionContext(
            text: urlText,
            trigger: .drag,
            grabStrategy: .accessibility,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit", cursorCategory: .iBeam),
            extracted: ContentIntelligence.extractData(from: urlText),
            stats: ContentIntelligence.stats(for: urlText),
            canCopy: true,
            canCut: false,
            canPaste: false
        )

        let descriptors = await coordinator.buildPopupDescriptors(for: urlContext)
        let titles = descriptors.map(\.title)
        XCTAssertTrue(titles.contains("Copy"))
        XCTAssertTrue(titles.contains("Search"))
        XCTAssertTrue(titles.contains("Open Link"))
        XCTAssertFalse(titles.contains("Cut"))
        XCTAssertFalse(titles.contains("Paste"))

        // Verify PopupLayoutEngine builds a valid layout plan from coordinator descriptors
        let plan = PopupLayoutEngine.layout(
            items: descriptors,
            configuration: PopupLayoutConfiguration()
        )
        XCTAssertFalse(plan.pages.isEmpty)

        // Execute Open Link and verify URL opener received swift.org
        let openLinkDescriptor = try XCTUnwrap(descriptors.first { $0.title == "Open Link" })
        let result = try await coordinator.executeDescriptor(id: openLinkDescriptor.id, context: urlContext)
        XCTAssertEqual(result?.succeeded, true)
        XCTAssertEqual(recordedURLs.values.first?.absoluteString, "https://swift.org")

        await coordinator.stop()
    }

    func testURLSchemeRouterCallbackAndKeychainIntegration() async throws {
        let suite = "com.bobclip.integration.url.\(UUID().uuidString)"
        let (coordinator, _, keychainStore, userDefaults) = try makeIsolatedCoordinator(suiteName: suite)
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()

        let callbackURL = try XCTUnwrap(URL(string: "bobclip://callback/com.bobclip.test/oauth?code=abc123"))
        let routeResult = await coordinator.handleIncomingURL(callbackURL)
        XCTAssertEqual(routeResult?.handled, true)
        XCTAssertEqual(routeResult?.action, "callback")

        let storedSecret = try keychainStore.getString(
            service: "com.bobclip.ext.com.bobclip.test",
            account: "oauth_callback",
            scope: .local
        )
        XCTAssertNotNil(storedSecret)
        XCTAssertTrue(storedSecret?.contains("abc123") == true)

        await coordinator.stop()
    }

    func testURLSchemeInstallZipPersistsAndExecutesExtension() async throws {
        let suite = "com.bobclip.integration.zip.\(UUID().uuidString)"
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(suiteName: suite)
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()

        let configYAML = """
        name: ReverseZip
        identifier: com.bobclip.test.reversezip
        icon: custom.svg
        javascript: |
          return popclip.input.text.split("").reverse().join("");
        after: copy-result
        """
        let svgIcon = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/></svg>
        """
        let zipData = try ZipArchiveExtractor.createArchive(
            entries: [
                ("ReverseZip.bobclipext/Config.yaml", Data(configYAML.utf8)),
                ("ReverseZip.bobclipext/custom.svg", Data(svgIcon.utf8))
            ],
            compress: true
        )
        let base64 = zipData.base64EncodedString()
        var components = URLComponents()
        components.scheme = "bobclip"
        components.host = "install-zip"
        components.queryItems = [URLQueryItem(name: "data", value: base64)]
        let installURL = try XCTUnwrap(components.url)

        let routeResult = await coordinator.handleIncomingURL(installURL)
        XCTAssertEqual(routeResult?.handled, true)
        XCTAssertEqual(routeResult?.action, "install-zip")

        let stored = try await coordinator.persistenceStore.loadPackage(identifier: "com.bobclip.test.reversezip")
        XCTAssertEqual(stored?.packageName, "ReverseZip")

        // Verify RuntimeSystemServices pasteboard wiring and on-disk package materialization
        XCTAssertNotNil(coordinator.actionExecutor.systemServices.pasteboard)
        XCTAssertNotNil(coordinator.actionExecutor.systemServices.onOpenSettings)
        let summary = try XCTUnwrap(coordinator.installedPackagesByID["com.bobclip.test.reversezip"]?.summary)
        XCTAssertTrue(FileManager.default.fileExists(atPath: summary.packageURL.appendingPathComponent("Config.yaml").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: summary.packageURL.appendingPathComponent("custom.svg").path))

        // Verify live DefaultsStore changes propagate to EventMonitorService.gestureDetector
        let defaultsStore = coordinator.defaultsStore
        defaultsStore.dragTriggerEnabled = false
        _ = coordinator.eventMonitor.gestureDetector.process(.mouseDown(location: ScreenPoint(x: 10, y: 10), timestamp: 1.0, clickCount: 1, modifiers: []))
        _ = coordinator.eventMonitor.gestureDetector.process(.mouseDragged(location: ScreenPoint(x: 80, y: 10), timestamp: 1.1, modifiers: []))
        let suppressedDrag = coordinator.eventMonitor.gestureDetector.process(.mouseUp(location: ScreenPoint(x: 80, y: 10), timestamp: 1.2, clickCount: 1, modifiers: []))
        XCTAssertNil(suppressedDrag.trigger)
        defaultsStore.dragTriggerEnabled = true
        _ = coordinator.eventMonitor.gestureDetector.process(.mouseDown(location: ScreenPoint(x: 10, y: 10), timestamp: 2.0, clickCount: 1, modifiers: []))
        _ = coordinator.eventMonitor.gestureDetector.process(.mouseDragged(location: ScreenPoint(x: 80, y: 10), timestamp: 2.1, modifiers: []))
        let allowedDrag = coordinator.eventMonitor.gestureDetector.process(.mouseUp(location: ScreenPoint(x: 80, y: 10), timestamp: 2.2, clickCount: 1, modifiers: []))
        XCTAssertEqual(allowedDrag.trigger?.kind, .drag)

        let context = SelectionContext(text: "abc", canCopy: true)
        let descriptors = await coordinator.buildPopupDescriptors(for: context)
        let reverseDesc = try XCTUnwrap(descriptors.first { $0.title == "ReverseZip" })
        XCTAssertEqual(reverseDesc.packageBaseURL, summary.packageURL)
        XCTAssertNotNil(reverseDesc.iconContext?.assetData(for: "custom.svg"))
        let iconSpec = try XCTUnwrap(reverseDesc.icon)
        let renderedCustomIcon = try await coordinator.iconRenderer.renderIcon(
            ParsedIconSpecifier(specifier: iconSpec),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0,
            packageBaseURLOverride: reverseDesc.packageBaseURL
        )
        XCTAssertEqual(renderedCustomIcon?.format, .png)
        XCTAssertFalse(renderedCustomIcon?.imageData.isEmpty ?? true)
        let exec = try await coordinator.executeDescriptor(id: reverseDesc.id, context: context)
        XCTAssertEqual(exec?.succeeded, true)
        XCTAssertEqual(exec?.outputText, "cba")
        let copied = await coordinator.pasteboard.readText()
        XCTAssertEqual(copied, "cba")

        await coordinator.stop()
    }

    func testLocalHTTPServerLifecycleAndShutdown() async throws {
        let suite = "com.bobclip.integration.http.life.\(UUID().uuidString)"
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            startHTTPServer: true
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()
        XCTAssertTrue(coordinator.httpServer.isRunning)
        let boundPort = try XCTUnwrap(coordinator.httpServer.boundPort)
        XCTAssertTrue(LocalHTTPServer.defaultPortRange.contains(boundPort))
        XCTAssertEqual(coordinator.httpServer.boundHost, "127.0.0.1")
        XCTAssertEqual(coordinator.httpServer.baseURL?.absoluteString, "http://127.0.0.1:\(boundPort)")

        await coordinator.stop()
        XCTAssertFalse(coordinator.httpServer.isRunning)
    }

    func testLocalHTTPServerHealthIconAndParseConfigIntegration() async throws {
        let suite = "com.bobclip.integration.http.\(UUID().uuidString)"
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            startHTTPServer: true
        )
        userDefaults.set(true, forKey: LocalHTTPServer.enableTestServerDefaultKey)
        defer {
            userDefaults.removePersistentDomain(forName: suite)
        }

        await coordinator.start()
        defer {
            Task { await coordinator.stop() }
        }

        let baseURL = try XCTUnwrap(coordinator.httpServer.baseURL)

        let (healthData, healthResponse) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("health"))
        let httpHealth = try XCTUnwrap(healthResponse as? HTTPURLResponse)
        XCTAssertEqual(httpHealth.statusCode, 200)
        let healthPayload = try JSONDecoder().decode(HealthResponsePayload.self, from: healthData)
        XCTAssertEqual(healthPayload.application, AppInfo.appName)

        var iconComponents = URLComponents(url: baseURL.appendingPathComponent("icon"), resolvingAgainstBaseURL: false)
        iconComponents?.queryItems = [
            URLQueryItem(name: "specifier", value: "symbol:star"),
            URLQueryItem(name: "height", value: "24")
        ]
        let iconURL = try XCTUnwrap(iconComponents?.url)
        let (iconData, iconResponse) = try await URLSession.shared.data(from: iconURL)
        let httpIcon = try XCTUnwrap(iconResponse as? HTTPURLResponse)
        XCTAssertEqual(httpIcon.statusCode, 200)
        XCTAssertEqual(httpIcon.value(forHTTPHeaderField: "Content-Type"), "image/png")
        XCTAssertFalse(iconData.isEmpty)

        var parseComponents = URLComponents(url: baseURL.appendingPathComponent("parse_config"), resolvingAgainstBaseURL: false)
        parseComponents?.queryItems = [
            URLQueryItem(name: "snippet", value: "// #popclip\n// name: ParsedTest\nreturn popclip.input.text;")
        ]
        let parseURL = try XCTUnwrap(parseComponents?.url)
        let (parseData, parseResponse) = try await URLSession.shared.data(from: parseURL)
        let httpParse = try XCTUnwrap(parseResponse as? HTTPURLResponse)
        XCTAssertEqual(httpParse.statusCode, 200)
        let parsedSummary = try JSONDecoder().decode(ExtensionPackageSummary.self, from: parseData)
        XCTAssertEqual(parsedSummary.name, "ParsedTest")
    }

    func testAppleScriptCommandValidationAndDropClassifier() {
        let validCommand = BobClipShowSettingsCommand()
        validCommand.arguments = ["pane": "Actions"]
        _ = validCommand.performDefaultImplementation()
        XCTAssertEqual(validCommand.scriptErrorNumber, 0)

        let invalidCommand = BobClipShowSettingsCommand()
        invalidCommand.arguments = ["pane": "NonExistentPane"]
        _ = invalidCommand.performDefaultImplementation()
        XCTAssertNotEqual(invalidCommand.scriptErrorNumber, 0)

        let fileClassification = StatusItemDropHandler.classify(
            urls: [URL(fileURLWithPath: "/tmp/Demo.popclipextz")],
            text: nil
        )
        XCTAssertEqual(fileClassification, .extensionFiles([URL(fileURLWithPath: "/tmp/Demo.popclipextz")]))

        let snippetClassification = StatusItemDropHandler.classify(
            urls: [],
            text: "// #popclip\n// name: Quick\nreturn popclip.input.text;"
        )
        if case .snippetText(let text) = snippetClassification {
            XCTAssertTrue(text.contains("Quick"))
        } else {
            XCTFail("Expected snippet classification")
        }

        let unsupported = StatusItemDropHandler.classify(
            urls: [URL(fileURLWithPath: "/tmp/photo.png")],
            text: "just regular text"
        )
        XCTAssertEqual(unsupported, .unsupported)
    }

    func testBundleResourcesAndSDEFInvariants() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let resourcesDir = repoRoot.appendingPathComponent("Resources", isDirectory: true)

        let requiredFiles = [
            "Info.plist",
            "BobClipSettings-Info.plist",
            "BobClip.entitlements",
            "BobClipScriptRunner-Info.plist",
            "BobClipScriptRunner.entitlements",
            "BobClip.sdef",
            "AuthResponse.html",
            "BobClip.icns",
            "Assets.xcassets/AppIcon.appiconset/Contents.json",
            "Extensions/nextai-translator.popclipextz",
            "en.lproj/Localizable.strings",
            "en.lproj/InfoPlist.strings",
            "es.lproj/Localizable.strings",
            "es.lproj/InfoPlist.strings",
            "zh-Hans.lproj/Localizable.strings",
            "zh-Hans.lproj/InfoPlist.strings",
            "zh-Hant.lproj/Localizable.strings",
            "zh-Hant.lproj/InfoPlist.strings",
            "zh-HK.lproj/Localizable.strings",
            "zh-HK.lproj/InfoPlist.strings"
        ]
        for file in requiredFiles {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: resourcesDir.appendingPathComponent(file).path),
                "Missing required resource \(file)"
            )
        }

        let infoData = try Data(contentsOf: resourcesDir.appendingPathComponent("Info.plist"))
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any]
        )
        XCTAssertEqual(plist["CFBundleIconFile"] as? String, "BobClip")
        XCTAssertEqual(plist["CFBundleIconName"] as? String, "AppIcon")
        XCTAssertEqual(plist["LSUIElement"] as? Bool, true)
        XCTAssertEqual(plist["NSPrincipalClass"] as? String, "BobClipApplication")
        XCTAssertEqual(plist["OSAScriptingDefinition"] as? String, "BobClip.sdef")
        let urlTypes = try XCTUnwrap(plist["CFBundleURLTypes"] as? [[String: Any]])
        let schemes = try XCTUnwrap(urlTypes.first?["CFBundleURLSchemes"] as? [String])
        XCTAssertTrue(schemes.contains("bobclip"))
        XCTAssertTrue(schemes.contains("popclip"))

        let docTypes = try XCTUnwrap(plist["CFBundleDocumentTypes"] as? [[String: Any]])
        let docExtensions = Set(docTypes.flatMap { ($0["CFBundleTypeExtensions"] as? [String]) ?? [] })
        XCTAssertTrue(docExtensions.isSuperset(of: ["popclipext", "popclipextz", "bobclipext", "bobclipextz"]))

        let sdef = try String(contentsOf: resourcesDir.appendingPathComponent("BobClip.sdef"), encoding: .utf8)
        XCTAssertTrue(sdef.contains("BobClip Suite"))
        XCTAssertTrue(sdef.contains("code=\"BobC\""))
        XCTAssertTrue(sdef.contains("code=\"BobE\""))
        XCTAssertTrue(sdef.contains("code=\"BobCperf\""))
        XCTAssertTrue(sdef.contains("code=\"BobCsett\""))
        XCTAssertTrue(sdef.contains("code=\"BobCicon\""))
    }

    func testNextAITranslatorBundledSeedingIconRenderingAndExecution() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bundledExtsDir = repoRoot.appendingPathComponent("Resources/Extensions", isDirectory: true)
        let archiveURL = bundledExtsDir.appendingPathComponent("nextai-translator.popclipextz")
        XCTAssertTrue(FileManager.default.fileExists(atPath: archiveURL.path))

        let suite = "com.bobclip.integration.nextai.\(UUID().uuidString)"
        let recordingRunner = RecordingScriptRunner()
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            scriptRunner: recordingRunner,
            bundledExtensionsDirectory: bundledExtsDir
        )
        defer {
            userDefaults.removePersistentDomain(forName: suite)
        }

        await coordinator.start()
        defer {
            Task { await coordinator.stop() }
        }

        let targetID = "xyz.yetone.apps.openai-translator.clip-extensions.popclip"
        let itemsAfterSeed = try await coordinator.persistenceStore.loadLayoutItems()
        XCTAssertEqual(itemsAfterSeed.count, 9)
        XCTAssertTrue(itemsAfterSeed.contains(where: { $0.canonical == targetID && $0.enabled }))

        let seededList = userDefaults.stringArray(forKey: AppCoordinator.seededBundledExtensionIDsKey) ?? []
        XCTAssertTrue(seededList.contains(targetID))

        // Removing the seeded item must not re-seed it on a subsequent start.
        let filteredItems = itemsAfterSeed.filter { $0.canonical != targetID }
        try await coordinator.persistenceStore.saveLayoutItems(filteredItems)
        let secondCoordinator = try AppCoordinator(
            defaultsStore: DefaultsStore(defaults: userDefaults),
            userDefaults: userDefaults,
            persistenceStore: coordinator.persistenceStore,
            keychainService: coordinator.keychainService,
            scriptRunner: recordingRunner,
            pasteboard: coordinator.pasteboard,
            bundledExtensionsDirectory: bundledExtsDir,
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: false,
            checkAccessibilityOnLaunch: false
        )
        await secondCoordinator.start()
        let itemsAfterRestart = try await secondCoordinator.persistenceStore.loadLayoutItems()
        XCTAssertFalse(itemsAfterRestart.contains(where: { $0.canonical == targetID }))
        await secondCoordinator.stop()

        // Re-install via BobClipAppDelegate file URL handling.
        let delegate = BobClipAppDelegate()
        await delegate.handleOpenURLs([archiveURL], using: coordinator)
        let itemsAfterInstall = try await coordinator.persistenceStore.loadLayoutItems()
        XCTAssertTrue(itemsAfterInstall.contains(where: { $0.canonical == targetID && $0.enabled }))

        let selectedText = "Hello world"
        let context = SelectionContext(
            text: selectedText,
            trigger: .drag,
            grabStrategy: .accessibility,
            canCopy: true
        )
        let descriptors = await coordinator.buildPopupDescriptors(for: context)
        let nextAIDesc = try XCTUnwrap(descriptors.first(where: { $0.title == "NextAI Translator" }))

        // Verify its bundled PNG icon renders cleanly through IconRenderer.
        let spec = try XCTUnwrap(nextAIDesc.icon)
        let assetLoader: PackageAssetLoader? = nextAIDesc.iconContext.map { ctx in
            let files = ctx.filesByRelativePath
            return { @Sendable relativePath in files[relativePath] }
        }
        let renderedIcon = try await coordinator.iconRenderer.renderIcon(
            ParsedIconSpecifier(specifier: spec),
            targetSize: ScreenSize(width: 24, height: 24),
            scaleFactor: 2.0,
            packageBaseURLOverride: nextAIDesc.iconContext?.packageBaseURL,
            packageAssetLoaderOverride: assetLoader
        )
        let pngBytes = try XCTUnwrap(renderedIcon?.imageData)
        XCTAssertTrue(pngBytes.starts(with: [0x89, 0x50, 0x4E, 0x47]))

        // Verify executing the popup action runs nextai-translator.sh with selection text in environment.
        let execResult = try await coordinator.executeDescriptor(id: nextAIDesc.id, context: context)
        XCTAssertEqual(execResult?.succeeded, true)

        let recordedCalls = recordingRunner.shellCalls
        XCTAssertEqual(recordedCalls.count, 1)
        let call = try XCTUnwrap(recordedCalls.first)
        XCTAssertEqual(call.shellMode, .login)
        XCTAssertEqual(call.environment["POPCLIP_TEXT"], selectedText)
        XCTAssertTrue(call.script.contains("/tmp/openai-translator.sock"))
    }

    func testNextAITranslatorWordSelectionEndToEndPipeline() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bundledExtsDir = repoRoot.appendingPathComponent("Resources/Extensions", isDirectory: true)
        let targetID = "xyz.yetone.apps.openai-translator.clip-extensions.popclip"

        let suite = "com.bobclip.integration.nextai.wordselect.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        // Simulate an existing user upgrading from a previous version that only had the 8 built-in items.
        let defaultsStore = DefaultsStore(defaults: userDefaults)
        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        try await persistence.seedDefaultLayoutIfNeeded()
        let preUpgradeItems = try await persistence.loadLayoutItems()
        XCTAssertEqual(preUpgradeItems.count, 8)

        let pasteboardBackend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("Original Clipboard".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: pasteboardBackend)
        let stubCursor = StubCursorDetector(category: .iBeam)
        let stubAX = StubAccessibilityInspector()
        let stubKeyPoster = StubKeyEventPoster()
        let stubBrowser = StubBrowserIntegration()
        let grabEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: stubAX,
            keyPoster: stubKeyPoster,
            configuration: SelectionGrabEngine.Configuration(
                pasteboardPollTimeout: 0.2,
                pasteboardPollInterval: 0.005,
                pasteboardRestoreDelay: 0.01
            )
        )
        let recordingRunner = RecordingScriptRunner()

        let (coordinator, _, _, _) = try makeIsolatedCoordinator(
            suiteName: suite,
            scriptRunner: recordingRunner,
            browserIntegration: stubBrowser,
            cursorDetector: stubCursor,
            selectionGrabber: grabEngine,
            pasteboardBackend: pasteboardBackend,
            persistenceStore: persistence,
            bundledExtensionsDirectory: bundledExtsDir
        )

        await coordinator.start()
        defer {
            Task { await coordinator.stop() }
        }

        // Upgrade seeding must append and enable NextAI Translator as item #9.
        let seededItems = try await persistence.loadLayoutItems()
        XCTAssertEqual(seededItems.count, 9)
        XCTAssertTrue(seededItems.contains(where: { $0.canonical == targetID && $0.enabled }))

        // 1. Double-click word selection in TextEdit (Accessibility grab)
        stubCursor.setCategory(.iBeam)
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: "serendipity",
            selectionBounds: ScreenRect(x: 200, y: 300, width: 88, height: 20),
            axRole: "AXTextArea",
            isEditable: false,
            capabilities: AccessibilityCapabilities(canCopy: true, canCut: false, canPaste: false)
        ))
        _ = coordinator.eventMonitor.gestureDetector.process(.mouseDown(
            location: ScreenPoint(x: 240, y: 310),
            timestamp: 10.0,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit"
        ))
        _ = coordinator.eventMonitor.gestureDetector.process(.mouseUp(
            location: ScreenPoint(x: 240, y: 310),
            timestamp: 10.04,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit"
        ))
        _ = coordinator.eventMonitor.gestureDetector.process(.mouseDown(
            location: ScreenPoint(x: 241, y: 310),
            timestamp: 10.12,
            clickCount: 2,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit"
        ))
        let doubleClickOut = coordinator.eventMonitor.gestureDetector.process(.mouseUp(
            location: ScreenPoint(x: 241, y: 310),
            timestamp: 10.16,
            clickCount: 2,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit"
        ))
        let doubleClickTrigger = try XCTUnwrap(doubleClickOut.trigger)
        XCTAssertEqual(doubleClickTrigger.kind, .multiClick)
        XCTAssertEqual(doubleClickTrigger.clickCount, 2)

        await coordinator.handleTriggerEvent(doubleClickTrigger)
        let doubleClickCtx = try XCTUnwrap(coordinator.lastSelectionContext)
        XCTAssertEqual(doubleClickCtx.text, "serendipity")
        XCTAssertEqual(doubleClickCtx.trigger, .multiClick)
        XCTAssertEqual(doubleClickCtx.grabStrategy, .accessibility)

        let descriptors1 = await coordinator.buildPopupDescriptors(for: doubleClickCtx)
        let nextAI1 = try XCTUnwrap(descriptors1.first(where: { $0.title == "NextAI Translator" }))
        let plan1 = PopupLayoutEngine.layout(items: descriptors1, configuration: PopupLayoutConfiguration())
        let allSlots1 = plan1.pages.flatMap(\.selectableSlots)
        XCTAssertTrue(allSlots1.contains(where: { $0.kind.itemDescriptor?.id == nextAI1.id }))

        let exec1 = try await coordinator.executeDescriptor(id: nextAI1.id, context: doubleClickCtx)
        XCTAssertEqual(exec1?.succeeded, true)
        XCTAssertEqual(recordingRunner.shellCalls.last?.environment["POPCLIP_TEXT"], "serendipity")

        // 2. Drag word selection of CJK word in Safari (.pointingHand) and Terminal (.arrow — lenient terminal cursor rule)
        for (bundleID, cursorCat, word) in [
            ("com.apple.Safari", CursorCategory.pointingHand, "划词翻译"),
            ("com.apple.Terminal", CursorCategory.arrow, "翻訳")
        ] {
            stubCursor.setCategory(cursorCat)
            stubAX.setProbeResult(AccessibilityProbeResult(
                selectedText: word,
                selectionBounds: ScreenRect(x: 150, y: 260, width: 64, height: 20),
                axRole: "AXStaticText",
                capabilities: AccessibilityCapabilities(canCopy: true)
            ))
            _ = coordinator.eventMonitor.gestureDetector.process(.mouseDown(
                location: ScreenPoint(x: 150, y: 270),
                timestamp: 20.0,
                clickCount: 1,
                modifiers: [],
                bundleIdentifier: bundleID
            ))
            _ = coordinator.eventMonitor.gestureDetector.process(.mouseDragged(
                location: ScreenPoint(x: 210, y: 270),
                timestamp: 20.06,
                modifiers: []
            ))
            let dragOut = coordinator.eventMonitor.gestureDetector.process(.mouseUp(
                location: ScreenPoint(x: 210, y: 270),
                timestamp: 20.12,
                clickCount: 1,
                modifiers: [],
                bundleIdentifier: bundleID
            ))
            let dragTrigger = try XCTUnwrap(dragOut.trigger)
            XCTAssertEqual(dragTrigger.kind, .drag)

            await coordinator.handleTriggerEvent(dragTrigger)
            let grabbed = try XCTUnwrap(coordinator.lastSelectionContext)
            XCTAssertEqual(grabbed.text, word)
            XCTAssertEqual(grabbed.environment.bundleIdentifier, bundleID)

            let descs = await coordinator.buildPopupDescriptors(for: grabbed)
            let nextAIDesc = try XCTUnwrap(descs.first(where: { $0.title == "NextAI Translator" }))
            let exec = try await coordinator.executeDescriptor(id: nextAIDesc.id, context: grabbed)
            XCTAssertEqual(exec?.succeeded, true)
            XCTAssertEqual(recordingRunner.shellCalls.last?.environment["POPCLIP_TEXT"], word)
        }

        // 3. Fallback grab strategies: .pasteboard (Obsidian), .keyboardCopy (JetBrains), .blindKeyboard (Ghostty)
        //    plus clipboard restoration verification.
        stubCursor.setCategory(.arrow)
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            axRole: "AXWebArea",
            capabilities: AccessibilityCapabilities(
                canCopy: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: true
            )
        ))
        stubAX.setOnTriggerEditCopy {
            await pasteboardBackend.simulateCopy(text: "ephemeral")
            return true
        }
        await coordinator.handleTriggerEvent(SelectionTriggerEvent(
            kind: .multiClick,
            location: ScreenPoint(x: 100, y: 100),
            clickCount: 2,
            bundleIdentifier: "md.obsidian"
        ))
        XCTAssertEqual(coordinator.lastSelectionContext?.text, "ephemeral")
        XCTAssertEqual(coordinator.lastSelectionContext?.grabStrategy, .pasteboard)
        await grabEngine.waitForPendingPasteboardRestores()
        let restoredAfterObsidian = await pasteboard.readText()
        XCTAssertEqual(restoredAfterObsidian, "Original Clipboard")

        // KeyboardCopy in JetBrains IDE (lenient cursor rule)
        stubCursor.setCategory(.arrow)
        stubAX.setOnTriggerEditCopy { false }
        stubKeyPoster.setOnPostCopy {
            await pasteboardBackend.simulateCopy(text: "refactor")
            return true
        }
        await coordinator.handleTriggerEvent(SelectionTriggerEvent(
            kind: .multiClick,
            location: ScreenPoint(x: 120, y: 120),
            clickCount: 2,
            bundleIdentifier: "com.jetbrains.pycharm"
        ))
        XCTAssertEqual(coordinator.lastSelectionContext?.text, "refactor")
        XCTAssertEqual(coordinator.lastSelectionContext?.grabStrategy, .keyboardCopy)
        await grabEngine.waitForPendingPasteboardRestores()
        let restoredAfterJetBrains = await pasteboard.readText()
        XCTAssertEqual(restoredAfterJetBrains, "Original Clipboard")

        // BlindKeyboard in Ghostty (no Edit->Copy menu item)
        stubCursor.setCategory(.iBeam)
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            capabilities: AccessibilityCapabilities(
                canCopy: true,
                hasEditCopyMenuItem: false,
                editCopyMenuItemEnabled: false
            )
        ))
        stubKeyPoster.setOnPostCopy {
            await pasteboardBackend.simulateCopy(text: "terminal")
            return true
        }
        await coordinator.handleTriggerEvent(SelectionTriggerEvent(
            kind: .drag,
            location: ScreenPoint(x: 140, y: 140),
            bundleIdentifier: "com.mitchellh.ghostty"
        ))
        XCTAssertEqual(coordinator.lastSelectionContext?.text, "terminal")
        XCTAssertEqual(coordinator.lastSelectionContext?.grabStrategy, .blindKeyboard)
        await grabEngine.waitForPendingPasteboardRestores()
        let restoredAfterGhostty = await pasteboard.readText()
        XCTAssertEqual(restoredAfterGhostty, "Original Clipboard")

        // 4. Whitespace-only selection hides NextAI Translator; secure text field never leaks passwords.
        let whitespaceDescriptors = await coordinator.buildPopupDescriptors(
            for: SelectionContext(text: "   \n\t ", trigger: .drag, grabStrategy: .accessibility, canCopy: true)
        )
        XCTAssertFalse(whitespaceDescriptors.contains(where: { $0.title == "NextAI Translator" }))

        let previousContextText = coordinator.lastSelectionContext?.text
        stubCursor.setCategory(.iBeam)
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: "super-secret-password",
            axRole: "AXTextField",
            axSubrole: "AXSecureTextField",
            isSecure: true
        ))
        await coordinator.handleTriggerEvent(SelectionTriggerEvent(
            kind: .multiClick,
            location: ScreenPoint(x: 100, y: 100),
            clickCount: 2,
            bundleIdentifier: "com.apple.Safari"
        ))
        XCTAssertEqual(coordinator.lastSelectionContext?.text, previousContextText)

        coordinator.popupController.dismiss()
    }

    func testNextAITranslatorRealScriptRunnerExecutionAndRetryFlow() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bundledExtsDir = repoRoot.appendingPathComponent("Resources/Extensions", isDirectory: true)
        let targetID = "xyz.yetone.apps.openai-translator.clip-extensions.popclip"

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-nextai-realsh-\(UUID().uuidString)", isDirectory: true)
        let shimBinDir = tempRoot.appendingPathComponent("bin", isDirectory: true)
        let logFile = tempRoot.appendingPathComponent("events.log")
        let failCountFile = tempRoot.appendingPathComponent("fail-count.txt")
        try FileManager.default.createDirectory(at: shimBinDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // Mock `curl`, `open`, and `sleep` to exercise the UNMODIFIED `nextai-translator.sh`
        // through the real `ScriptRunnerService` without touching `/tmp/openai-translator.sock`
        // or launching GUI apps during automated tests.
        let mockCurl = """
        #!/bin/sh
        printf "CURL" >> "$BOBCLIP_TEST_LOG"
        for arg in "$@"; do
            printf "|%s" "$arg" >> "$BOBCLIP_TEST_LOG"
        done
        printf "\\n" >> "$BOBCLIP_TEST_LOG"
        if [ -f "$BOBCLIP_TEST_FAIL_COUNT" ]; then
            rem=$(cat "$BOBCLIP_TEST_FAIL_COUNT")
            if [ "$rem" -gt 0 ] 2>/dev/null; then
                echo $((rem - 1)) > "$BOBCLIP_TEST_FAIL_COUNT"
                echo "curl: (7) Failed to connect to nextai-translator" >&2
                exit 7
            fi
        fi
        printf "ok"
        exit 0
        """
        let mockOpen = """
        #!/bin/sh
        printf "OPEN" >> "$BOBCLIP_TEST_LOG"
        for arg in "$@"; do
            printf "|%s" "$arg" >> "$BOBCLIP_TEST_LOG"
        done
        printf "\\n" >> "$BOBCLIP_TEST_LOG"
        exit 0
        """
        let mockSleep = """
        #!/bin/sh
        printf "SLEEP|%s\\n" "$1" >> "$BOBCLIP_TEST_LOG"
        exit 0
        """
        for (name, body) in [("curl", mockCurl), ("open", mockOpen), ("sleep", mockSleep)] {
            let url = shimBinDir.appendingPathComponent(name)
            try Data(body.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }

        let suite = "com.bobclip.integration.nextai.realsh.\(UUID().uuidString)"
        let shimRunner = ShimPathScriptRunner(
            realRunner: ScriptRunnerService(),
            prependedPath: shimBinDir.path,
            extraEnvironment: [
                "BOBCLIP_TEST_LOG": logFile.path,
                "BOBCLIP_TEST_FAIL_COUNT": failCountFile.path
            ]
        )
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            scriptRunner: shimRunner,
            bundledExtensionsDirectory: bundledExtsDir
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()
        defer {
            Task { await coordinator.stop() }
        }

        // Verify the materialized extension directory exists on disk with nextai-translator.sh
        let materializedPkg = try XCTUnwrap(coordinator.installedPackagesByID[targetID])
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: materializedPkg.summary.packageURL.appendingPathComponent("nextai-translator.sh").path
        ))

        // 1. Direct success across single word, CJK word, and shell-metacharacter text (no shell expansion/injection)
        let testWords = [
            "serendipity",
            "划词翻译",
            "don't $HOME \"quote\" `id`"
        ]
        for word in testWords {
            try? FileManager.default.removeItem(at: logFile)
            let context = SelectionContext(
                text: word,
                trigger: .multiClick,
                grabStrategy: .accessibility,
                canCopy: true
            )
            let descriptors = await coordinator.buildPopupDescriptors(for: context)
            let nextAIDesc = try XCTUnwrap(descriptors.first(where: { $0.title == "NextAI Translator" }))
            let result = try await coordinator.executeDescriptor(id: nextAIDesc.id, context: context)
            XCTAssertEqual(result?.succeeded, true, "Failed for word '\(word)': \(result?.errorMessage ?? "")")

            let logText = try String(contentsOf: logFile, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertEqual(
                logText,
                "CURL|-d|\(word)|--unix-socket|/tmp/openai-translator.sock|http://nextai-translator"
            )
        }

        // 2. Auto-launch & retry flow when first curl fails (NextAI Translator not yet running)
        try? FileManager.default.removeItem(at: logFile)
        try Data("1\n".utf8).write(to: failCountFile)
        let retryCtx = SelectionContext(text: "translate", trigger: .multiClick, grabStrategy: .accessibility, canCopy: true)
        let retryDescs = await coordinator.buildPopupDescriptors(for: retryCtx)
        let retryNextAI = try XCTUnwrap(retryDescs.first(where: { $0.title == "NextAI Translator" }))
        let retryResult = try await coordinator.executeDescriptor(id: retryNextAI.id, context: retryCtx)
        XCTAssertEqual(retryResult?.succeeded, true, "Retry flow failed: \(retryResult?.errorMessage ?? "")")

        let retryLines = try String(contentsOf: logFile, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        XCTAssertEqual(retryLines, [
            "CURL|-d|translate|--unix-socket|/tmp/openai-translator.sock|http://nextai-translator",
            "OPEN|-g|-a|NextAI Translator",
            "SLEEP|2",
            "CURL|-d|translate|--unix-socket|/tmp/openai-translator.sock|http://nextai-translator"
        ])

        // 3. Failure when both curl attempts fail
        try? FileManager.default.removeItem(at: logFile)
        try Data("2\n".utf8).write(to: failCountFile)
        let failResult = try await coordinator.executeDescriptor(id: retryNextAI.id, context: retryCtx)
        XCTAssertEqual(failResult?.succeeded, false)
        XCTAssertTrue(failResult?.errorMessage?.contains("Failed to connect") == true)

        // 4. Verify real ScriptRunnerService `.login` mode works cleanly with materialized workingDirectory
        let directLoginResult = try await ScriptRunnerService().runShellScript(
            script: #"printf "%s" "$POPCLIP_TEXT""#,
            interpreter: nil,
            shellMode: .login,
            environment: ["POPCLIP_TEXT": "划词翻译"],
            standardInput: "划词翻译",
            workingDirectory: materializedPkg.summary.packageURL,
            timeout: 5.0
        )
        XCTAssertTrue(directLoginResult.succeeded, "stderr: \(directLoginResult.standardError)")
        XCTAssertEqual(directLoginResult.standardOutput, "划词翻译")
    }

    func testNextAITranslatorPopupPanelClickTriggersExecution() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bundledExtsDir = repoRoot.appendingPathComponent("Resources/Extensions", isDirectory: true)

        let suite = "com.bobclip.integration.nextai.popup.\(UUID().uuidString)"
        let recordingRunner = RecordingScriptRunner()
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            scriptRunner: recordingRunner,
            bundledExtensionsDirectory: bundledExtsDir
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()
        defer {
            coordinator.popupController.dismiss()
            Task { await coordinator.stop() }
        }

        let context = SelectionContext(
            text: "serendipity",
            trigger: .multiClick,
            grabStrategy: .accessibility,
            selectionBounds: ScreenRect(x: 300, y: 300, width: 80, height: 20),
            anchorPoint: ScreenPoint(x: 340, y: 310),
            canCopy: true
        )
        await coordinator.presentPopup(for: context)
        XCTAssertTrue(coordinator.popupController.isVisible)

        let navState = try XCTUnwrap(coordinator.popupController.currentNavigationState)
        let nextAISlot = try XCTUnwrap(
            navState.selectableSlots.first(where: { $0.kind.itemDescriptor?.title == "NextAI Translator" })
        )
        let nextAILayoutID = try XCTUnwrap(nextAISlot.kind.itemDescriptor?.layoutItemId)

        // Verify the non-activating popup slot accepts first mouse and claims hitTest over its icon/label subviews.
        let anchor = try XCTUnwrap(coordinator.popupController.anchorTarget(forLayoutItemID: nextAILayoutID))
        let slotView = anchor.view
        XCTAssertTrue(slotView.acceptsFirstMouse(for: nil))
        let slotCenterInSuperview = NSPoint(x: slotView.frame.midX, y: slotView.frame.midY)
        XCTAssertTrue(slotView.hitTest(slotCenterInSuperview) === slotView)

        // 1. Trigger NextAI Translator via real AppKit mouseDown + mouseUp on the popup slot view.
        let windowPoint = slotView.convert(NSPoint(x: slotView.bounds.midX, y: slotView.bounds.midY), to: nil)
        let windowNumber = slotView.window?.windowNumber ?? 0
        let downEvent = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: windowPoint,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
        ))
        let upEvent = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: windowPoint,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime + 0.02,
            windowNumber: windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 0.0
        ))
        slotView.mouseDown(with: downEvent)
        slotView.mouseUp(with: upEvent)

        let clickDeadline = Date(timeIntervalSinceNow: 2.0)
        while recordingRunner.shellCalls.count < 1 && Date() < clickDeadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertEqual(recordingRunner.shellCalls.count, 1)
        XCTAssertEqual(recordingRunner.shellCalls.last?.environment["POPCLIP_TEXT"], "serendipity")
        XCTAssertFalse(coordinator.popupController.isVisible)

        // 2. Re-present popup for a CJK word and trigger NextAI Translator via its assigned keyboard shortcut.
        let cjkContext = SelectionContext(
            text: "划词翻译",
            trigger: .drag,
            grabStrategy: .accessibility,
            selectionBounds: ScreenRect(x: 300, y: 300, width: 80, height: 20),
            anchorPoint: ScreenPoint(x: 340, y: 310),
            canCopy: true
        )
        await coordinator.presentPopup(for: cjkContext)
        XCTAssertTrue(coordinator.popupController.isVisible)

        let cjkNavState = try XCTUnwrap(coordinator.popupController.currentNavigationState)
        let cjkSlot = try XCTUnwrap(
            cjkNavState.selectableSlots.first(where: { $0.kind.itemDescriptor?.title == "NextAI Translator" })
        )
        let shortcutNum = try XCTUnwrap(cjkSlot.shortcutNumber)
        let outcome = coordinator.popupController.dispatchKeyCommand(.number(shortcutNum))
        if case .triggerAction(let triggeredDescriptor) = outcome {
            XCTAssertEqual(triggeredDescriptor.title, "NextAI Translator")
        } else {
            XCTFail("Expected .triggerAction for NextAI Translator, got \(outcome)")
        }

        let keyDeadline = Date(timeIntervalSinceNow: 2.0)
        while recordingRunner.shellCalls.count < 2 && Date() < keyDeadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }

        XCTAssertEqual(recordingRunner.shellCalls.count, 2)
        XCTAssertEqual(recordingRunner.shellCalls.last?.environment["POPCLIP_TEXT"], "划词翻译")
        XCTAssertFalse(coordinator.popupController.isVisible)
    }

    func testCursorCapturedBeforeSlowBrowserTabQueryAndPopupSelfClickSuppressed() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bundledExtsDir = repoRoot.appendingPathComponent("Resources/Extensions", isDirectory: true)

        let suite = "com.bobclip.integration.nextai.cursororder.\(UUID().uuidString)"
        let stubCursor = StubCursorDetector(category: .iBeam)
        let stubAX = StubAccessibilityInspector()
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: "epiphany",
            selectionBounds: ScreenRect(x: 260, y: 320, width: 72, height: 20),
            axRole: "AXStaticText",
            capabilities: AccessibilityCapabilities(canCopy: true)
        ))

        // While the async browser AppleScript query is in flight, mutate the cursor to .resize
        // (a non-text cursor that PolicyPipeline would reject if cursor were read AFTER the await).
        let slowBrowser = MutatingSlowBrowserIntegration {
            stubCursor.setCategory(.resize)
        }
        let grabEngine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            accessibility: stubAX,
            keyPoster: StubKeyEventPoster()
        )
        let recordingRunner = RecordingScriptRunner()

        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            scriptRunner: recordingRunner,
            browserIntegration: slowBrowser,
            cursorDetector: stubCursor,
            selectionGrabber: grabEngine,
            bundledExtensionsDirectory: bundledExtsDir
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()
        defer {
            coordinator.popupController.dismiss()
            Task { await coordinator.stop() }
        }

        // 1. Trigger in Safari: cursor was .iBeam on mouseUp, then turned to .resize during browser AppleScript query.
        // Because captureEnvironmentContext captures cursor synchronously BEFORE awaiting queryActiveTab,
        // the trigger MUST succeed and present NextAI Translator.
        await coordinator.handleTriggerEvent(SelectionTriggerEvent(
            kind: .multiClick,
            location: ScreenPoint(x: 296, y: 330),
            clickCount: 2,
            bundleIdentifier: "com.apple.Safari"
        ))
        XCTAssertEqual(coordinator.lastSelectionContext?.text, "epiphany")
        XCTAssertEqual(coordinator.lastSelectionContext?.environment.cursorCategory, .iBeam)
        XCTAssertTrue(coordinator.popupController.isVisible)

        let panelFrame = try XCTUnwrap(coordinator.popupController.panelFrame)

        // 2. Simulate holding or slightly dragging while clicking a button inside BobClip's visible
        // non-activating popup panel (frontmostApplication is still Safari). This must NOT re-grab
        // or overwrite lastSelectionContext.
        stubCursor.setCategory(.iBeam)
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: "spurious-regrab",
            axRole: "AXStaticText",
            capabilities: AccessibilityCapabilities(canCopy: true)
        ))
        let insidePopupPoint = ScreenPoint(x: Double(panelFrame.midX), y: Double(panelFrame.midY))
        await coordinator.handleTriggerEvent(SelectionTriggerEvent(
            kind: .hold,
            location: insidePopupPoint,
            bundleIdentifier: "com.apple.Safari"
        ))
        await coordinator.handleTriggerEvent(SelectionTriggerEvent(
            kind: .drag,
            location: insidePopupPoint,
            bundleIdentifier: "com.apple.Safari"
        ))
        XCTAssertEqual(coordinator.lastSelectionContext?.text, "epiphany")
        XCTAssertTrue(coordinator.popupController.isVisible)
    }

    func testEventMonitorRestartsWhenAccessibilityPermissionTransitionsToTrusted() async throws {
        let suite = "com.bobclip.integration.axrestart.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.useOutOfProcessEventMonitor = false

        let countingBackend = CountingInputEventBackend()
        let eventMonitor = EventMonitorService(
            defaultsStore: defaultsStore,
            inProcessBackendFactory: { countingBackend }
        )

        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        let trustBox = TrustFlagBox(false)
        let recordingPresenter = RecordingSettingsPresenter()

        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            eventMonitor: eventMonitor,
            settingsPresenter: recordingPresenter,
            accessibilityTrustProvider: { trustBox.get() },
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )

        await coordinator.start()
        defer {
            Task { await coordinator.stop() }
        }
        XCTAssertEqual(countingBackend.startCount, 1)
        XCTAssertEqual(countingBackend.stopCount, 0)

        // Transitioning Accessibility trust from false -> true must restart EventMonitorService
        // so it can upgrade from NSEvent fallback to CGEventTap without relaunching BobClip.
        trustBox.set(true)
        coordinator.reconcileAccessibilityTrust()
        let deadline = Date(timeIntervalSinceNow: 2.0)
        while countingBackend.startCount < 2 && Date() < deadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }

        XCTAssertEqual(countingBackend.stopCount, 1)
        XCTAssertEqual(countingBackend.startCount, 2)
        XCTAssertTrue(coordinator.isAccessibilityTrusted)
        XCTAssertEqual(recordingPresenter.lastAccessibilityStatus?.isTrusted, true)
    }

    func testNextAITranslatorWordSelectionInChromiumAndElectronAppsWithEnhancedAX() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bundledExtsDir = repoRoot.appendingPathComponent("Resources/Extensions", isDirectory: true)

        let suite = "com.bobclip.integration.nextai.chromium_electron.\(UUID().uuidString)"
        let stubCursor = StubCursorDetector(category: .arrow)
        let chromiumElectronInspector = ChromiumElectronAXSimulator()
        let grabEngine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            accessibility: chromiumElectronInspector,
            keyPoster: StubKeyEventPoster()
        )
        let recordingRunner = RecordingScriptRunner()

        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            scriptRunner: recordingRunner,
            browserIntegration: StubBrowserIntegration(),
            cursorDetector: stubCursor,
            selectionGrabber: grabEngine,
            bundledExtensionsDirectory: bundledExtsDir
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()
        defer {
            coordinator.popupController.dismiss()
            Task { await coordinator.stop() }
        }

        // Verify Chromium (Chrome) and Electron (VS Code, Cursor, Slack) word selection end-to-end:
        // initial AXSelectedText is nil -> activation enables AXManualAccessibility or AXEnhancedUserInterface ->
        // NextAI Translator appears in popup and receives exact selection text in environment.
        let scenarios: [(bundleID: String, cursor: CursorCategory, word: String, supportsManual: Bool, expectedAttr: String)] = [
            ("com.google.Chrome", .pointingHand, "serendipity", false, "AXEnhancedUserInterface"),
            ("com.microsoft.VSCode", .arrow, "refactor", true, "AXManualAccessibility"),
            ("com.todesktop.230313mzl4w4u92", .arrow, "autocomplete", true, "AXManualAccessibility"),
            ("com.tinyspeck.slackmacgap", .pointingHand, "划词翻译", true, "AXManualAccessibility")
        ]

        for scenario in scenarios {
            stubCursor.setCategory(scenario.cursor)
            chromiumElectronInspector.configure(
                wordAfterActivation: scenario.word,
                supportsManualAccessibility: scenario.supportsManual
            )

            await coordinator.handleTriggerEvent(SelectionTriggerEvent(
                kind: .multiClick,
                location: ScreenPoint(x: 320, y: 400),
                clickCount: 2,
                bundleIdentifier: scenario.bundleID
            ))

            let grabbed = try XCTUnwrap(
                coordinator.lastSelectionContext,
                "Expected word selection capture for \(scenario.bundleID)"
            )
            XCTAssertEqual(grabbed.text, scenario.word, scenario.bundleID)
            XCTAssertEqual(grabbed.grabStrategy, .accessibility, scenario.bundleID)
            XCTAssertEqual(chromiumElectronInspector.lastActivatedAttribute, scenario.expectedAttr, scenario.bundleID)

            let descriptors = await coordinator.buildPopupDescriptors(for: grabbed)
            let nextAIDesc = try XCTUnwrap(
                descriptors.first(where: { $0.title == "NextAI Translator" }),
                "NextAI Translator missing in popup for \(scenario.bundleID)"
            )
            let exec = try await coordinator.executeDescriptor(id: nextAIDesc.id, context: grabbed)
            XCTAssertEqual(exec?.succeeded, true, scenario.bundleID)
            XCTAssertEqual(recordingRunner.shellCalls.last?.environment["POPCLIP_TEXT"], scenario.word, scenario.bundleID)
        }
    }

    func testChromeWordSelectionDoesNotBlockOnHangingBrowserAppleScriptAndRespectsWebsiteRules() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bundledExtsDir = repoRoot.appendingPathComponent("Resources/Extensions", isDirectory: true)

        // 1. Without website rules, a hanging Chrome AppleScript query (simulating unapproved Automation)
        // must NOT block showing the popup bar for a selected word.
        do {
            let suite = "com.bobclip.integration.chrome.hangingas.\(UUID().uuidString)"
            let stubCursor = StubCursorDetector(category: .pointingHand)
            let stubAX = StubAccessibilityInspector()
            stubAX.setProbeResult(AccessibilityProbeResult(
                selectedText: "ubiquitous",
                selectionBounds: ScreenRect(x: 300, y: 420, width: 80, height: 20),
                axRole: "AXWebArea",
                capabilities: AccessibilityCapabilities(canCopy: true)
            ))
            let grabEngine = SelectionGrabEngine(
                pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
                accessibility: stubAX,
                keyPoster: StubKeyEventPoster()
            )
            let hangingBrowser = ConfigurableDelayBrowserIntegration(
                delaySeconds: 3.0,
                urlString: "https://example.com/hanging"
            )

            let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
                suiteName: suite,
                scriptRunner: RecordingScriptRunner(),
                browserIntegration: hangingBrowser,
                cursorDetector: stubCursor,
                selectionGrabber: grabEngine,
                bundledExtensionsDirectory: bundledExtsDir
            )
            defer { userDefaults.removePersistentDomain(forName: suite) }

            await coordinator.start()
            defer {
                coordinator.popupController.dismiss()
                Task { await coordinator.stop() }
            }

            let start = CFAbsoluteTimeGetCurrent()
            await coordinator.handleTriggerEvent(SelectionTriggerEvent(
                kind: .multiClick,
                location: ScreenPoint(x: 340, y: 430),
                clickCount: 2,
                bundleIdentifier: "com.google.Chrome"
            ))
            let elapsed = CFAbsoluteTimeGetCurrent() - start

            XCTAssertLessThan(elapsed, 1.2, "Chrome selection must not stall for the full 3s hanging AppleScript")
            XCTAssertEqual(coordinator.lastSelectionContext?.text, "ubiquitous")
            XCTAssertTrue(coordinator.popupController.isVisible)
        }

        // 2. When an enabled WebsiteRule excludes the active Chrome URL, BobClip MUST still await
        // browser URL detection and suppress the popup bar.
        do {
            let suite = "com.bobclip.integration.chrome.websiterule.\(UUID().uuidString)"
            let stubCursor = StubCursorDetector(category: .iBeam)
            let stubAX = StubAccessibilityInspector()
            stubAX.setProbeResult(AccessibilityProbeResult(
                selectedText: "secretword",
                selectionBounds: ScreenRect(x: 300, y: 420, width: 80, height: 20),
                axRole: "AXWebArea",
                capabilities: AccessibilityCapabilities(canCopy: true)
            ))
            let grabEngine = SelectionGrabEngine(
                pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
                accessibility: stubAX,
                keyPoster: StubKeyEventPoster()
            )
            let fastBlockedBrowser = ConfigurableDelayBrowserIntegration(
                delaySeconds: 0.02,
                urlString: "https://app.blocked.example.com/doc"
            )

            let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
                suiteName: suite,
                scriptRunner: RecordingScriptRunner(),
                browserIntegration: fastBlockedBrowser,
                cursorDetector: stubCursor,
                selectionGrabber: grabEngine,
                bundledExtensionsDirectory: bundledExtsDir
            )
            defer { userDefaults.removePersistentDomain(forName: suite) }

            try await coordinator.persistenceStore.saveWebsiteRules([
                WebsiteRule(pattern: "*.blocked.example.com", mode: .exclude, isEnabled: true)
            ])

            await coordinator.start()
            defer {
                coordinator.popupController.dismiss()
                Task { await coordinator.stop() }
            }

            await coordinator.handleTriggerEvent(SelectionTriggerEvent(
                kind: .multiClick,
                location: ScreenPoint(x: 340, y: 430),
                clickCount: 2,
                bundleIdentifier: "com.google.Chrome"
            ))

            XCTAssertNil(coordinator.lastSelectionContext)
            XCTAssertFalse(coordinator.popupController.isVisible)
        }
    }

    func testNewerChromeSelectionCancelsStaleInFlightGrabAndPopupShiftClickSuppressed() async throws {
        let suite = "com.bobclip.integration.chrome.cancel.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.useOutOfProcessEventMonitor = false
        defaultsStore.enableBrowserURLDetection = false

        let grabber = CancellableScriptedGrabber()
        let stubCursor = StubCursorDetector(category: .iBeam)
        let stubBackend = CountingInputEventBackend()
        let eventMonitor = EventMonitorService(
            defaultsStore: defaultsStore,
            inProcessBackendFactory: { stubBackend }
        )

        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            cursorDetector: stubCursor,
            selectionGrabber: grabber,
            eventMonitor: eventMonitor,
            settingsPresenter: RecordingSettingsPresenter(),
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )

        await coordinator.start()
        defer {
            coordinator.popupController.dismiss()
            Task { await coordinator.stop() }
        }

        // First trigger stalls for 2.0s; 30ms later a fresh Chrome word double-click arrives and
        // MUST cancel the stale grab and immediately display the newer word.
        let start = CFAbsoluteTimeGetCurrent()
        eventMonitor.injectSyntheticTrigger(
            kind: .hold,
            location: ScreenPoint(x: 200, y: 200),
            bundleIdentifier: "com.google.Chrome"
        )
        try await Task.sleep(nanoseconds: 30_000_000)
        eventMonitor.injectSyntheticTrigger(
            kind: .multiClick,
            location: ScreenPoint(x: 340, y: 420),
            bundleIdentifier: "com.google.Chrome"
        )

        let deadline = Date(timeIntervalSinceNow: 1.5)
        while (coordinator.lastSelectionContext?.text != "fresh-word" || !coordinator.popupController.isVisible) && Date() < deadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertEqual(coordinator.lastSelectionContext?.text, "fresh-word")
        XCTAssertTrue(coordinator.popupController.isVisible)
        XCTAssertLessThan(elapsed, 1.0, "Fresh Chrome word selection must cancel stale in-flight grab rather than waiting 2s")
        XCTAssertTrue(grabber.firstGrabWasCancelled, "Stale first grab's CancellationToken must be cancelled")

        // Shift-clicking or double-clicking a button inside the visible popup panel must NOT re-grab.
        let panelFrame = try XCTUnwrap(coordinator.popupController.panelFrame)
        let insidePopup = ScreenPoint(x: Double(panelFrame.midX), y: Double(panelFrame.midY))
        await coordinator.handleTriggerEvent(SelectionTriggerEvent(
            kind: .shiftClick,
            location: insidePopup,
            modifiers: [.shift],
            bundleIdentifier: "com.google.Chrome"
        ))
        await coordinator.handleTriggerEvent(SelectionTriggerEvent(
            kind: .multiClick,
            location: insidePopup,
            clickCount: 2,
            bundleIdentifier: "com.google.Chrome"
        ))
        XCTAssertEqual(coordinator.lastSelectionContext?.text, "fresh-word")
    }

    func testBidirectionalAccessibilityTrustRecoveryAndDegradedCaptureUpgrade() async throws {
        let suite = "com.bobclip.integration.axbidirectional.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.useOutOfProcessEventMonitor = false

        let trustBox = TrustFlagBox(true)
        let backend = ModeSwitchableCountingBackend(modesOnStart: [.nsEventMonitor, .cgEventTap, .nsEventMonitor, .cgEventTap])
        let eventMonitor = EventMonitorService(
            defaultsStore: defaultsStore,
            inProcessBackendFactory: { backend }
        )

        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        let recordingPresenter = RecordingSettingsPresenter()

        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            eventMonitor: eventMonitor,
            settingsPresenter: recordingPresenter,
            accessibilityTrustProvider: { trustBox.get() },
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )

        await coordinator.start()
        defer { Task { await coordinator.stop() } }

        XCTAssertEqual(backend.startCount, 1)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .nsEventMonitor)

        // Case 1: Already trusted (isAccessibilityTrusted == true) but capture mode is degraded (.nsEventMonitor).
        // `reconcileAccessibilityTrust()` MUST upgrade to `.cgEventTap` instead of spinning forever.
        coordinator.reconcileAccessibilityTrust()
        let upgradeDeadline = Date(timeIntervalSinceNow: 2.0)
        while backend.startCount < 2 && Date() < upgradeDeadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertEqual(backend.startCount, 2)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .cgEventTap)

        // Case 2: User toggles Accessibility OFF then back ON (`true -> false -> true`).
        // Bidirectional sync must set isAccessibilityTrusted=false, downgrade event monitor immediately,
        // and then restart/upgrade on re-grant.
        trustBox.set(false)
        coordinator.reconcileAccessibilityTrust()
        let revokeDeadline = Date(timeIntervalSinceNow: 2.0)
        while (backend.startCount < 3 || eventMonitor.activeCaptureMode != .nsEventMonitor) && Date() < revokeDeadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertFalse(coordinator.isAccessibilityTrusted)
        XCTAssertEqual(recordingPresenter.lastAccessibilityStatus?.isTrusted, false)
        XCTAssertEqual(backend.startCount, 3)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .nsEventMonitor)

        trustBox.set(true)
        coordinator.reconcileAccessibilityTrust()
        let regrantDeadline = Date(timeIntervalSinceNow: 2.0)
        while (backend.startCount < 4 || eventMonitor.activeCaptureMode != .cgEventTap) && Date() < regrantDeadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertTrue(coordinator.isAccessibilityTrusted)
        XCTAssertEqual(recordingPresenter.lastAccessibilityStatus?.isTrusted, true)
        XCTAssertEqual(backend.startCount, 4)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .cgEventTap)
    }

    func testAccessibilityGrantRetriesUntilWindowServerAllowsCGEventTapAndRefreshTriggersReconcile() async throws {
        // Scenario 1: Grant transitions false -> true while WindowServer TCC propagation lags
        // across the first 2 restart attempts before allowing `.cgEventTap`.
        let suite = "com.bobclip.integration.axretry.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.useOutOfProcessEventMonitor = false

        let trustBox = TrustFlagBox(false)
        let backend = ModeSwitchableCountingBackend(modesOnStart: [
            .nsEventMonitor, // initial launch (untrusted)
            .nsEventMonitor, // retry attempt 1 (WindowServer still propagating TCC)
            .nsEventMonitor, // retry attempt 2 (WindowServer still propagating TCC)
            .cgEventTap      // retry attempt 3 (WindowServer propagated -> upgraded without restart)
        ])
        let eventMonitor = EventMonitorService(
            defaultsStore: defaultsStore,
            inProcessBackendFactory: { backend }
        )

        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        let recordingPresenter = RecordingSettingsPresenter()

        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            eventMonitor: eventMonitor,
            settingsPresenter: recordingPresenter,
            accessibilityTrustProvider: { trustBox.get() },
            accessibilityUpgradeRetryDelaysNanoseconds: [10_000_000, 10_000_000, 10_000_000],
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )

        await coordinator.start()
        defer { Task { await coordinator.stop() } }

        XCTAssertEqual(backend.startCount, 1)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .nsEventMonitor)

        // User enables Accessibility in System Settings; no BobClip restart required.
        trustBox.set(true)
        coordinator.reconcileAccessibilityTrust()

        let retryDeadline = Date(timeIntervalSinceNow: 2.0)
        while (backend.startCount < 4 || eventMonitor.activeCaptureMode != .cgEventTap) && Date() < retryDeadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertEqual(backend.startCount, 4)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .cgEventTap)
        XCTAssertTrue(coordinator.isAccessibilityTrusted)

        // Scenario 2: Clicking "Refresh" when already marked trusted but degraded (.nsEventMonitor)
        // sends `.refreshAccessibility` over IPC -> immediate upgrade to `.cgEventTap`.
        let suite2 = "com.bobclip.integration.axrefresh.\(UUID().uuidString)"
        let ud2 = try XCTUnwrap(UserDefaults(suiteName: suite2))
        defer { ud2.removePersistentDomain(forName: suite2) }
        let ds2 = DefaultsStore(defaults: ud2)
        ds2.useOutOfProcessEventMonitor = false
        let backend2 = ModeSwitchableCountingBackend(modesOnStart: [.nsEventMonitor, .cgEventTap])
        let em2 = EventMonitorService(defaultsStore: ds2, inProcessBackendFactory: { backend2 })
        let stack2 = try CoreDataStack(mode: .inMemory, defaults: ds2)
        let persistence2 = CoreDataPersistenceStore(stack: stack2)
        let presenter2 = RecordingSettingsPresenter()
        let coordinator2 = try AppCoordinator(
            defaultsStore: ds2,
            userDefaults: ud2,
            persistenceStore: persistence2,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            eventMonitor: em2,
            settingsPresenter: presenter2,
            accessibilityTrustProvider: { true },
            accessibilityUpgradeRetryDelaysNanoseconds: [10_000_000],
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )
        await coordinator2.start()
        defer { Task { await coordinator2.stop() } }

        XCTAssertEqual(backend2.startCount, 1)
        XCTAssertEqual(em2.activeCaptureMode, .nsEventMonitor)
        presenter2.simulateClientMessage(.refreshAccessibility(requestID: UUID()))

        let refreshDeadline = Date(timeIntervalSinceNow: 2.0)
        while backend2.startCount < 2 && Date() < refreshDeadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertEqual(backend2.startCount, 2)
        XCTAssertEqual(em2.activeCaptureMode, .cgEventTap)
    }

    func testStatusItemCustomMenuBarIconTemplateAndEnabledDisabledParity() throws {
        let enabledImage = StatusItemController.makeMenuBarIcon(enabled: true)
        let disabledImage = StatusItemController.makeMenuBarIcon(enabled: false)

        XCTAssertEqual(enabledImage.size, NSSize(width: 18, height: 18))
        XCTAssertEqual(disabledImage.size, NSSize(width: 18, height: 18))
        XCTAssertTrue(enabledImage.isTemplate)
        XCTAssertTrue(disabledImage.isTemplate)
        XCTAssertEqual(enabledImage.accessibilityDescription, "BobClip")

        func rasterize(_ image: NSImage) throws -> (upperAlphaCount: Int, lowerAlphaCount: Int, bytes: [UInt8]) {
            let width = 36
            let height = 36
            let rep = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: width,
                    pixelsHigh: height,
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: width * 4,
                    bitsPerPixel: 32
                )
            )
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let ctx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
            NSGraphicsContext.current = ctx
            image.draw(
                in: NSRect(x: 0, y: 0, width: width, height: height),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
            let dataPtr = try XCTUnwrap(rep.bitmapData)
            let buffer = Array(UnsafeBufferPointer(start: dataPtr, count: width * height * 4))

            var upper = 0
            var lower = 0
            for y in 0..<height {
                for x in 0..<width {
                    let alpha = buffer[(y * width + x) * 4 + 3]
                    if alpha > 20 {
                        // NSBitmapImageRep row 0 is top of image (bubble region); rows >= 22 are bottom selection + I-beam region.
                        if y < 20 {
                            upper += 1
                        } else if y >= 22 {
                            lower += 1
                        }
                    }
                }
            }
            return (upper, lower, buffer)
        }

        let enabledRaster = try rasterize(enabledImage)
        let disabledRaster = try rasterize(disabledImage)

        XCTAssertGreaterThan(enabledRaster.upperAlphaCount, 120)
        XCTAssertGreaterThan(enabledRaster.lowerAlphaCount, 40)
        XCTAssertGreaterThan(disabledRaster.upperAlphaCount, 40)
        XCTAssertGreaterThan(disabledRaster.lowerAlphaCount, 40)
        XCTAssertNotEqual(enabledRaster.bytes, disabledRaster.bytes)
    }

    func testLaunchDirectlyOpensSystemSettingsWhenUnauthorizedAndSkipsAlert() async throws {
        let suite = "com.bobclip.integration.axlaunch.\(UUID().uuidString)"
        let sharedDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { sharedDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: sharedDefaults)
        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)

        let trustBox = TrustFlagBox(false)
        let counter = AccessibilityPromptCounters()
        let presenter = RecordingSettingsPresenter()

        // 1. First unauthorized cold launch -> skips native macOS alert and opens System Settings directly.
        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: sharedDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            settingsPresenter: presenter,
            accessibilityTrustProvider: { trustBox.get() },
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: false,
            checkAccessibilityOnLaunch: true,
            accessibilitySettingsOpener: { counter.incrementOpenSettings() }
        )

        await coordinator.start()
        XCTAssertEqual(counter.openSettingsCount, 1)
        XCTAssertFalse(coordinator.isAccessibilityTrusted)

        // Calling start() again or reconciling while still unauthorized must not re-open System Settings.
        await coordinator.start()
        coordinator.reconcileAccessibilityTrust()
        XCTAssertEqual(counter.openSettingsCount, 1)

        // 2. Reopening while already running shows BobClip Settings instead of System Settings.
        let delegate = BobClipAppDelegate()
        delegate.handleReopen(using: coordinator)
        XCTAssertEqual(presenter.showSettingsPanes.count, 1)
        XCTAssertEqual(counter.openSettingsCount, 1)
        await coordinator.stop()

        // 3. Subsequent unauthorized cold launch -> opens System Settings directly again.
        let secondCoordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: sharedDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            settingsPresenter: RecordingSettingsPresenter(),
            accessibilityTrustProvider: { trustBox.get() },
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: false,
            checkAccessibilityOnLaunch: true,
            accessibilitySettingsOpener: { counter.incrementOpenSettings() }
        )
        await secondCoordinator.start()
        XCTAssertEqual(counter.openSettingsCount, 2)
        XCTAssertFalse(secondCoordinator.isAccessibilityTrusted)
        await secondCoordinator.stop()

        // 4. Authorized cold launch -> does NOT open System Settings.
        let suite2 = "com.bobclip.integration.axlaunch.trusted.\(UUID().uuidString)"
        let sharedDefaults2 = try XCTUnwrap(UserDefaults(suiteName: suite2))
        defer { sharedDefaults2.removePersistentDomain(forName: suite2) }
        let defaultsStore2 = DefaultsStore(defaults: sharedDefaults2)
        let stack2 = try CoreDataStack(mode: .inMemory, defaults: defaultsStore2)
        let persistence2 = CoreDataPersistenceStore(stack: stack2)
        let counter2 = AccessibilityPromptCounters()

        let thirdCoordinator = try AppCoordinator(
            defaultsStore: defaultsStore2,
            userDefaults: sharedDefaults2,
            persistenceStore: persistence2,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            settingsPresenter: RecordingSettingsPresenter(),
            accessibilityTrustProvider: { true },
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: false,
            checkAccessibilityOnLaunch: true,
            accessibilitySettingsOpener: { counter2.incrementOpenSettings() }
        )
        await thirdCoordinator.start()
        XCTAssertEqual(counter2.openSettingsCount, 0)
        XCTAssertTrue(thirdCoordinator.isAccessibilityTrusted)
        await thirdCoordinator.stop()
    }

    func testAccessibilityDistributedNotificationDelayedTCCCommitAndAppActivationRefresh() async throws {
        // Scenario 1: `com.apple.accessibility.api` fires BEFORE macOS finishes committing TCC.db
        // (`t=0` still returns false, then flips to true before the follow-up check).
        // The follow-up check must immediately update trust state and upgrade to `.cgEventTap`
        // without waiting for the 1.5s polling loop.
        let suite = "com.bobclip.integration.axdelayed.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.useOutOfProcessEventMonitor = false

        let trustBox = TrustFlagBox(false)
        let backend = ModeSwitchableCountingBackend(modesOnStart: [.nsEventMonitor, .cgEventTap])
        let eventMonitor = EventMonitorService(
            defaultsStore: defaultsStore,
            inProcessBackendFactory: { backend }
        )
        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        let presenter = RecordingSettingsPresenter()

        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            eventMonitor: eventMonitor,
            settingsPresenter: presenter,
            accessibilityTrustProvider: { trustBox.get() },
            accessibilityUpgradeRetryDelaysNanoseconds: [10_000_000],
            accessibilityNotificationFollowUpDelaysNanoseconds: [40_000_000, 80_000_000],
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )
        await coordinator.start()
        defer { Task { await coordinator.stop() } }

        XCTAssertFalse(coordinator.isAccessibilityTrusted)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .nsEventMonitor)

        // Trigger system Accessibility notification while trustBox is still false (simulating TCC commit lag).
        let startedAt = CFAbsoluteTimeGetCurrent()
        coordinator.handleAccessibilitySystemNotification()
        XCTAssertFalse(coordinator.isAccessibilityTrusted)
        try await Task.sleep(nanoseconds: 15_000_000)
        trustBox.set(true)

        let delayedDeadline = Date(timeIntervalSinceNow: 1.0)
        while (!coordinator.isAccessibilityTrusted || eventMonitor.activeCaptureMode != .cgEventTap)
            && Date() < delayedDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - startedAt
        XCTAssertTrue(coordinator.isAccessibilityTrusted)
        XCTAssertEqual(presenter.lastAccessibilityStatus?.isTrusted, true)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .cgEventTap)
        XCTAssertLessThan(elapsed, 0.9, "Delayed follow-up should reconcile well before the 1.5s poll loop")

        // Scenario 2: Returning to BobClip from System Settings (`NSApplication.didBecomeActiveNotification`)
        // reconciles Accessibility trust immediately even when event monitor is not running.
        let suite2 = "com.bobclip.integration.axactive.\(UUID().uuidString)"
        let ud2 = try XCTUnwrap(UserDefaults(suiteName: suite2))
        defer { ud2.removePersistentDomain(forName: suite2) }
        let ds2 = DefaultsStore(defaults: ud2)
        let stack2 = try CoreDataStack(mode: .inMemory, defaults: ds2)
        let persistence2 = CoreDataPersistenceStore(stack: stack2)
        let trustBox2 = TrustFlagBox(false)

        let coordinator2 = try AppCoordinator(
            defaultsStore: ds2,
            userDefaults: ud2,
            persistenceStore: persistence2,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            settingsPresenter: RecordingSettingsPresenter(),
            accessibilityTrustProvider: { trustBox2.get() },
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: false,
            checkAccessibilityOnLaunch: false
        )
        await coordinator2.start()
        XCTAssertFalse(coordinator2.isAccessibilityTrusted)

        trustBox2.set(true)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        let activeDeadline = Date(timeIntervalSinceNow: 1.0)
        while !coordinator2.isAccessibilityTrusted && Date() < activeDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(coordinator2.isAccessibilityTrusted)

        // Stopping cleans up observers so subsequent activation does not mutate stopped coordinator.
        await coordinator2.stop()
        trustBox2.set(false)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(coordinator2.isAccessibilityTrusted)
    }

    func testRefreshAccessibilityStatusFalseToTrueUpgradesEventMonitorOnlyOnce() async throws {
        let suite = "com.bobclip.integration.axrefreshonce.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.useOutOfProcessEventMonitor = false

        let trustBox = TrustFlagBox(false)
        let backend = ModeSwitchableCountingBackend(modesOnStart: [.nsEventMonitor, .cgEventTap, .cgEventTap])
        let eventMonitor = EventMonitorService(
            defaultsStore: defaultsStore,
            inProcessBackendFactory: { backend }
        )
        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        let presenter = RecordingSettingsPresenter()

        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            eventMonitor: eventMonitor,
            settingsPresenter: presenter,
            accessibilityTrustProvider: { trustBox.get() },
            accessibilityUpgradeRetryDelaysNanoseconds: [10_000_000],
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )
        await coordinator.start()
        defer { Task { await coordinator.stop() } }

        XCTAssertEqual(backend.startCount, 1)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .nsEventMonitor)

        // Transition false -> true via Settings IPC refresh request
        // (same path as clicking Refresh or returning to Settings window).
        trustBox.set(true)
        presenter.simulateClientMessage(.refreshAccessibility(requestID: UUID()))

        let deadline = Date(timeIntervalSinceNow: 1.0)
        while eventMonitor.activeCaptureMode != .cgEventTap && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        // Wait briefly to confirm no duplicate restart task fires after upgrade completes.
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertTrue(coordinator.isAccessibilityTrusted)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .cgEventTap)
        XCTAssertEqual(backend.startCount, 2, "Should restart event monitor exactly once on false->true refresh")
    }

    func testRevokingAccessibilityWhileSettingsOpenCancelsUpgradeDismissesPopupAndDowngradesMonitor() async throws {
        // Scenario 1: Settings open, popup visible, .cgEventTap active -> revoking permission
        // via handleAccessibilitySystemNotification() immediately dismisses popup and downgrades monitor.
        let suite = "com.bobclip.integration.axrevoke.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.useOutOfProcessEventMonitor = false

        let trustBox = TrustFlagBox(true)
        let backend = ModeSwitchableCountingBackend(modesOnStart: [
            .cgEventTap,     // initial trusted start
            .nsEventMonitor  // downgraded unprivileged fallback after revocation
        ])
        let eventMonitor = EventMonitorService(
            defaultsStore: defaultsStore,
            inProcessBackendFactory: { backend }
        )
        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        let presenter = RecordingSettingsPresenter()

        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            eventMonitor: eventMonitor,
            settingsPresenter: presenter,
            accessibilityTrustProvider: { trustBox.get() },
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )
        await coordinator.start()
        defer {
            coordinator.popupController.dismiss()
            Task { await coordinator.stop() }
        }

        coordinator.showSettings(pane: "General")
        await coordinator.triggerAppear(overrideText: "revoke test")
        XCTAssertEqual(presenter.showSettingsPanes, ["General"])
        XCTAssertTrue(coordinator.popupController.isVisible)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .cgEventTap)

        trustBox.set(false)
        coordinator.handleAccessibilitySystemNotification()

        let downgradeDeadline = Date(timeIntervalSinceNow: 1.5)
        while (eventMonitor.activeCaptureMode != .nsEventMonitor || coordinator.isAccessibilityTrusted)
            && Date() < downgradeDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(coordinator.popupController.isVisible)
        XCTAssertFalse(coordinator.isAccessibilityTrusted)
        XCTAssertEqual(presenter.lastAccessibilityStatus?.isTrusted, false)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .nsEventMonitor)
        XCTAssertEqual(backend.startCount, 2)

        // Scenario 2: Revoking mid-upgrade (while restartEventMonitorForAccessibilityUpgrade is waiting
        // between retry attempts) cancels the in-flight upgrade and leaves monitor downgraded in .nsEventMonitor.
        let suite2 = "com.bobclip.integration.axrevokemid.\(UUID().uuidString)"
        let ud2 = try XCTUnwrap(UserDefaults(suiteName: suite2))
        defer { ud2.removePersistentDomain(forName: suite2) }
        let ds2 = DefaultsStore(defaults: ud2)
        ds2.useOutOfProcessEventMonitor = false

        let trustBox2 = TrustFlagBox(false)
        let backend2 = ModeSwitchableCountingBackend { startIndex in
            // Only grant cgEventTap if still trusted on attempt 2+ (`startIndex >= 2`).
            if trustBox2.get() && startIndex >= 2 {
                return .cgEventTap
            }
            return .nsEventMonitor
        }
        let em2 = EventMonitorService(defaultsStore: ds2, inProcessBackendFactory: { backend2 })
        let stack2 = try CoreDataStack(mode: .inMemory, defaults: ds2)
        let persistence2 = CoreDataPersistenceStore(stack: stack2)

        let coordinator2 = try AppCoordinator(
            defaultsStore: ds2,
            userDefaults: ud2,
            persistenceStore: persistence2,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            eventMonitor: em2,
            settingsPresenter: RecordingSettingsPresenter(),
            accessibilityTrustProvider: { trustBox2.get() },
            accessibilityUpgradeRetryDelaysNanoseconds: [200_000_000, 200_000_000],
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )
        await coordinator2.start()
        defer { Task { await coordinator2.stop() } }

        trustBox2.set(true)
        coordinator2.reconcileAccessibilityTrust()
        // Wait for attempt 1 inside the upgrade loop, then revoke while retry 2 is sleeping.
        let attemptDeadline = Date(timeIntervalSinceNow: 1.0)
        while backend2.startCount < 2 && Date() < attemptDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(backend2.startCount, 2)

        trustBox2.set(false)
        coordinator2.reconcileAccessibilityTrust()
        let finishDeadline = Date(timeIntervalSinceNow: 1.0)
        while backend2.startCount < 3 && Date() < finishDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 250_000_000)

        XCTAssertFalse(coordinator2.isAccessibilityTrusted)
        XCTAssertEqual(em2.activeCaptureMode, .nsEventMonitor)
        XCTAssertEqual(backend2.startCount, 3, "Revoking mid-upgrade must cancel retry 2 and perform exactly one downgrade restart")
    }

    func testNonBlockingNSEventPrivilegedUpgradeAndRevocationCleansUpPopupGlobalKeyboardMonitors() async throws {
        let suite = "com.bobclip.integration.nseventrevoke.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.useOutOfProcessEventMonitor = false

        let trustBox = TrustFlagBox(false)
        let backend = InProcessEventMonitorBackend(
            accessibilityTrustProvider: { trustBox.get() },
            cgTapInstaller: { _ in
                XCTFail("Pure async NSEvent monitor must be preferred without installing CGEventTap")
                return false
            },
            nsMonitorInstaller: { _ in true }
        )
        let eventMonitor = EventMonitorService(
            defaultsStore: defaultsStore,
            inProcessBackendFactory: { backend }
        )
        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)

        let iconRenderer = IconRenderer(userDefaults: userDefaults)
        let popupController = PopupPanelController(
            iconRenderer: iconRenderer,
            accessibilityTrustProvider: { trustBox.get() }
        )
        popupController.privilegedMonitorInstallerOverride = {
            // Use genuine local NSEvent monitor tokens so `NSEvent.removeMonitor` tears them down
            // cleanly without requiring OS TCC permission in headless `xctest`.
            let flags = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { $0 }
            let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { $0 }
            return (flags, key)
        }

        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            eventMonitor: eventMonitor,
            popupController: popupController,
            settingsPresenter: RecordingSettingsPresenter(),
            accessibilityTrustProvider: { trustBox.get() },
            accessibilityUpgradeRetryDelaysNanoseconds: [20_000_000],
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )
        await coordinator.start()
        defer {
            popupController.dismiss()
            Task { await coordinator.stop() }
        }

        // 1. Starts unprivileged in pure NSEvent mode.
        XCTAssertEqual(eventMonitor.activeCaptureMode, .nsEventMonitor)
        XCTAssertFalse(eventMonitor.hasPrivilegedEventAccess)
        XCTAssertFalse(popupController.hasPrivilegedGlobalKeyMonitor)

        // 2. Grant permission -> upgrades to privileged NSEvent (`hasPrivilegedEventAccess == true`)
        // without looping or falling back to CGEventTap, and PopupPanelController installs global key monitors.
        trustBox.set(true)
        coordinator.reconcileAccessibilityTrust()
        let grantDeadline = Date(timeIntervalSinceNow: 1.5)
        while !eventMonitor.hasPrivilegedEventAccess && Date() < grantDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(coordinator.isAccessibilityTrusted)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .nsEventMonitor)
        XCTAssertTrue(eventMonitor.hasPrivilegedEventAccess)

        coordinator.showSettings(pane: "General")
        await coordinator.triggerAppear(overrideText: "nsevent revoke")
        XCTAssertTrue(popupController.isVisible)
        XCTAssertTrue(popupController.hasPrivilegedGlobalKeyMonitor)

        // 3. Revoke permission while Settings & popup are open -> immediately tears down
        // PopupPanelController's global key/flags monitors, dismisses popup, and downgrades EventMonitorService.
        trustBox.set(false)
        coordinator.reconcileAccessibilityTrust()

        XCTAssertFalse(popupController.hasPrivilegedGlobalKeyMonitor)
        XCTAssertFalse(popupController.isVisible)

        let revokeDeadline = Date(timeIntervalSinceNow: 1.5)
        while (eventMonitor.activeCaptureMode != .nsEventMonitor || eventMonitor.hasPrivilegedEventAccess)
            && Date() < revokeDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(coordinator.isAccessibilityTrusted)
        XCTAssertEqual(eventMonitor.activeCaptureMode, .nsEventMonitor)
        XCTAssertFalse(eventMonitor.hasPrivilegedEventAccess)
    }

    func testOutOfBoundsDragInUncataloguedAppRecoversSelectionAndPresentsPopup() async throws {
        final class OutOfBoundsAXInspector: AccessibilityInspecting, @unchecked Sendable {
            func probeFocusedSelection(
                processIdentifier: Int32?,
                timeout: TimeInterval,
                maxDepth: Int,
                maxElementVisits: Int
            ) async -> AccessibilityProbeResult {
                AccessibilityProbeResult()
            }

            func probeFocusedSelection(
                processIdentifier: Int32?,
                bundleIdentifier: String?,
                mouseLocation: ScreenPoint?,
                dragStartLocation: ScreenPoint?,
                timeout: TimeInterval,
                maxDepth: Int,
                maxElementVisits: Int
            ) async -> AccessibilityProbeResult {
                // Simulate mouseUp landing outside the text box on a floating `Quote` button (x=680),
                // while dragStartLocation (x=210) lies inside the selected heading text.
                if let start = dragStartLocation, start.x >= 180, start.x <= 500 {
                    return AccessibilityProbeResult(
                        selectedText: "为什么浏览器和部分编辑器又不拦截箭头光标？",
                        selectionBounds: ScreenRect(x: 180, y: 400, width: 320, height: 24),
                        axRole: "AXWebArea",
                        capabilities: AccessibilityCapabilities(canCopy: true)
                    )
                }
                return AccessibilityProbeResult(
                    selectedText: nil,
                    axRole: "AXButton",
                    capabilities: AccessibilityCapabilities(canCopy: false)
                )
            }

            func triggerEditCopyMenuItem(processIdentifier: Int32?) async -> Bool { false }
        }

        let suite = "com.bobclip.integration.outofbounds.\(UUID().uuidString)"
        // Live cursor at mouseUp has reverted to `.pointingHand` over the app's floating `Quote` button.
        let stubCursor = StubCursorDetector(category: .pointingHand)
        let grabber = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            accessibility: OutOfBoundsAXInspector()
        )
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            cursorDetector: stubCursor,
            selectionGrabber: grabber,
            accessibilityTrustProvider: { true }
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()
        defer {
            Task { await coordinator.stop() }
        }

        let trigger = SelectionTriggerEvent(
            kind: .drag,
            location: ScreenPoint(x: 680, y: 412),
            bundleIdentifier: "com.google.antigravity",
            startLocation: ScreenPoint(x: 210, y: 412),
            initialCursorCategory: .iBeam
        )
        await coordinator.handleTriggerEvent(trigger)

        XCTAssertTrue(coordinator.popupController.isVisible)
        XCTAssertEqual(coordinator.lastSelectionContext?.text, "为什么浏览器和部分编辑器又不拦截箭头光标？")
        XCTAssertEqual(coordinator.lastSelectionContext?.environment.initialCursorCategory, .iBeam)
        XCTAssertEqual(coordinator.lastSelectionContext?.environment.mouseDownLocation, ScreenPoint(x: 210, y: 412))
    }

    func testTripleClickTriggersGrabAndPopupOnlyOnceWithoutIntermediateDoubleClickFlash() async throws {
        final class CountingGrabber: SelectionGrabbing, @unchecked Sendable {
            private let lock = NSLock()
            private var grabs = 0

            var grabCount: Int { lock.withLock { grabs } }

            func grabSelection(
                trigger: TriggerKind,
                preferredStrategies: [GrabStrategy],
                environment: EnvironmentContext,
                cancellation: CancellationToken
            ) async throws -> SelectionContext? {
                _ = preferredStrategies
                try cancellation.throwIfCancelled()
                lock.withLock { grabs += 1 }
                return SelectionContext(
                    text: "Triple-clicked paragraph text",
                    trigger: trigger,
                    grabStrategy: .accessibility,
                    environment: environment,
                    selectionBounds: ScreenRect(x: 80, y: 400, width: 880, height: 22),
                    anchorPoint: environment.mouseLocation,
                    canCopy: true
                )
            }
        }

        let suite = "com.bobclip.integration.tripleclick.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.useOutOfProcessEventMonitor = false
        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        let eventMonitor = EventMonitorService(
            defaultsStore: defaultsStore,
            inProcessBackendFactory: { CountingInputEventBackend() },
            multiClickCoalesceDelayProvider: { 0.08 }
        )
        let countingGrabber = CountingGrabber()
        let stubCursor = StubCursorDetector(category: .iBeam)

        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            cursorDetector: stubCursor,
            selectionGrabber: countingGrabber,
            eventMonitor: eventMonitor,
            iconRenderer: IconRenderer(userDefaults: userDefaults, allowHttpIcons: false),
            statusHUDController: StatusHUDController(),
            accessibilityTrustProvider: { true },
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: true,
            checkAccessibilityOnLaunch: false
        )

        await coordinator.start()
        defer {
            Task { await coordinator.stop() }
        }

        let pt = ScreenPoint(x: 240, y: 410)
        eventMonitor.handleRawInput(.mouseDown(location: pt, timestamp: 10.00, clickCount: 1, modifiers: [], bundleIdentifier: "com.apple.TextEdit", cursorCategory: .iBeam))
        eventMonitor.handleRawInput(.mouseUp(location: pt, timestamp: 10.03, clickCount: 1, modifiers: [], bundleIdentifier: "com.apple.TextEdit"))
        eventMonitor.handleRawInput(.mouseDown(location: pt, timestamp: 10.08, clickCount: 2, modifiers: [], bundleIdentifier: "com.apple.TextEdit", cursorCategory: .iBeam))
        eventMonitor.handleRawInput(.mouseUp(location: pt, timestamp: 10.11, clickCount: 2, modifiers: [], bundleIdentifier: "com.apple.TextEdit"))

        // 25ms later (< 80ms coalesce window), click 3 arrives: popup must not have shown for click 2.
        try await Task.sleep(nanoseconds: 25_000_000)
        XCTAssertEqual(countingGrabber.grabCount, 0)
        XCTAssertFalse(coordinator.popupController.isVisible)

        eventMonitor.handleRawInput(.mouseDown(location: pt, timestamp: 10.135, clickCount: 3, modifiers: [], bundleIdentifier: "com.apple.TextEdit", cursorCategory: .iBeam))
        eventMonitor.handleRawInput(.mouseUp(location: pt, timestamp: 10.165, clickCount: 3, modifiers: [], bundleIdentifier: "com.apple.TextEdit"))

        let deadline = Date(timeIntervalSinceNow: 1.0)
        while !coordinator.popupController.isVisible && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        // Wait past the original click-2 coalesce window to ensure click 2 never fires late.
        try await Task.sleep(nanoseconds: 120_000_000)

        XCTAssertTrue(coordinator.popupController.isVisible)
        XCTAssertEqual(countingGrabber.grabCount, 1, "Triple-click must grab and present popup exactly once")
        XCTAssertEqual(coordinator.lastSelectionContext?.text, "Triple-clicked paragraph text")
        let panelFrame = try XCTUnwrap(coordinator.popupController.panelFrame)
        XCTAssertLessThan(
            abs(panelFrame.midX - CGFloat(pt.x)),
            20,
            "Triple-click popup should follow pointer X (\(pt.x)) rather than jumping to full-line midX (520)"
        )
    }

    func testUnconfiguredSeededBuiltInAndBundledActionsExposeDistinctDefaultIconsInSettings() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bundledExtsDir = repoRoot.appendingPathComponent("Resources/Extensions", isDirectory: true)

        let suite = "com.bobclip.integration.defaulticons.\(UUID().uuidString)"
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            bundledExtensionsDirectory: bundledExtsDir
        )
        defer {
            userDefaults.removePersistentDomain(forName: suite)
        }

        await coordinator.start()
        defer {
            Task { await coordinator.stop() }
        }

        let snapshot = await coordinator.buildHostSnapshot()
        let vm = SettingsViewModel(
            defaultsStore: coordinator.defaultsStore,
            userDefaults: userDefaults,
            iconRenderer: coordinator.iconRenderer,
            isRemoteMode: true
        )
        vm.applyHostSnapshot(snapshot)
        XCTAssertEqual(vm.layoutItems.count, 9, "Expected 8 built-ins + bundled NextAI Translator")

        var builtInSymbols = Set<String>()
        for item in vm.layoutItems {
            XCTAssertNil(item.customIcon, "Freshly seeded \(item.canonical) should keep customIcon nil")
            XCTAssertFalse(vm.hasCustomIconOverride(for: item))

            let effective = try XCTUnwrap(vm.effectiveIcon(for: item), "Missing effectiveIcon for \(item.canonical)")
            if item.canonical.hasPrefix("app.bobclip.builtin.") {
                guard case .symbol(let symbolName, _) = effective else {
                    return XCTFail("Expected SF Symbol default icon for \(item.canonical)")
                }
                XCTAssertNotEqual(symbolName, "sparkles")
                XCTAssertTrue(builtInSymbols.insert(symbolName).inserted, "Duplicate built-in default icon '\(symbolName)'")
            } else {
                // Bundled NextAI Translator should resolve its bundled PNG icon rather than sparkles.
                XCTAssertEqual(effective, .bundle(path: "icon.png"))
            }

            let rendered = vm.renderImmediateItemIcon(for: item, pointSize: 16)
            XCTAssertNotNil(rendered, "Expected synchronous icon render for \(item.canonical)")
        }
        XCTAssertEqual(builtInSymbols.count, 8)
    }

    // MARK: - Out-of-Process Settings UI & SwiftUI Isolation Tests

    func testMainBobClipBinaryDoesNotLinkSwiftUIFramework() throws {
        let binaryURL = try XCTUnwrap(
            locateBuiltExecutable(named: "BobClip"),
            "Expected built BobClip executable next to test bundle or under .build/"
        )

        let process = Process()
        let stdoutPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/otool")
        process.arguments = ["-L", binaryURL.path]
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 0)
        let data = try stdoutPipe.fileHandleForReading.readToEnd() ?? Data()
        let output = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(output.isEmpty)
        XCTAssertFalse(
            output.localizedCaseInsensitiveContains("SwiftUI"),
            "Main BobClip daemon binary must NOT link SwiftUI.framework:\n\(output)"
        )
    }

    func testOutOfProcessSettingsIPCBidirectionalSyncAndDebugConsoleStream() async throws {
        let suite = "com.bobclip.integration.settingsipc.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            userDefaults.removePersistentDomain(forName: suite)
            BobClipL10n.shared.setLanguage(.system)
        }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.appLanguage = .english
        BobClipL10n.shared.setLanguage(.english)

        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        let isolatedLogger = DebugConsoleLogger(capacity: 200)
        isolatedLogger.isPaused = false
        isolatedLogger.log(level: .info, category: "Init", message: "Buffered initial entry")

        let trustBox = TrustFlagBox(false)
        let presenter = OutOfProcessSettingsPresenter(logger: isolatedLogger)
        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            iconRenderer: IconRenderer(userDefaults: userDefaults, allowHttpIcons: false),
            statusHUDController: StatusHUDController(),
            settingsPresenter: presenter,
            logger: isolatedLogger,
            accessibilityTrustProvider: { trustBox.get() },
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: false,
            checkAccessibilityOnLaunch: false
        )

        await coordinator.start()
        let socketPath = try presenter.ensureServerRunning()

        let client = SettingsUnixSocketClient(socketPath: socketPath)
        let remoteDefaultsSuite = "com.bobclip.integration.settingsipc.remote.\(UUID().uuidString)"
        let remoteDefaults = try XCTUnwrap(UserDefaults(suiteName: remoteDefaultsSuite))
        defer {
            client.close()
            remoteDefaults.removePersistentDomain(forName: remoteDefaultsSuite)
            Task { await coordinator.stop() }
        }

        let remoteVM = SettingsViewModel(
            defaultsStore: DefaultsStore(defaults: remoteDefaults),
            userDefaults: remoteDefaults,
            iconRenderer: IconRenderer(userDefaults: remoteDefaults, allowHttpIcons: false),
            isRemoteMode: true
        )
        let remoteDebugVM = DebugConsoleViewModel(
            isRemoteMode: true,
            capacity: 200,
            onRemoteCommand: { command in
                client.send(.debugConsoleCommand(command))
            }
        )

        remoteVM.onUpdateGeneral = { patch in
            client.send(.updateGeneral(patch, requestID: UUID()))
        }
        remoteVM.onSaveLayoutItems = { items in
            client.send(.saveLayoutItems(items, requestID: UUID()))
        }
        remoteVM.onSaveOptionValues = { extID, values in
            client.send(.saveOptionValues(extensionID: extID, values: values, requestID: UUID()))
        }
        remoteVM.onSaveAppRules = { rules in
            client.send(.saveAppRules(rules, requestID: UUID()))
        }
        remoteVM.onSaveWebsiteRules = { rules in
            client.send(.saveWebsiteRules(rules, requestID: UUID()))
        }
        remoteVM.onInstallFromSnippet = { snippet in
            client.send(.installFromSnippet(snippet: snippet, requestID: UUID()))
        }

        @MainActor
        final class RemoteSyncState {
            var receivedSnapshot = false
            var receivedPersistenceUpdates = 0
            var receivedDebugSnapshot = false
        }
        let syncState = RemoteSyncState()
        client.onMessage = { message in
            Task { @MainActor in
                switch message {
                case .hostSnapshot(let snapshot):
                    remoteVM.applyHostSnapshot(snapshot)
                    syncState.receivedSnapshot = true
                case .accessibilityChanged(let isTrusted, let isAdHocSigned):
                    remoteVM.applyRemoteAccessibility(isTrusted: isTrusted, isAdHocSigned: isAdHocSigned)
                case .enabledChanged(let enabled):
                    remoteVM.applyRemoteEnabled(enabled)
                case .languageChanged(let language):
                    remoteVM.applyRemoteLanguage(language)
                case .persistenceUpdated(let persistenceSnapshot):
                    remoteVM.applyPersistenceSnapshot(persistenceSnapshot)
                    syncState.receivedPersistenceUpdates += 1
                case .debugConsoleSnapshot(let entries, let isPaused, let showPrivateData):
                    remoteDebugVM.applyRemoteSnapshot(
                        entries: entries,
                        isPaused: isPaused,
                        showPrivateData: showPrivateData
                    )
                    syncState.receivedDebugSnapshot = true
                case .debugConsoleEntry(let entry):
                    remoteDebugVM.appendRemoteEntry(entry)
                default:
                    break
                }
            }
        }

        try client.connect()
        client.send(.ready(pid: Darwin.getpid()))

        let snapshotDeadline = Date(timeIntervalSinceNow: 2.0)
        while !syncState.receivedSnapshot && Date() < snapshotDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(syncState.receivedSnapshot)
        XCTAssertEqual(remoteVM.layoutItems.count, 8)
        XCTAssertFalse(remoteVM.isAccessibilityTrusted)

        // 1. General settings, language, and hotkey sync UI -> Host
        remoteVM.popupPosition = .below
        remoteVM.dragTriggerEnabled = false
        remoteVM.appLanguage = .spanish
        let shortcut = HotkeyShortcut(keyCode: 8, keyDisplay: "C", modifiers: [.command, .shift])
        remoteVM.appearHotkey = shortcut
        let barrier1 = await client.flushBarrier(timeout: 2.0)
        XCTAssertTrue(barrier1)

        XCTAssertEqual(coordinator.defaultsStore.popupPosition, .below)
        XCTAssertFalse(coordinator.defaultsStore.dragTriggerEnabled)
        XCTAssertEqual(coordinator.defaultsStore.appLanguage, .spanish)
        XCTAssertEqual(BobClipL10n.shared.currentLanguage, .spanish)
        XCTAssertEqual(HotkeyShortcut.load(from: userDefaults, key: HotkeyShortcut.appearDefaultsKey), shortcut)
        XCTAssertEqual(coordinator.hotKeyController.currentAppearShortcut, shortcut)

        // 2. Layout tree mutation sync UI -> Host
        _ = remoteVM.createFolder(title: "IPC Folder")
        let barrier2 = await client.flushBarrier(timeout: 2.0)
        XCTAssertTrue(barrier2)
        let persistedItems = try await coordinator.persistenceStore.loadLayoutItems()
        XCTAssertTrue(persistedItems.contains(where: { $0.kind == .folder && $0.customTitle == "IPC Folder" }))

        // 3. Snippet install UI -> Host -> Persistence push back to UI
        let previousUpdates = syncState.receivedPersistenceUpdates
        remoteVM.onInstallFromSnippet?("// #popclip\n// name: IPCSnippet\nreturn popclip.input.text.toUpperCase();")
        let installDeadline = Date(timeIntervalSinceNow: 3.0)
        while syncState.receivedPersistenceUpdates == previousUpdates && Date() < installDeadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTAssertTrue(coordinator.installedPackagesByID.values.contains(where: { $0.summary.name == "IPCSnippet" }))
        XCTAssertTrue(remoteVM.packagesByExtensionID.values.contains(where: { $0.name == "IPCSnippet" }))

        // 4. Accessibility trust push Host -> UI
        trustBox.set(true)
        coordinator.reconcileAccessibilityTrust()
        let trustDeadline = Date(timeIntervalSinceNow: 2.0)
        while !remoteVM.isAccessibilityTrusted && Date() < trustDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(remoteVM.isAccessibilityTrusted)

        // 5. Live DebugConsoleLogger streaming + pause/clear commands
        client.send(.setDebugConsoleSubscribed(true))
        let debugSnapshotDeadline = Date(timeIntervalSinceNow: 2.0)
        while !syncState.receivedDebugSnapshot && Date() < debugSnapshotDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(syncState.receivedDebugSnapshot)
        XCTAssertTrue(remoteDebugVM.entries.contains(where: { $0.message == "Buffered initial entry" }))

        isolatedLogger.log(level: .warning, category: "LiveIPC", message: "Streamed live message")
        let liveLogDeadline = Date(timeIntervalSinceNow: 2.0)
        while !remoteDebugVM.entries.contains(where: { $0.message == "Streamed live message" }) && Date() < liveLogDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(remoteDebugVM.entries.contains(where: { $0.message == "Streamed live message" }))

        remoteDebugVM.togglePause()
        let pauseBarrier = await client.flushBarrier(timeout: 2.0)
        XCTAssertTrue(pauseBarrier)
        XCTAssertTrue(isolatedLogger.isPaused)

        remoteDebugVM.togglePause()
        let resumeBarrier = await client.flushBarrier(timeout: 2.0)
        XCTAssertTrue(resumeBarrier)
        XCTAssertFalse(isolatedLogger.isPaused)

        remoteDebugVM.clear()
        let clearBarrier = await client.flushBarrier(timeout: 2.0)
        XCTAssertTrue(clearBarrier)
        XCTAssertTrue(isolatedLogger.entries().isEmpty)
        XCTAssertTrue(remoteDebugVM.entries.isEmpty)

        client.send(.setDebugConsoleSubscribed(false))
        client.close()
        await coordinator.stop()
    }

    func testBobClipSettingsHelperProcessLaunchesHandshakesAndAutoExitsOnClose() async throws {
        let helperURL = try XCTUnwrap(
            locateBuiltExecutable(named: "BobClipSettings"),
            "Expected built BobClipSettings executable next to test bundle or under .build/"
        )

        let suite = "com.bobclip.integration.settingshelper.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        let stack = try CoreDataStack(mode: .inMemory, defaults: defaultsStore)
        let persistence = CoreDataPersistenceStore(stack: stack)
        let presenter = OutOfProcessSettingsPresenter(
            executableURLProvider: { helperURL },
            idleExitDelayOverride: 0.2
        )

        var readyPID: Int32?
        presenter.onClientReady = { _, pid in
            readyPID = pid
        }

        let coordinator = try AppCoordinator(
            defaultsStore: defaultsStore,
            userDefaults: userDefaults,
            persistenceStore: persistence,
            keychainService: ExtensionKeychainService(store: InMemoryKeychainStore()),
            scriptRunner: RecordingScriptRunner(),
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            iconRenderer: IconRenderer(userDefaults: userDefaults, allowHttpIcons: false),
            statusHUDController: StatusHUDController(),
            settingsPresenter: presenter,
            startLocalHTTPServerOnLaunch: false,
            startEventMonitorOnLaunch: false,
            checkAccessibilityOnLaunch: false
        )

        await coordinator.start()
        defer { Task { await coordinator.stop() } }

        XCTAssertTrue(presenter.launchHelperIfNeeded())
        let readyDeadline = Date(timeIntervalSinceNow: 5.0)
        while readyPID == nil && Date() < readyDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNotNil(readyPID, "BobClipSettings helper did not complete .ready IPC handshake")
        XCTAssertTrue(presenter.isHelperRunning)

        // Request graceful shutdown -> helper flushes barrier and exits cleanly with status 0.
        presenter.broadcast(.shutdown)
        let exitDeadline = Date(timeIntervalSinceNow: 5.0)
        while presenter.isHelperRunning && Date() < exitDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        // Give terminationHandler a moment to deliver status onto MainActor.
        let statusDeadline = Date(timeIntervalSinceNow: 2.0)
        while presenter.lastHelperTerminationStatus == nil && Date() < statusDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertFalse(presenter.isHelperRunning)
        XCTAssertEqual(presenter.lastHelperTerminationStatus, 0)
        await coordinator.stop()
    }

    private func locateBuiltExecutable(named name: String) -> URL? {
        let fm = FileManager.default
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let testBundleParent = Bundle(for: type(of: self)).bundleURL.deletingLastPathComponent()

        let candidates: [URL] = [
            testBundleParent.appendingPathComponent(name),
            testBundleParent.appendingPathComponent("\(name).app/Contents/MacOS/\(name)"),
            testBundleParent.appendingPathComponent("BobClip.app/Contents/MacOS/\(name)"),
            testBundleParent.appendingPathComponent("BobClip.app/Contents/Helpers/\(name).app/Contents/MacOS/\(name)"),
            repoRoot.appendingPathComponent(".build/debug/\(name)"),
            repoRoot.appendingPathComponent(".build/arm64-apple-macosx/debug/\(name)"),
            repoRoot.appendingPathComponent(".build/x86_64-apple-macosx/debug/\(name)"),
            repoRoot.appendingPathComponent(".build/release/\(name)")
        ]

        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    // MARK: - Software Updater End-to-End Tests

    private func makeTestUpdateRelease(version: String = "2.0.0") -> UpdateReleaseInfo {
        UpdateReleaseInfo(
            version: version,
            tagName: "v\(version)",
            title: "BobClip \(version)",
            releaseNotes: "## Release \(version)\n- Integrated software updater",
            htmlURL: URL(string: "https://github.com/binarrii/BobClip/releases/tag/v\(version)")!,
            dmgDownloadURL: URL(string: "https://github.com/binarrii/BobClip/releases/download/v\(version)/BobClip-\(version)-universal.dmg")!,
            dmgAssetName: "BobClip-\(version)-universal.dmg",
            dmgByteCount: 10_485_760,
            checksumsDownloadURL: URL(string: "https://github.com/binarrii/BobClip/releases/download/v\(version)/SHA256SUMS.txt")!
        )
    }

    func testUpdaterDefaultSettingsDisableAutoInstallAndEnableBackgroundChecks() async throws {
        let suite = "com.bobclip.integration.updater.defaults.\(UUID().uuidString)"
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(suiteName: suite)
        defer { userDefaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(coordinator.defaultsStore.automaticallyInstallUpdates)
        XCTAssertTrue(coordinator.defaultsStore.checkForUpdatesAutomatically)

        let snapshot = await coordinator.buildHostSnapshot()
        XCTAssertFalse(snapshot.general.automaticallyInstallUpdates)
        XCTAssertTrue(snapshot.general.checkForUpdatesAutomatically)
        XCTAssertEqual(snapshot.updateStatus, .idle)
    }

    func testUpdaterBackgroundDetectionPresentsWindowRespectsSkippedVersionAndDoesNotAutoInstall() async throws {
        let suite = "com.bobclip.integration.updater.bg.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        let release = makeTestUpdateRelease(version: "2.0.0")
        let releaseClient = StubUpdateReleaseClient(release: release)
        let installer = RecordingUpdateInstaller()
        let updateController = UpdateController(
            defaultsStore: defaultsStore,
            releaseClient: releaseClient,
            installer: installer,
            currentVersionProvider: { "1.1.0" },
            autoRelaunchPollInterval: 0.01
        )
        let presenter = RecordingSettingsPresenter()
        let (coordinator, _, _, _) = try makeIsolatedCoordinator(
            suiteName: suite,
            settingsPresenter: presenter,
            updateController: updateController
        )
        await coordinator.start()
        defer { Task { await coordinator.stop() } }

        XCTAssertFalse(coordinator.defaultsStore.automaticallyInstallUpdates)

        let outcome = await coordinator.updateController.checkForUpdates(userInitiated: false)
        XCTAssertEqual(outcome, .updateAvailable(release))
        XCTAssertEqual(presenter.showSoftwareUpdateCount, 1)
        XCTAssertEqual(installer.downloadCallCount, 0)
        XCTAssertEqual(installer.installCallCount, 0)
        XCTAssertEqual(coordinator.updateController.currentStatus, .available(release: release, isDownloaded: false))
        XCTAssertEqual(presenter.updateStatusHistory.last, .available(release: release, isDownloaded: false))

        // Skip version over IPC
        let skipRequestID = UUID()
        presenter.simulateClientMessage(.performUpdateAction(.skipVersion("2.0.0"), requestID: skipRequestID))
        try await waitUntil(timeout: 2.0) {
            presenter.sentMessages.contains { _, message in
                if case .ack(let id, nil) = message { return id == skipRequestID }
                return false
            }
        }
        XCTAssertEqual(coordinator.defaultsStore.skippedUpdateVersion, "2.0.0")
        XCTAssertEqual(coordinator.updateController.currentStatus, .idle)

        // Subsequent background check must respect skippedUpdateVersion silently
        let skippedOutcome = await coordinator.updateController.checkForUpdates(userInitiated: false)
        XCTAssertEqual(skippedOutcome, .upToDate(currentVersion: "1.1.0"))
        XCTAssertEqual(presenter.showSoftwareUpdateCount, 1)
        XCTAssertEqual(installer.installCallCount, 0)
    }

    func testUpdaterManualCheckBypassesSkippedVersionPresentsWhenNewerAndEmitsUpToDateWhenCurrent() async throws {
        let suite = "com.bobclip.integration.updater.manual.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        defaultsStore.skippedUpdateVersion = "2.0.0"

        let newerRelease = makeTestUpdateRelease(version: "2.0.0")
        let releaseClient = StubUpdateReleaseClient(release: newerRelease)
        let installer = RecordingUpdateInstaller()
        let updateController = UpdateController(
            defaultsStore: defaultsStore,
            releaseClient: releaseClient,
            installer: installer,
            currentVersionProvider: { "1.1.0" },
            autoRelaunchPollInterval: 0.01
        )
        let presenter = RecordingSettingsPresenter()
        let (coordinator, _, _, _) = try makeIsolatedCoordinator(
            suiteName: suite,
            settingsPresenter: presenter,
            updateController: updateController
        )
        await coordinator.start()
        defer { Task { await coordinator.stop() } }

        // Manual check from About bypasses skippedUpdateVersion and presents Software Update
        presenter.simulateClientMessage(.checkForUpdates(userInitiated: true, requestID: UUID()))
        try await waitUntil(timeout: 2.0) {
            presenter.checkForUpdatesCompletions.count == 1
        }
        XCTAssertEqual(presenter.showSoftwareUpdateCount, 1)
        XCTAssertEqual(presenter.checkForUpdatesCompletions.first?.userInitiated, true)
        XCTAssertEqual(presenter.checkForUpdatesCompletions.first?.outcome, .updateAvailable(newerRelease))

        // When current >= latest, manual check emits .upToDate and does not present Software Update
        releaseClient.setRelease(makeTestUpdateRelease(version: "1.1.0"))
        presenter.simulateClientMessage(.checkForUpdates(userInitiated: true, requestID: UUID()))
        try await waitUntil(timeout: 2.0) {
            presenter.checkForUpdatesCompletions.count == 2
        }
        XCTAssertEqual(presenter.showSoftwareUpdateCount, 1)
        XCTAssertEqual(presenter.checkForUpdatesCompletions.last?.userInitiated, true)
        XCTAssertEqual(presenter.checkForUpdatesCompletions.last?.outcome, .upToDate(currentVersion: "1.1.0"))
    }

    func testUpdaterAutoInstallTriggersDownloadInstallAndTerminationWhenIdle() async throws {
        let suite = "com.bobclip.integration.updater.auto.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        let release = makeTestUpdateRelease(version: "2.1.0")
        let releaseClient = StubUpdateReleaseClient(release: release)
        let installer = RecordingUpdateInstaller()
        let updateController = UpdateController(
            defaultsStore: defaultsStore,
            releaseClient: releaseClient,
            installer: installer,
            currentVersionProvider: { "1.1.0" },
            autoRelaunchPollInterval: 0.01
        )
        var terminationCalls = 0
        updateController.requestApplicationTermination = {
            terminationCalls += 1
        }

        let presenter = RecordingSettingsPresenter()
        let (coordinator, _, _, _) = try makeIsolatedCoordinator(
            suiteName: suite,
            settingsPresenter: presenter,
            updateController: updateController
        )
        await coordinator.start()
        defer { Task { await coordinator.stop() } }

        // Enable auto-install via Settings IPC patch
        let patchRequestID = UUID()
        presenter.simulateClientMessage(
            .updateGeneral(SettingsGeneralPatch(automaticallyInstallUpdates: true), requestID: patchRequestID)
        )
        try await waitUntil(timeout: 2.0) {
            coordinator.defaultsStore.automaticallyInstallUpdates
        }

        let outcome = await coordinator.updateController.checkForUpdates(userInitiated: false)
        await coordinator.updateController.waitForActiveInstall()

        XCTAssertEqual(outcome, .updateAvailable(release))
        XCTAssertEqual(installer.downloadCallCount, 1)
        XCTAssertEqual(installer.installCallCount, 1)
        XCTAssertEqual(terminationCalls, 1)
        XCTAssertEqual(presenter.showSoftwareUpdateCount, 0)
    }

    func testUpdaterIPCRoundTripSyncsUpdateStatusAndAutomaticallyInstallUpdates() async throws {
        let suite = "com.bobclip.integration.updater.ipc.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { userDefaults.removePersistentDomain(forName: suite) }

        let defaultsStore = DefaultsStore(defaults: userDefaults)
        let release = makeTestUpdateRelease(version: "2.2.0")
        let releaseClient = StubUpdateReleaseClient(release: release)
        let installer = RecordingUpdateInstaller()
        let updateController = UpdateController(
            defaultsStore: defaultsStore,
            releaseClient: releaseClient,
            installer: installer,
            currentVersionProvider: { "1.1.0" },
            autoRelaunchPollInterval: 0.01
        )

        let socketPath = SettingsUnixSocketServer.makeDefaultSocketPath()
        let presenter = OutOfProcessSettingsPresenter(
            socketPath: socketPath,
            executableURLProvider: { nil }
        )
        let (coordinator, _, _, _) = try makeIsolatedCoordinator(
            suiteName: suite,
            settingsPresenter: presenter,
            updateController: updateController
        )
        await coordinator.start()
        defer {
            Task { await coordinator.stop() }
        }

        _ = try presenter.ensureServerRunning()

        let client = SettingsUnixSocketClient(socketPath: socketPath)
        defer { client.close() }

        let received = LockList<SettingsHostToUIMessage>()
        client.onMessage = { message in
            received.append(message)
        }
        try client.connect()
        client.send(.ready(pid: Darwin.getpid()))

        try await waitUntil(timeout: 2.0) {
            received.values.contains {
                if case .hostSnapshot = $0 { return true }
                return false
            }
        }

        guard case .hostSnapshot(let initialSnapshot) = received.values.first(where: {
            if case .hostSnapshot = $0 { return true }
            return false
        }) else {
            XCTFail("Expected initial hostSnapshot")
            return
        }
        XCTAssertFalse(initialSnapshot.general.automaticallyInstallUpdates)
        XCTAssertEqual(initialSnapshot.updateStatus, .idle)

        let settingsVM = SettingsViewModel(
            defaultsStore: DefaultsStore(defaults: userDefaults),
            userDefaults: userDefaults,
            accessibilityTrustProvider: { true },
            adHocSignatureProvider: { false },
            isRemoteMode: true
        )
        settingsVM.applyHostSnapshot(initialSnapshot)
        XCTAssertFalse(settingsVM.automaticallyInstallUpdates)

        // Toggle automaticallyInstallUpdates over real Unix socket IPC
        let toggleRequestID = UUID()
        let toggleAck = await client.sendAndWaitAck(
            .updateGeneral(SettingsGeneralPatch(automaticallyInstallUpdates: true), requestID: toggleRequestID),
            requestID: toggleRequestID,
            timeout: 2.0
        )
        XCTAssertNil(toggleAck)
        XCTAssertTrue(coordinator.defaultsStore.automaticallyInstallUpdates)
        let updatedSnapshot = await coordinator.buildHostSnapshot()
        XCTAssertTrue(updatedSnapshot.general.automaticallyInstallUpdates)

        // Trigger manual check for updates over IPC and verify status, present, and completion messages
        let checkRequestID = UUID()
        let checkAck = await client.sendAndWaitAck(
            .checkForUpdates(userInitiated: true, requestID: checkRequestID),
            requestID: checkRequestID,
            timeout: 2.0
        )
        XCTAssertNil(checkAck)

        try await waitUntil(timeout: 2.0) {
            received.values.contains {
                if case .checkForUpdatesCompleted(true, .updateAvailable) = $0 { return true }
                return false
            }
        }

        XCTAssertTrue(received.values.contains(.present(.softwareUpdate)))
        XCTAssertTrue(received.values.contains(.updateStatusChanged(.available(release: release, isDownloaded: false))))

        let updateVM = SoftwareUpdateViewModel(automaticallyInstallUpdates: settingsVM.automaticallyInstallUpdates)
        for msg in received.values {
            switch msg {
            case .updateStatusChanged(let status):
                settingsVM.apply(updateStatus: status)
                updateVM.apply(status: status, currentVersion: "1.1.0")
            case .checkForUpdatesCompleted(let manual, let outcome):
                settingsVM.apply(checkOutcome: outcome, userInitiated: manual)
            default:
                break
            }
        }

        XCTAssertEqual(settingsVM.availableUpdateVersion, "2.2.0")
        XCTAssertEqual(updateVM.targetVersion, "2.2.0")
        XCTAssertEqual(updateVM.currentVersion, "1.1.0")
        XCTAssertEqual(updateVM.phase, .available)
    }

    func testBuiltInCutAndPasteTriggerRestrictionsEndToEnd() async throws {
        let suite = "com.bobclip.integration.cutpaste.\(UUID().uuidString)"
        let pasteboardBackend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("Clipboard Seed".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: pasteboardBackend)
        let stubCursor = StubCursorDetector(category: .iBeam)
        let stubAX = StubAccessibilityInspector()
        let stubKeyPoster = StubKeyEventPoster()
        let stubBrowser = StubBrowserIntegration()
        let grabEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: stubAX,
            keyPoster: stubKeyPoster,
            configuration: SelectionGrabEngine.Configuration(
                pasteboardPollTimeout: 0.05,
                pasteboardPollInterval: 0.005,
                pasteboardRestoreDelay: 0.01
            )
        )

        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            browserIntegration: stubBrowser,
            cursorDetector: stubCursor,
            selectionGrabber: grabEngine,
            pasteboardBackend: pasteboardBackend,
            appLanguage: .english
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()

        // 1. Read-only webpage selection in Chrome with menu bar claiming Cut & Paste enabled:
        //    Copy & Search appear; Cut & Paste (and Spelling) must NOT appear.
        stubCursor.setCategory(.iBeam)
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: "Read-only paragraph",
            axRole: "AXWebArea",
            isEditable: false,
            capabilities: AccessibilityCapabilities(
                canCopy: true,
                canCut: true,
                canPaste: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: true
            )
        ))
        let grabbedReadOnly = try await grabEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let readOnlyCtx = try XCTUnwrap(grabbedReadOnly)
        let readOnlyTitles = Set((await coordinator.buildPopupDescriptors(for: readOnlyCtx)).map(\.title))
        XCTAssertTrue(readOnlyTitles.contains("Copy"))
        XCTAssertTrue(readOnlyTitles.contains("Search"))
        XCTAssertFalse(readOnlyTitles.contains("Cut"))
        XCTAssertFalse(readOnlyTitles.contains("Paste"))
        XCTAssertFalse(readOnlyTitles.contains("Spelling"))

        // 2. Editable input selection with non-empty clipboard -> Copy, Cut, Paste all appear.
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: "editable text",
            axRole: "AXTextField",
            isEditable: true,
            capabilities: AccessibilityCapabilities(canCopy: true, canCut: false, canPaste: false)
        ))
        let grabbedEditable = try await grabEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let editableCtx = try XCTUnwrap(grabbedEditable)
        let editableWithClipboardTitles = Set((await coordinator.buildPopupDescriptors(for: editableCtx)).map(\.title))
        XCTAssertTrue(editableWithClipboardTitles.isSuperset(of: ["Copy", "Cut", "Paste"]))

        // 3. Editable input selection with completely empty clipboard -> Copy & Cut remain, Paste hides,
        //    and underlying context.canPaste remains true for replacement extensions like Spelling.
        await pasteboardBackend.writeItems([])
        let editableEmptyClipboardTitles = Set((await coordinator.buildPopupDescriptors(for: editableCtx)).map(\.title))
        XCTAssertTrue(editableEmptyClipboardTitles.isSuperset(of: ["Copy", "Cut"]))
        XCTAssertFalse(editableEmptyClipboardTitles.contains("Paste"))
        XCTAssertTrue(editableCtx.canPaste)

        // 4. Empty-selection .hold / .addressBar / .manual on editable input:
        //    - Empty clipboard -> no descriptors shown
        //    - Non-text clipboard (e.g. PNG image) -> ONLY Paste shown
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            axRole: "AXTextField",
            isEditable: true,
            isAddressBarFocused: true,
            confirmedEmptySelection: true,
            capabilities: AccessibilityCapabilities(canCopy: true, canCut: true, canPaste: true)
        ))
        for trigger in [TriggerKind.hold, .addressBar, .manual] {
            let grabbedEmpty = try await grabEngine.grabSelection(
                trigger: trigger,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.Chrome",
                    isAddressBarFocused: trigger == .addressBar,
                    cursorCategory: .iBeam
                ),
                cancellation: CancellationToken()
            )
            let emptyCtx = try XCTUnwrap(grabbedEmpty)
            let emptyClipDescriptors = await coordinator.buildPopupDescriptors(for: emptyCtx)
            XCTAssertTrue(emptyClipDescriptors.isEmpty, "Empty input + empty clipboard must produce no popup actions")
        }

        // Image-only clipboard (no text) and whitespace-only clipboard must NOT show built-in Paste.
        await pasteboardBackend.writeItems([
            PasteboardItemSnapshot(payloadsByType: ["public.png": Data([0x89, 0x50, 0x4E, 0x47])])
        ])
        for trigger in [TriggerKind.hold, .addressBar, .manual] {
            let grabbedEmpty = try await grabEngine.grabSelection(
                trigger: trigger,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.Chrome",
                    isAddressBarFocused: trigger == .addressBar,
                    cursorCategory: .iBeam
                ),
                cancellation: CancellationToken()
            )
            let emptyCtx = try XCTUnwrap(grabbedEmpty)
            let titles = (await coordinator.buildPopupDescriptors(for: emptyCtx)).map(\.title)
            XCTAssertTrue(titles.isEmpty, "Empty input on \(trigger.rawValue) with image-only clipboard must show no actions")
        }

        await pasteboardBackend.writeItems([
            PasteboardItemSnapshot(payloadsByType: [
                PasteboardController.plainTextType: Data("   \n\t ".utf8)
            ])
        ])
        let whitespaceClipGrab = try await grabEngine.grabSelection(
            trigger: .hold,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let whitespaceClipCtx = try XCTUnwrap(whitespaceClipGrab)
        let whitespaceClipTitles = (await coordinator.buildPopupDescriptors(for: whitespaceClipCtx)).map(\.title)
        XCTAssertTrue(whitespaceClipTitles.isEmpty, "Empty input with whitespace-only clipboard must show no actions")

        // Visible clipboard text -> shows ONLY built-in Paste across empty-selection triggers
        // (even if a third-party extension declares `requirements: [paste]`).
        _ = try await coordinator.installSnippet("""
        // #popclip
        // name: ThirdPartyPasteOnly
        // identifier: com.bobclip.test.thirdpartypasteonly
        // requirements: [paste]
        return "custom";
        """)
        await pasteboardBackend.writeItems([
            PasteboardItemSnapshot(payloadsByType: [
                PasteboardController.plainTextType: Data("Clipboard Text".utf8)
            ])
        ])
        for trigger in [TriggerKind.hold, .addressBar, .manual] {
            let grabbedEmpty = try await grabEngine.grabSelection(
                trigger: trigger,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.Chrome",
                    isAddressBarFocused: trigger == .addressBar,
                    cursorCategory: .iBeam
                ),
                cancellation: CancellationToken()
            )
            let emptyCtx = try XCTUnwrap(grabbedEmpty)
            let titles = (await coordinator.buildPopupDescriptors(for: emptyCtx)).map(\.title)
            XCTAssertEqual(titles, ["Paste"], "Empty input on \(trigger.rawValue) with visible text clipboard must show ONLY built-in Paste")
        }

        // 5. Empty-selection .hold on read-only webpage -> grabSelection returns nil
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            axRole: "AXWebArea",
            isEditable: false,
            confirmedEmptySelection: true,
            capabilities: AccessibilityCapabilities(canCopy: true, canCut: true, canPaste: true)
        ))
        let readOnlyHold = try await grabEngine.grabSelection(
            trigger: .hold,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        XCTAssertNil(readOnlyHold)

        // 6. Terminal: selected text suppresses Cut & Paste; empty .hold shows Paste only
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: "ls -la",
            axRole: "AXTextArea",
            isEditable: true,
            capabilities: AccessibilityCapabilities(canCopy: true, canCut: false, canPaste: true)
        ))
        let grabbedTermSel = try await grabEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.accessibility],
            environment: EnvironmentContext(bundleIdentifier: "com.apple.Terminal", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let terminalSelCtx = try XCTUnwrap(grabbedTermSel)
        let termSelTitles = Set((await coordinator.buildPopupDescriptors(for: terminalSelCtx)).map(\.title))
        XCTAssertTrue(termSelTitles.contains("Copy"))
        XCTAssertFalse(termSelTitles.contains("Cut"))
        XCTAssertFalse(termSelTitles.contains("Paste"))

        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            axRole: "AXTextArea",
            isEditable: false,
            confirmedEmptySelection: true,
            capabilities: AccessibilityCapabilities(canCopy: false, canCut: false, canPaste: true)
        ))
        let grabbedTermHold = try await grabEngine.grabSelection(
            trigger: .hold,
            preferredStrategies: [.accessibility],
            environment: EnvironmentContext(bundleIdentifier: "com.mitchellh.ghostty", cursorCategory: .arrow),
            cancellation: CancellationToken()
        )
        let terminalHoldCtx = try XCTUnwrap(grabbedTermHold)
        let termHoldTitles = (await coordinator.buildPopupDescriptors(for: terminalHoldCtx)).map(\.title)
        XCTAssertEqual(termHoldTitles, ["Paste"])

        // 7. Non-AX code editor (JetBrains): I-Beam selection shows Copy/Cut/Paste; empty .hold shows Paste only
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: "func demo()",
            axRole: "AXGroup",
            isEditable: false,
            capabilities: AccessibilityCapabilities(canCopy: true, canCut: true, canPaste: true)
        ))
        let grabbedJBSel = try await grabEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.accessibility],
            environment: EnvironmentContext(bundleIdentifier: "com.jetbrains.intellij", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let jbSelCtx = try XCTUnwrap(grabbedJBSel)
        let jbSelTitles = Set((await coordinator.buildPopupDescriptors(for: jbSelCtx)).map(\.title))
        XCTAssertTrue(jbSelTitles.isSuperset(of: ["Copy", "Cut", "Paste"]))

        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            axRole: "AXGroup",
            isEditable: false,
            confirmedEmptySelection: true,
            capabilities: AccessibilityCapabilities(canCopy: true, canCut: true, canPaste: true)
        ))
        let grabbedJBHold = try await grabEngine.grabSelection(
            trigger: .hold,
            preferredStrategies: [.accessibility],
            environment: EnvironmentContext(bundleIdentifier: "dev.zed.zed", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let jbHoldCtx = try XCTUnwrap(grabbedJBHold)
        let jbHoldTitles = (await coordinator.buildPopupDescriptors(for: jbHoldCtx)).map(\.title)
        XCTAssertEqual(jbHoldTitles, ["Paste"])

        await coordinator.stop()
    }

    func testHoldAndShiftClickWithoutSelectionNeverShowCopyOrCutInCodeEditorEndToEnd() async throws {
        let suite = "com.bobclip.integration.holdshift.\(UUID().uuidString)"
        let pasteboardBackend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("Existing Clipboard".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: pasteboardBackend)
        let stubCursor = StubCursorDetector(category: .iBeam)
        let stubAX = StubAccessibilityInspector()
        let stubKeyPoster = StubKeyEventPoster()
        let stubBrowser = StubBrowserIntegration()

        // Simulate Antigravity / VS Code `emptySelectionClipboard`: if BobClip ever synthesizes
        // Edit->Copy or Cmd+C when nothing is selected, the editor copies the whole line (or "\n").
        stubAX.setOnTriggerEditCopy {
            await pasteboardBackend.simulateCopy(text: "\n")
            return true
        }
        stubKeyPoster.setOnPostCopy {
            await pasteboardBackend.simulateCopy(text: "    let accidentalLineCopy = true\n")
            return true
        }

        let grabEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: stubAX,
            keyPoster: stubKeyPoster,
            configuration: SelectionGrabEngine.Configuration(
                pasteboardPollTimeout: 0.05,
                pasteboardPollInterval: 0.005,
                pasteboardRestoreDelay: 0.01
            )
        )

        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            browserIntegration: stubBrowser,
            cursorDetector: stubCursor,
            selectionGrabber: grabEngine,
            pasteboardBackend: pasteboardBackend,
            appLanguage: .english
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()

        // 1. `.hold` in Antigravity code editor with NO selection (even when confirmedEmptySelection == false):
        //    must NEVER copy the current line and must show ONLY Paste (never Copy or Cut).
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            axRole: "AXTextArea",
            isEditable: true,
            confirmedEmptySelection: false,
            capabilities: AccessibilityCapabilities(
                canCopy: true,
                canCut: true,
                canPaste: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: true
            )
        ))
        let grabbedHold = try await grabEngine.grabSelection(
            trigger: .hold,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.antigravity", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let holdCtx = try XCTUnwrap(grabbedHold)
        let holdTitles = (await coordinator.buildPopupDescriptors(for: holdCtx)).map(\.title)
        XCTAssertEqual(holdTitles, ["Paste"], "Hold without selection in Antigravity must show only Paste, never Copy or Cut")

        // 2. `.hold` with empty clipboard -> no popup actions at all.
        await pasteboardBackend.writeItems([])
        let holdEmptyClipTitles = (await coordinator.buildPopupDescriptors(for: holdCtx)).map(\.title)
        XCTAssertTrue(holdEmptyClipTitles.isEmpty)

        // Restore non-empty clipboard for subsequent checks.
        await pasteboardBackend.writeItems([
            PasteboardItemSnapshot(payloadsByType: [
                PasteboardController.plainTextType: Data("Existing Clipboard".utf8)
            ])
        ])

        // 3. `.shiftClick` in Antigravity code editor with NO selection (confirmedEmptySelection == true):
        //    must return nil (never copy the current line, never show Copy/Cut/Paste).
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            axRole: "AXTextArea",
            isEditable: true,
            confirmedEmptySelection: true,
            capabilities: AccessibilityCapabilities(
                canCopy: true,
                canCut: true,
                canPaste: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: true
            )
        ))
        let grabbedShiftEmpty = try await grabEngine.grabSelection(
            trigger: .shiftClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.antigravity", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        XCTAssertNil(grabbedShiftEmpty, "Shift+Click without selection in Antigravity must not pop up")

        // 4. `.hold` on read-only Antigravity chat pane with NO selection -> returns nil even though Edit->Copy is enabled.
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            axRole: "AXWebArea",
            isEditable: false,
            confirmedEmptySelection: false,
            capabilities: AccessibilityCapabilities(
                canCopy: true,
                canCut: true,
                canPaste: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: true
            )
        ))
        let grabbedReadOnlyHold = try await grabEngine.grabSelection(
            trigger: .hold,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.antigravity", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        XCTAssertNil(grabbedReadOnlyHold, "Hold without selection on read-only Antigravity pane must not pop up")

        // 5. Real `.shiftClick` selection in Antigravity editor -> shows Copy, Cut, Paste.
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: "real selection",
            axRole: "AXTextArea",
            isEditable: true,
            confirmedEmptySelection: false,
            capabilities: AccessibilityCapabilities(
                canCopy: true,
                canCut: true,
                canPaste: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: true
            )
        ))
        let grabbedShiftReal = try await grabEngine.grabSelection(
            trigger: .shiftClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.antigravity", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let shiftRealCtx = try XCTUnwrap(grabbedShiftReal)
        let shiftRealTitles = Set((await coordinator.buildPopupDescriptors(for: shiftRealCtx)).map(\.title))
        XCTAssertTrue(shiftRealTitles.isSuperset(of: ["Copy", "Cut", "Paste"]))

        await coordinator.stop()
    }

    func testMultiClickWithoutSelectionNeverShowsCopyOrSearchEndToEnd() async throws {
        let suite = "com.bobclip.integration.multiclick.empty.\(UUID().uuidString)"
        let pasteboardBackend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("Original Clip".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: pasteboardBackend)
        let stubCursor = StubCursorDetector(category: .iBeam)
        let stubAX = StubAccessibilityInspector()
        let stubKeyPoster = StubKeyEventPoster()
        let stubBrowser = StubBrowserIntegration()

        stubAX.setOnTriggerEditCopy {
            await pasteboardBackend.simulateCopy(text: "UnexpectedFallbackText")
            return true
        }
        stubKeyPoster.setOnPostCopy {
            await pasteboardBackend.simulateCopy(text: "UnexpectedFallbackText")
            return true
        }

        let grabEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: stubAX,
            keyPoster: stubKeyPoster,
            configuration: SelectionGrabEngine.Configuration(
                pasteboardPollTimeout: 0.05,
                pasteboardPollInterval: 0.005,
                pasteboardRestoreDelay: 0.01
            )
        )

        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            browserIntegration: stubBrowser,
            cursorDetector: stubCursor,
            selectionGrabber: grabEngine,
            pasteboardBackend: pasteboardBackend,
            appLanguage: .english
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()

        // 1. Double-click on read-only webview/chat area with confirmed empty selection -> nil (never Copy/Search)
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            axRole: "AXWebArea",
            isEditable: false,
            confirmedEmptySelection: true,
            capabilities: AccessibilityCapabilities(
                canCopy: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: true
            )
        ))
        let confirmedEmptyMulti = try await grabEngine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.Chrome",
                cursorCategory: .iBeam,
                mouseLocation: ScreenPoint(x: 400, y: 300),
                clickCount: 2
            ),
            cancellation: CancellationToken()
        )
        XCTAssertNil(confirmedEmptyMulti)

        // 2. Double-click with non-text cursor (.arrow) over sidebar/card/tab with no AX selection -> nil
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            axRole: "AXGroup",
            isEditable: false,
            confirmedEmptySelection: false,
            capabilities: AccessibilityCapabilities(
                canCopy: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: true
            )
        ))
        let arrowMulti = try await grabEngine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.Chrome",
                cursorCategory: .arrow,
                mouseLocation: ScreenPoint(x: 120, y: 500),
                initialCursorCategory: .arrow,
                clickCount: 2
            ),
            cancellation: CancellationToken()
        )
        XCTAssertNil(arrowMulti)

        // 3. Double-click far away from a stale read-only selection in shared AXWebArea -> nil
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: "PreviouslySelected",
            selectionBounds: ScreenRect(x: 150, y: 700, width: 120, height: 20),
            axRole: "AXWebArea",
            isEditable: false,
            capabilities: AccessibilityCapabilities(
                canCopy: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: true
            )
        ))
        let staleMulti = try await grabEngine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.antigravity",
                cursorCategory: .iBeam,
                mouseLocation: ScreenPoint(x: 820, y: 200),
                clickCount: 2
            ),
            cancellation: CancellationToken()
        )
        XCTAssertNil(staleMulti)

        // 4. Legitimate double-click directly on the selected word -> shows Copy & Search (no Cut/Paste)
        let realMulti = try await grabEngine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.antigravity",
                cursorCategory: .iBeam,
                mouseLocation: ScreenPoint(x: 200, y: 710),
                clickCount: 2
            ),
            cancellation: CancellationToken()
        )
        let realCtx = try XCTUnwrap(realMulti)
        let titles = Set((await coordinator.buildPopupDescriptors(for: realCtx)).map(\.title))
        XCTAssertTrue(titles.isSuperset(of: ["Copy", "Search"]))
        XCTAssertFalse(titles.contains("Cut"))
        XCTAssertFalse(titles.contains("Paste"))

        await coordinator.stop()
    }

    func testSpellingSubmenuRendersTextCandidatesWithoutDuplicateIconsEndToEnd() async throws {
        struct StubSpellChecker: SpellChecking {
            let results: [String: SpellCheckResult]

            func preferredLanguages() async -> [String] { ["en"] }

            func checkFirstMisspelling(in text: String, language: String) async -> SpellCheckResult? {
                results[language]
            }

            func localizedLanguageName(for languageCode: String) -> String {
                languageCode == "fr" ? "French" : "English"
            }
        }

        let suite = "com.bobclip.integration.spelling.ui.\(UUID().uuidString)"
        let pasteboardBackend = InMemoryPasteboardBackend()
        let pasteboard = PasteboardController(backend: pasteboardBackend)
        let spellStub = StubSpellChecker(results: [
            "en": SpellCheckResult(
                word: "spel",
                location: 0,
                length: 4,
                language: "en",
                guesses: ["spell", "spiel", "spelt"]
            ),
            "fr": SpellCheckResult(
                word: "spel",
                location: 0,
                length: 4,
                language: "fr",
                guesses: ["sepel"]
            )
        ])
        let executor = ActionExecutor(
            systemServices: RuntimeSystemServices(
                spellChecker: spellStub,
                pasteboard: pasteboard
            )
        )
        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            pasteboardBackend: pasteboardBackend,
            actionExecutor: executor,
            appLanguage: .simplifiedChinese
        )
        defer {
            userDefaults.removePersistentDomain(forName: suite)
            BobClipL10n.shared.setLanguage(.system)
        }

        await coordinator.start()

        let ctx = SelectionContext(
            text: "spel",
            trigger: .drag,
            grabStrategy: .accessibility,
            canCopy: true,
            canCut: true,
            canPaste: true
        )

        // 1. Single-language Spelling submenu: parent has abc dotted-underline icon; children are text-only words with icon == nil
        let descriptors = await coordinator.buildPopupDescriptors(for: ctx)
        let spellingFolder = try XCTUnwrap(descriptors.first { $0.kind == .folder && $0.title == "拼写" })
        XCTAssertEqual(spellingFolder.icon, .symbol(name: "textformat.abc.dottedunderline"))
        XCTAssertEqual(spellingFolder.children.map(\.title), ["spell", "spiel", "spelt"])
        for child in spellingFolder.children {
            XCTAssertNil(child.icon, "Spelling suggestion '\(child.title)' must not inherit Spelling icon")
            XCTAssertEqual(child.presentation, .textOnly)
            XCTAssertTrue(child.showAsText)
            XCTAssertTrue(child.isEnabled)
        }

        let submenuPlan = PopupLayoutEngine.layout(
            items: spellingFolder.children,
            configuration: PopupLayoutConfiguration(globalPresentation: .iconOnly),
            isSubmenu: true,
            folderTitle: spellingFolder.title
        )
        let wordSlots = submenuPlan.pages.flatMap(\.allSlots).filter {
            if case .action = $0.kind { return true }
            return false
        }
        XCTAssertEqual(wordSlots.count, 3)
        XCTAssertTrue(wordSlots.allSatisfy { $0.resolvedPresentation == .textOnly })

        // 2. Dual-language Spelling submenu: separator maps to .separator and headings map to disabled non-selectable text labels
        try await coordinator.persistenceStore.saveOptionValues(
            ["language1": .string("en"), "language2": .string("fr")],
            extensionIdentifier: BuiltInExtensionsCatalog.spellingIdentifier
        )
        let dualDescriptors = await coordinator.buildPopupDescriptors(for: ctx)
        let dualFolder = try XCTUnwrap(dualDescriptors.first { $0.kind == .folder && $0.title == "拼写" })
        let headings = dualFolder.children.filter { $0.kind == .action && !$0.isEnabled }
        let separators = dualFolder.children.filter { $0.kind == .separator }
        let guesses = dualFolder.children.filter { $0.kind == .action && $0.isEnabled }
        XCTAssertEqual(headings.map(\.title), ["English", "French"])
        XCTAssertTrue(headings.allSatisfy { $0.icon == nil && $0.presentation == .textOnly })
        XCTAssertEqual(separators.count, 1)
        XCTAssertEqual(guesses.map(\.title), ["spell", "spiel", "spelt", "sepel"])

        let dualPlan = PopupLayoutEngine.layout(
            items: dualFolder.children,
            configuration: PopupLayoutConfiguration(),
            isSubmenu: true,
            folderTitle: dualFolder.title
        )
        let selectableTitles = dualPlan.pages.flatMap(\.selectableSlots).compactMap { $0.kind.itemDescriptor?.title }
        XCTAssertEqual(selectableTitles, ["spell", "spiel", "spelt", "sepel"])

        await coordinator.stop()
    }

    func testChromeNewTabButtonClickAtFaviconPositionDoesNotShowPastePopupWhileRealOmniboxClickDoes() async throws {
        let suite = "com.bobclip.e2e.chrome-new-tab-favicon.\(UUID().uuidString)"
        let pasteboardBackend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("https://bobclip.app".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: pasteboardBackend)
        let stubCursor = StubCursorDetector(category: .arrow)
        let stubAX = StubAccessibilityInspector()
        let stubKeyPoster = StubKeyEventPoster()
        let grabEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: stubAX,
            keyPoster: stubKeyPoster,
            configuration: SelectionGrabEngine.Configuration(
                pasteboardPollTimeout: 0.05,
                pasteboardPollInterval: 0.005,
                pasteboardRestoreDelay: 0.01
            )
        )

        let (coordinator, _, _, userDefaults) = try makeIsolatedCoordinator(
            suiteName: suite,
            browserIntegration: StubBrowserIntegration(),
            cursorDetector: stubCursor,
            selectionGrabber: grabEngine,
            pasteboardBackend: pasteboardBackend,
            appLanguage: .english
        )
        defer { userDefaults.removePersistentDomain(forName: suite) }

        await coordinator.start()

        // 1. Clicking `+` in Chrome opens a new tab whose favicon now sits under `(2872, 1030)` (tab-strip overlay `AXGroup`),
        //    while Chrome auto-focuses the empty Omnibox below. Neither `.addressBar` nor `.hold` may show Paste at the favicon.
        let faviconLocation = ScreenPoint(x: 2872, y: 1030)
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            selectionBounds: nil,
            axRole: "AXGroup",
            isEditable: false,
            isAddressBarFocused: false,
            confirmedEmptySelection: false,
            capabilities: AccessibilityCapabilities(
                canCopy: false,
                canCut: false,
                canPaste: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: false
            )
        ))

        for kind in [TriggerKind.addressBar, .hold] {
            await coordinator.handleTriggerEvent(
                SelectionTriggerEvent(
                    kind: kind,
                    location: faviconLocation,
                    clickCount: 1,
                    bundleIdentifier: "com.google.Chrome",
                    startLocation: faviconLocation,
                    initialCursorCategory: .arrow
                )
            )
            XCTAssertFalse(coordinator.popupController.isVisible, "Chrome new-tab favicon (\(kind.rawValue)) must not show Paste popup")
            XCTAssertNil(coordinator.lastSelectionContext)
        }

        // 1b. Timed-out / empty AX probe (`axRole == nil`) during Chrome tab creation animation on `.addressBar`
        //     must also fail closed (never letting optimistic `environment.isAddressBarFocused` leak Paste at the favicon),
        //     and a 4.5pt trackpad micro-drag on Chrome 159's tab-strip overlay (`AXTabGroup`) must never post Cmd+C.
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            selectionBounds: nil,
            axRole: nil,
            isEditable: false,
            isAddressBarFocused: false,
            capabilities: AccessibilityCapabilities(
                canCopy: false,
                canCut: false,
                canPaste: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: false
            )
        ))
        await coordinator.handleTriggerEvent(
            SelectionTriggerEvent(
                kind: .addressBar,
                location: faviconLocation,
                clickCount: 1,
                bundleIdentifier: "com.google.Chrome",
                startLocation: faviconLocation,
                initialCursorCategory: .arrow
            )
        )
        XCTAssertFalse(coordinator.popupController.isVisible, "Timed-out AX probe on .addressBar must not show Paste at favicon")
        XCTAssertNil(coordinator.lastSelectionContext)
        XCTAssertEqual(stubKeyPoster.copyCount, 0)

        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            selectionBounds: nil,
            axRole: "AXTabGroup",
            isEditable: false,
            isAddressBarFocused: false,
            capabilities: AccessibilityCapabilities(
                canCopy: false,
                canCut: false,
                canPaste: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: false
            )
        ))
        await coordinator.handleTriggerEvent(
            SelectionTriggerEvent(
                kind: .drag,
                location: ScreenPoint(x: 2876.5, y: 1030),
                clickCount: 1,
                bundleIdentifier: "com.google.Chrome",
                startLocation: faviconLocation,
                initialCursorCategory: .arrow
            )
        )
        XCTAssertFalse(coordinator.popupController.isVisible)
        XCTAssertEqual(stubKeyPoster.copyCount, 0)

        // 2. Clicking directly inside Chrome's empty Omnibox (`AXTextField`, `isEditable: true`, `isAddressBarFocused: true`)
        //    still triggers `.addressBar` and shows ONLY built-in Paste.
        let omniboxClick = ScreenPoint(x: 2100, y: 988)
        stubAX.setProbeResult(AccessibilityProbeResult(
            selectedText: nil,
            selectionBounds: ScreenRect(x: 1924, y: 977, width: 2, height: 20),
            axRole: "AXTextField",
            isEditable: true,
            isAddressBarFocused: true,
            confirmedEmptySelection: true,
            capabilities: AccessibilityCapabilities(
                canCopy: false,
                canCut: false,
                canPaste: true,
                hasEditCopyMenuItem: true,
                editCopyMenuItemEnabled: false
            )
        ))
        await coordinator.handleTriggerEvent(
            SelectionTriggerEvent(
                kind: .addressBar,
                location: omniboxClick,
                clickCount: 1,
                bundleIdentifier: "com.google.Chrome",
                startLocation: omniboxClick,
                initialCursorCategory: .iBeam
            )
        )
        XCTAssertTrue(coordinator.popupController.isVisible, "Direct click inside empty Omnibox must still present Paste popup")
        let shownContext = try XCTUnwrap(coordinator.lastSelectionContext)
        XCTAssertEqual(shownContext.text, "")
        XCTAssertTrue(shownContext.canPaste)
        let titles = (await coordinator.buildPopupDescriptors(for: shownContext)).map(\.title)
        XCTAssertEqual(titles, ["Paste"])

        coordinator.popupController.dismiss()
        await coordinator.stop()
    }

    private func waitUntil(
        timeout: TimeInterval,
        pollIntervalNanoseconds: UInt64 = 10_000_000,
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while Date() < deadline {
            if condition() {
                return
            }
            try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }
        XCTFail("Timed out waiting for condition after \(timeout)s")
    }
}

@MainActor
private final class RecordingSettingsPresenter: SettingsUIPresenting {
    var onClientMessage: (@MainActor (UUID, SettingsUIToHostMessage) -> Void)?
    var snapshotProvider: (@MainActor () async -> SettingsHostSnapshot)?

    private(set) var showSettingsPanes: [String?] = []
    private(set) var showIconPickerCount = 0
    private(set) var showDebugConsoleCount = 0
    private(set) var showSoftwareUpdateCount = 0
    private(set) var lastAccessibilityStatus: (isTrusted: Bool, isAdHocSigned: Bool)?
    private(set) var lastEnabled: Bool?
    private(set) var lastLanguage: AppLanguage?
    private(set) var lastPersistenceSnapshot: SettingsPersistenceSnapshot?
    private(set) var updateStatusHistory: [UpdateStatusSnapshot] = []
    private(set) var checkForUpdatesCompletions: [(userInitiated: Bool, outcome: CheckForUpdatesOutcome)] = []
    private(set) var sentMessages: [(UUID, SettingsHostToUIMessage)] = []
    private(set) var broadcastMessages: [SettingsHostToUIMessage] = []
    private(set) var stopCount = 0

    func showSettings(pane: String?) {
        showSettingsPanes.append(pane)
    }

    func showIconPicker(
        initialSpecifier: String?,
        targetItemID: UUID?,
        onSelect: (@MainActor @Sendable (ParsedIconSpecifier) -> Void)?
    ) {
        showIconPickerCount += 1
    }

    func showDebugConsole() {
        showDebugConsoleCount += 1
    }

    func showSoftwareUpdate() {
        showSoftwareUpdateCount += 1
    }

    func notifyAccessibilityChanged(isTrusted: Bool, isAdHocSigned: Bool) {
        lastAccessibilityStatus = (isTrusted, isAdHocSigned)
    }

    func notifyEnabledChanged(_ enabled: Bool) {
        lastEnabled = enabled
    }

    func notifyLanguageChanged(_ language: AppLanguage) {
        lastLanguage = language
    }

    func notifyPersistenceUpdated(_ snapshot: SettingsPersistenceSnapshot) {
        lastPersistenceSnapshot = snapshot
    }

    func notifyUpdateStatusChanged(_ status: UpdateStatusSnapshot) {
        updateStatusHistory.append(status)
    }

    func notifyCheckForUpdatesCompleted(userInitiated: Bool, outcome: CheckForUpdatesOutcome) {
        checkForUpdatesCompletions.append((userInitiated: userInitiated, outcome: outcome))
    }

    func send(_ message: SettingsHostToUIMessage, to clientID: UUID) {
        sentMessages.append((clientID, message))
    }

    func broadcast(_ message: SettingsHostToUIMessage) {
        broadcastMessages.append(message)
    }

    func stop() {
        stopCount += 1
    }

    func simulateClientMessage(_ message: SettingsUIToHostMessage, clientID: UUID = UUID()) {
        onClientMessage?(clientID, message)
    }
}

private final class AccessibilityPromptCounters: @unchecked Sendable {
    private let lock = NSLock()
    private var opens = 0

    var openSettingsCount: Int { lock.withLock { opens } }

    func incrementOpenSettings() {
        lock.withLock { opens += 1 }
    }
}

private final class TrustFlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ value: Bool) { self.value = value }
    func get() -> Bool { lock.withLock { value } }
    func set(_ newValue: Bool) { lock.withLock { value = newValue } }
}

private final class ModeSwitchableCountingBackend: InputEventBackend, @unchecked Sendable {
    private let lock = NSLock()
    private let modeProvider: @Sendable (Int) -> EventMonitorCaptureMode
    private var starts = 0
    private var stops = 0
    private var currentMode: EventMonitorCaptureMode = .unavailable

    init(modesOnStart: [EventMonitorCaptureMode]) {
        self.modeProvider = { startIndex in
            guard !modesOnStart.isEmpty else { return .cgEventTap }
            return modesOnStart[min(startIndex, modesOnStart.count - 1)]
        }
    }

    init(modeProvider: @escaping @Sendable (Int) -> EventMonitorCaptureMode) {
        self.modeProvider = modeProvider
    }

    var startCount: Int { lock.withLock { starts } }
    var stopCount: Int { lock.withLock { stops } }
    var activeCaptureMode: EventMonitorCaptureMode { lock.withLock { currentMode } }

    func start(
        onRawEvent: @escaping @Sendable (RawInputEvent) -> Void,
        onDirectTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) async throws {
        _ = onRawEvent
        _ = onDirectTrigger
        let provider = modeProvider
        lock.withLock {
            currentMode = provider(starts)
            starts += 1
        }
    }

    func stop() async {
        lock.withLock {
            stops += 1
            currentMode = .unavailable
        }
    }
}

private final class CancellableScriptedGrabber: SelectionGrabbing, @unchecked Sendable {
    private let lock = NSLock()
    private var callIndex = 0
    private var cancelledFirst = false

    var firstGrabWasCancelled: Bool { lock.withLock { cancelledFirst } }

    func grabSelection(
        trigger: TriggerKind,
        preferredStrategies: [GrabStrategy],
        environment: EnvironmentContext,
        cancellation: CancellationToken
    ) async throws -> SelectionContext? {
        _ = preferredStrategies
        let idx = lock.withLock { () -> Int in
            let current = callIndex
            callIndex += 1
            return current
        }

        if idx == 0 {
            let deadline = Date(timeIntervalSinceNow: 2.0)
            while Date() < deadline {
                if cancellation.isCancelled {
                    lock.withLock { cancelledFirst = true }
                    throw CancellationError()
                }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            return SelectionContext(
                text: "stale-word",
                trigger: trigger,
                grabStrategy: .accessibility,
                environment: environment,
                canCopy: true
            )
        }

        return SelectionContext(
            text: "fresh-word",
            trigger: trigger,
            grabStrategy: .accessibility,
            environment: environment,
            selectionBounds: ScreenRect(x: 300, y: 410, width: 80, height: 20),
            anchorPoint: environment.mouseLocation,
            canCopy: true
        )
    }
}

private final class ConfigurableDelayBrowserIntegration: BrowserQuerying, @unchecked Sendable {
    private let delaySeconds: TimeInterval
    private let urlString: String

    init(delaySeconds: TimeInterval, urlString: String) {
        self.delaySeconds = delaySeconds
        self.urlString = urlString
    }

    func supportsBundleIdentifier(_ bundleIdentifier: String) -> Bool {
        BuiltInPolicyCatalog.isKnownBrowser(bundleIdentifier: bundleIdentifier)
    }

    func queryActiveTab(bundleIdentifier: String, processIdentifier: Int32?) async throws -> BrowserTabInfo? {
        try await Task.sleep(nanoseconds: UInt64(max(0, delaySeconds) * 1_000_000_000))
        return BrowserTabInfo(
            url: URL(string: urlString),
            title: "Chrome Tab",
            isAddressBarFocused: false
        )
    }
}

private final class ChromiumElectronAXSimulator: AccessibilityInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var wordAfterActivation: String = ""
    private var supportsManual: Bool = true
    private var activatedAttr: String?

    var lastActivatedAttribute: String? {
        lock.withLock { activatedAttr }
    }

    func configure(wordAfterActivation: String, supportsManualAccessibility: Bool) {
        lock.withLock {
            self.wordAfterActivation = wordAfterActivation
            self.supportsManual = supportsManualAccessibility
            self.activatedAttr = nil
        }
    }

    func probeFocusedSelection(
        processIdentifier: Int32?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult {
        AccessibilityProbeResult()
    }

    func probeFocusedSelection(
        processIdentifier: Int32?,
        bundleIdentifier: String?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult {
        let (targetWord, allowManual) = lock.withLock { (wordAfterActivation, supportsManual) }
        var manualOn = false
        var enhancedOn = false

        let activation = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
            bundleIdentifier: bundleIdentifier,
            initialSelectedText: nil,
            hasEnhancedUserInterface: false,
            readBool: { attr in
                attr == "AXManualAccessibility" ? manualOn : enhancedOn
            },
            setBool: { attr, value in
                if attr == "AXManualAccessibility" {
                    guard allowManual else { return false }
                    manualOn = value
                    return true
                }
                if attr == "AXEnhancedUserInterface" {
                    enhancedOn = value
                    return true
                }
                return false
            },
            reprobe: { () -> String? in
                (manualOn || enhancedOn) ? targetWord : nil
            },
            retryWait: { _ in true },
            hasTimeRemaining: { true }
        )

        lock.withLock {
            activatedAttr = activation.activatedAttribute
        }

        return AccessibilityProbeResult(
            selectedText: activation.payload,
            selectionBounds: ScreenRect(x: 280, y: 390, width: 84, height: 20),
            axRole: "AXStaticText",
            hasEnhancedAccessibility: activation.hasEnhancedUserInterface,
            capabilities: AccessibilityCapabilities(canCopy: true)
        )
    }

    func triggerEditCopyMenuItem(processIdentifier: Int32?) async -> Bool { false }
}

private final class MutatingSlowBrowserIntegration: BrowserQuerying, @unchecked Sendable {
    private let onQuery: @Sendable () -> Void

    init(onQuery: @escaping @Sendable () -> Void) {
        self.onQuery = onQuery
    }

    func supportsBundleIdentifier(_ bundleIdentifier: String) -> Bool {
        BuiltInPolicyCatalog.isKnownBrowser(bundleIdentifier: bundleIdentifier)
    }

    func queryActiveTab(bundleIdentifier: String, processIdentifier: Int32?) async throws -> BrowserTabInfo? {
        try? await Task.sleep(nanoseconds: 25_000_000)
        onQuery()
        return BrowserTabInfo(
            url: URL(string: "https://example.com/slow"),
            title: "Slow Tab",
            isAddressBarFocused: false
        )
    }
}

private final class CountingInputEventBackend: InputEventBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var starts = 0
    private var stops = 0

    var startCount: Int { lock.withLock { starts } }
    var stopCount: Int { lock.withLock { stops } }

    func start(
        onRawEvent: @escaping @Sendable (RawInputEvent) -> Void,
        onDirectTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) async throws {
        lock.withLock { starts += 1 }
    }

    func stop() async {
        lock.withLock { stops += 1 }
    }
}

private final class StubCursorDetector: CursorDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var category: CursorCategory
    private let delegate = CursorDetector()

    init(category: CursorCategory = .iBeam) {
        self.category = category
    }

    func setCategory(_ newCategory: CursorCategory) {
        lock.withLock { category = newCategory }
    }

    func classify(_ snapshot: CursorImageSnapshot) -> CursorCategory {
        lock.withLock { category }
    }

    @MainActor
    func currentCursorCategory() -> CursorCategory {
        lock.withLock { category }
    }

    func isSelectionCursorPermitted(
        _ category: CursorCategory,
        trigger: TriggerKind,
        bundleIdentifier: String?
    ) -> Bool {
        delegate.isSelectionCursorPermitted(category, trigger: trigger, bundleIdentifier: bundleIdentifier)
    }
}

private final class StubAccessibilityInspector: AccessibilityInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var probeResult = AccessibilityProbeResult()
    private var editCopyHandler: @Sendable () async -> Bool = { false }

    func setProbeResult(_ result: AccessibilityProbeResult) {
        lock.withLock { probeResult = result }
    }

    func setOnTriggerEditCopy(_ handler: @escaping @Sendable () async -> Bool) {
        lock.withLock { editCopyHandler = handler }
    }

    func probeFocusedSelection(
        processIdentifier: Int32?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult {
        lock.withLock { probeResult }
    }

    func triggerEditCopyMenuItem(processIdentifier: Int32?) async -> Bool {
        let handler = lock.withLock { editCopyHandler }
        return await handler()
    }
}

private final class StubKeyEventPoster: KeyEventPosting, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var copyHandler: @Sendable () async -> Bool = { false }

    var copyCount: Int {
        lock.withLock { count }
    }

    func setOnPostCopy(_ handler: @escaping @Sendable () async -> Bool) {
        lock.withLock { copyHandler = handler }
    }

    func postCopyShortcut() async -> Bool {
        let handler = lock.withLock {
            count += 1
            return copyHandler
        }
        return await handler()
    }
}

private final class StubBrowserIntegration: BrowserQuerying, @unchecked Sendable {
    func supportsBundleIdentifier(_ bundleIdentifier: String) -> Bool {
        BuiltInPolicyCatalog.isKnownBrowser(bundleIdentifier: bundleIdentifier)
    }

    func queryActiveTab(bundleIdentifier: String, processIdentifier: Int32?) async throws -> BrowserTabInfo? {
        BrowserTabInfo(
            url: URL(string: "https://example.com/article"),
            title: "Example Article",
            isAddressBarFocused: false
        )
    }
}

private final class ShimPathScriptRunner: ScriptRunning, @unchecked Sendable {
    private let realRunner: ScriptRunnerService
    private let prependedPath: String
    private let extraEnvironment: [String: String]

    init(
        realRunner: ScriptRunnerService,
        prependedPath: String,
        extraEnvironment: [String: String]
    ) {
        self.realRunner = realRunner
        self.prependedPath = prependedPath
        self.extraEnvironment = extraEnvironment
    }

    func runAppleScript(source: String, arguments: [String], timeout: TimeInterval) async throws -> ScriptRunResult {
        try await realRunner.runAppleScript(source: source, arguments: arguments, timeout: timeout)
    }

    func runShellScript(
        script: String,
        interpreter: String?,
        shellMode: ShellMode,
        environment: [String: String],
        standardInput: String?,
        workingDirectory: URL?,
        timeout: TimeInterval
    ) async throws -> ScriptRunResult {
        var env = environment
        let basePath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "\(prependedPath):\(basePath)"
        for (k, v) in extraEnvironment {
            env[k] = v
        }
        // Use .none so macOS /etc/zprofile path_helper does not reorder PATH ahead of our test shim bin directory.
        return try await realRunner.runShellScript(
            script: script,
            interpreter: interpreter,
            shellMode: .none,
            environment: env,
            standardInput: standardInput,
            workingDirectory: workingDirectory,
            timeout: timeout
        )
    }

    func runShortcut(name: String, inputText: String?, timeout: TimeInterval) async throws -> ScriptRunResult {
        try await realRunner.runShortcut(name: name, inputText: inputText, timeout: timeout)
    }
}

private final class RecordingScriptRunner: ScriptRunning, @unchecked Sendable {
    struct ShellCall: Sendable {
        let script: String
        let shellMode: ShellMode
        let environment: [String: String]
        let standardInput: String?
    }

    private let lock = NSLock()
    private var calls: [ShellCall] = []

    var shellCalls: [ShellCall] {
        lock.withLock { calls }
    }

    func runAppleScript(source: String, arguments: [String], timeout: TimeInterval) async throws -> ScriptRunResult {
        ScriptRunResult(exitCode: 0)
    }

    func runShellScript(
        script: String,
        interpreter: String?,
        shellMode: ShellMode,
        environment: [String: String],
        standardInput: String?,
        workingDirectory: URL?,
        timeout: TimeInterval
    ) async throws -> ScriptRunResult {
        lock.withLock {
            calls.append(ShellCall(
                script: script,
                shellMode: shellMode,
                environment: environment,
                standardInput: standardInput
            ))
        }
        return ScriptRunResult(exitCode: 0, standardOutput: "ok")
    }

    func runShortcut(name: String, inputText: String?, timeout: TimeInterval) async throws -> ScriptRunResult {
        ScriptRunResult(exitCode: 0)
    }
}

private final class LockList<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [T] = []

    var values: [T] {
        lock.withLock { storage }
    }

    func append(_ value: T) {
        lock.withLock { storage.append(value) }
    }
}

private final class StubUpdateReleaseClient: UpdateReleaseChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var release: UpdateReleaseInfo?

    init(release: UpdateReleaseInfo?) {
        self.release = release
    }

    func setRelease(_ newRelease: UpdateReleaseInfo?) {
        lock.withLock { release = newRelease }
    }

    func fetchLatestRelease() async throws -> UpdateReleaseInfo? {
        lock.withLock { release }
    }

    func fetchChecksumsText(from url: URL) async throws -> String {
        ""
    }
}

private final class RecordingUpdateInstaller: AppUpdateInstalling, @unchecked Sendable {
    private let lock = NSLock()
    private var downloads = 0
    private var installs = 0

    var downloadCallCount: Int { lock.withLock { downloads } }
    var installCallCount: Int { lock.withLock { installs } }

    func cachedDMGURL(for release: UpdateReleaseInfo) -> URL? {
        nil
    }

    func downloadAndVerifyDMG(
        for release: UpdateReleaseInfo,
        onProgress: @escaping @Sendable (UpdateProgressInfo) -> Void
    ) async throws -> URL {
        lock.withLock { downloads += 1 }
        onProgress(UpdateProgressInfo(phase: .downloading, downloadedBytes: 100, totalBytes: 200))
        onProgress(UpdateProgressInfo(phase: .verifying, downloadedBytes: 200, totalBytes: 200))
        return FileManager.default.temporaryDirectory.appendingPathComponent(release.dmgAssetName)
    }

    func installAndScheduleRelaunch(dmgURL: URL, release: UpdateReleaseInfo) async throws {
        lock.withLock { installs += 1 }
    }
}
