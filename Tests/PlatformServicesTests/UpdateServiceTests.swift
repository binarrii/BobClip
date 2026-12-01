import BobClipCore
import CryptoKit
import Foundation
import os
import XCTest
@testable import PlatformServices

final class UpdateServiceTests: XCTestCase {
    // MARK: - GitHubReleaseClient Tests

    func testGitHubReleaseClientParsesLatestReleaseSelectsPreferredDMGAndHeaders() async throws {
        let capturedRequest = OSAllocatedUnfairLock<URLRequest?>(initialState: nil)
        let payload = """
        {
          "tag_name": "v1.2.0",
          "name": "BobClip 1.2.0",
          "body": "## Changes\\n- Added software updater",
          "html_url": "https://github.com/binarrii/BobClip/releases/tag/v1.2.0",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-12-01T08:00:00Z",
          "assets": [
            {
              "name": "BobClip-1.2.0-arm64.dmg",
              "browser_download_url": "https://github.com/binarrii/BobClip/releases/download/v1.2.0/BobClip-1.2.0-arm64.dmg",
              "size": 5000000
            },
            {
              "name": "BobClip-1.2.0-universal.dmg",
              "browser_download_url": "https://github.com/binarrii/BobClip/releases/download/v1.2.0/BobClip-1.2.0-universal.dmg",
              "size": 9876543
            },
            {
              "name": "SHA256SUMS.txt",
              "browser_download_url": "https://objects.githubusercontent.com/release/SHA256SUMS.txt",
              "size": 128
            }
          ]
        }
        """

        let client = GitHubReleaseClient(
            userAgent: "BobClip/1.1.0 (6)",
            httpFetcher: { request in
                capturedRequest.withLock { $0 = request }
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data(payload.utf8), response)
            }
        )

        let fetchedRelease = try await client.fetchLatestRelease()
        let release = try XCTUnwrap(fetchedRelease)
        XCTAssertEqual(release.version, "1.2.0")
        XCTAssertEqual(release.tagName, "v1.2.0")
        XCTAssertEqual(release.title, "BobClip 1.2.0")
        XCTAssertEqual(release.releaseNotes, "## Changes\n- Added software updater")
        XCTAssertEqual(release.dmgAssetName, "BobClip-1.2.0-universal.dmg")
        XCTAssertEqual(release.dmgByteCount, 9_876_543)
        XCTAssertEqual(
            release.checksumsDownloadURL?.absoluteString,
            "https://objects.githubusercontent.com/release/SHA256SUMS.txt"
        )
        XCTAssertNotNil(release.publishedAt)

        let req = try XCTUnwrap(capturedRequest.withLock { $0 })
        XCTAssertEqual(req.url, AppInfo.githubLatestReleaseAPIURL)
        XCTAssertEqual(req.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-GitHub-Api-Version"), "2022-11-28")
        XCTAssertEqual(req.value(forHTTPHeaderField: "User-Agent"), "BobClip/1.1.0 (6)")
    }

    func testGitHubReleaseClientIgnoresDraftAndPrerelease() async throws {
        for flag in ["draft", "prerelease"] {
            let payload = """
            {
              "tag_name": "v1.3.0",
              "name": "Preview",
              "body": "Notes",
              "html_url": "https://github.com/binarrii/BobClip/releases/tag/v1.3.0",
              "draft": \(flag == "draft"),
              "prerelease": \(flag == "prerelease"),
              "assets": [
                {
                  "name": "BobClip-1.3.0-universal.dmg",
                  "browser_download_url": "https://github.com/binarrii/BobClip/releases/download/v1.3.0/BobClip-1.3.0-universal.dmg",
                  "size": 100
                }
              ]
            }
            """
            let client = GitHubReleaseClient { request in
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(payload.utf8), response)
            }
            let release = try await client.fetchLatestRelease()
            XCTAssertNil(release, "Expected nil for \(flag)==true")
        }
    }

    func testGitHubReleaseClientAssetFallbackAndMissingDMG() async throws {
        // Fallback to *-universal.dmg then *.dmg
        let fallbackPayload = """
        {
          "tag_name": "v2.0.0",
          "name": "",
          "body": null,
          "html_url": "https://github.com/binarrii/BobClip/releases/tag/v2.0.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "BobClip-alt.dmg",
              "browser_download_url": "https://github.com/binarrii/BobClip/releases/download/v2.0.0/BobClip-alt.dmg"
            },
            {
              "name": "custom-universal.dmg",
              "browser_download_url": "https://github.com/binarrii/BobClip/releases/download/v2.0.0/custom-universal.dmg"
            }
          ]
        }
        """
        let client = GitHubReleaseClient { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(fallbackPayload.utf8), response)
        }
        let fetchedRelease = try await client.fetchLatestRelease()
        let release = try XCTUnwrap(fetchedRelease)
        XCTAssertEqual(release.dmgAssetName, "custom-universal.dmg")
        XCTAssertEqual(release.title, "v2.0.0")
        XCTAssertEqual(release.releaseNotes, "")

        // Missing DMG asset
        let noDMGPayload = """
        {
          "tag_name": "v2.0.0",
          "html_url": "https://github.com/binarrii/BobClip/releases/tag/v2.0.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "BobClip-2.0.0.zip",
              "browser_download_url": "https://github.com/binarrii/BobClip/releases/download/v2.0.0/BobClip-2.0.0.zip"
            }
          ]
        }
        """
        let missingDMGClient = GitHubReleaseClient { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(noDMGPayload.utf8), response)
        }
        do {
            _ = try await missingDMGClient.fetchLatestRelease()
            XCTFail("Expected missingDMGAsset error")
        } catch let error as GitHubReleaseError {
            XCTAssertEqual(error, .missingDMGAsset)
        }
    }

    func testGitHubReleaseClientTrustedHostValidationAndHTTPStatus() async throws {
        XCTAssertTrue(GitHubReleaseClient.isTrustedGitHubURL(URL(string: "https://github.com/binarrii/BobClip")!))
        XCTAssertTrue(GitHubReleaseClient.isTrustedGitHubURL(URL(string: "https://objects.githubusercontent.com/a/b")!))
        XCTAssertFalse(GitHubReleaseClient.isTrustedGitHubURL(URL(string: "http://github.com/binarrii/BobClip")!))
        XCTAssertFalse(GitHubReleaseClient.isTrustedGitHubURL(URL(string: "https://evilgithub.com/a")!))
        XCTAssertFalse(GitHubReleaseClient.isTrustedGitHubURL(URL(string: "https://github.com.evil.com/a")!))
        XCTAssertFalse(GitHubReleaseClient.isTrustedGitHubURL(URL(string: "https://githubusercontent.com/a")!))

        let untrustedPayload = """
        {
          "tag_name": "v1.2.0",
          "html_url": "https://github.com/binarrii/BobClip/releases/tag/v1.2.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "BobClip-1.2.0-universal.dmg",
              "browser_download_url": "https://evil.example.com/BobClip-1.2.0-universal.dmg"
            }
          ]
        }
        """
        let strictClient = GitHubReleaseClient(enforceTrustedHosts: true) { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(untrustedPayload.utf8), response)
        }
        do {
            _ = try await strictClient.fetchLatestRelease()
            XCTFail("Expected untrustedURL error")
        } catch let error as GitHubReleaseError {
            XCTAssertEqual(error, .untrustedURL("https://evil.example.com/BobClip-1.2.0-universal.dmg"))
        }

        // Disabled host check allows test URL
        let permissiveClient = GitHubReleaseClient(enforceTrustedHosts: false) { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(untrustedPayload.utf8), response)
        }
        let fetchedPermissive = try await permissiveClient.fetchLatestRelease()
        let parsed = try XCTUnwrap(fetchedPermissive)
        XCTAssertEqual(parsed.dmgDownloadURL.host, "evil.example.com")

        // HTTP error status
        let errorClient = GitHubReleaseClient { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
            return (Data(), response)
        }
        do {
            _ = try await errorClient.fetchLatestRelease()
            XCTFail("Expected httpStatusError(403)")
        } catch let error as GitHubReleaseError {
            XCTAssertEqual(error, .httpStatusError(403))
        }
    }

    func testParseSHA256SumsFormats() {
        let hash1 = String(repeating: "a", count: 64)
        let hash2 = String(repeating: "B", count: 64)
        let manifest = """
        # BobClip release checksums
        \(hash1)  BobClip-1.2.0-universal.dmg
        \(hash2) *./BobClip-1.2.0-arm64.dmg
        short-invalid  BobClip-1.2.0-bad.dmg
        """

        XCTAssertEqual(
            GitHubReleaseClient.parseSHA256Sums(manifest, forAssetName: "BobClip-1.2.0-universal.dmg"),
            hash1
        )
        XCTAssertEqual(
            GitHubReleaseClient.parseSHA256Sums(manifest, forAssetName: "BobClip-1.2.0-arm64.dmg"),
            hash2.lowercased()
        )
        XCTAssertNil(GitHubReleaseClient.parseSHA256Sums(manifest, forAssetName: "BobClip-1.2.0-bad.dmg"))
        XCTAssertNil(GitHubReleaseClient.parseSHA256Sums(manifest, forAssetName: "missing.dmg"))
    }

    // MARK: - AppUpdateInstaller Tests

    func testInstallerSHA256DownloadVerifyCacheAndCorruptDeletion() async throws {
        let tempRoot = try makeTempDirectory(prefix: "BobClipUpdaterInstallerTest")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let payload = Data((0..<(150 * 1024)).map { UInt8($0 & 0xFF) })
        let expectedHash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let release = makeSampleRelease(version: "1.2.0", byteCount: Int64(payload.count))

        let downloadCallCount = OSAllocatedUnfairLock<Int>(initialState: 0)
        let observedPhases = OSAllocatedUnfairLock<[UpdateProgressInfo.Phase]>(initialState: [])

        let installer = AppUpdateInstaller(
            cacheDirectory: tempRoot,
            fileDownloader: { _, destURL, onProgress in
                downloadCallCount.withLock { $0 += 1 }
                onProgress(Int64(payload.count / 2), Int64(payload.count))
                try payload.write(to: destURL)
                onProgress(Int64(payload.count), Int64(payload.count))
            },
            checksumsFetcher: { _ in
                "\(expectedHash)  \(release.dmgAssetName)\n"
            }
        )

        XCTAssertNil(installer.cachedDMGURL(for: release))

        let dmgURL = try await installer.downloadAndVerifyDMG(for: release) { progress in
            observedPhases.withLock { $0.append(progress.phase) }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dmgURL.path))
        XCTAssertEqual(try AppUpdateInstaller.computeSHA256(of: dmgURL), expectedHash)
        XCTAssertEqual(downloadCallCount.withLock { $0 }, 1)
        XCTAssertTrue(observedPhases.withLock { $0.contains(.downloading) && $0.contains(.verifying) })
        XCTAssertEqual(installer.cachedDMGURL(for: release), dmgURL)

        // Second call uses cache without downloading again
        let cachedURL = try await installer.downloadAndVerifyDMG(for: release) { _ in }
        XCTAssertEqual(cachedURL, dmgURL)
        XCTAssertEqual(downloadCallCount.withLock { $0 }, 1)

        // Corrupt checksum deletes the DMG and throws checksumMismatch
        let corruptInstaller = AppUpdateInstaller(
            cacheDirectory: tempRoot,
            fileDownloader: { _, destURL, _ in
                try Data("corrupt-bytes".utf8).write(to: destURL)
            },
            checksumsFetcher: { _ in
                "\(String(repeating: "0", count: 64))  \(release.dmgAssetName)\n"
            }
        )

        do {
            _ = try await corruptInstaller.downloadAndVerifyDMG(for: release) { _ in }
            XCTFail("Expected checksumMismatch error")
        } catch let error as AppUpdateInstallerError {
            guard case .checksumMismatch = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dmgURL.path), "Corrupt DMG must be deleted on checksum mismatch")
    }

    func testInstallerTargetAppURLValidation() throws {
        let tempRoot = try makeTempDirectory(prefix: "BobClipTargetValidationTest")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let installer = AppUpdateInstaller(cacheDirectory: tempRoot)

        // Writable temp .app succeeds
        let validApp = tempRoot.appendingPathComponent("BobClip.app", isDirectory: true)
        XCTAssertNoThrow(try installer.validateTargetAppURL(validApp))

        // Non-.app fails
        let nonApp = tempRoot.appendingPathComponent("BobClip", isDirectory: false)
        XCTAssertThrowsError(try installer.validateTargetAppURL(nonApp)) { error in
            guard case AppUpdateInstallerError.invalidTargetAppBundle = error else {
                return XCTFail("Expected invalidTargetAppBundle, got \(error)")
            }
        }

        // Mounted volume path fails
        let volumeApp = URL(fileURLWithPath: "/Volumes/BobClip/BobClip.app")
        XCTAssertThrowsError(try installer.validateTargetAppURL(volumeApp)) { error in
            guard case AppUpdateInstallerError.invalidTargetAppBundle = error else {
                return XCTFail("Expected invalidTargetAppBundle, got \(error)")
            }
        }

        // AppTranslocation path fails
        let translocatedApp = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/BobClip.app")
        XCTAssertThrowsError(try installer.validateTargetAppURL(translocatedApp)) { error in
            guard case AppUpdateInstallerError.invalidTargetAppBundle = error else {
                return XCTFail("Expected invalidTargetAppBundle, got \(error)")
            }
        }

        // Read-only parent directory fails
        let readOnlyDir = tempRoot.appendingPathComponent("ReadOnly", isDirectory: true)
        try FileManager.default.createDirectory(at: readOnlyDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyDir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyDir.path) }

        let readOnlyApp = readOnlyDir.appendingPathComponent("BobClip.app", isDirectory: true)
        XCTAssertThrowsError(try installer.validateTargetAppURL(readOnlyApp)) { error in
            guard case AppUpdateInstallerError.targetDirectoryNotWritable = error else {
                return XCTFail("Expected targetDirectoryNotWritable, got \(error)")
            }
        }
    }

    func testInstallerMountValidateStageCodesignAndDetachedSwap() async throws {
        let tempRoot = try makeTempDirectory(prefix: "BobClipInstallFlowTest")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let mountDir = tempRoot.appendingPathComponent("MountedVolume", isDirectory: true)
        try createFakeAppBundle(
            at: mountDir.appendingPathComponent("BobClip.app", isDirectory: true),
            bundleIdentifier: AppInfo.defaultBundleIdentifier,
            shortVersion: "1.2.0"
        )
        let fakeTargetApp = tempRoot.appendingPathComponent("Target/BobClip.app", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeTargetApp.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fakeDMG = tempRoot.appendingPathComponent("BobClip-1.2.0-universal.dmg")
        try Data("fake-dmg".utf8).write(to: fakeDMG)

        let plistData = makeHDIUtilPlistData(mountPoint: mountDir.path)
        let commands = OSAllocatedUnfairLock<[(String, [String])]>(initialState: [])
        let spawned = OSAllocatedUnfairLock<(String, [String])?>(initialState: nil)

        let installer = AppUpdateInstaller(
            cacheDirectory: tempRoot.appendingPathComponent("Cache", isDirectory: true),
            targetAppURLProvider: { fakeTargetApp },
            hostPIDProvider: { 42424 },
            processRunner: { executable, args in
                commands.withLock { $0.append((executable, args)) }
                if executable == "/usr/bin/hdiutil" && args.first == "attach" {
                    return ProcessExecutionResult(exitCode: 0, stdout: plistData)
                }
                if executable == "/usr/bin/ditto" {
                    try FileManager.default.copyItem(atPath: args[0], toPath: args[1])
                }
                return ProcessExecutionResult(exitCode: 0)
            },
            detachedSpawner: { executable, args in
                spawned.withLock { $0 = (executable, args) }
            },
            adHocSignatureChecker: { _ in true }
        )

        let release = makeSampleRelease(version: "1.2.0")
        try await installer.installAndScheduleRelaunch(dmgURL: fakeDMG, release: release)

        let executed = commands.withLock { $0 }
        XCTAssertEqual(executed.map(\.0), [
            "/usr/bin/hdiutil",
            "/usr/bin/ditto",
            "/usr/bin/xattr",
            "/usr/bin/hdiutil",
            "/usr/bin/codesign"
        ])
        XCTAssertEqual(executed[0].1, ["attach", fakeDMG.path, "-nobrowse", "-readonly", "-noverify", "-plist"])
        XCTAssertEqual(executed[2].1.first, "-cr")
        XCTAssertEqual(executed[3].1, ["detach", mountDir.path, "-force"])
        XCTAssertEqual(executed[4].1.prefix(3), ["--verify", "--deep", "--strict"])

        let spawnCall = try XCTUnwrap(spawned.withLock { $0 })
        XCTAssertEqual(spawnCall.0, "/bin/sh")
        XCTAssertEqual(spawnCall.1[0], "-c")
        XCTAssertEqual(spawnCall.1[1], AppUpdateInstaller.swapAndRelaunchShellScript)
        XCTAssertEqual(spawnCall.1[2], "--")
        XCTAssertEqual(spawnCall.1[3], "42424")
        XCTAssertTrue(spawnCall.1[4].hasSuffix("/BobClip.app"))
        XCTAssertEqual(spawnCall.1[5], fakeTargetApp.path)
        XCTAssertEqual(spawnCall.1[7], AppUpdateInstaller.defaultLSRegisterPath)
        XCTAssertEqual(spawnCall.1[8], "1") // ad-hoc signed -> reset Accessibility TCC

        // Verify shell script invariants: positional args, backup/rollback, lsregister, tccutil, open
        let script = AppUpdateInstaller.swapAndRelaunchShellScript
        XCTAssertTrue(script.contains("HOST_PID=\"$1\""))
        XCTAssertTrue(script.contains("STAGED=\"$2\""))
        XCTAssertTrue(script.contains("TARGET=\"$3\""))
        XCTAssertTrue(script.contains("STAGING_DIR=\"$4\""))
        XCTAssertTrue(script.contains("LSREGISTER=\"$5\""))
        XCTAssertTrue(script.contains("RESET_ADHOC_TCC=\"$6\""))
        XCTAssertTrue(script.contains("/usr/bin/tccutil reset Accessibility com.bobclip.app"))
        XCTAssertTrue(script.contains("/usr/bin/open \"$TARGET\""))
    }

    func testInstallerAlwaysDetachesOnBundleIDVersionOrCodesignFailure() async throws {
        let tempRoot = try makeTempDirectory(prefix: "BobClipInstallFailureTest")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let targetApp = tempRoot.appendingPathComponent("BobClip.app", isDirectory: true)
        let fakeDMG = tempRoot.appendingPathComponent("BobClip-1.2.0-universal.dmg")
        try Data("dmg".utf8).write(to: fakeDMG)
        let release = makeSampleRelease(version: "1.2.0")

        // 1. Bundle ID mismatch still detaches
        let badIDMount = tempRoot.appendingPathComponent("MountBadID", isDirectory: true)
        try createFakeAppBundle(
            at: badIDMount.appendingPathComponent("BobClip.app", isDirectory: true),
            bundleIdentifier: "com.evil.other",
            shortVersion: "1.2.0"
        )
        let detachCount1 = OSAllocatedUnfairLock<Int>(initialState: 0)
        let badIDPlist = makeHDIUtilPlistData(mountPoint: badIDMount.path)
        let installerBadID = AppUpdateInstaller(
            cacheDirectory: tempRoot.appendingPathComponent("Cache1", isDirectory: true),
            targetAppURLProvider: { targetApp },
            processRunner: { executable, args in
                if executable == "/usr/bin/hdiutil" && args.first == "attach" {
                    return ProcessExecutionResult(exitCode: 0, stdout: badIDPlist)
                }
                if executable == "/usr/bin/hdiutil" && args.first == "detach" {
                    detachCount1.withLock { $0 += 1 }
                }
                return ProcessExecutionResult(exitCode: 0)
            }
        )
        do {
            try await installerBadID.installAndScheduleRelaunch(dmgURL: fakeDMG, release: release)
            XCTFail("Expected bundleIdentifierMismatch")
        } catch let error as AppUpdateInstallerError {
            XCTAssertEqual(error, .bundleIdentifierMismatch(expected: AppInfo.defaultBundleIdentifier, actual: "com.evil.other"))
        }
        XCTAssertEqual(detachCount1.withLock { $0 }, 1)

        // 2. Older bundle version still detaches
        let oldVerMount = tempRoot.appendingPathComponent("MountOldVer", isDirectory: true)
        try createFakeAppBundle(
            at: oldVerMount.appendingPathComponent("BobClip.app", isDirectory: true),
            bundleIdentifier: AppInfo.defaultBundleIdentifier,
            shortVersion: "1.1.0"
        )
        let detachCount2 = OSAllocatedUnfairLock<Int>(initialState: 0)
        let oldVerPlist = makeHDIUtilPlistData(mountPoint: oldVerMount.path)
        let installerOldVer = AppUpdateInstaller(
            cacheDirectory: tempRoot.appendingPathComponent("Cache2", isDirectory: true),
            targetAppURLProvider: { targetApp },
            processRunner: { executable, args in
                if executable == "/usr/bin/hdiutil" && args.first == "attach" {
                    return ProcessExecutionResult(exitCode: 0, stdout: oldVerPlist)
                }
                if executable == "/usr/bin/hdiutil" && args.first == "detach" {
                    detachCount2.withLock { $0 += 1 }
                }
                return ProcessExecutionResult(exitCode: 0)
            }
        )
        do {
            try await installerOldVer.installAndScheduleRelaunch(dmgURL: fakeDMG, release: release)
            XCTFail("Expected bundleVersionTooOld")
        } catch let error as AppUpdateInstallerError {
            XCTAssertEqual(error, .bundleVersionTooOld(expected: "1.2.0", actual: "1.1.0"))
        }
        XCTAssertEqual(detachCount2.withLock { $0 }, 1)

        // 3. Codesign failure cleans up staging directory
        let cache3 = tempRoot.appendingPathComponent("Cache3", isDirectory: true)
        let goodMount = tempRoot.appendingPathComponent("MountGood", isDirectory: true)
        try createFakeAppBundle(
            at: goodMount.appendingPathComponent("BobClip.app", isDirectory: true),
            bundleIdentifier: AppInfo.defaultBundleIdentifier,
            shortVersion: "1.2.0"
        )
        let goodMountPlist = makeHDIUtilPlistData(mountPoint: goodMount.path)
        let installerBadSign = AppUpdateInstaller(
            cacheDirectory: cache3,
            targetAppURLProvider: { targetApp },
            processRunner: { executable, args in
                if executable == "/usr/bin/hdiutil" && args.first == "attach" {
                    return ProcessExecutionResult(exitCode: 0, stdout: goodMountPlist)
                }
                if executable == "/usr/bin/ditto" {
                    try FileManager.default.copyItem(atPath: args[0], toPath: args[1])
                }
                if executable == "/usr/bin/codesign" {
                    return ProcessExecutionResult(exitCode: 1, stderr: Data("invalid signature".utf8))
                }
                return ProcessExecutionResult(exitCode: 0)
            }
        )
        do {
            try await installerBadSign.installAndScheduleRelaunch(dmgURL: fakeDMG, release: release)
            XCTFail("Expected codeSignatureInvalid")
        } catch let error as AppUpdateInstallerError {
            XCTAssertEqual(error, .codeSignatureInvalid("invalid signature"))
        }
        let leftoverStaging = (try? FileManager.default.contentsOfDirectory(atPath: cache3.path)) ?? []
        XCTAssertTrue(leftoverStaging.isEmpty, "Staging directory should be cleaned up on codesign failure")
    }

    // MARK: - UpdateController Tests

    @MainActor
    func testUpdateControllerCheckDeduplicationUpToDateAndSkipBehavior() async throws {
        let (store, cleanup) = try makeIsolatedDefaultsStore()
        defer { cleanup() }

        let release = makeSampleRelease(version: "1.2.0")
        let checker = MockReleaseChecker(release: release, delayNanoseconds: 50_000_000)
        let installer = MockUpdateInstaller()

        let controller = UpdateController(
            defaultsStore: store,
            releaseClient: checker,
            installer: installer,
            currentVersionProvider: { "1.1.0" },
            nowProvider: { Date(timeIntervalSince1970: 1_796_200_000) }
        )

        var presentedCount = 0
        var completedEvents: [(Bool, CheckForUpdatesOutcome)] = []
        controller.onPresentSoftwareUpdate = { presentedCount += 1 }
        controller.onCheckCompleted = { userInitiated, outcome in
            completedEvents.append((userInitiated, outcome))
        }

        // Concurrent checks should deduplicate to a single fetch
        async let first = controller.checkForUpdates(userInitiated: false)
        async let second = controller.checkForUpdates(userInitiated: true)
        let (outcome1, outcome2) = await (first, second)

        XCTAssertEqual(outcome1, .updateAvailable(release))
        XCTAssertEqual(outcome2, .updateAvailable(release))
        XCTAssertEqual(checker.fetchCount, 1)
        XCTAssertEqual(store.lastUpdateCheckTimestamp, 1_796_200_000)
        XCTAssertEqual(presentedCount, 1)
        XCTAssertEqual(completedEvents.count, 1)
        XCTAssertTrue(completedEvents[0].0) // Upgraded to userInitiated: true
        XCTAssertEqual(controller.currentStatus, .available(release: release, isDownloaded: false))

        // Skip version resets to idle & persists skippedUpdateVersion
        controller.performUserAction(.skipVersion("1.2.0"))
        XCTAssertEqual(store.skippedUpdateVersion, "1.2.0")
        XCTAssertEqual(controller.currentStatus, .idle)

        // Background check silently respects skipped version
        presentedCount = 0
        completedEvents.removeAll()
        _ = await controller.checkForUpdates(userInitiated: false)
        XCTAssertEqual(controller.currentStatus, .idle)
        XCTAssertEqual(presentedCount, 0)
        XCTAssertTrue(completedEvents.isEmpty)

        // Manual check bypasses skipped version and presents update
        let manualOutcome = await controller.checkForUpdates(userInitiated: true)
        XCTAssertEqual(manualOutcome, .updateAvailable(release))
        XCTAssertEqual(presentedCount, 1)
        XCTAssertEqual(controller.currentStatus, .available(release: release, isDownloaded: false))

        // Up-to-date when current >= latest
        let upToDateController = UpdateController(
            defaultsStore: store,
            releaseClient: MockReleaseChecker(release: release),
            installer: installer,
            currentVersionProvider: { "1.2.0" }
        )
        var upToDateOutcome: CheckForUpdatesOutcome?
        upToDateController.onCheckCompleted = { _, outcome in upToDateOutcome = outcome }
        let res = await upToDateController.checkForUpdates(userInitiated: true)
        XCTAssertEqual(res, .upToDate(currentVersion: "1.2.0"))
        XCTAssertEqual(upToDateOutcome, .upToDate(currentVersion: "1.2.0"))
        XCTAssertEqual(upToDateController.currentStatus, .upToDate(checkedVersion: "1.2.0"))
    }

    @MainActor
    func testUpdateControllerManualInstallCancelAndDismissError() async throws {
        let (store, cleanup) = try makeIsolatedDefaultsStore()
        defer { cleanup() }

        let release = makeSampleRelease(version: "1.2.0")
        let installer = MockUpdateInstaller(downloadDelayNanoseconds: 250_000_000)
        let controller = UpdateController(
            defaultsStore: store,
            releaseClient: MockReleaseChecker(release: release),
            installer: installer,
            currentVersionProvider: { "1.1.0" }
        )

        var terminateCount = 0
        controller.requestApplicationTermination = { terminateCount += 1 }

        _ = await controller.checkForUpdates(userInitiated: true)
        XCTAssertEqual(controller.currentStatus, .available(release: release, isDownloaded: false))

        // Cancel during download returns to .available
        controller.performUserAction(.installAndRelaunch)
        try await Task.sleep(nanoseconds: 25_000_000)
        controller.performUserAction(.cancelDownload)
        XCTAssertEqual(controller.currentStatus, .available(release: release, isDownloaded: false))
        XCTAssertEqual(terminateCount, 0)

        // Failed install transitions to .failed, and .dismissError returns to .available
        installer.setInstallError(AppUpdateInstallerError.codeSignatureInvalid("bad sig"))
        installer.setDownloadDelay(0)
        controller.performUserAction(.installAndRelaunch)
        await controller.waitForActiveInstall()
        if case .failed(let message, let failedRelease) = controller.currentStatus {
            XCTAssertTrue(message.contains("bad sig"))
            XCTAssertEqual(failedRelease, release)
        } else {
            XCTFail("Expected failed status, got \(controller.currentStatus)")
        }
        XCTAssertEqual(terminateCount, 0)

        controller.performUserAction(.dismissError)
        XCTAssertEqual(controller.currentStatus, .available(release: release, isDownloaded: false))

        // Successful install triggers requestApplicationTermination
        installer.setInstallError(nil)
        controller.performUserAction(.installAndRelaunch)
        await controller.waitForActiveInstall()
        XCTAssertEqual(installer.installCallCount, 1)
        XCTAssertEqual(terminateCount, 1)
    }

    @MainActor
    func testUpdateControllerAutoInstallWaitsForIdleAndFallsBackOnError() async throws {
        let (store, cleanup) = try makeIsolatedDefaultsStore()
        defer { cleanup() }
        store.automaticallyInstallUpdates = true

        let release = makeSampleRelease(version: "1.2.0")
        let installer = MockUpdateInstaller()
        let controller = UpdateController(
            defaultsStore: store,
            releaseClient: MockReleaseChecker(release: release),
            installer: installer,
            currentVersionProvider: { "1.1.0" },
            autoRelaunchPollInterval: 0.01
        )

        var canRelaunchChecks = 0
        var terminateCalled = false
        var presentedCount = 0

        controller.canAutoRelaunchNow = {
            canRelaunchChecks += 1
            return canRelaunchChecks >= 3
        }
        controller.requestApplicationTermination = { terminateCalled = true }
        controller.onPresentSoftwareUpdate = { presentedCount += 1 }

        _ = await controller.checkForUpdates(userInitiated: false)

        XCTAssertGreaterThanOrEqual(canRelaunchChecks, 3)
        XCTAssertEqual(installer.installCallCount, 1)
        XCTAssertTrue(terminateCalled)
        XCTAssertEqual(presentedCount, 0)

        // Failure during auto-install falls back to presenting the Software Update window with error
        let failingInstaller = MockUpdateInstaller(installError: AppUpdateInstallerError.mountFailed("corrupt dmg"))
        let failingController = UpdateController(
            defaultsStore: store,
            releaseClient: MockReleaseChecker(release: release),
            installer: failingInstaller,
            currentVersionProvider: { "1.1.0" },
            autoRelaunchPollInterval: 0.01
        )
        var fallbackPresented = false
        failingController.onPresentSoftwareUpdate = { fallbackPresented = true }

        _ = await failingController.checkForUpdates(userInitiated: false)
        XCTAssertTrue(fallbackPresented)
        if case .failed(let msg, let failedRelease) = failingController.currentStatus {
            XCTAssertTrue(msg.contains("corrupt dmg"))
            XCTAssertEqual(failedRelease, release)
        } else {
            XCTFail("Expected failed status on auto-install failure")
        }
    }

    @MainActor
    func testUpdateControllerAutomaticSchedulerHonorsMinimumInterval() async throws {
        let (store, cleanup) = try makeIsolatedDefaultsStore()
        defer { cleanup() }

        let now = Date(timeIntervalSince1970: 1_796_300_000)
        // Recent check within minimumCheckInterval -> should skip initial check
        store.lastUpdateCheckTimestamp = now.timeIntervalSince1970 - 60

        let checkerRecent = MockReleaseChecker(release: nil)
        let recentController = UpdateController(
            defaultsStore: store,
            releaseClient: checkerRecent,
            installer: MockUpdateInstaller(),
            currentVersionProvider: { "1.1.0" },
            nowProvider: { now },
            initialCheckDelay: 0.01,
            minimumCheckInterval: 4 * 3600,
            periodicCheckInterval: 60
        )
        recentController.startAutomaticChecksIfNeeded()
        try await Task.sleep(nanoseconds: 60_000_000)
        recentController.stopAutomaticChecks()
        XCTAssertEqual(checkerRecent.fetchCount, 0)

        // Stale check beyond minimumCheckInterval -> runs initial check
        store.lastUpdateCheckTimestamp = now.timeIntervalSince1970 - (5 * 3600)
        let checkerStale = MockReleaseChecker(release: nil)
        let staleController = UpdateController(
            defaultsStore: store,
            releaseClient: checkerStale,
            installer: MockUpdateInstaller(),
            currentVersionProvider: { "1.1.0" },
            nowProvider: { now },
            initialCheckDelay: 0.01,
            minimumCheckInterval: 4 * 3600,
            periodicCheckInterval: 60
        )
        staleController.startAutomaticChecksIfNeeded()
        try await Task.sleep(nanoseconds: 80_000_000)
        staleController.stopAutomaticChecks()
        XCTAssertEqual(checkerStale.fetchCount, 1)
    }

    @MainActor
    func testUpdateControllerSkipVersionDuringActiveDownloadRemainsIdle() async throws {
        let (store, cleanup) = try makeIsolatedDefaultsStore()
        defer { cleanup() }

        let release = makeSampleRelease(version: "2.0.0")
        let installer = MockUpdateInstaller(downloadDelayNanoseconds: 400_000_000)
        let controller = UpdateController(
            defaultsStore: store,
            releaseClient: MockReleaseChecker(release: release),
            installer: installer,
            currentVersionProvider: { "1.1.0" }
        )

        _ = await controller.checkForUpdates(userInitiated: true)
        XCTAssertEqual(controller.currentStatus, .available(release: release, isDownloaded: false))

        controller.performUserAction(.installAndRelaunch)
        try await Task.sleep(nanoseconds: 40_000_000)
        guard case .inProgress(let activeRelease, _) = controller.currentStatus else {
            XCTFail("Expected .inProgress status while download is running, got \(controller.currentStatus)")
            return
        }
        XCTAssertEqual(activeRelease, release)

        var recordedStatusesAfterSkip: [UpdateStatusSnapshot] = []
        controller.onStatusChanged = { status in
            recordedStatusesAfterSkip.append(status)
        }
        controller.performUserAction(.skipVersion(release.version))

        // Wait for the cancelled download task's catch block to unwind cleanly.
        try await Task.sleep(nanoseconds: 80_000_000)

        XCTAssertEqual(store.skippedUpdateVersion, release.version)
        XCTAssertEqual(controller.currentStatus, .idle)
        XCTAssertEqual(recordedStatusesAfterSkip, [.idle])
        XCTAssertEqual(installer.installCallCount, 0)
    }

    func testDefaultFileDownloaderPreCancelledTaskThrowsCancellationErrorWithoutLeaking() async throws {
        let cacheDir = try makeTempDirectory(prefix: "BobClipPreCancelDownload")
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let installer = AppUpdateInstaller(
            cacheDirectory: cacheDir,
            enforceTrustedHosts: true
        )
        let release = makeSampleRelease(version: "2.5.0")

        let cancelledTask = Task<URL, Error> {
            // Wait briefly until the outer scope cancels us before entering downloadAndVerifyDMG.
            while !Task.isCancelled {
                await Task.yield()
            }
            return try await installer.downloadAndVerifyDMG(for: release) { _ in }
        }
        cancelledTask.cancel()

        do {
            _ = try await cancelledTask.value
            XCTFail("Expected pre-cancelled download task to throw CancellationError")
        } catch is CancellationError {
            // Expected: continuation resumed cleanly without leaking or performing network I/O.
        } catch {
            XCTFail("Expected CancellationError, got: \(error)")
        }
    }

    // MARK: - Helpers

    private func makeIsolatedDefaultsStore() throws -> (DefaultsStore, () -> Void) {
        let suiteName = "com.bobclip.tests.updatecontroller.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = DefaultsStore(defaults: defaults)
        return (store, { defaults.removePersistentDomain(forName: suiteName) })
    }

    private func makeTempDirectory(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeSampleRelease(version: String, byteCount: Int64? = 1024) -> UpdateReleaseInfo {
        UpdateReleaseInfo(
            version: version,
            tagName: "v\(version)",
            title: "BobClip \(version)",
            releaseNotes: "## Release Notes\n- Improvement",
            htmlURL: URL(string: "https://github.com/binarrii/BobClip/releases/tag/v\(version)")!,
            dmgDownloadURL: URL(string: "https://github.com/binarrii/BobClip/releases/download/v\(version)/BobClip-\(version)-universal.dmg")!,
            dmgAssetName: "BobClip-\(version)-universal.dmg",
            dmgByteCount: byteCount,
            checksumsDownloadURL: URL(string: "https://github.com/binarrii/BobClip/releases/download/v\(version)/SHA256SUMS.txt")!,
            publishedAt: Date(timeIntervalSince1970: 1_796_000_000)
        )
    }

    private func createFakeAppBundle(at appURL: URL, bundleIdentifier: String, shortVersion: String) throws {
        let contentsDir = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsDir, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundleShortVersionString": shortVersion,
            "CFBundleVersion": "10"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plistData.write(to: contentsDir.appendingPathComponent("Info.plist"))
    }

    private func makeHDIUtilPlistData(mountPoint: String) -> Data {
        let dict: [String: Any] = [
            "system-entities": [
                ["content-hint": "GUID_partition_scheme"],
                ["content-hint": "Apple_HFS", "mount-point": mountPoint]
            ]
        ]
        return (try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)) ?? Data()
    }
}

// MARK: - Mocks

private final class MockReleaseChecker: UpdateReleaseChecking, Sendable {
    private struct State {
        var release: UpdateReleaseInfo?
        var error: Error?
        var fetchCount: Int = 0
        var delayNanoseconds: UInt64
    }

    private let state: OSAllocatedUnfairLock<State>

    init(release: UpdateReleaseInfo?, error: Error? = nil, delayNanoseconds: UInt64 = 0) {
        self.state = OSAllocatedUnfairLock(
            initialState: State(release: release, error: error, delayNanoseconds: delayNanoseconds)
        )
    }

    var fetchCount: Int {
        state.withLock { $0.fetchCount }
    }

    func fetchLatestRelease() async throws -> UpdateReleaseInfo? {
        let (release, error, delay) = state.withLock { s -> (UpdateReleaseInfo?, Error?, UInt64) in
            s.fetchCount += 1
            return (s.release, s.error, s.delayNanoseconds)
        }
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
        }
        if let error {
            throw error
        }
        return release
    }

    func fetchChecksumsText(from url: URL) async throws -> String {
        ""
    }
}

private final class MockUpdateInstaller: AppUpdateInstalling, Sendable {
    private struct State {
        var cachedURL: URL?
        var downloadDelayNanoseconds: UInt64
        var installError: Error?
        var installCallCount: Int = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    init(
        cachedURL: URL? = nil,
        downloadDelayNanoseconds: UInt64 = 0,
        installError: Error? = nil
    ) {
        self.state = OSAllocatedUnfairLock(
            initialState: State(
                cachedURL: cachedURL,
                downloadDelayNanoseconds: downloadDelayNanoseconds,
                installError: installError
            )
        )
    }

    var installCallCount: Int {
        state.withLock { $0.installCallCount }
    }

    func setInstallError(_ error: Error?) {
        state.withLock { $0.installError = error }
    }

    func setDownloadDelay(_ nanoseconds: UInt64) {
        state.withLock { $0.downloadDelayNanoseconds = nanoseconds }
    }

    func cachedDMGURL(for release: UpdateReleaseInfo) -> URL? {
        state.withLock { $0.cachedURL }
    }

    func downloadAndVerifyDMG(
        for release: UpdateReleaseInfo,
        onProgress: @escaping @Sendable (UpdateProgressInfo) -> Void
    ) async throws -> URL {
        let delay = state.withLock { $0.downloadDelayNanoseconds }
        onProgress(UpdateProgressInfo(phase: .downloading, downloadedBytes: 256, totalBytes: 1024))
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
        }
        try Task.checkCancellation()
        onProgress(UpdateProgressInfo(phase: .verifying, downloadedBytes: 1024, totalBytes: 1024))
        return URL(fileURLWithPath: "/tmp/\(release.dmgAssetName)")
    }

    func installAndScheduleRelaunch(dmgURL: URL, release: UpdateReleaseInfo) async throws {
        let error = state.withLock { s -> Error? in
            if s.installError == nil {
                s.installCallCount += 1
            }
            return s.installError
        }
        if let error {
            throw error
        }
    }
}
