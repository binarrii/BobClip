import AppKit
import ApplicationServices
import BobClipCore
import CoreGraphics
import Darwin
import Foundation
import os

// MARK: - Gesture Detection Model

/// Normalized input event fed into ``SelectionGestureDetector``.
public enum RawInputEvent: Sendable, Equatable {
    case mouseDown(
        location: ScreenPoint,
        timestamp: TimeInterval,
        clickCount: Int,
        modifiers: ModifierFlags,
        bundleIdentifier: String? = nil,
        windowBounds: ScreenRect? = nil,
        isAddressBarFocused: Bool = false,
        windowNumber: Int? = nil,
        cursorCategory: CursorCategory? = nil
    )
    case mouseDragged(
        location: ScreenPoint,
        timestamp: TimeInterval,
        modifiers: ModifierFlags,
        windowBounds: ScreenRect? = nil,
        windowNumber: Int? = nil,
        cursorCategory: CursorCategory? = nil
    )
    case mouseUp(
        location: ScreenPoint,
        timestamp: TimeInterval,
        clickCount: Int,
        modifiers: ModifierFlags,
        bundleIdentifier: String? = nil,
        windowBounds: ScreenRect? = nil,
        isAddressBarFocused: Bool = false,
        windowNumber: Int? = nil,
        cursorCategory: CursorCategory? = nil
    )
    case cursorObserved(category: CursorCategory, downTimestamp: TimeInterval)
    case rightMouseDown(timestamp: TimeInterval)
    case otherMouseDown(timestamp: TimeInterval)
    case keyDown(timestamp: TimeInterval, modifiers: ModifierFlags)
    case flagsChanged(timestamp: TimeInterval, modifiers: ModifierFlags)
    case scrollWheel(timestamp: TimeInterval)
}

/// Scheduled hold-timer check produced on `mouseDown`.
public struct PendingHoldTimer: Sendable, Equatable {
    public var generation: UInt64
    public var fireAfter: TimeInterval
    public var location: ScreenPoint
    public var modifiers: ModifierFlags
    public var bundleIdentifier: String?

    public init(
        generation: UInt64,
        fireAfter: TimeInterval,
        location: ScreenPoint,
        modifiers: ModifierFlags,
        bundleIdentifier: String?
    ) {
        self.generation = generation
        self.fireAfter = fireAfter
        self.location = location
        self.modifiers = modifiers
        self.bundleIdentifier = bundleIdentifier
    }
}

/// Output produced synchronously when processing a ``RawInputEvent``.
public struct GestureProcessOutput: Sendable, Equatable {
    public var trigger: SelectionTriggerEvent?
    public var scheduledHold: PendingHoldTimer?
    public var cancelledHoldGeneration: UInt64?

    public init(
        trigger: SelectionTriggerEvent? = nil,
        scheduledHold: PendingHoldTimer? = nil,
        cancelledHoldGeneration: UInt64? = nil
    ) {
        self.trigger = trigger
        self.scheduledHold = scheduledHold
        self.cancelledHoldGeneration = cancelledHoldGeneration
    }
}

/// Deterministic selection gesture state machine implementing drag/window-drag filtering
/// (`0.075s` delay / `40px` distance), multi-click detection, shift-click detection,
/// click-and-hold timing (`DefaultsStore.holdTriggerDuration`), and address-bar clicks.
public final class SelectionGestureDetector: Sendable {
    public struct Configuration: Sendable, Equatable {
        public var minimumDragDistance: Double
        public var dragDelayThreshold: TimeInterval
        public var fastDragDistanceThreshold: Double
        public var windowDragMovementTolerance: Double
        public var holdTriggerDuration: TimeInterval
        public var holdMaximumMovement: Double
        public var multiClickMaximumMovement: Double
        public var dragEnabled: Bool
        public var multiClickEnabled: Bool
        public var shiftClickEnabled: Bool
        public var holdEnabled: Bool
        public var addressBarEnabled: Bool
        public var requiredModifiers: ModifierFlags

        public init(
            minimumDragDistance: Double = 4.0,
            dragDelayThreshold: TimeInterval = 0.075,
            fastDragDistanceThreshold: Double = 40.0,
            windowDragMovementTolerance: Double = 2.0,
            holdTriggerDuration: TimeInterval = DefaultsStore.shared.holdTriggerDuration,
            holdMaximumMovement: Double = 6.0,
            multiClickMaximumMovement: Double = 12.0,
            dragEnabled: Bool = DefaultsStore.shared.dragTriggerEnabled,
            multiClickEnabled: Bool = DefaultsStore.shared.doubleClickTriggerEnabled,
            shiftClickEnabled: Bool = DefaultsStore.shared.shiftClickTriggerEnabled,
            holdEnabled: Bool = DefaultsStore.shared.holdTriggerEnabled,
            addressBarEnabled: Bool = DefaultsStore.shared.addressBarTriggerEnabled,
            requiredModifiers: ModifierFlags = DefaultsStore.shared.requiredModifiers
        ) {
            self.minimumDragDistance = minimumDragDistance
            self.dragDelayThreshold = dragDelayThreshold
            self.fastDragDistanceThreshold = fastDragDistanceThreshold
            self.windowDragMovementTolerance = windowDragMovementTolerance
            self.holdTriggerDuration = holdTriggerDuration
            self.holdMaximumMovement = holdMaximumMovement
            self.multiClickMaximumMovement = multiClickMaximumMovement
            self.dragEnabled = dragEnabled
            self.multiClickEnabled = multiClickEnabled
            self.shiftClickEnabled = shiftClickEnabled
            self.holdEnabled = holdEnabled
            self.addressBarEnabled = addressBarEnabled
            self.requiredModifiers = requiredModifiers
        }

        public init(defaults: DefaultsStore) {
            self.init(
                holdTriggerDuration: defaults.holdTriggerDuration,
                dragEnabled: defaults.dragTriggerEnabled,
                multiClickEnabled: defaults.doubleClickTriggerEnabled,
                shiftClickEnabled: defaults.shiftClickTriggerEnabled,
                holdEnabled: defaults.holdTriggerEnabled,
                addressBarEnabled: defaults.addressBarTriggerEnabled,
                requiredModifiers: defaults.requiredModifiers
            )
        }
    }

    private struct State {
        var configOverride: Configuration?
        var isMouseDown = false
        var usesPhysicalButtonTracking = false
        var isPhysicallyPressed = false
        var downLocation = ScreenPoint()
        var downTimestamp: TimeInterval = 0
        var downClickCount = 1
        var downModifiers: ModifierFlags = []
        var downBundleIdentifier: String?
        var downWindowNumber: Int?
        var downWindowBounds: ScreenRect?
        var latestWindowNumber: Int?
        var latestWindowBounds: ScreenRect?
        var maxDistanceFromDown: Double = 0
        var sawDrag = false
        var downCursorCategory: CursorCategory?
        var sawIBeamDuringDrag = false
        var holdGeneration: UInt64 = 0
        var activeHoldGeneration: UInt64?
        var holdFired = false
    }

    private let configProvider: @Sendable () -> Configuration
    private let state = OSAllocatedUnfairLock(initialState: State())

    public init(configurationProvider: @escaping @Sendable () -> Configuration = { Configuration() }) {
        self.configProvider = configurationProvider
    }

    public convenience init(configuration: Configuration) {
        self.init(configurationProvider: { configuration })
    }

    /// Updates the gesture detector configuration dynamically at runtime.
    public func updateConfiguration(_ configuration: Configuration) {
        state.withLock { $0.configOverride = configuration }
    }

    /// Clears any explicit configuration override and reverts to `configurationProvider`.
    public func clearConfigurationOverride() {
        state.withLock { $0.configOverride = nil }
    }

    /// Returns the currently active configuration.
    public func currentConfiguration() -> Configuration {
        if let override = state.withLock({ $0.configOverride }) {
            return override
        }
        return configProvider()
    }

    /// Synchronously records a physical `leftMouseDown` arrival on the capture callback thread
    /// before asynchronous window/Accessibility metadata resolution runs.
    internal func notePhysicalMouseDown() {
        state.withLock { state in
            state.usesPhysicalButtonTracking = true
            state.isPhysicallyPressed = true
        }
    }

    /// Synchronously records a physical `leftMouseUp` arrival on the capture callback thread,
    /// immediately invalidating any pending hold timer generation so slow Accessibility IPC
    /// during `mouseUp` processing can never cause a phantom `.hold` trigger after release.
    @discardableResult
    internal func notePhysicalMouseRelease() -> UInt64? {
        state.withLock { state in
            state.usesPhysicalButtonTracking = true
            state.isPhysicallyPressed = false
            let active = state.activeHoldGeneration
            state.activeHoldGeneration = nil
            return active
        }
    }

    /// Processes a single raw input event and returns any emitted trigger or hold timer instruction.
    public func process(_ event: RawInputEvent) -> GestureProcessOutput {
        let fallbackConfig = configProvider()

        return state.withLock { state in
            let config = state.configOverride ?? fallbackConfig
            switch event {
            case let .mouseDown(location, timestamp, clickCount, modifiers, bundleIdentifier, windowBounds, _, windowNumber, cursorCategory):
                let cancelledGen = state.activeHoldGeneration
                state.isMouseDown = true
                state.downLocation = location
                state.downTimestamp = timestamp
                state.downClickCount = clickCount
                state.downModifiers = modifiers
                state.downBundleIdentifier = bundleIdentifier
                state.downWindowNumber = windowNumber
                state.downWindowBounds = windowBounds
                state.latestWindowNumber = windowNumber
                state.latestWindowBounds = windowBounds
                state.maxDistanceFromDown = 0
                state.sawDrag = false
                state.downCursorCategory = cursorCategory
                state.sawIBeamDuringDrag = (cursorCategory == .iBeam)
                state.holdFired = false
                state.activeHoldGeneration = nil

                var scheduledHold: PendingHoldTimer?
                let buttonStillHeld = !state.usesPhysicalButtonTracking || state.isPhysicallyPressed
                if config.holdEnabled, buttonStillHeld, clickCount == 1, !modifiers.contains(.shift) {
                    state.holdGeneration &+= 1
                    let gen = state.holdGeneration
                    state.activeHoldGeneration = gen
                    scheduledHold = PendingHoldTimer(
                        generation: gen,
                        fireAfter: max(0.05, config.holdTriggerDuration),
                        location: location,
                        modifiers: modifiers,
                        bundleIdentifier: bundleIdentifier
                    )
                }

                return GestureProcessOutput(
                    trigger: nil,
                    scheduledHold: scheduledHold,
                    cancelledHoldGeneration: cancelledGen
                )

            case let .mouseDragged(location, _, modifiers, windowBounds, windowNumber, cursorCategory):
                guard state.isMouseDown else { return GestureProcessOutput() }
                let distance = hypot(location.x - state.downLocation.x, location.y - state.downLocation.y)
                state.maxDistanceFromDown = max(state.maxDistanceFromDown, distance)
                state.sawDrag = true
                state.downModifiers = modifiers
                if let cursorCategory {
                    if state.downCursorCategory == nil {
                        state.downCursorCategory = cursorCategory
                    }
                    if cursorCategory == .iBeam {
                        state.sawIBeamDuringDrag = true
                    }
                }
                if let windowBounds {
                    state.latestWindowBounds = windowBounds
                    if let windowNumber {
                        state.latestWindowNumber = windowNumber
                    }
                }

                var cancelledGen: UInt64?
                if distance > config.holdMaximumMovement, let activeGen = state.activeHoldGeneration {
                    cancelledGen = activeGen
                    state.activeHoldGeneration = nil
                }

                return GestureProcessOutput(cancelledHoldGeneration: cancelledGen)

            case let .cursorObserved(category, downTimestamp):
                guard state.isMouseDown, state.downTimestamp == downTimestamp else {
                    return GestureProcessOutput()
                }
                if state.downCursorCategory == nil {
                    state.downCursorCategory = category
                }
                if category == .iBeam {
                    state.sawIBeamDuringDrag = true
                }
                return GestureProcessOutput()

            case let .mouseUp(location, timestamp, clickCount, modifiers, bundleIdentifier, windowBounds, isAddressBarFocused, windowNumber, _):
                let cancelledGen = state.activeHoldGeneration
                state.activeHoldGeneration = nil

                guard state.isMouseDown else {
                    return GestureProcessOutput(cancelledHoldGeneration: cancelledGen)
                }
                state.isMouseDown = false

                let effectiveBundleId = bundleIdentifier ?? state.downBundleIdentifier
                let downLocation = state.downLocation
                let effectiveInitialCursor: CursorCategory? = state.sawIBeamDuringDrag ? .iBeam : state.downCursorCategory
                let finalDistance = hypot(location.x - downLocation.x, location.y - downLocation.y)
                let maxDistance = max(state.maxDistanceFromDown, finalDistance)
                let elapsed = max(0, timestamp - state.downTimestamp)
                let upWindowBounds = windowBounds ?? state.latestWindowBounds
                let upWindowNumber = windowNumber ?? state.latestWindowNumber

                // If click-and-hold already fired while mouse was down, suppress a stationary release,
                // but still allow a subsequent drag (>= minimumDragDistance) to emit `.drag`.
                if state.holdFired && !(state.sawDrag && maxDistance >= config.minimumDragDistance) {
                    return GestureProcessOutput(cancelledHoldGeneration: cancelledGen)
                }

                // Required modifier filter (when configured).
                if !config.requiredModifiers.isEmpty && !modifiers.contains(config.requiredModifiers) {
                    return GestureProcessOutput(cancelledHoldGeneration: cancelledGen)
                }

                // Determine whether the SAME window moved/resized between mouseDown and mouseUp
                // (never compare different windows/apps when focus switched on click, e.g. dragging
                // a word in an inactive Chrome window, or when a transient hover overlay appeared).
                let sameAppForBounds: Bool = {
                    guard let downApp = state.downBundleIdentifier, let upApp = bundleIdentifier else {
                        return true
                    }
                    return downApp.caseInsensitiveCompare(upApp) == .orderedSame
                }()
                let sameWindowForBounds: Bool = {
                    guard let downWin = state.downWindowNumber, let upWin = upWindowNumber else {
                        return sameAppForBounds
                    }
                    return downWin == upWin
                }()
                let windowMovedDuringDrag = sameWindowForBounds && didWindowMove(
                    down: state.downWindowBounds,
                    up: upWindowBounds,
                    tolerance: config.windowDragMovementTolerance
                )

                // 1. Drag selection check with (0.075s delay / 40px distance) filter and window-drag suppression.
                if state.sawDrag && maxDistance >= config.minimumDragDistance {
                    if windowMovedDuringDrag {
                        return GestureProcessOutput(cancelledHoldGeneration: cancelledGen)
                    }
                    let passesTimingOrFastDistance =
                        (elapsed >= config.dragDelayThreshold)
                        || (maxDistance >= config.fastDragDistanceThreshold)

                    if config.dragEnabled && passesTimingOrFastDistance {
                        let trigger = SelectionTriggerEvent(
                            kind: .drag,
                            location: location,
                            modifiers: modifiers,
                            clickCount: clickCount,
                            timestamp: Date(timeIntervalSince1970: timestamp),
                            bundleIdentifier: effectiveBundleId,
                            startLocation: downLocation,
                            initialCursorCategory: effectiveInitialCursor
                        )
                        return GestureProcessOutput(trigger: trigger, cancelledHoldGeneration: cancelledGen)
                    }
                }

                // 2. Multi-click (double/triple click) check (never suppressed by window-drag heuristic).
                let effectiveClickCount = max(clickCount, state.downClickCount)
                if config.multiClickEnabled
                    && effectiveClickCount >= 2
                    && maxDistance <= config.multiClickMaximumMovement {
                    let trigger = SelectionTriggerEvent(
                        kind: .multiClick,
                        location: location,
                        modifiers: modifiers,
                        clickCount: effectiveClickCount,
                        timestamp: Date(timeIntervalSince1970: timestamp),
                        bundleIdentifier: effectiveBundleId,
                        startLocation: downLocation,
                        initialCursorCategory: effectiveInitialCursor
                    )
                    return GestureProcessOutput(trigger: trigger, cancelledHoldGeneration: cancelledGen)
                }

                // 4. Shift-click single-click selection extension.
                if config.shiftClickEnabled
                    && effectiveClickCount == 1
                    && modifiers.contains(.shift)
                    && maxDistance <= config.holdMaximumMovement {
                    let trigger = SelectionTriggerEvent(
                        kind: .shiftClick,
                        location: location,
                        modifiers: modifiers,
                        clickCount: 1,
                        timestamp: Date(timeIntervalSince1970: timestamp),
                        bundleIdentifier: effectiveBundleId,
                        startLocation: downLocation,
                        initialCursorCategory: effectiveInitialCursor
                    )
                    return GestureProcessOutput(trigger: trigger, cancelledHoldGeneration: cancelledGen)
                }

                // 5. Address bar single-click trigger.
                if config.addressBarEnabled
                    && effectiveClickCount == 1
                    && isAddressBarFocused
                    && maxDistance <= config.holdMaximumMovement {
                    let trigger = SelectionTriggerEvent(
                        kind: .addressBar,
                        location: location,
                        modifiers: modifiers,
                        clickCount: 1,
                        timestamp: Date(timeIntervalSince1970: timestamp),
                        bundleIdentifier: effectiveBundleId,
                        startLocation: downLocation,
                        initialCursorCategory: effectiveInitialCursor
                    )
                    return GestureProcessOutput(trigger: trigger, cancelledHoldGeneration: cancelledGen)
                }

                return GestureProcessOutput(cancelledHoldGeneration: cancelledGen)

            case .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel:
                let cancelledGen = state.activeHoldGeneration
                state.activeHoldGeneration = nil
                return GestureProcessOutput(cancelledHoldGeneration: cancelledGen)

            case let .flagsChanged(_, modifiers):
                if state.isMouseDown {
                    state.downModifiers = modifiers
                }
                return GestureProcessOutput()
            }
        }
    }

    /// Evaluates whether a scheduled hold timer should fire a `.hold` trigger.
    public func evaluateHoldTimer(
        generation: UInt64,
        timestamp: TimeInterval
    ) -> SelectionTriggerEvent? {
        let fallbackConfig = configProvider()
        return state.withLock { state in
            let config = state.configOverride ?? fallbackConfig
            let buttonStillHeld = !state.usesPhysicalButtonTracking || state.isPhysicallyPressed
            guard config.holdEnabled,
                  buttonStillHeld,
                  state.isMouseDown,
                  !state.holdFired,
                  state.activeHoldGeneration == generation,
                  state.maxDistanceFromDown <= config.holdMaximumMovement else {
                return nil
            }
            if !config.requiredModifiers.isEmpty && !state.downModifiers.contains(config.requiredModifiers) {
                return nil
            }

            state.activeHoldGeneration = nil
            state.holdFired = true
            let effectiveInitialCursor: CursorCategory? = state.sawIBeamDuringDrag ? .iBeam : state.downCursorCategory
            return SelectionTriggerEvent(
                kind: .hold,
                location: state.downLocation,
                modifiers: state.downModifiers,
                clickCount: 1,
                timestamp: Date(timeIntervalSince1970: timestamp),
                bundleIdentifier: state.downBundleIdentifier,
                startLocation: state.downLocation,
                initialCursorCategory: effectiveInitialCursor
            )
        }
    }

    public func reset() {
        state.withLock { state in
            let preservedOverride = state.configOverride
            state = State()
            state.configOverride = preservedOverride
        }
    }

    private func didWindowMove(
        down: ScreenRect?,
        up: ScreenRect?,
        tolerance: Double
    ) -> Bool {
        guard let down, let up else { return false }
        let originDelta = hypot(up.x - down.x, up.y - down.y)
        let sizeDelta = hypot(up.width - down.width, up.height - down.height)
        return originDelta > tolerance || sizeDelta > tolerance
    }
}

// MARK: - IPC Wire Protocol

/// Live trigger and modifier configuration synchronized to `BobClipEventMonitor`.
public struct EventMonitorRuntimeConfiguration: Codable, Sendable, Equatable {
    public var holdTriggerDuration: TimeInterval
    public var dragEnabled: Bool
    public var multiClickEnabled: Bool
    public var shiftClickEnabled: Bool
    public var holdEnabled: Bool
    public var addressBarEnabled: Bool
    public var requiredModifiers: ModifierFlags

    public init(
        holdTriggerDuration: TimeInterval = 0.35,
        dragEnabled: Bool = true,
        multiClickEnabled: Bool = true,
        shiftClickEnabled: Bool = true,
        holdEnabled: Bool = true,
        addressBarEnabled: Bool = true,
        requiredModifiers: ModifierFlags = []
    ) {
        self.holdTriggerDuration = holdTriggerDuration
        self.dragEnabled = dragEnabled
        self.multiClickEnabled = multiClickEnabled
        self.shiftClickEnabled = shiftClickEnabled
        self.holdEnabled = holdEnabled
        self.addressBarEnabled = addressBarEnabled
        self.requiredModifiers = requiredModifiers
    }

    public init(defaults: DefaultsStore) {
        self.init(
            holdTriggerDuration: defaults.holdTriggerDuration,
            dragEnabled: defaults.dragTriggerEnabled,
            multiClickEnabled: defaults.doubleClickTriggerEnabled,
            shiftClickEnabled: defaults.shiftClickTriggerEnabled,
            holdEnabled: defaults.holdTriggerEnabled,
            addressBarEnabled: defaults.addressBarTriggerEnabled,
            requiredModifiers: defaults.requiredModifiers
        )
    }

    public init(gestureConfig: SelectionGestureDetector.Configuration) {
        self.init(
            holdTriggerDuration: gestureConfig.holdTriggerDuration,
            dragEnabled: gestureConfig.dragEnabled,
            multiClickEnabled: gestureConfig.multiClickEnabled,
            shiftClickEnabled: gestureConfig.shiftClickEnabled,
            holdEnabled: gestureConfig.holdEnabled,
            addressBarEnabled: gestureConfig.addressBarEnabled,
            requiredModifiers: gestureConfig.requiredModifiers
        )
    }
}

/// Active low-level event capture mechanism used by an event monitor backend.
public enum EventMonitorCaptureMode: String, Codable, Sendable, Equatable {
    case cgEventTap
    case nsEventMonitor
    case unavailable
}

/// Which backend is currently active in ``EventMonitorService``.
public enum EventMonitorBackendKind: String, Sendable, Equatable {
    case stopped
    case outOfProcess
    case inProcess
}

/// Structured errors emitted by event monitor backends to drive deterministic fallback.
public enum EventMonitorBackendError: Error, LocalizedError, Equatable, Sendable {
    case helperExecutableNotFound
    case helperReadyTimeout
    case helperExitedBeforeReady
    case helperCaptureUnavailable
    case helperLacksParentAccessibilityTrust
    case helperRequiresInProcessNSEventFallback
    case inProcessCaptureUnavailable

    public var errorDescription: String? {
        switch self {
        case .helperExecutableNotFound:
            return "BobClipEventMonitor helper executable not found"
        case .helperReadyTimeout:
            return "BobClipEventMonitor helper timed out before reporting ready"
        case .helperExitedBeforeReady:
            return "BobClipEventMonitor helper exited before reporting ready"
        case .helperCaptureUnavailable:
            return "BobClipEventMonitor helper could not install CGEventTap or NSEvent global monitor"
        case .helperLacksParentAccessibilityTrust:
            return "BobClipEventMonitor helper lacks Accessibility trust while parent BobClip is trusted"
        case .helperRequiresInProcessNSEventFallback:
            return "BobClipEventMonitor helper lacks CGEventTap; falling back to in-process privileged NSEvent monitor"
        case .inProcessCaptureUnavailable:
            return "In-process event monitor could not install CGEventTap or NSEvent global monitor"
        }
    }
}

/// Newline-delimited JSON messages exchanged between `BobClipEventMonitor` and `EventMonitorService`.
public enum EventMonitorIPCMessage: Codable, Sendable, Equatable {
    case ready(pid: Int32, captureMode: EventMonitorCaptureMode? = nil, isAccessibilityTrusted: Bool? = nil)
    case trigger(SelectionTriggerEvent)
    case config(EventMonitorRuntimeConfiguration)
    case ping(timestamp: TimeInterval)
    case pong(timestamp: TimeInterval)
    case shutdown

    private enum CodingKeys: String, CodingKey {
        case type
        case pid
        case captureMode
        case isAccessibilityTrusted
        case event
        case config
        case timestamp
    }

    private enum MessageType: String, Codable {
        case ready
        case trigger
        case config
        case ping
        case pong
        case shutdown
    }

    public init(from decoder: Decoder) throws {
        // Accept wrapped envelope messages as well as bare SelectionTriggerEvent payloads.
        if let container = try? decoder.container(keyedBy: CodingKeys.self),
           let type = try? container.decode(MessageType.self, forKey: .type) {
            switch type {
            case .ready:
                self = .ready(
                    pid: try container.decode(Int32.self, forKey: .pid),
                    captureMode: try container.decodeIfPresent(EventMonitorCaptureMode.self, forKey: .captureMode),
                    isAccessibilityTrusted: try container.decodeIfPresent(Bool.self, forKey: .isAccessibilityTrusted)
                )
            case .trigger:
                self = .trigger(try container.decode(SelectionTriggerEvent.self, forKey: .event))
            case .config:
                self = .config(try container.decode(EventMonitorRuntimeConfiguration.self, forKey: .config))
            case .ping:
                self = .ping(timestamp: try container.decodeIfPresent(TimeInterval.self, forKey: .timestamp) ?? 0)
            case .pong:
                self = .pong(timestamp: try container.decodeIfPresent(TimeInterval.self, forKey: .timestamp) ?? 0)
            case .shutdown:
                self = .shutdown
            }
            return
        }

        let bareEvent = try SelectionTriggerEvent(from: decoder)
        self = .trigger(bareEvent)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .ready(pid, captureMode, isAccessibilityTrusted):
            try container.encode(MessageType.ready, forKey: .type)
            try container.encode(pid, forKey: .pid)
            try container.encodeIfPresent(captureMode, forKey: .captureMode)
            try container.encodeIfPresent(isAccessibilityTrusted, forKey: .isAccessibilityTrusted)
        case .trigger(let event):
            try container.encode(MessageType.trigger, forKey: .type)
            try container.encode(event, forKey: .event)
        case .config(let configuration):
            try container.encode(MessageType.config, forKey: .type)
            try container.encode(configuration, forKey: .config)
        case .ping(let timestamp):
            try container.encode(MessageType.ping, forKey: .type)
            try container.encode(timestamp, forKey: .timestamp)
        case .pong(let timestamp):
            try container.encode(MessageType.pong, forKey: .type)
            try container.encode(timestamp, forKey: .timestamp)
        case .shutdown:
            try container.encode(MessageType.shutdown, forKey: .type)
        }
    }

    /// Encodes a single message as a single-line JSON string (without trailing newline).
    public static func encodeLine(_ message: EventMonitorIPCMessage) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(message)
    }

    /// Decodes a single-line JSON message (either envelope or bare `SelectionTriggerEvent`).
    public static func decodeLine(_ data: Data) throws -> EventMonitorIPCMessage {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(EventMonitorIPCMessage.self, from: data)
    }
}

// MARK: - Monitor Backends & EventMonitorService

/// Abstraction over low-level event capture backends (in-process or out-of-process) for testability.
public protocol InputEventBackend: Sendable {
    var activeCaptureMode: EventMonitorCaptureMode { get }
    var hasPrivilegedEventAccess: Bool { get }
    func start(
        onRawEvent: @escaping @Sendable (RawInputEvent) -> Void,
        onDirectTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) async throws
    func updateConfiguration(_ config: EventMonitorRuntimeConfiguration) async
    func setDisconnectHandler(_ handler: (@Sendable () -> Void)?)
    func stop() async
}

extension InputEventBackend {
    public var activeCaptureMode: EventMonitorCaptureMode { .cgEventTap }
    public var hasPrivilegedEventAccess: Bool { activeCaptureMode == .cgEventTap }
    public func updateConfiguration(_ config: EventMonitorRuntimeConfiguration) async {}
    public func setDisconnectHandler(_ handler: (@Sendable () -> Void)?) { _ = handler }
}

/// Out-of-process helper launcher communicating with `BobClipEventMonitor` via a pipe or Unix domain socket.
public final class OutOfProcessEventMonitorBackend: InputEventBackend, @unchecked Sendable {
    public enum TransportMode: Sendable, Equatable {
        case pipe
        case unixSocket
    }

    private struct HelperReadyInfo: Sendable {
        let pid: Int32
        let captureMode: EventMonitorCaptureMode
        let isAccessibilityTrusted: Bool?
    }

    private final class ReadyHandshake: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<HelperReadyInfo, Error>?
        private var earlyResult: Result<HelperReadyInfo, Error>?
        private var resolved = false
        private var timeoutTask: Task<Void, Never>?

        func resolve(with result: Result<HelperReadyInfo, Error>) {
            let cont: CheckedContinuation<HelperReadyInfo, Error>?
            let timer: Task<Void, Never>?
            lock.lock()
            guard !resolved else {
                lock.unlock()
                return
            }
            resolved = true
            cont = continuation
            continuation = nil
            timer = timeoutTask
            timeoutTask = nil
            if cont == nil {
                earlyResult = result
            }
            lock.unlock()

            timer?.cancel()
            cont?.resume(with: result)
        }

        func wait(timeoutSeconds: TimeInterval) async throws -> HelperReadyInfo {
            try await withCheckedThrowingContinuation { cont in
                let existing: Result<HelperReadyInfo, Error>?
                lock.lock()
                if resolved {
                    existing = earlyResult
                    earlyResult = nil
                } else {
                    existing = nil
                    continuation = cont
                    let delayNs = UInt64(max(0.05, timeoutSeconds) * 1_000_000_000)
                    timeoutTask = Task.detached { [weak self] in
                        try? await Task.sleep(nanoseconds: delayNs)
                        guard !Task.isCancelled else { return }
                        self?.resolve(with: .failure(EventMonitorBackendError.helperReadyTimeout))
                    }
                }
                lock.unlock()

                if let existing {
                    cont.resume(with: existing)
                }
            }
        }
    }

    private let executableURLProvider: @Sendable () -> URL?
    private let configurationProvider: @Sendable () -> EventMonitorRuntimeConfiguration
    private let accessibilityTrustProvider: @Sendable () -> Bool
    private let transportMode: TransportMode
    private let heartbeatInterval: TimeInterval
    private let acceptTimeout: TimeInterval
    private let readyTimeout: TimeInterval
    private let preferNSEventMonitor: Bool
    private let stateLock = NSLock()
    private let readQueue = DispatchQueue(label: "com.bobclip.event-monitor.ipc-read", qos: .utility)
    private var latestConfigurationOverride: EventMonitorRuntimeConfiguration?
    private var captureMode: EventMonitorCaptureMode = .unavailable
    private var helperIsAccessibilityTrusted = false
    private var isStopping = false
    private var hasDisconnected = false
    private var disconnectHandler: (@Sendable () -> Void)?
    private var activeHandshake: ReadyHandshake?
    private var serverFD: Int32 = -1
    private var clientFD: Int32 = -1
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var socketPath: String?
    private var process: Process?
    private var heartbeatTask: Task<Void, Never>?

    public var activeCaptureMode: EventMonitorCaptureMode {
        stateLock.withLock { captureMode }
    }

    public var hasPrivilegedEventAccess: Bool {
        stateLock.withLock {
            captureMode == .cgEventTap || (captureMode == .nsEventMonitor && helperIsAccessibilityTrusted)
        }
    }

    public init(
        executableURL: URL? = nil,
        transportMode: TransportMode = .pipe,
        heartbeatInterval: TimeInterval = 2.0,
        acceptTimeout: TimeInterval = 5.0,
        readyTimeout: TimeInterval = 5.0,
        preferNSEventMonitor: Bool = true,
        accessibilityTrustProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        holdDurationProvider: (@Sendable () -> TimeInterval)? = nil,
        configurationProvider: @escaping @Sendable () -> EventMonitorRuntimeConfiguration = {
            EventMonitorRuntimeConfiguration(defaults: .shared)
        }
    ) {
        self.executableURLProvider = {
            executableURL ?? Self.defaultHelperExecutableURL()
        }
        self.transportMode = transportMode
        self.heartbeatInterval = heartbeatInterval
        self.acceptTimeout = acceptTimeout
        self.readyTimeout = readyTimeout
        self.preferNSEventMonitor = preferNSEventMonitor
        self.accessibilityTrustProvider = accessibilityTrustProvider
        self.configurationProvider = {
            var config = configurationProvider()
            if let holdDurationProvider {
                config.holdTriggerDuration = holdDurationProvider()
            }
            return config
        }
    }

    public convenience init(
        defaultsStore: DefaultsStore,
        executableURL: URL? = nil,
        transportMode: TransportMode = .pipe,
        heartbeatInterval: TimeInterval = 2.0,
        acceptTimeout: TimeInterval = 5.0,
        readyTimeout: TimeInterval = 5.0,
        preferNSEventMonitor: Bool = true,
        accessibilityTrustProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() }
    ) {
        self.init(
            executableURL: executableURL,
            transportMode: transportMode,
            heartbeatInterval: heartbeatInterval,
            acceptTimeout: acceptTimeout,
            readyTimeout: readyTimeout,
            preferNSEventMonitor: preferNSEventMonitor,
            accessibilityTrustProvider: accessibilityTrustProvider,
            configurationProvider: { EventMonitorRuntimeConfiguration(defaults: defaultsStore) }
        )
    }

    public func setDisconnectHandler(_ handler: (@Sendable () -> Void)?) {
        let immediateHandler: (@Sendable () -> Void)? = stateLock.withLock {
            disconnectHandler = handler
            guard let handler, hasDisconnected, !isStopping else { return nil }
            return handler
        }
        if let immediateHandler {
            readQueue.async {
                immediateHandler()
            }
        }
    }

    public static func defaultHelperExecutableURL() -> URL? {
        if let bundleExec = Bundle.main.executableURL {
            let helper = bundleExec
                .deletingLastPathComponent()
                .appendingPathComponent("Helper", isDirectory: true)
                .appendingPathComponent(AppInfo.eventMonitorExecutableName, isDirectory: false)
            if FileManager.default.isExecutableFile(atPath: helper.path) {
                return helper
            }
            let sibling = bundleExec
                .deletingLastPathComponent()
                .appendingPathComponent(AppInfo.eventMonitorExecutableName, isDirectory: false)
            if FileManager.default.isExecutableFile(atPath: sibling.path) {
                return sibling
            }
        }
        return nil
    }

    public func start(
        onRawEvent: @escaping @Sendable (RawInputEvent) -> Void,
        onDirectTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) async throws {
        guard let executableURL = executableURLProvider(),
              FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw EventMonitorBackendError.helperExecutableNotFound
        }

        let initialConfig = stateLock.withLock { () -> EventMonitorRuntimeConfiguration? in
            isStopping = false
            hasDisconnected = false
            captureMode = .unavailable
            helperIsAccessibilityTrusted = false
            return latestConfigurationOverride
        } ?? configurationProvider()

        let heartbeatTimeout = max(4.0, heartbeatInterval * 3.0)
        var arguments = [
            "--parent-pid", String(ProcessInfo.processInfo.processIdentifier),
            "--hold-duration", String(initialConfig.holdTriggerDuration),
            "--heartbeat-timeout", String(heartbeatTimeout)
        ]
        if preferNSEventMonitor {
            arguments.append("--prefer-nsevent")
        }

        let child = Process()
        child.executableURL = executableURL

        let readFD: Int32

        switch transportMode {
        case .pipe:
            let inPipe = Pipe()
            let outPipe = Pipe()
            _ = Darwin.fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            child.standardInput = inPipe
            child.standardOutput = outPipe
            child.arguments = arguments

            try child.run()

            readFD = outPipe.fileHandleForReading.fileDescriptor
            stateLock.withLock {
                self.stdinPipe = inPipe
                self.stdoutPipe = outPipe
                self.process = child
            }

        case .unixSocket:
            let sockPath = "/tmp/bc-evt-\(UUID().uuidString.prefix(12)).sock"
            let listenFD = try createListeningUnixSocket(at: sockPath)
            arguments.append(contentsOf: ["--socket", sockPath])
            child.arguments = arguments

            do {
                try child.run()
            } catch {
                Darwin.close(listenFD)
                try? FileManager.default.removeItem(atPath: sockPath)
                throw error
            }

            stateLock.withLock {
                self.serverFD = listenFD
                self.socketPath = sockPath
                self.process = child
            }

            do {
                let acceptedFD = try await acceptClientWithTimeout(
                    listenFD: listenFD,
                    process: child,
                    timeoutSeconds: acceptTimeout
                )
                stateLock.withLock {
                    self.clientFD = acceptedFD
                }
                readFD = acceptedFD
            } catch {
                await stop()
                throw error
            }
        }

        let handshake = ReadyHandshake()
        stateLock.withLock {
            self.activeHandshake = handshake
        }

        readQueue.async { [weak self] in
            self?.readLoop(fd: readFD, handshake: handshake, onDirectTrigger: onDirectTrigger)
        }

        // Push full initial trigger/modifier configuration immediately after transport connects.
        if let configData = try? EventMonitorIPCMessage.encodeLine(.config(initialConfig)) {
            var line = configData
            line.append(0x0A)
            writeLineSafely(line)
        }

        let readyInfo: HelperReadyInfo
        do {
            readyInfo = try await handshake.wait(timeoutSeconds: readyTimeout)
        } catch {
            await stop()
            throw error
        }

        guard readyInfo.captureMode != .unavailable else {
            await stop()
            throw EventMonitorBackendError.helperCaptureUnavailable
        }

        // Ad-hoc TCC trust mismatch guard: if parent BobClip.app IS Accessibility-trusted,
        // reject a child helper that did NOT inherit TCC trust (even if a listen-only tap or
        // NSEvent monitor was created without key/AX access), allowing EventMonitorService to
        // fall back to the trusted in-process monitor inside BobClip.app.
        let parentTrusted = accessibilityTrustProvider()
        if parentTrusted && readyInfo.isAccessibilityTrusted == false {
            await stop()
            throw EventMonitorBackendError.helperLacksParentAccessibilityTrust
        }
        if parentTrusted && !preferNSEventMonitor && readyInfo.captureMode != .cgEventTap {
            await stop()
            throw EventMonitorBackendError.helperRequiresInProcessNSEventFallback
        }

        // Guard against the helper exiting immediately after `.ready` before `start()` finishes.
        let alreadyDisconnected = stateLock.withLock { () -> Bool in
            self.activeHandshake = nil
            if self.hasDisconnected || self.isStopping {
                self.captureMode = .unavailable
                self.helperIsAccessibilityTrusted = false
                return true
            }
            self.captureMode = readyInfo.captureMode
            self.helperIsAccessibilityTrusted = readyInfo.isAccessibilityTrusted ?? false
            return false
        }
        if alreadyDisconnected {
            await stop()
            throw EventMonitorBackendError.helperExitedBeforeReady
        }

        let heartbeat = Task.detached { [weak self] in
            guard let self else { return }
            let intervalNs = UInt64(max(0.25, self.heartbeatInterval) * 1_000_000_000)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalNs)
                guard !Task.isCancelled else { break }
                let ping = EventMonitorIPCMessage.ping(timestamp: Date().timeIntervalSince1970)
                if let data = try? EventMonitorIPCMessage.encodeLine(ping) {
                    var line = data
                    line.append(0x0A)
                    self.writeLineSafely(line)
                }
            }
        }

        let shouldCancelHeartbeat = stateLock.withLock { () -> Bool in
            if self.hasDisconnected || self.isStopping {
                return true
            }
            self.heartbeatTask = heartbeat
            return false
        }
        if shouldCancelHeartbeat {
            heartbeat.cancel()
        }
        _ = onRawEvent
    }

    public func updateConfiguration(_ config: EventMonitorRuntimeConfiguration) async {
        stateLock.withLock {
            latestConfigurationOverride = config
        }
        if let data = try? EventMonitorIPCMessage.encodeLine(.config(config)) {
            var line = data
            line.append(0x0A)
            writeLineSafely(line)
        }
    }

    private func writeLineSafely(_ line: Data) {
        stateLock.withLock {
            if let inPipe = stdinPipe {
                try? inPipe.fileHandleForWriting.write(contentsOf: line)
            } else if clientFD >= 0 {
                _ = line.withUnsafeBytes { ptr in
                    guard let base = ptr.baseAddress else { return -1 }
                    return Darwin.write(clientFD, base, line.count)
                }
            }
        }
    }

    public func stop() async {
        let (proc, cFD, sFD, inPipe, outPipe, path, heartbeat, handshake) = stateLock.withLock {
            isStopping = true
            captureMode = .unavailable
            helperIsAccessibilityTrusted = false
            let values = (process, clientFD, serverFD, stdinPipe, stdoutPipe, socketPath, heartbeatTask, activeHandshake)
            process = nil
            clientFD = -1
            serverFD = -1
            stdinPipe = nil
            stdoutPipe = nil
            socketPath = nil
            heartbeatTask = nil
            activeHandshake = nil
            return values
        }

        handshake?.resolve(with: .failure(EventMonitorBackendError.helperExitedBeforeReady))
        heartbeat?.cancel()

        if let shutdownData = try? EventMonitorIPCMessage.encodeLine(.shutdown) {
            var line = shutdownData
            line.append(0x0A)
            if let inPipe {
                try? inPipe.fileHandleForWriting.write(contentsOf: line)
            } else if cFD >= 0 {
                _ = line.withUnsafeBytes { ptr in
                    guard let base = ptr.baseAddress else { return -1 }
                    return Darwin.write(cFD, base, line.count)
                }
            }
        }
        if let inPipe {
            try? inPipe.fileHandleForWriting.close()
        }
        if let outPipe {
            try? outPipe.fileHandleForReading.close()
        }
        if cFD >= 0 {
            _ = Darwin.shutdown(cFD, SHUT_RDWR)
            Darwin.close(cFD)
        }
        if sFD >= 0 {
            Darwin.close(sFD)
        }
        if let proc, proc.isRunning {
            proc.terminate()
        }
        if let path {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    private func readLoop(
        fd: Int32,
        handshake: ReadyHandshake,
        onDirectTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        var didReceiveReady = false

        while stateLock.withLock({ !isStopping }) {
            let bytesRead = Darwin.read(fd, &chunk, chunk.count)
            if bytesRead < 0 {
                if errno == EINTR {
                    continue
                }
                break
            }
            if bytesRead == 0 {
                break
            }
            buffer.append(contentsOf: chunk[0..<bytesRead])

            while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[..<newlineIndex]
                buffer.removeSubrange(...newlineIndex)
                guard !lineData.isEmpty,
                      let message = try? EventMonitorIPCMessage.decodeLine(Data(lineData)) else {
                    continue
                }
                switch message {
                case let .ready(pid, mode, isAXTrusted):
                    didReceiveReady = true
                    handshake.resolve(with: .success(HelperReadyInfo(
                        pid: pid,
                        captureMode: mode ?? .cgEventTap,
                        isAccessibilityTrusted: isAXTrusted
                    )))
                case .trigger(let event):
                    onDirectTrigger(event)
                case .config, .ping, .pong, .shutdown:
                    break
                }
            }
        }

        let handlerToInvoke: (@Sendable () -> Void)? = stateLock.withLock {
            hasDisconnected = true
            captureMode = .unavailable
            helperIsAccessibilityTrusted = false
            guard !isStopping, didReceiveReady else { return nil }
            return disconnectHandler
        }

        if !didReceiveReady {
            handshake.resolve(with: .failure(EventMonitorBackendError.helperExitedBeforeReady))
            return
        }

        handlerToInvoke?()
    }

    private func createListeningUnixSocket(at path: String) throws -> Int32 {
        _ = Darwin.unlink(path)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw POSIXError(.EIO)
        }

        var noSigPipe: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8CString)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= capacity else {
            Darwin.close(fd)
            throw POSIXError(.ENAMETOOLONG)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawPtr in
            rawPtr.copyBytes(from: pathBytes.map { UInt8(bitPattern: $0) })
        }

        let bindResult = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let err = POSIXErrorCode(rawValue: errno) ?? .EADDRINUSE
            Darwin.close(fd)
            throw POSIXError(err)
        }

        guard Darwin.listen(fd, 4) == 0 else {
            let err = POSIXErrorCode(rawValue: errno) ?? .EIO
            Darwin.close(fd)
            throw POSIXError(err)
        }

        return fd
    }

    private func acceptClientWithTimeout(
        listenFD: Int32,
        process: Process,
        timeoutSeconds: TimeInterval
    ) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let deadline = CFAbsoluteTimeGetCurrent() + max(0.05, timeoutSeconds)
                while true {
                    let remainingMs = Int32(max(1, min(50, (deadline - CFAbsoluteTimeGetCurrent()) * 1000)))
                    var pfd = pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0)
                    let rc = Darwin.poll(&pfd, 1, remainingMs)
                    if rc > 0 {
                        let accepted = Darwin.accept(listenFD, nil, nil)
                        guard accepted >= 0 else {
                            continuation.resume(throwing: POSIXError(.ECONNABORTED))
                            return
                        }
                        var noSigPipe: Int32 = 1
                        Darwin.setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
                        continuation.resume(returning: accepted)
                        return
                    }
                    if rc < 0 && errno == EINTR {
                        continue
                    }
                    let stopping = self?.stateLock.withLock { self?.isStopping ?? true } ?? true
                    if stopping || !process.isRunning {
                        continuation.resume(throwing: EventMonitorBackendError.helperExitedBeforeReady)
                        return
                    }
                    if CFAbsoluteTimeGetCurrent() >= deadline {
                        continuation.resume(throwing: POSIXError(.ETIMEDOUT))
                        return
                    }
                }
            }
        }
    }
}

/// Tracks `kCGEventTapDisabledByTimeout` / `kCGEventTapDisabledByUserInput` events so event taps
/// never synchronously re-arm on revocation and trip a circuit breaker on repeated timeouts.
internal struct TapDisableTracker: Sendable {
    enum Action: Sendable, Equatable {
        case retryEnableAfterDelay(TimeInterval)
        case invalidateTap
    }

    private var recentTimeoutTimestamps: [TimeInterval] = []
    let windowSeconds: TimeInterval
    let maxTimeoutsInWindow: Int
    let retryDelaySeconds: TimeInterval

    init(
        windowSeconds: TimeInterval = 3.0,
        maxTimeoutsInWindow: Int = 2,
        retryDelaySeconds: TimeInterval = 0.25
    ) {
        self.windowSeconds = windowSeconds
        self.maxTimeoutsInWindow = maxTimeoutsInWindow
        self.retryDelaySeconds = retryDelaySeconds
    }

    mutating func actionForDisable(
        isDisabledByUserInput: Bool,
        isAccessibilityTrusted: Bool = true,
        hasListenEventPermission: Bool,
        now: TimeInterval
    ) -> Action {
        // Require BOTH Accessibility trust and ListenEvent permission because macOS caches
        // `CGPreflightListenEventAccess()` true in-process even after revocation in System Settings.
        if isDisabledByUserInput || !isAccessibilityTrusted || !hasListenEventPermission {
            recentTimeoutTimestamps.removeAll()
            return .invalidateTap
        }
        recentTimeoutTimestamps.removeAll { now - $0 > windowSeconds }
        recentTimeoutTimestamps.append(now)
        if recentTimeoutTimestamps.count >= maxTimeoutsInWindow {
            return .invalidateTap
        }
        return .retryEnableAfterDelay(retryDelaySeconds)
    }
}

/// In-process global input monitor using `CGEvent` tap with `NSEvent` global monitor fallback.
public final class InProcessEventMonitorBackend: InputEventBackend, @unchecked Sendable {
    private struct DragCursorSampleState: Sendable {
        var sawIBeam = false
        var lastSampleTimestamp: TimeInterval = 0
        var activeDownTimestamp: TimeInterval?
        var activeDownQuartzLocation: CGPoint?
        var activeDownAppKitLocation: ScreenPoint?
    }

    private struct CapturedCGEvent: Sendable {
        let type: CGEventType
        let quartzLocation: CGPoint
        let flags: CGEventFlags
        let clickCount: Int
        let timestamp: TimeInterval
    }

    private final class TapBox: @unchecked Sendable {
        let onEvent: @Sendable (RawInputEvent) -> Void
        let cursorCategoryProvider: @MainActor @Sendable () -> CursorCategory
        let addressBarEnabledProvider: @Sendable () -> Bool
        let onPhysicalMouseDown: @Sendable () -> Void
        let onPhysicalMouseRelease: @Sendable () -> Void
        let dispatchQueue = DispatchQueue(label: "com.bobclip.event-tap.dispatch")
        private let lock = NSLock()
        private let dragSampleState = OSAllocatedUnfairLock(initialState: DragCursorSampleState())
        private var tapDisableTracker = TapDisableTracker()
        var tap: CFMachPort?
        var source: CFRunLoopSource?
        var runLoop: CFRunLoop?

        init(
            onEvent: @escaping @Sendable (RawInputEvent) -> Void,
            cursorCategoryProvider: @escaping @MainActor @Sendable () -> CursorCategory,
            addressBarEnabledProvider: @escaping @Sendable () -> Bool,
            onPhysicalMouseDown: @escaping @Sendable () -> Void,
            onPhysicalMouseRelease: @escaping @Sendable () -> Void
        ) {
            self.onEvent = onEvent
            self.cursorCategoryProvider = cursorCategoryProvider
            self.addressBarEnabledProvider = addressBarEnabledProvider
            self.onPhysicalMouseDown = onPhysicalMouseDown
            self.onPhysicalMouseRelease = onPhysicalMouseRelease
        }

        func setTap(_ port: CFMachPort?, source: CFRunLoopSource?) {
            lock.withLock {
                self.tap = port
                self.source = source
            }
        }

        func setRunLoop(_ loop: CFRunLoop?) {
            lock.withLock {
                self.runLoop = loop
            }
        }

        func attachToCurrentRunLoop(_ currentLoop: CFRunLoop?) {
            let (currentTap, currentSource) = lock.withLock { () -> (CFMachPort?, CFRunLoopSource?) in
                self.runLoop = currentLoop
                return (self.tap, self.source)
            }
            if let currentLoop, let currentSource {
                CFRunLoopAddSource(currentLoop, currentSource, .commonModes)
            }
            if let currentTap {
                CGEvent.tapEnable(tap: currentTap, enable: true)
            }
        }

        func handleTapDisabled(type: CGEventType) {
            let now = Date().timeIntervalSince1970
            let axTrusted = AXIsProcessTrusted()
            let hasListen = CGPreflightListenEventAccess()
            let (action, port, src, loop) = lock.withLock { () -> (TapDisableTracker.Action, CFMachPort?, CFRunLoopSource?, CFRunLoop?) in
                let act = tapDisableTracker.actionForDisable(
                    isDisabledByUserInput: type == .tapDisabledByUserInput,
                    isAccessibilityTrusted: axTrusted,
                    hasListenEventPermission: hasListen,
                    now: now
                )
                return (act, tap, source, runLoop)
            }

            switch action {
            case .invalidateTap:
                invalidate(port: port, source: src, loop: loop)
            case .retryEnableAfterDelay(let delay):
                dispatchQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self else { return }
                    let (currentPort, currentSource, currentLoop) = self.lock.withLock {
                        (self.tap, self.source, self.runLoop)
                    }
                    guard let currentPort else { return }
                    if AXIsProcessTrusted() && CGPreflightListenEventAccess() {
                        CGEvent.tapEnable(tap: currentPort, enable: true)
                    } else {
                        self.invalidate(port: currentPort, source: currentSource, loop: currentLoop)
                    }
                }
            }
        }

        func invalidateAll() {
            let (port, src, loop) = lock.withLock { () -> (CFMachPort?, CFRunLoopSource?, CFRunLoop?) in
                let p = tap
                let s = source
                let l = runLoop
                tap = nil
                source = nil
                runLoop = nil
                return (p, s, l)
            }
            if let loop, let src {
                CFRunLoopRemoveSource(loop, src, .commonModes)
            }
            if let port {
                CGEvent.tapEnable(tap: port, enable: false)
                CFMachPortInvalidate(port)
            }
            if let loop {
                CFRunLoopStop(loop)
            }
        }

        private func invalidate(port: CFMachPort?, source srcArg: CFRunLoopSource?, loop: CFRunLoop?) {
            let (takenPort, takenSource, takenLoop) = lock.withLock { () -> (CFMachPort?, CFRunLoopSource?, CFRunLoop?) in
                let p = tap ?? port
                let s = source ?? srcArg
                let l = runLoop ?? loop
                tap = nil
                source = nil
                runLoop = nil
                return (p, s, l)
            }
            if let takenLoop, let takenSource {
                CFRunLoopRemoveSource(takenLoop, takenSource, .commonModes)
            }
            if let takenPort {
                CGEvent.tapEnable(tap: takenPort, enable: false)
                CFMachPortInvalidate(takenPort)
            }
            if let takenLoop {
                CFRunLoopStop(takenLoop)
            }
        }

        func enqueueCGEvent(_ captured: CapturedCGEvent) {
            let handler = onEvent
            let sampleDownTimestamp: TimeInterval?
            var capturedDownQuartzLocation: CGPoint?
            switch captured.type {
            case .leftMouseDown:
                onPhysicalMouseDown()
                dragSampleState.withLock { state in
                    state.sawIBeam = false
                    state.lastSampleTimestamp = captured.timestamp
                    state.activeDownTimestamp = captured.timestamp
                    state.activeDownQuartzLocation = captured.quartzLocation
                }
                sampleDownTimestamp = captured.timestamp
            case .leftMouseDragged:
                sampleDownTimestamp = dragSampleState.withLock { state -> TimeInterval? in
                    guard let downTs = state.activeDownTimestamp,
                          !state.sawIBeam,
                          captured.timestamp - state.lastSampleTimestamp >= 0.04 else {
                        return nil
                    }
                    state.lastSampleTimestamp = captured.timestamp
                    return downTs
                }
            case .leftMouseUp:
                onPhysicalMouseRelease()
                capturedDownQuartzLocation = dragSampleState.withLock { state -> CGPoint? in
                    let downLoc = state.activeDownQuartzLocation
                    state.sawIBeam = false
                    state.lastSampleTimestamp = 0
                    state.activeDownTimestamp = nil
                    state.activeDownQuartzLocation = nil
                    return downLoc
                }
                sampleDownTimestamp = nil
            default:
                sampleDownTimestamp = nil
            }

            let downQuartzLocation = capturedDownQuartzLocation
            let addressBarEnabled = addressBarEnabledProvider()
            dispatchQueue.async {
                if let raw = InProcessEventMonitorBackend.buildRawEvent(
                    from: captured,
                    downQuartzLocation: downQuartzLocation,
                    addressBarEnabled: addressBarEnabled
                ) {
                    handler(raw)
                }
            }

            if let downTimestamp = sampleDownTimestamp {
                let provider = cursorCategoryProvider
                let queue = dispatchQueue
                let sampleState = dragSampleState
                Task { @MainActor in
                    let sampled = provider()
                    let stillActive = sampleState.withLock { state -> Bool in
                        guard state.activeDownTimestamp == downTimestamp else { return false }
                        if sampled == .iBeam {
                            state.sawIBeam = true
                        }
                        return true
                    }
                    guard stillActive else { return }
                    queue.async {
                        handler(.cursorObserved(category: sampled, downTimestamp: downTimestamp))
                    }
                }
            }
        }

        func enqueue(_ event: RawInputEvent) {
            let handler = onEvent
            dispatchQueue.async {
                handler(event)
            }
        }
    }

    private struct PhysicalButtonHandlers: Sendable {
        var onDown: (@Sendable () -> Void)?
        var onRelease: (@Sendable () -> Void)?
    }

    private let stateLock = NSLock()
    private let runtimeAddressBarEnabled = OSAllocatedUnfairLock(initialState: true)
    private let physicalButtonHandlers = OSAllocatedUnfairLock(initialState: PhysicalButtonHandlers())
    private var tapBox: TapBox?
    private var runLoop: CFRunLoop?
    private var runLoopThread: Thread?
    private var nsMonitors: [Any] = []
    private var captureMode: EventMonitorCaptureMode = .unavailable
    private var privilegedCapture = false
    private let preferNSEventMonitor: Bool
    private let accessibilityTrustProvider: @Sendable () -> Bool
    private let cursorCategoryProvider: @MainActor @Sendable () -> CursorCategory
    private let cgTapInstallerOverride: (@Sendable (@escaping @Sendable (RawInputEvent) -> Void) -> Bool)?
    private let nsMonitorInstallerOverride: (@MainActor @Sendable (@escaping @Sendable (RawInputEvent) -> Void) -> Bool)?
    private let fallbackDispatchQueue = DispatchQueue(label: "com.bobclip.ns-event-fallback.dispatch")

    public var activeCaptureMode: EventMonitorCaptureMode {
        stateLock.withLock { captureMode }
    }

    public var hasPrivilegedEventAccess: Bool {
        stateLock.withLock { privilegedCapture }
    }

    public func updateConfiguration(_ config: EventMonitorRuntimeConfiguration) async {
        runtimeAddressBarEnabled.withLock { $0 = config.addressBarEnabled }
    }

    internal func setPhysicalButtonHandlers(
        onDown: (@Sendable () -> Void)?,
        onRelease: (@Sendable () -> Void)?
    ) {
        physicalButtonHandlers.withLock { state in
            state.onDown = onDown
            state.onRelease = onRelease
        }
    }

    public init(
        preferNSEventMonitor: Bool = true,
        accessibilityTrustProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        cursorCategoryProvider: (@MainActor @Sendable () -> CursorCategory)? = nil
    ) {
        self.preferNSEventMonitor = preferNSEventMonitor
        self.accessibilityTrustProvider = accessibilityTrustProvider
        if let cursorCategoryProvider {
            self.cursorCategoryProvider = cursorCategoryProvider
        } else {
            let defaultDetector = CursorDetector()
            self.cursorCategoryProvider = { defaultDetector.currentCursorCategory() }
        }
        self.cgTapInstallerOverride = nil
        self.nsMonitorInstallerOverride = nil
    }

    internal init(
        preferNSEventMonitor: Bool = true,
        accessibilityTrustProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        cursorCategoryProvider: (@MainActor @Sendable () -> CursorCategory)? = nil,
        cgTapInstaller: (@Sendable (@escaping @Sendable (RawInputEvent) -> Void) -> Bool)? = nil,
        nsMonitorInstaller: (@MainActor @Sendable (@escaping @Sendable (RawInputEvent) -> Void) -> Bool)? = nil
    ) {
        self.preferNSEventMonitor = preferNSEventMonitor
        self.accessibilityTrustProvider = accessibilityTrustProvider
        if let cursorCategoryProvider {
            self.cursorCategoryProvider = cursorCategoryProvider
        } else {
            let defaultDetector = CursorDetector()
            self.cursorCategoryProvider = { defaultDetector.currentCursorCategory() }
        }
        self.cgTapInstallerOverride = cgTapInstaller
        self.nsMonitorInstallerOverride = nsMonitorInstaller
    }

    public func start(
        onRawEvent: @escaping @Sendable (RawInputEvent) -> Void,
        onDirectTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) async throws {
        _ = onDirectTrigger
        await stop()

        func tryInstallNSMonitor() async -> Bool {
            let nsInstalled: Bool
            let nsPrivileged: Bool
            if let nsMonitorInstallerOverride {
                nsInstalled = await nsMonitorInstallerOverride(onRawEvent)
                nsPrivileged = nsInstalled && accessibilityTrustProvider()
            } else {
                let result = await startNSEventFallback(onRawEvent: onRawEvent)
                nsInstalled = result.installed
                nsPrivileged = result.privileged
            }
            guard nsInstalled else { return false }
            stateLock.withLock {
                captureMode = .nsEventMonitor
                privilegedCapture = nsPrivileged
            }
            return true
        }

        func tryInstallCGEventTap() -> Bool {
            let cgInstalled = cgTapInstallerOverride?(onRawEvent) ?? startCGEventTap(onRawEvent: onRawEvent)
            guard cgInstalled else { return false }
            stateLock.withLock {
                captureMode = .cgEventTap
                privilegedCapture = true
            }
            return true
        }

        if preferNSEventMonitor {
            if await tryInstallNSMonitor() {
                return
            }
            if tryInstallCGEventTap() {
                return
            }
        } else {
            if tryInstallCGEventTap() {
                return
            }
            if await tryInstallNSMonitor() {
                return
            }
        }

        stateLock.withLock {
            captureMode = .unavailable
            privilegedCapture = false
        }
        throw EventMonitorBackendError.inProcessCaptureUnavailable
    }

    public func stop() async {
        let (box, loop) = stateLock.withLock { () -> (TapBox?, CFRunLoop?) in
            let b = tapBox
            let l = runLoop
            tapBox = nil
            runLoop = nil
            runLoopThread = nil
            captureMode = .unavailable
            privilegedCapture = false
            return (b, l)
        }

        box?.invalidateAll()
        if let loop {
            CFRunLoopStop(loop)
        }

        await removeNSMonitorsOnMainActor()
    }

    private func startCGEventTap(onRawEvent: @escaping @Sendable (RawInputEvent) -> Void) -> Bool {
        let fullMask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.scrollWheel.rawValue)
        let mouseOnlyMask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
            | (1 << CGEventType.scrollWheel.rawValue)

        let box = TapBox(
            onEvent: onRawEvent,
            cursorCategoryProvider: cursorCategoryProvider,
            addressBarEnabledProvider: { [runtimeAddressBarEnabled] in
                runtimeAddressBarEnabled.withLock { $0 }
            },
            onPhysicalMouseDown: { [physicalButtonHandlers] in
                let cb = physicalButtonHandlers.withLock { $0.onDown }
                cb?()
            },
            onPhysicalMouseRelease: { [physicalButtonHandlers] in
                let cb = physicalButtonHandlers.withLock { $0.onRelease }
                cb?()
            }
        )
        let userInfo = Unmanaged.passUnretained(box).toOpaque()
        let callback: CGEventTapCallBack = { _, type, cgEvent, userInfo -> Unmanaged<CGEvent>? in
            guard let userInfo else { return Unmanaged.passUnretained(cgEvent) }
            let context = Unmanaged<TapBox>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                context.handleTapDisabled(type: type)
                return Unmanaged.passUnretained(cgEvent)
            }

            // Keep tap callback lock/IPC-free; resolve AppKit coords, window bounds, and AX off-thread.
            let captured = CapturedCGEvent(
                type: type,
                quartzLocation: cgEvent.location,
                flags: cgEvent.flags,
                clickCount: Int(cgEvent.getIntegerValueField(.mouseEventClickState)),
                timestamp: Date().timeIntervalSince1970
            )
            context.enqueueCGEvent(captured)
            return Unmanaged.passUnretained(cgEvent)
        }

        // Only install passive `.listenOnly` taps when ListenEvent access is actually granted.
        // Never use blocking `.defaultTap` in `WindowServer`, so revoking TCC never wedges input.
        let candidates = Self.eventTapCandidates(
            hasListenEventAccess: CGPreflightListenEventAccess(),
            isAccessibilityTrusted: AXIsProcessTrusted(),
            fullMask: fullMask,
            mouseOnlyMask: mouseOnlyMask
        )

        var createdTap: CFMachPort?
        for candidate in candidates {
            if let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .tailAppendEventTap,
                options: candidate.options,
                eventsOfInterest: candidate.mask,
                callback: callback,
                userInfo: userInfo
            ) {
                createdTap = tap
                break
            }
        }
        guard let tap = createdTap else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        box.setTap(tap, source: source)
        let readySemaphore = DispatchSemaphore(value: 0)

        let thread = Thread { [weak self, box] in
            let currentLoop = CFRunLoopGetCurrent()
            box.attachToCurrentRunLoop(currentLoop)
            self?.stateLock.withLock {
                self?.runLoop = currentLoop
            }
            readySemaphore.signal()
            CFRunLoopRun()
        }
        thread.name = "com.bobclip.event-tap"
        stateLock.withLock {
            self.tapBox = box
            self.runLoopThread = thread
        }
        thread.start()
        readySemaphore.wait()
        return true
    }

    @MainActor
    private func startNSEventFallback(onRawEvent: @escaping @Sendable (RawInputEvent) -> Void) -> (installed: Bool, privileged: Bool) {
        let fullMask: NSEvent.EventTypeMask = [
            .leftMouseDown,
            .leftMouseDragged,
            .leftMouseUp,
            .rightMouseDown,
            .otherMouseDown,
            .keyDown,
            .flagsChanged,
            .scrollWheel
        ]
        let mouseOnlyMask: NSEvent.EventTypeMask = [
            .leftMouseDown,
            .leftMouseDragged,
            .leftMouseUp,
            .rightMouseDown,
            .otherMouseDown,
            .scrollWheel
        ]

        let queue = fallbackDispatchQueue
        let cursorProvider = cursorCategoryProvider
        let addressBarEnabledLock = runtimeAddressBarEnabled
        let buttonHandlersLock = physicalButtonHandlers
        let dragSampleState = OSAllocatedUnfairLock(initialState: DragCursorSampleState())
        let sampleCursorOnMainIfPossible: @Sendable () -> CursorCategory? = {
            guard Thread.isMainThread else { return nil }
            return MainActor.assumeIsolated {
                cursorProvider()
            }
        }
        let handler: (NSEvent) -> Void = { event in
            let eventType = event.type
            let appKitPoint = ScreenPoint(NSEvent.mouseLocation)
            let flags = event.modifierFlags
            let clickCount = Self.safeClickCount(for: event)
            let timestamp = Date().timeIntervalSince1970
            let needsFrontmost = (eventType == .leftMouseDown || eventType == .leftMouseUp)
            let frontmost = needsFrontmost ? NSWorkspace.shared.frontmostApplication : nil
            let bundleId = frontmost?.bundleIdentifier
            let pid = frontmost?.processIdentifier

            let sampledCursor: CursorCategory?
            var capturedDownAppKitLocation: ScreenPoint?
            switch eventType {
            case .leftMouseDown:
                let onDown = buttonHandlersLock.withLock { $0.onDown }
                onDown?()
                let current = sampleCursorOnMainIfPossible()
                dragSampleState.withLock { state in
                    state.sawIBeam = (current == .iBeam)
                    state.lastSampleTimestamp = timestamp
                    state.activeDownTimestamp = timestamp
                    state.activeDownAppKitLocation = appKitPoint
                }
                sampledCursor = current
            case .leftMouseDragged:
                let shouldSample = dragSampleState.withLock { state -> Bool in
                    guard !state.sawIBeam, timestamp - state.lastSampleTimestamp >= 0.04 else {
                        return false
                    }
                    state.lastSampleTimestamp = timestamp
                    return true
                }
                if shouldSample, let current = sampleCursorOnMainIfPossible() {
                    if current == .iBeam {
                        dragSampleState.withLock { $0.sawIBeam = true }
                    }
                    sampledCursor = current
                } else {
                    sampledCursor = nil
                }
            case .leftMouseUp:
                let onRelease = buttonHandlersLock.withLock { $0.onRelease }
                onRelease?()
                capturedDownAppKitLocation = dragSampleState.withLock { state -> ScreenPoint? in
                    let downLoc = state.activeDownAppKitLocation
                    state.sawIBeam = false
                    state.lastSampleTimestamp = 0
                    state.activeDownTimestamp = nil
                    state.activeDownAppKitLocation = nil
                    return downLoc
                }
                sampledCursor = nil
            default:
                sampledCursor = nil
            }

            let downAppKitLocation = capturedDownAppKitLocation
            let addressBarEnabled = addressBarEnabledLock.withLock { $0 }
            queue.async {
                if let mapped = Self.buildRawEventFromAppKit(
                    type: eventType,
                    location: appKitPoint,
                    downLocation: downAppKitLocation,
                    modifiers: Self.mapNSFlags(flags),
                    clickCount: clickCount,
                    timestamp: timestamp,
                    bundleIdentifier: bundleId,
                    processIdentifier: pid,
                    cursorCategory: sampledCursor,
                    addressBarEnabled: addressBarEnabled
                ) {
                    onRawEvent(mapped)
                }
            }
        }

        // Only request full keyboard+mouse NSEvent monitoring when live Accessibility trust is active
        // (never relying on cached `CGPreflightListenEventAccess()` which remains true after revocation,
        // and never triggering an unwanted TCC prompt when mocked without OS trust).
        let hasFullPermission = accessibilityTrustProvider() && AXIsProcessTrusted()
        if hasFullPermission, let fullMonitor = NSEvent.addGlobalMonitorForEvents(matching: fullMask, handler: handler) {
            stateLock.withLock {
                nsMonitors.append(fullMonitor)
            }
            return (true, true)
        }
        if let mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseOnlyMask, handler: handler) {
            stateLock.withLock {
                nsMonitors.append(mouseMonitor)
            }
            return (true, false)
        }
        return (false, false)
    }

    /// Orders `CGEvent.tapCreate` candidates using ONLY non-blocking passive `.listenOnly` taps
    /// when BOTH `hasListenEventAccess` AND `isAccessibilityTrusted` are `true`. Never uses blocking
    /// `.defaultTap`, and refuses to install when Accessibility trust is revoked.
    internal static func eventTapCandidates(
        hasListenEventAccess: Bool,
        isAccessibilityTrusted: Bool,
        fullMask: CGEventMask,
        mouseOnlyMask: CGEventMask
    ) -> [(options: CGEventTapOptions, mask: CGEventMask)] {
        guard hasListenEventAccess && isAccessibilityTrusted else { return [] }
        return [
            (.listenOnly, fullMask),
            (.listenOnly, mouseOnlyMask)
        ]
    }

    /// Resolves the target application `(bundleIdentifier, pid)` for a mouse click, preferring
    /// the topmost visible window directly under the cursor when `NSWorkspace.frontmostApplication`
    /// has not yet switched (e.g., clicking out of BobClip or another app directly into Chrome).
    internal static func resolveTargetApplication(
        frontmostBundleID: String?,
        frontmostPID: Int32?,
        windowUnderPointOwnerPID: Int32?,
        windowUnderPointBundleID: String?,
        windowContainsPoint: Bool
    ) -> (bundleIdentifier: String?, processIdentifier: Int32?) {
        if windowContainsPoint,
           let windowPID = windowUnderPointOwnerPID,
           let windowBundle = windowUnderPointBundleID,
           !windowBundle.isEmpty,
           windowBundle.caseInsensitiveCompare(AppInfo.bundleIdentifier) != .orderedSame {
            if frontmostPID != windowPID || frontmostBundleID == nil {
                return (windowBundle, windowPID)
            }
        }
        return (frontmostBundleID, frontmostPID)
    }

    /// Safely reads `NSEvent.clickCount` only for mouse button/drag events; accessing `.clickCount`
    /// on `.scrollWheel`, `.keyDown`, or `.flagsChanged` raises `NSInternalInconsistencyException` in AppKit.
    internal static func safeClickCount(for event: NSEvent) -> Int {
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged,
             .rightMouseDown, .rightMouseUp, .rightMouseDragged,
             .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            return max(1, event.clickCount)
        default:
            return 1
        }
    }

    @MainActor
    private func removeNSMonitorsOnMainActor() {
        let monitors = stateLock.withLock {
            let copy = nsMonitors
            nsMonitors.removeAll()
            return copy
        }
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
    }

    private static func buildRawEvent(
        from captured: CapturedCGEvent,
        downQuartzLocation: CGPoint? = nil,
        addressBarEnabled: Bool = true
    ) -> RawInputEvent? {
        let location = ScreenCoordinateConverter.quartzToAppKit(point: captured.quartzLocation)
        let modifiers = mapCGFlags(captured.flags)
        let clickCount = max(1, captured.clickCount)
        let now = captured.timestamp

        switch captured.type {
        case .leftMouseDown, .leftMouseUp:
            let frontmost = NSWorkspace.shared.frontmostApplication
            let frontBundleId = frontmost?.bundleIdentifier
            let frontPID = frontmost?.processIdentifier
            let windowInfo = windowInfoNear(appKitPoint: location, preferredPID: frontPID)
            let windowOwnerBundle = windowInfo.flatMap { NSRunningApplication(processIdentifier: $0.ownerPID)?.bundleIdentifier }
            let target = resolveTargetApplication(
                frontmostBundleID: frontBundleId,
                frontmostPID: frontPID,
                windowUnderPointOwnerPID: windowInfo?.ownerPID,
                windowUnderPointBundleID: windowOwnerBundle,
                windowContainsPoint: windowInfo?.containsPoint ?? false
            )

            if captured.type == .leftMouseDown {
                return .mouseDown(
                    location: location,
                    timestamp: now,
                    clickCount: clickCount,
                    modifiers: modifiers,
                    bundleIdentifier: target.bundleIdentifier,
                    windowBounds: windowInfo?.bounds,
                    isAddressBarFocused: false,
                    windowNumber: windowInfo?.windowNumber
                )
            } else {
                let withinStationaryTolerance = downQuartzLocation.map { down in
                    hypot(captured.quartzLocation.x - down.x, captured.quartzLocation.y - down.y)
                        <= AddressBarClickPolicy.maximumStationaryMovement
                } ?? true
                let isAddressBar = (addressBarEnabled && clickCount == 1 && withinStationaryTolerance)
                    ? isAddressBarFocused(
                        forPID: target.processIdentifier,
                        bundleIdentifier: target.bundleIdentifier,
                        quartzClickLocation: captured.quartzLocation,
                        quartzDownLocation: downQuartzLocation
                    )
                    : false
                return .mouseUp(
                    location: location,
                    timestamp: now,
                    clickCount: clickCount,
                    modifiers: modifiers,
                    bundleIdentifier: target.bundleIdentifier,
                    windowBounds: windowInfo?.bounds,
                    isAddressBarFocused: isAddressBar,
                    windowNumber: windowInfo?.windowNumber
                )
            }

        case .leftMouseDragged:
            return .mouseDragged(
                location: location,
                timestamp: now,
                modifiers: modifiers,
                windowBounds: nil
            )
        case .rightMouseDown:
            return .rightMouseDown(timestamp: now)
        case .otherMouseDown:
            return .otherMouseDown(timestamp: now)
        case .keyDown:
            return .keyDown(timestamp: now, modifiers: modifiers)
        case .flagsChanged:
            return .flagsChanged(timestamp: now, modifiers: modifiers)
        case .scrollWheel:
            return .scrollWheel(timestamp: now)
        default:
            return nil
        }
    }

    private static func buildRawEventFromAppKit(
        type: NSEvent.EventType,
        location: ScreenPoint,
        downLocation: ScreenPoint? = nil,
        modifiers: ModifierFlags,
        clickCount: Int,
        timestamp: TimeInterval,
        bundleIdentifier: String?,
        processIdentifier: Int32?,
        cursorCategory: CursorCategory? = nil,
        addressBarEnabled: Bool = true
    ) -> RawInputEvent? {
        switch type {
        case .leftMouseDown:
            let windowInfo = windowInfoNear(appKitPoint: location, preferredPID: processIdentifier)
            let windowOwnerBundle = windowInfo.flatMap { NSRunningApplication(processIdentifier: $0.ownerPID)?.bundleIdentifier }
            let target = resolveTargetApplication(
                frontmostBundleID: bundleIdentifier,
                frontmostPID: processIdentifier,
                windowUnderPointOwnerPID: windowInfo?.ownerPID,
                windowUnderPointBundleID: windowOwnerBundle,
                windowContainsPoint: windowInfo?.containsPoint ?? false
            )
            return .mouseDown(
                location: location,
                timestamp: timestamp,
                clickCount: clickCount,
                modifiers: modifiers,
                bundleIdentifier: target.bundleIdentifier,
                windowBounds: windowInfo?.bounds,
                isAddressBarFocused: false,
                windowNumber: windowInfo?.windowNumber,
                cursorCategory: cursorCategory
            )
        case .leftMouseDragged:
            return .mouseDragged(
                location: location,
                timestamp: timestamp,
                modifiers: modifiers,
                windowBounds: nil,
                cursorCategory: cursorCategory
            )
        case .leftMouseUp:
            let windowInfo = windowInfoNear(appKitPoint: location, preferredPID: processIdentifier)
            let windowOwnerBundle = windowInfo.flatMap { NSRunningApplication(processIdentifier: $0.ownerPID)?.bundleIdentifier }
            let target = resolveTargetApplication(
                frontmostBundleID: bundleIdentifier,
                frontmostPID: processIdentifier,
                windowUnderPointOwnerPID: windowInfo?.ownerPID,
                windowUnderPointBundleID: windowOwnerBundle,
                windowContainsPoint: windowInfo?.containsPoint ?? false
            )
            let withinStationaryTolerance = downLocation.map { down in
                hypot(location.x - down.x, location.y - down.y)
                    <= AddressBarClickPolicy.maximumStationaryMovement
            } ?? true
            let isAddressBar = (addressBarEnabled && clickCount == 1 && withinStationaryTolerance)
                ? isAddressBarFocused(
                    forPID: target.processIdentifier,
                    bundleIdentifier: target.bundleIdentifier,
                    quartzClickLocation: ScreenCoordinateConverter.appKitToQuartz(point: location),
                    quartzDownLocation: downLocation.map { ScreenCoordinateConverter.appKitToQuartz(point: $0) }
                )
                : false
            return .mouseUp(
                location: location,
                timestamp: timestamp,
                clickCount: clickCount,
                modifiers: modifiers,
                bundleIdentifier: target.bundleIdentifier,
                windowBounds: windowInfo?.bounds,
                isAddressBarFocused: isAddressBar,
                windowNumber: windowInfo?.windowNumber
            )
        case .rightMouseDown:
            return .rightMouseDown(timestamp: timestamp)
        case .otherMouseDown:
            return .otherMouseDown(timestamp: timestamp)
        case .keyDown:
            return .keyDown(timestamp: timestamp, modifiers: modifiers)
        case .flagsChanged:
            return .flagsChanged(timestamp: timestamp, modifiers: modifiers)
        case .scrollWheel:
            return .scrollWheel(timestamp: timestamp)
        default:
            return nil
        }
    }

    private static func windowInfoNear(
        appKitPoint point: ScreenPoint,
        preferredPID pid: Int32?
    ) -> (windowNumber: Int, bounds: ScreenRect, ownerPID: Int32, containsPoint: Bool)? {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        let primaryHeight = ScreenCoordinateConverter.primaryScreenHeight()
        var preferredFallback: (Int, ScreenRect, Int32, Bool)?

        // `CGWindowListCopyWindowInfo` returns windows in front-to-back Z-order, so the first
        // visible layer-0 window containing `point` is the topmost window actually clicked.
        for info in windowList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let windowNumber = info[kCGWindowNumber as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let quartzRect = CGRect(dictionaryRepresentation: boundsDict),
                  quartzRect.width >= 32,
                  quartzRect.height >= 32 else {
                continue
            }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0.01 {
                continue
            }

            let appKitRect = ScreenCoordinateConverter.quartzToAppKit(
                rect: quartzRect,
                primaryScreenHeight: primaryHeight
            )
            if appKitRect.cgRect.contains(point.cgPoint) {
                return (windowNumber, appKitRect, ownerPID, true)
            }
            if let pid, ownerPID == pid, preferredFallback == nil {
                preferredFallback = (windowNumber, appKitRect, ownerPID, false)
            }
        }

        return preferredFallback
    }

    /// Pure geometric and role gate determining whether a single-click at `quartzClickLocation`
    /// (and optional `quartzDownLocation`) genuinely targeted a focused browser address bar.
    ///
    /// Prevents false `.addressBar` triggers when clicking browser chrome outside the address bar
    /// that either auto-focuses the address bar (e.g. Chrome's `+` New Tab button) or leaves an
    /// already-focused address bar focused (e.g. tabs, toolbar buttons, inline site-info/bookmark buttons,
    /// or `AXGroup`/`AXStaticText` children inside blocked buttons/tabs).
    internal static func isAddressBarClickTargetValid(
        quartzClickLocation: CGPoint,
        quartzDownLocation: CGPoint? = nil,
        addressBarQuartzFrame: CGRect?,
        directHitRole: String?,
        ancestorRolesBeforeBoundary: [String] = [],
        overlaysTabGroupSibling: Bool = false,
        effectiveDownBlockedRole: String? = nil,
        hitMatchesOrDescendsFromAddressBar: Bool
    ) -> Bool {
        let effectiveClickBlockedRole = AddressBarClickPolicy.resolveEffectiveBlockedHitRole(
            directRole: directHitRole,
            ancestorRolesBeforeBoundary: ancestorRolesBeforeBoundary,
            overlaysTabGroupSibling: overlaysTabGroupSibling
        )
        return AddressBarClickPolicy.isClickTargetValid(
            quartzClickLocation: quartzClickLocation,
            quartzDownLocation: quartzDownLocation,
            addressBarQuartzFrame: addressBarQuartzFrame,
            effectiveClickBlockedRole: effectiveClickBlockedRole,
            effectiveDownBlockedRole: effectiveDownBlockedRole,
            hitMatchesOrDescendsFromAddressBar: hitMatchesOrDescendsFromAddressBar
        )
    }

    internal static func isAddressBarFocused(
        forPID pid: Int32?,
        bundleIdentifier: String?,
        quartzClickLocation: CGPoint,
        quartzDownLocation: CGPoint? = nil
    ) -> Bool {
        guard let pid,
              BuiltInPolicyCatalog.isKnownBrowser(bundleIdentifier: bundleIdentifier),
              AXIsProcessTrusted() else {
            return false
        }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.08)

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, "AXFocusedUIElement" as CFString, &focusedRef) == .success,
              let ref = focusedRef,
              CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return false
        }
        let focused = unsafeDowncast(ref, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(focused, 0.08)

        let role = copyAXString(focused, attribute: "AXRole")
        guard AddressBarClickPolicy.isAddressBarElement(
            role: role,
            identifier: copyAXString(focused, attribute: "AXIdentifier"),
            description: copyAXString(focused, attribute: "AXDescription"),
            title: copyAXString(focused, attribute: "AXTitle")
        ) else {
            return false
        }

        let addressBarQuartzFrame = copyAXQuartzRect(focused)
        if let frame = addressBarQuartzFrame, frame.width > 0, frame.height > 0 {
            let hitBounds = frame.insetBy(
                dx: -CGFloat(AddressBarClickPolicy.pillHorizontalPadding),
                dy: -CGFloat(AddressBarClickPolicy.pillVerticalPadding)
            )
            guard hitBounds.contains(quartzClickLocation) else {
                return false
            }
            if let down = quartzDownLocation, !hitBounds.contains(down) {
                return false
            }
        }

        let clickInspection = inspectHitElement(
            appElement: appElement,
            focusedAddressBar: focused,
            quartzPoint: quartzClickLocation
        )

        var effectiveDownBlockedRole: String?
        if let down = quartzDownLocation,
           hypot(quartzClickLocation.x - down.x, quartzClickLocation.y - down.y) >= 1.0 {
            let downInspection = inspectHitElement(
                appElement: appElement,
                focusedAddressBar: focused,
                quartzPoint: down
            )
            effectiveDownBlockedRole = AddressBarClickPolicy.resolveEffectiveBlockedHitRole(
                directRole: downInspection.directRole,
                ancestorRolesBeforeBoundary: downInspection.ancestorRolesBeforeBoundary,
                overlaysTabGroupSibling: downInspection.overlaysTabGroupSibling
            )
        }

        return isAddressBarClickTargetValid(
            quartzClickLocation: quartzClickLocation,
            quartzDownLocation: quartzDownLocation,
            addressBarQuartzFrame: addressBarQuartzFrame,
            directHitRole: clickInspection.directRole,
            ancestorRolesBeforeBoundary: clickInspection.ancestorRolesBeforeBoundary,
            overlaysTabGroupSibling: clickInspection.overlaysTabGroupSibling,
            effectiveDownBlockedRole: effectiveDownBlockedRole,
            hitMatchesOrDescendsFromAddressBar: clickInspection.matchesOrDescendsFromFocused
        )
    }

    private static func inspectHitElement(
        appElement: AXUIElement,
        focusedAddressBar: AXUIElement,
        quartzPoint: CGPoint
    ) -> (
        directRole: String?,
        ancestorRolesBeforeBoundary: [String],
        overlaysTabGroupSibling: Bool,
        matchesOrDescendsFromFocused: Bool
    ) {
        var hitRef: AXUIElement?
        guard AXUIElementCopyElementAtPosition(
            appElement,
            Float(quartzPoint.x),
            Float(quartzPoint.y),
            &hitRef
        ) == .success, let hit = hitRef else {
            return (nil, [], false, false)
        }
        AXUIElementSetMessagingTimeout(hit, 0.05)
        let directRole = copyAXString(hit, attribute: "AXRole")
        let matchesFocusedDirectly = CFEqual(hit, focusedAddressBar)
        if let directRole, AddressBarClickPolicy.blockedAXRoles.contains(directRole) {
            return (directRole, [], false, matchesFocusedDirectly)
        }
        if matchesFocusedDirectly || AddressBarClickPolicy.isAncestorTraversalBoundaryRole(directRole) {
            return (directRole, [], false, matchesFocusedDirectly)
        }

        var ancestorRoles: [String] = []
        var overlaysTabGroupSibling = false
        var matchesFocused = false
        var hitBoundary = false
        var current = hit

        for hop in 0..<8 {
            var parentRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, "AXParent" as CFString, &parentRef) == .success,
                  let pRef = parentRef,
                  CFGetTypeID(pRef) == AXUIElementGetTypeID() else {
                break
            }
            let parent = unsafeDowncast(pRef, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(parent, 0.05)
            if CFEqual(parent, focusedAddressBar) {
                matchesFocused = true
                break
            }
            let parentRole = copyAXString(parent, attribute: "AXRole")
            if hop == 0,
               directRole == "AXGroup",
               parentRole == "AXGroup",
               copyAXChildren(hit).isEmpty {
                for sibling in copyAXChildren(parent).prefix(8) where !CFEqual(sibling, hit) {
                    AXUIElementSetMessagingTimeout(sibling, 0.05)
                    if copyAXString(sibling, attribute: "AXRole") == "AXTabGroup",
                       let tabGroupRect = copyAXQuartzRect(sibling),
                       tabGroupRect.insetBy(dx: -2.0, dy: -2.0).contains(quartzPoint) {
                        overlaysTabGroupSibling = true
                        break
                    }
                }
                if overlaysTabGroupSibling {
                    break
                }
            }
            if !hitBoundary, let parentRole {
                if AddressBarClickPolicy.interactiveBlockedAncestorRoles.contains(parentRole) {
                    ancestorRoles.append(parentRole)
                    hitBoundary = true
                } else if AddressBarClickPolicy.isAncestorTraversalBoundaryRole(parentRole) {
                    hitBoundary = true
                }
            }
            if hitBoundary && matchesFocused {
                break
            }
            if parentRole == "AXWindow" || parentRole == "AXApplication" {
                break
            }
            current = parent
        }

        return (directRole, ancestorRoles, overlaysTabGroupSibling, matchesFocused)
    }

    private static func copyAXChildren(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXChildren" as CFString, &value) == .success,
              let children = value as? [AXUIElement] else {
            return []
        }
        return children
    }

    private static func copyAXQuartzRect(_ element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXPosition" as CFString, &posRef) == .success,
              let pRef = posRef,
              CFGetTypeID(pRef) == AXValueGetTypeID(),
              AXUIElementCopyAttributeValue(element, "AXSize" as CFString, &sizeRef) == .success,
              let sRef = sizeRef,
              CFGetTypeID(sRef) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(pRef, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(sRef, to: AXValue.self), .cgSize, &size),
              point.x.isFinite, point.y.isFinite,
              size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }

    private static func copyAXString(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func mapCGFlags(_ flags: CGEventFlags) -> ModifierFlags {
        var result: ModifierFlags = []
        if flags.contains(.maskShift) { result.insert(.shift) }
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskCommand) { result.insert(.command) }
        if flags.contains(.maskAlphaShift) { result.insert(.capsLock) }
        if flags.contains(.maskSecondaryFn) { result.insert(.function) }
        return result
    }

    private static func mapNSFlags(_ flags: NSEvent.ModifierFlags) -> ModifierFlags {
        var result: ModifierFlags = []
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.capsLock) { result.insert(.capsLock) }
        if flags.contains(.function) { result.insert(.function) }
        return result
    }
}

/// Top-level `EventMonitoring` service coordinating either the out-of-process `BobClipEventMonitor`
/// helper or the in-process `CGEvent`/`NSEvent` monitor, plus gesture detection, hold timers,
/// and synthetic trigger injection for manual hotkey / AppleScript `appear` / URL scheme triggers.
public final class EventMonitorService: EventMonitoring, @unchecked Sendable {
    private struct StreamState {
        var isRunning = false
        var isStarting = false
        var isFailingOver = false
        var sessionID = UUID()
        var backendKind: EventMonitorBackendKind = .stopped
        var activeBackend: (any InputEventBackend)?
        var holdTasks: [UInt64: Task<Void, Never>] = [:]
        var failoverTask: Task<Void, Never>?
    }

    public static let defaultMultiClickCoalesceDelay: TimeInterval = 0.22

    public let gestureDetector: SelectionGestureDetector
    public let events: AsyncStream<SelectionTriggerEvent>

    private let streamState: OSAllocatedUnfairLock<StreamState>
    private let streamContinuation: AsyncStream<SelectionTriggerEvent>.Continuation
    private let useOutOfProcessProvider: @Sendable () -> Bool
    private let outOfProcessBackendFactory: @Sendable () -> any InputEventBackend
    private let inProcessBackendFactory: @Sendable () -> any InputEventBackend
    private let stabilizationDelayProvider: @Sendable () -> TimeInterval
    private let multiClickCoalesceDelayProvider: @Sendable () -> TimeInterval
    private let postDragDelayLock = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)
    private let pendingMultiClickLock = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    public init(
        gestureDetector: SelectionGestureDetector = SelectionGestureDetector(),
        useOutOfProcessProvider: @escaping @Sendable () -> Bool = { DefaultsStore.shared.useOutOfProcessEventMonitor },
        outOfProcessBackendFactory: @escaping @Sendable () -> any InputEventBackend = { OutOfProcessEventMonitorBackend() },
        inProcessBackendFactory: @escaping @Sendable () -> any InputEventBackend = { InProcessEventMonitorBackend() },
        stabilizationDelayProvider: @escaping @Sendable () -> TimeInterval = { 0.0 },
        multiClickCoalesceDelayProvider: @escaping @Sendable () -> TimeInterval = { EventMonitorService.defaultMultiClickCoalesceDelay }
    ) {
        self.gestureDetector = gestureDetector
        self.useOutOfProcessProvider = useOutOfProcessProvider
        self.outOfProcessBackendFactory = outOfProcessBackendFactory
        self.inProcessBackendFactory = inProcessBackendFactory
        self.stabilizationDelayProvider = stabilizationDelayProvider
        self.multiClickCoalesceDelayProvider = multiClickCoalesceDelayProvider

        let (stream, continuation) = AsyncStream.makeStream(of: SelectionTriggerEvent.self)
        self.events = stream
        self.streamContinuation = continuation
        self.streamState = OSAllocatedUnfairLock(initialState: StreamState())
    }

    /// Initializes `EventMonitorService` bound directly to a `DefaultsStore` instance so runtime
    /// reads and out-of-process helper settings respect custom stores as well as `DefaultsStore.shared`.
    public convenience init(
        defaultsStore: DefaultsStore,
        inProcessBackendFactory: @escaping @Sendable () -> any InputEventBackend = { InProcessEventMonitorBackend() },
        stabilizationDelayProvider: @escaping @Sendable () -> TimeInterval = { 0.0 },
        multiClickCoalesceDelayProvider: @escaping @Sendable () -> TimeInterval = { EventMonitorService.defaultMultiClickCoalesceDelay }
    ) {
        self.init(
            gestureDetector: SelectionGestureDetector(configurationProvider: {
                SelectionGestureDetector.Configuration(defaults: defaultsStore)
            }),
            useOutOfProcessProvider: { defaultsStore.useOutOfProcessEventMonitor },
            outOfProcessBackendFactory: { OutOfProcessEventMonitorBackend(defaultsStore: defaultsStore) },
            inProcessBackendFactory: inProcessBackendFactory,
            stabilizationDelayProvider: stabilizationDelayProvider,
            multiClickCoalesceDelayProvider: multiClickCoalesceDelayProvider
        )
    }

    deinit {
        streamContinuation.finish()
    }

    /// Dynamically updates gesture settings for both the in-process detector and any active
    /// out-of-process `BobClipEventMonitor` helper.
    public func updateConfiguration(_ configuration: SelectionGestureDetector.Configuration) async {
        gestureDetector.updateConfiguration(configuration)
        let backend = streamState.withLock { $0.activeBackend }
        await backend?.updateConfiguration(EventMonitorRuntimeConfiguration(gestureConfig: configuration))
    }

    /// Re-reads trigger/modifier settings from `defaultsStore` and pushes them to the active monitor.
    public func applyDefaults(_ defaultsStore: DefaultsStore) async {
        let config = SelectionGestureDetector.Configuration(defaults: defaultsStore)
        await updateConfiguration(config)
    }

    public var isRunning: Bool {
        get async {
            streamState.withLock { $0.isRunning }
        }
    }

    /// Returns whether the service is currently stopped, using the out-of-process helper, or running in-process.
    public var activeBackendKind: EventMonitorBackendKind {
        streamState.withLock { $0.backendKind }
    }

    /// Returns the active low-level capture mode (`.cgEventTap`, `.nsEventMonitor`, or `.unavailable`).
    public var activeCaptureMode: EventMonitorCaptureMode {
        streamState.withLock { $0.activeBackend?.activeCaptureMode ?? .unavailable }
    }

    /// Returns `true` when the active monitor holds full privileged keyboard/mouse access
    /// (`.cgEventTap` or a full-mask `NSEvent` monitor backed by Accessibility/Input Monitoring).
    public var hasPrivilegedEventAccess: Bool {
        streamState.withLock { $0.activeBackend?.hasPrivilegedEventAccess ?? false }
    }

    public func start() async throws {
        let sessionID = UUID()
        let shouldProceed = streamState.withLock { state -> Bool in
            if state.isRunning || state.isStarting {
                return false
            }
            state.isStarting = true
            state.isFailingOver = false
            state.sessionID = sessionID
            return true
        }
        if !shouldProceed { return }

        let preferOutOfProcess = useOutOfProcessProvider()
        let initialRuntimeConfig = EventMonitorRuntimeConfiguration(
            gestureConfig: gestureDetector.currentConfiguration()
        )
        let rawHandler: @Sendable (RawInputEvent) -> Void = { [weak self] raw in
            self?.handleRawInput(raw)
        }
        let directHandler: @Sendable (SelectionTriggerEvent) -> Void = { [weak self] event in
            self?.publish(event)
        }
        let configureInProcessIfApplicable: (any InputEventBackend) async -> Void = { [weak self] backend in
            if let inProcess = backend as? InProcessEventMonitorBackend {
                inProcess.setPhysicalButtonHandlers(
                    onDown: { [weak self] in
                        self?.gestureDetector.notePhysicalMouseDown()
                    },
                    onRelease: { [weak self] in
                        guard let self else { return }
                        if let cancelledGen = self.gestureDetector.notePhysicalMouseRelease() {
                            self.cancelHoldTask(generation: cancelledGen)
                        }
                    }
                )
            }
            await backend.updateConfiguration(initialRuntimeConfig)
        }

        let selectedBackend: any InputEventBackend
        let selectedKind: EventMonitorBackendKind
        do {
            if preferOutOfProcess {
                let helperBackend = outOfProcessBackendFactory()
                do {
                    try await helperBackend.start(onRawEvent: rawHandler, onDirectTrigger: directHandler)
                    selectedBackend = helperBackend
                    selectedKind = .outOfProcess
                } catch {
                    await helperBackend.stop()
                    let fallback = inProcessBackendFactory()
                    await configureInProcessIfApplicable(fallback)
                    try await fallback.start(onRawEvent: rawHandler, onDirectTrigger: directHandler)
                    selectedBackend = fallback
                    selectedKind = .inProcess
                }
            } else {
                let inProcess = inProcessBackendFactory()
                await configureInProcessIfApplicable(inProcess)
                try await inProcess.start(onRawEvent: rawHandler, onDirectTrigger: directHandler)
                selectedBackend = inProcess
                selectedKind = .inProcess
            }
        } catch {
            streamState.withLock { state in
                guard state.sessionID == sessionID else { return }
                state.isStarting = false
            }
            throw error
        }

        let installed = streamState.withLock { state -> Bool in
            guard state.sessionID == sessionID, state.isStarting else {
                return false
            }
            state.isStarting = false
            state.activeBackend = selectedBackend
            state.backendKind = selectedKind
            state.isRunning = true
            return true
        }
        guard installed else {
            await selectedBackend.stop()
            return
        }

        if selectedKind == .outOfProcess {
            selectedBackend.setDisconnectHandler { [weak self] in
                self?.scheduleOutOfProcessFailover(
                    sessionID: sessionID,
                    rawHandler: rawHandler,
                    directHandler: directHandler
                )
            }
        }
    }

    private func scheduleOutOfProcessFailover(
        sessionID: UUID,
        rawHandler: @escaping @Sendable (RawInputEvent) -> Void,
        directHandler: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) {
        let deadBackend: (any InputEventBackend)? = streamState.withLock { state in
            guard state.isRunning,
                  state.sessionID == sessionID,
                  state.backendKind == .outOfProcess,
                  !state.isFailingOver else {
                return nil
            }
            state.isFailingOver = true
            return state.activeBackend
        }
        guard let deadBackend else { return }

        let task = Task { [weak self] in
            guard let self else { return }
            deadBackend.setDisconnectHandler(nil)
            await deadBackend.stop()

            guard !Task.isCancelled else { return }
            let stillActiveSession = self.streamState.withLock { state in
                state.isRunning && state.sessionID == sessionID && state.backendKind == .outOfProcess
            }
            guard stillActiveSession else { return }

            let fallback = self.inProcessBackendFactory()
            if let inProcess = fallback as? InProcessEventMonitorBackend {
                inProcess.setPhysicalButtonHandlers(
                    onDown: { [weak self] in
                        self?.gestureDetector.notePhysicalMouseDown()
                    },
                    onRelease: { [weak self] in
                        guard let self else { return }
                        if let cancelledGen = self.gestureDetector.notePhysicalMouseRelease() {
                            self.cancelHoldTask(generation: cancelledGen)
                        }
                    }
                )
            }
            do {
                try await fallback.start(onRawEvent: rawHandler, onDirectTrigger: directHandler)
                let currentConfig = EventMonitorRuntimeConfiguration(
                    gestureConfig: self.gestureDetector.currentConfiguration()
                )
                await fallback.updateConfiguration(currentConfig)
                let installed: Bool = self.streamState.withLock { state in
                    guard !Task.isCancelled,
                          state.isRunning,
                          state.sessionID == sessionID,
                          state.backendKind == .outOfProcess else {
                        return false
                    }
                    state.activeBackend = fallback
                    state.backendKind = .inProcess
                    state.isFailingOver = false
                    state.failoverTask = nil
                    return true
                }
                if !installed {
                    await fallback.stop()
                }
            } catch {
                self.streamState.withLock { state in
                    guard state.sessionID == sessionID else { return }
                    state.activeBackend = nil
                    state.backendKind = .stopped
                    state.isRunning = false
                    state.isFailingOver = false
                    state.failoverTask = nil
                }
            }
        }

        streamState.withLock { state in
            guard state.isRunning, state.sessionID == sessionID else {
                task.cancel()
                return
            }
            state.failoverTask = task
        }
    }

    public func stop() async {
        let (backend, holdTasks, failoverTask) = streamState.withLock {
            state -> ((any InputEventBackend)?, [Task<Void, Never>], Task<Void, Never>?) in
            state.isRunning = false
            state.isStarting = false
            state.isFailingOver = false
            state.sessionID = UUID()
            state.backendKind = .stopped
            let backend = state.activeBackend
            state.activeBackend = nil
            let tasks = Array(state.holdTasks.values)
            state.holdTasks.removeAll()
            let failover = state.failoverTask
            state.failoverTask = nil
            return (backend, tasks, failover)
        }

        failoverTask?.cancel()
        backend?.setDisconnectHandler(nil)
        for task in holdTasks {
            task.cancel()
        }
        postDragDelayLock.withLock { task in
            task?.cancel()
            task = nil
        }
        pendingMultiClickLock.withLock { task in
            task?.cancel()
            task = nil
        }
        gestureDetector.reset()
        await backend?.stop()
    }

    /// Injects a raw input event directly (used by tests and custom input adapters).
    public func handleRawInput(_ rawEvent: RawInputEvent) {
        switch rawEvent {
        case .mouseDown:
            postDragDelayLock.withLock { task in
                task?.cancel()
                task = nil
            }
            pendingMultiClickLock.withLock { task in
                task?.cancel()
                task = nil
            }
        case .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel:
            pendingMultiClickLock.withLock { task in
                task?.cancel()
                task = nil
            }
        case .mouseDragged, .mouseUp, .flagsChanged, .cursorObserved:
            break
        }

        let output = gestureDetector.process(rawEvent)
        if let cancelledGen = output.cancelledHoldGeneration {
            cancelHoldTask(generation: cancelledGen)
        }
        if let pendingHold = output.scheduledHold {
            scheduleHoldTask(pendingHold)
        }
        if let trigger = output.trigger {
            let delay = stabilizationDelayProvider()
            if trigger.kind == .drag && delay > 0 {
                let task = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    self?.publish(trigger)
                }
                postDragDelayLock.withLock { existing in
                    existing?.cancel()
                    existing = task
                }
            } else if trigger.kind == .multiClick && trigger.clickCount == 2 {
                let coalesceDelay = multiClickCoalesceDelayProvider()
                if coalesceDelay > 0 {
                    let task = Task { [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64(coalesceDelay * 1_000_000_000))
                        guard !Task.isCancelled else { return }
                        self?.publish(trigger)
                    }
                    pendingMultiClickLock.withLock { existing in
                        existing?.cancel()
                        existing = task
                    }
                } else {
                    publish(trigger)
                }
            } else {
                pendingMultiClickLock.withLock { existing in
                    existing?.cancel()
                    existing = nil
                }
                publish(trigger)
            }
        }
    }

    /// Injects a synthetic selection trigger (e.g. global hotkey `.manual`, AppleScript `.appleScript`,
    /// or `bobclip://` `.urlScheme`).
    public func injectSyntheticTrigger(
        kind: TriggerKind = .manual,
        location: ScreenPoint = ScreenPoint(),
        selectionBounds: ScreenRect? = nil,
        modifiers: ModifierFlags = [],
        bundleIdentifier: String? = nil
    ) {
        let event = SelectionTriggerEvent(
            kind: kind,
            location: location,
            selectionBounds: selectionBounds,
            modifiers: modifiers,
            clickCount: 1,
            timestamp: Date(),
            bundleIdentifier: bundleIdentifier
        )
        publish(event)
    }

    private func publish(_ event: SelectionTriggerEvent) {
        streamContinuation.yield(event)
    }

    private func scheduleHoldTask(_ hold: PendingHoldTimer) {
        let delayNs = UInt64(max(0.01, hold.fireAfter) * 1_000_000_000)
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard let self, !Task.isCancelled else { return }
            self.removeHoldTask(generation: hold.generation)
            if let trigger = self.gestureDetector.evaluateHoldTimer(
                generation: hold.generation,
                timestamp: Date().timeIntervalSince1970
            ) {
                self.publish(trigger)
            }
        }
        streamState.withLock { state in
            state.holdTasks[hold.generation] = task
        }
    }

    private func cancelHoldTask(generation: UInt64) {
        let task = streamState.withLock { state in
            state.holdTasks.removeValue(forKey: generation)
        }
        task?.cancel()
    }

    private func removeHoldTask(generation: UInt64) {
        _ = streamState.withLock { state in
            state.holdTasks.removeValue(forKey: generation)
        }
    }
}
