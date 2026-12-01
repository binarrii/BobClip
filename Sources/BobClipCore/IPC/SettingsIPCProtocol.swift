import Darwin
import Foundation
import os

// MARK: - IPC DTOs & Messages

/// Transferable representation of an extension package file sent across the Settings IPC boundary.
public struct LoadedPackageFileDTO: Codable, Sendable, Equatable, Hashable {
    public var relativePath: String
    public var data: Data
    public var isDirectory: Bool

    public init(relativePath: String, data: Data = Data(), isDirectory: Bool = false) {
        self.relativePath = relativePath
        self.data = data
        self.isDirectory = isDirectory
    }

    public init(_ file: LoadedPackageFile) {
        self.relativePath = file.relativePath
        self.data = file.data
        self.isDirectory = file.isDirectory
    }

    public func toLoadedPackageFile(baseURL: URL) -> LoadedPackageFile {
        LoadedPackageFile(
            relativePath: relativePath,
            absoluteURL: baseURL.appendingPathComponent(relativePath, isDirectory: isDirectory),
            data: data,
            isDirectory: isDirectory
        )
    }
}

/// Snapshot of all general user preferences and host runtime status flags.
public struct SettingsGeneralSnapshot: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var appLanguage: AppLanguage
    public var showMenuBarIcon: Bool
    public var launchAtLogin: Bool
    public var appearHotkey: HotkeyShortcut?
    public var popupAgainHotkey: HotkeyShortcut?
    public var popupPosition: PopupPosition
    public var popupTheme: PopupTheme
    public var popupSize: PopupSize
    public var presentationMode: PresentationMode
    public var dragTriggerEnabled: Bool
    public var doubleClickTriggerEnabled: Bool
    public var shiftClickTriggerEnabled: Bool
    public var holdTriggerEnabled: Bool
    public var addressBarTriggerEnabled: Bool
    public var appRuleMode: AppRuleMode
    public var isAccessibilityTrusted: Bool
    public var isAdHocSigned: Bool
    public var automaticallyInstallUpdates: Bool
    public var checkForUpdatesAutomatically: Bool

    public init(
        isEnabled: Bool = true,
        appLanguage: AppLanguage = .system,
        showMenuBarIcon: Bool = true,
        launchAtLogin: Bool = false,
        appearHotkey: HotkeyShortcut? = nil,
        popupAgainHotkey: HotkeyShortcut? = nil,
        popupPosition: PopupPosition = .above,
        popupTheme: PopupTheme = .auto,
        popupSize: PopupSize = .normal,
        presentationMode: PresentationMode = .automatic,
        dragTriggerEnabled: Bool = true,
        doubleClickTriggerEnabled: Bool = true,
        shiftClickTriggerEnabled: Bool = true,
        holdTriggerEnabled: Bool = true,
        addressBarTriggerEnabled: Bool = true,
        appRuleMode: AppRuleMode = .exclude,
        isAccessibilityTrusted: Bool = false,
        isAdHocSigned: Bool = false,
        automaticallyInstallUpdates: Bool = false,
        checkForUpdatesAutomatically: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.appLanguage = appLanguage
        self.showMenuBarIcon = showMenuBarIcon
        self.launchAtLogin = launchAtLogin
        self.appearHotkey = appearHotkey
        self.popupAgainHotkey = popupAgainHotkey
        self.popupPosition = popupPosition
        self.popupTheme = popupTheme
        self.popupSize = popupSize
        self.presentationMode = presentationMode
        self.dragTriggerEnabled = dragTriggerEnabled
        self.doubleClickTriggerEnabled = doubleClickTriggerEnabled
        self.shiftClickTriggerEnabled = shiftClickTriggerEnabled
        self.holdTriggerEnabled = holdTriggerEnabled
        self.addressBarTriggerEnabled = addressBarTriggerEnabled
        self.appRuleMode = appRuleMode
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.isAdHocSigned = isAdHocSigned
        self.automaticallyInstallUpdates = automaticallyInstallUpdates
        self.checkForUpdatesAutomatically = checkForUpdatesAutomatically
    }
}

/// Three-state patch wrapper distinguishing "do not change" from "set to `nil` or value".
public enum OptionalUpdate<T: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    case unchanged
    case set(T?)
}

/// Sparse patch of general settings sent from the Settings UI process to the host.
public struct SettingsGeneralPatch: Codable, Sendable, Equatable {
    public var isEnabled: Bool?
    public var appLanguage: AppLanguage?
    public var showMenuBarIcon: Bool?
    public var launchAtLogin: Bool?
    public var appearHotkey: OptionalUpdate<HotkeyShortcut>
    public var popupAgainHotkey: OptionalUpdate<HotkeyShortcut>
    public var popupPosition: PopupPosition?
    public var popupTheme: PopupTheme?
    public var popupSize: PopupSize?
    public var presentationMode: PresentationMode?
    public var dragTriggerEnabled: Bool?
    public var doubleClickTriggerEnabled: Bool?
    public var shiftClickTriggerEnabled: Bool?
    public var holdTriggerEnabled: Bool?
    public var addressBarTriggerEnabled: Bool?
    public var appRuleMode: AppRuleMode?
    public var automaticallyInstallUpdates: Bool?
    public var checkForUpdatesAutomatically: Bool?

    public init(
        isEnabled: Bool? = nil,
        appLanguage: AppLanguage? = nil,
        showMenuBarIcon: Bool? = nil,
        launchAtLogin: Bool? = nil,
        appearHotkey: OptionalUpdate<HotkeyShortcut> = .unchanged,
        popupAgainHotkey: OptionalUpdate<HotkeyShortcut> = .unchanged,
        popupPosition: PopupPosition? = nil,
        popupTheme: PopupTheme? = nil,
        popupSize: PopupSize? = nil,
        presentationMode: PresentationMode? = nil,
        dragTriggerEnabled: Bool? = nil,
        doubleClickTriggerEnabled: Bool? = nil,
        shiftClickTriggerEnabled: Bool? = nil,
        holdTriggerEnabled: Bool? = nil,
        addressBarTriggerEnabled: Bool? = nil,
        appRuleMode: AppRuleMode? = nil,
        automaticallyInstallUpdates: Bool? = nil,
        checkForUpdatesAutomatically: Bool? = nil
    ) {
        self.isEnabled = isEnabled
        self.appLanguage = appLanguage
        self.showMenuBarIcon = showMenuBarIcon
        self.launchAtLogin = launchAtLogin
        self.appearHotkey = appearHotkey
        self.popupAgainHotkey = popupAgainHotkey
        self.popupPosition = popupPosition
        self.popupTheme = popupTheme
        self.popupSize = popupSize
        self.presentationMode = presentationMode
        self.dragTriggerEnabled = dragTriggerEnabled
        self.doubleClickTriggerEnabled = doubleClickTriggerEnabled
        self.shiftClickTriggerEnabled = shiftClickTriggerEnabled
        self.holdTriggerEnabled = holdTriggerEnabled
        self.addressBarTriggerEnabled = addressBarTriggerEnabled
        self.appRuleMode = appRuleMode
        self.automaticallyInstallUpdates = automaticallyInstallUpdates
        self.checkForUpdatesAutomatically = checkForUpdatesAutomatically
    }
}

/// Snapshot of persisted database & extension state synchronized to the Settings UI process.
public struct SettingsPersistenceSnapshot: Codable, Sendable, Equatable {
    public var layoutItems: [LayoutItemModel]
    public var packages: [ExtensionPackageSummary]
    public var optionValuesByExtensionID: [String: [String: OptionValueModel]]
    public var appRules: [AppRule]
    public var websiteRules: [WebsiteRule]
    public var iconFilesByExtensionID: [String: [LoadedPackageFileDTO]]

    public init(
        layoutItems: [LayoutItemModel] = [],
        packages: [ExtensionPackageSummary] = [],
        optionValuesByExtensionID: [String: [String: OptionValueModel]] = [:],
        appRules: [AppRule] = [],
        websiteRules: [WebsiteRule] = [],
        iconFilesByExtensionID: [String: [LoadedPackageFileDTO]] = [:]
    ) {
        self.layoutItems = layoutItems
        self.packages = packages
        self.optionValuesByExtensionID = optionValuesByExtensionID
        self.appRules = appRules
        self.websiteRules = websiteRules
        self.iconFilesByExtensionID = iconFilesByExtensionID
    }
}

/// Full initial state payload delivered from the BobClip host to a newly connected Settings UI process.
public struct SettingsHostSnapshot: Codable, Sendable, Equatable {
    public var metadata: HostAppMetadata
    public var general: SettingsGeneralSnapshot
    public var persistence: SettingsPersistenceSnapshot
    public var updateStatus: UpdateStatusSnapshot

    public init(
        metadata: HostAppMetadata,
        general: SettingsGeneralSnapshot,
        persistence: SettingsPersistenceSnapshot,
        updateStatus: UpdateStatusSnapshot = .idle
    ) {
        self.metadata = metadata
        self.general = general
        self.persistence = persistence
        self.updateStatus = updateStatus
    }
}

/// Window or sheet target the host asks the Settings UI process to present.
public enum SettingsPresentTarget: Codable, Sendable, Equatable {
    case settings(pane: String?)
    case iconPicker(initialSpecifier: String?, targetItemID: UUID?, requestID: UUID?)
    case debugConsole
    case sourceViewer(extensionID: String)
    case softwareUpdate
}

/// Commands issued from the Settings UI debug console window back to the host logger.
public enum DebugConsoleIPCCommand: Codable, Sendable, Equatable {
    case setPaused(Bool)
    case setShowPrivateData(Bool)
    case clear
}

/// Messages sent from the BobClip host process to the out-of-process Settings UI.
public enum SettingsHostToUIMessage: Codable, Sendable, Equatable {
    case hostSnapshot(SettingsHostSnapshot)
    case present(SettingsPresentTarget)
    case accessibilityChanged(isTrusted: Bool, isAdHocSigned: Bool)
    case enabledChanged(Bool)
    case languageChanged(AppLanguage)
    case persistenceUpdated(SettingsPersistenceSnapshot)
    case packageFilesResponse(requestID: UUID, extensionID: String, files: [LoadedPackageFileDTO])
    case resetAccessibilityResponse(requestID: UUID, didReset: Bool, isTrusted: Bool)
    case debugConsoleSnapshot(entries: [DebugLogEntry], isPaused: Bool, showPrivateData: Bool)
    case debugConsoleEntry(DebugLogEntry)
    case updateStatusChanged(UpdateStatusSnapshot)
    case checkForUpdatesCompleted(userInitiated: Bool, outcome: CheckForUpdatesOutcome)
    case ack(requestID: UUID, errorMessage: String?)
    case shutdown
}

/// Messages sent from the out-of-process Settings UI back to the BobClip host process.
public enum SettingsUIToHostMessage: Codable, Sendable, Equatable {
    case ready(pid: Int32)
    case updateGeneral(SettingsGeneralPatch, requestID: UUID)
    case saveLayoutItems([LayoutItemModel], requestID: UUID)
    case saveOptionValues(extensionID: String, values: [String: OptionValueModel], requestID: UUID)
    case saveAppRules([AppRule], requestID: UUID)
    case saveWebsiteRules([WebsiteRule], requestID: UUID)
    case installFromFile(path: String, requestID: UUID)
    case installFromSnippet(snippet: String, requestID: UUID)
    case requestPackageFiles(extensionID: String, requestID: UUID)
    case refreshAccessibility(requestID: UUID)
    case resetAccessibilityPermission(requestID: UUID)
    case setDebugConsoleSubscribed(Bool)
    case debugConsoleCommand(DebugConsoleIPCCommand)
    case iconPickerSelected(requestID: UUID?, targetItemID: UUID?, specifier: IconSpecifier, colorHex: String?)
    case checkForUpdates(userInitiated: Bool, requestID: UUID)
    case performUpdateAction(UpdateUserAction, requestID: UUID)
    case ping(requestID: UUID)
}

// MARK: - Socket Errors & Low-Level Helpers

public enum SettingsIPCError: Error, LocalizedError, Sendable, Equatable {
    case socketPathTooLong(String)
    case socketCreationFailed(Int32)
    case bindFailed(Int32)
    case chmodFailed(Int32)
    case listenFailed(Int32)
    case connectFailed(Int32)
    case alreadyStarted

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let path):
            return "Unix socket path exceeds maximum sun_path length: \(path)"
        case .socketCreationFailed(let code):
            return "Failed to create AF_UNIX socket (errno=\(code))."
        case .bindFailed(let code):
            return "Failed to bind AF_UNIX socket (errno=\(code))."
        case .chmodFailed(let code):
            return "Failed to chmod AF_UNIX socket to 0600 (errno=\(code))."
        case .listenFailed(let code):
            return "Failed to listen on AF_UNIX socket (errno=\(code))."
        case .connectFailed(let code):
            return "Failed to connect to AF_UNIX socket (errno=\(code))."
        case .alreadyStarted:
            return "Settings Unix socket server is already started."
        }
    }
}

private enum UnixSocketHelpers {
    static let maxFrameBytes = 64 * 1024 * 1024

    static func makeDefaultSocketPath() -> String {
        let token = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10).lowercased())
        let filename = "bc-ui-\(token).sock"
        let maxLen = MemoryLayout.size(ofValue: sockaddr_un().sun_path)

        let tempCandidate = (NSTemporaryDirectory() as NSString).appendingPathComponent(filename)
        if tempCandidate.utf8CString.count <= maxLen {
            return tempCandidate
        }
        return "/tmp/\(filename)"
    }

    static func makeSockAddr(path: String) throws -> (sockaddr_un, socklen_t) {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let cString = path.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard cString.count <= maxLen else {
            throw SettingsIPCError.socketPathTooLong(path)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            cString.withUnsafeBytes { src in
                dest.copyMemory(from: src)
            }
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return (addr, socklen_t(MemoryLayout<sockaddr_un>.size))
    }

    static func configureSocketOptions(fd: Int32) {
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var bufSize: Int32 = 262_144
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &bufSize, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &bufSize, socklen_t(MemoryLayout<Int32>.size))
    }

    static func setNonBlocking(fd: Int32) {
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
    }

    static func frame<T: Encodable>(_ message: T) -> Data? {
        guard var data = try? JSONEncoder().encode(message) else { return nil }
        data.append(0x0A)
        return data
    }

    static func writeAll(fd: Int32, data: Data, shouldAbort: () -> Bool) -> Bool {
        data.withUnsafeBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress else { return true }
            var totalWritten = 0
            let totalCount = rawBuffer.count

            while totalWritten < totalCount {
                if shouldAbort() { return false }
                let written = Darwin.write(
                    fd,
                    baseAddress.advanced(by: totalWritten),
                    totalCount - totalWritten
                )
                if written > 0 {
                    totalWritten += written
                    continue
                }
                if written == 0 {
                    return false
                }
                let err = errno
                if err == EINTR {
                    continue
                }
                if err == EAGAIN || err == EWOULDBLOCK {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let pollResult = Darwin.poll(&pfd, 1, 50)
                    if pollResult < 0 {
                        if errno == EINTR { continue }
                        return false
                    }
                    if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 {
                        return false
                    }
                    continue
                }
                return false
            }
            return true
        }
    }
}

/// Manages a single non-blocking newline-delimited JSON stream over an already-connected `AF_UNIX` FD.
private final class FramedSocketConnection: @unchecked Sendable {
    private struct State {
        var isClosed = false
        var readSource: DispatchSourceRead?
    }

    private let fd: Int32
    private let stateLock = OSAllocatedUnfairLock<State>(initialState: State())
    private let readQueue: DispatchQueue
    private let writeQueue: DispatchQueue
    private let onLine: @Sendable (Data) -> Void
    private let onRemoteClose: @Sendable () -> Void

    private var readBuffer = Data()

    init(
        fd: Int32,
        labelPrefix: String,
        onLine: @escaping @Sendable (Data) -> Void,
        onRemoteClose: @escaping @Sendable () -> Void
    ) {
        self.fd = fd
        self.readQueue = DispatchQueue(label: "\(labelPrefix).read")
        self.writeQueue = DispatchQueue(label: "\(labelPrefix).write")
        self.onLine = onLine
        self.onRemoteClose = onRemoteClose
    }

    func start() {
        UnixSocketHelpers.configureSocketOptions(fd: fd)
        UnixSocketHelpers.setNonBlocking(fd: fd)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: readQueue)
        source.setEventHandler { [weak self] in
            self?.drainReads()
        }
        let capturedFD = fd
        let capturedWriteQueue = writeQueue
        source.setCancelHandler {
            capturedWriteQueue.async {
                Darwin.close(capturedFD)
            }
        }

        let shouldResume = stateLock.withLock { state -> Bool in
            guard !state.isClosed else { return false }
            state.readSource = source
            return true
        }
        if shouldResume {
            source.resume()
        } else {
            source.cancel()
        }
    }

    func send(_ framedData: Data) {
        let closed = stateLock.withLock { $0.isClosed }
        guard !closed else { return }

        writeQueue.async { [weak self] in
            guard let self else { return }
            if self.isClosed { return }
            let ok = UnixSocketHelpers.writeAll(fd: self.fd, data: framedData) { [weak self] in
                self?.isClosed ?? true
            }
            if !ok {
                self.closeInternal(notifyRemoteClose: true)
            }
        }
    }

    func close() {
        closeInternal(notifyRemoteClose: false)
    }

    var isClosed: Bool {
        stateLock.withLock { $0.isClosed }
    }

    private func closeInternal(notifyRemoteClose: Bool) {
        let sourceToCancel: DispatchSourceRead? = stateLock.withLock { state in
            guard !state.isClosed else { return nil }
            state.isClosed = true
            let source = state.readSource
            state.readSource = nil
            return source
        }

        if let sourceToCancel {
            _ = Darwin.shutdown(fd, SHUT_RDWR)
            sourceToCancel.cancel()
            if notifyRemoteClose {
                onRemoteClose()
            }
        }
    }

    private func drainReads() {
        if isClosed { return }

        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let bytesRead = chunk.withUnsafeMutableBytes { buf -> Int in
                guard let ptr = buf.baseAddress else { return 0 }
                return Darwin.read(fd, ptr, buf.count)
            }

            if bytesRead > 0 {
                let searchStart = readBuffer.endIndex
                readBuffer.append(contentsOf: chunk[0..<bytesRead])

                var cursor = searchStart
                while let nlIndex = readBuffer[cursor...].firstIndex(of: 0x0A) {
                    let line = Data(readBuffer[readBuffer.startIndex..<nlIndex])
                    let nextIndex = readBuffer.index(after: nlIndex)
                    readBuffer = Data(readBuffer[nextIndex...])
                    cursor = readBuffer.startIndex
                    if !line.isEmpty {
                        onLine(line)
                    }
                }

                if readBuffer.count > UnixSocketHelpers.maxFrameBytes {
                    closeInternal(notifyRemoteClose: true)
                    return
                }
                continue
            }

            if bytesRead == 0 {
                // Clean EOF from peer
                closeInternal(notifyRemoteClose: true)
                return
            }

            let err = errno
            if err == EINTR {
                continue
            }
            if err == EAGAIN || err == EWOULDBLOCK {
                return
            }
            closeInternal(notifyRemoteClose: true)
            return
        }
    }
}

// MARK: - Unix Domain Socket Server (Host Side)

/// Multi-client newline-delimited JSON `AF_UNIX` server owned by the BobClip host process.
public final class SettingsUnixSocketServer: @unchecked Sendable {
    private struct State {
        var listenFD: Int32 = -1
        var acceptSource: DispatchSourceRead?
        var isStarted = false
        var clients: [UUID: FramedSocketConnection] = [:]
        var onClientConnected: (@Sendable (UUID) -> Void)?
        var onClientDisconnected: (@Sendable (UUID) -> Void)?
        var onMessage: (@Sendable (UUID, SettingsUIToHostMessage) -> Void)?
    }

    public let socketPath: String

    private let stateLock = OSAllocatedUnfairLock<State>(initialState: State())
    private let acceptQueue = DispatchQueue(label: "com.bobclip.settings.ipc.server.accept")
    private let callbackQueue = DispatchQueue(label: "com.bobclip.settings.ipc.server.callbacks")

    public init(socketPath: String? = nil) {
        self.socketPath = socketPath ?? UnixSocketHelpers.makeDefaultSocketPath()
    }

    deinit {
        stop()
    }

    public static func makeDefaultSocketPath() -> String {
        UnixSocketHelpers.makeDefaultSocketPath()
    }

    public var hasConnectedClients: Bool {
        stateLock.withLock { !$0.clients.isEmpty }
    }

    public var onClientConnected: (@Sendable (UUID) -> Void)? {
        get { stateLock.withLock { $0.onClientConnected } }
        set { stateLock.withLock { $0.onClientConnected = newValue } }
    }

    public var onClientDisconnected: (@Sendable (UUID) -> Void)? {
        get { stateLock.withLock { $0.onClientDisconnected } }
        set { stateLock.withLock { $0.onClientDisconnected = newValue } }
    }

    public var onMessage: (@Sendable (UUID, SettingsUIToHostMessage) -> Void)? {
        get { stateLock.withLock { $0.onMessage } }
        set { stateLock.withLock { $0.onMessage = newValue } }
    }

    public func start() throws {
        let alreadyStarted = stateLock.withLock { $0.isStarted }
        if alreadyStarted {
            throw SettingsIPCError.alreadyStarted
        }

        var (addr, addrLen) = try UnixSocketHelpers.makeSockAddr(path: socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SettingsIPCError.socketCreationFailed(errno)
        }

        UnixSocketHelpers.configureSocketOptions(fd: fd)
        UnixSocketHelpers.setNonBlocking(fd: fd)

        // Remove any stale socket file at the same path before binding.
        _ = Darwin.unlink(socketPath)

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, addrLen)
            }
        }
        guard bindResult == 0 else {
            let err = errno
            Darwin.close(fd)
            throw SettingsIPCError.bindFailed(err)
        }

        guard Darwin.chmod(socketPath, 0o600) == 0 else {
            let err = errno
            Darwin.close(fd)
            _ = Darwin.unlink(socketPath)
            throw SettingsIPCError.chmodFailed(err)
        }

        guard Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            _ = Darwin.unlink(socketPath)
            throw SettingsIPCError.listenFailed(err)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingClients()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }

        stateLock.withLock { state in
            state.listenFD = fd
            state.acceptSource = source
            state.isStarted = true
        }
        source.resume()
    }

    public func send(_ message: SettingsHostToUIMessage, to clientID: UUID) {
        guard let framed = UnixSocketHelpers.frame(message) else { return }
        let connection = stateLock.withLock { $0.clients[clientID] }
        connection?.send(framed)
    }

    public func broadcast(_ message: SettingsHostToUIMessage) {
        guard let framed = UnixSocketHelpers.frame(message) else { return }
        let connections = stateLock.withLock { Array($0.clients.values) }
        for connection in connections {
            connection.send(framed)
        }
    }

    public func stop() {
        let (acceptSource, connections, wasStarted) = stateLock.withLock { state -> (DispatchSourceRead?, [FramedSocketConnection], Bool) in
            let source = state.acceptSource
            let clients = Array(state.clients.values)
            let started = state.isStarted
            state.acceptSource = nil
            state.listenFD = -1
            state.clients.removeAll()
            state.isStarted = false
            return (source, clients, started)
        }

        if let acceptSource {
            acceptSource.cancel()
        }
        for connection in connections {
            connection.close()
        }
        if wasStarted {
            _ = Darwin.unlink(socketPath)
        }
    }

    // MARK: - Private Accept & Client Lifecycle

    private func acceptPendingClients() {
        let listenFD = stateLock.withLock { $0.listenFD }
        guard listenFD >= 0 else { return }

        while true {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK { return }
                return
            }

            var euid: uid_t = 0
            var egid: gid_t = 0
            guard Darwin.getpeereid(clientFD, &euid, &egid) == 0, euid == Darwin.geteuid() else {
                Darwin.close(clientFD)
                continue
            }

            let clientID = UUID()
            let connection = FramedSocketConnection(
                fd: clientFD,
                labelPrefix: "com.bobclip.settings.ipc.server.client.\(clientID.uuidString)",
                onLine: { [weak self] lineData in
                    self?.handleClientLine(lineData, from: clientID)
                },
                onRemoteClose: { [weak self] in
                    self?.handleClientDisconnected(clientID)
                }
            )

            let (accepted, connectCallback) = stateLock.withLock { state -> (Bool, (@Sendable (UUID) -> Void)?) in
                guard state.isStarted else { return (false, nil) }
                state.clients[clientID] = connection
                return (true, state.onClientConnected)
            }

            guard accepted else {
                Darwin.close(clientFD)
                continue
            }

            connection.start()
            if let connectCallback {
                callbackQueue.async {
                    connectCallback(clientID)
                }
            }
        }
    }

    private func handleClientLine(_ lineData: Data, from clientID: UUID) {
        guard let message = try? JSONDecoder().decode(SettingsUIToHostMessage.self, from: lineData) else {
            return
        }
        let callback = stateLock.withLock { $0.onMessage }
        if let callback {
            callbackQueue.async {
                callback(clientID, message)
            }
        }
    }

    private func handleClientDisconnected(_ clientID: UUID) {
        let (removed, callback) = stateLock.withLock { state -> (Bool, (@Sendable (UUID) -> Void)?) in
            let existed = state.clients.removeValue(forKey: clientID) != nil
            return (existed, state.onClientDisconnected)
        }
        if removed, let callback {
            callbackQueue.async {
                callback(clientID)
            }
        }
    }
}

// MARK: - Unix Domain Socket Client (Settings UI Side)

/// Newline-delimited JSON `AF_UNIX` client used by the out-of-process Settings UI.
public final class SettingsUnixSocketClient: @unchecked Sendable {
    private struct PendingAck: Sendable {
        let continuation: CheckedContinuation<String?, Never>
        let timeoutTask: Task<Void, Never>
    }

    private struct State: Sendable {
        var connection: FramedSocketConnection?
        var isConnected = false
        var onMessage: (@Sendable (SettingsHostToUIMessage) -> Void)?
        var onDisconnect: (@Sendable () -> Void)?
        var pendingAcks: [UUID: PendingAck] = [:]
    }

    public let socketPath: String

    private let stateLock = OSAllocatedUnfairLock<State>(initialState: State())
    private let callbackQueue = DispatchQueue(label: "com.bobclip.settings.ipc.client.callbacks")

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    deinit {
        close()
    }

    public var isConnected: Bool {
        stateLock.withLock { $0.isConnected }
    }

    public var onMessage: (@Sendable (SettingsHostToUIMessage) -> Void)? {
        get { stateLock.withLock { $0.onMessage } }
        set { stateLock.withLock { $0.onMessage = newValue } }
    }

    public var onDisconnect: (@Sendable () -> Void)? {
        get { stateLock.withLock { $0.onDisconnect } }
        set { stateLock.withLock { $0.onDisconnect = newValue } }
    }

    public func connect() throws {
        var (addr, addrLen) = try UnixSocketHelpers.makeSockAddr(path: socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SettingsIPCError.socketCreationFailed(errno)
        }

        UnixSocketHelpers.configureSocketOptions(fd: fd)

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        guard connectResult == 0 else {
            let err = errno
            Darwin.close(fd)
            throw SettingsIPCError.connectFailed(err)
        }

        let connection = FramedSocketConnection(
            fd: fd,
            labelPrefix: "com.bobclip.settings.ipc.client",
            onLine: { [weak self] lineData in
                self?.handleIncomingLine(lineData)
            },
            onRemoteClose: { [weak self] in
                self?.handleRemoteDisconnect()
            }
        )

        let previousConnection = stateLock.withLock { state -> FramedSocketConnection? in
            let prev = state.connection
            state.connection = connection
            state.isConnected = true
            return prev
        }
        previousConnection?.close()
        connection.start()
    }

    public func send(_ message: SettingsUIToHostMessage) {
        guard let framed = UnixSocketHelpers.frame(message) else { return }
        let connection = stateLock.withLock { $0.connection }
        connection?.send(framed)
    }

    /// Sends a message carrying `requestID` and awaits the matching `.ack(requestID:errorMessage:)`.
    /// Returns `nil` when acknowledged without error, or a non-nil error description on failure/timeout/disconnect.
    public func sendAndWaitAck(
        _ message: SettingsUIToHostMessage,
        requestID: UUID,
        timeout: TimeInterval = 3.0
    ) async -> String? {
        guard isConnected else {
            return "Not connected to Settings IPC server."
        }

        let delayNanoseconds = UInt64(max(0.01, timeout) * 1_000_000_000)

        return await withCheckedContinuation { continuation in
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: delayNanoseconds)
                guard !Task.isCancelled, let self else { return }
                if let pending = self.takePendingAck(for: requestID) {
                    pending.continuation.resume(returning: "Timed out waiting for IPC acknowledgement.")
                }
            }

            let registered = stateLock.withLock { state -> Bool in
                guard state.isConnected else { return false }
                state.pendingAcks[requestID] = PendingAck(
                    continuation: continuation,
                    timeoutTask: timeoutTask
                )
                return true
            }

            guard registered else {
                timeoutTask.cancel()
                continuation.resume(returning: "Not connected to Settings IPC server.")
                return
            }

            send(message)
        }
    }

    /// Sends a `.ping(requestID:)` barrier and awaits its matching `.ack(requestID:)`.
    /// Returns `true` if acknowledged without error before `timeout`, `false` otherwise.
    public func flushBarrier(timeout: TimeInterval = 2.0) async -> Bool {
        let requestID = UUID()
        let error = await sendAndWaitAck(.ping(requestID: requestID), requestID: requestID, timeout: timeout)
        return error == nil
    }

    public func close() {
        let (connection, pending) = stateLock.withLock { state -> (FramedSocketConnection?, [PendingAck]) in
            let conn = state.connection
            let acks = Array(state.pendingAcks.values)
            state.connection = nil
            state.isConnected = false
            state.pendingAcks.removeAll()
            return (conn, acks)
        }

        for item in pending {
            item.timeoutTask.cancel()
            item.continuation.resume(returning: "IPC client closed.")
        }
        connection?.close()
    }

    // MARK: - Private Incoming Handling

    private func handleIncomingLine(_ lineData: Data) {
        guard let message = try? JSONDecoder().decode(SettingsHostToUIMessage.self, from: lineData) else {
            return
        }

        if case .ack(let requestID, let errorMessage) = message {
            if let pending = takePendingAck(for: requestID) {
                pending.timeoutTask.cancel()
                pending.continuation.resume(returning: errorMessage)
            }
        }

        let callback = stateLock.withLock { $0.onMessage }
        if let callback {
            callbackQueue.async {
                callback(message)
            }
        }
    }

    private func handleRemoteDisconnect() {
        let (wasConnected, pending, callback) = stateLock.withLock { state -> (Bool, [PendingAck], (@Sendable () -> Void)?) in
            let connected = state.isConnected
            let acks = Array(state.pendingAcks.values)
            state.connection = nil
            state.isConnected = false
            state.pendingAcks.removeAll()
            return (connected, acks, state.onDisconnect)
        }

        for item in pending {
            item.timeoutTask.cancel()
            item.continuation.resume(returning: "Disconnected from Settings IPC server.")
        }

        if wasConnected, let callback {
            callbackQueue.async {
                callback()
            }
        }
    }

    private func takePendingAck(for requestID: UUID) -> PendingAck? {
        stateLock.withLock { state in
            state.pendingAcks.removeValue(forKey: requestID)
        }
    }
}
