import BobClipCore
import CryptoKit
import Foundation
import os
import Security

/// Output captured from running a subprocess during DMG mounting, staging, or verification.
public struct ProcessExecutionResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public init(exitCode: Int32, stdout: Data = Data(), stderr: Data = Data()) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var stdoutString: String {
        String(data: stdout, encoding: .utf8) ?? ""
    }

    public var stderrString: String {
        String(data: stderr, encoding: .utf8) ?? ""
    }
}

/// Errors thrown while downloading, verifying, staging, or installing an update DMG.
public enum AppUpdateInstallerError: Error, LocalizedError, Sendable, Equatable {
    case invalidAssetName(String)
    case untrustedDownloadURL(String)
    case downloadFailed(String)
    case checksumEntryMissing(String)
    case checksumMismatch(expected: String, actual: String)
    case invalidTargetAppBundle(String)
    case targetDirectoryNotWritable(String)
    case mountFailed(String)
    case invalidMountedAppBundle(String)
    case bundleIdentifierMismatch(expected: String, actual: String?)
    case bundleVersionTooOld(expected: String, actual: String?)
    case stagingFailed(String)
    case codeSignatureInvalid(String)
    case swapLaunchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAssetName(let name):
            return "Invalid update asset filename: \(name)"
        case .untrustedDownloadURL(let urlString):
            return "Refused to download update from untrusted URL: \(urlString)"
        case .downloadFailed(let detail):
            return "Failed to download update package: \(detail)"
        case .checksumEntryMissing(let assetName):
            return "SHA256SUMS.txt does not contain an entry for \(assetName)."
        case .checksumMismatch(let expected, let actual):
            return "Update integrity check failed (expected SHA-256 \(expected), got \(actual))."
        case .invalidTargetAppBundle(let path):
            return "BobClip cannot self-update from this location: \(path). Move BobClip.app to /Applications and try again."
        case .targetDirectoryNotWritable(let path):
            return "Cannot update BobClip because \(path) is not writable."
        case .mountFailed(let detail):
            return "Failed to mount update disk image: \(detail)"
        case .invalidMountedAppBundle(let detail):
            return "Update disk image does not contain a valid BobClip.app bundle: \(detail)"
        case .bundleIdentifierMismatch(let expected, let actual):
            return "Update bundle identifier mismatch (expected \(expected), found \(actual ?? "nil"))."
        case .bundleVersionTooOld(let expected, let actual):
            return "Update bundle version \(actual ?? "unknown") is older than expected release \(expected)."
        case .stagingFailed(let detail):
            return "Failed to stage update bundle: \(detail)"
        case .codeSignatureInvalid(let detail):
            return "Update code signature verification failed: \(detail)"
        case .swapLaunchFailed(let detail):
            return "Failed to launch update swap helper: \(detail)"
        }
    }
}

/// Protocol abstracting DMG download, verification, and swap installation for `UpdateController`.
public protocol AppUpdateInstalling: Sendable {
    func cachedDMGURL(for release: UpdateReleaseInfo) -> URL?
    func downloadAndVerifyDMG(
        for release: UpdateReleaseInfo,
        onProgress: @escaping @Sendable (UpdateProgressInfo) -> Void
    ) async throws -> URL
    func installAndScheduleRelaunch(dmgURL: URL, release: UpdateReleaseInfo) async throws
}

/// Downloads, verifies, mounts, stages, code-sign checks, and atomically swaps BobClip.app from a DMG release.
public final class AppUpdateInstaller: AppUpdateInstalling, Sendable {
    public typealias ProcessRunner = @Sendable (_ executablePath: String, _ arguments: [String]) async throws -> ProcessExecutionResult
    public typealias DetachedProcessSpawner = @Sendable (_ executablePath: String, _ arguments: [String]) throws -> Void
    public typealias FileDownloader = @Sendable (
        _ url: URL,
        _ destinationURL: URL,
        _ onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws -> Void
    public typealias ChecksumsFetcher = @Sendable (_ url: URL) async throws -> String
    public typealias AdHocSignatureChecker = @Sendable (_ appBundleURL: URL) -> Bool

    public static let defaultLSRegisterPath =
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    /// POSIX shell script invoked strictly with positional arguments (`$1`..`$6`), zero shell interpolation:
    /// `$1` = host PID, `$2` = staged `.app`, `$3` = target `.app`, `$4` = staging dir, `$5` = lsregister path, `$6` = "1" if ad-hoc signed.
    public static let swapAndRelaunchShellScript = #"""
trap '' HUP
HOST_PID="$1"
STAGED="$2"
TARGET="$3"
STAGING_DIR="$4"
LSREGISTER="$5"
RESET_ADHOC_TCC="$6"

i=0
while [ "$i" -lt 75 ]; do
    if ! /bin/kill -0 "$HOST_PID" 2>/dev/null; then
        break
    fi
    /bin/sleep 0.2
    i=$((i + 1))
done

BACKUP="${TARGET}.previous.$$"
if [ -e "$TARGET" ]; then
    if ! /bin/mv "$TARGET" "$BACKUP"; then
        exit 1
    fi
fi

if ! /bin/mv "$STAGED" "$TARGET"; then
    if [ -e "$BACKUP" ]; then
        /bin/mv "$BACKUP" "$TARGET" >/dev/null 2>&1 || true
    fi
    exit 1
fi

if [ -e "$BACKUP" ]; then
    /bin/rm -rf "$BACKUP" >/dev/null 2>&1 || true
fi

/usr/bin/xattr -cr "$TARGET" >/dev/null 2>&1 || true

if [ -n "$LSREGISTER" ] && [ -x "$LSREGISTER" ]; then
    "$LSREGISTER" -u "$STAGED/Contents/Helpers/BobClipSettings.app" >/dev/null 2>&1 || true
    "$LSREGISTER" -u "$STAGED" >/dev/null 2>&1 || true
fi

if [ -n "$STAGING_DIR" ] && [ -d "$STAGING_DIR" ]; then
    /bin/rm -rf "$STAGING_DIR" >/dev/null 2>&1 || true
fi

if [ "$RESET_ADHOC_TCC" = "1" ]; then
    /usr/bin/tccutil reset Accessibility com.bobclip.app >/dev/null 2>&1 || true
fi

/usr/bin/open "$TARGET" >/dev/null 2>&1 || true
"""#

    public let cacheDirectory: URL
    public let targetAppURLProvider: @Sendable () -> URL
    public let hostPIDProvider: @Sendable () -> Int32
    public let expectedBundleIdentifier: String
    public let appBundleName: String
    public let lsregisterPath: String
    public let enforceTrustedHosts: Bool

    private let fileDownloader: FileDownloader
    private let checksumsFetcher: ChecksumsFetcher
    private let processRunner: ProcessRunner
    private let detachedSpawner: DetachedProcessSpawner
    private let adHocSignatureChecker: AdHocSignatureChecker
    private let logger: DebugConsoleLogger

    public init(
        cacheDirectory: URL = AppInfo.updatesCacheDirectory,
        targetAppURLProvider: @escaping @Sendable () -> URL = { Bundle.main.bundleURL },
        hostPIDProvider: @escaping @Sendable () -> Int32 = { ProcessInfo.processInfo.processIdentifier },
        expectedBundleIdentifier: String = AppInfo.defaultBundleIdentifier,
        appBundleName: String = "\(AppInfo.appName).app",
        lsregisterPath: String = AppUpdateInstaller.defaultLSRegisterPath,
        enforceTrustedHosts: Bool = true,
        fileDownloader: FileDownloader? = nil,
        checksumsFetcher: ChecksumsFetcher? = nil,
        processRunner: ProcessRunner? = nil,
        detachedSpawner: DetachedProcessSpawner? = nil,
        adHocSignatureChecker: AdHocSignatureChecker? = nil,
        logger: DebugConsoleLogger = .shared
    ) {
        self.cacheDirectory = cacheDirectory
        self.targetAppURLProvider = targetAppURLProvider
        self.hostPIDProvider = hostPIDProvider
        self.expectedBundleIdentifier = expectedBundleIdentifier
        self.appBundleName = appBundleName
        self.lsregisterPath = lsregisterPath
        self.enforceTrustedHosts = enforceTrustedHosts
        self.fileDownloader = fileDownloader ?? Self.makeDefaultFileDownloader(enforceTrustedHosts: enforceTrustedHosts)
        self.checksumsFetcher = checksumsFetcher ?? { url in
            let client = GitHubReleaseClient(enforceTrustedHosts: enforceTrustedHosts)
            return try await client.fetchChecksumsText(from: url)
        }
        self.processRunner = processRunner ?? Self.defaultProcessRunner
        self.detachedSpawner = detachedSpawner ?? Self.defaultDetachedSpawner
        self.adHocSignatureChecker = adHocSignatureChecker ?? Self.defaultIsAdHocSigned(at:)
        self.logger = logger
    }

    /// Computes the sanitized local cache file URL for a release's DMG asset.
    public func expectedDMGURL(for release: UpdateReleaseInfo) throws -> URL {
        let trimmed = release.dmgAssetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains(".."),
              trimmed.lowercased().hasSuffix(".dmg") else {
            throw AppUpdateInstallerError.invalidAssetName(release.dmgAssetName)
        }
        return cacheDirectory.appendingPathComponent(trimmed, isDirectory: false)
    }

    /// Returns the cached DMG URL if it already exists on disk with expected size (when known).
    public func cachedDMGURL(for release: UpdateReleaseInfo) -> URL? {
        guard let url = try? expectedDMGURL(for: release) else { return nil }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
              fileSize > 0 else {
            return nil
        }
        if let expectedSize = release.dmgByteCount, expectedSize > 0, fileSize != expectedSize {
            return nil
        }
        return url
    }

    /// Downloads the DMG (if not already cached) and verifies its SHA-256 digest against `SHA256SUMS.txt` when present.
    public func downloadAndVerifyDMG(
        for release: UpdateReleaseInfo,
        onProgress: @escaping @Sendable (UpdateProgressInfo) -> Void
    ) async throws -> URL {
        if enforceTrustedHosts && !GitHubReleaseClient.isTrustedGitHubURL(release.dmgDownloadURL) {
            throw AppUpdateInstallerError.untrustedDownloadURL(release.dmgDownloadURL.absoluteString)
        }
        if let checksumsURL = release.checksumsDownloadURL,
           enforceTrustedHosts && !GitHubReleaseClient.isTrustedGitHubURL(checksumsURL) {
            throw AppUpdateInstallerError.untrustedDownloadURL(checksumsURL.absoluteString)
        }

        let destinationURL = try expectedDMGURL(for: release)
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        if let cached = cachedDMGURL(for: release) {
            logger.log(level: .info, category: "Updater", message: "Using cached update DMG for v\(release.version).")
            let fileSize = Self.fileByteCount(at: cached) ?? release.dmgByteCount ?? 0
            onProgress(UpdateProgressInfo(phase: .verifying, downloadedBytes: fileSize, totalBytes: release.dmgByteCount ?? fileSize))
            try await verifyChecksumIfAvailable(dmgURL: cached, release: release)
            return cached
        }

        let partURL = cacheDirectory.appendingPathComponent(".\(destinationURL.lastPathComponent).\(UUID().uuidString).part", isDirectory: false)
        onProgress(UpdateProgressInfo(phase: .downloading, downloadedBytes: 0, totalBytes: release.dmgByteCount))

        do {
            try await fileDownloader(release.dmgDownloadURL, partURL) { downloaded, total in
                onProgress(
                    UpdateProgressInfo(
                        phase: .downloading,
                        downloadedBytes: downloaded,
                        totalBytes: total ?? release.dmgByteCount
                    )
                )
            }
            try Task.checkCancellation()

            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: partURL, to: destinationURL)
        } catch {
            try? FileManager.default.removeItem(at: partURL)
            throw error
        }

        let downloadedSize = Self.fileByteCount(at: destinationURL) ?? release.dmgByteCount ?? 0
        onProgress(UpdateProgressInfo(phase: .verifying, downloadedBytes: downloadedSize, totalBytes: release.dmgByteCount ?? downloadedSize))

        try await verifyChecksumIfAvailable(dmgURL: destinationURL, release: release)
        return destinationURL
    }

    /// Validates target app path, silently mounts the DMG, validates and stages the `.app`, verifies code signature,
    /// and spawns a detached swap-and-relaunch shell script.
    public func installAndScheduleRelaunch(dmgURL: URL, release: UpdateReleaseInfo) async throws {
        let targetAppURL = targetAppURLProvider()
        try validateTargetAppURL(targetAppURL)

        let mountResult = try await processRunner(
            "/usr/bin/hdiutil",
            ["attach", dmgURL.path, "-nobrowse", "-readonly", "-noverify", "-plist"]
        )
        guard mountResult.exitCode == 0 else {
            let detail = mountResult.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AppUpdateInstallerError.mountFailed(detail.isEmpty ? "hdiutil attach exited with \(mountResult.exitCode)." : detail)
        }
        guard let mountPoint = Self.parseMountPoint(fromHDIUtilPlistData: mountResult.stdout) else {
            throw AppUpdateInstallerError.mountFailed("Unable to determine mount point from hdiutil plist output.")
        }

        var isMounted = true
        let detachMount: @Sendable () async -> Void = { [processRunner] in
            _ = try? await processRunner("/usr/bin/hdiutil", ["detach", mountPoint, "-force"])
        }

        let stagingDir = cacheDirectory.appendingPathComponent("Staging-\(UUID().uuidString)", isDirectory: true)
        var didSpawnSwapper = false

        do {
            let mountedAppURL = URL(fileURLWithPath: mountPoint, isDirectory: true)
                .appendingPathComponent(appBundleName, isDirectory: true)
            try validateMountedAppBundle(at: mountedAppURL, release: release)

            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            let stagedAppURL = stagingDir.appendingPathComponent(appBundleName, isDirectory: true)

            let dittoResult = try await processRunner("/usr/bin/ditto", [mountedAppURL.path, stagedAppURL.path])
            guard dittoResult.exitCode == 0 else {
                let detail = dittoResult.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
                throw AppUpdateInstallerError.stagingFailed(detail.isEmpty ? "ditto exited with \(dittoResult.exitCode)." : detail)
            }

            let xattrResult = try await processRunner("/usr/bin/xattr", ["-cr", stagedAppURL.path])
            guard xattrResult.exitCode == 0 else {
                let detail = xattrResult.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
                throw AppUpdateInstallerError.stagingFailed(detail.isEmpty ? "xattr -cr exited with \(xattrResult.exitCode)." : detail)
            }

            await detachMount()
            isMounted = false

            let codesignResult = try await processRunner(
                "/usr/bin/codesign",
                ["--verify", "--deep", "--strict", stagedAppURL.path]
            )
            guard codesignResult.exitCode == 0 else {
                let detail = codesignResult.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
                throw AppUpdateInstallerError.codeSignatureInvalid(detail.isEmpty ? "codesign exited with \(codesignResult.exitCode)." : detail)
            }

            let isAdHoc = adHocSignatureChecker(stagedAppURL)
            let hostPID = hostPIDProvider()
            let args: [String] = [
                "-c",
                Self.swapAndRelaunchShellScript,
                "--",
                String(hostPID),
                stagedAppURL.path,
                targetAppURL.path,
                stagingDir.path,
                lsregisterPath,
                isAdHoc ? "1" : "0"
            ]

            do {
                try detachedSpawner("/bin/sh", args)
                didSpawnSwapper = true
                logger.log(
                    level: .info,
                    category: "Updater",
                    message: "Scheduled update swap to v\(release.version) (adHoc=\(isAdHoc))."
                )
            } catch {
                throw AppUpdateInstallerError.swapLaunchFailed(error.localizedDescription)
            }
        } catch {
            if isMounted {
                await detachMount()
            }
            if !didSpawnSwapper {
                try? FileManager.default.removeItem(at: stagingDir)
            }
            throw error
        }
    }

    // MARK: - Validation & Checksum Helpers

    /// Validates that the running `.app` bundle can be safely replaced in place.
    public func validateTargetAppURL(_ targetURL: URL) throws {
        let standardizedPath = targetURL.standardizedFileURL.path
        guard targetURL.pathExtension.lowercased() == "app" else {
            throw AppUpdateInstallerError.invalidTargetAppBundle(standardizedPath)
        }
        if standardizedPath.hasPrefix("/Volumes/") || standardizedPath.contains("/AppTranslocation/") {
            throw AppUpdateInstallerError.invalidTargetAppBundle(standardizedPath)
        }
        let parentDir = targetURL.standardizedFileURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            throw AppUpdateInstallerError.targetDirectoryNotWritable(parentDir.path)
        }
    }

    /// Computes the lowercased hex SHA-256 digest of a file using streaming 64 KB reads.
    public static func computeSHA256(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 64 * 1024
        while true {
            let chunk = try autoreleasepool {
                try handle.read(upToCount: chunkSize)
            }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Parses the mount point path from `hdiutil attach -plist` stdout data.
    public static func parseMountPoint(fromHDIUtilPlistData data: Data) -> String? {
        let plistData: Data
        if let xmlMarker = "<?xml".data(using: .utf8),
           let range = data.range(of: xmlMarker),
           range.lowerBound > data.startIndex {
            plistData = data.subdata(in: range.lowerBound..<data.endIndex)
        } else {
            plistData = data
        }

        guard let object = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil),
              let dict = object as? [String: Any],
              let entities = dict["system-entities"] as? [[String: Any]] else {
            return nil
        }
        for entity in entities {
            if let mountPoint = entity["mount-point"] as? String, !mountPoint.isEmpty {
                return mountPoint
            }
        }
        return nil
    }

    private func verifyChecksumIfAvailable(dmgURL: URL, release: UpdateReleaseInfo) async throws {
        guard let checksumsURL = release.checksumsDownloadURL else { return }

        let checksumsText = try await checksumsFetcher(checksumsURL)
        guard let expectedHash = GitHubReleaseClient.parseSHA256Sums(checksumsText, forAssetName: release.dmgAssetName) else {
            try? FileManager.default.removeItem(at: dmgURL)
            throw AppUpdateInstallerError.checksumEntryMissing(release.dmgAssetName)
        }

        let actualHash = try Self.computeSHA256(of: dmgURL)
        guard actualHash.caseInsensitiveCompare(expectedHash) == .orderedSame else {
            try? FileManager.default.removeItem(at: dmgURL)
            throw AppUpdateInstallerError.checksumMismatch(expected: expectedHash.lowercased(), actual: actualHash.lowercased())
        }
    }

    private func validateMountedAppBundle(at appURL: URL, release: UpdateReleaseInfo) throws {
        let infoPlistURL = appURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)
        guard FileManager.default.fileExists(atPath: infoPlistURL.path),
              let data = try? Data(contentsOf: infoPlistURL),
              let plistObject = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let plist = plistObject as? [String: Any] else {
            throw AppUpdateInstallerError.invalidMountedAppBundle("Missing or unreadable Contents/Info.plist at \(appURL.path).")
        }

        let bundleID = plist["CFBundleIdentifier"] as? String
        guard bundleID == expectedBundleIdentifier else {
            throw AppUpdateInstallerError.bundleIdentifierMismatch(expected: expectedBundleIdentifier, actual: bundleID)
        }

        let shortVersion = plist["CFBundleShortVersionString"] as? String
        guard let actualVersion = shortVersion.flatMap(SemanticVersion.init(_:)),
              let expectedVersion = SemanticVersion(release.version),
              actualVersion >= expectedVersion else {
            throw AppUpdateInstallerError.bundleVersionTooOld(expected: release.version, actual: shortVersion)
        }
    }

    private static func fileByteCount(at url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            return nil
        }
        return size
    }

    // MARK: - Default Implementations

    public static func defaultIsAdHocSigned(at appBundleURL: URL) -> Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(appBundleURL as CFURL, SecCSFlags(), &staticCode) == errSecSuccess,
              let staticCode else {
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

    public static let defaultProcessRunner: ProcessRunner = { executablePath, arguments in
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe
            process.standardInput = FileHandle.nullDevice

            let stdoutBox = OSAllocatedUnfairLock(initialState: Data())
            let stderrBox = OSAllocatedUnfairLock(initialState: Data())

            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                stdoutBox.withLock { $0 = data }
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                stderrBox.withLock { $0 = data }
                group.leave()
            }

            process.terminationHandler = { proc in
                group.notify(queue: DispatchQueue.global(qos: .utility)) {
                    let out = stdoutBox.withLock { $0 }
                    let err = stderrBox.withLock { $0 }
                    continuation.resume(
                        returning: ProcessExecutionResult(
                            exitCode: proc.terminationStatus,
                            stdout: out,
                            stderr: err
                        )
                    )
                }
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.closeFile()
                stderrPipe.fileHandleForReading.closeFile()
                continuation.resume(throwing: error)
            }
        }
    }

    public static let defaultDetachedSpawner: DetachedProcessSpawner = { executablePath, arguments in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    private static func makeDefaultFileDownloader(enforceTrustedHosts: Bool) -> FileDownloader {
        { url, destinationURL, onProgress in
            let delegate = StreamingFileDownloadDelegate(
                destinationURL: destinationURL,
                enforceTrustedHosts: enforceTrustedHosts,
                onProgress: onProgress
            )
            let config = URLSessionConfiguration.ephemeral
            config.waitsForConnectivity = false
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 600
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue(AppInfo.userAgentString, forHTTPHeaderField: "User-Agent")

            let task = session.dataTask(with: request)
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    delegate.start(task: task, session: session, continuation: continuation)
                }
            } onCancel: {
                delegate.cancel()
            }
        }
    }
}

/// Thread-safe streaming `URLSessionDataDelegate` that writes chunks directly to disk and reports download progress.
private final class StreamingFileDownloadDelegate: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private struct State {
        var fileHandle: FileHandle?
        var downloadedBytes: Int64 = 0
        var expectedBytes: Int64?
        var continuation: CheckedContinuation<Void, Error>?
        var session: URLSession?
        var task: URLSessionDataTask?
        var isCancelled = false
        var isCompleted = false
    }

    private let destinationURL: URL
    private let enforceTrustedHosts: Bool
    private let onProgress: @Sendable (Int64, Int64?) -> Void
    private let lock = OSAllocatedUnfairLock<State>(initialState: State())

    init(
        destinationURL: URL,
        enforceTrustedHosts: Bool,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) {
        self.destinationURL = destinationURL
        self.enforceTrustedHosts = enforceTrustedHosts
        self.onProgress = onProgress
        super.init()
    }

    func start(task: URLSessionDataTask, session: URLSession, continuation: CheckedContinuation<Void, Error>) {
        let alreadyCancelled: Bool = lock.withLock { state in
            if state.isCancelled || state.isCompleted {
                state.isCompleted = true
                return true
            }
            state.continuation = continuation
            state.session = session
            state.task = task
            return false
        }

        if alreadyCancelled {
            task.cancel()
            session.invalidateAndCancel()
            continuation.resume(throwing: CancellationError())
            return
        }

        task.resume()
    }

    func cancel() {
        let (continuation, handle, session, task) = lock.withLock {
            state -> (CheckedContinuation<Void, Error>?, FileHandle?, URLSession?, URLSessionDataTask?) in
            state.isCancelled = true
            guard !state.isCompleted else { return (nil, nil, nil, nil) }
            guard let cont = state.continuation else {
                // `start(...)` has not run yet; it will observe `isCancelled == true` and resume immediately.
                return (nil, nil, nil, nil)
            }
            state.isCompleted = true
            let fh = state.fileHandle
            let sess = state.session
            let activeTask = state.task
            state.continuation = nil
            state.fileHandle = nil
            state.session = nil
            state.task = nil
            return (cont, fh, sess, activeTask)
        }

        try? handle?.close()
        task?.cancel()
        session?.invalidateAndCancel()
        continuation?.resume(throwing: CancellationError())
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if enforceTrustedHosts,
           let nextURL = request.url,
           !GitHubReleaseClient.isTrustedGitHubURL(nextURL) {
            completionHandler(nil)
            finish(with: .failure(AppUpdateInstallerError.untrustedDownloadURL(nextURL.absoluteString)))
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(with: .failure(AppUpdateInstallerError.downloadFailed("Invalid HTTP response.")))
            return
        }
        guard (200...299).contains(http.statusCode) else {
            completionHandler(.cancel)
            finish(with: .failure(AppUpdateInstallerError.downloadFailed("HTTP status \(http.statusCode).")))
            return
        }

        do {
            FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: destinationURL)
            let expected: Int64? = response.expectedContentLength > 0 ? response.expectedContentLength : nil
            let accepted: Bool = lock.withLock { state in
                guard !state.isCompleted, !state.isCancelled else {
                    return false
                }
                state.fileHandle = handle
                state.expectedBytes = expected
                return true
            }
            guard accepted else {
                try? handle.close()
                completionHandler(.cancel)
                return
            }
            onProgress(0, expected)
            completionHandler(.allow)
        } catch {
            completionHandler(.cancel)
            finish(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let result: Result<(Int64, Int64?), Error> = lock.withLock { state in
            guard !state.isCompleted, let handle = state.fileHandle else {
                return .success((state.downloadedBytes, state.expectedBytes))
            }
            do {
                try handle.write(contentsOf: data)
                state.downloadedBytes += Int64(data.count)
                return .success((state.downloadedBytes, state.expectedBytes))
            } catch {
                return .failure(error)
            }
        }

        switch result {
        case .success(let (downloaded, expected)):
            onProgress(downloaded, expected)
        case .failure(let error):
            dataTask.cancel()
            finish(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                finish(with: .failure(CancellationError()))
            } else {
                finish(with: .failure(AppUpdateInstallerError.downloadFailed(error.localizedDescription)))
            }
        } else {
            finish(with: .success(()))
        }
    }

    private func finish(with result: Result<Void, Error>) {
        let (continuation, handle, session) = lock.withLock { state -> (CheckedContinuation<Void, Error>?, FileHandle?, URLSession?) in
            guard !state.isCompleted else { return (nil, nil, nil) }
            state.isCompleted = true
            let cont = state.continuation
            let fh = state.fileHandle
            let sess = state.session
            state.continuation = nil
            state.fileHandle = nil
            state.session = nil
            state.task = nil
            return (cont, fh, sess)
        }

        try? handle?.close()
        session?.finishTasksAndInvalidate()
        continuation?.resume(with: result)
    }
}
