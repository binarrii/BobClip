import AppKit
import BobClipCore
@testable import SelectionEngine
import XCTest

final class CursorDetectorTests: XCTestCase {
    @MainActor
    func testStandardSystemCursorHashClassification() throws {
        let detector = CursorDetector()
        detector.preloadSystemCursorDigests()

        let cases: [(NSCursor, CursorCategory)] = [
            (.iBeam, .iBeam),
            (.arrow, .arrow),
            (.pointingHand, .pointingHand),
            (.crosshair, .crosshair),
            (.openHand, .openHand),
            (.closedHand, .closedHand),
            (.resizeLeftRight, .resize)
        ]

        for (cursor, expected) in cases {
            let snapshot = try XCTUnwrap(CursorImageSnapshot.from(cursor))
            XCTAssertEqual(detector.classify(snapshot), expected, "Mismatch for cursor \(cursor)")
        }
    }

    func testCustomDigestRegistration() {
        let detector = CursorDetector()
        let snapshot = CursorImageSnapshot(
            width: 16,
            height: 16,
            hotSpot: ScreenPoint(x: 8, y: 8),
            rgbaData: nil,
            imageDigest: "custom-figma-ibeam-digest"
        )
        XCTAssertEqual(detector.classify(snapshot), .unknown)

        detector.registerDigest("custom-figma-ibeam-digest", as: .iBeam)
        XCTAssertEqual(detector.classify(snapshot), .iBeam)
    }

    func testGeometricCustomIBeamRecognition() {
        let detector = CursorDetector()

        // Synthetic 16x24 I-beam with top/bottom serifs and central 2px stem
        let iBeam = makeBitmap(width: 16, height: 24, hotSpot: ScreenPoint(x: 8, y: 12)) { x, y in
            if y == 2 || y == 3 || y == 20 || y == 21 {
                return x >= 4 && x <= 11
            }
            if y > 3 && y < 20 {
                return x == 7 || x == 8
            }
            return false
        }
        XCTAssertEqual(detector.classify(iBeam), .iBeam)

        // Synthetic 16x24 diagonal arrow (top-left hotspot, widening wedge) should NOT be classified as I-beam
        let arrow = makeBitmap(width: 16, height: 24, hotSpot: ScreenPoint(x: 1, y: 1)) { x, y in
            guard y >= 1 && y <= 18 else { return false }
            let widthAtRow = min(13, (y - 1) / 2 + 1)
            return x >= 1 && x <= widthAtRow
        }
        XCTAssertNotEqual(detector.classify(arrow), .iBeam)

        // Synthetic 20x20 crosshair (full horizontal bar across middle) should NOT be classified as I-beam
        let crosshair = makeBitmap(width: 20, height: 20, hotSpot: ScreenPoint(x: 10, y: 10)) { x, y in
            (x == 10 && y >= 2 && y <= 17) || (y == 10 && x >= 2 && x <= 17)
        }
        XCTAssertNotEqual(detector.classify(crosshair), .iBeam)
    }

    func testLenientCursorRulesForBrowsersAndEditors() {
        let detector = CursorDetector()

        // Browsers & modern editors allow arrow and pointingHand in addition to iBeam
        for bundleId in ["com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "com.microsoft.VSCode", "md.obsidian", "dev.zed.Zed"] {
            XCTAssertTrue(detector.isSelectionCursorPermitted(.iBeam, trigger: .drag, bundleIdentifier: bundleId))
            XCTAssertTrue(detector.isSelectionCursorPermitted(.arrow, trigger: .drag, bundleIdentifier: bundleId))
            XCTAssertTrue(detector.isSelectionCursorPermitted(.pointingHand, trigger: .drag, bundleIdentifier: bundleId))
            XCTAssertFalse(detector.isSelectionCursorPermitted(.resize, trigger: .drag, bundleIdentifier: bundleId))
            XCTAssertFalse(detector.isSelectionCursorPermitted(.openHand, trigger: .drag, bundleIdentifier: bundleId))
            XCTAssertFalse(detector.isSelectionCursorPermitted(.crosshair, trigger: .drag, bundleIdentifier: bundleId))
        }

        // Standard strict app blocks arrow and pointingHand on drag
        XCTAssertTrue(detector.isSelectionCursorPermitted(.iBeam, trigger: .drag, bundleIdentifier: "com.apple.TextEdit"))
        XCTAssertFalse(detector.isSelectionCursorPermitted(.arrow, trigger: .drag, bundleIdentifier: "com.apple.TextEdit"))
        XCTAssertFalse(detector.isSelectionCursorPermitted(.pointingHand, trigger: .drag, bundleIdentifier: "com.apple.TextEdit"))

        // Manual / AppleScript triggers always pass cursor checks
        XCTAssertTrue(detector.isSelectionCursorPermitted(.resize, trigger: .manual, bundleIdentifier: "com.apple.TextEdit"))
        XCTAssertTrue(detector.isSelectionCursorPermitted(.crosshair, trigger: .appleScript, bundleIdentifier: "com.apple.TextEdit"))
    }

    func testInitialIBeamPermitsOutOfBoundsArrowAndPointingHandReleaseInStrictApps() {
        let detector = CursorDetector()
        let strictApps = ["com.apple.TextEdit", "com.google.antigravity", "com.apple.finder"]

        for bundleId in strictApps {
            // Drag / multiClick / shiftClick that began on or crossed `.iBeam` passes even if mouseUp
            // drifted into an empty margin (`.arrow`) or onto a floating widget (`.pointingHand`).
            for trigger in [TriggerKind.drag, .multiClick, .shiftClick] {
                XCTAssertTrue(
                    detector.isSelectionCursorPermitted(.arrow, initialCategory: .iBeam, trigger: trigger, bundleIdentifier: bundleId),
                    "Expected \(trigger) with initial .iBeam to permit .arrow in \(bundleId)"
                )
                XCTAssertTrue(
                    detector.isSelectionCursorPermitted(.pointingHand, initialCategory: .iBeam, trigger: trigger, bundleIdentifier: bundleId),
                    "Expected \(trigger) with initial .iBeam to permit .pointingHand in \(bundleId)"
                )
                // Active resize / pan cursors remain rejected even if initial cursor was .iBeam.
                XCTAssertFalse(
                    detector.isSelectionCursorPermitted(.resize, initialCategory: .iBeam, trigger: trigger, bundleIdentifier: bundleId)
                )
                XCTAssertFalse(
                    detector.isSelectionCursorPermitted(.openHand, initialCategory: .iBeam, trigger: trigger, bundleIdentifier: bundleId)
                )
                XCTAssertFalse(
                    detector.isSelectionCursorPermitted(.closedHand, initialCategory: .iBeam, trigger: trigger, bundleIdentifier: bundleId)
                )
            }

            // Without explicit `.iBeam` initial cursor (e.g. Finder arrow drag or nil), strict rejection holds.
            XCTAssertFalse(
                detector.isSelectionCursorPermitted(.arrow, initialCategory: nil, trigger: .drag, bundleIdentifier: bundleId)
            )
            XCTAssertFalse(
                detector.isSelectionCursorPermitted(.arrow, initialCategory: .arrow, trigger: .drag, bundleIdentifier: bundleId)
            )
            XCTAssertFalse(
                detector.isSelectionCursorPermitted(.pointingHand, initialCategory: .unknown, trigger: .drag, bundleIdentifier: bundleId)
            )
        }
    }

    @MainActor
    func testRetina2xCustomIBeamNSCursorHotSpotScalingAndDigestParity() throws {
        // Construct a 2x Retina NSCursor: 32x32pt image backed by a 64x64px bitmap,
        // with the I-beam centered at pixel (32, 32) and hotSpot at point (16, 16).
        let pixelWidth = 64
        let pixelHeight = 64
        let rep2x = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: pixelWidth * 4,
            bitsPerPixel: 32
        ))
        rep2x.size = NSSize(width: 32, height: 32)

        for y in 0..<pixelHeight {
            for x in 0..<pixelWidth {
                let isTopOrBottomSerif = (y >= 4 && y <= 7 || y >= 36 && y <= 39) && (x >= 24 && x <= 39)
                let isStem = (y > 7 && y < 36) && (x >= 30 && x <= 33)
                let alpha: CGFloat = (isTopOrBottomSerif || isStem) ? 1.0 : 0.0
                rep2x.setColor(NSColor(deviceRed: 0, green: 0, blue: 0, alpha: alpha), atX: x, y: y)
            }
        }

        // Top-shifted asymmetric I-beam (pixel center y = 21.5 -> point hotSpot y = 11)
        // proves BOTH 2x point->pixel hotSpot scaling AND top-down memory orientation!
        let singleRepImage = NSImage(size: NSSize(width: 32, height: 32))
        singleRepImage.addRepresentation(rep2x)
        let retinaCursor = NSCursor(image: singleRepImage, hotSpot: NSPoint(x: 16, y: 11))

        let snapshot = try XCTUnwrap(CursorImageSnapshot.from(retinaCursor))
        XCTAssertEqual(snapshot.width, 64)
        XCTAssertEqual(snapshot.height, 64)
        XCTAssertEqual(snapshot.hotSpot.x, 32, accuracy: 0.5)
        XCTAssertEqual(snapshot.hotSpot.y, 22, accuracy: 0.5)

        // Geometric recognition MUST classify this unseeded 2x Retina custom I-beam as .iBeam.
        let detector = CursorDetector()
        XCTAssertEqual(detector.classify(snapshot), .iBeam)

        // A second cursor wrapping the same 2x bitmap inside a different multi-rep NSImage container
        // (simulating AppKit system NSCursor vs WindowServer NSCursor.currentSystem) must share the same digest.
        let multiRepImage = NSImage(size: NSSize(width: 32, height: 32))
        multiRepImage.addRepresentation(try XCTUnwrap(rep2x.copy() as? NSBitmapImageRep))
        let secondCursor = NSCursor(image: multiRepImage, hotSpot: NSPoint(x: 16, y: 11))
        let secondSnapshot = try XCTUnwrap(CursorImageSnapshot.from(secondCursor))
        XCTAssertEqual(snapshot.imageDigest, secondSnapshot.imageDigest)

        // A 2x Retina custom arrow (top-left hotspot at point (4, 4) -> pixel (8, 8)) must NOT be misclassified as .iBeam.
        let arrowRep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 64,
            pixelsHigh: 64,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 64 * 4,
            bitsPerPixel: 32
        ))
        arrowRep.size = NSSize(width: 32, height: 32)
        for y in 0..<64 {
            for x in 0..<64 {
                let inside = (y >= 8 && y <= 44) && (x >= 8 && x <= min(34, 8 + (y - 8) / 2))
                arrowRep.setColor(NSColor(deviceRed: 0, green: 0, blue: 0, alpha: inside ? 1.0 : 0.0), atX: x, y: y)
            }
        }
        let arrowImage = NSImage(size: NSSize(width: 32, height: 32))
        arrowImage.addRepresentation(arrowRep)
        let retinaArrow = NSCursor(image: arrowImage, hotSpot: NSPoint(x: 4, y: 4))
        let arrowSnapshot = try XCTUnwrap(CursorImageSnapshot.from(retinaArrow))
        XCTAssertEqual(arrowSnapshot.hotSpot.x, 8, accuracy: 0.5)
        XCTAssertEqual(arrowSnapshot.hotSpot.y, 8, accuracy: 0.5)
        XCTAssertNotEqual(detector.classify(arrowSnapshot), .iBeam)
    }

    private func makeBitmap(
        width: Int,
        height: Int,
        hotSpot: ScreenPoint,
        pixelIsOpaque: (Int, Int) -> Bool
    ) -> CursorImageSnapshot {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width where pixelIsOpaque(x, y) {
                let offset = (y * width + x) * 4
                bytes[offset] = 255
                bytes[offset + 1] = 255
                bytes[offset + 2] = 255
                bytes[offset + 3] = 255
            }
        }
        return CursorImageSnapshot(
            width: width,
            height: height,
            hotSpot: hotSpot,
            rgbaData: Data(bytes)
        )
    }
}
