import AppKit
import ApplicationServices
import BobClipCore
import CoreGraphics
import Darwin
import Foundation
import os

// MARK: - Helper IPC Wire Format

private struct HelperRuntimeConfig: Codable, Sendable, Equatable {
    var holdTriggerDuration: TimeInterval = 0.35
    var dragEnabled: Bool = true
    var multiClickEnabled: Bool = true
    var shiftClickEnabled: Bool = true
    var holdEnabled: Bool = true
    var addressBarEnabled: Bool = true
    var requiredModifiers: ModifierFlags = []
}

private enum HelperCaptureMode: String, Codable, Sendable, Equatable {
    case cgEventTap
    case nsEventMonitor
    case unavailable
}

private enum HelperIPCMessage: Codable {
    case ready(pid: Int32, captureMode: HelperCaptureMode? = nil, isAccessibilityTrusted: Bool? = nil)
    case trigger(SelectionTriggerEvent)
    case config(HelperRuntimeConfig)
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

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(MessageType.self, forKey: .type)
        switch type {
        case .ready:
            self = .ready(
                pid: try container.decode(Int32.self, forKey: .pid),
                captureMode: try container.decodeIfPresent(HelperCaptureMode.self, forKey: .captureMode),
                isAccessibilityTrusted: try container.decodeIfPresent(Bool.self, forKey: .isAccessibilityTrusted)
            )
        case .trigger:
            self = .trigger(try container.decode(SelectionTriggerEvent.self, forKey: .event))
        case .config:
            self = .config(try container.decode(HelperRuntimeConfig.self, forKey: .config))
        case .ping:
            self = .ping(timestamp: try container.decodeIfPresent(TimeInterval.self, forKey: .timestamp) ?? 0)
        case .pong:
            self = .pong(timestamp: try container.decodeIfPresent(TimeInterval.self, forKey: .timestamp) ?? 0)
        case .shutdown:
            self = .shutdown
        }
    }

    func encode(to encoder: Encoder) throws {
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
}

private final class IPCTransport: @unchecked Sendable {
    private let writeLock = NSLock()
    private let socketFD: Int32?
    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    init(socketPath: String?) throws {
        if let socketPath {
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }

            var noSigPipe: Int32 = 1
            Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_un()
            addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
            addr.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(socketPath.utf8CString)
            guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
                Darwin.close(fd)
                throw POSIXError(.ENAMETOOLONG)
            }
            withUnsafeMutableBytes(of: &addr.sun_path) { rawPtr in
                rawPtr.copyBytes(from: bytes.map { UInt8(bitPattern: $0) })
            }

            let rc = withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard rc == 0 else {
                let err = POSIXErrorCode(rawValue: errno) ?? .ECONNREFUSED
                Darwin.close(fd)
                throw POSIXError(err)
            }
            self.socketFD = fd
        } else {
            self.socketFD = nil
        }
    }

    var inputFileDescriptor: Int32 {
        socketFD ?? STDIN_FILENO
    }

    func send(_ message: HelperIPCMessage) {
        guard var data = try? encoder.encode(message) else { return }
        data.append(0x0A)
        writeLock.withLock {
            let fd = socketFD ?? STDOUT_FILENO
            _ = data.withUnsafeBytes { ptr in
                guard let base = ptr.baseAddress else { return -1 }
                return Darwin.write(fd, base, data.count)
            }
        }
    }

    func close() {
        if let socketFD {
            Darwin.close(socketFD)
        }
    }
}

// MARK: - Self-Contained Coordinate & Gesture Tracker

private enum HelperCoordinateConverter {
    static func primaryScreenHeight() -> Double {
        Double(CGDisplayBounds(CGMainDisplayID()).height)
    }

    static func quartzToAppKit(point: CGPoint, primaryScreenHeight: Double = primaryScreenHeight()) -> ScreenPoint {
        ScreenPoint(x: Double(point.x), y: primaryScreenHeight - Double(point.y))
    }

    static func appKitToQuartz(point: ScreenPoint, primaryScreenHeight: Double = primaryScreenHeight()) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    static func quartzToAppKit(rect: CGRect, primaryScreenHeight: Double = primaryScreenHeight()) -> ScreenRect {
        ScreenRect(
            x: Double(rect.origin.x),
            y: primaryScreenHeight - (Double(rect.origin.y) + Double(rect.size.height)),
            width: Double(rect.size.width),
            height: Double(rect.size.height)
        )
    }
}

private enum HelperProbeSupport {
    private static let knownBrowsers: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview",
        "com.kagi.kagimacos", "com.kagi.kagimacos.rc",
        "com.google.chrome", "com.google.chrome.beta", "com.google.chrome.dev", "com.google.chrome.canary",
        "org.chromium.chromium", "org.chromium.thorium",
        "com.brave.browser", "com.brave.browser.beta", "com.brave.browser.nightly",
        "com.microsoft.edgemac", "com.microsoft.edgemac.beta", "com.microsoft.edgemac.dev", "com.microsoft.edgemac.canary",
        "com.vivaldi.vivaldi", "com.vivaldi.vivaldi.snapshot",
        "com.operasoftware.opera", "com.operasoftware.operanext", "com.operasoftware.operadeveloper",
        "com.operasoftware.operagx", "com.operasoftware.operaneon",
        "com.pushplaylabs.sidekick", "com.sigmaos.sigmaos.macos",
        "company.thebrowser.browser", "company.thebrowser.dia",
        "com.quark.desktop", "net.imput.helium", "ai.perplexity.comet", "com.openai.atlas", "org.ecosia.browser",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
        "app.zen-browser.zen", "io.github.zen-browser.zen",
        "com.duckduckgo.macos.browser"
    ]

    private static let knownBrowserPrefixes: [String] = [
        "com.google.chrome.app.",
        "com.brave.browser.app.",
        "com.microsoft.edgemac.app."
    ]

    static func windowInfoNear(
        appKitPoint point: ScreenPoint,
        preferredPID pid: Int32?
    ) -> (windowNumber: Int, bounds: ScreenRect, ownerPID: Int32, containsPoint: Bool)? {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        let primaryHeight = HelperCoordinateConverter.primaryScreenHeight()
        var preferredFallback: (Int, ScreenRect, Int32, Bool)?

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

            let appKitRect = HelperCoordinateConverter.quartzToAppKit(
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

    static func resolveTargetApplication(
        frontmostBundleID: String?,
        frontmostPID: Int32?,
        windowInfo: (windowNumber: Int, bounds: ScreenRect, ownerPID: Int32, containsPoint: Bool)?
    ) -> (bundleIdentifier: String?, processIdentifier: Int32?) {
        if let windowInfo,
           windowInfo.containsPoint,
           let windowBundle = NSRunningApplication(processIdentifier: windowInfo.ownerPID)?.bundleIdentifier,
           !windowBundle.isEmpty,
           windowBundle.caseInsensitiveCompare(AppInfo.bundleIdentifier) != .orderedSame {
            if frontmostPID != windowInfo.ownerPID || frontmostBundleID == nil {
                return (windowBundle, windowInfo.ownerPID)
            }
        }
        return (frontmostBundleID, frontmostPID)
    }

    static func isAddressBarFocused(
        forPID pid: Int32?,
        bundleIdentifier: String?,
        quartzClickLocation: CGPoint,
        quartzDownLocation: CGPoint? = nil
    ) -> Bool {
        guard let pid,
              let bundleIdentifier else {
            return false
        }
        let normalized = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isBrowser = knownBrowsers.contains(normalized)
            || knownBrowserPrefixes.contains { normalized.hasPrefix($0) }
        guard isBrowser, AXIsProcessTrusted() else {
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
        let effectiveClickBlockedRole = AddressBarClickPolicy.resolveEffectiveBlockedHitRole(
            directRole: clickInspection.directRole,
            ancestorRolesBeforeBoundary: clickInspection.ancestorRolesBeforeBoundary,
            overlaysTabGroupSibling: clickInspection.overlaysTabGroupSibling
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

        return AddressBarClickPolicy.isClickTargetValid(
            quartzClickLocation: quartzClickLocation,
            quartzDownLocation: quartzDownLocation,
            addressBarQuartzFrame: addressBarQuartzFrame,
            effectiveClickBlockedRole: effectiveClickBlockedRole,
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

    @MainActor
    private static var cachedSystemIBeamBitmaps: [Data]?

    @MainActor
    static func currentIBeamCursorCategory() -> CursorCategory? {
        guard let current = NSCursor.currentSystem else { return nil }
        if current === NSCursor.iBeam || current === NSCursor.iBeamCursorForVerticalLayout {
            return .iBeam
        }
        if current === NSCursor.arrow { return .arrow }
        if current === NSCursor.pointingHand { return .pointingHand }
        if current === NSCursor.crosshair { return .crosshair }
        if current === NSCursor.openHand { return .openHand }
        if current === NSCursor.closedHand { return .closedHand }
        if current === NSCursor.resizeLeft
            || current === NSCursor.resizeRight
            || current === NSCursor.resizeLeftRight
            || current === NSCursor.resizeUp
            || current === NSCursor.resizeDown
            || current === NSCursor.resizeUpDown {
            return .resize
        }

        if cachedSystemIBeamBitmaps == nil {
            cachedSystemIBeamBitmaps = [NSCursor.iBeam, NSCursor.iBeamCursorForVerticalLayout]
                .compactMap { renderCursorRGBA($0)?.rgba }
        }
        guard let rendered = renderCursorRGBA(current) else {
            return nil
        }
        if let knownIBeams = cachedSystemIBeamBitmaps, knownIBeams.contains(rendered.rgba) {
            return .iBeam
        }
        if looksLikeIBeam(
            rgba: rendered.rgba,
            width: rendered.width,
            height: rendered.height,
            hotSpot: rendered.hotSpot
        ) {
            return .iBeam
        }
        return nil
    }

    @MainActor
    private static func renderCursorRGBA(_ cursor: NSCursor) -> (rgba: Data, width: Int, height: Int, hotSpot: ScreenPoint)? {
        let image = cursor.image
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0, width <= 256, height <= 256 else { return nil }

        let bytesPerRow = width * 4
        var buffer = Data(count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let ok = buffer.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        let scaleX = image.size.width > 0 ? Double(width) / Double(image.size.width) : 1.0
        let scaleY = image.size.height > 0 ? Double(height) / Double(image.size.height) : 1.0
        let hotSpot = ScreenPoint(
            x: Double(cursor.hotSpot.x) * scaleX,
            y: Double(cursor.hotSpot.y) * scaleY
        )
        return (buffer, width, height, hotSpot)
    }

    private static func looksLikeIBeam(rgba: Data, width: Int, height: Int, hotSpot: ScreenPoint) -> Bool {
        guard width >= 6, height >= 8, rgba.count == width * height * 4 else { return false }
        var minX = width
        var maxX = -1
        var minY = height
        var maxY = -1
        rgba.withUnsafeBytes { buffer in
            let bytes = buffer.bindMemory(to: UInt8.self)
            for y in 0..<height {
                for x in 0..<width where bytes[(y * width + x) * 4 + 3] >= 40 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return false }
        let boxWidth = maxX - minX + 1
        let boxHeight = maxY - minY + 1
        guard boxHeight >= 8, boxHeight >= Int(Double(boxWidth) * 1.15) else { return false }

        let boxCenterX = Double(minX + maxX) / 2.0
        let boxCenterY = Double(minY + maxY) / 2.0
        guard abs(hotSpot.x - boxCenterX) <= max(3.0, Double(boxWidth) * 0.45),
              abs(hotSpot.y - boxCenterY) <= Double(boxHeight) * 0.45 else {
            return false
        }

        let midStartY = minY + boxHeight / 4
        let midEndY = maxY - boxHeight / 4
        guard midEndY >= midStartY else { return false }
        let maxAllowedStemSpan = max(3, Int(Double(boxWidth) * 0.55))
        var qualifyingStemRows = 0
        var totalMiddleRows = 0
        var stemCenterDeviationSum = 0.0
        rgba.withUnsafeBytes { buffer in
            let bytes = buffer.bindMemory(to: UInt8.self)
            for y in midStartY...midEndY {
                totalMiddleRows += 1
                var rowMinX = width
                var rowMaxX = -1
                for x in minX...maxX where bytes[(y * width + x) * 4 + 3] >= 40 {
                    if x < rowMinX { rowMinX = x }
                    if x > rowMaxX { rowMaxX = x }
                }
                guard rowMaxX >= rowMinX else { continue }
                let rowSpan = rowMaxX - rowMinX + 1
                let rowMid = Double(rowMinX + rowMaxX) / 2.0
                if rowSpan <= maxAllowedStemSpan {
                    qualifyingStemRows += 1
                    stemCenterDeviationSum += abs(rowMid - boxCenterX)
                }
            }
        }
        guard totalMiddleRows > 0,
              Double(qualifyingStemRows) / Double(totalMiddleRows) >= 0.75 else {
            return false
        }
        let avgDeviation = stemCenterDeviationSum / Double(max(1, qualifyingStemRows))
        return avgDeviation <= max(2.0, Double(boxWidth) * 0.30)
    }
}

private final class HelperGestureTracker: @unchecked Sendable {
    private struct State {
        var config: HelperRuntimeConfig
        var isMouseDown = false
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
        var maxDistance: Double = 0
        var sawDrag = false
        var downCursorCategory: CursorCategory?
        var sawIBeamDuringDrag = false
        var holdGeneration: UInt64 = 0
        var activeHoldGeneration: UInt64?
        var holdFired = false
    }

    private let state: OSAllocatedUnfairLock<State>
    private let onTrigger: @Sendable (SelectionTriggerEvent) -> Void
    private let multiClickCoalesceDelay: TimeInterval
    private let timerQueue = DispatchQueue(label: "com.bobclip.event-monitor.hold-timer")
    let eventQueue = DispatchQueue(label: "com.bobclip.event-monitor.events")
    private let timerLock = NSLock()
    private var activeHoldTimer: DispatchSourceTimer?
    private var pendingMultiClickTimer: DispatchSourceTimer?

    init(
        holdDuration: TimeInterval,
        multiClickCoalesceDelay: TimeInterval = 0.22,
        onTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) {
        let initialConfig = HelperRuntimeConfig(holdTriggerDuration: max(0.05, holdDuration))
        self.state = OSAllocatedUnfairLock(initialState: State(config: initialConfig))
        self.multiClickCoalesceDelay = max(0, multiClickCoalesceDelay)
        self.onTrigger = onTrigger
    }

    func updateConfig(_ newConfig: HelperRuntimeConfig) {
        state.withLock { state in
            var normalized = newConfig
            normalized.holdTriggerDuration = max(0.05, newConfig.holdTriggerDuration)
            state.config = normalized
        }
    }

    func notePhysicalMouseDown() {
        state.withLock { state in
            state.isPhysicallyPressed = true
        }
    }

    func notePhysicalMouseRelease() {
        state.withLock { state in
            state.isPhysicallyPressed = false
            state.activeHoldGeneration = nil
        }
        cancelHoldTimer()
    }

    func handleMouseDown(
        location: ScreenPoint,
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        clickCount: Int,
        modifiers: ModifierFlags,
        bundleIdentifier: String?,
        windowBounds: ScreenRect?,
        windowNumber: Int? = nil,
        cursorCategory: CursorCategory? = nil
    ) {
        let now = timestamp
        let scheduled: (generation: UInt64, duration: TimeInterval)? = state.withLock { state in
            state.isMouseDown = true
            state.downLocation = location
            state.downTimestamp = now
            state.downClickCount = clickCount
            state.downModifiers = modifiers
            state.downBundleIdentifier = bundleIdentifier
            state.downWindowNumber = windowNumber
            state.downWindowBounds = windowBounds
            state.latestWindowNumber = windowNumber
            state.latestWindowBounds = windowBounds
            state.maxDistance = 0
            state.sawDrag = false
            state.downCursorCategory = cursorCategory
            state.sawIBeamDuringDrag = (cursorCategory == .iBeam)
            state.holdFired = false
            state.activeHoldGeneration = nil

            if state.config.holdEnabled && state.isPhysicallyPressed && clickCount == 1 && !modifiers.contains(.shift) {
                state.holdGeneration &+= 1
                state.activeHoldGeneration = state.holdGeneration
                return (state.holdGeneration, state.config.holdTriggerDuration)
            }
            return nil
        }

        cancelPendingMultiClickTimer()
        cancelHoldTimer()
        if let scheduled {
            scheduleHoldTimer(generation: scheduled.generation, duration: scheduled.duration)
        }
    }

    func handleMouseDragged(
        location: ScreenPoint,
        modifiers: ModifierFlags,
        windowBounds: ScreenRect? = nil,
        windowNumber: Int? = nil,
        cursorCategory: CursorCategory? = nil
    ) {
        let shouldCancelHold = state.withLock { state -> Bool in
            guard state.isMouseDown else { return false }
            let dist = hypot(location.x - state.downLocation.x, location.y - state.downLocation.y)
            state.maxDistance = max(state.maxDistance, dist)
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
            if dist > 6.0 && state.activeHoldGeneration != nil {
                state.activeHoldGeneration = nil
                return true
            }
            return false
        }
        if shouldCancelHold {
            cancelHoldTimer()
        }
    }

    func shouldProbeAddressBarOnMouseUp(
        location: ScreenPoint,
        clickCount: Int,
        modifiers: ModifierFlags
    ) -> (shouldProbe: Bool, downLocation: ScreenPoint?) {
        state.withLock { state in
            guard state.isMouseDown else { return (false, nil) }
            let downLocation = state.downLocation
            let dist = max(
                state.maxDistance,
                hypot(location.x - downLocation.x, location.y - downLocation.y)
            )
            let effectiveClickCount = max(clickCount, state.downClickCount)
            if state.holdFired || !state.config.addressBarEnabled || effectiveClickCount != 1 || dist > 6.0 {
                return (false, downLocation)
            }
            if state.config.shiftClickEnabled && modifiers.contains(.shift) {
                return (false, downLocation)
            }
            if !state.config.requiredModifiers.isEmpty && !modifiers.contains(state.config.requiredModifiers) {
                return (false, downLocation)
            }
            return (true, downLocation)
        }
    }

    func handleMouseUp(
        location: ScreenPoint,
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        clickCount: Int,
        modifiers: ModifierFlags,
        bundleIdentifier: String?,
        windowBounds: ScreenRect?,
        isAddressBarFocused: Bool,
        windowNumber: Int? = nil
    ) {
        cancelHoldTimer()
        let now = timestamp

        let emitted: SelectionTriggerEvent? = state.withLock { state in
            state.activeHoldGeneration = nil
            guard state.isMouseDown else { return nil }
            state.isMouseDown = false

            let config = state.config
            let downLocation = state.downLocation
            let dist = max(
                state.maxDistance,
                hypot(location.x - downLocation.x, location.y - downLocation.y)
            )
            if state.holdFired && !(state.sawDrag && dist >= 4.0) { return nil }
            if !config.requiredModifiers.isEmpty && !modifiers.contains(config.requiredModifiers) {
                return nil
            }

            let effectiveBundle = bundleIdentifier ?? state.downBundleIdentifier
            let effectiveInitialCursor: CursorCategory? = state.sawIBeamDuringDrag ? .iBeam : state.downCursorCategory
            let elapsed = max(0, now - state.downTimestamp)

            // Window-drag suppression: only apply to drag gestures on the same window/app.
            let upBounds = windowBounds ?? state.latestWindowBounds
            let upWinNum = windowNumber ?? state.latestWindowNumber
            let sameAppForBounds: Bool = {
                guard let downApp = state.downBundleIdentifier, let upApp = bundleIdentifier else {
                    return true
                }
                return downApp.caseInsensitiveCompare(upApp) == .orderedSame
            }()
            let sameWindowForBounds: Bool = {
                guard let downWin = state.downWindowNumber, let upWin = upWinNum else {
                    return sameAppForBounds
                }
                return downWin == upWin
            }()
            let windowMovedDuringDrag = sameWindowForBounds && didWindowMove(down: state.downWindowBounds, up: upBounds, tolerance: 2.0)

            // Drag check with (0.075s delay / 40px distance) filter
            if state.sawDrag && dist >= 4.0 {
                if windowMovedDuringDrag {
                    return nil
                }
                if config.dragEnabled && (elapsed >= 0.075 || dist >= 40.0) {
                    return SelectionTriggerEvent(
                        kind: .drag,
                        location: location,
                        modifiers: modifiers,
                        clickCount: clickCount,
                        timestamp: Date(timeIntervalSince1970: now),
                        bundleIdentifier: effectiveBundle,
                        startLocation: downLocation,
                        initialCursorCategory: effectiveInitialCursor
                    )
                }
            }

            let effectiveClickCount = max(clickCount, state.downClickCount)
            if config.multiClickEnabled && effectiveClickCount >= 2 && dist <= 12.0 {
                return SelectionTriggerEvent(
                    kind: .multiClick,
                    location: location,
                    modifiers: modifiers,
                    clickCount: effectiveClickCount,
                    timestamp: Date(timeIntervalSince1970: now),
                    bundleIdentifier: effectiveBundle,
                    startLocation: downLocation,
                    initialCursorCategory: effectiveInitialCursor
                )
            }

            if config.shiftClickEnabled && effectiveClickCount == 1 && modifiers.contains(.shift) && dist <= 6.0 {
                return SelectionTriggerEvent(
                    kind: .shiftClick,
                    location: location,
                    modifiers: modifiers,
                    clickCount: 1,
                    timestamp: Date(timeIntervalSince1970: now),
                    bundleIdentifier: effectiveBundle,
                    startLocation: downLocation,
                    initialCursorCategory: effectiveInitialCursor
                )
            }

            if config.addressBarEnabled && effectiveClickCount == 1 && isAddressBarFocused && dist <= 6.0 {
                return SelectionTriggerEvent(
                    kind: .addressBar,
                    location: location,
                    modifiers: modifiers,
                    clickCount: 1,
                    timestamp: Date(timeIntervalSince1970: now),
                    bundleIdentifier: effectiveBundle,
                    startLocation: downLocation,
                    initialCursorCategory: effectiveInitialCursor
                )
            }

            return nil
        }

        if let emitted {
            if emitted.kind == .multiClick && emitted.clickCount == 2 && multiClickCoalesceDelay > 0 {
                schedulePendingMultiClickTimer(event: emitted, delay: multiClickCoalesceDelay)
            } else {
                cancelPendingMultiClickTimer()
                onTrigger(emitted)
            }
        }
    }

    private func didWindowMove(down: ScreenRect?, up: ScreenRect?, tolerance: Double) -> Bool {
        guard let down, let up else { return false }
        let originDelta = hypot(up.x - down.x, up.y - down.y)
        let sizeDelta = hypot(up.width - down.width, up.height - down.height)
        return originDelta > tolerance || sizeDelta > tolerance
    }

    func handleCancelPending() {
        cancelPendingMultiClickTimer()
        cancelHoldTimer()
        state.withLock { state in
            state.activeHoldGeneration = nil
        }
    }

    func handleFlagsChanged(modifiers: ModifierFlags) {
        state.withLock { state in
            if state.isMouseDown {
                state.downModifiers = modifiers
            }
        }
    }

    private func scheduleHoldTimer(generation: UInt64, duration: TimeInterval) {
        let timer = DispatchSource.makeTimerSource(queue: timerQueue)
        timer.schedule(deadline: .now() + max(0.05, duration))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = Date().timeIntervalSince1970
            let event: SelectionTriggerEvent? = self.state.withLock { state in
                guard state.config.holdEnabled,
                      state.isPhysicallyPressed,
                      state.isMouseDown,
                      !state.holdFired,
                      state.activeHoldGeneration == generation,
                      state.maxDistance <= 6.0 else {
                    return nil
                }
                if !state.config.requiredModifiers.isEmpty
                    && !state.downModifiers.contains(state.config.requiredModifiers) {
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
                    timestamp: Date(timeIntervalSince1970: now),
                    bundleIdentifier: state.downBundleIdentifier,
                    startLocation: state.downLocation,
                    initialCursorCategory: effectiveInitialCursor
                )
            }
            if let event {
                self.onTrigger(event)
            }
        }
        timerLock.withLock {
            activeHoldTimer?.cancel()
            activeHoldTimer = timer
        }
        timer.resume()
    }

    private func cancelHoldTimer() {
        timerLock.withLock {
            activeHoldTimer?.cancel()
            activeHoldTimer = nil
        }
    }

    private func schedulePendingMultiClickTimer(event: SelectionTriggerEvent, delay: TimeInterval) {
        let timer = DispatchSource.makeTimerSource(queue: timerQueue)
        timer.schedule(deadline: .now() + max(0.01, delay))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let stillActive = self.timerLock.withLock { () -> Bool in
                guard self.pendingMultiClickTimer === timer else { return false }
                self.pendingMultiClickTimer = nil
                return true
            }
            if stillActive {
                self.onTrigger(event)
            }
        }
        timerLock.withLock {
            pendingMultiClickTimer?.cancel()
            pendingMultiClickTimer = timer
        }
        timer.resume()
    }

    private func cancelPendingMultiClickTimer() {
        timerLock.withLock {
            pendingMultiClickTimer?.cancel()
            pendingMultiClickTimer = nil
        }
    }
}

// MARK: - Event Monitor Helper Entry Point

@main
enum EventMonitorMain {
    private struct Options {
        var socketPath: String?
        var parentPID: pid_t = getppid()
        var holdDuration: TimeInterval = DefaultsStore.shared.holdTriggerDuration
        var heartbeatTimeout: TimeInterval?
        var preferNSEvent = true
        var printVersionOnly = false
    }

    private final class TapSharedContext: @unchecked Sendable {
        enum DisableAction: Equatable {
            case retryAfterDelay(TimeInterval)
            case invalidateTap
        }

        private let lock = NSLock()
        private var port: CFMachPort?
        private var nsMonitor: Any?
        private var tracker: HelperGestureTracker?
        private var recentTimeoutTimestamps: [TimeInterval] = []
        private let controlQueue = DispatchQueue(label: "com.bobclip.event-monitor.tap-control")
        private var onTapInvalidated: (@Sendable () -> Void)?

        func setTracker(_ tracker: HelperGestureTracker) {
            lock.withLock { self.tracker = tracker }
        }

        func getTracker() -> HelperGestureTracker? {
            lock.withLock { tracker }
        }

        func setPort(_ port: CFMachPort?, onInvalidated: (@Sendable () -> Void)? = nil) {
            lock.withLock {
                self.port = port
                if let onInvalidated {
                    self.onTapInvalidated = onInvalidated
                }
            }
        }

        func takePort() -> CFMachPort? {
            lock.withLock {
                let p = port
                port = nil
                return p
            }
        }

        func getPort() -> CFMachPort? {
            lock.withLock { port }
        }

        func handleTapDisabled(type: CGEventType) {
            let now = Date().timeIntervalSince1970
            // Both permissions must be checked: macOS caches `CGPreflightListenEventAccess()` true in-process
            // after revocation while `AXIsProcessTrusted()` updates dynamically.
            let hasPermission = AXIsProcessTrusted() && CGPreflightListenEventAccess()
            let (action, currentPort, invalidationHandler) = lock.withLock {
                () -> (DisableAction, CFMachPort?, (@Sendable () -> Void)?) in
                let chosen: DisableAction
                if type == .tapDisabledByUserInput || !hasPermission {
                    recentTimeoutTimestamps.removeAll()
                    chosen = .invalidateTap
                } else {
                    recentTimeoutTimestamps.removeAll { now - $0 > 3.0 }
                    recentTimeoutTimestamps.append(now)
                    chosen = recentTimeoutTimestamps.count >= 2 ? .invalidateTap : .retryAfterDelay(0.25)
                }
                if chosen == .invalidateTap {
                    let taken = port
                    port = nil
                    let handler = onTapInvalidated
                    onTapInvalidated = nil
                    return (chosen, taken, handler)
                }
                return (chosen, port, nil)
            }

            switch action {
            case .invalidateTap:
                if let currentPort {
                    CGEvent.tapEnable(tap: currentPort, enable: false)
                    CFMachPortInvalidate(currentPort)
                }
                if let invalidationHandler {
                    controlQueue.async {
                        invalidationHandler()
                    }
                }
            case .retryAfterDelay(let delay):
                controlQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self else { return }
                    let (activePort, handler) = self.lock.withLock {
                        (self.port, self.onTapInvalidated)
                    }
                    guard let activePort else { return }
                    if AXIsProcessTrusted() && CGPreflightListenEventAccess() {
                        CGEvent.tapEnable(tap: activePort, enable: true)
                    } else {
                        let taken = self.takePort()
                        if let taken {
                            CGEvent.tapEnable(tap: taken, enable: false)
                            CFMachPortInvalidate(taken)
                        }
                        handler?()
                    }
                }
            }
        }

        func setNSMonitor(_ monitor: Any?) {
            lock.withLock { self.nsMonitor = monitor }
        }

        func takeNSMonitor() -> Any? {
            lock.withLock {
                let m = nsMonitor
                nsMonitor = nil
                return m
            }
        }
    }

    private static let tapContext = TapSharedContext()

    static func main() {
        Darwin.signal(SIGPIPE, SIG_IGN)
        let options = parseArguments(CommandLine.arguments)
        if options.printVersionOnly {
            print("\(AppInfo.eventMonitorExecutableName) \(AppInfo.version)")
            return
        }

        let transport: IPCTransport
        do {
            transport = try IPCTransport(socketPath: options.socketPath)
        } catch {
            fputs("BobClipEventMonitor IPC connect error: \(error)\n", stderr)
            exit(1)
        }

        let tracker = HelperGestureTracker(holdDuration: options.holdDuration) { event in
            transport.send(.trigger(event))
        }
        tapContext.setTracker(tracker)

        let lastHostHeartbeat = OSAllocatedUnfairLock(initialState: Date())

        // 1. Parent PID exit watchdog so the helper never orphans.
        let parentWatcher = startParentPIDWatchdog(parentPID: options.parentPID) {
            cleanupAndExit(transport: transport, exitCode: 0)
        }
        _ = parentWatcher

        // 2. Host IPC reader (handles ping/pong, live config updates, shutdown, and EOF disconnect).
        startIPCReadLoop(
            fd: transport.inputFileDescriptor,
            transport: transport,
            tracker: tracker,
            lastHeartbeat: lastHostHeartbeat
        ) {
            cleanupAndExit(transport: transport, exitCode: 0)
        }

        // 3. Optional heartbeat timeout check.
        let heartbeatWatcher: DispatchSourceTimer?
        if let heartbeatTimeout = options.heartbeatTimeout {
            heartbeatWatcher = startHeartbeatTimeoutWatchdog(
                timeout: heartbeatTimeout,
                lastHeartbeat: lastHostHeartbeat
            ) {
                cleanupAndExit(transport: transport, exitCode: 0)
            }
        } else {
            heartbeatWatcher = nil
        }
        _ = heartbeatWatcher

        // 4. Prefer pure asynchronous non-blocking NSEvent.addGlobalMonitorForEvents,
        // only falling back to passive `.listenOnly` + `.tailAppendEventTap` CGEventTap when both
        // AXIsProcessTrusted() and CGPreflightListenEventAccess() are granted (never blocking `.defaultTap`).
        let axTrusted = AXIsProcessTrusted()
        let onTapInvalidated: @Sendable () -> Void = {
            cleanupAndExit(transport: transport, exitCode: 0)
        }
        let installPermissionRevocationObserver: @Sendable (Bool) -> Any = { requireListenEventAccess in
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.apple.accessibility.api"),
                object: nil,
                queue: .main
            ) { _ in
                let lostPermission = requireListenEventAccess
                    ? (!AXIsProcessTrusted() || !CGPreflightListenEventAccess())
                    : !AXIsProcessTrusted()
                if lostPermission {
                    cleanupAndExit(transport: transport, exitCode: 0)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    let lostLater = requireListenEventAccess
                        ? (!AXIsProcessTrusted() || !CGPreflightListenEventAccess())
                        : !AXIsProcessTrusted()
                    if lostLater {
                        cleanupAndExit(transport: transport, exitCode: 0)
                    }
                }
            }
        }

        if options.preferNSEvent {
            let nsResult = installNSEventMonitor(tracker: tracker, isAccessibilityTrusted: axTrusted)
            if nsResult.installed {
                var observer: Any?
                if nsResult.privilegedFullMask {
                    observer = installPermissionRevocationObserver(false)
                }
                _ = observer
                transport.send(.ready(
                    pid: getpid(),
                    captureMode: .nsEventMonitor,
                    isAccessibilityTrusted: nsResult.privilegedFullMask
                ))
                MainActor.assumeIsolated {
                    NSApplication.shared.run()
                }
                cleanupAndExit(transport: transport, exitCode: 0)
            }
            if installCGEventTap(onTapInvalidated: onTapInvalidated) {
                let observer = installPermissionRevocationObserver(true)
                _ = observer
                transport.send(.ready(
                    pid: getpid(),
                    captureMode: .cgEventTap,
                    isAccessibilityTrusted: axTrusted
                ))
                RunLoop.main.run()
                cleanupAndExit(transport: transport, exitCode: 0)
            }
            transport.send(.ready(
                pid: getpid(),
                captureMode: .unavailable,
                isAccessibilityTrusted: axTrusted
            ))
            cleanupAndExit(transport: transport, exitCode: 2)
        } else {
            if installCGEventTap(onTapInvalidated: onTapInvalidated) {
                let observer = installPermissionRevocationObserver(true)
                _ = observer
                transport.send(.ready(
                    pid: getpid(),
                    captureMode: .cgEventTap,
                    isAccessibilityTrusted: axTrusted
                ))
                RunLoop.main.run()
                cleanupAndExit(transport: transport, exitCode: 0)
            }
            let nsResult = installNSEventMonitor(tracker: tracker, isAccessibilityTrusted: axTrusted)
            if nsResult.installed {
                var observer: Any?
                if nsResult.privilegedFullMask {
                    observer = installPermissionRevocationObserver(false)
                }
                _ = observer
                transport.send(.ready(
                    pid: getpid(),
                    captureMode: .nsEventMonitor,
                    isAccessibilityTrusted: nsResult.privilegedFullMask
                ))
                MainActor.assumeIsolated {
                    NSApplication.shared.run()
                }
                cleanupAndExit(transport: transport, exitCode: 0)
            }
            transport.send(.ready(
                pid: getpid(),
                captureMode: .unavailable,
                isAccessibilityTrusted: axTrusted
            ))
            cleanupAndExit(transport: transport, exitCode: 2)
        }
    }

    private static func parseArguments(_ args: [String]) -> Options {
        var options = Options()
        var index = 1
        while index < args.count {
            let arg = args[index]
            switch arg {
            case "--socket":
                if index + 1 < args.count {
                    options.socketPath = args[index + 1]
                    index += 1
                }
            case "--parent-pid":
                if index + 1 < args.count, let pid = Int32(args[index + 1]) {
                    options.parentPID = pid
                    index += 1
                }
            case "--hold-duration":
                if index + 1 < args.count, let duration = TimeInterval(args[index + 1]) {
                    options.holdDuration = duration
                    index += 1
                }
            case "--heartbeat-timeout":
                if index + 1 < args.count, let timeout = TimeInterval(args[index + 1]) {
                    options.heartbeatTimeout = timeout
                    index += 1
                }
            case "--prefer-nsevent":
                options.preferNSEvent = true
            case "--prefer-cgeventtap":
                options.preferNSEvent = false
            case "--version":
                options.printVersionOnly = true
            default:
                break
            }
            index += 1
        }
        return options
    }

    private static func startParentPIDWatchdog(
        parentPID: pid_t,
        onParentExit: @escaping @Sendable () -> Void
    ) -> [Any] {
        guard parentPID > 1 else {
            onParentExit()
            return []
        }

        let queue = DispatchQueue(label: "com.bobclip.event-monitor.parent-watch")
        let procSource = DispatchSource.makeProcessSource(identifier: parentPID, eventMask: .exit, queue: queue)
        procSource.setEventHandler {
            onParentExit()
        }
        procSource.resume()

        let pollTimer = DispatchSource.makeTimerSource(queue: queue)
        pollTimer.schedule(deadline: .now() + 1.0, repeating: 1.0)
        pollTimer.setEventHandler {
            if !isProcessAlive(pid: parentPID) || getppid() == 1 {
                onParentExit()
            }
        }
        pollTimer.resume()

        return [procSource, pollTimer]
    }

    private static func isProcessAlive(pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        if Darwin.kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    private static func startIPCReadLoop(
        fd: Int32,
        transport: IPCTransport,
        tracker: HelperGestureTracker,
        lastHeartbeat: OSAllocatedUnfairLock<Date>,
        onDisconnect: @escaping @Sendable () -> Void
    ) {
        DispatchQueue.global(qos: .utility).async {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 2048)

            while true {
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n < 0 {
                    if errno == EINTR {
                        continue
                    }
                    onDisconnect()
                    return
                }
                if n == 0 {
                    onDisconnect()
                    return
                }
                buffer.append(contentsOf: chunk[0..<n])
                while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<newlineIndex])
                    buffer.removeSubrange(...newlineIndex)
                    guard !line.isEmpty,
                          let msg = try? decoder.decode(HelperIPCMessage.self, from: line) else {
                        continue
                    }
                    lastHeartbeat.withLock { $0 = Date() }
                    switch msg {
                    case .config(let runtimeConfig):
                        tracker.updateConfig(runtimeConfig)
                    case .ping(let ts):
                        transport.send(.pong(timestamp: ts))
                    case .shutdown:
                        onDisconnect()
                        return
                    case .ready, .trigger, .pong:
                        break
                    }
                }
            }
        }
    }

    private static func startHeartbeatTimeoutWatchdog(
        timeout: TimeInterval,
        lastHeartbeat: OSAllocatedUnfairLock<Date>,
        onTimeout: @escaping @Sendable () -> Void
    ) -> DispatchSourceTimer {
        let queue = DispatchQueue(label: "com.bobclip.event-monitor.heartbeat")
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let checkInterval = max(0.25, min(1.0, timeout / 2.0))
        timer.schedule(deadline: .now() + checkInterval, repeating: checkInterval)
        timer.setEventHandler {
            let elapsed = lastHeartbeat.withLock { Date().timeIntervalSince($0) }
            if elapsed > timeout {
                onTimeout()
            }
        }
        timer.resume()
        return timer
    }

    private static func installCGEventTap(onTapInvalidated: @escaping @Sendable () -> Void) -> Bool {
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

        let userInfo = Unmanaged.passUnretained(tapContext).toOpaque()
        let callback: CGEventTapCallBack = { _, type, cgEvent, userInfo -> Unmanaged<CGEvent>? in
            guard let userInfo else {
                return Unmanaged.passUnretained(cgEvent)
            }
            let shared = Unmanaged<TapSharedContext>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                shared.handleTapDisabled(type: type)
                return Unmanaged.passUnretained(cgEvent)
            }

            guard let tracker = shared.getTracker() else {
                return Unmanaged.passUnretained(cgEvent)
            }

            let quartzLoc = cgEvent.location
            let flags = cgEvent.flags
            let clicks = max(1, Int(cgEvent.getIntegerValueField(.mouseEventClickState)))
            let eventTimestamp = Date().timeIntervalSince1970

            switch type {
            case .leftMouseDown:
                tracker.notePhysicalMouseDown()
            case .leftMouseUp:
                tracker.notePhysicalMouseRelease()
            default:
                break
            }

            // Keep tap callback free of AppKit/AX/CGWindow calls; dispatch onto serial eventQueue.
            tracker.eventQueue.async {
                let loc = HelperCoordinateConverter.quartzToAppKit(point: quartzLoc)
                let mods = EventMonitorMain.mapCGFlags(flags)

                switch type {
                case .leftMouseDown:
                    let frontmost = NSWorkspace.shared.frontmostApplication
                    let windowInfo = HelperProbeSupport.windowInfoNear(
                        appKitPoint: loc,
                        preferredPID: frontmost?.processIdentifier
                    )
                    let target = HelperProbeSupport.resolveTargetApplication(
                        frontmostBundleID: frontmost?.bundleIdentifier,
                        frontmostPID: frontmost?.processIdentifier,
                        windowInfo: windowInfo
                    )
                    tracker.handleMouseDown(
                        location: loc,
                        timestamp: eventTimestamp,
                        clickCount: clicks,
                        modifiers: mods,
                        bundleIdentifier: target.bundleIdentifier,
                        windowBounds: windowInfo?.bounds,
                        windowNumber: windowInfo?.windowNumber
                    )
                case .leftMouseDragged:
                    tracker.handleMouseDragged(location: loc, modifiers: mods)
                case .leftMouseUp:
                    let frontmost = NSWorkspace.shared.frontmostApplication
                    let windowInfo = HelperProbeSupport.windowInfoNear(
                        appKitPoint: loc,
                        preferredPID: frontmost?.processIdentifier
                    )
                    let target = HelperProbeSupport.resolveTargetApplication(
                        frontmostBundleID: frontmost?.bundleIdentifier,
                        frontmostPID: frontmost?.processIdentifier,
                        windowInfo: windowInfo
                    )
                    let probeGate = tracker.shouldProbeAddressBarOnMouseUp(
                        location: loc,
                        clickCount: clicks,
                        modifiers: mods
                    )
                    let downQuartz = probeGate.downLocation.map {
                        HelperCoordinateConverter.appKitToQuartz(point: $0)
                    }
                    let isAddressBar = probeGate.shouldProbe
                        ? HelperProbeSupport.isAddressBarFocused(
                            forPID: target.processIdentifier,
                            bundleIdentifier: target.bundleIdentifier,
                            quartzClickLocation: quartzLoc,
                            quartzDownLocation: downQuartz
                        )
                        : false
                    tracker.handleMouseUp(
                        location: loc,
                        timestamp: eventTimestamp,
                        clickCount: clicks,
                        modifiers: mods,
                        bundleIdentifier: target.bundleIdentifier,
                        windowBounds: windowInfo?.bounds,
                        isAddressBarFocused: isAddressBar,
                        windowNumber: windowInfo?.windowNumber
                    )
                case .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel:
                    tracker.handleCancelPending()
                case .flagsChanged:
                    tracker.handleFlagsChanged(modifiers: mods)
                default:
                    break
                }
            }

            return Unmanaged.passUnretained(cgEvent)
        }

        guard AXIsProcessTrusted() && CGPreflightListenEventAccess() else {
            return false
        }
        let candidates: [(options: CGEventTapOptions, mask: CGEventMask)] = [
            (.listenOnly, fullMask),
            (.listenOnly, mouseOnlyMask)
        ]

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

        tapContext.setPort(tap, onInvalidated: onTapInvalidated)
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private static func safeClickCount(for event: NSEvent) -> Int {
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged,
             .rightMouseDown, .rightMouseUp, .rightMouseDragged,
             .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            return max(1, event.clickCount)
        default:
            return 1
        }
    }

    private static func installNSEventMonitor(
        tracker: HelperGestureTracker,
        isAccessibilityTrusted: Bool
    ) -> (installed: Bool, privilegedFullMask: Bool) {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)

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
            struct HelperDragCursorState: Sendable {
                var sawIBeam = false
                var lastSampleTimestamp: TimeInterval = 0
            }
            let dragCursorState = OSAllocatedUnfairLock(initialState: HelperDragCursorState())
            let sampleCursorOnMainIfPossible: @Sendable () -> CursorCategory? = {
                guard Thread.isMainThread else { return nil }
                return MainActor.assumeIsolated {
                    HelperProbeSupport.currentIBeamCursorCategory()
                }
            }
            let eventHandler: (NSEvent) -> Void = { event in
                let eventType = event.type
                let loc = ScreenPoint(NSEvent.mouseLocation)
                let mods = mapNSFlags(event.modifierFlags)
                let clicks = safeClickCount(for: event)
                let timestamp = Date().timeIntervalSince1970
                let frontmost = NSWorkspace.shared.frontmostApplication
                let bundleId = frontmost?.bundleIdentifier
                let pid = frontmost?.processIdentifier

                let sampledCursor: CursorCategory?
                switch eventType {
                case .leftMouseDown:
                    tracker.notePhysicalMouseDown()
                    let current = sampleCursorOnMainIfPossible()
                    dragCursorState.withLock { state in
                        state.sawIBeam = (current == .iBeam)
                        state.lastSampleTimestamp = timestamp
                    }
                    sampledCursor = current
                case .leftMouseDragged:
                    let shouldSample = dragCursorState.withLock { state -> Bool in
                        guard !state.sawIBeam, timestamp - state.lastSampleTimestamp >= 0.04 else {
                            return false
                        }
                        state.lastSampleTimestamp = timestamp
                        return true
                    }
                    if shouldSample, let current = sampleCursorOnMainIfPossible() {
                        if current == .iBeam {
                            dragCursorState.withLock { $0.sawIBeam = true }
                        }
                        sampledCursor = current
                    } else {
                        sampledCursor = nil
                    }
                case .leftMouseUp:
                    tracker.notePhysicalMouseRelease()
                    dragCursorState.withLock { state in
                        state.sawIBeam = false
                        state.lastSampleTimestamp = 0
                    }
                    sampledCursor = nil
                default:
                    sampledCursor = nil
                }

                tracker.eventQueue.async {
                    switch eventType {
                    case .leftMouseDown:
                        let windowInfo = HelperProbeSupport.windowInfoNear(
                            appKitPoint: loc,
                            preferredPID: pid
                        )
                        let target = HelperProbeSupport.resolveTargetApplication(
                            frontmostBundleID: bundleId,
                            frontmostPID: pid,
                            windowInfo: windowInfo
                        )
                        tracker.handleMouseDown(
                            location: loc,
                            timestamp: timestamp,
                            clickCount: clicks,
                            modifiers: mods,
                            bundleIdentifier: target.bundleIdentifier,
                            windowBounds: windowInfo?.bounds,
                            windowNumber: windowInfo?.windowNumber,
                            cursorCategory: sampledCursor
                        )
                    case .leftMouseDragged:
                        tracker.handleMouseDragged(
                            location: loc,
                            modifiers: mods,
                            cursorCategory: sampledCursor
                        )
                    case .leftMouseUp:
                        let windowInfo = HelperProbeSupport.windowInfoNear(
                            appKitPoint: loc,
                            preferredPID: pid
                        )
                        let target = HelperProbeSupport.resolveTargetApplication(
                            frontmostBundleID: bundleId,
                            frontmostPID: pid,
                            windowInfo: windowInfo
                        )
                        let probeGate = tracker.shouldProbeAddressBarOnMouseUp(
                            location: loc,
                            clickCount: clicks,
                            modifiers: mods
                        )
                        let downQuartz = probeGate.downLocation.map {
                            HelperCoordinateConverter.appKitToQuartz(point: $0)
                        }
                        let isAddressBar = probeGate.shouldProbe
                            ? HelperProbeSupport.isAddressBarFocused(
                                forPID: target.processIdentifier,
                                bundleIdentifier: target.bundleIdentifier,
                                quartzClickLocation: HelperCoordinateConverter.appKitToQuartz(point: loc),
                                quartzDownLocation: downQuartz
                            )
                            : false
                        tracker.handleMouseUp(
                            location: loc,
                            timestamp: timestamp,
                            clickCount: clicks,
                            modifiers: mods,
                            bundleIdentifier: target.bundleIdentifier,
                            windowBounds: windowInfo?.bounds,
                            isAddressBarFocused: isAddressBar,
                            windowNumber: windowInfo?.windowNumber
                        )
                    case .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel:
                        tracker.handleCancelPending()
                    case .flagsChanged:
                        tracker.handleFlagsChanged(modifiers: mods)
                    default:
                        break
                    }
                }
            }

            let hasFullPermission = isAccessibilityTrusted && AXIsProcessTrusted()
            if hasFullPermission, let fullMonitor = NSEvent.addGlobalMonitorForEvents(matching: fullMask, handler: eventHandler) {
                tapContext.setNSMonitor(fullMonitor)
                return (true, true)
            }
            if let mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseOnlyMask, handler: eventHandler) {
                tapContext.setNSMonitor(mouseMonitor)
                return (true, false)
            }
            return (false, false)
        }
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

    private static func cleanupAndExit(transport: IPCTransport, exitCode: Int32) -> Never {
        if let port = tapContext.takePort() {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let monitor = tapContext.takeNSMonitor(), Thread.isMainThread {
            NSEvent.removeMonitor(monitor)
        }
        transport.close()
        exit(exitCode)
    }
}
