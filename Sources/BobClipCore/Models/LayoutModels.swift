import Foundation

/// Kind of entry stored in the popup/settings layout tree.
public enum LayoutItemKind: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case action
    case folder
    case separator
    case sectionBreak
    case pageBreak
}

/// How action labels and icons are rendered inside the popup bar.
public enum PresentationMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case automatic
    case iconOnly
    case textOnly
    case iconAndText
}

/// Popup appearance theme preference.
public enum PopupTheme: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case light
    case dark
    case auto
    case autoInverse
}

/// Preferred popup placement relative to the text selection.
public enum PopupPosition: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case above
    case below
}

/// Popup bar scaling preset.
public enum PopupSize: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case small
    case normal
    case large
    case extraLarge
}

/// Typed option value persisted for an extension or action instance.
public enum OptionValueModel: Codable, Sendable, Equatable, Hashable {
    case string(String)
    case bool(Bool)
    case int(Int)
    case double(Double)
    case stringArray([String])

    private enum CodingKeys: String, CodingKey {
        case type
        case value
    }

    private enum ValueType: String, Codable {
        case string
        case bool
        case int
        case double
        case stringArray
    }

    public init(from decoder: Decoder) throws {
        // Support both tagged object representation and bare JSON primitives.
        if let container = try? decoder.container(keyedBy: CodingKeys.self),
           let type = try? container.decode(ValueType.self, forKey: .type) {
            switch type {
            case .string:
                self = .string(try container.decode(String.self, forKey: .value))
            case .bool:
                self = .bool(try container.decode(Bool.self, forKey: .value))
            case .int:
                self = .int(try container.decode(Int.self, forKey: .value))
            case .double:
                self = .double(try container.decode(Double.self, forKey: .value))
            case .stringArray:
                self = .stringArray(try container.decode([String].self, forKey: .value))
            }
            return
        }

        let single = try decoder.singleValueContainer()
        if let boolValue = try? single.decode(Bool.self) {
            self = .bool(boolValue)
        } else if let intValue = try? single.decode(Int.self) {
            self = .int(intValue)
        } else if let doubleValue = try? single.decode(Double.self) {
            self = .double(doubleValue)
        } else if let stringValue = try? single.decode(String.self) {
            self = .string(stringValue)
        } else if let arrayValue = try? single.decode([String].self) {
            self = .stringArray(arrayValue)
        } else {
            throw DecodingError.dataCorruptedError(
                in: single,
                debugDescription: "Unsupported OptionValueModel value"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .string(let value):
            try container.encode(ValueType.string, forKey: .type)
            try container.encode(value, forKey: .value)
        case .bool(let value):
            try container.encode(ValueType.bool, forKey: .type)
            try container.encode(value, forKey: .value)
        case .int(let value):
            try container.encode(ValueType.int, forKey: .type)
            try container.encode(value, forKey: .value)
        case .double(let value):
            try container.encode(ValueType.double, forKey: .type)
            try container.encode(value, forKey: .value)
        case .stringArray(let value):
            try container.encode(ValueType.stringArray, forKey: .type)
            try container.encode(value, forKey: .value)
        }
    }

    public var stringValue: String? {
        switch self {
        case .string(let value): return value
        case .bool(let value): return value ? "true" : "false"
        case .int(let value): return String(value)
        case .double(let value): return String(value)
        case .stringArray(let value): return value.joined(separator: ",")
        }
    }

    public var boolValue: Bool? {
        switch self {
        case .bool(let value): return value
        case .string(let value):
            switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no", "": return false
            default: return nil
            }
        case .int(let value): return value != 0
        case .double(let value): return value != 0
        case .stringArray(let value): return !value.isEmpty
        }
    }

    public var intValue: Int? {
        switch self {
        case .int(let value): return value
        case .double(let value): return Int(value)
        case .string(let value): return Int(value)
        case .bool(let value): return value ? 1 : 0
        case .stringArray: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let value): return value
        case .int(let value): return Double(value)
        case .string(let value): return Double(value)
        case .bool(let value): return value ? 1.0 : 0.0
        case .stringArray: return nil
        }
    }

    public var isTruthy: Bool {
        switch self {
        case .bool(let value): return value
        case .string(let value): return !value.isEmpty && value.lowercased() != "false" && value != "0"
        case .int(let value): return value != 0
        case .double(let value): return value != 0
        case .stringArray(let value): return !value.isEmpty
        }
    }
}

/// Persisted popup bar / settings layout entry supporting ordering, folders, and soft-delete.
public struct LayoutItemModel: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var kind: LayoutItemKind
    public var canonical: String
    public var sortKey: Decimal
    public var enabled: Bool
    public var presentation: PresentationMode
    public var customTitle: String?
    public var customIcon: IconSpecifier?
    public var optionDigest: String?
    public var options: [String: OptionValueModel]
    public var trashedAt: Date?
    public var children: [LayoutItemModel]
    public var parentId: UUID?

    public init(
        id: UUID = UUID(),
        kind: LayoutItemKind,
        canonical: String,
        sortKey: Decimal = 0,
        enabled: Bool = true,
        presentation: PresentationMode = .automatic,
        customTitle: String? = nil,
        customIcon: IconSpecifier? = nil,
        optionDigest: String? = nil,
        options: [String: OptionValueModel] = [:],
        trashedAt: Date? = nil,
        children: [LayoutItemModel] = [],
        parentId: UUID? = nil
    ) {
        self.id = id
        self.kind = kind
        self.canonical = canonical
        self.sortKey = sortKey
        self.enabled = enabled
        self.presentation = presentation
        self.customTitle = customTitle
        self.customIcon = customIcon
        self.optionDigest = optionDigest
        self.options = options
        self.trashedAt = trashedAt
        self.children = children
        self.parentId = parentId
    }

    public var isTrashed: Bool {
        trashedAt != nil
    }
}
