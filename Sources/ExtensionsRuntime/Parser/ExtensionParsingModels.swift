import BobClipCore
import Foundation

/// Verification status of an extension package's cryptographic signature.
public enum ExtensionSignatureStatus: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case verified
    case unsigned
    case invalid
}

/// Detailed signature verification output for an extension bundle.
public struct SignatureVerificationResult: Codable, Sendable, Equatable, Hashable {
    public var status: ExtensionSignatureStatus
    public var keyIdentifier: String?
    public var signedAt: Date?
    public var reason: String?

    public init(
        status: ExtensionSignatureStatus,
        keyIdentifier: String? = nil,
        signedAt: Date? = nil,
        reason: String? = nil
    ) {
        self.status = status
        self.keyIdentifier = keyIdentifier
        self.signedAt = signedAt
        self.reason = reason
    }

    public static let unsigned = SignatureVerificationResult(status: .unsigned)
}

/// Format from which an extension package was loaded.
public enum ExtensionInstallFormat: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case snippet
    case directory
    case zipArchive
    case plistConfig
    case textConfig
}

/// Complete parsed representation of an extension package, config, or snippet.
public struct ParsedExtensionPackage: Codable, Sendable, Equatable, Hashable {
    public var summary: ExtensionPackageSummary
    public var files: [LoadedPackageFile]
    public var signature: SignatureVerificationResult
    public var format: ExtensionInstallFormat
    public var allowOtherOptionIds: Set<String>
    public var sourceSnippet: String?

    public init(
        summary: ExtensionPackageSummary,
        files: [LoadedPackageFile] = [],
        signature: SignatureVerificationResult = .unsigned,
        format: ExtensionInstallFormat,
        allowOtherOptionIds: Set<String> = [],
        sourceSnippet: String? = nil
    ) {
        self.summary = summary
        self.files = files
        self.signature = signature
        self.format = format
        self.allowOtherOptionIds = allowOtherOptionIds
        self.sourceSnippet = sourceSnippet
    }
}

/// Detected inline extension snippet within selected text for one-click install ("Inception").
public struct InceptionSnippetMatch: Codable, Sendable, Equatable, Hashable {
    public var snippetText: String
    public var package: ParsedExtensionPackage

    public init(snippetText: String, package: ParsedExtensionPackage) {
        self.snippetText = snippetText
        self.package = package
    }
}

/// Errors emitted while parsing or loading extension packages and snippets.
public enum ExtensionParserError: Error, LocalizedError, Sendable, Equatable {
    case emptyInput
    case invalidSnippetHeader
    case missingConfigFile
    case unsupportedConfigFormat(String)
    case malformedConfig(String)
    case invalidArchive(String)
    case pathTraversalDetected(String)
    case missingActionDefinition
    case fileReadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "Extension input is empty."
        case .invalidSnippetHeader:
            return "Text does not contain a valid extension snippet header."
        case .missingConfigFile:
            return "Extension bundle does not contain a Config.plist, Config.yaml, or Config.json file."
        case .unsupportedConfigFormat(let detail):
            return "Unsupported extension configuration format: \(detail)"
        case .malformedConfig(let detail):
            return "Malformed extension configuration: \(detail)"
        case .invalidArchive(let detail):
            return "Invalid extension archive: \(detail)"
        case .pathTraversalDetected(let path):
            return "Unsafe archive path rejected: \(path)"
        case .missingActionDefinition:
            return "Extension defines no executable actions."
        case .fileReadFailed(let detail):
            return "Failed to read extension file: \(detail)"
        }
    }
}

/// Convenience accessors over `ActionDefinition.metadata` for extended schema attributes.
public extension ActionDefinition {
    static let cleanQueryMetadataKey = "bobclip.cleanQuery"
    static let spacesAsPlusMetadataKey = "bobclip.spacesAsPlus"
    static let showAsTextMetadataKey = "bobclip.showAsText"
    static let isPrimaryMetadataKey = "bobclip.isPrimary"
    static let shiftTitleMetadataKey = "bobclip.shiftTitle"
    static let optionTitleMetadataKey = "bobclip.optionTitle"
    static let submenuJSONMetadataKey = "bobclip.submenuJSON"
    static let packageBasePathMetadataKey = "bobclip.packageBasePath"
    static let dynamicActionIndexMetadataKey = "bobclip.dynamicActionIndex"
    static let headerTextMetadataKey = "bobclip.headerText"
    static let replacementTextMetadataKey = "bobclip.replacementText"
    static let targetWordRangeLocationKey = "bobclip.targetWordLocation"
    static let targetWordRangeLengthKey = "bobclip.targetWordLength"
    static let languageCodeMetadataKey = "bobclip.languageCode"
    static let authScopeMetadataKey = "bobclip.authScope"

    var authScope: AuthKeychainScope {
        metadata[Self.authScopeMetadataKey].flatMap(AuthKeychainScope.init(rawValue:)) ?? .local
    }

    var cleanQuery: Bool {
        metadata[Self.cleanQueryMetadataKey] == "true"
    }

    var spacesAsPlus: Bool {
        metadata[Self.spacesAsPlusMetadataKey] == "true"
    }

    var showAsText: Bool {
        metadata[Self.showAsTextMetadataKey] == "true"
    }

    var isPrimary: Bool {
        metadata[Self.isPrimaryMetadataKey] == "true"
    }

    var isSeparator: Bool {
        if case .custom(let name) = kind {
            return name == "separator"
        }
        return false
    }

    var isHeading: Bool {
        if case .custom(let name) = kind {
            return name == "heading"
        }
        return false
    }

    var isSubmenu: Bool {
        if case .custom(let name) = kind {
            return name == "submenu"
        }
        return false
    }

    var submenuItems: [ActionDefinition] {
        guard let raw = metadata[Self.submenuJSONMetadataKey],
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([ActionDefinition].self, from: data) else {
            return []
        }
        return decoded
    }

    func alternateTitle(for modifiers: ModifierFlags) -> String {
        if modifiers.contains(.shift), let shiftTitle = metadata[Self.shiftTitleMetadataKey], !shiftTitle.isEmpty {
            return shiftTitle
        }
        if modifiers.contains(.option), let optionTitle = metadata[Self.optionTitleMetadataKey], !optionTitle.isEmpty {
            return optionTitle
        }
        return title
    }
}
