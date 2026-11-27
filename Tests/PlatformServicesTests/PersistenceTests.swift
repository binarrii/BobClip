import BobClipCore
import CoreData
import XCTest
@testable import PlatformServices

final class PersistenceTests: XCTestCase {
    func testProgrammaticModelCloudKitInvariants() throws {
        let model = BobClipManagedObjectModel.makeModel()

        XCTAssertEqual(
            Set(model.entitiesByName.keys),
            Set(["LayoutItem", "OptionValue", "Package", "PackageFile", "Blob"])
        )

        let violations = BobClipManagedObjectModel.cloudKitInvariantViolations(in: model)
        XCTAssertTrue(violations.isEmpty, "CloudKit invariant violations: \(violations)")

        let layoutEntity = try XCTUnwrap(model.entitiesByName["LayoutItem"])
        XCTAssertEqual(layoutEntity.relationshipsByName["children"]?.deleteRule, .cascadeDeleteRule)
        XCTAssertEqual(layoutEntity.relationshipsByName["parent"]?.deleteRule, .nullifyDeleteRule)
        XCTAssertEqual(layoutEntity.attributesByName["sortKey"]?.attributeType, .decimalAttributeType)

        let packageEntity = try XCTUnwrap(model.entitiesByName["Package"])
        XCTAssertEqual(packageEntity.relationshipsByName["packageFiles"]?.deleteRule, .cascadeDeleteRule)
        let sigDataAttr = try XCTUnwrap(packageEntity.attributesByName["sigData"])
        XCTAssertEqual(sigDataAttr.attributeType, .transformableAttributeType)
        XCTAssertEqual(
            sigDataAttr.valueTransformerName,
            NSValueTransformerName.secureUnarchiveFromDataTransformerName.rawValue
        )

        let blobEntity = try XCTUnwrap(model.entitiesByName["Blob"])
        let dataAttr = try XCTUnwrap(blobEntity.attributesByName["data"])
        XCTAssertEqual(dataAttr.attributeType, .binaryDataAttributeType)
        XCTAssertTrue(dataAttr.allowsExternalBinaryDataStorage)
    }

    func testCoreDataStackCloudKitFallbackWhenUnsignedWithoutEntitlements() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-cd-fallback-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "com.bobclip.tests.cd.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { userDefaults.removePersistentDomain(forName: suiteName) }

        let defaults = DefaultsStore(defaults: userDefaults)
        defaults.iCloudSyncEnabled = true

        let dbURL = tempDir.appendingPathComponent("BobClip.sqlite")
        let stack = try CoreDataStack(
            mode: .automatic(databaseURL: dbURL, cloudKitContainerIdentifier: "iCloud.com.bobclip.app"),
            defaults: defaults,
            hasCloudKitEntitlement: false
        )

        XCTAssertFalse(stack.isCloudKitActive)
        XCTAssertTrue(stack.usedCloudKitFallback)
        XCTAssertEqual(stack.effectiveMode, .sqlite(url: dbURL))
    }

    func testFractionalSortKeyInsertionAndRebalancing() {
        XCTAssertEqual(FractionalSortKey.insertionKey(between: nil, and: nil), Decimal(1))
        XCTAssertEqual(FractionalSortKey.insertionKey(between: nil, and: Decimal(1)), Decimal(0))
        XCTAssertEqual(FractionalSortKey.insertionKey(between: Decimal(1), and: nil), Decimal(2))
        XCTAssertEqual(
            FractionalSortKey.midpoint(between: Decimal(1), and: Decimal(2)),
            Decimal(string: "1.5")
        )

        XCTAssertTrue(FractionalSortKey.needsRebalance(between: Decimal(2), and: Decimal(2)))
        XCTAssertTrue(FractionalSortKey.needsRebalance(between: Decimal(3), and: Decimal(2)))

        // Repeatedly insert between index 0 and 1 until Decimal precision exhausts and triggers rebalance.
        var items = [
            LayoutItemModel(kind: .action, canonical: "a", sortKey: 1),
            LayoutItemModel(kind: .action, canonical: "b", sortKey: 2)
        ]
        for i in 0..<150 {
            let item = LayoutItemModel(kind: .action, canonical: "mid-\(i)")
            items = FractionalSortKey.inserting(item, into: items, at: 1)
        }
        XCTAssertEqual(items.count, 152)
        for index in 1..<items.count {
            XCTAssertLessThan(items[index - 1].sortKey, items[index].sortKey)
        }
    }

    func testLayoutTreeOptionRulesAndSeedingInMemory() async throws {
        let stack = try CoreDataStack(mode: .inMemory)
        let store = CoreDataPersistenceStore(stack: stack)

        // Default built-in layout seeding is idempotent.
        let firstSeed = try await store.seedDefaultLayoutIfNeeded()
        XCTAssertTrue(firstSeed)
        let secondSeed = try await store.seedDefaultLayoutIfNeeded()
        XCTAssertFalse(secondSeed)

        let seeded = try await store.loadLayoutItems()
        XCTAssertEqual(seeded.count, 8)
        XCTAssertEqual(seeded.first?.canonical, "app.bobclip.builtin.copy")

        // Nested folder tree CRUD + per-item options + customIcon.
        let childA = LayoutItemModel(
            kind: .action,
            canonical: "ext.alpha",
            sortKey: Decimal(string: "1.5") ?? 1,
            enabled: true,
            presentation: .iconAndText,
            customTitle: "Alpha",
            customIcon: .symbol(name: "star.fill", modifiers: IconModifier(shape: .circle, isFilled: true)),
            optionDigest: "digest-1",
            options: ["mode": .string("fast"), "count": .int(3)]
        )
        let childB = LayoutItemModel(
            kind: .separator,
            canonical: "separator",
            sortKey: Decimal(2)
        )
        let folder = LayoutItemModel(
            kind: .folder,
            canonical: "folder.tools",
            sortKey: Decimal(1),
            enabled: true,
            customTitle: "Tools",
            children: [childB, childA]
        )
        let topAction = LayoutItemModel(
            kind: .action,
            canonical: "ext.top",
            sortKey: Decimal(2),
            enabled: false
        )

        try await store.saveLayoutItems([topAction, folder])

        let loaded = try await store.loadLayoutItems()
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded[0].id, folder.id)
        XCTAssertEqual(loaded[0].children.count, 2)
        XCTAssertEqual(loaded[0].children[0].id, childA.id) // sorted by sortKey (1.5 < 2)
        XCTAssertEqual(loaded[0].children[0].customIcon, childA.customIcon)
        XCTAssertEqual(loaded[0].children[0].options, childA.options)
        XCTAssertEqual(loaded[0].children[1].id, childB.id)
        XCTAssertEqual(loaded[1].id, topAction.id)
        XCTAssertFalse(loaded[1].enabled)

        // Trash / restore / purge
        let pastDate = Date(timeIntervalSinceNow: -120)
        try await store.trashLayoutItem(id: topAction.id, at: pastDate)
        let afterTrash = try await store.loadLayoutItems()
        XCTAssertTrue(afterTrash[1].isTrashed)

        try await store.restoreLayoutItem(id: topAction.id)
        let afterRestore = try await store.loadLayoutItems()
        XCTAssertFalse(afterRestore[1].isTrashed)

        try await store.trashLayoutItem(id: topAction.id, at: pastDate)
        let purged = try await store.purgeTrashedLayoutItems(olderThan: Date())
        XCTAssertEqual(purged, 1)
        let afterPurge = try await store.loadLayoutItems()
        XCTAssertEqual(afterPurge.count, 1)

        // Extension-scoped OptionValues (all 5 OptionValueModel cases)
        let extOptions: [String: OptionValueModel] = [
            "apiKey": .string("secret-xyz"),
            "enabled": .bool(true),
            "retries": .int(4),
            "threshold": .double(0.75),
            "languages": .stringArray(["en", "fr", "de"])
        ]
        try await store.saveOptionValues(extOptions, extensionIdentifier: "com.example.translate")
        let loadedOptions = try await store.loadOptionValues(extensionIdentifier: "com.example.translate")
        XCTAssertEqual(loadedOptions, extOptions)

        // AppRules & WebsiteRules
        let appRules = [
            AppRule(bundleIdentifier: "com.apple.Terminal", displayName: "Terminal", mode: .exclude),
            AppRule(bundleIdentifier: "com.apple.dt.Xcode", mode: .includeOnly, grabStrategyOverride: .accessibility)
        ]
        try await store.saveAppRules(appRules)
        let loadedAppRules = try await store.loadAppRules()
        XCTAssertEqual(loadedAppRules, appRules)

        let websiteRules = [
            WebsiteRule(pattern: "*.internal.example.com", mode: .exclude, note: "Intranet")
        ]
        try await store.saveWebsiteRules(websiteRules)
        let loadedWebsiteRules = try await store.loadWebsiteRules()
        XCTAssertEqual(loadedWebsiteRules, websiteRules)
    }

    func testPackagePackageFileAndExternalBlobStorageSQLite() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-pkg-sqlite-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("Packages.sqlite")
        let stack1 = try CoreDataStack(mode: .sqlite(url: dbURL))
        let store1 = CoreDataPersistenceStore(stack: stack1)

        // Include >256 KB blob to trigger CoreData external binary data storage on SQLite.
        let largeBinary = Data(repeating: 0xAB, count: 300_000)
        let sharedScript = Data("#!/bin/sh\necho hello\n".utf8)
        let sigBytes = Data("ed25519-signature-bytes".utf8)

        let package1 = StoredPackage(
            identifier: "ext.pkg.one",
            packageName: "Package One",
            fileName: "PackageOne.bobclipext",
            installMethod: .zipArchive,
            sigId: 1,
            sigData: sigBytes,
            files: [
                StoredPackageFile(path: "Config.json", executable: false, data: largeBinary),
                StoredPackageFile(path: "run.sh", executable: true, data: sharedScript)
            ]
        )
        let package2 = StoredPackage(
            identifier: "ext.pkg.two",
            packageName: "Package Two",
            fileName: "PackageTwo.bobclipext",
            installMethod: .folder,
            files: [
                StoredPackageFile(path: "run.sh", executable: true, data: sharedScript)
            ]
        )

        try await store1.savePackage(package1)
        try await store1.savePackage(package2)

        // Re-open SQLite DB via a fresh stack to verify real disk persistence & external blob retrieval.
        let stack2 = try CoreDataStack(mode: .sqlite(url: dbURL))
        let store2 = CoreDataPersistenceStore(stack: stack2)

        let loaded1 = try await store2.loadPackage(identifier: "ext.pkg.one")
        XCTAssertEqual(loaded1, package1)

        let all = try await store2.loadAllPackages()
        XCTAssertEqual(all.count, 2)

        let sharedDigest = StoredPackage.sha256Hex(of: sharedScript)
        let largeDigest = StoredPackage.sha256Hex(of: largeBinary)
        let loadedLargeBlob = try await store2.loadBlob(digest: largeDigest)
        XCTAssertEqual(loadedLargeBlob, largeBinary)

        // Deleting package1 removes largeBlob (unreferenced) while retaining sharedDigest (still used by package2).
        try await store2.deletePackage(identifier: "ext.pkg.one")
        let deletedPkg = try await store2.loadPackage(identifier: "ext.pkg.one")
        XCTAssertNil(deletedPkg)
        let nilLargeBlob = try await store2.loadBlob(digest: largeDigest)
        XCTAssertNil(nilLargeBlob)
        let retainedSharedBlob = try await store2.loadBlob(digest: sharedDigest)
        XCTAssertEqual(retainedSharedBlob, sharedScript)
    }
}
