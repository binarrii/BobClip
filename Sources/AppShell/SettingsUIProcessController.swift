import AppKit
import BobClipCore
import Darwin
import Foundation
import PopupUISystem

/// Abstraction used by `AppCoordinator` to present BobClip's Settings, Icon Picker,
/// and Debug Console UI out-of-process (or via test doubles in unit/integration tests).
@MainActor
public protocol SettingsUIPresenting: AnyObject {
    var onClientMessage: (@MainActor (UUID, SettingsUIToHostMessage) -> Void)? { get set }
    var snapshotProvider: (@MainActor () async -> SettingsHostSnapshot)? { get set }

    func showSettings(pane: String?)
    func showIconPicker(
        initialSpecifier: String?,
        targetItemID: UUID?,
        onSelect: (@MainActor @Sendable (ParsedIconSpecifier) -> Void)?
    )
    func showDebugConsole()
    func showSoftwareUpdate()

    func notifyAccessibilityChanged(isTrusted: Bool, isAdHocSigned: Bool)
    func notifyEnabledChanged(_ enabled: Bool)
    func notifyLanguageChanged(_ language: AppLanguage)
    func notifyPersistenceUpdated(_ snapshot: SettingsPersistenceSnapshot)
    func notifyUpdateStatusChanged(_ status: UpdateStatusSnapshot)
    func notifyCheckForUpdatesCompleted(userInitiated: Bool, outcome: CheckForUpdatesOutcome)

    func send(_ message: SettingsHostToUIMessage, to clientID: UUID)
    func broadcast(_ message: SettingsHostToUIMessage)
    func stop()
}

/// Launches and communicates with the on-demand `BobClipSettings` helper process over an `AF_UNIX` socket.
///
/// The helper process is only spawned when the user actually opens Settings, Icon Picker, or Debug Console,
/// keeping SwiftUI and WebKit/Preferences memory completely out of the resident `BobClip` daemon.
@MainActor
public final class OutOfProcessSettingsPresenter: SettingsUIPresenting {
    public var onClientMessage: (@MainActor (UUID, SettingsUIToHostMessage) -> Void)?
    public var snapshotProvider: (@MainActor () async -> SettingsHostSnapshot)?
    public var onClientReady: (@MainActor (UUID, Int32) -> Void)?

    private let logger: DebugConsoleLogger
    private let preferredSocketPath: String?
    private let executableURLProvider: @Sendable () -> URL?
    private let idleExitDelayOverride: TimeInterval?

    private var server: SettingsUnixSocketServer?
    private var helperProcess: Process?
    private var readyClientIDs: Set<UUID> = []
    private var pendingTargets: [SettingsPresentTarget] = []
    private var iconPickerCallbacks: [UUID: @MainActor @Sendable (ParsedIconSpecifier) -> Void] = [:]
    private var debugConsoleSubscribers: Set<UUID> = []
    private var debugStreamTask: Task<Void, Never>?

    public private(set) var lastHelperTerminationStatus: Int32?

    public init(
        logger: DebugConsoleLogger = .shared,
        socketPath: String? = nil,
        executableURLProvider: (@Sendable () -> URL?)? = nil,
        idleExitDelayOverride: TimeInterval? = nil
    ) {
        self.logger = logger
        self.preferredSocketPath = socketPath
        self.executableURLProvider = executableURLProvider ?? Self.defaultResolveHelperExecutableURL
        self.idleExitDelayOverride = idleExitDelayOverride
    }

    deinit {
        debugStreamTask?.cancel()
        server?.stop()
    }

    public var serverSocketPath: String? {
        server?.socketPath
    }

    public var isHelperRunning: Bool {
        helperProcess?.isRunning == true
    }

    public var hasConnectedClients: Bool {
        server?.hasConnectedClients == true
    }

    /// Starts the Unix domain socket server lazily if it is not already running, returning its socket path.
    @discardableResult
    public func ensureServerRunning() throws -> String {
        if let existing = server {
            return existing.socketPath
        }

        let created = SettingsUnixSocketServer(socketPath: preferredSocketPath)
        created.onMessage = { [weak self] clientID, message in
            Task { @MainActor [weak self] in
                self?.handleIncomingMessage(message, from: clientID)
            }
        }
        created.onClientDisconnected = { [weak self] clientID in
            Task { @MainActor [weak self] in
                self?.handleClientDisconnected(clientID)
            }
        }
        try created.start()
        self.server = created
        return created.socketPath
    }

    // MARK: - SettingsUIPresenting

    public func showSettings(pane: String?) {
        presentTarget(.settings(pane: pane))
    }

    public func showIconPicker(
        initialSpecifier: String?,
        targetItemID: UUID?,
        onSelect: (@MainActor @Sendable (ParsedIconSpecifier) -> Void)?
    ) {
        let requestID: UUID?
        if let onSelect {
            let id = UUID()
            iconPickerCallbacks[id] = onSelect
            requestID = id
        } else {
            requestID = nil
        }
        presentTarget(.iconPicker(initialSpecifier: initialSpecifier, targetItemID: targetItemID, requestID: requestID))
    }

    public func showDebugConsole() {
        presentTarget(.debugConsole)
    }

    public func showSoftwareUpdate() {
        presentTarget(.softwareUpdate)
    }

    public func notifyAccessibilityChanged(isTrusted: Bool, isAdHocSigned: Bool) {
        guard !readyClientIDs.isEmpty else { return }
        broadcast(.accessibilityChanged(isTrusted: isTrusted, isAdHocSigned: isAdHocSigned))
    }

    public func notifyEnabledChanged(_ enabled: Bool) {
        guard !readyClientIDs.isEmpty else { return }
        broadcast(.enabledChanged(enabled))
    }

    public func notifyLanguageChanged(_ language: AppLanguage) {
        guard !readyClientIDs.isEmpty else { return }
        broadcast(.languageChanged(language))
    }

    public func notifyPersistenceUpdated(_ snapshot: SettingsPersistenceSnapshot) {
        guard !readyClientIDs.isEmpty else { return }
        broadcast(.persistenceUpdated(snapshot))
    }

    public func notifyUpdateStatusChanged(_ status: UpdateStatusSnapshot) {
        guard !readyClientIDs.isEmpty else { return }
        broadcast(.updateStatusChanged(status))
    }

    public func notifyCheckForUpdatesCompleted(userInitiated: Bool, outcome: CheckForUpdatesOutcome) {
        guard !readyClientIDs.isEmpty else { return }
        broadcast(.checkForUpdatesCompleted(userInitiated: userInitiated, outcome: outcome))
    }

    public func send(_ message: SettingsHostToUIMessage, to clientID: UUID) {
        server?.send(message, to: clientID)
    }

    public func broadcast(_ message: SettingsHostToUIMessage) {
        server?.broadcast(message)
    }

    public func stop() {
        broadcast(.shutdown)
        debugStreamTask?.cancel()
        debugStreamTask = nil
        debugConsoleSubscribers.removeAll()
        readyClientIDs.removeAll()
        pendingTargets.removeAll()
        iconPickerCallbacks.removeAll()

        server?.stop()
        server = nil

        if let process = helperProcess, process.isRunning {
            process.terminate()
        }
        helperProcess = nil
    }

    // MARK: - Helper Process Launch & Routing

    private func presentTarget(_ target: SettingsPresentTarget) {
        let socketPath: String
        do {
            socketPath = try ensureServerRunning()
        } catch {
            logger.log(
                level: .error,
                category: "SettingsIPC",
                message: "Failed to start Settings IPC server: \(error.localizedDescription)"
            )
            return
        }

        if !readyClientIDs.isEmpty {
            broadcast(.present(target))
            return
        }

        pendingTargets.append(target)
        launchHelperIfNeeded(socketPath: socketPath)
    }

    @discardableResult
    public func launchHelperIfNeeded(socketPath: String? = nil) -> Bool {
        if let process = helperProcess, process.isRunning {
            return true
        }

        let resolvedSocketPath: String
        if let socketPath {
            resolvedSocketPath = socketPath
        } else {
            do {
                resolvedSocketPath = try ensureServerRunning()
            } catch {
                logger.log(
                    level: .error,
                    category: "SettingsIPC",
                    message: "Failed to start Settings IPC server before helper launch: \(error.localizedDescription)"
                )
                return false
            }
        }

        guard let executableURL = executableURLProvider(),
              FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            logger.log(
                level: .error,
                category: "SettingsIPC",
                message: "Could not locate \(AppInfo.settingsExecutableName) helper executable."
            )
            return false
        }

        let process = Process()
        process.executableURL = executableURL
        var args = [
            "--socket", resolvedSocketPath,
            "--parent-pid", String(Darwin.getpid())
        ]
        if let idleDelay = idleExitDelayOverride {
            args.append(contentsOf: ["--idle-exit-delay", String(idleDelay)])
        }
        process.arguments = args
        process.standardInput = FileHandle.nullDevice

        process.terminationHandler = { [weak self] terminated in
            let status = terminated.terminationStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastHelperTerminationStatus = status
                if self.helperProcess === terminated {
                    self.helperProcess = nil
                }
            }
        }

        do {
            try process.run()
            self.helperProcess = process
            logger.log(
                level: .info,
                category: "SettingsIPC",
                message: "Launched \(AppInfo.settingsExecutableName) (pid=\(process.processIdentifier))"
            )
            return true
        } catch {
            logger.log(
                level: .error,
                category: "SettingsIPC",
                message: "Failed to launch \(AppInfo.settingsExecutableName): \(error.localizedDescription)"
            )
            return false
        }
    }

    private func handleIncomingMessage(_ message: SettingsUIToHostMessage, from clientID: UUID) {
        switch message {
        case .ready(let pid):
            readyClientIDs.insert(clientID)
            onClientReady?(clientID, pid)
            let queued = pendingTargets
            pendingTargets.removeAll()

            Task { @MainActor [weak self] in
                guard let self else { return }
                if let snapshot = await self.snapshotProvider?() {
                    self.send(.hostSnapshot(snapshot), to: clientID)
                }
                for target in queued {
                    self.send(.present(target), to: clientID)
                }
                if !self.pendingTargets.isEmpty {
                    let additional = self.pendingTargets
                    self.pendingTargets.removeAll()
                    for target in additional {
                        self.send(.present(target), to: clientID)
                    }
                }
            }
            onClientMessage?(clientID, message)

        case .ping(let requestID):
            if let onClientMessage {
                onClientMessage(clientID, message)
            } else {
                send(.ack(requestID: requestID, errorMessage: nil), to: clientID)
            }

        case .setDebugConsoleSubscribed(let subscribed):
            if subscribed {
                debugConsoleSubscribers.insert(clientID)
                send(
                    .debugConsoleSnapshot(
                        entries: logger.entries(),
                        isPaused: logger.isPaused,
                        showPrivateData: logger.showPrivateData
                    ),
                    to: clientID
                )
                startDebugStreamIfNeeded()
            } else {
                debugConsoleSubscribers.remove(clientID)
                stopDebugStreamIfIdle()
            }

        case .iconPickerSelected(let requestID, _, let specifier, let colorHex):
            if let requestID, let callback = iconPickerCallbacks.removeValue(forKey: requestID) {
                let parsed = ParsedIconSpecifier(
                    specifier: specifier,
                    extra: IconExtraModifiers(colorHex: colorHex)
                )
                callback(parsed)
                return
            }
            onClientMessage?(clientID, message)

        default:
            onClientMessage?(clientID, message)
        }
    }

    private func handleClientDisconnected(_ clientID: UUID) {
        readyClientIDs.remove(clientID)
        debugConsoleSubscribers.remove(clientID)
        stopDebugStreamIfIdle()
    }

    private func startDebugStreamIfNeeded() {
        guard debugStreamTask == nil, !debugConsoleSubscribers.isEmpty else { return }
        let logger = self.logger
        debugStreamTask = Task { [weak self] in
            let stream = logger.stream(replayBuffered: false)
            for await entry in stream {
                if Task.isCancelled { break }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    for clientID in self.debugConsoleSubscribers {
                        self.send(.debugConsoleEntry(entry), to: clientID)
                    }
                }
            }
        }
    }

    private func stopDebugStreamIfIdle() {
        guard debugConsoleSubscribers.isEmpty else { return }
        debugStreamTask?.cancel()
        debugStreamTask = nil
    }

    public nonisolated static func defaultResolveHelperExecutableURL() -> URL? {
        let fm = FileManager.default
        let exeName = AppInfo.settingsExecutableName

        let candidates: [URL?] = [
            Bundle.main.bundleURL
                .appendingPathComponent("Contents/Helpers/\(exeName).app/Contents/MacOS/\(exeName)"),
            Bundle.main.executableURL?
                .deletingLastPathComponent()
                .appendingPathComponent("\(exeName).app/Contents/MacOS/\(exeName)"),
            Bundle.main.executableURL?
                .deletingLastPathComponent()
                .appendingPathComponent(exeName)
        ]

        for case let url? in candidates {
            if fm.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }
}
