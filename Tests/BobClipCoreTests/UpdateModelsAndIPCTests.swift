import Foundation
import XCTest
@testable import BobClipCore

final class UpdateModelsAndIPCTests: XCTestCase {
    // MARK: - SemanticVersion

    func testSemanticVersionParsingAndFormatting() throws {
        let v1 = try XCTUnwrap(SemanticVersion("1.2.3"))
        XCTAssertEqual(v1.major, 1)
        XCTAssertEqual(v1.minor, 2)
        XCTAssertEqual(v1.patch, 3)
        XCTAssertEqual(v1.prerelease, [])
        XCTAssertEqual(v1.description, "1.2.3")

        let vPrefixLower = try XCTUnwrap(SemanticVersion("v1.2"))
        XCTAssertEqual(vPrefixLower, SemanticVersion(major: 1, minor: 2, patch: 0))
        XCTAssertEqual(vPrefixLower.description, "1.2.0")

        let vPrefixUpper = try XCTUnwrap(SemanticVersion("  V2.10.4-rc.1+build.42 \n"))
        XCTAssertEqual(vPrefixUpper.major, 2)
        XCTAssertEqual(vPrefixUpper.minor, 10)
        XCTAssertEqual(vPrefixUpper.patch, 4)
        XCTAssertEqual(vPrefixUpper.prerelease, ["rc", "1"])
        XCTAssertEqual(vPrefixUpper.description, "2.10.4-rc.1")

        // Invalid inputs
        XCTAssertNil(SemanticVersion(""))
        XCTAssertNil(SemanticVersion("   "))
        XCTAssertNil(SemanticVersion("v"))
        XCTAssertNil(SemanticVersion("1"))
        XCTAssertNil(SemanticVersion("1.2.3.4"))
        XCTAssertNil(SemanticVersion("1..2"))
        XCTAssertNil(SemanticVersion("1.2.a"))
        XCTAssertNil(SemanticVersion("-1.2.0"))
        XCTAssertNil(SemanticVersion("1.2.0-"))
        XCTAssertNil(SemanticVersion("1.2.0-rc..1"))
        XCTAssertNil(SemanticVersion("1.2.0+"))
        XCTAssertNil(SemanticVersion("1.2.0-rc_1"))
    }

    func testSemanticVersionComparisonAndCodable() throws {
        // Numeric comparison (not lexicographical)
        XCTAssertGreaterThan(try XCTUnwrap(SemanticVersion("1.10.0")), try XCTUnwrap(SemanticVersion("1.2.0")))
        XCTAssertGreaterThan(try XCTUnwrap(SemanticVersion("2.0.0")), try XCTUnwrap(SemanticVersion("1.99.99")))
        XCTAssertGreaterThan(try XCTUnwrap(SemanticVersion("1.2.10")), try XCTUnwrap(SemanticVersion("1.2.2")))
        XCTAssertEqual(try XCTUnwrap(SemanticVersion("v1.2")), try XCTUnwrap(SemanticVersion("1.2.0")))

        // Stable > prerelease
        XCTAssertGreaterThan(try XCTUnwrap(SemanticVersion("1.2.0")), try XCTUnwrap(SemanticVersion("1.2.0-rc.1")))
        XCTAssertLessThan(try XCTUnwrap(SemanticVersion("1.2.0-alpha.1")), try XCTUnwrap(SemanticVersion("1.2.0")))

        // Prerelease ordering rules
        XCTAssertLessThan(try XCTUnwrap(SemanticVersion("1.2.0-alpha")), try XCTUnwrap(SemanticVersion("1.2.0-alpha.1")))
        XCTAssertLessThan(try XCTUnwrap(SemanticVersion("1.2.0-rc.2")), try XCTUnwrap(SemanticVersion("1.2.0-rc.10")))
        XCTAssertLessThan(try XCTUnwrap(SemanticVersion("1.2.0-1")), try XCTUnwrap(SemanticVersion("1.2.0-alpha")))
        XCTAssertLessThan(try XCTUnwrap(SemanticVersion("1.2.0-alpha")), try XCTUnwrap(SemanticVersion("1.2.0-beta")))

        let version = try XCTUnwrap(SemanticVersion("v1.4.2-beta.3"))
        let encoded = try JSONEncoder().encode(version)
        let decoded = try JSONDecoder().decode(SemanticVersion.self, from: encoded)
        XCTAssertEqual(decoded, version)
        XCTAssertEqual(Set([version, decoded]).count, 1)
    }

    // MARK: - Update Models

    func testUpdateProgressInfoFractionCompleted() {
        let unknownTotal = UpdateProgressInfo(phase: .downloading, downloadedBytes: 1024, totalBytes: nil)
        XCTAssertNil(unknownTotal.fractionCompleted)

        let zeroTotal = UpdateProgressInfo(phase: .downloading, downloadedBytes: 100, totalBytes: 0)
        XCTAssertNil(zeroTotal.fractionCompleted)

        let negativeBytes = UpdateProgressInfo(phase: .downloading, downloadedBytes: -50, totalBytes: 100)
        XCTAssertEqual(negativeBytes.fractionCompleted, 0.0)

        let halfway = UpdateProgressInfo(phase: .downloading, downloadedBytes: 500, totalBytes: 1000)
        XCTAssertEqual(halfway.fractionCompleted, 0.5)

        let overflow = UpdateProgressInfo(phase: .installing, downloadedBytes: 1500, totalBytes: 1000)
        XCTAssertEqual(overflow.fractionCompleted, 1.0)
    }

    func testUpdateModelsCodableRoundTrip() throws {
        let release = UpdateReleaseInfo(
            version: "1.2.0",
            tagName: "v1.2.0",
            title: "BobClip 1.2.0",
            releaseNotes: "## What's New\n- Faster updates",
            htmlURL: URL(string: "https://github.com/binarrii/BobClip/releases/tag/v1.2.0")!,
            dmgDownloadURL: URL(string: "https://github.com/binarrii/BobClip/releases/download/v1.2.0/BobClip-1.2.0-universal.dmg")!,
            dmgAssetName: "BobClip-1.2.0-universal.dmg",
            dmgByteCount: 12_345_678,
            checksumsDownloadURL: URL(string: "https://github.com/binarrii/BobClip/releases/download/v1.2.0/SHA256SUMS.txt")!,
            publishedAt: Date(timeIntervalSince1970: 1_796_000_000)
        )

        let statuses: [UpdateStatusSnapshot] = [
            .idle,
            .checking(userInitiated: true),
            .checking(userInitiated: false),
            .upToDate(checkedVersion: "1.1.0"),
            .available(release: release, isDownloaded: false),
            .available(release: release, isDownloaded: true),
            .inProgress(release: release, progress: UpdateProgressInfo(phase: .downloading, downloadedBytes: 4096, totalBytes: 8192)),
            .inProgress(release: release, progress: UpdateProgressInfo(phase: .verifying, downloadedBytes: 8192, totalBytes: 8192)),
            .inProgress(release: release, progress: UpdateProgressInfo(phase: .installing, downloadedBytes: 8192, totalBytes: 8192)),
            .failed(message: "Network timeout", release: release),
            .failed(message: "Offline", release: nil)
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for status in statuses {
            let data = try encoder.encode(status)
            let decoded = try decoder.decode(UpdateStatusSnapshot.self, from: data)
            XCTAssertEqual(decoded, status)
        }

        let outcomes: [CheckForUpdatesOutcome] = [
            .updateAvailable(release),
            .upToDate(currentVersion: "1.1.0"),
            .failed(message: "Rate limited")
        ]
        for outcome in outcomes {
            let data = try encoder.encode(outcome)
            let decoded = try decoder.decode(CheckForUpdatesOutcome.self, from: data)
            XCTAssertEqual(decoded, outcome)
        }

        let actions: [UpdateUserAction] = [
            .installAndRelaunch,
            .skipVersion("1.2.0"),
            .cancelDownload,
            .dismissError
        ]
        for action in actions {
            let data = try encoder.encode(action)
            let decoded = try decoder.decode(UpdateUserAction.self, from: data)
            XCTAssertEqual(decoded, action)
        }
    }

    // MARK: - DefaultsStore & AppInfo

    func testDefaultsStoreUpdatePreferencesAndDefaults() throws {
        let suiteName = "com.bobclip.tests.updater.defaults.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DefaultsStore(defaults: defaults)

        // Auto-install MUST default to false; background checks default to true
        XCTAssertFalse(store.automaticallyInstallUpdates)
        XCTAssertTrue(store.checkForUpdatesAutomatically)
        XCTAssertNil(store.skippedUpdateVersion)
        XCTAssertEqual(store.lastUpdateCheckTimestamp, 0)

        store.automaticallyInstallUpdates = true
        store.checkForUpdatesAutomatically = false
        store.skippedUpdateVersion = " 1.2.0 "
        store.lastUpdateCheckTimestamp = 1_796_100_000

        XCTAssertTrue(store.automaticallyInstallUpdates)
        XCTAssertFalse(store.checkForUpdatesAutomatically)
        XCTAssertEqual(store.skippedUpdateVersion, "1.2.0")
        XCTAssertEqual(store.lastUpdateCheckTimestamp, 1_796_100_000)
        XCTAssertEqual(defaults.string(forKey: DefaultsKey.skippedUpdateVersion.rawValue), "1.2.0")

        // Setting empty string or nil removes skippedUpdateVersion key
        store.skippedUpdateVersion = "   "
        XCTAssertNil(store.skippedUpdateVersion)
        XCTAssertFalse(store.hasValue(for: .skippedUpdateVersion))

        store.skippedUpdateVersion = "1.3.0"
        XCTAssertTrue(store.hasValue(for: .skippedUpdateVersion))
        store.skippedUpdateVersion = nil
        XCTAssertNil(store.skippedUpdateVersion)
        XCTAssertFalse(store.hasValue(for: .skippedUpdateVersion))

        store.resetAll()
        XCTAssertFalse(store.automaticallyInstallUpdates)
        XCTAssertTrue(store.checkForUpdatesAutomatically)
        XCTAssertNil(store.skippedUpdateVersion)
        XCTAssertEqual(store.lastUpdateCheckTimestamp, 0)
    }

    func testAppInfoUpdateConstants() {
        XCTAssertEqual(AppInfo.githubReleasesURLString, "https://github.com/binarrii/BobClip/releases")
        XCTAssertEqual(AppInfo.githubReleasesURL.absoluteString, "https://github.com/binarrii/BobClip/releases")
        XCTAssertEqual(
            AppInfo.githubLatestReleaseAPIURL.absoluteString,
            "https://api.github.com/repos/binarrii/BobClip/releases/latest"
        )
        XCTAssertTrue(AppInfo.updatesCacheDirectory.path.hasSuffix("/BobClip/Updates"))
    }

    // MARK: - SettingsIPCProtocol Extensions & Backward Compatibility

    func testSettingsIPCUpdateExtensionsAndDefaults() throws {
        // Backward-compatible defaults
        let defaultGeneral = SettingsGeneralSnapshot()
        XCTAssertFalse(defaultGeneral.automaticallyInstallUpdates)
        XCTAssertTrue(defaultGeneral.checkForUpdatesAutomatically)

        let defaultPatch = SettingsGeneralPatch()
        XCTAssertNil(defaultPatch.automaticallyInstallUpdates)
        XCTAssertNil(defaultPatch.checkForUpdatesAutomatically)

        let defaultHostSnapshot = SettingsHostSnapshot(
            metadata: HostAppMetadata.current(),
            general: defaultGeneral,
            persistence: SettingsPersistenceSnapshot()
        )
        XCTAssertEqual(defaultHostSnapshot.updateStatus, .idle)

        let release = UpdateReleaseInfo(
            version: "1.2.0",
            tagName: "v1.2.0",
            title: "v1.2.0",
            releaseNotes: "Notes",
            htmlURL: AppInfo.githubReleasesURL,
            dmgDownloadURL: URL(string: "https://github.com/binarrii/BobClip/releases/download/v1.2.0/BobClip-1.2.0-universal.dmg")!,
            dmgAssetName: "BobClip-1.2.0-universal.dmg"
        )

        let populatedSnapshot = SettingsHostSnapshot(
            metadata: HostAppMetadata.current(),
            general: SettingsGeneralSnapshot(
                automaticallyInstallUpdates: true,
                checkForUpdatesAutomatically: false
            ),
            persistence: SettingsPersistenceSnapshot(),
            updateStatus: .available(release: release, isDownloaded: true)
        )

        let requestID = UUID()
        let hostMessages: [SettingsHostToUIMessage] = [
            .hostSnapshot(populatedSnapshot),
            .present(.softwareUpdate),
            .updateStatusChanged(.available(release: release, isDownloaded: false)),
            .checkForUpdatesCompleted(userInitiated: true, outcome: .updateAvailable(release)),
            .checkForUpdatesCompleted(userInitiated: true, outcome: .upToDate(currentVersion: "1.1.0")),
            .checkForUpdatesCompleted(userInitiated: false, outcome: .failed(message: "Timeout"))
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for message in hostMessages {
            let data = try encoder.encode(message)
            let decoded = try decoder.decode(SettingsHostToUIMessage.self, from: data)
            XCTAssertEqual(decoded, message)
        }

        let uiMessages: [SettingsUIToHostMessage] = [
            .updateGeneral(
                SettingsGeneralPatch(automaticallyInstallUpdates: true, checkForUpdatesAutomatically: true),
                requestID: requestID
            ),
            .checkForUpdates(userInitiated: true, requestID: requestID),
            .checkForUpdates(userInitiated: false, requestID: requestID),
            .performUpdateAction(.installAndRelaunch, requestID: requestID),
            .performUpdateAction(.skipVersion("1.2.0"), requestID: requestID),
            .performUpdateAction(.cancelDownload, requestID: requestID),
            .performUpdateAction(.dismissError, requestID: requestID)
        ]

        for message in uiMessages {
            let data = try encoder.encode(message)
            let decoded = try decoder.decode(SettingsUIToHostMessage.self, from: data)
            XCTAssertEqual(decoded, message)
        }
    }
}
