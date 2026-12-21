import XCTest
@testable import BobClipCore

final class DefaultsAndKeychainTests: XCTestCase {
    func testDefaultsStoreReadWriteAndReset() throws {
        let suiteName = "com.bobclip.tests.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { userDefaults.removePersistentDomain(forName: suiteName) }

        let store = DefaultsStore(defaults: userDefaults)

        // Verify baseline defaults
        XCTAssertTrue(store.isEnabled)
        XCTAssertFalse(store.launchAtLogin)
        XCTAssertEqual(store.popupTheme, .auto)
        XCTAssertEqual(store.popupPosition, .above)
        XCTAssertEqual(store.popupSize, .normal)
        XCTAssertEqual(store.presentationMode, .automatic)
        XCTAssertEqual(store.appRuleMode, .exclude)
        XCTAssertEqual(store.preferredGrabOrder, DefaultsStore.defaultGrabOrder)
        XCTAssertFalse(store.enableDebugConsole)
        XCTAssertFalse(store.debugShowPrivateData)

        // Mutate settings
        store.isEnabled = false
        store.popupTheme = .dark
        store.popupSize = .large
        store.requiredModifiers = [.command, .shift]
        store.preferredGrabOrder = [.pasteboard, .accessibility]
        store.enableDebugConsole = true
        store.customExtensionsDirectoryPath = "/tmp/extensions"

        XCTAssertFalse(store.isEnabled)
        XCTAssertEqual(store.popupTheme, .dark)
        XCTAssertEqual(store.popupSize, .large)
        XCTAssertEqual(store.requiredModifiers, [.command, .shift])
        XCTAssertEqual(store.preferredGrabOrder, [.pasteboard, .accessibility])
        XCTAssertTrue(store.enableDebugConsole)
        XCTAssertEqual(store.customExtensionsDirectoryPath, "/tmp/extensions")
        XCTAssertTrue(store.hasValue(for: .isEnabled))

        // Reset restores defaults
        store.resetAll()
        XCTAssertTrue(store.isEnabled)
        XCTAssertEqual(store.popupTheme, .auto)
        XCTAssertEqual(store.requiredModifiers, [])
        XCTAssertNil(store.customExtensionsDirectoryPath)
        XCTAssertFalse(store.hasValue(for: .isEnabled))
    }

    func testInMemoryKeychainStoreLocalAndSyncIsolation() throws {
        let keychain = InMemoryKeychainStore()
        XCTAssertEqual(keychain.count, 0)

        try keychain.setString("local-secret", service: "ext.one", account: "token", scope: .local)
        try keychain.setString("sync-secret", service: "ext.one", account: "token", scope: .sync)

        XCTAssertEqual(try keychain.getString(service: "ext.one", account: "token", scope: .local), "local-secret")
        XCTAssertEqual(try keychain.getString(service: "ext.one", account: "token", scope: .sync), "sync-secret")
        XCTAssertEqual(keychain.count, 2)

        // Deleting local scope leaves sync intact
        try keychain.deleteAll(service: "ext.one", scope: .local)
        XCTAssertNil(try keychain.getString(service: "ext.one", account: "token", scope: .local))
        XCTAssertEqual(try keychain.getString(service: "ext.one", account: "token", scope: .sync), "sync-secret")

        // Setting nil removes the entry
        try keychain.setString(nil, service: "ext.one", account: "token", scope: .sync)
        XCTAssertNil(try keychain.getString(service: "ext.one", account: "token", scope: .sync))
        XCTAssertEqual(keychain.count, 0)
    }

    func testLayoutItemModelCodableRoundTrip() throws {
        let child = LayoutItemModel(
            kind: .action,
            canonical: "com.bobclip.ext.copy",
            sortKey: Decimal(string: "1.5") ?? 1,
            enabled: true,
            presentation: .iconAndText,
            options: ["plain": .bool(true)]
        )
        let folder = LayoutItemModel(
            kind: .folder,
            canonical: "folder.utilities",
            sortKey: Decimal(2),
            enabled: true,
            optionDigest: "abc123",
            children: [child]
        )

        let encoded = try JSONEncoder().encode(folder)
        let decoded = try JSONDecoder().decode(LayoutItemModel.self, from: encoded)
        XCTAssertEqual(decoded, folder)
    }

    func testAppInfoAboutLinksAndBuildSummaryFormatting() {
        XCTAssertEqual(AppInfo.websiteURLString, "https://bobclip.skyviiew.com/")
        XCTAssertEqual(AppInfo.websiteURL.absoluteString, "https://bobclip.skyviiew.com/")
        XCTAssertEqual(AppInfo.githubURLString, "https://github.com/binarrii/BobClip")
        XCTAssertEqual(AppInfo.githubURL.absoluteString, "https://github.com/binarrii/BobClip")

        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.2.4", commit: "0c9df4c", timestamp: "2026-12-20 19:22"),
            "v1.2.4 (0c9df4c) 2026-12-20 19:22"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.2.3", commit: "8bd28bf", timestamp: "2026-12-16 19:33"),
            "v1.2.3 (8bd28bf) 2026-12-16 19:33"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.2.2", commit: "4f65440", timestamp: "2026-12-02 21:30"),
            "v1.2.2 (4f65440) 2026-12-02 21:30"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.2.1", commit: "59a1382", timestamp: "2026-12-01 23:06"),
            "v1.2.1 (59a1382) 2026-12-01 23:06"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.2.0", commit: "e3afad6", timestamp: "2026-12-01 01:40"),
            "v1.2.0 (e3afad6) 2026-12-01 01:40"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.1.0", commit: "e3afad6", timestamp: "2026-11-30 22:30"),
            "v1.1.0 (e3afad6) 2026-11-30 22:30"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.0.4", commit: "e3afad6", timestamp: "2026-11-30 01:35"),
            "v1.0.4 (e3afad6) 2026-11-30 01:35"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.0.3", commit: "e3afad6", timestamp: "2026-11-30 01:00"),
            "v1.0.3 (e3afad6) 2026-11-30 01:00"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.0.2", commit: "e3afad6", timestamp: "2026-11-30 00:15"),
            "v1.0.2 (e3afad6) 2026-11-30 00:15"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.0.1", commit: "e3afad6", timestamp: "2026-11-29 22:35"),
            "v1.0.1 (e3afad6) 2026-11-29 22:35"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "1.0.0", commit: "e3afad6", timestamp: "2026-11-27 01:30"),
            "v1.0.0 (e3afad6) 2026-11-27 01:30"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "0.1.0", commit: "e3afad6", timestamp: "2026-11-27 01:30"),
            "v0.1.0 (e3afad6) 2026-11-27 01:30"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "0.1.0", commit: "$(BOBCLIP_GIT_COMMIT)", timestamp: "2026-11-27 01:30"),
            "v0.1.0 (dev) 2026-11-27 01:30"
        )
        XCTAssertEqual(
            AppInfo.formatBuildSummary(version: "0.1.0", commit: nil, timestamp: ""),
            "v0.1.0 (dev)"
        )
        XCTAssertFalse(AppInfo.buildSummaryString.isEmpty)
    }
}
