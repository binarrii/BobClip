import BobClipCore
import Carbon.HIToolbox
import Foundation
import UISystem
import os

/// Registers and dispatches global keyboard shortcuts for `Appear` and `Popup Again`.
@MainActor
public final class HotKeyController {
    public enum HotKeyKind: UInt32, Sendable, CaseIterable {
        case appear = 1
        case popupAgain = 2
    }

    private struct CarbonState: @unchecked Sendable {
        var eventHandlerRef: EventHandlerRef?
        var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    }

    private struct PointerBox<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private let carbonState = OSAllocatedUnfairLock(initialState: CarbonState())
    private let logger: DebugConsoleLogger
    private let signature: OSType = 0x4243_484B // 'BCHK'

    public var onAppearHotKey: (@MainActor @Sendable () -> Void)?
    public var onPopupAgainHotKey: (@MainActor @Sendable () -> Void)?

    public private(set) var currentAppearShortcut: HotkeyShortcut?
    public private(set) var currentPopupAgainShortcut: HotkeyShortcut?

    public init(logger: DebugConsoleLogger = .shared) {
        self.logger = logger
        installEventHandlerIfNeeded()
    }

    deinit {
        let state = carbonState.withLock { state -> CarbonState in
            let copy = state
            state.hotKeyRefs.removeAll()
            state.eventHandlerRef = nil
            return copy
        }
        for ref in state.hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        if let handler = state.eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    public func configure(
        appear: HotkeyShortcut?,
        popupAgain: HotkeyShortcut?
    ) {
        register(hotkey: appear, kind: .appear)
        register(hotkey: popupAgain, kind: .popupAgain)
    }

    @discardableResult
    public func register(hotkey: HotkeyShortcut?, kind: HotKeyKind) -> Bool {
        unregister(kind: kind)

        switch kind {
        case .appear:
            currentAppearShortcut = hotkey
        case .popupAgain:
            currentPopupAgainShortcut = hotkey
        }

        guard let hotkey else {
            return true
        }

        installEventHandlerIfNeeded()

        let hotKeyID = EventHotKeyID(signature: signature, id: kind.rawValue)
        var hotKeyRef: EventHotKeyRef?
        let modifiers = Self.carbonModifiers(from: hotkey.modifiers)
        let status = RegisterEventHotKey(
            UInt32(hotkey.keyCode),
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard status == noErr, let hotKeyRef else {
            logger.log(
                level: .warning,
                category: "HotKey",
                message: "RegisterEventHotKey failed for \(kind) with OSStatus \(status)"
            )
            return false
        }

        let boxed = PointerBox(hotKeyRef)
        carbonState.withLock { $0.hotKeyRefs[kind.rawValue] = boxed.value }
        return true
    }

    public func unregister(kind: HotKeyKind) {
        let existing: PointerBox<EventHotKeyRef?> = carbonState.withLock {
            PointerBox($0.hotKeyRefs.removeValue(forKey: kind.rawValue))
        }
        if let ref = existing.value {
            UnregisterEventHotKey(ref)
        }
    }

    public func unregisterAll() {
        for kind in HotKeyKind.allCases {
            unregister(kind: kind)
        }
    }

    /// Triggers a hotkey action programmatically (used by Carbon callback and tests).
    public func dispatchHotKey(kind: HotKeyKind) {
        switch kind {
        case .appear:
            onAppearHotKey?()
        case .popupAgain:
            onPopupAgainHotKey?()
        }
    }

    public static func carbonModifiers(from flags: ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    private func installEventHandlerIfNeeded() {
        let alreadyInstalled = carbonState.withLock { $0.eventHandlerRef != nil }
        if alreadyInstalled { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var handlerRef: EventHandlerRef?
        let userData = Unmanaged.passUnretained(self).toOpaque()

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let paramStatus = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard paramStatus == noErr,
                      let kind = HotKeyKind(rawValue: hotKeyID.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                let controller = Unmanaged<HotKeyController>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    controller.dispatchHotKey(kind: kind)
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &handlerRef
        )

        if status == noErr, let handlerRef {
            let boxed = PointerBox(handlerRef)
            carbonState.withLock { $0.eventHandlerRef = boxed.value }
        } else {
            logger.log(
                level: .warning,
                category: "HotKey",
                message: "InstallEventHandler failed with OSStatus \(status)"
            )
        }
    }
}
