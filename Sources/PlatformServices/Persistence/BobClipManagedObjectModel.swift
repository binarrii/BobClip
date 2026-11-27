import CoreData
import Foundation

// MARK: - Managed Object Subclasses

@objc(BobClipLayoutItemMO)
public final class LayoutItemMO: NSManagedObject {
    @NSManaged public var identifier: String
    @NSManaged public var providerIdentifier: String
    @NSManaged public var name: String?
    @NSManaged public var icon: String?
    @NSManaged public var color: String?
    @NSManaged public var optionDigest: String?
    @NSManaged public var trashedAt: Date?
    @NSManaged public var kind: Int16
    @NSManaged public var presentationMode: Int16
    @NSManaged public var sortKey: NSDecimalNumber
    @NSManaged public var enabled: Bool
    @NSManaged public var canonical: Bool
    @NSManaged public var parent: LayoutItemMO?
    @NSManaged public var children: Set<LayoutItemMO>?
}

@objc(BobClipOptionValueMO)
public final class OptionValueMO: NSManagedObject {
    @NSManaged public var identifier: String
    @NSManaged public var layoutItemIdentifier: String?
    @NSManaged public var recordIdentifier: String
    @NSManaged public var stringValue: String?
    @NSManaged public var boolValue: Bool
    @NSManaged public var kind: Int16
}

@objc(BobClipPackageMO)
public final class PackageMO: NSManagedObject {
    @NSManaged public var identifier: String
    @NSManaged public var recordIdentifier: String
    @NSManaged public var packageName: String
    @NSManaged public var fileName: String
    @NSManaged public var digest: String
    @NSManaged public var installMethod: Int16
    @NSManaged public var sigId: Int16
    @NSManaged public var sigData: NSData?
    @NSManaged public var packageFiles: Set<PackageFileMO>?
}

@objc(BobClipPackageFileMO)
public final class PackageFileMO: NSManagedObject {
    @NSManaged public var path: String
    @NSManaged public var executable: Bool
    @NSManaged public var package: PackageMO?
    @NSManaged public var blob: BlobMO?
}

@objc(BobClipBlobMO)
public final class BlobMO: NSManagedObject {
    @NSManaged public var digest: String
    @NSManaged public var size: Int32
    @NSManaged public var data: Data
    @NSManaged public var packageFiles: Set<PackageFileMO>?
}

// MARK: - Programmatic CloudKit-Compatible NSManagedObjectModel

/// Builds and validates BobClip's programmatic CoreData `NSManagedObjectModel`
/// adhering strictly to `NSPersistentCloudKitContainer` schema requirements.
public enum BobClipManagedObjectModel {
    public static let entityNames: [String] = [
        "LayoutItem",
        "OptionValue",
        "Package",
        "PackageFile",
        "Blob"
    ]

    /// Shared model instance so CoreData does not warn about duplicate model instances in tests.
    /// Safe because `makeModel()` returns a fully constructed model that is never mutated afterward.
    public nonisolated(unsafe) static let sharedModel: NSManagedObjectModel = makeModel()

    /// Constructs a fresh programmatic `NSManagedObjectModel` containing the 5 BobClip entities.
    public static func makeModel() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()

        let layoutItemEntity = NSEntityDescription()
        layoutItemEntity.name = "LayoutItem"
        layoutItemEntity.managedObjectClassName = NSStringFromClass(LayoutItemMO.self)

        let optionValueEntity = NSEntityDescription()
        optionValueEntity.name = "OptionValue"
        optionValueEntity.managedObjectClassName = NSStringFromClass(OptionValueMO.self)

        let packageEntity = NSEntityDescription()
        packageEntity.name = "Package"
        packageEntity.managedObjectClassName = NSStringFromClass(PackageMO.self)

        let packageFileEntity = NSEntityDescription()
        packageFileEntity.name = "PackageFile"
        packageFileEntity.managedObjectClassName = NSStringFromClass(PackageFileMO.self)

        let blobEntity = NSEntityDescription()
        blobEntity.name = "Blob"
        blobEntity.managedObjectClassName = NSStringFromClass(BlobMO.self)

        // MARK: LayoutItem Attributes & Relationships
        let liParentRel = NSRelationshipDescription()
        liParentRel.name = "parent"
        liParentRel.destinationEntity = layoutItemEntity
        liParentRel.minCount = 0
        liParentRel.maxCount = 1
        liParentRel.isOptional = true
        liParentRel.deleteRule = .nullifyDeleteRule

        let liChildrenRel = NSRelationshipDescription()
        liChildrenRel.name = "children"
        liChildrenRel.destinationEntity = layoutItemEntity
        liChildrenRel.minCount = 0
        liChildrenRel.maxCount = 0
        liChildrenRel.isOptional = true
        liChildrenRel.deleteRule = .cascadeDeleteRule

        liParentRel.inverseRelationship = liChildrenRel
        liChildrenRel.inverseRelationship = liParentRel

        layoutItemEntity.properties = [
            makeAttribute(name: "identifier", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "providerIdentifier", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "name", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "icon", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "color", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "optionDigest", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "trashedAt", type: .dateAttributeType, isOptional: true),
            makeAttribute(name: "kind", type: .integer16AttributeType, isOptional: false, defaultValue: Int16(0)),
            makeAttribute(name: "presentationMode", type: .integer16AttributeType, isOptional: false, defaultValue: Int16(0)),
            makeAttribute(name: "sortKey", type: .decimalAttributeType, isOptional: false, defaultValue: NSDecimalNumber.zero),
            makeAttribute(name: "enabled", type: .booleanAttributeType, isOptional: false, defaultValue: true),
            makeAttribute(name: "canonical", type: .booleanAttributeType, isOptional: false, defaultValue: true),
            liParentRel,
            liChildrenRel
        ]

        // MARK: OptionValue Attributes
        optionValueEntity.properties = [
            makeAttribute(name: "identifier", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "layoutItemIdentifier", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "recordIdentifier", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "stringValue", type: .stringAttributeType, isOptional: true),
            makeAttribute(name: "boolValue", type: .booleanAttributeType, isOptional: false, defaultValue: false),
            makeAttribute(name: "kind", type: .integer16AttributeType, isOptional: false, defaultValue: Int16(0))
        ]

        // MARK: Package / PackageFile / Blob Relationships
        let pkgFilesRel = NSRelationshipDescription()
        pkgFilesRel.name = "packageFiles"
        pkgFilesRel.destinationEntity = packageFileEntity
        pkgFilesRel.minCount = 0
        pkgFilesRel.maxCount = 0
        pkgFilesRel.isOptional = true
        pkgFilesRel.deleteRule = .cascadeDeleteRule

        let pfPackageRel = NSRelationshipDescription()
        pfPackageRel.name = "package"
        pfPackageRel.destinationEntity = packageEntity
        pfPackageRel.minCount = 0
        pfPackageRel.maxCount = 1
        pfPackageRel.isOptional = true
        pfPackageRel.deleteRule = .nullifyDeleteRule

        pkgFilesRel.inverseRelationship = pfPackageRel
        pfPackageRel.inverseRelationship = pkgFilesRel

        let pfBlobRel = NSRelationshipDescription()
        pfBlobRel.name = "blob"
        pfBlobRel.destinationEntity = blobEntity
        pfBlobRel.minCount = 0
        pfBlobRel.maxCount = 1
        pfBlobRel.isOptional = true
        pfBlobRel.deleteRule = .nullifyDeleteRule

        let blobFilesRel = NSRelationshipDescription()
        blobFilesRel.name = "packageFiles"
        blobFilesRel.destinationEntity = packageFileEntity
        blobFilesRel.minCount = 0
        blobFilesRel.maxCount = 0
        blobFilesRel.isOptional = true
        blobFilesRel.deleteRule = .nullifyDeleteRule

        pfBlobRel.inverseRelationship = blobFilesRel
        blobFilesRel.inverseRelationship = pfBlobRel

        // MARK: Package Attributes
        let sigDataAttr = NSAttributeDescription()
        sigDataAttr.name = "sigData"
        sigDataAttr.attributeType = .transformableAttributeType
        sigDataAttr.isOptional = true
        sigDataAttr.valueTransformerName = NSValueTransformerName.secureUnarchiveFromDataTransformerName.rawValue
        sigDataAttr.attributeValueClassName = NSStringFromClass(NSData.self)

        packageEntity.properties = [
            makeAttribute(name: "identifier", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "recordIdentifier", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "packageName", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "fileName", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "digest", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "installMethod", type: .integer16AttributeType, isOptional: false, defaultValue: Int16(0)),
            makeAttribute(name: "sigId", type: .integer16AttributeType, isOptional: false, defaultValue: Int16(0)),
            sigDataAttr,
            pkgFilesRel
        ]

        // MARK: PackageFile Attributes
        packageFileEntity.properties = [
            makeAttribute(name: "path", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "executable", type: .booleanAttributeType, isOptional: false, defaultValue: false),
            pfPackageRel,
            pfBlobRel
        ]

        // MARK: Blob Attributes
        let blobDataAttr = makeAttribute(
            name: "data",
            type: .binaryDataAttributeType,
            isOptional: false,
            defaultValue: Data()
        )
        blobDataAttr.allowsExternalBinaryDataStorage = true

        blobEntity.properties = [
            makeAttribute(name: "digest", type: .stringAttributeType, isOptional: false, defaultValue: ""),
            makeAttribute(name: "size", type: .integer32AttributeType, isOptional: false, defaultValue: Int32(0)),
            blobDataAttr,
            blobFilesRel
        ]

        model.entities = [
            layoutItemEntity,
            optionValueEntity,
            packageEntity,
            packageFileEntity,
            blobEntity
        ]

        return model
    }

    /// Validates all CloudKit CoreData invariants on a model and returns any violations found.
    public static func cloudKitInvariantViolations(in model: NSManagedObjectModel = sharedModel) -> [String] {
        var violations: [String] = []
        for entity in model.entities {
            let entityName = entity.name ?? "<unnamed>"
            if !entity.uniquenessConstraints.isEmpty {
                violations.append("Entity \(entityName) defines uniquenessConstraints, which CloudKit forbids.")
            }
            for relationship in entity.relationshipsByName.values {
                if !relationship.isOptional {
                    violations.append("Relationship \(entityName).\(relationship.name) must be optional for CloudKit.")
                }
                guard let inverse = relationship.inverseRelationship else {
                    violations.append("Relationship \(entityName).\(relationship.name) is missing an inverse.")
                    continue
                }
                if inverse.inverseRelationship !== relationship {
                    violations.append("Relationship \(entityName).\(relationship.name) has asymmetric inverse.")
                }
            }
            for attribute in entity.attributesByName.values {
                if !attribute.isOptional && attribute.defaultValue == nil {
                    violations.append("Non-optional attribute \(entityName).\(attribute.name) must define a defaultValue.")
                }
            }
        }
        return violations
    }

    private static func makeAttribute(
        name: String,
        type: NSAttributeType,
        isOptional: Bool,
        defaultValue: Any? = nil
    ) -> NSAttributeDescription {
        let attr = NSAttributeDescription()
        attr.name = name
        attr.attributeType = type
        attr.isOptional = isOptional
        attr.defaultValue = defaultValue
        return attr
    }
}
