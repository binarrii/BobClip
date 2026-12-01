import BobClipCore
import Foundation

/// Additional visual modifiers supported by BobClip's icon specifier syntax beyond `BobClipCore.IconModifier`.
public struct IconExtraModifiers: Codable, Sendable, Equatable, Hashable {
    public var isStrikethrough: Bool
    public var isMonospaced: Bool
    public var preserveAspect: Bool
    public var moveX: Double
    public var moveY: Double
    public var colorHex: String?

    public init(
        isStrikethrough: Bool = false,
        isMonospaced: Bool = false,
        preserveAspect: Bool = false,
        moveX: Double = 0,
        moveY: Double = 0,
        colorHex: String? = nil
    ) {
        self.isStrikethrough = isStrikethrough
        self.isMonospaced = isMonospaced
        self.preserveAspect = preserveAspect
        self.moveX = moveX
        self.moveY = moveY
        self.colorHex = colorHex
    }
}

/// Fully parsed icon specifier combining `BobClipCore.IconSpecifier` and extended rendering modifiers.
public struct ParsedIconSpecifier: Codable, Sendable, Equatable, Hashable {
    public var specifier: IconSpecifier
    public var extra: IconExtraModifiers

    public init(specifier: IconSpecifier, extra: IconExtraModifiers = .init()) {
        self.specifier = specifier
        self.extra = extra
    }

    public var modifiers: IconModifier {
        get { specifier.modifiers }
        set { specifier = Self.replacingModifiers(newValue, on: specifier) }
    }

    public var canonicalString: String {
        IconSpecifierParser.format(self)
    }

    public static func replacingModifiers(_ modifiers: IconModifier, on specifier: IconSpecifier) -> IconSpecifier {
        switch specifier {
        case .bundle(let path, _):
            return .bundle(path: path, modifiers: modifiers)
        case .symbol(let name, _):
            return .symbol(name: name, modifiers: modifiers)
        case .text(let value, _):
            return .text(value, modifiers: modifiers)
        case .iconify(let name, _):
            return .iconify(name: name, modifiers: modifiers)
        case .localFile(let path, _):
            return .localFile(path: path, modifiers: modifiers)
        case .dataURI(let uri, _):
            return .dataURI(uri, modifiers: modifiers)
        case .http(let url, _):
            return .http(url, modifiers: modifiers)
        }
    }
}

/// Parses and formats BobClip icon specifier strings and modifiers.
public enum IconSpecifierParser: Sendable {
    private enum SourceKind {
        case bundle(String)
        case symbol(String)
        case text(String)
        case iconify(String)
        case localFile(String)
        case dataURI(String)
        case http(URL)
    }

    /// Parses an icon specifier string (e.g. `"iconify:mdi:home circle filled #FF5500"`).
    public static func parse(_ raw: String) -> ParsedIconSpecifier? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let tokens = tokenize(trimmed)
        guard let firstToken = tokens.first else { return nil }

        guard let source = parseSourceToken(firstToken) else {
            return nil
        }

        var modifiers = IconModifier()
        var extra = IconExtraModifiers()

        var index = 1
        while index < tokens.count {
            let token = tokens[index]
            let lower = token.lowercased()

            // Two-word modifier phrases
            if index + 1 < tokens.count {
                let nextToken = tokens[index + 1]
                let nextLower = nextToken.lowercased()
                let pair = "\(lower) \(nextLower)"

                if pair == "preserve color" {
                    modifiers.preserveColor = true
                    index += 2
                    continue
                }
                if pair == "preserve aspect" {
                    extra.preserveAspect = true
                    index += 2
                    continue
                }
                if pair == "flip x" || pair == "flip horizontal" {
                    modifiers.flipHorizontal = true
                    index += 2
                    continue
                }
                if pair == "flip y" || pair == "flip vertical" {
                    modifiers.flipVertical = true
                    index += 2
                    continue
                }
                if pair == "move x" {
                    if index + 2 < tokens.count, let value = parseNumeric(tokens[index + 2]) {
                        extra.moveX = value
                        index += 3
                        continue
                    }
                }
                if pair == "move y" {
                    if index + 2 < tokens.count, let value = parseNumeric(tokens[index + 2]) {
                        extra.moveY = value
                        index += 3
                        continue
                    }
                }
                if let val = parseParenOrEqualsArg(prefix: "move x", combinedFirst: pair) {
                    extra.moveX = val
                    index += 2
                    continue
                }
                if let val = parseParenOrEqualsArg(prefix: "move y", combinedFirst: pair) {
                    extra.moveY = val
                    index += 2
                    continue
                }
                if lower == "move", let val = parsePrefixedNumeric(token: nextToken, prefixes: ["x(", "x=", "x:"]) {
                    extra.moveX = val
                    index += 2
                    continue
                }
                if lower == "move", let val = parsePrefixedNumeric(token: nextToken, prefixes: ["y(", "y=", "y:"]) {
                    extra.moveY = val
                    index += 2
                    continue
                }
            }

            // Single-token space-separated numeric modifiers: `scale 1.2`, `rotate 45`
            if (lower == "scale" || lower == "rotate"), index + 1 < tokens.count,
               let value = parseNumeric(tokens[index + 1]) {
                if lower == "scale" {
                    modifiers.scale = value
                } else {
                    modifiers.rotationDegrees = value
                }
                index += 2
                continue
            }

            // Single-token modifiers
            switch lower {
            case "circle":
                modifiers.shape = .circle
            case "square":
                modifiers.shape = .square
            case "search":
                modifiers.shape = .search
            case "filled", "fill":
                modifiers.isFilled = true
            case "strike", "strikethrough":
                extra.isStrikethrough = true
            case "monospaced", "mono":
                extra.isMonospaced = true
            case "monochrome":
                modifiers.isMonochrome = true
            case "preserve-color", "preservecolor":
                modifiers.preserveColor = true
            case "preserve-aspect", "preserveaspect":
                extra.preserveAspect = true
            case "flip-x", "flipx":
                modifiers.flipHorizontal = true
            case "flip-y", "flipy":
                modifiers.flipVertical = true
            default:
                if let hex = normalizeHexColor(token) {
                    extra.colorHex = hex
                } else if let scaleValue = parsePrefixedNumeric(token: token, prefixes: ["scale(", "scale=", "scale:"]) {
                    modifiers.scale = scaleValue
                } else if let rotateValue = parsePrefixedNumeric(token: token, prefixes: ["rotate(", "rotate=", "rotate:"]) {
                    modifiers.rotationDegrees = rotateValue
                } else if let moveXVal = parsePrefixedNumeric(
                    token: token,
                    prefixes: ["move-x(", "move-x=", "move-x:", "movex(", "movex=", "movex:"]
                ) {
                    extra.moveX = moveXVal
                } else if let moveYVal = parsePrefixedNumeric(
                    token: token,
                    prefixes: ["move-y(", "move-y=", "move-y:", "movey(", "movey=", "movey:"]
                ) {
                    extra.moveY = moveYVal
                } else if let badge = parseBadgeToken(token) {
                    modifiers.badgeText = badge
                }
            }

            index += 1
        }

        let specifier: IconSpecifier
        switch source {
        case .bundle(let path):
            specifier = .bundle(path: path, modifiers: modifiers)
        case .symbol(let name):
            specifier = .symbol(name: name, modifiers: modifiers)
        case .text(let value):
            specifier = .text(value, modifiers: modifiers)
        case .iconify(let name):
            specifier = .iconify(name: name, modifiers: modifiers)
        case .localFile(let path):
            specifier = .localFile(path: path, modifiers: modifiers)
        case .dataURI(let uri):
            specifier = .dataURI(uri, modifiers: modifiers)
        case .http(let url):
            specifier = .http(url, modifiers: modifiers)
        }

        return ParsedIconSpecifier(specifier: specifier, extra: extra)
    }

    /// Convenience helper returning just `BobClipCore.IconSpecifier`.
    public static func parseSpecifier(_ raw: String) -> IconSpecifier? {
        parse(raw)?.specifier
    }

    /// Formats a `ParsedIconSpecifier` back into canonical specifier string syntax.
    public static func format(_ parsed: ParsedIconSpecifier) -> String {
        format(parsed.specifier, extra: parsed.extra)
    }

    /// Formats a `BobClipCore.IconSpecifier` and optional extra modifiers into canonical specifier syntax.
    public static func format(_ specifier: IconSpecifier, extra: IconExtraModifiers = .init()) -> String {
        var parts: [String] = []

        switch specifier {
        case .bundle(let path, _):
            parts.append("bundle:\(quoteIfNeeded(path))")
        case .symbol(let name, _):
            parts.append("symbol:\(name)")
        case .text(let text, _):
            parts.append("text:\(quoteIfNeeded(text))")
        case .iconify(let name, _):
            let normalized = normalizeIconifyName(name)
            parts.append("iconify:\(normalized)")
        case .localFile(let path, _):
            parts.append("file:\(quoteIfNeeded(path))")
        case .dataURI(let uri, _):
            let normalized = uri.lowercased().hasPrefix("data:") ? uri : "data:\(uri)"
            parts.append(normalized)
        case .http(let url, _):
            parts.append(url.absoluteString)
        }

        let mods = specifier.modifiers
        if let shape = mods.shape {
            parts.append(shape.rawValue)
        }
        if mods.isFilled {
            parts.append("filled")
        }
        if extra.isStrikethrough {
            parts.append("strike")
        }
        if extra.isMonospaced {
            parts.append("monospaced")
        }
        if mods.preserveColor {
            parts.append("preserve color")
        }
        if extra.preserveAspect {
            parts.append("preserve aspect")
        }
        if mods.isMonochrome {
            parts.append("monochrome")
        }
        if mods.flipHorizontal {
            parts.append("flip x")
        }
        if mods.flipVertical {
            parts.append("flip y")
        }
        if extra.moveX != 0 {
            parts.append("move x(\(formatNumber(extra.moveX)))")
        }
        if extra.moveY != 0 {
            parts.append("move y(\(formatNumber(extra.moveY)))")
        }
        if let scale = mods.scale, scale != 1.0 {
            parts.append("scale(\(formatNumber(scale)))")
        }
        if let rotation = mods.rotationDegrees, rotation != 0 {
            parts.append("rotate(\(formatNumber(rotation)))")
        }
        if let hex = extra.colorHex.flatMap(normalizeHexColor) {
            parts.append(hex)
        }
        if let badge = mods.badgeText, !badge.isEmpty {
            parts.append("badge(\(quoteIfNeeded(badge)))")
        }

        return parts.joined(separator: " ")
    }

    /// Validates and normalizes `#RGB`, `#RRGGBB`, or `#RRGGBBAA` hex color strings to uppercase `#RRGGBB` / `#RRGGBBAA`.
    public static func normalizeHexColor(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        let hex = String(trimmed.dropFirst())
        guard hex.allSatisfy(\.isHexDigit) else { return nil }

        switch hex.count {
        case 3:
            let chars = Array(hex.uppercased())
            return "#\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
        case 6, 8:
            return "#\(hex.uppercased())"
        default:
            return nil
        }
    }

    // MARK: - Internal Parsing Helpers

    private static func parseSourceToken(_ token: String) -> SourceKind? {
        let unquoted = stripQuotes(token)
        let lower = unquoted.lowercased()

        if lower.hasPrefix("bundle:") {
            let value = stripQuotes(String(unquoted.dropFirst("bundle:".count)))
            return value.isEmpty ? nil : .bundle(value)
        }
        if lower.hasPrefix("symbol:") {
            let value = stripQuotes(String(unquoted.dropFirst("symbol:".count)))
            return value.isEmpty ? nil : .symbol(value)
        }
        if lower.hasPrefix("text:") {
            let value = stripQuotes(String(unquoted.dropFirst("text:".count)))
            return value.isEmpty ? nil : .text(value)
        }
        if lower.hasPrefix("iconify:") {
            let value = stripQuotes(String(unquoted.dropFirst("iconify:".count)))
            let normalized = normalizeIconifyName(value)
            return normalized.isEmpty ? nil : .iconify(normalized)
        }
        if lower.hasPrefix("file:") {
            var value = stripQuotes(String(unquoted.dropFirst("file:".count)))
            if value.hasPrefix("//"), let url = URL(string: "file:\(value)") {
                value = url.path
            }
            return value.isEmpty ? nil : .localFile(value)
        }
        if lower.hasPrefix("data:") {
            return unquoted.count > "data:".count ? .dataURI(unquoted) : nil
        }
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            guard let url = URL(string: unquoted) else { return nil }
            return .http(url)
        }
        if lower.hasPrefix("https:") {
            let remainder = String(unquoted.dropFirst("https:".count))
            let candidate = remainder.hasPrefix("//") ? "https:\(remainder)" : "https://\(remainder)"
            guard let url = URL(string: candidate) else { return nil }
            return .http(url)
        }
        if lower.hasPrefix("http:") {
            let remainder = String(unquoted.dropFirst("http:".count))
            let candidate = remainder.hasPrefix("//") ? "http:\(remainder)" : "http://\(remainder)"
            guard let url = URL(string: candidate) else { return nil }
            return .http(url)
        }

        // Bare bracket shorthand `[[AB]]` -> text
        if unquoted.hasPrefix("[[") && unquoted.hasSuffix("]]") && unquoted.count > 4 {
            let inner = String(unquoted.dropFirst(2).dropLast(2))
            return .text(inner)
        }

        // Bare file paths with known asset extensions
        let imageExtensions = [".svg", ".png", ".pdf", ".icns", ".jpg", ".jpeg", ".tiff"]
        if imageExtensions.contains(where: { lower.hasSuffix($0) }) {
            return .localFile(unquoted)
        }

        // Fallback: treat bare token without colon as SF symbol name
        if !unquoted.contains(":") {
            return .symbol(unquoted)
        }

        return nil
    }

    private static func normalizeIconifyName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(":") {
            return trimmed
        }
        if let slash = trimmed.firstIndex(of: "/") {
            let set = trimmed[..<slash]
            let name = trimmed[trimmed.index(after: slash)...]
            return "\(set):\(name)"
        }
        return trimmed
    }

    private static func tokenize(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes: Character?
        var parenDepth = 0

        for char in input {
            if let quote = inQuotes {
                current.append(char)
                if char == quote {
                    inQuotes = nil
                }
                continue
            }

            if char == "\"" || char == "'" {
                inQuotes = char
                current.append(char)
                continue
            }

            if char == "(" {
                parenDepth += 1
                current.append(char)
                continue
            }

            if char == ")" && parenDepth > 0 {
                parenDepth -= 1
                current.append(char)
                continue
            }

            if char.isWhitespace && parenDepth == 0 {
                if !current.isEmpty {
                    tokens.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                current.append(char)
            }
        }

        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func stripQuotes(_ token: String) -> String {
        guard token.count >= 2 else { return token }
        if (token.hasPrefix("\"") && token.hasSuffix("\"")) || (token.hasPrefix("'") && token.hasSuffix("'")) {
            return String(token.dropFirst().dropLast())
        }
        return token
    }

    private static func quoteIfNeeded(_ value: String) -> String {
        if value.contains(where: \.isWhitespace) {
            return "\"\(value)\""
        }
        return value
    }

    private static func parseParenOrEqualsArg(prefix: String, combinedFirst: String) -> Double? {
        let lower = combinedFirst.lowercased()
        for sep in ["(", "=", ":"] {
            let target = "\(prefix)\(sep)"
            if lower.hasPrefix(target) {
                var rest = String(combinedFirst.dropFirst(target.count))
                if sep == "(" && rest.hasSuffix(")") {
                    rest.removeLast()
                }
                return parseNumeric(rest)
            }
        }
        return nil
    }

    private static func parsePrefixedNumeric(token: String, prefixes: [String]) -> Double? {
        let lower = token.lowercased()
        for prefix in prefixes {
            if lower.hasPrefix(prefix) {
                var body = String(token.dropFirst(prefix.count))
                if prefix.hasSuffix("(") && body.hasSuffix(")") {
                    body.removeLast()
                }
                return parseNumeric(body)
            }
        }
        return nil
    }

    private static func parseNumeric(_ raw: String) -> Double? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var isPercent = false
        if cleaned.hasSuffix("%") {
            isPercent = true
            cleaned.removeLast()
        } else if cleaned.hasSuffix("deg") {
            cleaned.removeLast(3)
        } else if cleaned.hasSuffix("px") {
            cleaned.removeLast(2)
        }
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return isPercent ? value / 100.0 : value
    }

    private static func parseBadgeToken(_ token: String) -> String? {
        let lower = token.lowercased()
        if lower.hasPrefix("badge(") && token.hasSuffix(")") {
            return stripQuotes(String(token.dropFirst("badge(".count).dropLast()))
        }
        if lower.hasPrefix("badge:") {
            return stripQuotes(String(token.dropFirst("badge:".count)))
        }
        return nil
    }

    private static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        var formatted = String(format: "%.4f", value)
        while formatted.hasSuffix("0") {
            formatted.removeLast()
        }
        if formatted.hasSuffix(".") {
            formatted.removeLast()
        }
        return formatted
    }
}
