import AppKit
import BobClipCore
import Foundation

/// Visual sizing tokens derived from `PopupSize`.
public struct PopupMetrics: Sendable, Equatable {
    public var buttonHeight: CGFloat
    public var iconPointSize: CGFloat
    public var fontSize: CGFloat
    public var cornerRadius: CGFloat
    public var caretWidth: CGFloat
    public var caretHeight: CGFloat
    public var padding: CGFloat
    public var itemSpacing: CGFloat

    public init(size: PopupSize) {
        switch size {
        case .small:
            buttonHeight = 22
            iconPointSize = 14
            fontSize = 11
            cornerRadius = 6
            caretWidth = 10
            caretHeight = 5
            padding = 2
            itemSpacing = 2
        case .normal:
            buttonHeight = 26
            iconPointSize = 16
            fontSize = 12
            cornerRadius = 7
            caretWidth = 11
            caretHeight = 5
            padding = 3
            itemSpacing = 2
        case .large:
            buttonHeight = 32
            iconPointSize = 19
            fontSize = 13.5
            cornerRadius = 8
            caretWidth = 12
            caretHeight = 6
            padding = 3.5
            itemSpacing = 3
        case .extraLarge:
            buttonHeight = 38
            iconPointSize = 23
            fontSize = 15
            cornerRadius = 9
            caretWidth = 14
            caretHeight = 7
            padding = 4
            itemSpacing = 4
        }
    }
}

/// Resolved color palette for light/dark popup themes.
public struct PopupPalette: Sendable, Equatable {
    public var isDark: Bool
    public var backgroundHex: String
    public var borderHex: String
    public var foregroundHex: String
    public var secondaryForegroundHex: String
    public var highlightFillHex: String
    public var separatorHex: String

    public init(theme: PopupTheme, systemIsDark: Bool) {
        let dark: Bool
        switch theme {
        case .light: dark = false
        case .dark: dark = true
        case .auto: dark = systemIsDark
        case .autoInverse: dark = !systemIsDark
        }
        self.isDark = dark
        if dark {
            backgroundHex = "#1E1E22F2"
            borderHex = "#FFFFFF26"
            foregroundHex = "#F5F5F7"
            secondaryForegroundHex = "#A1A1AA"
            highlightFillHex = "#FFFFFF24"
            separatorHex = "#FFFFFF22"
        } else {
            backgroundHex = "#FFFFFFF5"
            borderHex = "#0000001F"
            foregroundHex = "#1C1C1E"
            secondaryForegroundHex = "#6E6E73"
            highlightFillHex = "#00000014"
            separatorHex = "#0000001C"
        }
    }

    @MainActor
    public var backgroundColor: NSColor {
        IconRenderer.nsColor(fromHex: backgroundHex) ?? (isDark ? .windowBackgroundColor : .white)
    }

    @MainActor
    public var borderColor: NSColor {
        IconRenderer.nsColor(fromHex: borderHex) ?? .separatorColor
    }

    @MainActor
    public var foregroundColor: NSColor {
        IconRenderer.nsColor(fromHex: foregroundHex) ?? .labelColor
    }

    @MainActor
    public var secondaryForegroundColor: NSColor {
        IconRenderer.nsColor(fromHex: secondaryForegroundHex) ?? .secondaryLabelColor
    }

    @MainActor
    public var highlightColor: NSColor {
        IconRenderer.nsColor(fromHex: highlightFillHex) ?? .selectedContentBackgroundColor
    }

    @MainActor
    public var separatorColor: NSColor {
        IconRenderer.nsColor(fromHex: separatorHex) ?? .separatorColor
    }

    @MainActor
    public static func currentSystemIsDark() -> Bool {
        let match = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua
    }
}

/// Which side of the popup bubble points toward the text selection.
public enum PopupCaretEdge: String, Sendable, Equatable {
    case bottom
    case top
    case none
}

/// Computed screen frame and caret placement for the floating popup panel.
public struct PopupPlacement: Sendable, Equatable {
    public var frame: CGRect
    public var caretEdge: PopupCaretEdge
    public var caretOffsetX: CGFloat

    public init(frame: CGRect, caretEdge: PopupCaretEdge, caretOffsetX: CGFloat) {
        self.frame = frame
        self.caretEdge = caretEdge
        self.caretOffsetX = caretOffsetX
    }
}

/// Coordinate system of incoming screen points and rectangles.
public enum PopupCoordinateSpace: Sendable, Equatable {
    /// Canonical AppKit global screen coordinates (origin at primary screen bottom-left, +Y up).
    case appKit
    /// Quartz / CGEvent / Accessibility screen coordinates (origin at primary screen top-left, +Y down).
    case quartz
}

/// Pure screen-clamping and caret-alignment geometry for positioning the popup bubble.
public enum PopupGeometry: Sendable {
    /// Returns the primary display height used to convert between Quartz top-left and AppKit bottom-left coordinates.
    public static func primaryScreenHeight(screenFrames: [CGRect]) -> CGFloat {
        if let primary = screenFrames.first(where: { $0.origin == .zero }) {
            return primary.height
        }
        return screenFrames.first?.height ?? 0
    }

    /// Converts a Quartz top-left screen point to AppKit bottom-left screen coordinates.
    public static func appKitPoint(fromQuartz point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    /// Converts a Quartz top-left screen rect (`CGEvent` / `AXBoundsForRange`) to AppKit bottom-left screen coordinates.
    public static func appKitRect(fromQuartz rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    public static func computePlacement(
        selectionBounds: CGRect?,
        anchorPoint: CGPoint?,
        bubbleSize: CGSize,
        caretHeight: CGFloat,
        preferredPosition: PopupPosition,
        visibleFrame: CGRect,
        cornerRadius: CGFloat = 10,
        edgeMargin: CGFloat = 8,
        selectionGap: CGFloat = 6,
        prefersPointerTracking: Bool = false
    ) -> PopupPlacement {
        let totalSize = CGSize(width: bubbleSize.width, height: bubbleSize.height + caretHeight)

        let targetX: CGFloat
        let targetAboveY: CGFloat
        let targetBelowY: CGFloat

        if let bounds = selectionBounds, !bounds.isNull, bounds.width > 0 || bounds.height > 0 {
            if let anchor = anchorPoint {
                if prefersPointerTracking {
                    targetX = anchor.x
                } else if bounds.width <= 120,
                          bounds.height <= 36,
                          anchor.x >= bounds.minX - 24,
                          anchor.x <= bounds.maxX + 24 {
                    targetX = bounds.midX
                } else {
                    targetX = min(max(anchor.x, bounds.minX), bounds.maxX)
                }
            } else {
                targetX = bounds.midX
            }

            var effectiveMinY = bounds.minY
            var effectiveMaxY = bounds.maxY
            if let anchor = anchorPoint,
               anchor.y >= bounds.minY - 24,
               anchor.y <= bounds.maxY + 24 {
                if bounds.height > 52 {
                    let halfLineBand: CGFloat = 14
                    effectiveMinY = max(bounds.minY, anchor.y - halfLineBand)
                    effectiveMaxY = min(bounds.maxY, anchor.y + halfLineBand)
                } else if prefersPointerTracking,
                          bounds.height >= 34,
                          (bounds.maxY - anchor.y) <= 26,
                          (anchor.y - bounds.minY) >= 22 {
                    effectiveMinY = max(bounds.minY, anchor.y - 14)
                }
            }

            targetAboveY = effectiveMaxY + selectionGap
            targetBelowY = effectiveMinY - totalSize.height - selectionGap
        } else if let anchor = anchorPoint {
            targetX = anchor.x
            targetAboveY = anchor.y + selectionGap
            targetBelowY = anchor.y - totalSize.height - selectionGap
        } else {
            targetX = visibleFrame.midX
            targetAboveY = visibleFrame.midY
            targetBelowY = visibleFrame.midY - totalSize.height
        }

        // Clamp horizontal origin within visibleFrame
        let minOriginX = visibleFrame.minX + edgeMargin
        let maxOriginX = max(minOriginX, visibleFrame.maxX - totalSize.width - edgeMargin)
        let originX = max(minOriginX, min(maxOriginX, targetX - totalSize.width / 2.0))

        // Choose vertical placement and flip automatically if clipped
        let minOriginY = visibleFrame.minY + edgeMargin
        let maxOriginY = max(minOriginY, visibleFrame.maxY - totalSize.height - edgeMargin)

        let originY: CGFloat
        let caretEdge: PopupCaretEdge

        switch preferredPosition {
        case .above:
            if targetAboveY <= maxOriginY {
                originY = max(minOriginY, targetAboveY)
                caretEdge = .bottom
            } else if targetBelowY >= minOriginY {
                originY = min(maxOriginY, targetBelowY)
                caretEdge = .top
            } else {
                originY = max(minOriginY, min(maxOriginY, targetAboveY))
                caretEdge = .bottom
            }

        case .below:
            if targetBelowY >= minOriginY {
                originY = min(maxOriginY, targetBelowY)
                caretEdge = .top
            } else if targetAboveY <= maxOriginY {
                originY = max(minOriginY, targetAboveY)
                caretEdge = .bottom
            } else {
                originY = max(minOriginY, min(maxOriginY, targetBelowY))
                caretEdge = .top
            }
        }

        let minCaretX = cornerRadius + 10
        let maxCaretX = max(minCaretX, totalSize.width - cornerRadius - 10)
        let caretOffsetX = max(minCaretX, min(maxCaretX, targetX - originX))

        return PopupPlacement(
            frame: CGRect(origin: CGPoint(x: originX, y: originY), size: totalSize),
            caretEdge: caretEdge,
            caretOffsetX: caretOffsetX
        )
    }
}
