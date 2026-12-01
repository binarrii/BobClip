import Darwin
import Foundation
import os
import XCTest
@testable import BobClipCore

final class SettingsIPCAndModelsTests: XCTestCase {
    // MARK: - SettingsPane

    func testSettingsPanePropertiesAliasesAndCodable() throws {
        XCTAssertEqual(SettingsPane.allCases, [.general, .actions, .app, .about])
        XCTAssertEqual(SettingsPane.general.id, "General")
        XCTAssertEqual(SettingsPane.actions.id, "Actions")
        XCTAssertEqual(SettingsPane.app.id, "App")
        XCTAssertEqual(SettingsPane.about.id, "About")

        XCTAssertEqual(SettingsPane.general.symbolName, "gearshape")
        XCTAssertEqual(SettingsPane.actions.symbolName, "square.grid.2x2")
        XCTAssertEqual(SettingsPane.app.symbolName, "app.badge")
        XCTAssertEqual(SettingsPane.about.symbolName, "info.circle")

        for pane in SettingsPane.allCases {
            XCTAssertFalse(pane.displayTitle.isEmpty)
            let data = try JSONEncoder().encode(pane)
            let decoded = try JSONDecoder().decode(SettingsPane.self, from: data)
            XCTAssertEqual(decoded, pane)
        }

        // English, Spanish, Simplified & Traditional Chinese aliases
        XCTAssertEqual(SettingsPane(paneName: "General"), .general)
        XCTAssertEqual(SettingsPane(paneName: "  general "), .general)
        XCTAssertEqual(SettingsPane(paneName: "通用"), .general)
        XCTAssertEqual(SettingsPane(paneName: "一般"), .general)

        XCTAssertEqual(SettingsPane(paneName: "Actions"), .actions)
        XCTAssertEqual(SettingsPane(paneName: "extensions"), .actions)
        XCTAssertEqual(SettingsPane(paneName: "layout"), .actions)
        XCTAssertEqual(SettingsPane(paneName: "Acciones"), .actions)
        XCTAssertEqual(SettingsPane(paneName: "操作"), .actions)
        XCTAssertEqual(SettingsPane(paneName: "動作"), .actions)

        XCTAssertEqual(SettingsPane(paneName: "App"), .app)
        XCTAssertEqual(SettingsPane(paneName: "Apps"), .app)
        XCTAssertEqual(SettingsPane(paneName: "Apps & Rules"), .app)
        XCTAssertEqual(SettingsPane(paneName: "rules"), .app)
        XCTAssertEqual(SettingsPane(paneName: "Apps y reglas"), .app)
        XCTAssertEqual(SettingsPane(paneName: "应用与规则"), .app)
        XCTAssertEqual(SettingsPane(paneName: "應用程式與規則"), .app)

        XCTAssertEqual(SettingsPane(paneName: "About"), .about)
        XCTAssertEqual(SettingsPane(paneName: "Acerca"), .about)
        XCTAssertEqual(SettingsPane(paneName: "Acerca de"), .about)
        XCTAssertEqual(SettingsPane(paneName: "关于"), .about)
        XCTAssertEqual(SettingsPane(paneName: "關於"), .about)

        XCTAssertNil(SettingsPane(paneName: "unknown-pane"))
        XCTAssertNil(SettingsPane(paneName: ""))
    }

    // MARK: - HotkeyShortcut

    func testHotkeyShortcutDisplayAndUserDefaultsRoundTrip() throws {
        let suiteName = "com.bobclip.tests.hotkey.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(HotkeyShortcut.appearDefaultsKey, "BobClipAppearHotkey")
        XCTAssertEqual(HotkeyShortcut.popupAgainDefaultsKey, "BobClipPopupAgainHotkey")

        let shortcut = HotkeyShortcut(
            keyCode: 35,
            keyDisplay: "p",
            modifiers: [.command, .shift, .option, .control]
        )
        XCTAssertEqual(shortcut.displayString, "⌃⌥⇧⌘P")

        XCTAssertNil(HotkeyShortcut.load(from: defaults, key: HotkeyShortcut.appearDefaultsKey))

        HotkeyShortcut.save(shortcut, to: defaults, key: HotkeyShortcut.appearDefaultsKey)
        let loaded = HotkeyShortcut.load(from: defaults, key: HotkeyShortcut.appearDefaultsKey)
        XCTAssertEqual(loaded, shortcut)

        // Saving nil clears the entry
        HotkeyShortcut.save(nil, to: defaults, key: HotkeyShortcut.appearDefaultsKey)
        XCTAssertNil(HotkeyShortcut.load(from: defaults, key: HotkeyShortcut.appearDefaultsKey))

        // Corrupt data returns nil gracefully
        defaults.set(Data("not-json".utf8), forKey: HotkeyShortcut.popupAgainDefaultsKey)
        XCTAssertNil(HotkeyShortcut.load(from: defaults, key: HotkeyShortcut.popupAgainDefaultsKey))
    }

    // MARK: - HostAppMetadata & AppInfo

    func testHostAppMetadataAndAppInfoConstants() throws {
        XCTAssertEqual(AppInfo.settingsAppBundleIdentifier, "com.bobclip.app.settings")
        XCTAssertEqual(AppInfo.settingsExecutableName, "BobClipSettings")
        _ = AppInfo.sharedUserDefaults

        let metadata = HostAppMetadata(
            version: "1.2.3",
            buildNumber: "42",
            gitCommit: "abcdef1",
            buildTimestamp: "2026-12-01 06:00",
            isAdHocSigned: true
        )
        XCTAssertEqual(metadata.buildSummaryString, "v1.2.3 (abcdef1) 2026-12-01 06:00")

        let encoded = try JSONEncoder().encode(metadata)
        let decoded = try JSONDecoder().decode(HostAppMetadata.self, from: encoded)
        XCTAssertEqual(decoded, metadata)

        let current = HostAppMetadata.current(isAdHocSigned: true)
        XCTAssertEqual(current.version, AppInfo.version)
        XCTAssertEqual(current.buildNumber, AppInfo.buildNumber)
        XCTAssertEqual(current.gitCommit, AppInfo.gitCommitShortSHA)
        XCTAssertTrue(current.isAdHocSigned)
        XCTAssertFalse(current.buildSummaryString.isEmpty)
    }

    // MARK: - LayoutTreeMutator

    func testLayoutTreeMutatorNormalizeHexColor() {
        XCTAssertEqual(LayoutTreeMutator.normalizeHexColor("#f0a"), "#FF00AA")
        XCTAssertEqual(LayoutTreeMutator.normalizeHexColor("f0a"), "#FF00AA")
        XCTAssertEqual(LayoutTreeMutator.normalizeHexColor("  #1a2b3c \n"), "#1A2B3C")
        XCTAssertEqual(LayoutTreeMutator.normalizeHexColor("1a2b3c"), "#1A2B3C")

        XCTAssertNil(LayoutTreeMutator.normalizeHexColor(nil))
        XCTAssertNil(LayoutTreeMutator.normalizeHexColor(""))
        XCTAssertNil(LayoutTreeMutator.normalizeHexColor("   "))
        XCTAssertNil(LayoutTreeMutator.normalizeHexColor("#"))
        XCTAssertNil(LayoutTreeMutator.normalizeHexColor("#12"))
        XCTAssertNil(LayoutTreeMutator.normalizeHexColor("#1234"))
        XCTAssertNil(LayoutTreeMutator.normalizeHexColor("#1234567"))
        XCTAssertNil(LayoutTreeMutator.normalizeHexColor("#12345678"))
        XCTAssertNil(LayoutTreeMutator.normalizeHexColor("#GGGGGG"))
    }

    func testLayoutTreeMutatorAllMutations() throws {
        let a = LayoutItemModel(kind: .action, canonical: "ext.a", sortKey: 1, customTitle: "Alpha")
        let b = LayoutItemModel(kind: .action, canonical: "ext.b", sortKey: 2, customTitle: "Beta")
        let c = LayoutItemModel(kind: .action, canonical: "ext.c", sortKey: 3, customTitle: "Gamma")
        var items = [a, b, c]

        // Resequence
        LayoutTreeMutator.resequenceSortKeys(&items)
        XCTAssertEqual(items.map(\.sortKey), [10, 20, 30])

        // Find & toggle
        XCTAssertEqual(LayoutTreeMutator.findItem(id: b.id, in: items)?.canonical, "ext.b")
        XCTAssertNil(LayoutTreeMutator.findItem(id: UUID(), in: items))
        LayoutTreeMutator.toggleItemEnabled(id: b.id, in: &items)
        XCTAssertEqual(LayoutTreeMutator.findItem(id: b.id, in: items)?.enabled, false)

        // Move item up/down & boundary checks
        XCTAssertFalse(LayoutTreeMutator.moveItem(id: a.id, direction: 0, in: &items))
        XCTAssertFalse(LayoutTreeMutator.moveItem(id: a.id, direction: -1, in: &items))
        XCTAssertTrue(LayoutTreeMutator.moveItem(id: b.id, direction: -1, in: &items))
        XCTAssertEqual(items.map(\.id), [b.id, a.id, c.id])
        XCTAssertEqual(items.map(\.sortKey), [10, 20, 30])

        // Move root items
        LayoutTreeMutator.moveRootItems(fromOffsets: IndexSet(integer: 2), toOffset: 0, in: &items)
        XCTAssertEqual(items.map(\.id), [c.id, b.id, a.id])
        XCTAssertEqual(items.map(\.sortKey), [10, 20, 30])

        // Create folder after specific item
        let folder = LayoutTreeMutator.createFolder(title: "Tools", afterItemId: c.id, in: &items)
        XCTAssertEqual(folder.kind, .folder)
        XCTAssertEqual(folder.customTitle, "Tools")
        XCTAssertEqual(items[1].id, folder.id)

        // Insert dividers (valid + fallback to .separator)
        let section = LayoutTreeMutator.insertDivider(kind: .sectionBreak, afterItemId: folder.id, in: &items)
        XCTAssertEqual(section.kind, .sectionBreak)
        XCTAssertEqual(items[2].id, section.id)

        let fallbackDivider = LayoutTreeMutator.insertDivider(kind: .action, afterItemId: section.id, in: &items)
        XCTAssertEqual(fallbackDivider.kind, .separator)
        XCTAssertEqual(fallbackDivider.canonical, LayoutItemKind.separator.rawValue)

        // Move items into folder + cycle/self guards
        XCTAssertFalse(LayoutTreeMutator.moveItemIntoFolder(itemId: folder.id, folderId: folder.id, in: &items))
        XCTAssertTrue(LayoutTreeMutator.moveItemIntoFolder(itemId: a.id, folderId: folder.id, in: &items))
        XCTAssertTrue(LayoutTreeMutator.moveItemIntoFolder(itemId: b.id, folderId: folder.id, in: &items))

        let nestedFolder = LayoutTreeMutator.createFolder(title: "Nested", parentId: folder.id, afterItemId: a.id, in: &items)
        XCTAssertEqual(LayoutTreeMutator.findItem(id: nestedFolder.id, in: items)?.parentId, folder.id)
        // Moving parent folder into its own descendant must be rejected
        XCTAssertFalse(LayoutTreeMutator.moveItemIntoFolder(itemId: folder.id, folderId: nestedFolder.id, in: &items))

        // Move nested child inside folder
        XCTAssertTrue(LayoutTreeMutator.moveItem(id: b.id, direction: -1, in: &items))
        let folderAfterMove = try XCTUnwrap(LayoutTreeMutator.findItem(id: folder.id, in: items))
        XCTAssertEqual(folderAfterMove.children.map(\.id), [a.id, b.id, nestedFolder.id])
        XCTAssertEqual(folderAfterMove.children.map(\.sortKey), [10, 20, 30])

        // Duplicate folder with children
        let duplicatedFolder = try XCTUnwrap(LayoutTreeMutator.duplicateItem(id: folder.id, in: &items))
        XCTAssertNotEqual(duplicatedFolder.id, folder.id)
        XCTAssertEqual(duplicatedFolder.customTitle, "Tools Copy")
        XCTAssertEqual(duplicatedFolder.children.count, 3)
        XCTAssertNotEqual(duplicatedFolder.children[0].id, a.id)
        XCTAssertEqual(duplicatedFolder.children[0].parentId, duplicatedFolder.id)
        XCTAssertNil(LayoutTreeMutator.duplicateItem(id: UUID(), in: &items))

        // Update item properties, colorHex gating, and divider kind mutation
        LayoutTreeMutator.setItemColorHex(id: c.id, colorHex: "0af", in: &items)
        XCTAssertEqual(LayoutTreeMutator.findItem(id: c.id, in: items)?.options["colorHex"], .string("#00AAFF"))

        // updateColorHex = false preserves existing colorHex
        LayoutTreeMutator.updateItem(
            id: c.id,
            title: "  Gamma Updated  ",
            presentation: .iconAndText,
            normalizedColorHex: nil,
            updateColorHex: false,
            customIcon: .symbol(name: "star"),
            in: &items
        )
        let updatedC = try XCTUnwrap(LayoutTreeMutator.findItem(id: c.id, in: items))
        XCTAssertEqual(updatedC.customTitle, "Gamma Updated")
        XCTAssertEqual(updatedC.presentation, .iconAndText)
        XCTAssertEqual(updatedC.options["colorHex"], .string("#00AAFF"))
        XCTAssertEqual(updatedC.customIcon, .symbol(name: "star"))

        // updateColorHex = true with nil clears colorHex
        LayoutTreeMutator.updateItem(
            id: c.id,
            title: nil,
            normalizedColorHex: nil,
            updateColorHex: true,
            in: &items
        )
        XCTAssertNil(LayoutTreeMutator.findItem(id: c.id, in: items)?.options["colorHex"])

        // Divider kind update works for divider kinds, ignored for .action
        LayoutTreeMutator.updateItem(id: section.id, title: nil, kind: .pageBreak, in: &items)
        XCTAssertEqual(LayoutTreeMutator.findItem(id: section.id, in: items)?.kind, .pageBreak)
        XCTAssertEqual(LayoutTreeMutator.findItem(id: section.id, in: items)?.canonical, "pageBreak")
        LayoutTreeMutator.updateItem(id: section.id, title: nil, kind: .action, in: &items)
        XCTAssertEqual(LayoutTreeMutator.findItem(id: section.id, in: items)?.kind, .pageBreak)

        // Custom title & clear custom icon helpers
        LayoutTreeMutator.setItemCustomTitle(id: c.id, title: "   ", in: &items)
        XCTAssertNil(LayoutTreeMutator.findItem(id: c.id, in: items)?.customTitle)
        LayoutTreeMutator.clearItemCustomIcon(id: c.id, in: &items)
        XCTAssertNil(LayoutTreeMutator.findItem(id: c.id, in: items)?.customIcon)

        // Move item back to root
        XCTAssertTrue(LayoutTreeMutator.moveItemIntoFolder(itemId: a.id, folderId: nil, in: &items))
        XCTAssertEqual(items.last?.id, a.id)
        XCTAssertNil(items.last?.parentId)

        // Delete item (nested and root)
        LayoutTreeMutator.deleteItem(id: b.id, from: &items)
        XCTAssertNil(LayoutTreeMutator.findItem(id: b.id, in: items))
        LayoutTreeMutator.deleteItem(id: duplicatedFolder.id, from: &items)
        XCTAssertNil(LayoutTreeMutator.findItem(id: duplicatedFolder.id, in: items))
    }

    // MARK: - IPC Message Codable Round-Trip

    func testSettingsIPCMessagesCodableRoundTrip() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let requestID = UUID()
        let itemID = UUID()
        let shortcut = HotkeyShortcut(keyCode: 8, keyDisplay: "c", modifiers: [.command, .option])
        let fileDTO = LoadedPackageFileDTO(relativePath: "icon.svg", data: Data("<svg/>".utf8), isDirectory: false)
        let layoutItem = LayoutItemModel(id: itemID, kind: .action, canonical: "ext.demo", sortKey: 10)
        let package = ExtensionPackageSummary(
            id: "ext.demo",
            name: "Demo",
            packageURL: URL(fileURLWithPath: "/tmp/Demo.bobclipext")
        )
        let appRule = AppRule(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal", mode: .exclude)
        let webRule = WebsiteRule(pattern: "*.example.com", mode: .exclude)
        let persistence = SettingsPersistenceSnapshot(
            layoutItems: [layoutItem],
            packages: [package],
            optionValuesByExtensionID: ["ext.demo": ["mode": .string("fast")]],
            appRules: [appRule],
            websiteRules: [webRule],
            iconFilesByExtensionID: ["ext.demo": [fileDTO]]
        )
        let snapshot = SettingsHostSnapshot(
            metadata: HostAppMetadata(
                version: "1.0.4",
                buildNumber: "5",
                gitCommit: "1234567",
                buildTimestamp: "2026-12-01 05:00",
                isAdHocSigned: true
            ),
            general: SettingsGeneralSnapshot(
                isEnabled: true,
                appLanguage: .simplifiedChinese,
                appearHotkey: shortcut,
                popupAgainHotkey: nil,
                popupTheme: .dark,
                isAccessibilityTrusted: true,
                isAdHocSigned: true
            ),
            persistence: persistence
        )
        let logEntry = DebugLogEntry(
            id: UUID(),
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            level: .warning,
            category: "IPC",
            message: "Test entry",
            privateDetail: "secret"
        )

        let hostMessages: [SettingsHostToUIMessage] = [
            .hostSnapshot(snapshot),
            .present(.settings(pane: "Actions")),
            .present(.iconPicker(initialSpecifier: "symbol:star", targetItemID: itemID, requestID: requestID)),
            .present(.debugConsole),
            .present(.sourceViewer(extensionID: "ext.demo")),
            .accessibilityChanged(isTrusted: true, isAdHocSigned: false),
            .enabledChanged(false),
            .languageChanged(.spanish),
            .persistenceUpdated(persistence),
            .packageFilesResponse(requestID: requestID, extensionID: "ext.demo", files: [fileDTO]),
            .resetAccessibilityResponse(requestID: requestID, didReset: true, isTrusted: false),
            .debugConsoleSnapshot(entries: [logEntry], isPaused: true, showPrivateData: false),
            .debugConsoleEntry(logEntry),
            .ack(requestID: requestID, errorMessage: nil),
            .ack(requestID: requestID, errorMessage: "Validation failed"),
            .shutdown
        ]

        for message in hostMessages {
            let encoded = try encoder.encode(message)
            let decoded = try decoder.decode(SettingsHostToUIMessage.self, from: encoded)
            XCTAssertEqual(decoded, message)
        }

        let patch = SettingsGeneralPatch(
            isEnabled: false,
            appLanguage: .traditionalChineseHK,
            showMenuBarIcon: true,
            launchAtLogin: true,
            appearHotkey: .set(shortcut),
            popupAgainHotkey: .set(nil),
            popupPosition: .below,
            popupTheme: .autoInverse,
            popupSize: .extraLarge,
            presentationMode: .iconOnly,
            dragTriggerEnabled: false,
            doubleClickTriggerEnabled: true,
            shiftClickTriggerEnabled: false,
            holdTriggerEnabled: true,
            addressBarTriggerEnabled: false,
            appRuleMode: .includeOnly
        )

        let uiMessages: [SettingsUIToHostMessage] = [
            .ready(pid: 12345),
            .updateGeneral(patch, requestID: requestID),
            .updateGeneral(SettingsGeneralPatch(), requestID: requestID),
            .saveLayoutItems([layoutItem], requestID: requestID),
            .saveOptionValues(extensionID: "ext.demo", values: ["flag": .bool(true)], requestID: requestID),
            .saveAppRules([appRule], requestID: requestID),
            .saveWebsiteRules([webRule], requestID: requestID),
            .installFromFile(path: "/tmp/test.bobclipext", requestID: requestID),
            .installFromSnippet(snippet: "#bobclip\nname: Test", requestID: requestID),
            .requestPackageFiles(extensionID: "ext.demo", requestID: requestID),
            .refreshAccessibility(requestID: requestID),
            .resetAccessibilityPermission(requestID: requestID),
            .setDebugConsoleSubscribed(true),
            .debugConsoleCommand(.setPaused(true)),
            .debugConsoleCommand(.setShowPrivateData(true)),
            .debugConsoleCommand(.clear),
            .iconPickerSelected(requestID: requestID, targetItemID: itemID, specifier: .symbol(name: "sparkles"), colorHex: "#FF8800"),
            .ping(requestID: requestID)
        ]

        for message in uiMessages {
            let encoded = try encoder.encode(message)
            let decoded = try decoder.decode(SettingsUIToHostMessage.self, from: encoded)
            XCTAssertEqual(decoded, message)
        }
    }

    // MARK: - Live Unix Socket Server & Client

    func testLiveUnixSocketMessagingAckBarrierLargePayloadAndCleanup() async throws {
        let server = SettingsUnixSocketServer()
        defer { server.stop() }

        let clientConnectedExp = expectation(description: "server accepted client")
        let serverReceivedReadyExp = expectation(description: "server received ready")
        let clientReceivedBroadcastExp = expectation(description: "client received broadcast")
        let clientReceivedLargeExp = expectation(description: "client received >128KB payload")
        let serverReceivedLargeExp = expectation(description: "server received >128KB payload")
        let clientDisconnectedExp = expectation(description: "client observed server disconnect")

        let state = OSAllocatedUnfairLock(initialState: (
            connectedClientID: UUID?.none,
            receivedHostLargeData: Data?.none,
            receivedUILargeSnippet: String?.none,
            broadcastValue: Bool?.none
        ))

        let largePayloadBytes = Data((0..<(256 * 1024)).map { UInt8($0 & 0xFF) })
        let largeSnippetString = String(repeating: "A", count: 180 * 1024)
        let largeReqID = UUID()
        let failReqID = UUID()
        let okReqID = UUID()

        server.onClientConnected = { clientID in
            state.withLock { $0.connectedClientID = clientID }
            clientConnectedExp.fulfill()
        }

        server.onMessage = { [weak server] clientID, message in
            switch message {
            case .ready:
                serverReceivedReadyExp.fulfill()
            case .ping(let reqID):
                server?.send(.ack(requestID: reqID, errorMessage: nil), to: clientID)
            case .updateGeneral(_, let reqID):
                if reqID == failReqID {
                    server?.send(.ack(requestID: reqID, errorMessage: "Simulated failure"), to: clientID)
                } else {
                    server?.send(.ack(requestID: reqID, errorMessage: nil), to: clientID)
                }
            case .installFromSnippet(let snippet, let reqID):
                state.withLock { $0.receivedUILargeSnippet = snippet }
                server?.send(.ack(requestID: reqID, errorMessage: nil), to: clientID)
                serverReceivedLargeExp.fulfill()
            default:
                break
            }
        }

        try server.start()

        // Verify socket file exists with 0600 permissions
        XCTAssertTrue(FileManager.default.fileExists(atPath: server.socketPath))
        let attrs = try FileManager.default.attributesOfItem(atPath: server.socketPath)
        let posixPerms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(posixPerms, 0o600)

        let client = SettingsUnixSocketClient(socketPath: server.socketPath)
        defer { client.close() }

        client.onMessage = { message in
            switch message {
            case .enabledChanged(let flag):
                state.withLock { $0.broadcastValue = flag }
                clientReceivedBroadcastExp.fulfill()
            case .packageFilesResponse(_, _, let files):
                state.withLock { $0.receivedHostLargeData = files.first?.data }
                clientReceivedLargeExp.fulfill()
            default:
                break
            }
        }
        client.onDisconnect = {
            clientDisconnectedExp.fulfill()
        }

        try client.connect()
        XCTAssertTrue(client.isConnected)
        await fulfillment(of: [clientConnectedExp], timeout: 3.0)
        XCTAssertTrue(server.hasConnectedClients)

        // Client -> Server simple message
        client.send(.ready(pid: getpid()))
        await fulfillment(of: [serverReceivedReadyExp], timeout: 3.0)

        // Server broadcast -> Client
        server.broadcast(.enabledChanged(false))
        await fulfillment(of: [clientReceivedBroadcastExp], timeout: 3.0)
        XCTAssertEqual(state.withLock { $0.broadcastValue }, false)

        // sendAndWaitAck success & error
        let okResult = await client.sendAndWaitAck(
            .updateGeneral(SettingsGeneralPatch(isEnabled: true), requestID: okReqID),
            requestID: okReqID,
            timeout: 3.0
        )
        XCTAssertNil(okResult)

        let errResult = await client.sendAndWaitAck(
            .updateGeneral(SettingsGeneralPatch(isEnabled: false), requestID: failReqID),
            requestID: failReqID,
            timeout: 3.0
        )
        XCTAssertEqual(errResult, "Simulated failure")

        // flushBarrier
        let barrierOK = await client.flushBarrier(timeout: 2.0)
        XCTAssertTrue(barrierOK)

        // Large payload (>128KB) Server -> Client
        let connectedID = try XCTUnwrap(state.withLock { $0.connectedClientID })
        let largeFile = LoadedPackageFileDTO(relativePath: "large.bin", data: largePayloadBytes, isDirectory: false)
        server.send(.packageFilesResponse(requestID: largeReqID, extensionID: "ext.large", files: [largeFile]), to: connectedID)
        await fulfillment(of: [clientReceivedLargeExp], timeout: 5.0)
        XCTAssertEqual(state.withLock { $0.receivedHostLargeData }, largePayloadBytes)

        // Large payload (>128KB) Client -> Server
        let largeUIReqID = UUID()
        let largeAckErr = await client.sendAndWaitAck(
            .installFromSnippet(snippet: largeSnippetString, requestID: largeUIReqID),
            requestID: largeUIReqID,
            timeout: 5.0
        )
        XCTAssertNil(largeAckErr)
        await fulfillment(of: [serverReceivedLargeExp], timeout: 5.0)
        XCTAssertEqual(state.withLock { $0.receivedUILargeSnippet }, largeSnippetString)

        // Stop server -> socket unlinked & client notified of disconnect
        let socketPath = server.socketPath
        server.stop()
        XCTAssertFalse(server.hasConnectedClients)
        XCTAssertFalse(FileManager.default.fileExists(atPath: socketPath))

        await fulfillment(of: [clientDisconnectedExp], timeout: 3.0)
        XCTAssertFalse(client.isConnected)

        // flushBarrier after disconnect returns false immediately
        let barrierAfterStop = await client.flushBarrier(timeout: 1.0)
        XCTAssertFalse(barrierAfterStop)
    }

    func testSendAndWaitAckTimeout() async throws {
        let server = SettingsUnixSocketServer()
        defer { server.stop() }
        try server.start()

        let client = SettingsUnixSocketClient(socketPath: server.socketPath)
        defer { client.close() }
        try client.connect()

        // Server does NOT reply to ping -> should time out cleanly
        let reqID = UUID()
        let err = await client.sendAndWaitAck(.ping(requestID: reqID), requestID: reqID, timeout: 0.15)
        XCTAssertNotNil(err)
    }
}
