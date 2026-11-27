import BobClipCore
import CoreData
import Foundation
import Security

/// Storage configuration mode for `CoreDataStack`.
public enum CoreDataStorageMode: Sendable, Equatable {
    case inMemory
    case sqlite(url: URL)
    case cloudKit(url: URL, containerIdentifier: String)
    case automatic(databaseURL: URL, cloudKitContainerIdentifier: String)
}

/// Errors emitted by `CoreDataStack`.
public enum CoreDataStackError: Error, Sendable, Equatable {
    case failedToLoadPersistentStore(String)
}

/// Manages CoreData container initialization, CloudKit entitlement detection,
/// and automatic fallback to local SQLite when running unsigned without iCloud entitlements.
public final class CoreDataStack: @unchecked Sendable {
    public static let defaultCloudKitContainerIdentifier = "iCloud.com.bobclip.app"

    public let persistentContainer: NSPersistentContainer
    public let effectiveMode: CoreDataStorageMode
    public let isCloudKitActive: Bool
    public let usedCloudKitFallback: Bool

    private let backgroundContext: NSManagedObjectContext

    public init(
        mode: CoreDataStorageMode = .automatic(
            databaseURL: AppInfo.databaseURL,
            cloudKitContainerIdentifier: CoreDataStack.defaultCloudKitContainerIdentifier
        ),
        defaults: DefaultsStore = .shared,
        model: NSManagedObjectModel = BobClipManagedObjectModel.sharedModel,
        hasCloudKitEntitlement: Bool = CoreDataStack.currentProcessHasCloudKitEntitlement()
    ) throws {
        let resolved = try Self.buildContainer(
            requestedMode: mode,
            defaults: defaults,
            model: model,
            hasCloudKitEntitlement: hasCloudKitEntitlement
        )
        self.persistentContainer = resolved.container
        self.effectiveMode = resolved.effectiveMode
        self.isCloudKitActive = resolved.isCloudKitActive
        self.usedCloudKitFallback = resolved.usedFallback

        let context = resolved.container.newBackgroundContext()
        context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        context.automaticallyMergesChangesFromParent = true
        self.backgroundContext = context
    }

    /// Executes a synchronous CoreData closure safely on the stack's private background context.
    public func performBackgroundTask<T: Sendable>(
        _ body: @escaping @Sendable (NSManagedObjectContext) throws -> T
    ) async throws -> T {
        let context = backgroundContext
        return try await context.perform {
            try body(context)
        }
    }

    /// Creates a new independent background `NSManagedObjectContext`.
    public func newBackgroundContext() -> NSManagedObjectContext {
        let ctx = persistentContainer.newBackgroundContext()
        ctx.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        ctx.automaticallyMergesChangesFromParent = true
        return ctx
    }

    /// Checks via Security code-signing APIs whether the current process has CloudKit iCloud entitlements.
    public static func currentProcessHasCloudKitEntitlement() -> Bool {
        var selfCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &selfCode) == errSecSuccess, let selfCode else {
            return false
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else {
            return false
        }
        var infoCF: CFDictionary?
        let status = SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &infoCF
        )
        guard status == errSecSuccess,
              let info = infoCF as? [String: Any],
              let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else {
            return false
        }
        let containers = entitlements["com.apple.developer.icloud-container-identifiers"] as? [String] ?? []
        let services = entitlements["com.apple.developer.icloud-services"] as? [String] ?? []
        return !containers.isEmpty && services.contains("CloudKit")
    }

    // MARK: - Container Construction

    private struct BuiltContainer {
        let container: NSPersistentContainer
        let effectiveMode: CoreDataStorageMode
        let isCloudKitActive: Bool
        let usedFallback: Bool
    }

    private static func buildContainer(
        requestedMode: CoreDataStorageMode,
        defaults: DefaultsStore,
        model: NSManagedObjectModel,
        hasCloudKitEntitlement: Bool
    ) throws -> BuiltContainer {
        switch requestedMode {
        case .inMemory:
            let container = try loadSQLiteContainer(
                name: "BobClip",
                storeURL: URL(fileURLWithPath: "/dev/null"),
                model: model,
                cloudKitContainerIdentifier: nil
            )
            return BuiltContainer(
                container: container,
                effectiveMode: .inMemory,
                isCloudKitActive: false,
                usedFallback: false
            )

        case .sqlite(let url):
            try ensureParentDirectoryExists(for: url)
            let container = try loadSQLiteContainer(
                name: "BobClip",
                storeURL: url,
                model: model,
                cloudKitContainerIdentifier: nil
            )
            return BuiltContainer(
                container: container,
                effectiveMode: .sqlite(url: url),
                isCloudKitActive: false,
                usedFallback: false
            )

        case .cloudKit(let url, let containerIdentifier):
            try ensureParentDirectoryExists(for: url)
            if hasCloudKitEntitlement {
                if let ckContainer = try? loadSQLiteContainer(
                    name: "BobClip",
                    storeURL: url,
                    model: model,
                    cloudKitContainerIdentifier: containerIdentifier
                ) {
                    return BuiltContainer(
                        container: ckContainer,
                        effectiveMode: .cloudKit(url: url, containerIdentifier: containerIdentifier),
                        isCloudKitActive: true,
                        usedFallback: false
                    )
                }
            }
            let localContainer = try loadSQLiteContainer(
                name: "BobClip",
                storeURL: url,
                model: model,
                cloudKitContainerIdentifier: nil
            )
            return BuiltContainer(
                container: localContainer,
                effectiveMode: .sqlite(url: url),
                isCloudKitActive: false,
                usedFallback: true
            )

        case .automatic(let databaseURL, let cloudKitContainerIdentifier):
            try ensureParentDirectoryExists(for: databaseURL)
            if defaults.iCloudSyncEnabled {
                if hasCloudKitEntitlement,
                   let ckContainer = try? loadSQLiteContainer(
                       name: "BobClip",
                       storeURL: databaseURL,
                       model: model,
                       cloudKitContainerIdentifier: cloudKitContainerIdentifier
                   ) {
                    return BuiltContainer(
                        container: ckContainer,
                        effectiveMode: .cloudKit(
                            url: databaseURL,
                            containerIdentifier: cloudKitContainerIdentifier
                        ),
                        isCloudKitActive: true,
                        usedFallback: false
                    )
                }
                let fallback = try loadSQLiteContainer(
                    name: "BobClip",
                    storeURL: databaseURL,
                    model: model,
                    cloudKitContainerIdentifier: nil
                )
                return BuiltContainer(
                    container: fallback,
                    effectiveMode: .sqlite(url: databaseURL),
                    isCloudKitActive: false,
                    usedFallback: true
                )
            }

            let localContainer = try loadSQLiteContainer(
                name: "BobClip",
                storeURL: databaseURL,
                model: model,
                cloudKitContainerIdentifier: nil
            )
            return BuiltContainer(
                container: localContainer,
                effectiveMode: .sqlite(url: databaseURL),
                isCloudKitActive: false,
                usedFallback: false
            )
        }
    }

    private static func loadSQLiteContainer(
        name: String,
        storeURL: URL,
        model: NSManagedObjectModel,
        cloudKitContainerIdentifier: String?
    ) throws -> NSPersistentContainer {
        let container: NSPersistentContainer = if cloudKitContainerIdentifier != nil {
            NSPersistentCloudKitContainer(name: name, managedObjectModel: model)
        } else {
            NSPersistentContainer(name: name, managedObjectModel: model)
        }

        let description = NSPersistentStoreDescription(url: storeURL)
        description.type = NSSQLiteStoreType
        description.shouldAddStoreAsynchronously = false
        description.shouldMigrateStoreAutomatically = true
        description.shouldInferMappingModelAutomatically = true

        if storeURL.path != "/dev/null" {
            description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        }

        if let cloudKitContainerIdentifier {
            description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(
                containerIdentifier: cloudKitContainerIdentifier
            )
        }

        container.persistentStoreDescriptions = [description]

        var loadError: Error?
        container.loadPersistentStores { _, error in
            loadError = error
        }
        if let loadError {
            throw CoreDataStackError.failedToLoadPersistentStore(loadError.localizedDescription)
        }

        container.viewContext.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        container.viewContext.automaticallyMergesChangesFromParent = true
        return container
    }

    private static func ensureParentDirectoryExists(for storeURL: URL) throws {
        guard storeURL.isFileURL, storeURL.path != "/dev/null" else { return }
        let directory = storeURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
