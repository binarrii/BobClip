import BobClipCore
import CoreGraphics
import Foundation

/// Converts between Quartz global display coordinates (top-left origin on primary display,
/// used by `CGEvent.location`, `CGWindowBounds`, and `AXBoundsForRange`) and AppKit global
/// screen coordinates (bottom-left origin on primary display, used by `NSScreen` and `NSWindow`/`NSPanel`).
///
/// Canonical screen coordinate convention across `SelectionEngine` and `UISystem` is AppKit bottom-left.
public enum ScreenCoordinateConverter: Sendable {
    /// Returns the height of the primary display in points (the reference plane shared by Quartz and AppKit).
    public static func primaryScreenHeight() -> Double {
        Double(CGDisplayBounds(CGMainDisplayID()).height)
    }

    /// Converts a Quartz top-left global point into an AppKit bottom-left `ScreenPoint`.
    public static func quartzToAppKit(
        point: CGPoint,
        primaryScreenHeight: Double = primaryScreenHeight()
    ) -> ScreenPoint {
        ScreenPoint(
            x: Double(point.x),
            y: primaryScreenHeight - Double(point.y)
        )
    }

    /// Converts a Quartz top-left global rectangle into an AppKit bottom-left `ScreenRect`.
    public static func quartzToAppKit(
        rect: CGRect,
        primaryScreenHeight: Double = primaryScreenHeight()
    ) -> ScreenRect {
        ScreenRect(
            x: Double(rect.origin.x),
            y: primaryScreenHeight - (Double(rect.origin.y) + Double(rect.size.height)),
            width: Double(rect.size.width),
            height: Double(rect.size.height)
        )
    }

    /// Converts an AppKit bottom-left `ScreenPoint` into a Quartz top-left `CGPoint`.
    public static func appKitToQuartz(
        point: ScreenPoint,
        primaryScreenHeight: Double = primaryScreenHeight()
    ) -> CGPoint {
        CGPoint(
            x: point.x,
            y: primaryScreenHeight - point.y
        )
    }

    /// Converts an AppKit bottom-left `ScreenRect` into a Quartz top-left `CGRect`.
    public static func appKitToQuartz(
        rect: ScreenRect,
        primaryScreenHeight: Double = primaryScreenHeight()
    ) -> CGRect {
        CGRect(
            x: rect.x,
            y: primaryScreenHeight - (rect.y + rect.height),
            width: rect.width,
            height: rect.height
        )
    }
}
