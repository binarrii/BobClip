import AppKit
import BobClipCore
import Foundation

/// Optional package context providing disk base URL or in-memory files for local/bundle icons.
public struct PopupPackageIconContext: Sendable, Equatable, Hashable {
    public var packageBaseURL: URL?
    public var filesByRelativePath: [String: Data]

    public init(packageBaseURL: URL? = nil, filesByRelativePath: [String: Data] = [:]) {
        self.packageBaseURL = packageBaseURL
        self.filesByRelativePath = filesByRelativePath
    }

    /// Safely resolves a relative path inside `filesByRelativePath`, rejecting absolute or traversal paths.
    public func assetData(for relativePath: String) -> Data? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~") else {
            return nil
        }
        let cleaned = trimmed.hasPrefix("./") ? String(trimmed.dropFirst(2)) : trimmed
        let components = cleaned.split(separator: "/").map(String.init)
        guard !components.contains("..") else { return nil }

        if let exact = filesByRelativePath[cleaned] ?? filesByRelativePath[trimmed] {
            return exact
        }
        let lower = cleaned.lowercased()
        if let matched = filesByRelativePath.first(where: { key, _ in
            let normalizedKey = key.hasPrefix("./") ? String(key.dropFirst(2)) : key
            return normalizedKey.lowercased() == lower
        }) {
            return matched.value
        }
        return nil
    }
}

/// Input descriptor for a single item rendered inside the floating popup bar.
public struct PopupBarItemDescriptor: Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var layoutItemId: UUID
    public var kind: LayoutItemKind
    public var title: String
    public var alternateTitle: String?
    public var modifierBadge: String?
    public var icon: IconSpecifier?
    public var packageBaseURL: URL? {
        get { iconContext?.packageBaseURL }
        set {
            if let newValue {
                var ctx = iconContext ?? PopupPackageIconContext()
                ctx.packageBaseURL = newValue
                iconContext = ctx
            } else {
                iconContext?.packageBaseURL = nil
            }
        }
    }
    public var iconContext: PopupPackageIconContext?
    public var colorHex: String?
    public var presentation: PresentationMode
    public var showAsText: Bool
    public var isEnabled: Bool
    public var children: [PopupBarItemDescriptor]

    public init(
        id: UUID = UUID(),
        layoutItemId: UUID? = nil,
        kind: LayoutItemKind = .action,
        title: String,
        alternateTitle: String? = nil,
        modifierBadge: String? = nil,
        icon: IconSpecifier? = nil,
        packageBaseURL: URL? = nil,
        iconContext: PopupPackageIconContext? = nil,
        colorHex: String? = nil,
        presentation: PresentationMode = .automatic,
        showAsText: Bool = false,
        isEnabled: Bool = true,
        children: [PopupBarItemDescriptor] = []
    ) {
        self.id = id
        self.layoutItemId = layoutItemId ?? id
        self.kind = kind
        self.title = title
        self.alternateTitle = alternateTitle
        self.modifierBadge = modifierBadge
        self.icon = icon
        if let iconContext {
            var merged = iconContext
            if merged.packageBaseURL == nil {
                merged.packageBaseURL = packageBaseURL
            }
            self.iconContext = merged
        } else if let packageBaseURL {
            self.iconContext = PopupPackageIconContext(packageBaseURL: packageBaseURL)
        } else {
            self.iconContext = nil
        }
        self.colorHex = colorHex
        self.presentation = presentation
        self.showAsText = showAsText
        self.isEnabled = isEnabled
        self.children = children
    }

    public init(
        from layoutItem: LayoutItemModel,
        defaultTitle: String? = nil,
        alternateTitle: String? = nil,
        modifierBadge: String? = nil,
        defaultIcon: IconSpecifier? = nil,
        packageBaseURL: URL? = nil,
        iconContext: PopupPackageIconContext? = nil,
        showAsText: Bool = false
    ) {
        self.id = layoutItem.id
        self.layoutItemId = layoutItem.id
        self.kind = layoutItem.kind
        self.title = layoutItem.customTitle ?? defaultTitle ?? layoutItem.canonical
        self.alternateTitle = alternateTitle
        self.modifierBadge = modifierBadge
        let fallbackIcon: IconSpecifier? = layoutItem.kind == .folder
            ? .symbol(name: "folder")
            : IconSpecifier.defaultBuiltInIcon(forCanonical: layoutItem.canonical)
        self.icon = layoutItem.customIcon ?? defaultIcon ?? fallbackIcon
        if let iconContext {
            var merged = iconContext
            if merged.packageBaseURL == nil {
                merged.packageBaseURL = packageBaseURL
            }
            self.iconContext = merged
        } else if let packageBaseURL {
            self.iconContext = PopupPackageIconContext(packageBaseURL: packageBaseURL)
        } else {
            self.iconContext = nil
        }
        self.colorHex = layoutItem.options["colorHex"]?.stringValue
        self.presentation = layoutItem.presentation
        self.showAsText = showAsText
        self.isEnabled = layoutItem.enabled && !layoutItem.isTrashed
        self.children = layoutItem.children
            .filter { $0.enabled && !$0.isTrashed }
            .sorted { $0.sortKey < $1.sortKey }
            .map { PopupBarItemDescriptor(from: $0, packageBaseURL: packageBaseURL, iconContext: iconContext) }
    }
}

/// Configuration controlling layout sizing, overflow pagination, and label presentation.
public struct PopupLayoutConfiguration: Sendable, Equatable {
    public var maxWidth: Double
    public var maxActionsPerRow: Int
    public var popupSize: PopupSize
    public var globalPresentation: PresentationMode
    public var showActionLabels: Bool
    public var itemSpacing: Double
    public var horizontalPadding: Double
    public var activeModifiers: ModifierFlags

    public init(
        maxWidth: Double = 520,
        maxActionsPerRow: Int = 0,
        popupSize: PopupSize = .normal,
        globalPresentation: PresentationMode = .automatic,
        showActionLabels: Bool = false,
        itemSpacing: Double = 2,
        horizontalPadding: Double = 3,
        activeModifiers: ModifierFlags = []
    ) {
        self.maxWidth = max(120, maxWidth)
        self.maxActionsPerRow = max(0, maxActionsPerRow)
        self.popupSize = popupSize
        self.globalPresentation = globalPresentation
        self.showActionLabels = showActionLabels
        self.itemSpacing = max(0, itemSpacing)
        self.horizontalPadding = max(0, horizontalPadding)
        self.activeModifiers = activeModifiers
    }
}

/// Semantic kind of a slot inside a laid-out popup row.
public enum PopupSlotKind: Sendable, Equatable, Hashable {
    case action(PopupBarItemDescriptor)
    case folder(PopupBarItemDescriptor)
    case separator
    case backButton(title: String)
    case moreButton(targetPageIndex: Int, title: String)
    case previousPageButton(targetPageIndex: Int, title: String)

    public var isSelectable: Bool {
        switch self {
        case .separator:
            return false
        case .action(let item), .folder(let item):
            return item.isEnabled
        case .backButton, .moreButton, .previousPageButton:
            return true
        }
    }

    public var itemDescriptor: PopupBarItemDescriptor? {
        switch self {
        case .action(let item), .folder(let item):
            return item
        case .separator, .backButton, .moreButton, .previousPageButton:
            return nil
        }
    }
}

/// Single positioned element inside a popup row.
public struct PopupRenderedSlot: Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var kind: PopupSlotKind
    public var resolvedPresentation: PresentationMode
    public var estimatedWidth: Double
    public var shortcutNumber: Int?

    public var isSelectable: Bool { kind.isSelectable }

    public init(
        id: String,
        kind: PopupSlotKind,
        resolvedPresentation: PresentationMode,
        estimatedWidth: Double,
        shortcutNumber: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.resolvedPresentation = resolvedPresentation
        self.estimatedWidth = estimatedWidth
        self.shortcutNumber = shortcutNumber
    }
}

/// Single horizontal row of slots on a popup page.
public struct PopupRowLayout: Sendable, Equatable {
    public var slots: [PopupRenderedSlot]
    public var width: Double

    public init(slots: [PopupRenderedSlot], width: Double) {
        self.slots = slots
        self.width = width
    }
}

/// One paginated screen of popup rows.
public struct PopupPageLayout: Sendable, Equatable {
    public var pageIndex: Int
    public var rows: [PopupRowLayout]
    public var width: Double
    public var height: Double

    public init(pageIndex: Int, rows: [PopupRowLayout], width: Double, height: Double) {
        self.pageIndex = pageIndex
        self.rows = rows
        self.width = width
        self.height = height
    }

    public var allSlots: [PopupRenderedSlot] {
        rows.flatMap(\.slots)
    }

    public var selectableSlots: [PopupRenderedSlot] {
        allSlots.filter(\.isSelectable)
    }
}

/// Complete paginated layout computed by `PopupLayoutEngine`.
public struct PopupLayoutPlan: Sendable, Equatable {
    public var pages: [PopupPageLayout]
    public var isSubmenu: Bool
    public var folderTitle: String?

    public init(pages: [PopupPageLayout], isSubmenu: Bool = false, folderTitle: String? = nil) {
        self.pages = pages
        self.isSubmenu = isSubmenu
        self.folderTitle = folderTitle
    }
}

/// Keyboard commands supported by `PopupMenuNavigationState`.
public enum PopupKeyboardCommand: Sendable, Equatable {
    case moveLeft
    case moveRight
    case moveUp
    case moveDown
    case selectCurrent
    case escape
    case tab
    case backtab
    case number(Int)
}

/// Result of dispatching a keyboard command against `PopupMenuNavigationState`.
public enum PopupNavigationOutcome: Sendable, Equatable {
    case none
    case movedSelection(slotId: String)
    case openedFolder(UUID)
    case closedFolder
    case changedPage(Int)
    case triggerAction(PopupBarItemDescriptor)
    case dismiss
}

/// Pure, testable layout and pagination engine for the floating popup bar and nested submenus.
public enum PopupLayoutEngine: Sendable {
    public static func effectivePresentation(
        for item: PopupBarItemDescriptor,
        configuration: PopupLayoutConfiguration
    ) -> PresentationMode {
        if item.presentation != .automatic {
            if item.presentation == .iconOnly && item.icon == nil {
                return .textOnly
            }
            return item.presentation
        }
        if item.icon == nil {
            return .textOnly
        }
        if configuration.globalPresentation != .automatic {
            return configuration.globalPresentation
        }
        if item.showAsText {
            return configuration.showActionLabels ? .iconAndText : .textOnly
        }
        return configuration.showActionLabels ? .iconAndText : .iconOnly
    }

    /// Computes the exact rendered label string for an item under the active modifier keys.
    public static func resolvedDisplayTitle(
        for item: PopupBarItemDescriptor,
        activeModifiers: ModifierFlags = []
    ) -> String {
        let useAlternate = !activeModifiers.isEmpty
            && (activeModifiers.contains(.shift) || activeModifiers.contains(.option))
        let baseTitle = (useAlternate ? item.alternateTitle : nil) ?? item.title
        if useAlternate, let badge = item.modifierBadge, !badge.isEmpty {
            return "\(baseTitle) (\(badge))"
        }
        return baseTitle
    }

    /// Measures exact single-line `NSTextField` label width (including AppKit's 4pt internal cell margin)
    /// so CJK, emoji, and wide glyphs never truncate prematurely to `...`.
    public static func measuredLabelWidth(_ text: String, fontSize: CGFloat) -> Double {
        guard !text.isEmpty else { return 0 }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let rawWidth = (text as NSString).size(withAttributes: [.font: font]).width
        return ceil(Double(rawWidth)) + 4.0
    }

    public static func estimatedSlotWidth(
        for item: PopupBarItemDescriptor,
        presentation: PresentationMode,
        popupSize: PopupSize,
        activeModifiers: ModifierFlags = []
    ) -> Double {
        let metrics = PopupMetrics(size: popupSize)
        let baseIconWidth: Double
        let horizontalInset: Double

        switch popupSize {
        case .small:
            baseIconWidth = 24
            horizontalInset = 10
        case .normal:
            baseIconWidth = 28
            horizontalInset = 12
        case .large:
            baseIconWidth = 34
            horizontalInset = 14
        case .extraLarge:
            baseIconWidth = 40
            horizontalInset = 16
        }

        let folderChevronWidth = item.kind == .folder ? 12.0 : 0.0

        switch presentation {
        case .iconOnly:
            return baseIconWidth + folderChevronWidth
        case .textOnly:
            let displayTitle = resolvedDisplayTitle(for: item, activeModifiers: activeModifiers)
            let titleWidth = measuredLabelWidth(displayTitle, fontSize: metrics.fontSize)
            return max(baseIconWidth, titleWidth + horizontalInset + folderChevronWidth)
        case .iconAndText, .automatic:
            let displayTitle = resolvedDisplayTitle(for: item, activeModifiers: activeModifiers)
            let titleWidth = measuredLabelWidth(displayTitle, fontSize: metrics.fontSize)
            let stackSpacing = titleWidth > 0 ? 3.0 : 0.0
            return max(
                baseIconWidth,
                Double(metrics.iconPointSize) + stackSpacing + titleWidth + horizontalInset + folderChevronWidth
            )
        }
    }

    public static func separatorWidth(for popupSize: PopupSize) -> Double {
        switch popupSize {
        case .small: return 5
        case .normal: return 6
        case .large: return 8
        case .extraLarge: return 9
        }
    }

    public static func controlButtonWidth(for popupSize: PopupSize) -> Double {
        switch popupSize {
        case .small: return 22
        case .normal: return 26
        case .large: return 30
        case .extraLarge: return 34
        }
    }

    public static func rowHeight(for popupSize: PopupSize) -> Double {
        switch popupSize {
        case .small: return 22
        case .normal: return 26
        case .large: return 32
        case .extraLarge: return 38
        }
    }

    /// Computes paginated rows and overflow controls for a list of items.
    public static func layout(
        items: [PopupBarItemDescriptor],
        configuration: PopupLayoutConfiguration = PopupLayoutConfiguration(),
        isSubmenu: Bool = false,
        folderTitle: String? = nil
    ) -> PopupLayoutPlan {
        let enabledItems = items.filter(\.isEnabled)
        let sepWidth = separatorWidth(for: configuration.popupSize)
        let navWidth = controlButtonWidth(for: configuration.popupSize)
        let rowHeight = rowHeight(for: configuration.popupSize)
        let maxContentWidth = max(60, configuration.maxWidth - configuration.horizontalPadding * 2)

        // Split items into logical explicit pages (via `.pageBreak`) and sections (via `.sectionBreak`).
        var logicalPages: [[[PopupBarItemDescriptor]]] = [[[]]]
        for item in enabledItems {
            switch item.kind {
            case .pageBreak:
                if !logicalPages[logicalPages.count - 1].allSatisfy(\.isEmpty) {
                    logicalPages.append([[]])
                }
            case .sectionBreak:
                if !logicalPages[logicalPages.count - 1][logicalPages[logicalPages.count - 1].count - 1].isEmpty {
                    logicalPages[logicalPages.count - 1].append([])
                }
            case .action, .folder, .separator:
                let lastPageIdx = logicalPages.count - 1
                let lastSectionIdx = logicalPages[lastPageIdx].count - 1
                logicalPages[lastPageIdx][lastSectionIdx].append(item)
            }
        }

        // Remove empty trailing sections/pages
        logicalPages = logicalPages.map { pageSections in
            pageSections.filter { section in
                section.contains { $0.kind != .separator }
            }
        }.filter { !$0.isEmpty }

        if logicalPages.isEmpty {
            if isSubmenu {
                let backSlot = PopupRenderedSlot(
                    id: "back-0",
                    kind: .backButton(title: folderTitle ?? "Back"),
                    resolvedPresentation: .iconOnly,
                    estimatedWidth: navWidth
                )
                let row = PopupRowLayout(slots: [backSlot], width: navWidth + configuration.horizontalPadding * 2)
                let page = PopupPageLayout(
                    pageIndex: 0,
                    rows: [row],
                    width: row.width,
                    height: rowHeight + configuration.horizontalPadding * 2
                )
                return PopupLayoutPlan(pages: [page], isSubmenu: true, folderTitle: folderTitle)
            }
            return PopupLayoutPlan(pages: [], isSubmenu: false, folderTitle: folderTitle)
        }

        var rawPages: [[PopupRowLayout]] = []

        for logicalPage in logicalPages {
            // Within each logical page, paginate sections so each row stays within `maxWidth` and `maxActionsPerRow`.
            var currentPageRows: [PopupRowLayout] = []
            for section in logicalPage {
                let cleanedSection = trimSeparators(section)
                guard !cleanedSection.isEmpty else { continue }

                var currentSlots: [PopupRenderedSlot] = []
                var currentWidth = 0.0
                var actionCount = 0

                func flushRow(startNewPage: Bool) {
                    let trimmed = trimSlotSeparators(currentSlots)
                    if !trimmed.isEmpty {
                        let totalWidth = rowContentWidth(trimmed, spacing: configuration.itemSpacing)
                        currentPageRows.append(PopupRowLayout(slots: trimmed, width: totalWidth))
                    }
                    currentSlots.removeAll(keepingCapacity: true)
                    currentWidth = 0
                    actionCount = 0
                    if startNewPage && !currentPageRows.isEmpty {
                        rawPages.append(currentPageRows)
                        currentPageRows = []
                    }
                }

                for item in cleanedSection {
                    if item.kind == .separator {
                        if currentSlots.isEmpty || currentSlots.last?.kind == .separator {
                            continue
                        }
                        let slot = PopupRenderedSlot(
                            id: "sep-\(item.id.uuidString)",
                            kind: .separator,
                            resolvedPresentation: .iconOnly,
                            estimatedWidth: sepWidth
                        )
                        currentSlots.append(slot)
                        currentWidth = rowContentWidth(currentSlots, spacing: configuration.itemSpacing)
                        continue
                    }

                    let pres = effectivePresentation(for: item, configuration: configuration)
                    let rawSlotWidth = estimatedSlotWidth(
                        for: item,
                        presentation: pres,
                        popupSize: configuration.popupSize,
                        activeModifiers: configuration.activeModifiers
                    )
                    let slotWidth = min(maxContentWidth, rawSlotWidth)
                    let kind: PopupSlotKind = item.kind == .folder ? .folder(item) : .action(item)
                    let slot = PopupRenderedSlot(
                        id: item.id.uuidString,
                        kind: kind,
                        resolvedPresentation: pres,
                        estimatedWidth: slotWidth
                    )

                    let spacingDelta = currentSlots.isEmpty ? 0 : configuration.itemSpacing
                    let projectedWidth = currentWidth + spacingDelta + slotWidth
                    let exceedsWidth = !currentSlots.isEmpty && projectedWidth > maxContentWidth
                    let exceedsCount = configuration.maxActionsPerRow > 0 && actionCount >= configuration.maxActionsPerRow

                    if exceedsWidth || exceedsCount {
                        flushRow(startNewPage: true)
                    }

                    currentSlots.append(slot)
                    currentWidth = rowContentWidth(currentSlots, spacing: configuration.itemSpacing)
                    actionCount += 1
                }

                flushRow(startNewPage: false)
            }

            if !currentPageRows.isEmpty {
                rawPages.append(currentPageRows)
            }
        }

        // Rebalance overflow pages so adding `previousPage` / `more` buttons never exceeds `maxContentWidth`
        if rawPages.count > 1 {
            var index = 0
            while index < rawPages.count {
                var pageRows = rawPages[index]
                let hasPrev = index > 0
                let hasNext = index < rawPages.count - 1
                let reserveLeft = (hasPrev || isSubmenu) ? (navWidth + configuration.itemSpacing) : 0
                let reserveRight = hasNext ? (navWidth + configuration.itemSpacing) : 0

                if let lastRowIdx = pageRows.indices.last {
                    let rowReserve = pageRows.count == 1 ? (reserveLeft + reserveRight) : reserveRight
                    while pageRows[lastRowIdx].slots.count > 1,
                          pageRows[lastRowIdx].width + rowReserve > maxContentWidth {
                        var lastRowSlots = pageRows[lastRowIdx].slots
                        guard let popped = lastRowSlots.popLast() else { break }
                        let cleaned = trimSlotSeparators(lastRowSlots)
                        guard !cleaned.isEmpty else { break }
                        pageRows[lastRowIdx] = PopupRowLayout(
                            slots: cleaned,
                            width: rowContentWidth(cleaned, spacing: configuration.itemSpacing)
                        )
                        if index + 1 < rawPages.count {
                            var nextFirstSlots = rawPages[index + 1][0].slots
                            nextFirstSlots.insert(popped, at: 0)
                            rawPages[index + 1][0] = PopupRowLayout(
                                slots: nextFirstSlots,
                                width: rowContentWidth(nextFirstSlots, spacing: configuration.itemSpacing)
                            )
                        } else {
                            rawPages.append([
                                PopupRowLayout(slots: [popped], width: popped.estimatedWidth)
                            ])
                        }
                    }
                    // Also ensure row 0 doesn't overflow when page has multiple rows and `prev` is added
                    if pageRows.count > 1, reserveLeft > 0 {
                        while pageRows[0].slots.count > 1,
                              pageRows[0].width + reserveLeft > maxContentWidth {
                            var firstRowSlots = pageRows[0].slots
                            guard let popped = firstRowSlots.popLast() else { break }
                            let cleaned = trimSlotSeparators(firstRowSlots)
                            guard !cleaned.isEmpty else { break }
                            pageRows[0] = PopupRowLayout(
                                slots: cleaned,
                                width: rowContentWidth(cleaned, spacing: configuration.itemSpacing)
                            )
                            var nextSlots = pageRows[1].slots
                            nextSlots.insert(popped, at: 0)
                            pageRows[1] = PopupRowLayout(
                                slots: nextSlots,
                                width: rowContentWidth(nextSlots, spacing: configuration.itemSpacing)
                            )
                        }
                    }
                }
                rawPages[index] = pageRows
                index += 1
            }
        }

        // Inject submenu Back button on page 0 and pagination controls (`previousPage` / `more`) across pages
        var finalPages: [PopupPageLayout] = []
        let totalPages = rawPages.count

        for (pageIndex, rows) in rawPages.enumerated() {
            var updatedRows = rows
            if !updatedRows.isEmpty {
                var firstRowSlots = updatedRows[0].slots
                if isSubmenu && pageIndex == 0 {
                    let backSlot = PopupRenderedSlot(
                        id: "back-\(pageIndex)",
                        kind: .backButton(title: folderTitle ?? "Back"),
                        resolvedPresentation: .iconOnly,
                        estimatedWidth: navWidth
                    )
                    firstRowSlots.insert(backSlot, at: 0)
                } else if pageIndex > 0 {
                    let prevSlot = PopupRenderedSlot(
                        id: "prev-\(pageIndex)",
                        kind: .previousPageButton(targetPageIndex: pageIndex - 1, title: "Back"),
                        resolvedPresentation: .iconOnly,
                        estimatedWidth: navWidth
                    )
                    firstRowSlots.insert(prevSlot, at: 0)
                }
                updatedRows[0] = PopupRowLayout(
                    slots: firstRowSlots,
                    width: rowContentWidth(firstRowSlots, spacing: configuration.itemSpacing)
                )

                if pageIndex < totalPages - 1 {
                    var lastRowSlots = updatedRows[updatedRows.count - 1].slots
                    let moreSlot = PopupRenderedSlot(
                        id: "more-\(pageIndex)",
                        kind: .moreButton(targetPageIndex: pageIndex + 1, title: "More"),
                        resolvedPresentation: .iconOnly,
                        estimatedWidth: navWidth
                    )
                    lastRowSlots.append(moreSlot)
                    updatedRows[updatedRows.count - 1] = PopupRowLayout(
                        slots: lastRowSlots,
                        width: rowContentWidth(lastRowSlots, spacing: configuration.itemSpacing)
                    )
                }
            }

            // Assign 1..9 shortcut numbers to actions/folders on this page
            var nextShortcut = 1
            updatedRows = updatedRows.map { row in
                let numberedSlots = row.slots.map { slot -> PopupRenderedSlot in
                    var copy = slot
                    switch slot.kind {
                    case .action, .folder:
                        if nextShortcut <= 9 {
                            copy.shortcutNumber = nextShortcut
                            nextShortcut += 1
                        }
                    default:
                        break
                    }
                    return copy
                }
                return PopupRowLayout(
                    slots: numberedSlots,
                    width: rowContentWidth(numberedSlots, spacing: configuration.itemSpacing)
                )
            }

            let maxRowWidth = updatedRows.map(\.width).max() ?? 0
            let pageWidth = maxRowWidth + configuration.horizontalPadding * 2
            let rowSpacing = updatedRows.count > 1 ? Double(updatedRows.count - 1) * configuration.itemSpacing : 0
            let pageHeight = Double(updatedRows.count) * rowHeight + rowSpacing + configuration.horizontalPadding * 2

            finalPages.append(
                PopupPageLayout(
                    pageIndex: pageIndex,
                    rows: updatedRows,
                    width: pageWidth,
                    height: pageHeight
                )
            )
        }

        return PopupLayoutPlan(pages: finalPages, isSubmenu: isSubmenu, folderTitle: folderTitle)
    }

    private static func trimSeparators(_ items: [PopupBarItemDescriptor]) -> [PopupBarItemDescriptor] {
        var result: [PopupBarItemDescriptor] = []
        for item in items {
            if item.kind == .separator {
                if result.isEmpty || result.last?.kind == .separator {
                    continue
                }
            }
            result.append(item)
        }
        while result.last?.kind == .separator {
            result.removeLast()
        }
        return result
    }

    private static func trimSlotSeparators(_ slots: [PopupRenderedSlot]) -> [PopupRenderedSlot] {
        var result = slots
        while result.first?.kind == .separator {
            result.removeFirst()
        }
        while result.last?.kind == .separator {
            result.removeLast()
        }
        return result
    }

    private static func rowContentWidth(_ slots: [PopupRenderedSlot], spacing: Double) -> Double {
        guard !slots.isEmpty else { return 0 }
        let itemsSum = slots.reduce(0.0) { $0 + $1.estimatedWidth }
        let gaps = Double(max(0, slots.count - 1)) * spacing
        return itemsSum + gaps
    }
}

/// Stateful navigation stack supporting nested folders, pagination, and wraparound keyboard cursor.
public struct PopupMenuNavigationState: Sendable, Equatable {
    public struct Level: Sendable, Equatable {
        public var folderId: UUID?
        public var title: String?
        public var items: [PopupBarItemDescriptor]
        public var pageIndex: Int
        public var selectedSlotId: String?

        public init(
            folderId: UUID? = nil,
            title: String? = nil,
            items: [PopupBarItemDescriptor],
            pageIndex: Int = 0,
            selectedSlotId: String? = nil
        ) {
            self.folderId = folderId
            self.title = title
            self.items = items
            self.pageIndex = pageIndex
            self.selectedSlotId = selectedSlotId
        }
    }

    public var configuration: PopupLayoutConfiguration
    public private(set) var stack: [Level]

    public init(
        rootItems: [PopupBarItemDescriptor],
        configuration: PopupLayoutConfiguration = PopupLayoutConfiguration()
    ) {
        self.configuration = configuration
        self.stack = [Level(folderId: nil, title: nil, items: rootItems, pageIndex: 0, selectedSlotId: nil)]
    }

    public var currentLevel: Level {
        stack[stack.count - 1]
    }

    public var isInSubmenu: Bool {
        stack.count > 1
    }

    public var currentPlan: PopupLayoutPlan {
        let level = currentLevel
        return PopupLayoutEngine.layout(
            items: level.items,
            configuration: configuration,
            isSubmenu: isInSubmenu,
            folderTitle: level.title
        )
    }

    public var currentPage: PopupPageLayout? {
        let plan = currentPlan
        guard !plan.pages.isEmpty else { return nil }
        let safeIdx = max(0, min(currentLevel.pageIndex, plan.pages.count - 1))
        return plan.pages[safeIdx]
    }

    public var selectableSlots: [PopupRenderedSlot] {
        currentPage?.selectableSlots ?? []
    }

    public var selectedSlot: PopupRenderedSlot? {
        guard let selectedId = currentLevel.selectedSlotId else { return nil }
        return selectableSlots.first { $0.id == selectedId }
    }

    @discardableResult
    public mutating func pushFolder(id: UUID) -> Bool {
        guard let folder = findFolder(id: id, in: currentLevel.items) else {
            return false
        }
        let nextLevel = Level(
            folderId: folder.id,
            title: folder.title,
            items: folder.children,
            pageIndex: 0,
            selectedSlotId: nil
        )
        stack.append(nextLevel)
        // Automatically select the first action/folder inside the opened submenu if available
        let slots = selectableSlots
        if let first = slots.first(where: {
            if case .action = $0.kind { return true }
            if case .folder = $0.kind { return true }
            return false
        }) ?? slots.first {
            stack[stack.count - 1].selectedSlotId = first.id
        }
        return true
    }

    @discardableResult
    public mutating func popFolder() -> Bool {
        guard stack.count > 1 else { return false }
        let popped = stack.removeLast()
        if let folderId = popped.folderId {
            stack[stack.count - 1].selectedSlotId = folderId.uuidString
        }
        return true
    }

    @discardableResult
    public mutating func goToPage(_ index: Int) -> Bool {
        let plan = currentPlan
        guard index >= 0, index < plan.pages.count else { return false }
        stack[stack.count - 1].pageIndex = index
        stack[stack.count - 1].selectedSlotId = plan.pages[index].selectableSlots.first?.id
        return true
    }

    @discardableResult
    public mutating func nextPage() -> Bool {
        goToPage(currentLevel.pageIndex + 1)
    }

    @discardableResult
    public mutating func previousPage() -> Bool {
        goToPage(currentLevel.pageIndex - 1)
    }

    public mutating func selectSlot(id: String?) {
        stack[stack.count - 1].selectedSlotId = id
    }

    public mutating func handleKeyCommand(_ command: PopupKeyboardCommand) -> PopupNavigationOutcome {
        let slots = selectableSlots

        switch command {
        case .moveRight, .tab:
            guard !slots.isEmpty else { return .none }
            let nextIndex: Int
            if let currentId = currentLevel.selectedSlotId,
               let idx = slots.firstIndex(where: { $0.id == currentId }) {
                nextIndex = (idx + 1) % slots.count
            } else {
                nextIndex = 0
            }
            let target = slots[nextIndex]
            stack[stack.count - 1].selectedSlotId = target.id
            return .movedSelection(slotId: target.id)

        case .moveLeft, .backtab:
            guard !slots.isEmpty else { return .none }
            let prevIndex: Int
            if let currentId = currentLevel.selectedSlotId,
               let idx = slots.firstIndex(where: { $0.id == currentId }) {
                prevIndex = (idx - 1 + slots.count) % slots.count
            } else {
                prevIndex = slots.count - 1
            }
            let target = slots[prevIndex]
            stack[stack.count - 1].selectedSlotId = target.id
            return .movedSelection(slotId: target.id)

        case .moveDown:
            if let selected = selectedSlot {
                switch selected.kind {
                case .folder(let folder):
                    if pushFolder(id: folder.id) {
                        return .openedFolder(folder.id)
                    }
                case .moreButton(let target, _):
                    if goToPage(target) {
                        return .changedPage(target)
                    }
                case .previousPageButton(let target, _):
                    if goToPage(target) {
                        return .changedPage(target)
                    }
                default:
                    break
                }
            }
            return .none

        case .moveUp:
            if popFolder() {
                return .closedFolder
            }
            return .none

        case .escape:
            if popFolder() {
                return .closedFolder
            }
            return .dismiss

        case .selectCurrent:
            guard let selected = selectedSlot ?? slots.first else { return .none }
            return activateSlot(selected)

        case .number(let digit):
            guard (1...9).contains(digit) else { return .none }
            guard let target = slots.first(where: { $0.shortcutNumber == digit }) else {
                return .none
            }
            stack[stack.count - 1].selectedSlotId = target.id
            return activateSlot(target)
        }
    }

    private mutating func activateSlot(_ slot: PopupRenderedSlot) -> PopupNavigationOutcome {
        switch slot.kind {
        case .action(let item):
            return .triggerAction(item)
        case .folder(let folder):
            _ = pushFolder(id: folder.id)
            return .openedFolder(folder.id)
        case .backButton:
            _ = popFolder()
            return .closedFolder
        case .moreButton(let target, _), .previousPageButton(let target, _):
            _ = goToPage(target)
            return .changedPage(target)
        case .separator:
            return .none
        }
    }

    private func findFolder(id: UUID, in items: [PopupBarItemDescriptor]) -> PopupBarItemDescriptor? {
        for item in items where item.kind == .folder {
            if item.id == id {
                return item
            }
            if let nested = findFolder(id: id, in: item.children) {
                return nested
            }
        }
        return nil
    }
}
