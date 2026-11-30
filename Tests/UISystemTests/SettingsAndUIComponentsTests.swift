import AppKit
import BobClipCore
import SwiftUI
import XCTest
@testable import UISystem

@MainActor
final class SettingsAndUIComponentsTests: XCTestCase {
    func testSettingsViewModelPaneRoutingAndGeneralDefaults() {
        let suite = "SettingsVMTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = DefaultsStore(defaults: defaults)
        let vm = SettingsViewModel(defaultsStore: store, userDefaults: defaults)

        XCTAssertEqual(vm.selectedPane, .general)
        XCTAssertTrue(vm.selectPane("Actions"))
        XCTAssertEqual(vm.selectedPane, .actions)
        XCTAssertTrue(vm.selectPane("App"))
        XCTAssertEqual(vm.selectedPane, .app)
        XCTAssertTrue(vm.selectPane("general"))
        XCTAssertEqual(vm.selectedPane, .general)
        XCTAssertFalse(vm.selectPane("nonexistent"))

        vm.isEnabled = false
        vm.popupTheme = .dark
        vm.popupPosition = .below
        vm.popupSize = .large
        vm.dragTriggerEnabled = false
        vm.appearHotkey = HotkeyShortcut(keyCode: 35, keyDisplay: "P", modifiers: [.command, .shift])

        XCTAssertFalse(store.isEnabled)
        XCTAssertEqual(store.popupTheme, .dark)
        XCTAssertEqual(store.popupPosition, .below)
        XCTAssertEqual(store.popupSize, .large)
        XCTAssertFalse(store.dragTriggerEnabled)

        // Reloading from same defaults preserves hotkey & preferences
        let reloaded = SettingsViewModel(defaultsStore: store, userDefaults: defaults)
        XCTAssertEqual(reloaded.appearHotkey?.displayString, "⇧⌘P")
        XCTAssertEqual(reloaded.popupTheme, .dark)
    }

    func testSettingsViewModelLayoutTreeOptionsAndRulesMutations() {
        let suite = "SettingsTreeTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let item1 = LayoutItemModel(kind: .action, canonical: "ext.alpha", sortKey: 10, customTitle: "Alpha")
        let item2 = LayoutItemModel(kind: .action, canonical: "ext.beta", sortKey: 20, customTitle: "Beta")

        let pkg = ExtensionPackageSummary(
            id: "ext.alpha",
            name: "Alpha Ext",
            packageURL: URL(fileURLWithPath: "/tmp/alpha.bobclipext"),
            options: [
                ExtensionOptionDefinition(id: "apiKey", label: "API Key", type: .secret),
                ExtensionOptionDefinition(id: "mode", label: "Mode", type: .multiple, defaultValue: .string("fast"), values: ["fast", "accurate"]),
                ExtensionOptionDefinition(id: "extra", label: "Extra Flag", type: .boolean, dependsOn: [RequirementSpec(rawValue: "option-mode=accurate")!])
            ]
        )

        let vm = SettingsViewModel(
            defaultsStore: DefaultsStore(defaults: defaults),
            userDefaults: defaults,
            initialLayoutItems: [item1, item2],
            initialPackages: [pkg]
        )

        // Toggle & reorder
        vm.toggleItemEnabled(id: item1.id)
        XCTAssertFalse(vm.layoutItems[0].enabled)
        XCTAssertTrue(vm.moveItem(id: item2.id, direction: -1))
        XCTAssertEqual(vm.layoutItems[0].id, item2.id)

        // Folder + divider + duplicate + move into folder
        let folder = vm.createFolder(title: "Utilities")
        XCTAssertEqual(folder.kind, .folder)
        let sep = vm.insertDivider(kind: .sectionBreak, afterItemId: folder.id)
        XCTAssertEqual(sep.kind, .sectionBreak)

        let dup = vm.duplicateItem(id: item1.id)
        XCTAssertNotNil(dup)
        XCTAssertEqual(dup?.customTitle, "Alpha Copy")

        XCTAssertTrue(vm.moveItemIntoFolder(itemId: item1.id, folderId: folder.id))
        let updatedFolder = vm.layoutItems.first { $0.id == folder.id }
        XCTAssertEqual(updatedFolder?.children.map(\.id), [item1.id])

        // Extension options & dependsOn & secret toggle
        let extraOpt = pkg.options[2]
        XCTAssertFalse(vm.isOptionVisible(extraOpt, extensionId: "ext.alpha"))
        vm.setOptionValue(.string("accurate"), extensionId: "ext.alpha", optionId: "mode")
        XCTAssertTrue(vm.isOptionVisible(extraOpt, extensionId: "ext.alpha"))

        XCTAssertFalse(vm.isSecretVisible(extensionId: "ext.alpha", optionId: "apiKey"))
        vm.toggleSecretVisibility(extensionId: "ext.alpha", optionId: "apiKey")
        XCTAssertTrue(vm.isSecretVisible(extensionId: "ext.alpha", optionId: "apiKey"))

        // App & Website rules
        vm.appRuleMode = .includeOnly
        vm.addAppRule(bundleIdentifier: "com.apple.Safari", displayName: "Safari")
        XCTAssertEqual(vm.appRules.count, 1)
        XCTAssertEqual(vm.appRules[0].mode, .includeOnly)
        vm.toggleAppRule(id: vm.appRules[0].id)
        XCTAssertFalse(vm.appRules[0].isEnabled)
        vm.removeAppRule(id: vm.appRules[0].id)
        XCTAssertTrue(vm.appRules.isEmpty)

        vm.addWebsiteRule(pattern: "*.example.com")
        XCTAssertEqual(vm.websiteRules.count, 1)
        vm.removeWebsiteRule(id: vm.websiteRules[0].id)
        XCTAssertTrue(vm.websiteRules.isEmpty)
    }

    func testSpinnerDelayAndCancellationToken() async {
        let controller = SpinnerWindowController()
        let token = CancellationToken()

        controller.show(message: "Running", cancellation: token, delay: 0.25)
        // Immediately after show(), panel is pending, not yet visible
        XCTAssertTrue(controller.isPendingOrVisible)
        XCTAssertFalse(controller.isVisible)

        // Cancelling before 0.25s elapses prevents visibility
        controller.hide()
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(controller.isVisible)

        // Clicking cancel triggers CancellationToken
        let secondToken = CancellationToken()
        controller.show(message: "Active", cancellation: secondToken, delay: 0)
        XCTAssertTrue(controller.isVisible)
        controller.cancelTapped()
        XCTAssertTrue(secondToken.isCancelled)
        XCTAssertFalse(controller.isVisible)
    }

    func testDebugConsoleAndSourceViewerViewModels() throws {
        let logger = DebugConsoleLogger(capacity: 50, isPaused: false, showPrivateData: false)
        _ = logger.log(level: .info, category: "UI", message: "Popup opened", privateDetail: "secret-text")
        _ = logger.log(level: .error, category: "Net", message: "Request failed")

        let debugVM = DebugConsoleViewModel(logger: logger)
        XCTAssertEqual(debugVM.entries.count, 2)
        XCTAssertEqual(debugVM.entries[0].privateDetail, DebugConsoleLogger.redactedPlaceholder)

        debugVM.selectedLevel = .error
        XCTAssertEqual(debugVM.filteredEntries.count, 1)
        debugVM.selectedLevel = nil
        debugVM.searchQuery = "popup"
        XCTAssertEqual(debugVM.filteredEntries.count, 1)
        XCTAssertTrue(debugVM.formattedExportText().contains("Popup opened"))

        debugVM.clear()
        XCTAssertTrue(debugVM.entries.isEmpty)

        // Source Viewer
        let pkg = ExtensionPackageSummary(
            id: "com.bobclip.test.upper",
            name: "Uppercase",
            version: "1.0",
            author: "Tester",
            packageURL: URL(fileURLWithPath: "/tmp/Uppercase.bobclipext"),
            entitlements: [.script]
        )
        let file = LoadedPackageFile(
            relativePath: "Config.yaml",
            absoluteURL: URL(fileURLWithPath: "/tmp/Uppercase.bobclipext/Config.yaml"),
            data: Data("#bobclip\nname: Uppercase\n".utf8)
        )
        let sourceVM = SourceViewerViewModel(package: pkg, files: [file])
        XCTAssertEqual(sourceVM.selectedFilePath, "Config.yaml")
        XCTAssertTrue(sourceVM.extensionSnippetSummary.contains("#bobclip"))

        let exportDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportedExt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: exportDir) }
        try sourceVM.exportFiles(to: exportDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportDir.appendingPathComponent("Config.yaml").path))

        // Loading directly from disk folder
        let diskPkg = ExtensionPackageSummary(
            id: "com.bobclip.test.disk",
            name: "DiskExt",
            packageURL: exportDir
        )
        let diskSourceVM = SourceViewerViewModel(package: diskPkg)
        XCTAssertEqual(diskSourceVM.files.count, 1)
        XCTAssertEqual(diskSourceVM.files.first?.relativePath, "Config.yaml")
    }

    func testPopupPanelControllerOverlaysAndIconPickerViewModel() async throws {
        // PopupPanelController show, keyboard navigation, trigger & dismiss
        let panelController = PopupPanelController()
        var triggeredTitle: String?
        let svgData = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><circle cx=\"12\" cy=\"12\" r=\"9\"/></svg>".utf8)
        let iconCtx = PopupPackageIconContext(filesByRelativePath: ["local.svg": svgData])
        let subAction = PopupBarItemDescriptor(
            kind: .action,
            title: "SubAction",
            icon: .localFile(path: "local.svg"),
            iconContext: iconCtx,
            showAsText: true
        )
        let folder = PopupBarItemDescriptor(kind: .folder, title: "MoreTools", children: [subAction])
        let copyAction = PopupBarItemDescriptor(kind: .action, title: "Copy", showAsText: true)
        let context = SelectionContext(
            text: "Hello",
            selectionBounds: ScreenRect(x: 200, y: 200, width: 80, height: 20)
        )

        panelController.show(
            items: [copyAction, folder],
            for: context,
            position: .below,
            onTriggerAction: { item, _ in
                triggeredTitle = item.title
            }
        )
        XCTAssertTrue(panelController.isVisible)
        XCTAssertNotNil(panelController.anchorTarget(forLayoutItemID: copyAction.layoutItemId))

        // Move to folder -> open -> verify `.below` positioning preserved and trigger SubAction
        XCTAssertEqual(panelController.dispatchKeyCommand(.moveRight), .movedSelection(slotId: copyAction.id.uuidString))
        XCTAssertEqual(panelController.dispatchKeyCommand(.moveRight), .movedSelection(slotId: folder.id.uuidString))
        XCTAssertEqual(panelController.dispatchKeyCommand(.moveDown), .openedFolder(folder.id))
        if let anchor = panelController.anchorTarget(forLayoutItemID: subAction.layoutItemId),
           let panelWindow = anchor.view.window {
            XCTAssertLessThan(panelWindow.frame.maxY, 200.5)
        }
        XCTAssertEqual(panelController.dispatchKeyCommand(.selectCurrent), .triggerAction(subAction))
        XCTAssertEqual(triggeredTitle, "SubAction")
        XCTAssertFalse(panelController.isVisible)

        // StatusHUDController & LargeTextWindowController
        let hud = StatusHUDController()
        hud.playSounds = false
        hud.show(style: .success("Copied"), duration: 5.0)
        XCTAssertTrue(hud.isVisible)
        hud.hide()
        XCTAssertFalse(hud.isVisible)

        let largeText = LargeTextWindowController()
        largeText.show(text: "https://example.com", title: "Preview")
        XCTAssertTrue(largeText.isVisible)
        largeText.dismiss()
        XCTAssertFalse(largeText.isVisible)

        // IconPickerViewModel state & Iconify search integration
        let json = try JSONSerialization.data(withJSONObject: [
            "icons": ["mdi:star", "gcp:ignored"],
            "collections": [
                "mdi": ["name": "MDI", "license": ["spdx": "Apache-2.0"]],
                "gcp": ["name": "GCP", "license": ["spdx": "Apache-2.0"]]
            ]
        ])
        let searchService = IconifySearchService(transport: { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (json, response)
        })
        let pickerVM = IconPickerViewModel(
            initialSpecifier: "text:ABCD monospaced circle filled #336699",
            searchService: searchService
        )
        XCTAssertEqual(pickerVM.selectedTab, .monogram)
        XCTAssertEqual(pickerVM.monogramText, "ABC") // Clamped to 3 chars
        XCTAssertTrue(pickerVM.isMonospaced)
        XCTAssertEqual(pickerVM.shape, .circle)
        XCTAssertTrue(pickerVM.isFilled)
        XCTAssertEqual(pickerVM.colorHex, "#336699")
        XCTAssertTrue(pickerVM.specifierString.contains("text:ABC"))

        pickerVM.iconifyQuery = "star"
        await pickerVM.searchIconify()
        XCTAssertEqual(pickerVM.iconifyResults.map(\.id), ["mdi:star"])
    }

    func testSettingsWindowSidebarRemainsConsistentAcrossPanes() {
        let suite = "SettingsLayoutTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = DefaultsStore(defaults: defaults)
        let items = [
            LayoutItemModel(kind: .action, canonical: "app.bobclip.builtin.copy", sortKey: 1, enabled: true),
            LayoutItemModel(kind: .action, canonical: "app.bobclip.builtin.search", sortKey: 2, enabled: true)
        ]
        let vm = SettingsViewModel(
            defaultsStore: store,
            userDefaults: defaults,
            initialLayoutItems: items
        )
        let controller = SettingsWindowController(viewModel: vm)
        guard let window = controller.window, let contentView = window.contentView else {
            return XCTFail("Missing SettingsWindowController content view")
        }

        func findSplitViews(in root: NSView) -> [NSSplitView] {
            var results: [NSSplitView] = []
            if let split = root as? NSSplitView {
                results.append(split)
            }
            for child in root.subviews {
                results.append(contentsOf: findSplitViews(in: child))
            }
            return results
        }

        func sidebarFrame(for pane: SettingsPane) -> (splitCount: Int, frame: NSRect?) {
            vm.selectedPane = pane
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.layoutIfNeeded()
            contentView.layoutSubtreeIfNeeded()
            let splits = findSplitViews(in: contentView)
            let primarySidebar = splits.first?.arrangedSubviews.first?.frame
            return (splits.count, primarySidebar)
        }

        let general = sidebarFrame(for: .general)
        let actions = sidebarFrame(for: .actions)
        let app = sidebarFrame(for: .app)
        let about = sidebarFrame(for: .about)

        XCTAssertLessThanOrEqual(actions.splitCount, 1, "Actions pane must not nest an extra NSSplitView inside NavigationSplitView detail")
        XCTAssertLessThanOrEqual(general.splitCount, 1)
        XCTAssertLessThanOrEqual(app.splitCount, 1)
        XCTAssertLessThanOrEqual(about.splitCount, 1)

        if let genFrame = general.frame, let actFrame = actions.frame, let appFrame = app.frame, let aboutFrame = about.frame {
            XCTAssertEqual(genFrame.minX, actFrame.minX, accuracy: 0.5)
            XCTAssertEqual(genFrame.minX, appFrame.minX, accuracy: 0.5)
            XCTAssertEqual(genFrame.minX, aboutFrame.minX, accuracy: 0.5)
            XCTAssertEqual(genFrame.width, actFrame.width, accuracy: 0.5)
            XCTAssertEqual(genFrame.width, appFrame.width, accuracy: 0.5)
            XCTAssertEqual(genFrame.width, aboutFrame.width, accuracy: 0.5)
        }
    }

    func testSettingsViewModelAccessibilityRefreshAndResetFlow() async {
        let suite = "SettingsAXResetTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        final class FlagBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value: Bool
            init(_ value: Bool) { self.value = value }
            func get() -> Bool { lock.withLock { value } }
            func set(_ v: Bool) { lock.withLock { value = v } }
        }
        final class ResetRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var ids: [String] = []
            var recordedIDs: [String] { lock.withLock { ids } }
            func record(_ id: String) { lock.withLock { ids.append(id) } }
        }

        let trustBox = FlagBox(false)
        let adHocBox = FlagBox(true)
        let recorder = ResetRecorder()
        var openedSettingsCount = 0
        var refreshCallbackCount = 0

        let vm = SettingsViewModel(
            defaultsStore: DefaultsStore(defaults: defaults),
            userDefaults: defaults,
            accessibilityTrustProvider: { trustBox.get() },
            adHocSignatureProvider: { adHocBox.get() },
            accessibilityPermissionResetter: { bundleID in
                recorder.record(bundleID)
                return true
            },
            accessibilitySettingsOpener: {
                openedSettingsCount += 1
            },
            bundleIdentifier: "  com.bobclip.app  "
        )
        vm.onRefreshAccessibility = {
            refreshCallbackCount += 1
        }

        XCTAssertFalse(vm.isAccessibilityTrusted)
        XCTAssertTrue(vm.isAdHocSigned)
        XCTAssertFalse(vm.isResettingAccessibilityPermission)
        // Smoke-check live SecCode ad-hoc signature inspection does not crash.
        _ = SettingsViewModel.currentProcessIsAdHocSigned()

        let didReset = await vm.resetAccessibilityPermissionAndOpenSettings()
        XCTAssertTrue(didReset)
        XCTAssertFalse(vm.isResettingAccessibilityPermission)
        XCTAssertEqual(recorder.recordedIDs, ["com.bobclip.app"])
        XCTAssertEqual(openedSettingsCount, 1)
        XCTAssertEqual(refreshCallbackCount, 1)

        // Transitioning trust false -> true -> false updates published state immediately.
        trustBox.set(true)
        adHocBox.set(false)
        vm.refreshAccessibilityStatus()
        XCTAssertTrue(vm.isAccessibilityTrusted)
        XCTAssertFalse(vm.isAdHocSigned)

        trustBox.set(false)
        vm.refreshAccessibilityStatus()
        XCTAssertFalse(vm.isAccessibilityTrusted)

        // Empty/whitespace bundle identifier skips resetter safely, marks reset failed, and still opens Settings.
        let emptyRecorder = ResetRecorder()
        var emptyOpenedCount = 0
        let emptyVM = SettingsViewModel(
            defaultsStore: DefaultsStore(defaults: defaults),
            userDefaults: defaults,
            accessibilityTrustProvider: { false },
            adHocSignatureProvider: { true },
            accessibilityPermissionResetter: { bundleID in
                emptyRecorder.record(bundleID)
                return true
            },
            accessibilitySettingsOpener: {
                emptyOpenedCount += 1
            },
            bundleIdentifier: "   "
        )
        let emptyResult = await emptyVM.resetAccessibilityPermissionAndOpenSettings()
        XCTAssertFalse(emptyResult)
        XCTAssertTrue(emptyVM.accessibilityResetFailed)
        XCTAssertTrue(emptyRecorder.recordedIDs.isEmpty)
        XCTAssertEqual(emptyOpenedCount, 1)

        // When trust is later granted, failure flag clears automatically.
        emptyVM.isAccessibilityTrusted = true
        XCTAssertFalse(emptyVM.accessibilityResetFailed)

        // Failed resetter surfaces accessibilityResetFailed = true; subsequent success clears it.
        let resetShouldSucceed = FlagBox(false)
        let failThenSucceedVM = SettingsViewModel(
            defaultsStore: DefaultsStore(defaults: defaults),
            userDefaults: defaults,
            accessibilityTrustProvider: { false },
            adHocSignatureProvider: { true },
            accessibilityPermissionResetter: { _ in resetShouldSucceed.get() },
            accessibilitySettingsOpener: {},
            bundleIdentifier: "com.bobclip.app"
        )
        let firstReset = await failThenSucceedVM.resetAccessibilityPermissionAndOpenSettings()
        XCTAssertFalse(firstReset)
        XCTAssertTrue(failThenSucceedVM.accessibilityResetFailed)

        resetShouldSucceed.set(true)
        let secondReset = await failThenSucceedVM.resetAccessibilityPermissionAndOpenSettings()
        XCTAssertTrue(secondReset)
        XCTAssertFalse(failThenSucceedVM.accessibilityResetFailed)
    }

    func testRunProcessWithTimeoutHandlesSuccessFailureTimeoutAndMissingExecutable() async {
        let ok = await SettingsViewModel.runProcessWithTimeout(
            executablePath: "/usr/bin/true",
            arguments: [],
            timeoutSeconds: 2.0
        )
        XCTAssertTrue(ok)

        let fail = await SettingsViewModel.runProcessWithTimeout(
            executablePath: "/usr/bin/false",
            arguments: [],
            timeoutSeconds: 2.0
        )
        XCTAssertFalse(fail)

        let start = CFAbsoluteTimeGetCurrent()
        let timedOut = await SettingsViewModel.runProcessWithTimeout(
            executablePath: "/bin/sleep",
            arguments: ["5"],
            timeoutSeconds: 0.15
        )
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertFalse(timedOut)
        XCTAssertLessThan(elapsed, 1.5, "Hung process must be terminated promptly when timeout elapses")

        let missing = await SettingsViewModel.runProcessWithTimeout(
            executablePath: "/nonexistent/bobclip-missing-binary",
            arguments: [],
            timeoutSeconds: 1.0
        )
        XCTAssertFalse(missing)
    }

    func testSettingsWindowControllerRefreshesAccessibilityOnWindowKeyAndAppActive() async throws {
        let suite = "SettingsWCAXTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        final class FlagBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value: Bool
            init(_ value: Bool) { self.value = value }
            func get() -> Bool { lock.withLock { value } }
            func set(_ v: Bool) { lock.withLock { value = v } }
        }

        let trustBox = FlagBox(false)
        let vm = SettingsViewModel(
            defaultsStore: DefaultsStore(defaults: defaults),
            userDefaults: defaults,
            accessibilityTrustProvider: { trustBox.get() }
        )
        let controller = SettingsWindowController(viewModel: vm)
        let window = try XCTUnwrap(controller.window)
        defer { controller.close() }

        XCTAssertFalse(vm.isAccessibilityTrusted)

        // When window becomes key, accessibility status refreshes immediately.
        trustBox.set(true)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        let keyDeadline = Date(timeIntervalSinceNow: 1.0)
        while !vm.isAccessibilityTrusted && Date() < keyDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(vm.isAccessibilityTrusted)

        // When window is visible and app becomes active (returning from System Settings), status refreshes.
        controller.showSettings(pane: "General")
        trustBox.set(false)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        let activeDeadline = Date(timeIntervalSinceNow: 1.0)
        while vm.isAccessibilityTrusted && Date() < activeDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(vm.isAccessibilityTrusted)

        // When window is closed, didBecomeActive does not spuriously refresh SettingsWindowController.
        controller.close()
        trustBox.set(true)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(vm.isAccessibilityTrusted)
    }

    func testGeneralSettingsAccessibilityRowFitsCleanlyAtMinimumWidthAcrossLocales() throws {
        let originalLanguage = BobClipL10n.shared.currentLanguage
        defer { BobClipL10n.shared.setLanguage(originalLanguage) }

        let constrainedWidth: CGFloat = 520

        for lang in [AppLanguage.english, .spanish, .simplifiedChinese, .traditionalChineseHK] {
            let suite = "SettingsAXLayout-\(lang.rawValue)-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }

            let store = DefaultsStore(defaults: defaults)
            store.appLanguage = lang
            BobClipL10n.shared.setLanguage(lang)

            let vm = SettingsViewModel(
                defaultsStore: store,
                userDefaults: defaults,
                accessibilityTrustProvider: { false },
                adHocSignatureProvider: { true }
            )
            let controller = SettingsWindowController(viewModel: vm)
            let window = try XCTUnwrap(controller.window)
            defer { controller.close() }

            window.setContentSize(NSSize(width: 780, height: 520))
            let contentView = try XCTUnwrap(window.contentView)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.layoutIfNeeded()
            contentView.layoutSubtreeIfNeeded()

            // Verify rendering SettingsWindowController at minimum width succeeds cleanly.
            let bitmap = try XCTUnwrap(contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds))
            contentView.cacheDisplay(in: contentView.bounds, to: bitmap)
            XCTAssertGreaterThanOrEqual(bitmap.pixelsWide, 780)
            XCTAssertGreaterThanOrEqual(bitmap.pixelsHigh, 520)

            let unauthorizedHost = NSHostingController(rootView: AccessibilityPermissionRowView(viewModel: vm))
            let unauthorizedSize = unauthorizedHost.sizeThatFits(in: CGSize(width: constrainedWidth, height: 400))
            XCTAssertGreaterThan(unauthorizedSize.width, 100, "Unauthorized row width too narrow in \(lang.rawValue)")
            XCTAssertLessThanOrEqual(
                unauthorizedSize.width,
                constrainedWidth + 1.0,
                "Unauthorized Accessibility row overflowed 520pt in \(lang.rawValue): \(unauthorizedSize.width)"
            )
            XCTAssertGreaterThan(unauthorizedSize.height, 40, "Expected hint + Reset row height in \(lang.rawValue)")

            let trustedVM = SettingsViewModel(
                defaultsStore: store,
                userDefaults: defaults,
                accessibilityTrustProvider: { true },
                adHocSignatureProvider: { true }
            )
            let authorizedHost = NSHostingController(rootView: AccessibilityPermissionRowView(viewModel: trustedVM))
            let authorizedSize = authorizedHost.sizeThatFits(in: CGSize(width: constrainedWidth, height: 400))
            XCTAssertGreaterThan(authorizedSize.width, 100, "Authorized row width too narrow in \(lang.rawValue)")
            XCTAssertLessThanOrEqual(
                authorizedSize.width,
                constrainedWidth + 1.0,
                "Authorized Accessibility row overflowed 520pt in \(lang.rawValue): \(authorizedSize.width)"
            )
            XCTAssertGreaterThan(authorizedSize.height, 18)
            XCTAssertGreaterThan(
                unauthorizedSize.height,
                authorizedSize.height,
                "Expected unauthorized row with ad-hoc hint + Reset button to be taller than authorized row in \(lang.rawValue)"
            )
        }
    }

    func testAboutSettingsPaneRendersVersionBuildSummaryAndLinksAcrossLocales() throws {
        XCTAssertEqual(SettingsPane(paneName: "About"), .about)
        XCTAssertEqual(SettingsPane(paneName: "关于"), .about)
        XCTAssertEqual(SettingsPane(paneName: "關於"), .about)
        XCTAssertEqual(SettingsPane(paneName: "Acerca de"), .about)

        let previousLang = BobClipL10n.shared.currentLanguage
        defer { BobClipL10n.shared.setLanguage(previousLang) }

        for lang in [AppLanguage.english, .spanish, .simplifiedChinese, .traditionalChineseHK] {
            BobClipL10n.shared.setLanguage(lang)
            let aboutHost = NSHostingController(rootView: AboutSettingsPane())
            let fitted = aboutHost.sizeThatFits(in: CGSize(width: 580, height: 500))
            XCTAssertGreaterThan(fitted.width, 180, "About pane too narrow in \(lang.rawValue)")
            XCTAssertLessThanOrEqual(fitted.width, 580, "About pane overflowed width in \(lang.rawValue)")
            XCTAssertGreaterThan(fitted.height, 180, "About pane too short in \(lang.rawValue)")
            XCTAssertLessThanOrEqual(fitted.height, 500, "About pane overflowed height in \(lang.rawValue)")
        }
    }

    func testPopupPanelMultiClickContinuationDefersDismissAndUpdatesInPlaceWithoutFlash() async throws {
        let panelController = PopupPanelController()
        panelController.deferredMultiClickDismissDuration = 0.25
        let copyAction = PopupBarItemDescriptor(kind: .action, title: "Copy", showAsText: true)
        let wordContext = SelectionContext(
            text: "word",
            trigger: .multiClick,
            selectionBounds: ScreenRect(x: 200, y: 200, width: 60, height: 20),
            anchorPoint: ScreenPoint(x: 220, y: 210)
        )

        panelController.show(
            items: [copyAction],
            for: wordContext,
            position: .above,
            onTriggerAction: { _, _ in }
        )
        XCTAssertTrue(panelController.isVisible)
        XCTAssertFalse(panelController.hasPendingDeferredDismiss)

        // 1. Third-click mouseDown near the active selection defers dismiss so the popup does not blink out.
        panelController.handleOutsideMouseEvent(
            screenPoint: NSPoint(x: 222, y: 211),
            eventType: .leftMouseDown,
            clickCount: 3
        )
        XCTAssertTrue(panelController.isVisible)
        XCTAssertTrue(panelController.hasPendingDeferredDismiss)

        // 2. Follow-up show(...) for the expanded paragraph cancels the deferred dismiss and updates in-place.
        let paragraphContext = SelectionContext(
            text: "Full triple-clicked paragraph sentence.",
            trigger: .multiClick,
            selectionBounds: ScreenRect(x: 200, y: 200, width: 320, height: 20),
            anchorPoint: ScreenPoint(x: 222, y: 211)
        )
        panelController.show(
            items: [copyAction],
            for: paragraphContext,
            position: .above,
            onTriggerAction: { _, _ in }
        )
        XCTAssertTrue(panelController.isVisible)
        XCTAssertFalse(panelController.hasPendingDeferredDismiss)

        // 3. Ordinary single click outside the popup dismisses immediately.
        panelController.handleOutsideMouseEvent(
            screenPoint: NSPoint(x: 222, y: 211),
            eventType: .leftMouseDown,
            clickCount: 1
        )
        XCTAssertFalse(panelController.isVisible)
        XCTAssertFalse(panelController.hasPendingDeferredDismiss)
    }

    func testSettingsViewModelResolvesDistinctDefaultBuiltInIconsAndExtensionAssets() throws {
        let suite = "SettingsIconsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let builtInCanonicals = [
            "app.bobclip.builtin.copy",
            "app.bobclip.builtin.cut",
            "app.bobclip.builtin.paste",
            "app.bobclip.builtin.search",
            "app.bobclip.builtin.openlink",
            "app.bobclip.builtin.lookup",
            "app.bobclip.builtin.revealfile",
            "app.bobclip.builtin.spelling"
        ]
        var items = builtInCanonicals.enumerated().map { index, canonical in
            LayoutItemModel(
                kind: .action,
                canonical: canonical,
                sortKey: Decimal((index + 1) * 10),
                enabled: true,
                customIcon: nil
            )
        }

        let extID = "com.example.bundled.translator"
        let svgData = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><rect x=\"3\" y=\"3\" width=\"18\" height=\"18\" fill=\"currentColor\"/></svg>".utf8)
        let extPkg = ExtensionPackageSummary(
            id: extID,
            name: "Bundled Translator",
            icon: .bundle(path: "translator.svg"),
            packageURL: URL(fileURLWithPath: "/tmp/translator.bobclipext"),
            isBuiltIn: false,
            actions: [
                ActionDefinition(
                    id: "\(extID).action",
                    extensionIdentifier: extID,
                    actionIdentifier: "translate",
                    title: "Translate",
                    icon: .bundle(path: "icon.svg"),
                    kind: .custom(name: "translate")
                )
            ]
        )
        let extItem = LayoutItemModel(kind: .action, canonical: extID, sortKey: 90, enabled: true, customIcon: nil)
        items.append(extItem)

        let vm = SettingsViewModel(
            defaultsStore: DefaultsStore(defaults: defaults),
            userDefaults: defaults,
            initialLayoutItems: items,
            initialPackages: [extPkg]
        )
        vm.filesByExtensionID[extID] = [
            LoadedPackageFile(
                relativePath: "icon.svg",
                absoluteURL: URL(fileURLWithPath: "/tmp/translator.bobclipext/icon.svg"),
                data: svgData
            ),
            LoadedPackageFile(
                relativePath: "translator.svg",
                absoluteURL: URL(fileURLWithPath: "/tmp/translator.bobclipext/translator.svg"),
                data: svgData
            )
        ]

        // All 8 unconfigured built-in items must resolve to 8 distinct non-sparkles SF Symbols even without packages loaded.
        var resolvedBuiltInSymbols = Set<String>()
        for builtInItem in items.prefix(8) {
            let effective = try XCTUnwrap(vm.effectiveIcon(for: builtInItem))
            guard case .symbol(let name, _) = effective else {
                return XCTFail("Expected SF Symbol for \(builtInItem.canonical)")
            }
            XCTAssertNotEqual(name, "sparkles")
            XCTAssertNotEqual(name, "folder")
            XCTAssertTrue(resolvedBuiltInSymbols.insert(name).inserted, "Duplicate default icon '\(name)' for \(builtInItem.canonical)")
            XCTAssertFalse(vm.hasCustomIconOverride(for: builtInItem))
            XCTAssertNotNil(vm.renderImmediateItemIcon(for: builtInItem, pointSize: 16))
        }
        XCTAssertEqual(resolvedBuiltInSymbols.count, 8)

        // Bundled file-backed extension resolves its package/action asset and renders synchronously.
        XCTAssertEqual(vm.effectiveIcon(for: extItem), .bundle(path: "icon.svg"))
        XCTAssertFalse(vm.hasCustomIconOverride(for: extItem))
        let renderedExt = vm.renderImmediateItemIcon(for: extItem, pointSize: 16)
        XCTAssertNotNil(renderedExt)

        // Setting a custom icon marks override and clearing it restores the default icon.
        let copyItemID = items[0].id
        vm.updateItem(id: copyItemID, title: nil, customIcon: .symbol(name: "star"))
        let customized = try XCTUnwrap(vm.layoutItems.first { $0.id == copyItemID })
        XCTAssertEqual(vm.effectiveIcon(for: customized), .symbol(name: "star"))
        XCTAssertTrue(vm.hasCustomIconOverride(for: customized))

        vm.clearItemCustomIcon(id: copyItemID)
        let restored = try XCTUnwrap(vm.layoutItems.first { $0.id == copyItemID })
        XCTAssertEqual(vm.effectiveIcon(for: restored), .symbol(name: "doc.on.doc"))
        XCTAssertFalse(vm.hasCustomIconOverride(for: restored))
    }
}
