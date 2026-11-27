import BobClipCore
import CoreData
import CryptoKit
import Foundation

// MARK: - Package Persistence DTOs

/// Origin / installation method recorded on persisted `Package` records.
public enum PackageInstallMethod: Int16, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case builtIn = 0
    case folder = 1
    case zipArchive = 2
    case snippet = 3
    case urlScheme = 4
}

/// Persisted file belonging to an installed extension `Package`.
public struct StoredPackageFile: Codable, Sendable, Equatable, Hashable {
    public var path: String
    public var executable: Bool
    public var data: Data
    public var digest: String

    public init(
        path: String,
        executable: Bool = false,
        data: Data,
        digest: String? = nil
    ) {
        self.path = path
        self.executable = executable
        self.data = data
        self.digest = digest ?? StoredPackage.sha256Hex(of: data)
    }
}

/// Persisted extension package descriptor with its file entries and content-addressed blobs.
public struct StoredPackage: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { identifier }
    public var identifier: String
    public var recordIdentifier: String
    public var packageName: String
    public var fileName: String
    public var digest: String
    public var installMethod: PackageInstallMethod
    public var sigId: Int16
    public var sigData: Data?
    public var files: [StoredPackageFile]

    public init(
        identifier: String,
        recordIdentifier: String? = nil,
        packageName: String,
        fileName: String,
        digest: String? = nil,
        installMethod: PackageInstallMethod = .folder,
        sigId: Int16 = 0,
        sigData: Data? = nil,
        files: [StoredPackageFile] = []
    ) {
        self.identifier = identifier
        self.recordIdentifier = recordIdentifier ?? identifier
        self.packageName = packageName
        self.fileName = fileName
        self.files = files
        self.digest = digest ?? Self.computePackageDigest(files: files)
        self.installMethod = installMethod
        self.sigId = sigId
        self.sigData = sigData
    }

    public static func sha256Hex(of data: Data) -> String {
        let hash = SHA256.hash(data: data)
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    public static func computePackageDigest(files: [StoredPackageFile]) -> String {
        var combined = Data()
        for file in files.sorted(by: { $0.path < $1.path }) {
            combined.append(contentsOf: file.path.utf8)
            combined.append(0)
            combined.append(contentsOf: file.digest.utf8)
            combined.append(0)
        }
        return sha256Hex(of: combined)
    }
}

// MARK: - CoreDataPersistenceStore

/// Thread-safe `PersistenceStoring` and package/blob store backed by `CoreDataStack`.
public final class CoreDataPersistenceStore: PersistenceStoring, Sendable {
    private static let appRulesRecordIdentifier = "$bobclip.internal.appRules"
    private static let websiteRulesRecordIdentifier = "$bobclip.internal.websiteRules"
    private static let appRulesOptionIdentifier = "rules.json"
    private static let websiteRulesOptionIdentifier = "rules.json"

    private let stack: CoreDataStack

    public init(stack: CoreDataStack) {
        self.stack = stack
    }

    public convenience init(
        mode: CoreDataStorageMode = .automatic(
            databaseURL: AppInfo.databaseURL,
            cloudKitContainerIdentifier: CoreDataStack.defaultCloudKitContainerIdentifier
        ),
        defaults: DefaultsStore = .shared
    ) throws {
        let stack = try CoreDataStack(mode: mode, defaults: defaults)
        self.init(stack: stack)
    }

    // MARK: - Default Built-In Layout Seeding

    /// Default built-in layout items seeded on first launch.
    public static func defaultBuiltInLayoutItems() -> [LayoutItemModel] {
        let builtIns: [(canonical: String, title: String)] = [
            ("app.bobclip.builtin.copy", "Copy"),
            ("app.bobclip.builtin.cut", "Cut"),
            ("app.bobclip.builtin.paste", "Paste"),
            ("app.bobclip.builtin.search", "Search"),
            ("app.bobclip.builtin.openlink", "Open Link"),
            ("app.bobclip.builtin.lookup", "Dictionary"),
            ("app.bobclip.builtin.revealfile", "Reveal File"),
            ("app.bobclip.builtin.spelling", "Spelling")
        ]
        return builtIns.enumerated().map { index, entry in
            LayoutItemModel(
                id: deterministicUUID(for: entry.canonical),
                kind: .action,
                canonical: entry.canonical,
                sortKey: Decimal(index + 1),
                enabled: true,
                presentation: .automatic,
                customTitle: nil
            )
        }
    }

    /// Seeds the default built-in layout if no `LayoutItem` rows currently exist.
    /// - Returns: `true` if default items were seeded; `false` if items already existed.
    @discardableResult
    public func seedDefaultLayoutIfNeeded(
        items: [LayoutItemModel] = CoreDataPersistenceStore.defaultBuiltInLayoutItems()
    ) async throws -> Bool {
        let seeded: Bool = try await stack.performBackgroundTask { context in
            let countRequest = NSFetchRequest<LayoutItemMO>(entityName: "LayoutItem")
            countRequest.includesSubentities = false
            let existingCount = try context.count(for: countRequest)
            guard existingCount == 0 else { return false }

            try Self.writeLayoutTree(items, in: context)
            if context.hasChanges {
                try context.save()
            }
            return true
        }
        return seeded
    }

    // MARK: - LayoutItem Tree CRUD (PersistenceStoring)

    public func loadLayoutItems() async throws -> [LayoutItemModel] {
        try await stack.performBackgroundTask { context in
            let itemRequest = NSFetchRequest<LayoutItemMO>(entityName: "LayoutItem")
            let allItems = try context.fetch(itemRequest)

            let optRequest = NSFetchRequest<OptionValueMO>(entityName: "OptionValue")
            optRequest.predicate = NSPredicate(format: "layoutItemIdentifier != nil")
            let itemOptions = try context.fetch(optRequest)

            var optionsByItemID: [String: [String: OptionValueModel]] = [:]
            for optionMO in itemOptions {
                guard let itemID = optionMO.layoutItemIdentifier else { continue }
                if let model = Self.decodeOptionValue(optionMO) {
                    optionsByItemID[itemID, default: [:]][optionMO.identifier] = model
                }
            }

            // Build recursive tree from root items (parent == nil).
            let roots = allItems.filter { $0.parent == nil }
                .sorted(by: Self.layoutSortComparator)
            return roots.map { Self.mapLayoutItem($0, optionsByItemID: optionsByItemID) }
        }
    }

    public func saveLayoutItems(_ items: [LayoutItemModel]) async throws {
        try await stack.performBackgroundTask { context in
            try Self.writeLayoutTree(items, in: context)
            if context.hasChanges {
                try context.save()
            }
        }
    }

    /// Inserts or updates a single `LayoutItemModel` (without removing unrelated items).
    public func upsertLayoutItem(_ item: LayoutItemModel) async throws {
        try await stack.performBackgroundTask { context in
            let request = NSFetchRequest<LayoutItemMO>(entityName: "LayoutItem")
            let existingMOs = try context.fetch(request)
            var byID = Dictionary(uniqueKeysWithValues: existingMOs.map { ($0.identifier, $0) })

            let parentMO: LayoutItemMO? = item.parentId.flatMap { byID[$0.uuidString] }
            let targetMO = Self.upsertSingleLayoutItem(
                item,
                parent: parentMO,
                existingByID: &byID,
                in: context
            )
            try Self.replaceOptions(
                item.options,
                recordIdentifier: item.canonical,
                layoutItemIdentifier: targetMO.identifier,
                in: context
            )
            if context.hasChanges {
                try context.save()
            }
        }
    }

    /// Soft-deletes a `LayoutItem` by setting `trashedAt`.
    public func trashLayoutItem(id: UUID, at date: Date = Date()) async throws {
        try await stack.performBackgroundTask { context in
            let request = NSFetchRequest<LayoutItemMO>(entityName: "LayoutItem")
            request.predicate = NSPredicate(format: "identifier == %@", id.uuidString)
            for item in try context.fetch(request) {
                item.trashedAt = date
            }
            if context.hasChanges {
                try context.save()
            }
        }
    }

    /// Restores a previously trashed `LayoutItem` by clearing `trashedAt`.
    public func restoreLayoutItem(id: UUID) async throws {
        try await stack.performBackgroundTask { context in
            let request = NSFetchRequest<LayoutItemMO>(entityName: "LayoutItem")
            request.predicate = NSPredicate(format: "identifier == %@", id.uuidString)
            for item in try context.fetch(request) {
                item.trashedAt = nil
            }
            if context.hasChanges {
                try context.save()
            }
        }
    }

    /// Permanently removes trashed `LayoutItem` rows whose `trashedAt` is strictly older than `cutoff`.
    @discardableResult
    public func purgeTrashedLayoutItems(olderThan cutoff: Date) async throws -> Int {
        try await stack.performBackgroundTask { context in
            let request = NSFetchRequest<LayoutItemMO>(entityName: "LayoutItem")
            request.predicate = NSPredicate(format: "trashedAt != nil AND trashedAt < %@", cutoff as NSDate)
            let stale = try context.fetch(request)
            let count = stale.count
            for mo in stale {
                let id = mo.identifier
                context.delete(mo)
                try Self.deleteOptions(layoutItemIdentifier: id, in: context)
            }
            if context.hasChanges {
                try context.save()
            }
            return count
        }
    }

    // MARK: - OptionValue CRUD (PersistenceStoring)

    public func loadOptionValues(extensionIdentifier: String) async throws -> [String: OptionValueModel] {
        try await stack.performBackgroundTask { context in
            let request = NSFetchRequest<OptionValueMO>(entityName: "OptionValue")
            request.predicate = NSPredicate(
                format: "recordIdentifier == %@ AND layoutItemIdentifier == nil",
                extensionIdentifier
            )
            let results = try context.fetch(request)
            var dict: [String: OptionValueModel] = [:]
            for mo in results {
                if let value = Self.decodeOptionValue(mo) {
                    dict[mo.identifier] = value
                }
            }
            return dict
        }
    }

    public func saveOptionValues(
        _ values: [String: OptionValueModel],
        extensionIdentifier: String
    ) async throws {
        try await stack.performBackgroundTask { context in
            try Self.replaceOptions(
                values,
                recordIdentifier: extensionIdentifier,
                layoutItemIdentifier: nil,
                in: context
            )
            if context.hasChanges {
                try context.save()
            }
        }
    }

    // MARK: - AppRule & WebsiteRule CRUD (PersistenceStoring)

    public func loadAppRules() async throws -> [AppRule] {
        try await loadJSONOption(
            recordIdentifier: Self.appRulesRecordIdentifier,
            optionIdentifier: Self.appRulesOptionIdentifier,
            as: [AppRule].self
        ) ?? []
    }

    public func saveAppRules(_ rules: [AppRule]) async throws {
        try await saveJSONOption(
            rules,
            recordIdentifier: Self.appRulesRecordIdentifier,
            optionIdentifier: Self.appRulesOptionIdentifier
        )
    }

    public func loadWebsiteRules() async throws -> [WebsiteRule] {
        try await loadJSONOption(
            recordIdentifier: Self.websiteRulesRecordIdentifier,
            optionIdentifier: Self.websiteRulesOptionIdentifier,
            as: [WebsiteRule].self
        ) ?? []
    }

    public func saveWebsiteRules(_ rules: [WebsiteRule]) async throws {
        try await saveJSONOption(
            rules,
            recordIdentifier: Self.websiteRulesRecordIdentifier,
            optionIdentifier: Self.websiteRulesOptionIdentifier
        )
    }

    // MARK: - Package / PackageFile / Blob CRUD

    /// Persists an extension package and its files, deduplicating identical file contents by SHA-256 `digest` in `Blob`.
    public func savePackage(_ package: StoredPackage) async throws {
        try await stack.performBackgroundTask { context in
            let pkgFetch = NSFetchRequest<PackageMO>(entityName: "Package")
            pkgFetch.predicate = NSPredicate(format: "identifier == %@", package.identifier)
            let existing = try context.fetch(pkgFetch).first

            let pkgMO: PackageMO
            if let existing {
                pkgMO = existing
                if let oldFiles = existing.packageFiles {
                    for fileMO in oldFiles {
                        context.delete(fileMO)
                    }
                }
            } else {
                pkgMO = NSEntityDescription.insertNewObject(
                    forEntityName: "Package",
                    into: context
                ) as! PackageMO
            }

            pkgMO.identifier = package.identifier
            pkgMO.recordIdentifier = package.recordIdentifier
            pkgMO.packageName = package.packageName
            pkgMO.fileName = package.fileName
            pkgMO.digest = package.digest
            pkgMO.installMethod = package.installMethod.rawValue
            pkgMO.sigId = package.sigId
            pkgMO.sigData = package.sigData.map { $0 as NSData }

            for file in package.files {
                let fileMO = NSEntityDescription.insertNewObject(
                    forEntityName: "PackageFile",
                    into: context
                ) as! PackageFileMO
                fileMO.path = file.path
                fileMO.executable = file.executable
                fileMO.package = pkgMO

                let blobMO = try Self.findOrCreateBlob(
                    digest: file.digest,
                    data: file.data,
                    in: context
                )
                fileMO.blob = blobMO
            }

            try Self.pruneOrphanBlobs(in: context)

            if context.hasChanges {
                try context.save()
            }
        }
    }

    public func loadPackage(identifier: String) async throws -> StoredPackage? {
        try await stack.performBackgroundTask { context in
            let request = NSFetchRequest<PackageMO>(entityName: "Package")
            request.predicate = NSPredicate(format: "identifier == %@", identifier)
            request.fetchLimit = 1
            guard let pkgMO = try context.fetch(request).first else {
                return nil
            }
            return Self.mapPackage(pkgMO)
        }
    }

    public func loadAllPackages() async throws -> [StoredPackage] {
        try await stack.performBackgroundTask { context in
            let request = NSFetchRequest<PackageMO>(entityName: "Package")
            request.sortDescriptors = [NSSortDescriptor(key: "packageName", ascending: true)]
            let packages = try context.fetch(request)
            return packages.map(Self.mapPackage)
        }
    }

    public func deletePackage(identifier: String) async throws {
        try await stack.performBackgroundTask { context in
            let request = NSFetchRequest<PackageMO>(entityName: "Package")
            request.predicate = NSPredicate(format: "identifier == %@", identifier)
            for pkg in try context.fetch(request) {
                context.delete(pkg)
            }
            try Self.pruneOrphanBlobs(in: context)
            if context.hasChanges {
                try context.save()
            }
        }
    }

    public func loadBlob(digest: String) async throws -> Data? {
        try await stack.performBackgroundTask { context in
            let request = NSFetchRequest<BlobMO>(entityName: "Blob")
            request.predicate = NSPredicate(format: "digest == %@", digest)
            request.fetchLimit = 1
            return try context.fetch(request).first?.data
        }
    }

    // MARK: - Private Mapping & Sync Helpers

    private func loadJSONOption<T: Decodable & Sendable>(
        recordIdentifier: String,
        optionIdentifier: String,
        as type: T.Type
    ) async throws -> T? {
        try await stack.performBackgroundTask { context in
            let request = NSFetchRequest<OptionValueMO>(entityName: "OptionValue")
            request.predicate = NSPredicate(
                format: "recordIdentifier == %@ AND identifier == %@ AND layoutItemIdentifier == nil",
                recordIdentifier,
                optionIdentifier
            )
            request.fetchLimit = 1
            guard let mo = try context.fetch(request).first,
                  let json = mo.stringValue,
                  let data = json.data(using: .utf8) else {
                return nil
            }
            return try JSONDecoder().decode(T.self, from: data)
        }
    }

    private func saveJSONOption<T: Encodable & Sendable>(
        _ value: T,
        recordIdentifier: String,
        optionIdentifier: String
    ) async throws {
        let encodedData = try JSONEncoder().encode(value)
        let jsonString = String(data: encodedData, encoding: .utf8) ?? "[]"
        try await stack.performBackgroundTask { context in
            try Self.replaceOptions(
                [optionIdentifier: .string(jsonString)],
                recordIdentifier: recordIdentifier,
                layoutItemIdentifier: nil,
                in: context
            )
            if context.hasChanges {
                try context.save()
            }
        }
    }

    private static func writeLayoutTree(
        _ items: [LayoutItemModel],
        in context: NSManagedObjectContext
    ) throws {
        let existingRequest = NSFetchRequest<LayoutItemMO>(entityName: "LayoutItem")
        let existing = try context.fetch(existingRequest)
        var existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.identifier, $0) })

        var retainedIDs = Set<String>()

        func persistSubtree(
            _ nodes: [LayoutItemModel],
            parentMO: LayoutItemMO?
        ) throws {
            for node in nodes {
                let idString = node.id.uuidString
                retainedIDs.insert(idString)
                let mo = upsertSingleLayoutItem(
                    node,
                    parent: parentMO,
                    existingByID: &existingByID,
                    in: context
                )
                try replaceOptions(
                    node.options,
                    recordIdentifier: node.canonical,
                    layoutItemIdentifier: idString,
                    in: context
                )
                if !node.children.isEmpty {
                    try persistSubtree(node.children, parentMO: mo)
                }
            }
        }

        try persistSubtree(items, parentMO: nil)

        for (identifier, mo) in existingByID where !retainedIDs.contains(identifier) {
            context.delete(mo)
            try deleteOptions(layoutItemIdentifier: identifier, in: context)
        }
    }

    private static func upsertSingleLayoutItem(
        _ model: LayoutItemModel,
        parent: LayoutItemMO?,
        existingByID: inout [String: LayoutItemMO],
        in context: NSManagedObjectContext
    ) -> LayoutItemMO {
        let idString = model.id.uuidString
        let mo: LayoutItemMO
        if let existing = existingByID[idString] {
            mo = existing
        } else {
            mo = NSEntityDescription.insertNewObject(
                forEntityName: "LayoutItem",
                into: context
            ) as! LayoutItemMO
            existingByID[idString] = mo
        }

        mo.identifier = idString
        mo.providerIdentifier = model.canonical
        mo.name = model.customTitle
        mo.icon = encodeIcon(model.customIcon)
        mo.optionDigest = model.optionDigest
        mo.trashedAt = model.trashedAt
        mo.kind = encodeLayoutKind(model.kind)
        mo.presentationMode = encodePresentationMode(model.presentation)
        mo.sortKey = NSDecimalNumber(decimal: model.sortKey)
        mo.enabled = model.enabled
        mo.canonical = (model.optionDigest == nil)
        mo.parent = parent
        return mo
    }

    private static func mapLayoutItem(
        _ mo: LayoutItemMO,
        optionsByItemID: [String: [String: OptionValueModel]]
    ) -> LayoutItemModel {
        let id = UUID(uuidString: mo.identifier) ?? deterministicUUID(for: mo.identifier)
        let childrenMOs = (mo.children ?? []).sorted(by: layoutSortComparator)
        let children = childrenMOs.map { mapLayoutItem($0, optionsByItemID: optionsByItemID) }
        return LayoutItemModel(
            id: id,
            kind: decodeLayoutKind(mo.kind),
            canonical: mo.providerIdentifier,
            sortKey: mo.sortKey.decimalValue,
            enabled: mo.enabled,
            presentation: decodePresentationMode(mo.presentationMode),
            customTitle: mo.name,
            customIcon: decodeIcon(mo.icon),
            optionDigest: mo.optionDigest,
            options: optionsByItemID[mo.identifier] ?? [:],
            trashedAt: mo.trashedAt,
            children: children,
            parentId: mo.parent.flatMap { UUID(uuidString: $0.identifier) }
        )
    }

    private static func layoutSortComparator(_ lhs: LayoutItemMO, _ rhs: LayoutItemMO) -> Bool {
        let order = lhs.sortKey.compare(rhs.sortKey)
        if order != .orderedSame {
            return order == .orderedAscending
        }
        return lhs.identifier < rhs.identifier
    }

    private static func replaceOptions(
        _ values: [String: OptionValueModel],
        recordIdentifier: String,
        layoutItemIdentifier: String?,
        in context: NSManagedObjectContext
    ) throws {
        let request = NSFetchRequest<OptionValueMO>(entityName: "OptionValue")
        if let layoutItemIdentifier {
            request.predicate = NSPredicate(format: "layoutItemIdentifier == %@", layoutItemIdentifier)
        } else {
            request.predicate = NSPredicate(
                format: "recordIdentifier == %@ AND layoutItemIdentifier == nil",
                recordIdentifier
            )
        }

        let existing = try context.fetch(request)
        for mo in existing {
            context.delete(mo)
        }

        for (key, value) in values {
            let mo = NSEntityDescription.insertNewObject(
                forEntityName: "OptionValue",
                into: context
            ) as! OptionValueMO
            mo.identifier = key
            mo.layoutItemIdentifier = layoutItemIdentifier
            mo.recordIdentifier = recordIdentifier
            encodeOptionValue(value, into: mo)
        }
    }

    private static func deleteOptions(
        layoutItemIdentifier: String,
        in context: NSManagedObjectContext
    ) throws {
        let request = NSFetchRequest<OptionValueMO>(entityName: "OptionValue")
        request.predicate = NSPredicate(format: "layoutItemIdentifier == %@", layoutItemIdentifier)
        for mo in try context.fetch(request) {
            context.delete(mo)
        }
    }

    private static func findOrCreateBlob(
        digest: String,
        data: Data,
        in context: NSManagedObjectContext
    ) throws -> BlobMO {
        let request = NSFetchRequest<BlobMO>(entityName: "Blob")
        request.predicate = NSPredicate(format: "digest == %@", digest)
        request.fetchLimit = 1
        if let existing = try context.fetch(request).first {
            return existing
        }

        let blobMO = NSEntityDescription.insertNewObject(
            forEntityName: "Blob",
            into: context
        ) as! BlobMO
        blobMO.digest = digest
        blobMO.size = Int32(clamping: data.count)
        blobMO.data = data
        return blobMO
    }

    private static func pruneOrphanBlobs(in context: NSManagedObjectContext) throws {
        let request = NSFetchRequest<BlobMO>(entityName: "Blob")
        request.predicate = NSPredicate(format: "packageFiles.@count == 0")
        for orphan in try context.fetch(request) {
            context.delete(orphan)
        }
    }

    private static func mapPackage(_ pkgMO: PackageMO) -> StoredPackage {
        let files = (pkgMO.packageFiles ?? [])
            .sorted { $0.path < $1.path }
            .map { fileMO -> StoredPackageFile in
                let data = fileMO.blob?.data ?? Data()
                let digest = fileMO.blob?.digest ?? StoredPackage.sha256Hex(of: data)
                return StoredPackageFile(
                    path: fileMO.path,
                    executable: fileMO.executable,
                    data: data,
                    digest: digest
                )
            }
        return StoredPackage(
            identifier: pkgMO.identifier,
            recordIdentifier: pkgMO.recordIdentifier,
            packageName: pkgMO.packageName,
            fileName: pkgMO.fileName,
            digest: pkgMO.digest,
            installMethod: PackageInstallMethod(rawValue: pkgMO.installMethod) ?? .folder,
            sigId: pkgMO.sigId,
            sigData: pkgMO.sigData.map { Data(referencing: $0) },
            files: files
        )
    }

    // MARK: - Attribute Encoders / Decoders

    private static func encodeLayoutKind(_ kind: LayoutItemKind) -> Int16 {
        switch kind {
        case .action: return 0
        case .folder: return 1
        case .separator: return 2
        case .sectionBreak: return 3
        case .pageBreak: return 4
        }
    }

    private static func decodeLayoutKind(_ raw: Int16) -> LayoutItemKind {
        switch raw {
        case 0: return .action
        case 1: return .folder
        case 2: return .separator
        case 3: return .sectionBreak
        case 4: return .pageBreak
        default: return .action
        }
    }

    private static func encodePresentationMode(_ mode: PresentationMode) -> Int16 {
        switch mode {
        case .automatic: return 0
        case .iconOnly: return 1
        case .textOnly: return 2
        case .iconAndText: return 3
        }
    }

    private static func decodePresentationMode(_ raw: Int16) -> PresentationMode {
        switch raw {
        case 0: return .automatic
        case 1: return .iconOnly
        case 2: return .textOnly
        case 3: return .iconAndText
        default: return .automatic
        }
    }

    private static func encodeOptionValue(_ value: OptionValueModel, into mo: OptionValueMO) {
        switch value {
        case .string(let str):
            mo.kind = 0
            mo.stringValue = str
            mo.boolValue = false
        case .bool(let flag):
            mo.kind = 1
            mo.boolValue = flag
            mo.stringValue = nil
        case .int(let intVal):
            mo.kind = 2
            mo.stringValue = String(intVal)
            mo.boolValue = intVal != 0
        case .double(let dblVal):
            mo.kind = 3
            mo.stringValue = String(dblVal)
            mo.boolValue = dblVal != 0
        case .stringArray(let arr):
            mo.kind = 4
            if let data = try? JSONEncoder().encode(arr) {
                mo.stringValue = String(data: data, encoding: .utf8)
            } else {
                mo.stringValue = "[]"
            }
            mo.boolValue = !arr.isEmpty
        }
    }

    private static func decodeOptionValue(_ mo: OptionValueMO) -> OptionValueModel? {
        switch mo.kind {
        case 0:
            return .string(mo.stringValue ?? "")
        case 1:
            return .bool(mo.boolValue)
        case 2:
            return .int(Int(mo.stringValue ?? "0") ?? 0)
        case 3:
            return .double(Double(mo.stringValue ?? "0") ?? 0.0)
        case 4:
            guard let json = mo.stringValue,
                  let data = json.data(using: .utf8),
                  let array = try? JSONDecoder().decode([String].self, from: data) else {
                return .stringArray([])
            }
            return .stringArray(array)
        default:
            return nil
        }
    }

    private static func encodeIcon(_ icon: IconSpecifier?) -> String? {
        guard let icon, let data = try? JSONEncoder().encode(icon) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func decodeIcon(_ raw: String?) -> IconSpecifier? {
        guard let raw, !raw.isEmpty else { return nil }
        if let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(IconSpecifier.self, from: data) {
            return decoded
        }
        return nil
    }

    private static func deterministicUUID(for seed: String) -> UUID {
        let digest = SHA256.hash(data: Data(seed.utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}
