import BobClipCore
import Foundation

/// Coordinates periodic and manual software update checks, download/install progress, and user actions.
@MainActor
public final class UpdateController {
    public let defaultsStore: DefaultsStore
    public let releaseClient: any UpdateReleaseChecking
    public let installer: any AppUpdateInstalling

    private let currentVersionProvider: @Sendable () -> String
    private let nowProvider: @Sendable () -> Date
    private let initialCheckDelay: TimeInterval
    private let minimumCheckInterval: TimeInterval
    private let periodicCheckInterval: TimeInterval
    private let autoRelaunchPollInterval: TimeInterval
    private let logger: DebugConsoleLogger

    public private(set) var currentStatus: UpdateStatusSnapshot = .idle

    public var onStatusChanged: (@MainActor (UpdateStatusSnapshot) -> Void)?
    public var onPresentSoftwareUpdate: (@MainActor () -> Void)?
    public var onCheckCompleted: (@MainActor (Bool, CheckForUpdatesOutcome) -> Void)?
    public var canAutoRelaunchNow: (@MainActor () -> Bool)?
    public var requestApplicationTermination: (@MainActor () -> Void)?

    private var automaticChecksTask: Task<Void, Never>?
    private var activeCheckTask: Task<CheckForUpdatesOutcome, Never>?
    private var activeCheckUserInitiated: Bool = false
    private var activeInstallTask: Task<Void, Never>?
    private var activeInstallToken: UUID?
    private var lastAvailableRelease: UpdateReleaseInfo?

    public init(
        defaultsStore: DefaultsStore = .shared,
        releaseClient: any UpdateReleaseChecking = GitHubReleaseClient(),
        installer: any AppUpdateInstalling = AppUpdateInstaller(),
        currentVersionProvider: @escaping @Sendable () -> String = { AppInfo.version },
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        initialCheckDelay: TimeInterval = 10.0,
        minimumCheckInterval: TimeInterval = 4 * 3600,
        periodicCheckInterval: TimeInterval = 12 * 3600,
        autoRelaunchPollInterval: TimeInterval = 1.0,
        logger: DebugConsoleLogger = .shared
    ) {
        self.defaultsStore = defaultsStore
        self.releaseClient = releaseClient
        self.installer = installer
        self.currentVersionProvider = currentVersionProvider
        self.nowProvider = nowProvider
        self.initialCheckDelay = max(0, initialCheckDelay)
        self.minimumCheckInterval = max(0, minimumCheckInterval)
        self.periodicCheckInterval = max(0.01, periodicCheckInterval)
        self.autoRelaunchPollInterval = max(0.01, autoRelaunchPollInterval)
        self.logger = logger
    }

    deinit {
        automaticChecksTask?.cancel()
        activeCheckTask?.cancel()
        activeInstallTask?.cancel()
    }

    /// Starts background periodic update checks if `defaultsStore.checkForUpdatesAutomatically` is enabled.
    public func startAutomaticChecksIfNeeded() {
        stopAutomaticChecks()
        guard defaultsStore.checkForUpdatesAutomatically else { return }

        let initialDelay = initialCheckDelay
        let minInterval = minimumCheckInterval
        let repeatInterval = periodicCheckInterval

        automaticChecksTask = Task { @MainActor [weak self] in
            if initialDelay > 0 {
                try? await Task.sleep(nanoseconds: Self.nanoseconds(for: initialDelay))
            }
            guard !Task.isCancelled, let self else { return }

            if self.defaultsStore.checkForUpdatesAutomatically {
                let elapsed = self.nowProvider().timeIntervalSince1970 - self.defaultsStore.lastUpdateCheckTimestamp
                if self.defaultsStore.lastUpdateCheckTimestamp <= 0 || elapsed >= minInterval {
                    _ = await self.checkForUpdates(userInitiated: false)
                }
            }

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.nanoseconds(for: repeatInterval))
                guard !Task.isCancelled else { break }
                if self.defaultsStore.checkForUpdatesAutomatically {
                    _ = await self.checkForUpdates(userInitiated: false)
                }
            }
        }
    }

    /// Stops scheduled background update checks.
    public func stopAutomaticChecks() {
        automaticChecksTask?.cancel()
        automaticChecksTask = nil
    }

    /// Checks GitHub Releases for a newer version of BobClip. Concurrent checks are deduplicated.
    @discardableResult
    public func checkForUpdates(userInitiated: Bool) async -> CheckForUpdatesOutcome {
        if case .inProgress(let release, _) = currentStatus {
            if userInitiated {
                onPresentSoftwareUpdate?()
                onCheckCompleted?(true, .updateAvailable(release))
            }
            return .updateAvailable(release)
        }

        if let existingTask = activeCheckTask {
            if userInitiated {
                activeCheckUserInitiated = true
            }
            return await existingTask.value
        }

        activeCheckUserInitiated = userInitiated
        let previousRelease = lastAvailableRelease
        var pendingAutoInstallRelease: UpdateReleaseInfo?

        let task = Task<CheckForUpdatesOutcome, Never> { @MainActor in
            let currentVersion = currentVersionProvider()
            setStatus(.checking(userInitiated: userInitiated))

            do {
                let latest = try await releaseClient.fetchLatestRelease()
                defaultsStore.lastUpdateCheckTimestamp = nowProvider().timeIntervalSince1970

                let isManual = activeCheckUserInitiated
                guard let release = latest,
                      let latestSemVer = SemanticVersion(release.version),
                      let currentSemVer = SemanticVersion(currentVersion),
                      latestSemVer > currentSemVer else {
                    setStatus(.upToDate(checkedVersion: currentVersion))
                    let outcome: CheckForUpdatesOutcome = .upToDate(currentVersion: currentVersion)
                    onCheckCompleted?(isManual, outcome)
                    return outcome
                }

                // Background checks respect the user's skipped version silently.
                if !isManual, defaultsStore.skippedUpdateVersion == release.version {
                    setStatus(.idle)
                    logger.log(
                        level: .debug,
                        category: "Updater",
                        message: "Skipping background notification for skipped version v\(release.version)."
                    )
                    return .upToDate(currentVersion: currentVersion)
                }

                lastAvailableRelease = release
                let isCached = installer.cachedDMGURL(for: release) != nil

                if !isManual && defaultsStore.automaticallyInstallUpdates {
                    pendingAutoInstallRelease = release
                    let outcome: CheckForUpdatesOutcome = .updateAvailable(release)
                    onCheckCompleted?(false, outcome)
                    return outcome
                }

                setStatus(.available(release: release, isDownloaded: isCached))
                onPresentSoftwareUpdate?()
                let outcome: CheckForUpdatesOutcome = .updateAvailable(release)
                onCheckCompleted?(isManual, outcome)
                return outcome
            } catch is CancellationError {
                if let previousRelease {
                    let isCached = installer.cachedDMGURL(for: previousRelease) != nil
                    setStatus(.available(release: previousRelease, isDownloaded: isCached))
                } else {
                    setStatus(.idle)
                }
                return .failed(message: "Update check cancelled.")
            } catch {
                let isManual = activeCheckUserInitiated
                let message = error.localizedDescription
                logger.log(level: .warning, category: "Updater", message: "Update check failed: \(message)")

                if isManual {
                    setStatus(.failed(message: message, release: previousRelease))
                } else if let previousRelease {
                    let isCached = installer.cachedDMGURL(for: previousRelease) != nil
                    setStatus(.available(release: previousRelease, isDownloaded: isCached))
                } else {
                    setStatus(.idle)
                }
                let outcome: CheckForUpdatesOutcome = .failed(message: message)
                onCheckCompleted?(isManual, outcome)
                return outcome
            }
        }

        activeCheckTask = task
        let outcome = await task.value
        activeCheckTask = nil
        activeCheckUserInitiated = false

        if let autoInstallRelease = pendingAutoInstallRelease {
            let installTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.performInstallFlow(for: autoInstallRelease, automatic: true)
                self.activeInstallTask = nil
            }
            activeInstallTask = installTask
            await installTask.value
        }

        return outcome
    }

    /// Handles user actions originating from the Software Update window or Settings UI.
    public func performUserAction(_ action: UpdateUserAction) {
        switch action {
        case .installAndRelaunch:
            guard activeInstallTask == nil else { return }
            guard let release = activeReleaseForInstall() else { return }
            let token = UUID()
            activeInstallToken = token
            activeInstallTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.performInstallFlow(for: release, automatic: false)
                if self.activeInstallToken == token {
                    self.activeInstallTask = nil
                    self.activeInstallToken = nil
                }
            }

        case .skipVersion(let version):
            activeInstallTask?.cancel()
            activeInstallTask = nil
            activeInstallToken = nil
            defaultsStore.skippedUpdateVersion = version
            if lastAvailableRelease?.version == version {
                lastAvailableRelease = nil
            }
            setStatus(.idle)

        case .cancelDownload:
            activeInstallTask?.cancel()
            activeInstallTask = nil
            activeInstallToken = nil
            if let release = activeReleaseForInstall() {
                let isCached = installer.cachedDMGURL(for: release) != nil
                setStatus(.available(release: release, isDownloaded: isCached))
            } else {
                setStatus(.idle)
            }

        case .dismissError:
            if case .failed(_, let release) = currentStatus {
                if let release {
                    let isCached = installer.cachedDMGURL(for: release) != nil
                    setStatus(.available(release: release, isDownloaded: isCached))
                } else {
                    setStatus(.idle)
                }
            }
        }
    }

    /// Awaits any currently active download/install task (primarily useful for deterministic testing).
    public func waitForActiveInstall() async {
        await activeInstallTask?.value
    }

    // MARK: - Private Helpers

    private func performInstallFlow(for release: UpdateReleaseInfo, automatic: Bool) async {
        if defaultsStore.skippedUpdateVersion == release.version {
            defaultsStore.skippedUpdateVersion = nil
        }

        let initialPhase: UpdateProgressInfo.Phase = installer.cachedDMGURL(for: release) != nil ? .verifying : .downloading
        setStatus(
            .inProgress(
                release: release,
                progress: UpdateProgressInfo(
                    phase: initialPhase,
                    downloadedBytes: 0,
                    totalBytes: release.dmgByteCount
                )
            )
        )

        do {
            let dmgURL = try await installer.downloadAndVerifyDMG(for: release) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard case .inProgress(let currentRelease, let currentProgress) = self.currentStatus,
                          currentRelease.version == release.version,
                          currentProgress.phase != .installing else {
                        return
                    }
                    if currentProgress.phase == .verifying && progress.phase == .downloading {
                        return
                    }
                    self.setStatus(.inProgress(release: release, progress: progress))
                }
            }

            try Task.checkCancellation()

            if automatic {
                while !(canAutoRelaunchNow?() ?? true) {
                    try Task.checkCancellation()
                    try await Task.sleep(nanoseconds: Self.nanoseconds(for: autoRelaunchPollInterval))
                }
            }

            try Task.checkCancellation()

            let finalSize = release.dmgByteCount ?? 0
            setStatus(
                .inProgress(
                    release: release,
                    progress: UpdateProgressInfo(
                        phase: .installing,
                        downloadedBytes: finalSize,
                        totalBytes: release.dmgByteCount
                    )
                )
            )

            try await installer.installAndScheduleRelaunch(dmgURL: dmgURL, release: release)
            requestApplicationTermination?()
        } catch is CancellationError {
            if defaultsStore.skippedUpdateVersion == release.version || currentStatus == .idle {
                return
            }
            let isCached = installer.cachedDMGURL(for: release) != nil
            setStatus(.available(release: release, isDownloaded: isCached))
        } catch {
            let message = error.localizedDescription
            logger.log(level: .error, category: "Updater", message: "Update installation failed: \(message)")
            setStatus(.failed(message: message, release: release))
            if automatic {
                onPresentSoftwareUpdate?()
            }
        }
    }

    private func activeReleaseForInstall() -> UpdateReleaseInfo? {
        switch currentStatus {
        case .available(let release, _):
            return release
        case .inProgress(let release, _):
            return release
        case .failed(_, let release):
            return release ?? lastAvailableRelease
        case .idle, .checking, .upToDate:
            return lastAvailableRelease
        }
    }

    private func setStatus(_ newStatus: UpdateStatusSnapshot) {
        currentStatus = newStatus
        onStatusChanged?(newStatus)
    }

    private static func nanoseconds(for seconds: TimeInterval) -> UInt64 {
        let clamped = max(0, seconds)
        let nanos = clamped * 1_000_000_000
        if nanos >= Double(UInt64.max) {
            return UInt64.max
        }
        return UInt64(nanos)
    }
}
