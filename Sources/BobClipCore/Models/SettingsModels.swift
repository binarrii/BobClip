import Foundation

/// Navigation panes exposed in BobClip's Settings window.
public enum SettingsPane: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case general = "General"
    case actions = "Actions"
    case app = "App"
    case about = "About"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .general: return BobClipL10n.shared.string("settings.pane.general")
        case .actions: return BobClipL10n.shared.string("settings.pane.actions")
        case .app: return BobClipL10n.shared.string("settings.pane.app")
        case .about: return BobClipL10n.shared.string("settings.pane.about")
        }
    }

    public var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .actions: return "square.grid.2x2"
        case .app: return "app.badge"
        case .about: return "info.circle"
        }
    }

    /// Resolves `"General"`, `"Actions"`, `"App"`, `"About"`, or localized pane names case-insensitively.
    public init?(paneName: String) {
        let normalized = paneName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "general", "通用", "一般":
            self = .general
        case "actions", "extensions", "layout", "acciones", "操作", "動作":
            self = .actions
        case "app", "apps", "apps & rules", "rules", "apps y reglas", "应用与规则", "應用程式與規則":
            self = .app
        case "about", "acerca", "acerca de", "关于", "關於":
            self = .about
        default:
            return nil
        }
    }
}

/// Global keyboard shortcut captured by `HotkeyRecorderField`.
public struct HotkeyShortcut: Codable, Sendable, Equatable, Hashable {
    public static let appearDefaultsKey = "BobClipAppearHotkey"
    public static let popupAgainDefaultsKey = "BobClipPopupAgainHotkey"

    public var keyCode: UInt16
    public var keyDisplay: String
    public var modifiers: ModifierFlags

    public init(keyCode: UInt16, keyDisplay: String, modifiers: ModifierFlags) {
        self.keyCode = keyCode
        self.keyDisplay = keyDisplay
        self.modifiers = modifiers
    }

    public var displayString: String {
        var prefix = ""
        if modifiers.contains(.control) { prefix += "⌃" }
        if modifiers.contains(.option) { prefix += "⌥" }
        if modifiers.contains(.shift) { prefix += "⇧" }
        if modifiers.contains(.command) { prefix += "⌘" }
        return "\(prefix)\(keyDisplay.uppercased())"
    }

    public static func load(from defaults: UserDefaults, key: String) -> HotkeyShortcut? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HotkeyShortcut.self, from: data)
    }

    public static func save(_ hotkey: HotkeyShortcut?, to defaults: UserDefaults, key: String) {
        if let hotkey, let data = try? JSONEncoder().encode(hotkey) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// Host application version and build metadata displayed by the Settings UI.
public struct HostAppMetadata: Codable, Sendable, Equatable, Hashable {
    public var version: String
    public var buildNumber: String
    public var gitCommit: String
    public var buildTimestamp: String
    public var isAdHocSigned: Bool

    public init(
        version: String,
        buildNumber: String,
        gitCommit: String,
        buildTimestamp: String,
        isAdHocSigned: Bool = false
    ) {
        self.version = version
        self.buildNumber = buildNumber
        self.gitCommit = gitCommit
        self.buildTimestamp = buildTimestamp
        self.isAdHocSigned = isAdHocSigned
    }

    public var buildSummaryString: String {
        AppInfo.formatBuildSummary(version: version, commit: gitCommit, timestamp: buildTimestamp)
    }

    public static func current(isAdHocSigned: Bool = false) -> HostAppMetadata {
        HostAppMetadata(
            version: AppInfo.version,
            buildNumber: AppInfo.buildNumber,
            gitCommit: AppInfo.gitCommitShortSHA,
            buildTimestamp: AppInfo.buildTimestamp,
            isAdHocSigned: isAdHocSigned
        )
    }
}

/// Pure static tree mutation helpers for BobClip's hierarchical `[LayoutItemModel]` structure.
public enum LayoutTreeMutator {
    /// Normalizes `#RGB`/`RGB` or `#RRGGBB`/`RRGGBB` hex color strings to uppercase `#RRGGBB`.
    /// Returns `nil` if the input is `nil`, empty, or invalid.
    public static func normalizeHexColor(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let hex = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard hex.allSatisfy(\.isHexDigit) else { return nil }

        switch hex.count {
        case 3:
            let chars = Array(hex.uppercased())
            return "#\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
        case 6:
            return "#\(hex.uppercased())"
        default:
            return nil
        }
    }

    public static func findItem(id: UUID, in items: [LayoutItemModel]) -> LayoutItemModel? {
        for item in items {
            if item.id == id { return item }
            if let nested = findItem(id: id, in: item.children) { return nested }
        }
        return nil
    }

    public static func toggleItemEnabled(id: UUID, in items: inout [LayoutItemModel]) {
        mutateItem(id: id, in: &items) { item in
            item.enabled.toggle()
        }
    }

    @discardableResult
    public static func moveItem(id: UUID, direction: Int, in items: inout [LayoutItemModel]) -> Bool {
        guard direction != 0 else { return false }
        let moved = moveItemRecursive(id: id, direction: direction, in: &items)
        if moved {
            resequenceSortKeys(&items)
        }
        return moved
    }

    public static func moveRootItems(fromOffsets: IndexSet, toOffset: Int, in items: inout [LayoutItemModel]) {
        let validOffsets = fromOffsets.filter { items.indices.contains($0) }
        guard !validOffsets.isEmpty else { return }
        let moving = validOffsets.sorted().map { items[$0] }
        for idx in validOffsets.sorted(by: >) {
            items.remove(at: idx)
        }
        let adjustedTarget = max(0, min(items.count, toOffset - validOffsets.filter { $0 < toOffset }.count))
        items.insert(contentsOf: moving, at: adjustedTarget)
        resequenceSortKeys(&items)
    }

    @discardableResult
    public static func createFolder(
        title: String = "New Folder",
        parentId: UUID? = nil,
        afterItemId: UUID? = nil,
        in items: inout [LayoutItemModel]
    ) -> LayoutItemModel {
        let folder = LayoutItemModel(
            kind: .folder,
            canonical: "folder.\(UUID().uuidString.prefix(8).lowercased())",
            sortKey: nextSortKey(in: items),
            enabled: true,
            presentation: .automatic,
            customTitle: title,
            parentId: parentId
        )
        insertItem(folder, parentId: parentId, afterItemId: afterItemId, in: &items)
        return findItem(id: folder.id, in: items) ?? folder
    }

    @discardableResult
    public static func insertDivider(
        kind: LayoutItemKind,
        afterItemId: UUID? = nil,
        in items: inout [LayoutItemModel]
    ) -> LayoutItemModel {
        let validKind: LayoutItemKind
        switch kind {
        case .separator, .sectionBreak, .pageBreak:
            validKind = kind
        default:
            validKind = .separator
        }
        let item = LayoutItemModel(
            kind: validKind,
            canonical: validKind.rawValue,
            sortKey: nextSortKey(in: items),
            enabled: true
        )
        insertItem(item, parentId: nil, afterItemId: afterItemId, in: &items)
        return findItem(id: item.id, in: items) ?? item
    }

    @discardableResult
    public static func duplicateItem(id: UUID, in items: inout [LayoutItemModel]) -> LayoutItemModel? {
        guard let existing = findItem(id: id, in: items) else { return nil }
        let duplicateID = UUID()
        let duplicate = LayoutItemModel(
            id: duplicateID,
            kind: existing.kind,
            canonical: existing.canonical,
            sortKey: existing.sortKey + 1,
            enabled: existing.enabled,
            presentation: existing.presentation,
            customTitle: existing.customTitle.map { "\($0) Copy" },
            customIcon: existing.customIcon,
            optionDigest: existing.optionDigest,
            options: existing.options,
            trashedAt: nil,
            children: existing.children.map { cloneChild($0, parentId: duplicateID) },
            parentId: existing.parentId
        )
        insertItem(duplicate, parentId: existing.parentId, afterItemId: existing.id, in: &items)
        return findItem(id: duplicate.id, in: items) ?? duplicate
    }

    public static func deleteItem(id: UUID, from items: inout [LayoutItemModel]) {
        removeItem(id: id, from: &items)
        resequenceSortKeys(&items)
    }

    public static func updateItem(
        id: UUID,
        title: String?,
        presentation: PresentationMode? = nil,
        normalizedColorHex: String? = nil,
        updateColorHex: Bool = false,
        kind: LayoutItemKind? = nil,
        customIcon: IconSpecifier? = nil,
        in items: inout [LayoutItemModel]
    ) {
        mutateItem(id: id, in: &items) { item in
            if let title {
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                item.customTitle = trimmed.isEmpty ? nil : trimmed
            }
            if let presentation {
                item.presentation = presentation
            }
            if let kind, (kind == .separator || kind == .sectionBreak || kind == .pageBreak) {
                item.kind = kind
                item.canonical = kind.rawValue
            }
            if updateColorHex {
                if let normalized = normalizeHexColor(normalizedColorHex) {
                    item.options["colorHex"] = .string(normalized)
                } else {
                    item.options.removeValue(forKey: "colorHex")
                }
            }
            if let customIcon {
                item.customIcon = customIcon
            }
        }
    }

    public static func setItemColorHex(id: UUID, colorHex: String?, in items: inout [LayoutItemModel]) {
        mutateItem(id: id, in: &items) { item in
            if let normalized = normalizeHexColor(colorHex) {
                item.options["colorHex"] = .string(normalized)
            } else {
                item.options.removeValue(forKey: "colorHex")
            }
        }
    }

    public static func setItemCustomTitle(id: UUID, title: String?, in items: inout [LayoutItemModel]) {
        mutateItem(id: id, in: &items) { item in
            let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
            item.customTitle = (trimmed?.isEmpty == false) ? trimmed : nil
        }
    }

    public static func clearItemCustomIcon(id: UUID, in items: inout [LayoutItemModel]) {
        mutateItem(id: id, in: &items) { item in
            item.customIcon = nil
        }
    }

    @discardableResult
    public static func moveItemIntoFolder(itemId: UUID, folderId: UUID?, in items: inout [LayoutItemModel]) -> Bool {
        guard itemId != folderId else { return false }
        if let folderId, let candidate = findItem(id: itemId, in: items),
           findItem(id: folderId, in: candidate.children) != nil {
            return false
        }
        guard var extracted = extractItem(id: itemId, from: &items) else { return false }
        extracted.parentId = folderId

        if let folderId {
            let inserted = mutateItem(id: folderId, in: &items) { folder in
                folder.children.append(extracted)
                resequenceSortKeys(&folder.children)
            }
            if !inserted {
                extracted.parentId = nil
                items.append(extracted)
            }
        } else {
            items.append(extracted)
        }
        resequenceSortKeys(&items)
        return true
    }

    public static func resequenceSortKeys(_ items: inout [LayoutItemModel]) {
        for idx in items.indices {
            items[idx].sortKey = Decimal((idx + 1) * 10)
            if !items[idx].children.isEmpty {
                resequenceSortKeys(&items[idx].children)
            }
        }
    }

    // MARK: - Private Tree Helpers

    @discardableResult
    private static func mutateItem(
        id: UUID,
        in items: inout [LayoutItemModel],
        _ mutate: (inout LayoutItemModel) -> Void
    ) -> Bool {
        for idx in items.indices {
            if items[idx].id == id {
                mutate(&items[idx])
                return true
            }
            if mutateItem(id: id, in: &items[idx].children, mutate) {
                return true
            }
        }
        return false
    }

    private static func insertItem(
        _ item: LayoutItemModel,
        parentId: UUID?,
        afterItemId: UUID?,
        in items: inout [LayoutItemModel]
    ) {
        if let parentId {
            _ = mutateItem(id: parentId, in: &items) { folder in
                if let afterItemId, let idx = folder.children.firstIndex(where: { $0.id == afterItemId }) {
                    folder.children.insert(item, at: idx + 1)
                } else {
                    folder.children.append(item)
                }
                resequenceSortKeys(&folder.children)
            }
            return
        }

        if let afterItemId, let idx = items.firstIndex(where: { $0.id == afterItemId }) {
            items.insert(item, at: idx + 1)
        } else {
            items.append(item)
        }
        resequenceSortKeys(&items)
    }

    @discardableResult
    private static func removeItem(id: UUID, from items: inout [LayoutItemModel]) -> Bool {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items.remove(at: idx)
            return true
        }
        for idx in items.indices {
            if removeItem(id: id, from: &items[idx].children) {
                return true
            }
        }
        return false
    }

    private static func extractItem(id: UUID, from items: inout [LayoutItemModel]) -> LayoutItemModel? {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            return items.remove(at: idx)
        }
        for idx in items.indices {
            if let found = extractItem(id: id, from: &items[idx].children) {
                return found
            }
        }
        return nil
    }

    private static func moveItemRecursive(id: UUID, direction: Int, in items: inout [LayoutItemModel]) -> Bool {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            let target = idx + (direction < 0 ? -1 : 1)
            guard items.indices.contains(target) else { return false }
            items.swapAt(idx, target)
            return true
        }
        for idx in items.indices {
            if moveItemRecursive(id: id, direction: direction, in: &items[idx].children) {
                resequenceSortKeys(&items[idx].children)
                return true
            }
        }
        return false
    }

    private static func nextSortKey(in items: [LayoutItemModel]) -> Decimal {
        (items.map(\.sortKey).max() ?? 0) + 10
    }

    private static func cloneChild(_ child: LayoutItemModel, parentId: UUID) -> LayoutItemModel {
        let newID = UUID()
        var copy = child
        copy.id = newID
        copy.parentId = parentId
        copy.children = child.children.map { cloneChild($0, parentId: newID) }
        return copy
    }
}
