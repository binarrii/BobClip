import AppKit
import BobClipCore
import CryptoKit
import Foundation
import os

/// Sendable snapshot of a system or custom cursor image for classification.
public struct CursorImageSnapshot: Sendable, Equatable, Hashable {
    public var width: Int
    public var height: Int
    public var hotSpot: ScreenPoint
    public var rgbaData: Data?
    public var imageDigest: String

    public init(
        width: Int,
        height: Int,
        hotSpot: ScreenPoint = ScreenPoint(),
        rgbaData: Data? = nil,
        imageDigest: String? = nil
    ) {
        self.width = width
        self.height = height
        self.hotSpot = hotSpot
        self.rgbaData = rgbaData
        if let imageDigest {
            self.imageDigest = imageDigest
        } else if let rgbaData {
            self.imageDigest = Self.sha256Hex(rgbaData)
        } else {
            self.imageDigest = ""
        }
    }

    /// Computes a stable lowercase SHA-256 hex digest of arbitrary cursor image bytes.
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Extracts a snapshot from an AppKit `NSCursor` instance.
    @MainActor
    public static func from(_ cursor: NSCursor) -> CursorImageSnapshot? {
        let image = cursor.image
        let pointHotSpot = ScreenPoint(cursor.hotSpot)

        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let width = cgImage.width
            let height = cgImage.height
            let scaleX = image.size.width > 0 ? Double(width) / Double(image.size.width) : 1.0
            let scaleY = image.size.height > 0 ? Double(height) / Double(image.size.height) : 1.0
            let pixelHotSpot = ScreenPoint(
                x: pointHotSpot.x * scaleX,
                y: pointHotSpot.y * scaleY
            )
            let rgbaData = renderRGBA(cgImage: cgImage, width: width, height: height)
            // Prefer rendered RGBA bytes over TIFF containers so single-rep WindowServer cursors
            // (`NSCursor.currentSystem`) match multi-rep AppKit system cursors (`NSCursor.iBeam`).
            let digestSource = rgbaData ?? image.tiffRepresentation ?? Data()
            return CursorImageSnapshot(
                width: width,
                height: height,
                hotSpot: pixelHotSpot,
                rgbaData: rgbaData,
                imageDigest: sha256Hex(digestSource)
            )
        }

        if let tiff = image.tiffRepresentation {
            return CursorImageSnapshot(
                width: Int(image.size.width),
                height: Int(image.size.height),
                hotSpot: pointHotSpot,
                rgbaData: nil,
                imageDigest: sha256Hex(tiff)
            )
        }

        return nil
    }

    private static func renderRGBA(cgImage: CGImage, width: Int, height: Int) -> Data? {
        guard width > 0, height > 0, width <= 256, height <= 256 else { return nil }
        let bytesPerRow = width * 4
        var buffer = Data(count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        let rendered = buffer.withUnsafeMutableBytes { rawBuffer -> Bool in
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
        return rendered ? buffer : nil
    }
}

/// Protocol enabling dependency injection of cursor detection in tests and pipelines.
public protocol CursorDetecting: Sendable {
    func classify(_ snapshot: CursorImageSnapshot) -> CursorCategory
    @MainActor func currentCursorCategory() -> CursorCategory
    func isSelectionCursorPermitted(
        _ category: CursorCategory,
        trigger: TriggerKind,
        bundleIdentifier: String?
    ) -> Bool
}

public extension CursorDetecting {
    /// Evaluates whether a selection gesture is permitted given both the `mouseUp` cursor (`category`)
    /// and an optional initial/mid-drag cursor (`initialCategory`).
    ///
    /// When a drag, multi-click, or shift-click positively observed an I-beam cursor (`.iBeam`),
    /// it remains permitted even if the pointer drifted outside the text bounds onto a margin
    /// (`.arrow`) or floating action widget (`.pointingHand`) at `mouseUp`, while still rejecting
    /// active resize or hand-pan cursors.
    func isSelectionCursorPermitted(
        _ category: CursorCategory,
        initialCategory: CursorCategory?,
        trigger: TriggerKind,
        bundleIdentifier: String?
    ) -> Bool {
        if isSelectionCursorPermitted(category, trigger: trigger, bundleIdentifier: bundleIdentifier) {
            return true
        }
        switch trigger {
        case .drag, .multiClick, .shiftClick:
            guard initialCategory == .iBeam else { return false }
            switch category {
            case .resize, .openHand, .closedHand:
                return false
            case .iBeam, .arrow, .pointingHand, .crosshair, .unknown:
                return true
            }
        case .hold, .addressBar, .manual, .appleScript, .urlScheme:
            return false
        }
    }
}

/// Classifies `NSCursor.currentSystem` and custom cursor snapshots into `CursorCategory`
/// using standard system cursor image digests, extensible hash mappings, and geometric I-beam recognition.
public final class CursorDetector: CursorDetecting, Sendable {
    private struct RegistryState {
        var customDigests: [String: CursorCategory]
        var seededSystemDigests: Bool = false
    }

    private let state: OSAllocatedUnfairLock<RegistryState>

    public init(customDigests: [String: CursorCategory] = [:]) {
        self.state = OSAllocatedUnfairLock(initialState: RegistryState(customDigests: customDigests))
    }

    /// Registers a custom cursor SHA-256 digest (e.g. from Electron or custom editor cursors).
    public func registerDigest(_ digest: String, as category: CursorCategory) {
        state.withLock { state in
            state.customDigests[digest] = category
        }
    }

    /// Classifies a cursor snapshot by known digest match first, falling back to custom I-beam geometry analysis.
    public func classify(_ snapshot: CursorImageSnapshot) -> CursorCategory {
        if !snapshot.imageDigest.isEmpty {
            if let matched = state.withLock({ $0.customDigests[snapshot.imageDigest] }) {
                return matched
            }
        }

        if Self.looksLikeIBeam(snapshot) {
            return .iBeam
        }

        return .unknown
    }

    /// Preloads standard system cursor SHA-256 digests on `@MainActor` so subsequent
    /// synchronous ``classify(_:)`` calls match system cursors immediately.
    @MainActor
    public func preloadSystemCursorDigests() {
        seedSystemCursorDigestsIfNeeded()
    }

    /// Inspects `NSCursor.currentSystem` on the main actor and returns its classified `CursorCategory`.
    @MainActor
    public func currentCursorCategory() -> CursorCategory {
        seedSystemCursorDigestsIfNeeded()

        guard let current = NSCursor.currentSystem else {
            return .unknown
        }

        if let direct = Self.matchStandardSystemCursorIdentity(current) {
            return direct
        }

        guard let snapshot = CursorImageSnapshot.from(current) else {
            return .unknown
        }
        return classify(snapshot)
    }

    /// Evaluates whether `category` permits text selection triggers in `bundleIdentifier`,
    /// applying lenient cursor rules for known browsers and modern editors.
    public func isSelectionCursorPermitted(
        _ category: CursorCategory,
        trigger: TriggerKind,
        bundleIdentifier: String?
    ) -> Bool {
        switch trigger {
        case .manual, .appleScript, .urlScheme:
            return true
        case .addressBar:
            switch category {
            case .iBeam, .arrow, .unknown:
                return true
            case .pointingHand, .crosshair, .openHand, .closedHand, .resize:
                return false
            }
        case .drag, .multiClick, .shiftClick, .hold:
            break
        }

        let isLenientApp = BuiltInPolicyCatalog.isLenientCursorApp(bundleIdentifier: bundleIdentifier)
        if isLenientApp {
            switch category {
            case .iBeam, .arrow, .pointingHand, .unknown:
                return true
            case .crosshair, .openHand, .closedHand, .resize:
                return false
            }
        }

        // Non-lenient apps require I-beam (or undetermined `.unknown`) and reject non-text cursors.
        switch category {
        case .iBeam, .unknown:
            return true
        case .arrow, .pointingHand, .crosshair, .openHand, .closedHand, .resize:
            return false
        }
    }

    // MARK: - Geometric Custom I-Beam Recognition

    /// Recognizes custom/colored/HiDPI I-beam cursors by checking hotspot placement,
    /// bounding aspect ratio, and a narrow vertical stem between top/bottom serif caps.
    public static func looksLikeIBeam(_ snapshot: CursorImageSnapshot) -> Bool {
        guard let rgba = snapshot.rgbaData,
              snapshot.width >= 6,
              snapshot.height >= 8,
              rgba.count == snapshot.width * snapshot.height * 4 else {
            return false
        }

        let width = snapshot.width
        let height = snapshot.height

        var minX = width
        var maxX = -1
        var minY = height
        var maxY = -1

        rgba.withUnsafeBytes { buffer in
            let bytes = buffer.bindMemory(to: UInt8.self)
            for y in 0..<height {
                for x in 0..<width {
                    let alpha = bytes[(y * width + x) * 4 + 3]
                    if alpha >= 40 {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                    }
                }
            }
        }

        guard maxX >= minX, maxY >= minY else { return false }
        let boxWidth = maxX - minX + 1
        let boxHeight = maxY - minY + 1

        // An I-beam must be taller than it is wide (or at least tall enough to have caps and stem).
        guard boxHeight >= 8, boxHeight >= Int(Double(boxWidth) * 1.15) else {
            return false
        }

        let boxCenterX = Double(minX + maxX) / 2.0
        let boxCenterY = Double(minY + maxY) / 2.0

        // Hotspot of an I-beam lies inside the central stem area, not at the top-left tip like an arrow.
        let hotSpotNearCenterX = abs(snapshot.hotSpot.x - boxCenterX) <= max(3.0, Double(boxWidth) * 0.45)
        let hotSpotInsideVerticalBody = abs(snapshot.hotSpot.y - boxCenterY) <= Double(boxHeight) * 0.45
        guard hotSpotNearCenterX && hotSpotInsideVerticalBody else {
            return false
        }

        // Analyze horizontal span of lit pixels across the middle 50% of rows.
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
                for x in minX...maxX {
                    let alpha = bytes[(y * width + x) * 4 + 3]
                    if alpha >= 40 {
                        if x < rowMinX { rowMinX = x }
                        if x > rowMaxX { rowMaxX = x }
                    }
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

        guard totalMiddleRows > 0 else { return false }
        let stemCoverage = Double(qualifyingStemRows) / Double(totalMiddleRows)
        guard stemCoverage >= 0.75 else { return false }

        let avgDeviation = stemCenterDeviationSum / Double(max(1, qualifyingStemRows))
        guard avgDeviation <= max(2.0, Double(boxWidth) * 0.30) else {
            return false
        }

        return true
    }

    // MARK: - AppKit Cursor Registration

    @MainActor
    private func seedSystemCursorDigestsIfNeeded() {
        let alreadySeeded = state.withLock { $0.seededSystemDigests }
        guard !alreadySeeded else { return }

        let standardPairs: [(NSCursor, CursorCategory)] = [
            (.iBeam, .iBeam),
            (.iBeamCursorForVerticalLayout, .iBeam),
            (.arrow, .arrow),
            (.pointingHand, .pointingHand),
            (.crosshair, .crosshair),
            (.openHand, .openHand),
            (.closedHand, .closedHand),
            (.resizeLeft, .resize),
            (.resizeRight, .resize),
            (.resizeLeftRight, .resize),
            (.resizeUp, .resize),
            (.resizeDown, .resize),
            (.resizeUpDown, .resize)
        ]

        var discovered: [String: CursorCategory] = [:]
        for (cursor, category) in standardPairs {
            if let snapshot = CursorImageSnapshot.from(cursor), !snapshot.imageDigest.isEmpty {
                discovered[snapshot.imageDigest] = category
            }
        }

        let immutableDiscovered = discovered
        state.withLock { state in
            for (digest, category) in immutableDiscovered where state.customDigests[digest] == nil {
                state.customDigests[digest] = category
            }
            state.seededSystemDigests = true
        }
    }

    @MainActor
    private static func matchStandardSystemCursorIdentity(_ cursor: NSCursor) -> CursorCategory? {
        if cursor === NSCursor.iBeam || cursor === NSCursor.iBeamCursorForVerticalLayout {
            return .iBeam
        }
        if cursor === NSCursor.arrow { return .arrow }
        if cursor === NSCursor.pointingHand { return .pointingHand }
        if cursor === NSCursor.crosshair { return .crosshair }
        if cursor === NSCursor.openHand { return .openHand }
        if cursor === NSCursor.closedHand { return .closedHand }
        if cursor === NSCursor.resizeLeft
            || cursor === NSCursor.resizeRight
            || cursor === NSCursor.resizeLeftRight
            || cursor === NSCursor.resizeUp
            || cursor === NSCursor.resizeDown
            || cursor === NSCursor.resizeUpDown {
            return .resize
        }
        return nil
    }
}
