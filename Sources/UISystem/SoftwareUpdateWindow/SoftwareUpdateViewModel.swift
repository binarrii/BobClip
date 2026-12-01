import AppKit
import BobClipCore
import Foundation

/// Observable state and callbacks backing BobClip's Software Update window.
@MainActor
public final class SoftwareUpdateViewModel: ObservableObject {
    public enum Phase: Equatable, Sendable {
        case available
        case downloading(downloadedBytes: Int64, totalBytes: Int64?)
        case verifying
        case installing
        case failed(String)
    }

    private var isApplyingRemoteState = false

    @Published public var appName: String
    @Published public var currentVersion: String
    @Published public var targetVersion: String
    @Published public var releaseTitle: String
    @Published public var releaseNotes: String
    @Published public var releasePageURL: URL?
    @Published public var isDownloaded: Bool
    @Published public var automaticallyInstallUpdates: Bool {
        didSet {
            guard !isApplyingRemoteState else { return }
            onSetAutomaticallyInstallUpdates?(automaticallyInstallUpdates)
        }
    }
    @Published public var phase: Phase

    public var onInstallAndRelaunch: (@MainActor @Sendable () -> Void)?
    public var onSkipVersion: (@MainActor @Sendable (String) -> Void)?
    public var onCancelDownload: (@MainActor @Sendable () -> Void)?
    public var onSetAutomaticallyInstallUpdates: (@MainActor @Sendable (Bool) -> Void)?
    public var onOpenURL: (@MainActor @Sendable (URL) -> Void)?

    public init(
        appName: String = AppInfo.appName,
        currentVersion: String = AppInfo.version,
        targetVersion: String = "",
        releaseTitle: String = "",
        releaseNotes: String = "",
        releasePageURL: URL? = nil,
        isDownloaded: Bool = false,
        automaticallyInstallUpdates: Bool = false,
        phase: Phase = .available
    ) {
        self.appName = appName
        self.currentVersion = currentVersion
        self.targetVersion = targetVersion
        self.releaseTitle = releaseTitle
        self.releaseNotes = releaseNotes
        self.releasePageURL = releasePageURL
        self.isDownloaded = isDownloaded
        self.automaticallyInstallUpdates = automaticallyInstallUpdates
        self.phase = phase
    }

    /// Updates `automaticallyInstallUpdates` from host/remote state without firing `onSetAutomaticallyInstallUpdates`.
    public func applyRemoteAutomaticallyInstallUpdates(_ value: Bool) {
        isApplyingRemoteState = true
        defer { isApplyingRemoteState = false }
        if automaticallyInstallUpdates != value {
            automaticallyInstallUpdates = value
        }
    }

    /// Applies a host `UpdateStatusSnapshot` to the Software Update window view model.
    public func apply(status: UpdateStatusSnapshot, currentVersion: String = AppInfo.version) {
        self.currentVersion = currentVersion

        switch status {
        case .available(let release, let isDownloaded):
            applyRelease(release)
            self.isDownloaded = isDownloaded
            self.phase = .available

        case .inProgress(let release, let progress):
            applyRelease(release)
            switch progress.phase {
            case .downloading:
                self.isDownloaded = false
                self.phase = .downloading(
                    downloadedBytes: progress.downloadedBytes,
                    totalBytes: progress.totalBytes
                )
            case .verifying:
                self.isDownloaded = true
                self.phase = .verifying
            case .installing:
                self.isDownloaded = true
                self.phase = .installing
            }

        case .failed(let message, let release):
            if let release {
                applyRelease(release)
            } else if releasePageURL == nil {
                releasePageURL = AppInfo.githubReleasesURL
            }
            self.phase = .failed(message)

        case .idle, .checking, .upToDate:
            self.isDownloaded = false
            self.phase = .available
        }
    }

    private func applyRelease(_ release: UpdateReleaseInfo) {
        targetVersion = release.version
        releaseTitle = release.title
        releaseNotes = release.releaseNotes
        releasePageURL = release.htmlURL
    }

    public var isDownloading: Bool {
        if case .downloading = phase {
            return true
        }
        return false
    }

    public var isBusyInstalling: Bool {
        phase == .verifying || phase == .installing
    }

    public var canSkipVersion: Bool {
        !isBusyInstalling
    }

    public var canInstallAndRelaunch: Bool {
        !isBusyInstalling && !isDownloading
    }

    public var downloadFractionCompleted: Double? {
        guard case .downloading(let downloaded, let total) = phase,
              let total,
              total > 0 else {
            return nil
        }
        return min(max(Double(downloaded) / Double(total), 0.0), 1.0)
    }

    public func triggerInstallAndRelaunch() {
        guard canInstallAndRelaunch else { return }
        onInstallAndRelaunch?()
    }

    public func triggerSkipVersion() {
        guard canSkipVersion else { return }
        onSkipVersion?(targetVersion)
    }

    public func triggerCancelDownload() {
        guard isDownloading else { return }
        onCancelDownload?()
    }

    public func openReleasePage() {
        guard let url = releasePageURL else { return }
        openURL(url)
    }

    public func openURL(_ url: URL) {
        if let onOpenURL {
            onOpenURL(url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}
