import BobClipCore
import Foundation

/// Errors raised when parsing or validating `/icon` specifier query parameters.
public enum HTTPServerIconParseError: Error, Sendable, Equatable {
    case emptySpecifier
    case disallowedLocalFile
    case invalidSpecifier(String)
}

/// Result of parsing a specifier string for `/icon`, preserving extended metadata alongside `IconSpecifier`.
public struct ParsedHTTPServerIcon: Sendable, Equatable {
    public var specifier: IconSpecifier
    public var isStrikethrough: Bool
    public var isMonospaced: Bool
    public var preserveAspect: Bool
    public var colorHex: String?

    public init(
        specifier: IconSpecifier,
        isStrikethrough: Bool = false,
        isMonospaced: Bool = false,
        preserveAspect: Bool = false,
        colorHex: String? = nil
    ) {
        self.specifier = specifier
        self.isStrikethrough = isStrikethrough
        self.isMonospaced = isMonospaced
        self.preserveAspect = preserveAspect
        self.colorHex = colorHex
    }
}

/// Clean-room specifier parser for `LocalHTTPServer`'s `/icon` endpoint.
/// Supports both canonical suffix modifiers (`symbol:star circle filled`) and prefix modifiers,
/// and explicitly rejects `localFile` specifiers and filesystem paths to prevent local file disclosure.
public enum HTTPServerIconSpecifierParser: Sendable {
    private enum SourceKind {
        case bundle(String)
        case symbol(String)
        case text(String)
        case iconify(String)
        case dataURI(String)
        case http(URL)
    }

    public static func parse(specifier rawSpecifier: String, color: String? = nil) throws -> IconSpecifier {
        try parseDetailed(specifier: rawSpecifier, color: color).specifier
    }

    public static func parseDetailed(specifier rawSpecifier: String, color: String? = nil) throws -> ParsedHTTPServerIcon {
        let trimmed = rawSpecifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw HTTPServerIconParseError.emptySpecifier
        }

        let tokens = tokenize(trimmed)
        guard !tokens.isEmpty else {
            throw HTTPServerIconParseError.emptySpecifier
        }

        // First reject any localFile/path-traversal token anywhere in the specifier.
        for token in tokens {
            if isDisallowedLocalFileToken(token) {
                throw HTTPServerIconParseError.disallowedLocalFile
            }
        }

        // Locate the source token (either at index 0 as in UISystem.IconSpecifierParser, or elsewhere if prefixed with modifiers).
        var sourceIndex: Int?
        var explicitSource: SourceKind?

        for (idx, token) in tokens.enumerated() {
            if let parsed = try parseExplicitSourceToken(token) {
                sourceIndex = idx
                explicitSource = parsed
                break
            }
        }

        // Parse modifiers from all non-source tokens (handling two-word modifiers safely).
        var modifiers = IconModifier()
        var isStrikethrough = false
        var isMonospaced = false
        var preserveAspect = false
        var colorHex: String?
        var unmatchedTokens: [(index: Int, token: String)] = []

        var idx = 0
        while idx < tokens.count {
            if idx == sourceIndex {
                idx += 1
                continue
            }

            let token = tokens[idx]
            let lower = token.lowercased()

            // Two-word modifier phrases (avoiding swallowing the source token)
            if idx + 1 < tokens.count && (idx + 1) != sourceIndex {
                let nextToken = tokens[idx + 1]
                let nextLower = nextToken.lowercased()
                let pair = "\(lower) \(nextLower)"

                if pair == "preserve color" {
                    modifiers.preserveColor = true
                    idx += 2
                    continue
                }
                if pair == "preserve aspect" {
                    preserveAspect = true
                    idx += 2
                    continue
                }
                if pair == "flip x" || pair == "flip horizontal" {
                    modifiers.flipHorizontal = true
                    idx += 2
                    continue
                }
                if pair == "flip y" || pair == "flip vertical" {
                    modifiers.flipVertical = true
                    idx += 2
                    continue
                }
                if pair == "move x" || pair == "move y" {
                    if idx + 2 < tokens.count && (idx + 2) != sourceIndex, parseNumeric(tokens[idx + 2]) != nil {
                        idx += 3
                        continue
                    }
                }
                if lower == "move", parsePrefixedNumeric(token: nextToken, prefixes: ["x(", "x=", "x:", "y(", "y=", "y:"]) != nil {
                    idx += 2
                    continue
                }
                if (lower == "scale" || lower == "rotate"), let numeric = parseNumeric(nextToken) {
                    if lower == "scale" {
                        modifiers.scale = numeric
                    } else {
                        modifiers.rotationDegrees = numeric
                    }
                    idx += 2
                    continue
                }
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
                isStrikethrough = true
            case "monospaced", "mono":
                isMonospaced = true
            case "monochrome":
                modifiers.isMonochrome = true
            case "preserve-color", "preservecolor":
                modifiers.preserveColor = true
            case "preserve-aspect", "preserveaspect":
                preserveAspect = true
            case "flip-x", "flipx":
                modifiers.flipHorizontal = true
            case "flip-y", "flipy":
                modifiers.flipVertical = true
            default:
                if let hex = normalizeHexColor(token) {
                    colorHex = hex
                    modifiers.preserveColor = true
                } else if let scaleValue = parsePrefixedNumeric(token: token, prefixes: ["scale(", "scale=", "scale:"]) {
                    modifiers.scale = scaleValue
                } else if let rotateValue = parsePrefixedNumeric(token: token, prefixes: ["rotate(", "rotate=", "rotate:"]) {
                    modifiers.rotationDegrees = rotateValue
                } else if parsePrefixedNumeric(
                    token: token,
                    prefixes: [
                        "move-x(", "move-x=", "move-x:", "movex(", "movex=", "movex:",
                        "move-y(", "move-y=", "move-y:", "movey(", "movey=", "movey:"
                    ]
                ) != nil {
                    // Recognized positional modifier; consumed without error.
                } else if let badge = parseBadgeToken(token) {
                    modifiers.badgeText = badge
                } else {
                    unmatchedTokens.append((idx, token))
                }
            }

            idx += 1
        }

        // Apply optional `color` query parameter
        if let color, !color.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmedColor = color.trimmingCharacters(in: .whitespacesAndNewlines)
            let loweredColor = trimmedColor.lowercased()
            if loweredColor == "mono" || loweredColor == "monochrome" {
                modifiers.isMonochrome = true
            } else if let hex = normalizeHexColor(trimmedColor) {
                colorHex = hex
                modifiers.preserveColor = true
            } else if loweredColor == "preserve" || loweredColor == "color" || loweredColor == "original" {
                modifiers.preserveColor = true
            } else {
                modifiers.preserveColor = true
            }
        }

        let resolvedSource: SourceKind
        if let explicitSource {
            resolvedSource = explicitSource
        } else if unmatchedTokens.count == 1 {
            let bare = stripQuotes(unmatchedTokens[0].token)
            if bare.contains(":") {
                throw HTTPServerIconParseError.invalidSpecifier(rawSpecifier)
            }
            if isDisallowedLocalFileToken(bare) {
                throw HTTPServerIconParseError.disallowedLocalFile
            }
            resolvedSource = .text(bare)
        } else {
            throw HTTPServerIconParseError.invalidSpecifier(rawSpecifier)
        }

        let specifier: IconSpecifier
        switch resolvedSource {
        case .bundle(let path):
            specifier = .bundle(path: path, modifiers: modifiers)
        case .symbol(let name):
            specifier = .symbol(name: name, modifiers: modifiers)
        case .text(let value):
            specifier = .text(value, modifiers: modifiers)
        case .iconify(let name):
            specifier = .iconify(name: name, modifiers: modifiers)
        case .dataURI(let uri):
            specifier = .dataURI(uri, modifiers: modifiers)
        case .http(let url):
            specifier = .http(url, modifiers: modifiers)
        }

        return ParsedHTTPServerIcon(
            specifier: specifier,
            isStrikethrough: isStrikethrough,
            isMonospaced: isMonospaced,
            preserveAspect: preserveAspect,
            colorHex: colorHex
        )
    }

    // MARK: - Token & Source Helpers

    private static func parseExplicitSourceToken(_ token: String) throws -> SourceKind? {
        let unquoted = stripQuotes(token)
        let lower = unquoted.lowercased()

        if lower.hasPrefix("symbol:") {
            let value = stripQuotes(String(unquoted.dropFirst("symbol:".count))).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { throw HTTPServerIconParseError.invalidSpecifier(token) }
            return .symbol(value)
        }
        if lower.hasPrefix("text:") {
            let value = stripQuotes(String(unquoted.dropFirst("text:".count)))
            guard !value.isEmpty else { throw HTTPServerIconParseError.invalidSpecifier(token) }
            return .text(value)
        }
        if lower.hasPrefix("iconify:") {
            let value = stripQuotes(String(unquoted.dropFirst("iconify:".count))).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { throw HTTPServerIconParseError.invalidSpecifier(token) }
            return .iconify(value)
        }
        if lower.hasPrefix("bundle:") {
            let value = stripQuotes(String(unquoted.dropFirst("bundle:".count))).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !value.contains("..") else {
                throw HTTPServerIconParseError.disallowedLocalFile
            }
            return .bundle(value)
        }
        if lower.hasPrefix("data:") {
            guard unquoted.count > "data:".count else {
                throw HTTPServerIconParseError.invalidSpecifier(token)
            }
            return .dataURI(unquoted)
        }
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            guard let url = URL(string: unquoted) else {
                throw HTTPServerIconParseError.invalidSpecifier(token)
            }
            return .http(url)
        }
        if lower.hasPrefix("https:") {
            let remainder = String(unquoted.dropFirst("https:".count))
            let candidate = remainder.hasPrefix("//") ? "https:\(remainder)" : "https://\(remainder)"
            guard let url = URL(string: candidate) else {
                throw HTTPServerIconParseError.invalidSpecifier(token)
            }
            return .http(url)
        }
        if lower.hasPrefix("http:") {
            let remainder = String(unquoted.dropFirst("http:".count))
            let candidate = remainder.hasPrefix("//") ? "http:\(remainder)" : "http://\(remainder)"
            guard let url = URL(string: candidate) else {
                throw HTTPServerIconParseError.invalidSpecifier(token)
            }
            return .http(url)
        }
        if unquoted.hasPrefix("[[") && unquoted.hasSuffix("]]") && unquoted.count > 4 {
            let inner = String(unquoted.dropFirst(2).dropLast(2))
            return .text(inner)
        }
        return nil
    }

    private static func isDisallowedLocalFileToken(_ token: String) -> Bool {
        let unquoted = stripQuotes(token)
        let lower = unquoted.lowercased()

        if lower.hasPrefix("file:") || lower.hasPrefix("localfile:") || lower.hasPrefix("file://") {
            return true
        }
        if unquoted.hasPrefix("/") || unquoted.hasPrefix("~/") || unquoted.hasPrefix("./") || unquoted.hasPrefix("../") {
            return true
        }
        if unquoted.contains("..") {
            return true
        }
        let imageExtensions = [".svg", ".png", ".pdf", ".icns", ".jpg", ".jpeg", ".tiff"]
        if !lower.hasPrefix("bundle:") && !lower.hasPrefix("http:") && !lower.hasPrefix("https:") && !lower.hasPrefix("data:") {
            if imageExtensions.contains(where: { lower.hasSuffix($0) }) {
                return true
            }
        }
        if !lower.hasPrefix("http://")
            && !lower.hasPrefix("https://")
            && !lower.hasPrefix("http:")
            && !lower.hasPrefix("https:")
            && !lower.hasPrefix("data:")
            && !lower.hasPrefix("symbol:")
            && !lower.hasPrefix("text:")
            && !lower.hasPrefix("iconify:")
            && !lower.hasPrefix("bundle:")
            && !lower.hasPrefix("badge(")
            && !lower.hasPrefix("badge:")
            && unquoted.contains("/") {
            return true
        }
        return false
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

    private static func normalizeHexColor(_ raw: String) -> String? {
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

    private static func parsePrefixedNumeric(token: String, prefixes: [String]) -> Double? {
        let lower = token.lowercased()
        for prefix in prefixes where lower.hasPrefix(prefix) {
            var body = String(token.dropFirst(prefix.count))
            if prefix.hasSuffix("(") && body.hasSuffix(")") {
                body.removeLast()
            }
            return parseNumeric(body)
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
}
