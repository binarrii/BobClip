import AppKit
import BobClipCore
import XCTest
@testable import UISystem

final class PopupLayoutEngineTests: XCTestCase {
    private func makeAction(
        _ title: String,
        icon: IconSpecifier? = .symbol(name: "star"),
        presentation: PresentationMode = .automatic,
        showAsText: Bool = false
    ) -> PopupBarItemDescriptor {
        PopupBarItemDescriptor(
            kind: .action,
            title: title,
            icon: icon,
            presentation: presentation,
            showAsText: showAsText
        )
    }

    func testPresentationModeResolutionRespectsShowAsTextAndOverrides() {
        let config = PopupLayoutConfiguration(globalPresentation: .automatic, showActionLabels: false)
        let iconItem = makeAction("Search")
        let textForced = makeAction("Copy", showAsText: true)
        let explicitBoth = makeAction("Lookup", presentation: .iconAndText)
        let noIcon = makeAction("Custom", icon: nil, presentation: .iconOnly)

        XCTAssertEqual(PopupLayoutEngine.effectivePresentation(for: iconItem, configuration: config), .iconOnly)
        XCTAssertEqual(PopupLayoutEngine.effectivePresentation(for: textForced, configuration: config), .textOnly)
        XCTAssertEqual(PopupLayoutEngine.effectivePresentation(for: explicitBoth, configuration: config), .iconAndText)
        XCTAssertEqual(PopupLayoutEngine.effectivePresentation(for: noIcon, configuration: config), .textOnly)
    }

    func testPageBreaksSectionBreaksAndSeparatorTrimming() {
        let items: [PopupBarItemDescriptor] = [
            PopupBarItemDescriptor(kind: .separator, title: "sep-leading"),
            makeAction("Copy", showAsText: true),
            PopupBarItemDescriptor(kind: .separator, title: "sep-1"),
            PopupBarItemDescriptor(kind: .separator, title: "sep-dup"),
            makeAction("Paste", showAsText: true),
            PopupBarItemDescriptor(kind: .sectionBreak, title: "sec"),
            makeAction("Search"),
            PopupBarItemDescriptor(kind: .pageBreak, title: "page"),
            makeAction("Lookup"),
            PopupBarItemDescriptor(kind: .separator, title: "sep-trailing")
        ]

        let plan = PopupLayoutEngine.layout(
            items: items,
            configuration: PopupLayoutConfiguration(maxWidth: 600)
        )

        XCTAssertEqual(plan.pages.count, 2)
        // Page 0 has 2 rows (separated by sectionBreak)
        XCTAssertEqual(plan.pages[0].rows.count, 2)
        // Leading separator stripped; duplicate consecutive separator collapsed; More button added at end
        XCTAssertEqual(plan.pages[0].rows[0].slots.map(\.kind).count, 3) // Copy, sep, Paste
        if case .moreButton(let targetPage, _) = plan.pages[0].rows[1].slots.last?.kind {
            XCTAssertEqual(targetPage, 1)
        } else {
            XCTFail("Expected More button at end of page 0")
        }

        // Page 1 starts with previousPageButton, then Lookup; trailing separator stripped
        XCTAssertEqual(plan.pages[1].rows[0].slots.count, 2)
        if case .previousPageButton(let targetPage, _) = plan.pages[1].rows[0].slots[0].kind {
            XCTAssertEqual(targetPage, 0)
        } else {
            XCTFail("Expected previousPageButton at start of page 1")
        }
    }

    func testWidthAwareOverflowPaginationStaysWithinMaxWidth() {
        let items = (1...10).map { makeAction("Action\($0)", presentation: .iconAndText) }
        let maxWidth = 240.0
        let config = PopupLayoutConfiguration(maxWidth: maxWidth, popupSize: .normal)
        let plan = PopupLayoutEngine.layout(items: items, configuration: config)

        XCTAssertGreaterThan(plan.pages.count, 1)
        for page in plan.pages {
            XCTAssertLessThanOrEqual(page.width, maxWidth + 0.001)
        }
    }

    func testSubmenuPushPopAndKeyboardCursorWraparound() {
        let subAction1 = makeAction("Upper")
        let subAction2 = makeAction("Lower")
        let folder = PopupBarItemDescriptor(
            kind: .folder,
            title: "Case",
            icon: .symbol(name: "folder"),
            children: [subAction1, subAction2]
        )
        let actionCopy = makeAction("Copy", showAsText: true)
        let actionSearch = makeAction("Search")

        var nav = PopupMenuNavigationState(
            rootItems: [actionCopy, folder, actionSearch],
            configuration: PopupLayoutConfiguration(maxWidth: 500)
        )

        // Wraparound right -> selects 0, 1, 2, then wraps back to 0
        XCTAssertEqual(nav.handleKeyCommand(.moveRight), .movedSelection(slotId: actionCopy.id.uuidString))
        XCTAssertEqual(nav.handleKeyCommand(.moveRight), .movedSelection(slotId: folder.id.uuidString))
        XCTAssertEqual(nav.handleKeyCommand(.moveRight), .movedSelection(slotId: actionSearch.id.uuidString))
        XCTAssertEqual(nav.handleKeyCommand(.tab), .movedSelection(slotId: actionCopy.id.uuidString))

        // Wraparound left from 0 goes to last selectable item
        XCTAssertEqual(nav.handleKeyCommand(.moveLeft), .movedSelection(slotId: actionSearch.id.uuidString))

        // Move back to folder and push into submenu
        XCTAssertEqual(nav.handleKeyCommand(.backtab), .movedSelection(slotId: folder.id.uuidString))
        XCTAssertEqual(nav.handleKeyCommand(.moveDown), .openedFolder(folder.id))
        XCTAssertTrue(nav.isInSubmenu)
        XCTAssertEqual(nav.currentPlan.folderTitle, "Case")

        // Number key 2 inside submenu triggers second action (`Lower`)
        XCTAssertEqual(nav.handleKeyCommand(.number(2)), .triggerAction(subAction2))

        // Escape inside submenu pops back to root; Escape at root dismisses
        XCTAssertEqual(nav.handleKeyCommand(.escape), .closedFolder)
        XCTAssertFalse(nav.isInSubmenu)
        XCTAssertEqual(nav.handleKeyCommand(.escape), .dismiss)
    }

    func testGeometryClampingAndThemePalettes() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let nearTopBounds = CGRect(x: 920, y: 680, width: 60, height: 18)

        let placement = PopupGeometry.computePlacement(
            selectionBounds: nearTopBounds,
            anchorPoint: nil,
            bubbleSize: CGSize(width: 240, height: 42),
            caretHeight: 7,
            preferredPosition: .above,
            visibleFrame: visibleFrame
        )

        // Should flip below when too close to top of visibleFrame and clamp X inside visibleFrame
        XCTAssertEqual(placement.caretEdge, .top)
        XCTAssertGreaterThanOrEqual(placement.frame.minX, visibleFrame.minX)
        XCTAssertLessThanOrEqual(placement.frame.maxX, visibleFrame.maxX)
        XCTAssertGreaterThanOrEqual(placement.frame.minY, visibleFrame.minY)
        XCTAssertLessThanOrEqual(placement.frame.maxY, visibleFrame.maxY)

        XCTAssertFalse(PopupPalette(theme: .light, systemIsDark: true).isDark)
        XCTAssertTrue(PopupPalette(theme: .dark, systemIsDark: false).isDark)
        XCTAssertTrue(PopupPalette(theme: .auto, systemIsDark: true).isDark)
        XCTAssertFalse(PopupPalette(theme: .autoInverse, systemIsDark: true).isDark)
    }

    func testQuartzToAppKitCoordinateConversionSingleAndMultiMonitor() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let secondaryRight = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let primaryHeight = PopupGeometry.primaryScreenHeight(screenFrames: [secondaryRight, primary])
        XCTAssertEqual(primaryHeight, 900)

        // Quartz top-left (x: 100, y: 50, w: 80, h: 20) -> AppKit bottom-left (y = 900 - 70 = 830)
        let quartzRect = CGRect(x: 100, y: 50, width: 80, height: 20)
        let appKitRect = PopupGeometry.appKitRect(fromQuartz: quartzRect, primaryScreenHeight: primaryHeight)
        XCTAssertEqual(appKitRect, CGRect(x: 100, y: 830, width: 80, height: 20))

        // Quartz point near top of primary screen -> near top of AppKit primary screen
        let quartzPt = CGPoint(x: 300, y: 120)
        let appKitPt = PopupGeometry.appKitPoint(fromQuartz: quartzPt, primaryScreenHeight: primaryHeight)
        XCTAssertEqual(appKitPt, CGPoint(x: 300, y: 780))

        // Verify placement above converted AppKit rect near top of screen flips below cleanly
        let placement = PopupGeometry.computePlacement(
            selectionBounds: appKitRect,
            anchorPoint: nil,
            bubbleSize: CGSize(width: 200, height: 40),
            caretHeight: 7,
            preferredPosition: .above,
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)
        )
        XCTAssertEqual(placement.caretEdge, .top)
        XCTAssertLessThan(placement.frame.maxY, appKitRect.minY)
    }

    func testCompactPopupMetricsAndSingleIconBubbleDimensions() {
        let small = PopupMetrics(size: .small)
        let normal = PopupMetrics(size: .normal)
        let large = PopupMetrics(size: .large)
        let extraLarge = PopupMetrics(size: .extraLarge)

        XCTAssertEqual(normal.padding, 3)
        XCTAssertEqual(normal.buttonHeight, 26)
        XCTAssertLessThan(small.buttonHeight, normal.buttonHeight)
        XCTAssertLessThan(normal.buttonHeight, large.buttonHeight)
        XCTAssertLessThan(large.buttonHeight, extraLarge.buttonHeight)

        let item = makeAction("NextAI Translator", presentation: .iconOnly)
        let config = PopupLayoutConfiguration(
            popupSize: .normal,
            itemSpacing: Double(normal.itemSpacing),
            horizontalPadding: Double(normal.padding)
        )
        let plan = PopupLayoutEngine.layout(items: [item], configuration: config)
        XCTAssertEqual(plan.pages.count, 1)
        XCTAssertEqual(plan.pages[0].width, 34)
        XCTAssertEqual(plan.pages[0].height, 32)
    }

    @MainActor
    func testSanitizedSelectionBoundsRejectsBogusChromiumRectsAndKeepsValidRects() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let secondary = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let screens = [primary, secondary]
        let anchorOnPrimary = CGPoint(x: 500, y: 450)

        // Valid word selection rect on primary screen is preserved.
        let validWord = CGRect(x: 470, y: 440, width: 70, height: 18)
        XCTAssertEqual(
            PopupPanelController.sanitizedSelectionBounds(validWord, anchorPoint: anchorOnPrimary, screenFrames: screens),
            validWord
        )

        // Zero-sized, NaN/infinite, off-screen, whole-screen webarea, and wrong-display rects fall back to nil (anchorPoint).
        XCTAssertNil(PopupPanelController.sanitizedSelectionBounds(.zero, anchorPoint: anchorOnPrimary, screenFrames: screens))
        XCTAssertNil(PopupPanelController.sanitizedSelectionBounds(CGRect(x: CGFloat.nan, y: 100, width: 40, height: 20), anchorPoint: anchorOnPrimary, screenFrames: screens))
        XCTAssertNil(PopupPanelController.sanitizedSelectionBounds(CGRect(x: -5000, y: -5000, width: 60, height: 20), anchorPoint: anchorOnPrimary, screenFrames: screens))
        XCTAssertNil(PopupPanelController.sanitizedSelectionBounds(CGRect(x: 0, y: 0, width: 1600, height: 850), anchorPoint: anchorOnPrimary, screenFrames: screens))
        XCTAssertNil(PopupPanelController.sanitizedSelectionBounds(CGRect(x: 1600, y: 400, width: 80, height: 20), anchorPoint: anchorOnPrimary, screenFrames: screens))

        // Empty-selection (collapsed caret / Paste-only) mode preserves narrow caret rects,
        // rejects wide input container frames when a mouse anchor is available, and still allows
        // wide selections when visible text is selected.
        let narrowCaret = CGRect(x: 81, y: 440, width: 2, height: 20)
        XCTAssertEqual(
            PopupPanelController.sanitizedSelectionBounds(
                narrowCaret,
                anchorPoint: anchorOnPrimary,
                screenFrames: screens,
                hasVisibleText: false
            ),
            narrowCaret
        )
        let wideInputBox = CGRect(x: 81, y: 430, width: 889, height: 38)
        XCTAssertNil(
            PopupPanelController.sanitizedSelectionBounds(
                wideInputBox,
                anchorPoint: anchorOnPrimary,
                screenFrames: screens,
                hasVisibleText: false
            )
        )
        XCTAssertEqual(
            PopupPanelController.sanitizedSelectionBounds(
                wideInputBox,
                anchorPoint: anchorOnPrimary,
                screenFrames: screens,
                hasVisibleText: true
            ),
            wideInputBox
        )

        // Hidden 1x1 and off-pointer 1x16 Monaco/CodeMirror proxy rects are rejected on visible selections.
        XCTAssertNil(
            PopupPanelController.sanitizedSelectionBounds(
                CGRect(x: 10, y: 10, width: 1, height: 1),
                anchorPoint: anchorOnPrimary,
                screenFrames: screens,
                hasVisibleText: true,
                trigger: .multiClick
            )
        )
        XCTAssertNil(
            PopupPanelController.sanitizedSelectionBounds(
                CGRect(x: 10, y: 880, width: 1, height: 16),
                anchorPoint: anchorOnPrimary,
                screenFrames: screens,
                hasVisibleText: true,
                trigger: .multiClick
            )
        )

        // Stationary single-point clicks reject rects vertically disjoint from anchorPoint (e.g. Quartz (0,0) -> AppKit top-left).
        XCTAssertNil(
            PopupPanelController.sanitizedSelectionBounds(
                CGRect(x: 0, y: 880, width: 220, height: 20),
                anchorPoint: anchorOnPrimary,
                screenFrames: screens,
                hasVisibleText: true,
                trigger: .multiClick
            )
        )
    }

    func testTripleClickAndWideSelectionPlacementFollowsPointerAnchor() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let bubbleSize = CGSize(width: 220, height: 34)
        let caretHeight: CGFloat = 5

        // 1. Triple-click on left and right sides of a full-width line follows anchorPoint.x instead of bounds.midX (560).
        let fullLineBounds = CGRect(x: 80, y: 500, width: 960, height: 22)
        let leftClickPlacement = PopupGeometry.computePlacement(
            selectionBounds: fullLineBounds,
            anchorPoint: CGPoint(x: 140, y: 510),
            bubbleSize: bubbleSize,
            caretHeight: caretHeight,
            preferredPosition: .above,
            visibleFrame: visibleFrame,
            prefersPointerTracking: true
        )
        XCTAssertEqual(leftClickPlacement.frame.minX + leftClickPlacement.caretOffsetX, 140, accuracy: 0.5)
        XCTAssertEqual(leftClickPlacement.frame.minY, 528, accuracy: 0.5)

        let rightClickPlacement = PopupGeometry.computePlacement(
            selectionBounds: fullLineBounds,
            anchorPoint: CGPoint(x: 920, y: 510),
            bubbleSize: bubbleSize,
            caretHeight: caretHeight,
            preferredPosition: .above,
            visibleFrame: visibleFrame,
            prefersPointerTracking: true
        )
        XCTAssertEqual(rightClickPlacement.frame.minX + rightClickPlacement.caretOffsetX, 920, accuracy: 0.5)
        XCTAssertEqual(rightClickPlacement.frame.midX, 920, accuracy: 0.5)

        // 2. Triple-click in blank right margin of a short line stays at cursor X (520) instead of jumping left to 125.
        let shortLineBounds = CGRect(x: 80, y: 500, width: 90, height: 22)
        let marginClickPlacement = PopupGeometry.computePlacement(
            selectionBounds: shortLineBounds,
            anchorPoint: CGPoint(x: 520, y: 510),
            bubbleSize: bubbleSize,
            caretHeight: caretHeight,
            preferredPosition: .above,
            visibleFrame: visibleFrame,
            prefersPointerTracking: true
        )
        XCTAssertEqual(marginClickPlacement.frame.minX + marginClickPlacement.caretOffsetX, 520, accuracy: 0.5)
        XCTAssertEqual(marginClickPlacement.frame.midX, 520, accuracy: 0.5)

        // 3. Triple-click on a lower line of a tall wrapped paragraph anchors vertically near the clicked line (430) rather than line 1 (546).
        let multiLineBounds = CGRect(x: 80, y: 400, width: 880, height: 140)
        let lowerLinePlacement = PopupGeometry.computePlacement(
            selectionBounds: multiLineBounds,
            anchorPoint: CGPoint(x: 210, y: 430),
            bubbleSize: bubbleSize,
            caretHeight: caretHeight,
            preferredPosition: .above,
            visibleFrame: visibleFrame,
            prefersPointerTracking: true
        )
        XCTAssertEqual(lowerLinePlacement.frame.minX + lowerLinePlacement.caretOffsetX, 210, accuracy: 0.5)
        XCTAssertEqual(lowerLinePlacement.frame.minY, 450, accuracy: 0.5)

        // 4. Single line whose trailing newline expanded bounds downward to 2 lines hugs the clicked line when placed below.
        let trailingNewlineBounds = CGRect(x: 80, y: 478, width: 880, height: 44)
        let belowPlacement = PopupGeometry.computePlacement(
            selectionBounds: trailingNewlineBounds,
            anchorPoint: CGPoint(x: 180, y: 510),
            bubbleSize: bubbleSize,
            caretHeight: caretHeight,
            preferredPosition: .below,
            visibleFrame: visibleFrame,
            prefersPointerTracking: true
        )
        XCTAssertEqual(belowPlacement.caretEdge, .top)
        XCTAssertEqual(belowPlacement.frame.maxY, 490, accuracy: 0.5)

        // 5. Compact double-clicked word still centers on bounds.midX (232), while wide non-triple selection clamps to anchorPoint.x.
        let compactWordBounds = CGRect(x: 200, y: 500, width: 64, height: 20)
        let doubleClickWordPlacement = PopupGeometry.computePlacement(
            selectionBounds: compactWordBounds,
            anchorPoint: CGPoint(x: 216, y: 510),
            bubbleSize: bubbleSize,
            caretHeight: caretHeight,
            preferredPosition: .above,
            visibleFrame: visibleFrame,
            prefersPointerTracking: false
        )
        XCTAssertEqual(doubleClickWordPlacement.frame.minX + doubleClickWordPlacement.caretOffsetX, 232, accuracy: 0.5)

        let wideSelectionBounds = CGRect(x: 100, y: 500, width: 420, height: 20)
        let wideNonTriplePlacement = PopupGeometry.computePlacement(
            selectionBounds: wideSelectionBounds,
            anchorPoint: CGPoint(x: 160, y: 510),
            bubbleSize: bubbleSize,
            caretHeight: caretHeight,
            preferredPosition: .above,
            visibleFrame: visibleFrame,
            prefersPointerTracking: false
        )
        XCTAssertEqual(wideNonTriplePlacement.frame.minX + wideNonTriplePlacement.caretOffsetX, 160, accuracy: 0.5)
    }

    @MainActor
    func testCJKLabelsNeverTruncateAcrossAllPopupSizesAndPresentationModes() {
        let titles = ["拷贝", "剪切", "粘贴", "打开链接"]

        for size in PopupSize.allCases {
            let metrics = PopupMetrics(size: size)
            let font = NSFont.systemFont(ofSize: metrics.fontSize, weight: .medium)

            for title in titles {
                let label = NSTextField(labelWithString: title)
                label.font = font
                let requiredTextWidth = Double(label.fittingSize.width)

                let textOnlyItem = PopupBarItemDescriptor(
                    kind: .action,
                    title: title,
                    icon: .symbol(name: "doc.on.doc"),
                    presentation: .textOnly
                )
                let textSlotWidth = PopupLayoutEngine.estimatedSlotWidth(
                    for: textOnlyItem,
                    presentation: .textOnly,
                    popupSize: size
                )
                XCTAssertGreaterThanOrEqual(
                    textSlotWidth - 6.0,
                    requiredTextWidth,
                    "Text-only slot for '\(title)' at \(size) truncated (\(textSlotWidth - 6.0) < \(requiredTextWidth))"
                )

                let iconAndTextSlotWidth = PopupLayoutEngine.estimatedSlotWidth(
                    for: textOnlyItem,
                    presentation: .iconAndText,
                    popupSize: size
                )
                let requiredIconAndTextWidth = Double(metrics.iconPointSize) + 3.0 + requiredTextWidth
                XCTAssertGreaterThanOrEqual(
                    iconAndTextSlotWidth - 6.0,
                    requiredIconAndTextWidth,
                    "Icon+text slot for '\(title)' at \(size) truncated (\(iconAndTextSlotWidth - 6.0) < \(requiredIconAndTextWidth))"
                )
            }
        }

        // Global iconOnly overrides showAsText when an icon is available.
        let showAsTextWithIcon = makeAction("拷贝", icon: .symbol(name: "doc.on.doc"), showAsText: true)
        XCTAssertEqual(
            PopupLayoutEngine.effectivePresentation(
                for: showAsTextWithIcon,
                configuration: PopupLayoutConfiguration(globalPresentation: .iconOnly)
            ),
            .iconOnly
        )

        // Holding Shift expands text slot width to fit localized alternateTitle + modifier badge.
        let shiftItem = PopupBarItemDescriptor(
            kind: .action,
            title: "拷贝",
            alternateTitle: "拷贝纯文本",
            modifierBadge: "⇧",
            icon: .symbol(name: "doc.on.doc"),
            presentation: .textOnly
        )
        let normalWidth = PopupLayoutEngine.estimatedSlotWidth(for: shiftItem, presentation: .textOnly, popupSize: .normal)
        let shiftWidth = PopupLayoutEngine.estimatedSlotWidth(
            for: shiftItem,
            presentation: .textOnly,
            popupSize: .normal,
            activeModifiers: [.shift]
        )
        XCTAssertGreaterThan(shiftWidth, normalWidth)
    }
}
