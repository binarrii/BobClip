import AppKit
import BobClipCore
import SwiftUI
import XCTest
@testable import UISystem

@MainActor
final class SoftwareUpdateUITests: XCTestCase {
    func testSoftwareUpdateViewModelDefaultsAndCallbacks() {
        let vm = SoftwareUpdateViewModel(
            targetVersion: "1.2.0",
            releaseTitle: "BobClip 1.2.0",
            releaseNotes: "# Release 1.2.0\n- Faster popup",
            releasePageURL: URL(string: "https://github.com/binarrii/BobClip/releases/tag/v1.2.0")
        )

        XCTAssertEqual(vm.appName, AppInfo.appName)
        XCTAssertEqual(vm.currentVersion, AppInfo.version)
        XCTAssertEqual(vm.targetVersion, "1.2.0")
        XCTAssertFalse(vm.isDownloaded)
        XCTAssertFalse(vm.automaticallyInstallUpdates, "Auto-install updates must default to OFF")
        XCTAssertEqual(vm.phase, .available)
        XCTAssertTrue(vm.canSkipVersion)
        XCTAssertTrue(vm.canInstallAndRelaunch)
        XCTAssertFalse(vm.isDownloading)
        XCTAssertFalse(vm.isBusyInstalling)

        var installCount = 0
        var skippedVersions: [String] = []
        var cancelCount = 0
        var autoInstallChanges: [Bool] = []
        var openedURLs: [URL] = []

        vm.onInstallAndRelaunch = { installCount += 1 }
        vm.onSkipVersion = { skippedVersions.append($0) }
        vm.onCancelDownload = { cancelCount += 1 }
        vm.onSetAutomaticallyInstallUpdates = { autoInstallChanges.append($0) }
        vm.onOpenURL = { openedURLs.append($0) }

        vm.triggerInstallAndRelaunch()
        vm.triggerSkipVersion()
        vm.triggerCancelDownload() // no-op when not downloading
        vm.openReleasePage()

        XCTAssertEqual(installCount, 1)
        XCTAssertEqual(skippedVersions, ["1.2.0"])
        XCTAssertEqual(cancelCount, 0)
        XCTAssertEqual(openedURLs.map(\.absoluteString), ["https://github.com/binarrii/BobClip/releases/tag/v1.2.0"])

        // User toggling automaticallyInstallUpdates fires callback
        vm.automaticallyInstallUpdates = true
        XCTAssertEqual(autoInstallChanges, [true])

        // Remote sync must not fire callback
        vm.applyRemoteAutomaticallyInstallUpdates(false)
        XCTAssertFalse(vm.automaticallyInstallUpdates)
        XCTAssertEqual(autoInstallChanges, [true])
    }

    func testSoftwareUpdatePhaseTransitionsAndGuards() {
        let vm = SoftwareUpdateViewModel(targetVersion: "1.2.0")
        var installCount = 0
        var skipCount = 0
        var cancelCount = 0
        vm.onInstallAndRelaunch = { installCount += 1 }
        vm.onSkipVersion = { _ in skipCount += 1 }
        vm.onCancelDownload = { cancelCount += 1 }

        // Downloading with determinate total bytes
        vm.phase = .downloading(downloadedBytes: 512, totalBytes: 1024)
        XCTAssertTrue(vm.isDownloading)
        XCTAssertFalse(vm.isBusyInstalling)
        XCTAssertTrue(vm.canSkipVersion)
        XCTAssertFalse(vm.canInstallAndRelaunch)
        XCTAssertEqual(vm.downloadFractionCompleted ?? -1, 0.5, accuracy: 0.0001)

        vm.triggerInstallAndRelaunch()
        vm.triggerCancelDownload()
        vm.triggerSkipVersion()
        XCTAssertEqual(installCount, 0)
        XCTAssertEqual(cancelCount, 1)
        XCTAssertEqual(skipCount, 1)

        // Downloading with unknown total bytes
        vm.phase = .downloading(downloadedBytes: 256, totalBytes: nil)
        XCTAssertNil(vm.downloadFractionCompleted)

        // Verifying blocks both skip and install
        vm.phase = .verifying
        XCTAssertTrue(vm.isBusyInstalling)
        XCTAssertFalse(vm.canSkipVersion)
        XCTAssertFalse(vm.canInstallAndRelaunch)
        vm.triggerInstallAndRelaunch()
        vm.triggerSkipVersion()
        XCTAssertEqual(installCount, 0)
        XCTAssertEqual(skipCount, 1)

        // Installing blocks both skip and install
        vm.phase = .installing
        XCTAssertTrue(vm.isBusyInstalling)
        XCTAssertFalse(vm.canSkipVersion)
        XCTAssertFalse(vm.canInstallAndRelaunch)

        // Failed re-enables skip and retry install
        vm.phase = .failed("Network timed out")
        XCTAssertFalse(vm.isBusyInstalling)
        XCTAssertTrue(vm.canSkipVersion)
        XCTAssertTrue(vm.canInstallAndRelaunch)
        vm.triggerInstallAndRelaunch()
        vm.triggerSkipVersion()
        XCTAssertEqual(installCount, 1)
        XCTAssertEqual(skipCount, 2)
    }

    func testReleaseNotesMarkdownParserBlocksAndInlineStyling() {
        let sample = """
        # BobClip Release 1.2.0

        ## Highlights

        **New:** Built-in [GitHub Releases](https://github.com/binarrii/BobClip) updater
        with `SHA-256` verification and *zero* third-party frameworks.

        ### Fixes
        - Improved popup positioning on multi-monitor setups.
        • Fixed keyboard shortcut recorder focus handling.
        * Preserved extension icon tinting.
        """

        let blocks = ReleaseNotesMarkdownParser.parse(sample)
        XCTAssertEqual(blocks, [
            .heading(level: 1, text: "BobClip Release 1.2.0"),
            .heading(level: 2, text: "Highlights"),
            .paragraph(text: "**New:** Built-in [GitHub Releases](https://github.com/binarrii/BobClip) updater with `SHA-256` verification and *zero* third-party frameworks."),
            .heading(level: 3, text: "Fixes"),
            .bulletItem(text: "Improved popup positioning on multi-monitor setups."),
            .bulletItem(text: "Fixed keyboard shortcut recorder focus handling."),
            .bulletItem(text: "Preserved extension icon tinting.")
        ])

        XCTAssertEqual(ReleaseNotesMarkdownParser.parse("   \n\r\n  "), [])

        let inline = ReleaseNotesMarkdownView.makeInlineAttributedString(
            "Read **bold** and [BobClip](https://bobclip.skyviiew.com/) plus `code`."
        )
        XCTAssertNotNil(inline)
        let hasLinkRun = inline?.runs.contains(where: { $0.link?.absoluteString == "https://bobclip.skyviiew.com/" }) ?? false
        XCTAssertTrue(hasLinkRun)
    }

    func testSoftwareUpdateWindowControllerConfigurationAndLocalizedTitles() async {
        let previousLang = BobClipL10n.shared.currentLanguage
        defer { BobClipL10n.shared.setLanguage(previousLang) }

        BobClipL10n.shared.setLanguage(.english)
        let vm = SoftwareUpdateViewModel(
            targetVersion: "1.2.0",
            releaseTitle: "BobClip 1.2.0",
            releaseNotes: "# BobClip 1.2.0\n- New updater"
        )
        let controller = SoftwareUpdateWindowController(viewModel: vm)
        guard let window = controller.window else {
            XCTFail("Expected SoftwareUpdateWindowController to create an NSWindow")
            return
        }

        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size.width, 580, accuracy: 1)
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size.height, 400, accuracy: 1)
        XCTAssertEqual(window.minSize, NSSize(width: 520, height: 360))
        XCTAssertFalse(window.isReleasedWhenClosed)
        XCTAssertEqual(window.level, .normal)
        XCTAssertTrue(window.styleMask.contains([.titled, .closable, .miniaturizable, .resizable]))
        XCTAssertEqual(window.title, "Software Update")

        BobClipL10n.shared.setLanguage(.simplifiedChinese)
        await Task.yield()
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(window.title, "软件更新")

        BobClipL10n.shared.setLanguage(.traditionalChineseHK)
        await Task.yield()
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(window.title, "軟件更新")

        BobClipL10n.shared.setLanguage(.spanish)
        await Task.yield()
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(window.title, "Actualización de software")
    }

    func testSoftwareUpdateViewRendersAcrossPhasesAndLocales() {
        let previousLang = BobClipL10n.shared.currentLanguage
        defer { BobClipL10n.shared.setLanguage(previousLang) }

        let phases: [SoftwareUpdateViewModel.Phase] = [
            .available,
            .downloading(downloadedBytes: 2_500_000, totalBytes: 10_000_000),
            .downloading(downloadedBytes: 1_000_000, totalBytes: nil),
            .verifying,
            .installing,
            .failed("Could not verify checksum.")
        ]

        for lang in [AppLanguage.english, .simplifiedChinese] {
            BobClipL10n.shared.setLanguage(lang)
            for phase in phases {
                let vm = SoftwareUpdateViewModel(
                    targetVersion: "1.2.0",
                    releaseNotes: phase == .available ? "" : "# BobClip 1.2.0\n- Item 1",
                    releasePageURL: AppInfo.githubURL,
                    isDownloaded: phase == .available,
                    phase: phase
                )
                let host = NSHostingController(rootView: SoftwareUpdateView(viewModel: vm))
                let size = host.sizeThatFits(in: CGSize(width: 580, height: 420))
                XCTAssertGreaterThanOrEqual(size.width, 520)
                XCTAssertGreaterThanOrEqual(size.height, 360)
            }
        }
    }

    func testSettingsViewModelAboutUpdateControlsAndPersistence() {
        let suite = "SoftwareUpdateUITests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let vm = SettingsViewModel(
            defaultsStore: DefaultsStore(defaults: defaults),
            userDefaults: defaults,
            accessibilityTrustProvider: { true },
            adHocSignatureProvider: { false }
        )

        XCTAssertFalse(vm.automaticallyInstallUpdates, "About auto-update toggle must default to OFF")
        XCTAssertFalse(vm.isCheckingForUpdates)
        XCTAssertNil(vm.availableUpdateVersion)
        XCTAssertFalse(vm.didConfirmUpToDate)
        XCTAssertNil(vm.aboutUpdateAlert)

        // Local persistence when onSetAutomaticallyInstallUpdates is nil
        vm.automaticallyInstallUpdates = true
        XCTAssertTrue(defaults.bool(forKey: SettingsViewModel.automaticallyInstallUpdatesDefaultsKey))

        // Delegate callback when set
        var callbackValues: [Bool] = []
        vm.onSetAutomaticallyInstallUpdates = { callbackValues.append($0) }
        vm.automaticallyInstallUpdates = false
        XCTAssertEqual(callbackValues, [false])

        // Remote snapshot helper suppresses callback
        vm.applyRemoteAutomaticallyInstallUpdates(true)
        XCTAssertTrue(vm.automaticallyInstallUpdates)
        XCTAssertEqual(callbackValues, [false])

        // Check for updates callback + in-flight guard
        var checkCalls = 0
        vm.onCheckForUpdates = { checkCalls += 1 }
        vm.checkForUpdates()
        XCTAssertEqual(checkCalls, 1)

        vm.isCheckingForUpdates = true
        vm.checkForUpdates()
        XCTAssertEqual(checkCalls, 1, "checkForUpdates() should ignore duplicate calls while already checking")

        // Alert model distinct IDs & Equatable
        let upToDate = SettingsViewModel.AboutUpdateAlert.upToDate(version: "1.1.0")
        let failed = SettingsViewModel.AboutUpdateAlert.failed(message: "Offline", releaseURL: AppInfo.githubURL)
        XCTAssertNotEqual(upToDate.id, failed.id)
        XCTAssertEqual(upToDate, .upToDate(version: "1.1.0"))

        // Render AboutSettingsPane in multiple update states
        vm.isCheckingForUpdates = false
        vm.availableUpdateVersion = "1.2.0"
        let hostAvailable = NSHostingController(rootView: AboutSettingsPane(viewModel: vm))
        let fittedAvailable = hostAvailable.sizeThatFits(in: CGSize(width: 580, height: 500))
        XCTAssertLessThanOrEqual(fittedAvailable.height, 500)

        vm.availableUpdateVersion = nil
        vm.didConfirmUpToDate = true
        let hostUpToDate = NSHostingController(rootView: AboutSettingsPane(viewModel: vm))
        let fittedUpToDate = hostUpToDate.sizeThatFits(in: CGSize(width: 580, height: 500))
        XCTAssertLessThanOrEqual(fittedUpToDate.height, 500)
    }

    func testApplyHostUpdateStatusAndCheckOutcomesToViewModels() {
        let suite = "SoftwareUpdateUITests-apply-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let release = UpdateReleaseInfo(
            version: "1.3.0",
            tagName: "v1.3.0",
            title: "BobClip 1.3.0",
            releaseNotes: "# Highlights\n- Faster updates",
            htmlURL: URL(string: "https://github.com/binarrii/BobClip/releases/tag/v1.3.0")!,
            dmgDownloadURL: URL(string: "https://github.com/binarrii/BobClip/releases/download/v1.3.0/BobClip-1.3.0-universal.dmg")!,
            dmgAssetName: "BobClip-1.3.0-universal.dmg",
            dmgByteCount: 4096
        )

        let updateVM = SoftwareUpdateViewModel()
        updateVM.apply(status: .available(release: release, isDownloaded: true), currentVersion: "1.1.0")
        XCTAssertEqual(updateVM.currentVersion, "1.1.0")
        XCTAssertEqual(updateVM.targetVersion, "1.3.0")
        XCTAssertEqual(updateVM.releaseTitle, "BobClip 1.3.0")
        XCTAssertEqual(updateVM.releaseNotes, "# Highlights\n- Faster updates")
        XCTAssertEqual(updateVM.releasePageURL, release.htmlURL)
        XCTAssertTrue(updateVM.isDownloaded)
        XCTAssertEqual(updateVM.phase, .available)

        updateVM.apply(
            status: .inProgress(
                release: release,
                progress: UpdateProgressInfo(phase: .downloading, downloadedBytes: 1024, totalBytes: 4096)
            ),
            currentVersion: "1.1.0"
        )
        XCTAssertEqual(updateVM.phase, .downloading(downloadedBytes: 1024, totalBytes: 4096))
        XCTAssertFalse(updateVM.isDownloaded)

        updateVM.apply(
            status: .inProgress(
                release: release,
                progress: UpdateProgressInfo(phase: .verifying, downloadedBytes: 4096, totalBytes: 4096)
            ),
            currentVersion: "1.1.0"
        )
        XCTAssertEqual(updateVM.phase, .verifying)

        updateVM.apply(
            status: .inProgress(
                release: release,
                progress: UpdateProgressInfo(phase: .installing, downloadedBytes: 4096, totalBytes: 4096)
            ),
            currentVersion: "1.1.0"
        )
        XCTAssertEqual(updateVM.phase, .installing)

        updateVM.apply(status: .failed(message: "Checksum mismatch", release: release), currentVersion: "1.1.0")
        XCTAssertEqual(updateVM.phase, .failed("Checksum mismatch"))

        let settingsVM = SettingsViewModel(
            defaultsStore: DefaultsStore(defaults: defaults),
            userDefaults: defaults,
            accessibilityTrustProvider: { true },
            adHocSignatureProvider: { false }
        )
        settingsVM.apply(updateStatus: .checking(userInitiated: true))
        XCTAssertTrue(settingsVM.isCheckingForUpdates)
        settingsVM.apply(updateStatus: .available(release: release, isDownloaded: false))
        XCTAssertFalse(settingsVM.isCheckingForUpdates)
        XCTAssertEqual(settingsVM.availableUpdateVersion, "1.3.0")

        settingsVM.apply(checkOutcome: .upToDate(currentVersion: "1.1.0"), userInitiated: false)
        XCTAssertNil(settingsVM.aboutUpdateAlert)
        XCTAssertTrue(settingsVM.didConfirmUpToDate)

        settingsVM.apply(checkOutcome: .upToDate(currentVersion: "1.1.0"), userInitiated: true)
        XCTAssertEqual(settingsVM.aboutUpdateAlert, .upToDate(version: "1.1.0"))

        settingsVM.apply(checkOutcome: .failed(message: "Offline"), userInitiated: true)
        XCTAssertEqual(
            settingsVM.aboutUpdateAlert,
            .failed(message: "Offline", releaseURL: AppInfo.githubReleasesURL)
        )
    }
}
