import AppKit
import ApplicationServices
import BobClipCore
import Foundation
import PopupUISystem
import Security

/// Lightweight descriptor for a running or recent macOS application shown in the Apps & Rules picker.
public struct RunningAppInfo: Sendable, Equatable, Hashable, Identifiable {
    public var bundleIdentifier: String
    public var localizedName: String

    public var id: String { bundleIdentifier }

    public init(bundleIdentifier: String, localizedName: String) {
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
    }
}

/// Observable state and business logic backing BobClip's SwiftUI Settings UI.
@MainActor
public final class SettingsViewModel: ObservableObject {
    public enum AboutUpdateAlert: Equatable, Identifiable, Sendable {
        case upToDate(version: String)
        case failed(message: String, releaseURL: URL)

        public var id: String {
            switch self {
            case .upToDate(let version):
                return "upToDate:\(version)"
            case .failed(let message, let releaseURL):
                return "failed:\(message):\(releaseURL.absoluteString)"
            }
        }
    }

    public static let automaticallyInstallUpdatesDefaultsKey = DefaultsKey.automaticallyInstallUpdates.rawValue

    private let defaultsStore: DefaultsStore
    private let userDefaults: UserDefaults
    private let persistenceStore: (any PersistenceStoring)?
    public let iconRenderer: IconRenderer
    public let isRemoteMode: Bool
    private let accessibilityTrustProvider: @Sendable () -> Bool
    private let adHocSignatureProvider: @Sendable () -> Bool
    private let accessibilityPermissionResetter: @Sendable (String) async -> Bool
    private let accessibilitySettingsOpener: @MainActor @Sendable () -> Void
    private let bundleIdentifier: String

    private var isApplyingRemoteSnapshot = false
    private var loadedFullFilesExtensionIDs: Set<String> = []

    // Host Metadata (populated via IPC in out-of-process Settings mode)
    @Published public var hostMetadata: HostAppMetadata?

    // Navigation
    @Published public var selectedPane: SettingsPane = .general

    // General Settings
    @Published public var isEnabled: Bool {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(isEnabled: isEnabled))
            } else {
                defaultsStore.isEnabled = isEnabled
            }
        }
    }
    @Published public var appLanguage: AppLanguage {
        didSet {
            BobClipL10n.shared.setLanguage(appLanguage)
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(appLanguage: appLanguage))
            } else {
                defaultsStore.appLanguage = appLanguage
            }
        }
    }
    @Published public var showMenuBarIcon: Bool {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(showMenuBarIcon: showMenuBarIcon))
            } else {
                defaultsStore.showMenuBarIcon = showMenuBarIcon
            }
        }
    }
    @Published public var launchAtLogin: Bool {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(launchAtLogin: launchAtLogin))
            } else {
                defaultsStore.launchAtLogin = launchAtLogin
            }
        }
    }
    @Published public var appearHotkey: HotkeyShortcut? {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(appearHotkey: .set(appearHotkey)))
            } else {
                HotkeyShortcut.save(appearHotkey, to: userDefaults, key: HotkeyShortcut.appearDefaultsKey)
            }
        }
    }
    @Published public var popupAgainHotkey: HotkeyShortcut? {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(popupAgainHotkey: .set(popupAgainHotkey)))
            } else {
                HotkeyShortcut.save(popupAgainHotkey, to: userDefaults, key: HotkeyShortcut.popupAgainDefaultsKey)
            }
        }
    }
    @Published public var popupPosition: PopupPosition {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(popupPosition: popupPosition))
            } else {
                defaultsStore.popupPosition = popupPosition
            }
        }
    }
    @Published public var popupTheme: PopupTheme {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(popupTheme: popupTheme))
            } else {
                defaultsStore.popupTheme = popupTheme
            }
        }
    }
    @Published public var popupSize: PopupSize {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(popupSize: popupSize))
            } else {
                defaultsStore.popupSize = popupSize
            }
        }
    }
    @Published public var presentationMode: PresentationMode {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(presentationMode: presentationMode))
            } else {
                defaultsStore.presentationMode = presentationMode
            }
        }
    }
    @Published public var dragTriggerEnabled: Bool {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(dragTriggerEnabled: dragTriggerEnabled))
            } else {
                defaultsStore.dragTriggerEnabled = dragTriggerEnabled
            }
        }
    }
    @Published public var doubleClickTriggerEnabled: Bool {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(doubleClickTriggerEnabled: doubleClickTriggerEnabled))
            } else {
                defaultsStore.doubleClickTriggerEnabled = doubleClickTriggerEnabled
            }
        }
    }
    @Published public var shiftClickTriggerEnabled: Bool {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(shiftClickTriggerEnabled: shiftClickTriggerEnabled))
            } else {
                defaultsStore.shiftClickTriggerEnabled = shiftClickTriggerEnabled
            }
        }
    }
    @Published public var holdTriggerEnabled: Bool {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(holdTriggerEnabled: holdTriggerEnabled))
            } else {
                defaultsStore.holdTriggerEnabled = holdTriggerEnabled
            }
        }
    }
    @Published public var addressBarTriggerEnabled: Bool {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(addressBarTriggerEnabled: addressBarTriggerEnabled))
            } else {
                defaultsStore.addressBarTriggerEnabled = addressBarTriggerEnabled
            }
        }
    }
    @Published public var isAccessibilityTrusted: Bool = false {
        didSet {
            if isAccessibilityTrusted && accessibilityResetFailed {
                accessibilityResetFailed = false
            }
        }
    }
    @Published public private(set) var isAdHocSigned: Bool = false
    @Published public private(set) var isResettingAccessibilityPermission: Bool = false
    @Published public private(set) var accessibilityResetFailed: Bool = false

    // Actions & Extensions
    @Published public var layoutItems: [LayoutItemModel] = []
    @Published public var selectedItemID: UUID?
    @Published public var packagesByExtensionID: [String: ExtensionPackageSummary] = [:]
    @Published public var filesByExtensionID: [String: [LoadedPackageFile]] = [:]
    @Published public var optionValuesByExtensionID: [String: [String: OptionValueModel]] = [:]
    @Published public var visibleSecretKeys: Set<String> = []
    @Published public var showSnippetInstallSheet: Bool = false
    @Published public var pendingSnippetText: String = ""

    // Apps & Rules
    @Published public var appRuleMode: AppRuleMode {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(appRuleMode: appRuleMode))
            } else {
                defaultsStore.appRuleMode = appRuleMode
            }
        }
    }
    @Published public var appRules: [AppRule] = []
    @Published public var websiteRules: [WebsiteRule] = []
    @Published public var runningApps: [RunningAppInfo] = []

    // Software Updates (About pane)
    @Published public var automaticallyInstallUpdates: Bool {
        didSet {
            guard !isApplyingRemoteSnapshot else { return }
            if let onSetAutomaticallyInstallUpdates {
                onSetAutomaticallyInstallUpdates(automaticallyInstallUpdates)
            }
            if let onUpdateGeneral {
                onUpdateGeneral(SettingsGeneralPatch(automaticallyInstallUpdates: automaticallyInstallUpdates))
            } else if onSetAutomaticallyInstallUpdates == nil {
                defaultsStore.automaticallyInstallUpdates = automaticallyInstallUpdates
            }
        }
    }
    @Published public var isCheckingForUpdates: Bool = false
    @Published public var availableUpdateVersion: String? = nil
    @Published public var didConfirmUpToDate: Bool = false
    @Published public var aboutUpdateAlert: AboutUpdateAlert? = nil

    // Integration hooks for AppShell / Out-of-Process IPC
    public var onInstallFromFile: (@MainActor @Sendable (URL) -> Void)?
    public var onInstallFromSnippet: (@MainActor @Sendable (String) -> Void)?
    public var onViewSource: (@MainActor @Sendable (ExtensionPackageSummary, [LoadedPackageFile]) -> Void)?
    public var onOpenIconPicker: (@MainActor @Sendable (UUID) -> Void)?
    public var onOpenDebugConsole: (@MainActor @Sendable () -> Void)?
    public var onRefreshAccessibility: (@MainActor @Sendable () -> Void)?
    public var onUpdateGeneral: (@MainActor @Sendable (SettingsGeneralPatch) -> Void)?
    public var onSaveLayoutItems: (@MainActor @Sendable ([LayoutItemModel]) -> Void)?
    public var onSaveOptionValues: (@MainActor @Sendable (String, [String: OptionValueModel]) -> Void)?
    public var onSaveAppRules: (@MainActor @Sendable ([AppRule]) -> Void)?
    public var onSaveWebsiteRules: (@MainActor @Sendable ([WebsiteRule]) -> Void)?
    public var onRequestPackageFiles: (@MainActor @Sendable (String) async -> [LoadedPackageFile])?
    public var onResetAccessibilityPermission: (@MainActor @Sendable () async -> (didReset: Bool, isTrusted: Bool))?
    public var onCheckForUpdates: (@MainActor @Sendable () -> Void)?
    public var onOpenSoftwareUpdate: (@MainActor @Sendable () -> Void)?
    public var onSetAutomaticallyInstallUpdates: (@MainActor @Sendable (Bool) -> Void)?

    public init(
        defaultsStore: DefaultsStore = .shared,
        userDefaults: UserDefaults = .standard,
        persistenceStore: (any PersistenceStoring)? = nil,
        initialLayoutItems: [LayoutItemModel] = [],
        initialPackages: [ExtensionPackageSummary] = [],
        initialAppRules: [AppRule] = [],
        initialWebsiteRules: [WebsiteRule] = [],
        accessibilityTrustProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        adHocSignatureProvider: @escaping @Sendable () -> Bool = { SettingsViewModel.currentProcessIsAdHocSigned() },
        accessibilityPermissionResetter: (@Sendable (String) async -> Bool)? = nil,
        accessibilitySettingsOpener: (@MainActor @Sendable () -> Void)? = nil,
        bundleIdentifier: String = AppInfo.bundleIdentifier,
        iconRenderer: IconRenderer? = nil,
        isRemoteMode: Bool = false
    ) {
        self.defaultsStore = defaultsStore
        self.userDefaults = userDefaults
        self.persistenceStore = persistenceStore
        self.iconRenderer = iconRenderer ?? IconRenderer(userDefaults: userDefaults)
        self.isRemoteMode = isRemoteMode
        self.accessibilityTrustProvider = accessibilityTrustProvider
        self.adHocSignatureProvider = adHocSignatureProvider
        self.accessibilityPermissionResetter = accessibilityPermissionResetter ?? Self.defaultResetAccessibilityPermission
        self.accessibilitySettingsOpener = accessibilitySettingsOpener ?? {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
        self.bundleIdentifier = bundleIdentifier

        self.isEnabled = defaultsStore.isEnabled
        self.appLanguage = defaultsStore.appLanguage
        self.showMenuBarIcon = defaultsStore.showMenuBarIcon
        self.launchAtLogin = defaultsStore.launchAtLogin
        self.appearHotkey = HotkeyShortcut.load(from: userDefaults, key: HotkeyShortcut.appearDefaultsKey)
        self.popupAgainHotkey = HotkeyShortcut.load(from: userDefaults, key: HotkeyShortcut.popupAgainDefaultsKey)
        self.popupPosition = defaultsStore.popupPosition
        self.popupTheme = defaultsStore.popupTheme
        self.popupSize = defaultsStore.popupSize
        self.presentationMode = defaultsStore.presentationMode
        self.dragTriggerEnabled = defaultsStore.dragTriggerEnabled
        self.doubleClickTriggerEnabled = defaultsStore.doubleClickTriggerEnabled
        self.shiftClickTriggerEnabled = defaultsStore.shiftClickTriggerEnabled
        self.holdTriggerEnabled = defaultsStore.holdTriggerEnabled
        self.addressBarTriggerEnabled = defaultsStore.addressBarTriggerEnabled
        self.appRuleMode = defaultsStore.appRuleMode
        self.automaticallyInstallUpdates = defaultsStore.automaticallyInstallUpdates

        self.layoutItems = initialLayoutItems.sorted { $0.sortKey < $1.sortKey }
        self.selectedItemID = self.layoutItems.first?.id
        self.packagesByExtensionID = Dictionary(uniqueKeysWithValues: initialPackages.map { ($0.id, $0) })
        self.appRules = initialAppRules
        self.websiteRules = initialWebsiteRules

        if !isRemoteMode {
            self.isAdHocSigned = adHocSignatureProvider()
            refreshAccessibilityStatus()
        }
        refreshRunningApps()
    }

    // MARK: - Remote IPC Snapshot Application

    public func applyHostSnapshot(_ snapshot: SettingsHostSnapshot) {
        isApplyingRemoteSnapshot = true
        defer { isApplyingRemoteSnapshot = false }

        hostMetadata = snapshot.metadata
        let general = snapshot.general
        isEnabled = general.isEnabled
        appLanguage = general.appLanguage
        showMenuBarIcon = general.showMenuBarIcon
        launchAtLogin = general.launchAtLogin
        appearHotkey = general.appearHotkey
        popupAgainHotkey = general.popupAgainHotkey
        popupPosition = general.popupPosition
        popupTheme = general.popupTheme
        popupSize = general.popupSize
        presentationMode = general.presentationMode
        dragTriggerEnabled = general.dragTriggerEnabled
        doubleClickTriggerEnabled = general.doubleClickTriggerEnabled
        shiftClickTriggerEnabled = general.shiftClickTriggerEnabled
        holdTriggerEnabled = general.holdTriggerEnabled
        addressBarTriggerEnabled = general.addressBarTriggerEnabled
        appRuleMode = general.appRuleMode
        isAccessibilityTrusted = general.isAccessibilityTrusted
        isAdHocSigned = general.isAdHocSigned
        automaticallyInstallUpdates = general.automaticallyInstallUpdates

        applyPersistenceSnapshotLocked(snapshot.persistence)
        apply(updateStatus: snapshot.updateStatus)
    }

    public func applyPersistenceSnapshot(_ snapshot: SettingsPersistenceSnapshot) {
        isApplyingRemoteSnapshot = true
        defer { isApplyingRemoteSnapshot = false }
        applyPersistenceSnapshotLocked(snapshot)
    }

    private func applyPersistenceSnapshotLocked(_ snapshot: SettingsPersistenceSnapshot) {
        let sortedItems = snapshot.layoutItems.sorted { $0.sortKey < $1.sortKey }
        layoutItems = sortedItems
        if let currentSelected = selectedItemID {
            if LayoutTreeMutator.findItem(id: currentSelected, in: sortedItems) == nil {
                selectedItemID = sortedItems.first?.id
            }
        } else {
            selectedItemID = sortedItems.first?.id
        }

        let pkgMap = Dictionary(uniqueKeysWithValues: snapshot.packages.map { ($0.id, $0) })
        packagesByExtensionID = pkgMap
        optionValuesByExtensionID = snapshot.optionValuesByExtensionID
        appRules = snapshot.appRules
        websiteRules = snapshot.websiteRules

        loadedFullFilesExtensionIDs.removeAll()
        var convertedFiles: [String: [LoadedPackageFile]] = [:]
        for (extID, dtos) in snapshot.iconFilesByExtensionID {
            let baseURL = pkgMap[extID]?.packageURL
                ?? AppInfo.extensionsDirectory.appendingPathComponent(extID, isDirectory: true)
            convertedFiles[extID] = dtos.map { $0.toLoadedPackageFile(baseURL: baseURL) }
        }
        filesByExtensionID = convertedFiles
    }

    public func applyRemoteAccessibility(isTrusted: Bool, isAdHocSigned: Bool) {
        isApplyingRemoteSnapshot = true
        defer { isApplyingRemoteSnapshot = false }
        if self.isAccessibilityTrusted != isTrusted {
            self.isAccessibilityTrusted = isTrusted
        }
        if self.isAdHocSigned != isAdHocSigned {
            self.isAdHocSigned = isAdHocSigned
        }
    }

    public func applyRemoteEnabled(_ enabled: Bool) {
        isApplyingRemoteSnapshot = true
        defer { isApplyingRemoteSnapshot = false }
        if self.isEnabled != enabled {
            self.isEnabled = enabled
        }
    }

    public func applyRemoteLanguage(_ language: AppLanguage) {
        isApplyingRemoteSnapshot = true
        defer { isApplyingRemoteSnapshot = false }
        if self.appLanguage != language {
            self.appLanguage = language
        } else {
            BobClipL10n.shared.setLanguage(language)
        }
    }

    public func applyRemoteAutomaticallyInstallUpdates(_ value: Bool) {
        isApplyingRemoteSnapshot = true
        defer { isApplyingRemoteSnapshot = false }
        if self.automaticallyInstallUpdates != value {
            self.automaticallyInstallUpdates = value
        }
    }

    public func apply(updateStatus: UpdateStatusSnapshot) {
        switch updateStatus {
        case .idle:
            isCheckingForUpdates = false
            availableUpdateVersion = nil
            didConfirmUpToDate = false

        case .checking:
            isCheckingForUpdates = true
            didConfirmUpToDate = false

        case .upToDate:
            isCheckingForUpdates = false
            availableUpdateVersion = nil
            didConfirmUpToDate = true

        case .available(let release, _):
            isCheckingForUpdates = false
            availableUpdateVersion = release.version
            didConfirmUpToDate = false

        case .inProgress(let release, _):
            isCheckingForUpdates = false
            availableUpdateVersion = release.version
            didConfirmUpToDate = false

        case .failed(_, let release):
            isCheckingForUpdates = false
            availableUpdateVersion = release?.version
            didConfirmUpToDate = false
        }
    }

    public func apply(checkOutcome: CheckForUpdatesOutcome, userInitiated: Bool) {
        isCheckingForUpdates = false
        switch checkOutcome {
        case .updateAvailable(let release):
            availableUpdateVersion = release.version
            didConfirmUpToDate = false
            aboutUpdateAlert = nil

        case .upToDate(let currentVersion):
            availableUpdateVersion = nil
            didConfirmUpToDate = true
            if userInitiated {
                aboutUpdateAlert = .upToDate(version: currentVersion)
            }

        case .failed(let message):
            didConfirmUpToDate = false
            if userInitiated {
                aboutUpdateAlert = .failed(
                    message: message,
                    releaseURL: AppInfo.githubReleasesURL
                )
            }
        }
    }

    public func checkForUpdates() {
        guard !isCheckingForUpdates else { return }
        onCheckForUpdates?()
    }

    // MARK: - Pane Routing

    @discardableResult
    public func selectPane(_ paneName: String) -> Bool {
        guard let pane = SettingsPane(paneName: paneName) else {
            return false
        }
        selectedPane = pane
        return true
    }

    // MARK: - Accessibility & System Links

    public func refreshAccessibilityStatus() {
        if isRemoteMode || onUpdateGeneral != nil {
            onRefreshAccessibility?()
            return
        }
        let trusted = accessibilityTrustProvider()
        if isAccessibilityTrusted != trusted {
            isAccessibilityTrusted = trusted
        }
        let adHoc = adHocSignatureProvider()
        if isAdHocSigned != adHoc {
            isAdHocSigned = adHoc
        }
        onRefreshAccessibility?()
    }

    @discardableResult
    public func requestAccessibilityPermission(prompt: Bool = false) -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: prompt as CFBoolean] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        isAccessibilityTrusted = trusted
        return trusted
    }

    public func openAccessibilitySystemSettings() {
        accessibilitySettingsOpener()
    }

    /// Resets any stale macOS TCC Accessibility entry for BobClip (`tccutil reset Accessibility <bundleID>`)
    /// without invoking the macOS Accessibility modal alert, then opens System Settings → Privacy & Security →
    /// Accessibility so the user can cleanly re-add the current binary.
    @discardableResult
    public func resetAccessibilityPermissionAndOpenSettings() async -> Bool {
        guard !isResettingAccessibilityPermission else { return false }
        isResettingAccessibilityPermission = true
        accessibilityResetFailed = false
        defer { isResettingAccessibilityPermission = false }

        if let onResetAccessibilityPermission {
            let result = await onResetAccessibilityPermission()
            isAccessibilityTrusted = result.isTrusted
            accessibilityResetFailed = !result.didReset && !result.isTrusted
            return result.didReset
        }

        let trimmedID = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let didReset: Bool
        if trimmedID.isEmpty {
            didReset = false
        } else {
            didReset = await accessibilityPermissionResetter(trimmedID)
        }
        refreshAccessibilityStatus()
        accessibilityResetFailed = !didReset && !isAccessibilityTrusted
        openAccessibilitySystemSettings()
        return didReset
    }

    private nonisolated static let cachedCurrentProcessIsAdHocSigned: Bool = computeCurrentProcessIsAdHocSigned()

    /// Returns `true` when the running executable uses an ad-hoc code signature (`CODE_SIGN_IDENTITY="-"`),
    /// whose designated requirement is pinned to a per-build `cdhash` that invalidates existing TCC rows on rebuild.
    /// Cached once per process because a running executable's code signature is immutable.
    public nonisolated static func currentProcessIsAdHocSigned() -> Bool {
        cachedCurrentProcessIsAdHocSigned
    }

    private nonisolated static func computeCurrentProcessIsAdHocSigned() -> Bool {
        var selfCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &selfCode) == errSecSuccess, let selfCode else {
            return false
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else {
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

    private nonisolated static func defaultResetAccessibilityPermission(bundleIdentifier: String) async -> Bool {
        await runProcessWithTimeout(
            executablePath: "/usr/bin/tccutil",
            arguments: ["reset", "Accessibility", bundleIdentifier],
            timeoutSeconds: 5.0
        )
    }

    /// Runs a short helper command (such as `/usr/bin/tccutil`) asynchronously without blocking Swift's
    /// cooperative thread pool, terminating the child process if `timeoutSeconds` elapses.
    public nonisolated static func runProcessWithTimeout(
        executablePath: String,
        arguments: [String],
        timeoutSeconds: TimeInterval = 5.0
    ) async -> Bool {
        final class ProcessCompletionState: @unchecked Sendable {
            private let lock = NSLock()
            private var finished = false
            private var timeoutTask: Task<Void, Never>?
            private var stderrBytes = Data()
            private let maxStderrBytes = 4096

            func setTimeoutTask(_ task: Task<Void, Never>) {
                let alreadyFinished: Bool = lock.withLock {
                    if finished {
                        return true
                    }
                    timeoutTask = task
                    return false
                }
                if alreadyFinished {
                    task.cancel()
                }
            }

            func appendStderr(_ data: Data) {
                guard !data.isEmpty else { return }
                lock.withLock {
                    guard stderrBytes.count < maxStderrBytes else { return }
                    let remaining = maxStderrBytes - stderrBytes.count
                    stderrBytes.append(data.prefix(remaining))
                }
            }

            func finishIfNeeded() -> (didClaim: Bool, stderrText: String) {
                let (claimed, text, taskToCancel): (Bool, String, Task<Void, Never>?) = lock.withLock {
                    guard !finished else { return (false, "", nil) }
                    finished = true
                    let task = timeoutTask
                    timeoutTask = nil
                    let text = String(data: stderrBytes, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return (true, text, task)
                }
                taskToCancel?.cancel()
                return (claimed, text)
            }
        }

        let boundedTimeout = max(0.05, timeoutSeconds)
        let timeoutNanoseconds = UInt64(boundedTimeout * 1_000_000_000)
        return await withCheckedContinuation { continuation in
            let state = ProcessCompletionState()
            let process = Process()
            let stderrPipe = Pipe()
            let stderrHandle = stderrPipe.fileHandleForReading

            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = stderrPipe

            stderrHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    state.appendStderr(chunk)
                }
            }

            process.terminationHandler = { proc in
                stderrHandle.readabilityHandler = nil
                let trailing = (try? stderrHandle.readToEnd()) ?? Data()
                state.appendStderr(trailing)
                try? stderrHandle.close()

                let outcome = state.finishIfNeeded()
                guard outcome.didClaim else { return }

                let succeeded = proc.terminationReason == .exit && proc.terminationStatus == 0
                if !succeeded {
                    let detail = outcome.stderrText.isEmpty ? "" : " (\(outcome.stderrText))"
                    DebugConsoleLogger.shared.log(
                        level: .warning,
                        category: "Permissions",
                        message: "Process \(executablePath) failed with status \(proc.terminationStatus)\(detail)"
                    )
                }
                continuation.resume(returning: succeeded)
            }

            do {
                try process.run()
                try? stderrPipe.fileHandleForWriting.close()
                let timer = Task.detached(priority: .utility) {
                    try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                    guard !Task.isCancelled else { return }
                    let outcome = state.finishIfNeeded()
                    guard outcome.didClaim else { return }
                    stderrHandle.readabilityHandler = nil
                    try? stderrHandle.close()
                    if process.isRunning {
                        process.terminate()
                    }
                    DebugConsoleLogger.shared.log(
                        level: .warning,
                        category: "Permissions",
                        message: "Process \(executablePath) timed out after \(String(format: "%.2f", boundedTimeout))s"
                    )
                    continuation.resume(returning: false)
                }
                state.setTimeoutTask(timer)
            } catch {
                stderrHandle.readabilityHandler = nil
                try? stderrHandle.close()
                let outcome = state.finishIfNeeded()
                if outcome.didClaim {
                    DebugConsoleLogger.shared.log(
                        level: .warning,
                        category: "Permissions",
                        message: "Failed to launch \(executablePath): \(error.localizedDescription)"
                    )
                    continuation.resume(returning: false)
                }
            }
        }
    }

    // MARK: - Persistence Loading

    public func loadFromPersistence() async {
        guard let persistenceStore else { return }
        do {
            let items = try await persistenceStore.loadLayoutItems()
            self.layoutItems = items.sorted { $0.sortKey < $1.sortKey }
            if self.selectedItemID == nil {
                self.selectedItemID = self.layoutItems.first?.id
            }
            self.appRules = try await persistenceStore.loadAppRules()
            self.websiteRules = try await persistenceStore.loadWebsiteRules()

            for extId in packagesByExtensionID.keys {
                let opts = try await persistenceStore.loadOptionValues(extensionIdentifier: extId)
                self.optionValuesByExtensionID[extId] = opts
            }
        } catch {
            DebugConsoleLogger.shared.log(
                level: .error,
                category: "Settings",
                message: "Failed to load persistence state: \(error.localizedDescription)"
            )
        }
    }

    // MARK: - Layout Tree Mutations

    public func selectedItem() -> LayoutItemModel? {
        guard let selectedItemID else { return nil }
        return LayoutTreeMutator.findItem(id: selectedItemID, in: layoutItems)
    }

    public func toggleItemEnabled(id: UUID) {
        LayoutTreeMutator.toggleItemEnabled(id: id, in: &layoutItems)
        persistLayoutItems()
    }

    @discardableResult
    public func moveItem(id: UUID, direction: Int) -> Bool {
        let moved = LayoutTreeMutator.moveItem(id: id, direction: direction, in: &layoutItems)
        if moved {
            persistLayoutItems()
        }
        return moved
    }

    public func moveRootItems(fromOffsets: IndexSet, toOffset: Int) {
        LayoutTreeMutator.moveRootItems(fromOffsets: fromOffsets, toOffset: toOffset, in: &layoutItems)
        persistLayoutItems()
    }

    @discardableResult
    public func createFolder(title: String = "New Folder", parentId: UUID? = nil) -> LayoutItemModel {
        let folder = LayoutTreeMutator.createFolder(
            title: title,
            parentId: parentId,
            afterItemId: selectedItemID,
            in: &layoutItems
        )
        selectedItemID = folder.id
        persistLayoutItems()
        return folder
    }

    @discardableResult
    public func insertDivider(kind: LayoutItemKind, afterItemId: UUID? = nil) -> LayoutItemModel {
        let item = LayoutTreeMutator.insertDivider(
            kind: kind,
            afterItemId: afterItemId ?? selectedItemID,
            in: &layoutItems
        )
        selectedItemID = item.id
        persistLayoutItems()
        return item
    }

    @discardableResult
    public func duplicateItem(id: UUID) -> LayoutItemModel? {
        guard let duplicate = LayoutTreeMutator.duplicateItem(id: id, in: &layoutItems) else {
            return nil
        }
        selectedItemID = duplicate.id
        persistLayoutItems()
        return duplicate
    }

    public func deleteItem(id: UUID) {
        LayoutTreeMutator.deleteItem(id: id, from: &layoutItems)
        if selectedItemID == id {
            selectedItemID = layoutItems.first?.id
        }
        persistLayoutItems()
    }

    public func updateItem(
        id: UUID,
        title: String?,
        presentation: PresentationMode? = nil,
        colorHex: String? = nil,
        kind: LayoutItemKind? = nil,
        customIcon: IconSpecifier? = nil
    ) {
        LayoutTreeMutator.updateItem(
            id: id,
            title: title,
            presentation: presentation,
            normalizedColorHex: colorHex,
            updateColorHex: colorHex != nil,
            kind: kind,
            customIcon: customIcon,
            in: &layoutItems
        )
        persistLayoutItems()
    }

    public func setItemColorHex(id: UUID, colorHex: String?) {
        LayoutTreeMutator.setItemColorHex(id: id, colorHex: colorHex, in: &layoutItems)
        persistLayoutItems()
    }

    public func setItemCustomTitle(id: UUID, title: String?) {
        LayoutTreeMutator.setItemCustomTitle(id: id, title: title, in: &layoutItems)
        persistLayoutItems()
    }

    public func clearItemCustomIcon(id: UUID) {
        LayoutTreeMutator.clearItemCustomIcon(id: id, in: &layoutItems)
        persistLayoutItems()
    }

    @discardableResult
    public func moveItemIntoFolder(itemId: UUID, folderId: UUID?) -> Bool {
        let moved = LayoutTreeMutator.moveItemIntoFolder(itemId: itemId, folderId: folderId, in: &layoutItems)
        if moved {
            persistLayoutItems()
        }
        return moved
    }

    // MARK: - Extension Options

    public func optionValue(
        extensionId: String,
        optionId: String,
        default defaultValue: OptionValueModel? = nil
    ) -> OptionValueModel? {
        optionValuesByExtensionID[extensionId]?[optionId] ?? defaultValue
    }

    public func setOptionValue(
        _ value: OptionValueModel,
        extensionId: String,
        optionId: String
    ) {
        var map = optionValuesByExtensionID[extensionId] ?? [:]
        map[optionId] = value
        optionValuesByExtensionID[extensionId] = map

        if let onSaveOptionValues {
            onSaveOptionValues(extensionId, map)
            return
        }

        if let persistenceStore {
            let snapshot = map
            Task {
                try? await persistenceStore.saveOptionValues(snapshot, extensionIdentifier: extensionId)
            }
        }
    }

    public func isOptionVisible(
        _ option: ExtensionOptionDefinition,
        extensionId: String
    ) -> Bool {
        guard !option.dependsOn.isEmpty else { return true }
        let values = resolvedOptionMap(for: extensionId)
        let dummyContext = SelectionContext(text: "")
        return option.dependsOn.allSatisfy { spec in
            spec.isSatisfied(by: dummyContext, optionValues: values)
        }
    }

    public func isSecretVisible(extensionId: String, optionId: String) -> Bool {
        visibleSecretKeys.contains("\(extensionId)::\(optionId)")
    }

    public func toggleSecretVisibility(extensionId: String, optionId: String) {
        let key = "\(extensionId)::\(optionId)"
        if visibleSecretKeys.contains(key) {
            visibleSecretKeys.remove(key)
        } else {
            visibleSecretKeys.insert(key)
        }
    }

    private func resolvedOptionMap(for extensionId: String) -> [String: OptionValueModel] {
        var map: [String: OptionValueModel] = [:]
        if let pkg = packagesByExtensionID[extensionId] {
            for def in pkg.options {
                if let defVal = def.defaultValue {
                    map[def.id] = defVal
                }
            }
        }
        if let overrides = optionValuesByExtensionID[extensionId] {
            for (k, v) in overrides {
                map[k] = v
            }
        }
        return map
    }

    // MARK: - Apps & Website Rules

    public func refreshRunningApps() {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular || $0.activationPolicy == .accessory }
            .compactMap { app -> RunningAppInfo? in
                guard let bundleId = app.bundleIdentifier, !bundleId.isEmpty else { return nil }
                return RunningAppInfo(
                    bundleIdentifier: bundleId,
                    localizedName: app.localizedName ?? bundleId
                )
            }
        var seen = Set<String>()
        runningApps = apps
            .filter { seen.insert($0.bundleIdentifier).inserted }
            .sorted { $0.localizedName.localizedCaseInsensitiveCompare($1.localizedName) == .orderedAscending }
    }

    public func addAppRule(bundleIdentifier: String, displayName: String? = nil) {
        let trimmed = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !appRules.contains(where: { $0.bundleIdentifier.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            return
        }
        appRules.append(
            AppRule(
                bundleIdentifier: trimmed,
                displayName: displayName ?? trimmed,
                mode: appRuleMode,
                isEnabled: true
            )
        )
        persistAppRules()
    }

    public func removeAppRule(id: UUID) {
        appRules.removeAll { $0.id == id }
        persistAppRules()
    }

    public func toggleAppRule(id: UUID) {
        guard let index = appRules.firstIndex(where: { $0.id == id }) else { return }
        appRules[index].isEnabled.toggle()
        persistAppRules()
    }

    public func addWebsiteRule(pattern: String, note: String? = nil) {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !websiteRules.contains(where: { $0.pattern.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            return
        }
        websiteRules.append(
            WebsiteRule(
                pattern: trimmed,
                mode: appRuleMode,
                isEnabled: true,
                note: note
            )
        )
        persistWebsiteRules()
    }

    public func removeWebsiteRule(id: UUID) {
        websiteRules.removeAll { $0.id == id }
        persistWebsiteRules()
    }

    public func toggleWebsiteRule(id: UUID) {
        guard let index = websiteRules.firstIndex(where: { $0.id == id }) else { return }
        websiteRules[index].isEnabled.toggle()
        persistWebsiteRules()
    }

    // MARK: - Helper Actions

    public func triggerViewSource(for item: LayoutItemModel) {
        guard let pkg = packageForItem(item) else { return }
        let existingFiles = filesByExtensionID[pkg.id] ?? []
        let needsFetch = onRequestPackageFiles != nil
            && !loadedFullFilesExtensionIDs.contains(pkg.id)
            && (existingFiles.isEmpty || Self.isOnlyIconFiles(existingFiles))

        if needsFetch, let onRequestPackageFiles {
            Task { @MainActor [weak self] in
                let fetched = await onRequestPackageFiles(pkg.id)
                guard let self else { return }
                let resolvedFiles = fetched.isEmpty ? existingFiles : fetched
                self.filesByExtensionID[pkg.id] = resolvedFiles
                self.loadedFullFilesExtensionIDs.insert(pkg.id)
                if let onViewSource = self.onViewSource {
                    onViewSource(pkg, resolvedFiles)
                } else {
                    SourceViewerWindowController.shared.showSource(for: pkg, files: resolvedFiles)
                }
            }
            return
        }

        if let onViewSource {
            onViewSource(pkg, existingFiles)
        } else {
            SourceViewerWindowController.shared.showSource(for: pkg, files: existingFiles)
        }
    }

    private static let iconFileExtensions: Set<String> = [
        "png", "svg", "icns", "pdf", "jpg", "jpeg", "tiff", "tif", "webp", "gif", "ico"
    ]

    private static func isOnlyIconFiles(_ files: [LoadedPackageFile]) -> Bool {
        let nonDirectories = files.filter { !$0.isDirectory }
        guard !nonDirectories.isEmpty else { return true }
        return nonDirectories.allSatisfy { file in
            let ext = (file.relativePath as NSString).pathExtension.lowercased()
            return iconFileExtensions.contains(ext)
        }
    }

    public func packageForItem(_ item: LayoutItemModel) -> ExtensionPackageSummary? {
        if let exact = packagesByExtensionID[item.canonical] {
            return exact
        }
        let lower = item.canonical.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "app.popclip.builtin.copy" || lower == "app.popclip.builtin.copy.action",
           let copyPkg = packagesByExtensionID["app.bobclip.builtin.copy"] {
            return copyPkg
        }
        return packagesByExtensionID.values.first { pkg in
            pkg.actions.contains { $0.id == item.canonical || $0.extensionIdentifier == item.canonical }
        }
    }

    /// Resolves the unconfigured default icon for a layout item (distinct built-in symbols, package/action icons, or layout glyphs).
    public func defaultIcon(for item: LayoutItemModel) -> IconSpecifier? {
        switch item.kind {
        case .folder:
            return .symbol(name: "folder")
        case .separator:
            return .symbol(name: "minus")
        case .sectionBreak:
            return .symbol(name: "rectangle.split.1x2")
        case .pageBreak:
            return .symbol(name: "doc.text")
        case .action:
            if let pkg = packageForItem(item) {
                if let exactActionIcon = pkg.actions.first(where: { $0.id == item.canonical })?.icon {
                    return exactActionIcon
                }
                if pkg.actions.count == 1, let singleActionIcon = pkg.actions[0].icon {
                    return singleActionIcon
                }
                if let pkgIcon = pkg.icon {
                    return pkgIcon
                }
            }
            return IconSpecifier.defaultBuiltInIcon(forCanonical: item.canonical)
        }
    }

    /// Resolves the effective icon displayed for a layout item, falling back to `defaultIcon(for:)` when `customIcon` is unset.
    public func effectiveIcon(for item: LayoutItemModel) -> IconSpecifier? {
        switch item.kind {
        case .separator, .sectionBreak, .pageBreak:
            return defaultIcon(for: item)
        case .folder, .action:
            return item.customIcon ?? defaultIcon(for: item)
        }
    }

    /// Builds an in-memory / disk package asset context for rendering bundled or local extension icons in Settings.
    public func iconContext(for item: LayoutItemModel) -> PopupPackageIconContext? {
        guard let pkg = packageForItem(item), !pkg.isBuiltIn else { return nil }
        let files = filesByExtensionID[pkg.id] ?? []
        var filesMap: [String: Data] = [:]
        for file in files where !file.isDirectory {
            filesMap[file.relativePath] = file.data
        }
        return PopupPackageIconContext(
            packageBaseURL: pkg.packageURL,
            filesByRelativePath: filesMap
        )
    }

    /// Returns `true` when the user has overridden the item's icon with something different from its default icon.
    public func hasCustomIconOverride(for item: LayoutItemModel) -> Bool {
        guard item.kind == .action || item.kind == .folder,
              let custom = item.customIcon else {
            return false
        }
        if custom == defaultIcon(for: item) {
            return false
        }
        if let pkgIcon = packageForItem(item)?.icon, custom == pkgIcon {
            return false
        }
        return true
    }

    /// Synchronously renders a local or cached `NSImage` for a layout item's effective icon.
    public func renderImmediateItemIcon(
        for item: LayoutItemModel,
        pointSize: CGFloat = 16,
        scaleFactor: CGFloat = 2.0
    ) -> NSImage? {
        guard let specifier = effectiveIcon(for: item) else { return nil }
        let parsed = ParsedIconSpecifier(specifier: specifier)
        let colorHex = item.options["colorHex"]?.stringValue
        let context = iconContext(for: item)
        let assetLoader: PackageAssetLoader? = context.flatMap { ctx in
            ctx.filesByRelativePath.isEmpty ? nil : { @Sendable path in ctx.assetData(for: path) }
        }
        return iconRenderer.renderImmediateNSImage(
            parsed,
            pointSize: pointSize,
            scaleFactor: scaleFactor,
            tintColorHex: colorHex,
            packageBaseURLOverride: context?.packageBaseURL,
            packageAssetLoaderOverride: assetLoader
        )
    }

    /// Asynchronously renders an `NSImage` for a layout item's effective icon (used for uncached Iconify or HTTP icons).
    public func renderAsyncItemIcon(
        for item: LayoutItemModel,
        pointSize: CGFloat = 16,
        scaleFactor: CGFloat = 2.0
    ) async -> NSImage? {
        guard let specifier = effectiveIcon(for: item) else { return nil }
        let parsed = ParsedIconSpecifier(specifier: specifier)
        let colorHex = item.options["colorHex"]?.stringValue
        let context = iconContext(for: item)
        let assetLoader: PackageAssetLoader? = context.flatMap { ctx in
            ctx.filesByRelativePath.isEmpty ? nil : { @Sendable path in ctx.assetData(for: path) }
        }
        return try? await iconRenderer.renderNSImage(
            parsed,
            pointSize: pointSize,
            scaleFactor: scaleFactor,
            tintColorHex: colorHex,
            packageBaseURLOverride: context?.packageBaseURL,
            packageAssetLoaderOverride: assetLoader
        )
    }

    public func installExtensionFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            onInstallFromFile?(url)
        }
    }

    public func submitSnippetInstall() {
        let trimmed = pendingSnippetText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onInstallFromSnippet?(trimmed)
        pendingSnippetText = ""
        showSnippetInstallSheet = false
    }

    // MARK: - Persistence Helpers

    private func persistLayoutItems() {
        if let onSaveLayoutItems {
            onSaveLayoutItems(layoutItems)
            return
        }
        guard let persistenceStore else { return }
        let snapshot = layoutItems
        Task {
            try? await persistenceStore.saveLayoutItems(snapshot)
        }
    }

    private func persistAppRules() {
        if let onSaveAppRules {
            onSaveAppRules(appRules)
            return
        }
        guard let persistenceStore else { return }
        let snapshot = appRules
        Task {
            try? await persistenceStore.saveAppRules(snapshot)
        }
    }

    private func persistWebsiteRules() {
        if let onSaveWebsiteRules {
            onSaveWebsiteRules(websiteRules)
            return
        }
        guard let persistenceStore else { return }
        let snapshot = websiteRules
        Task {
            try? await persistenceStore.saveWebsiteRules(snapshot)
        }
    }
}
