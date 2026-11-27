import BobClipCore
import Foundation

/// Statically scans JavaScript and TypeScript source files for capability requirements.
public enum EntitlementSniffer: Sendable {
    private static let networkPattern = #"(?<![A-Za-z0-9_$])(XMLHttpRequest|fetch|axios)\b"#
    private static let scriptMethodPattern = #"(?<![A-Za-z0-9_$])(runAppleScript|runShellScript|runShortcut)\b"#
    private static let shellTemplatePattern = #"(#!/(?:usr/bin/env|bin/)|(?<![A-Za-z0-9_$])shell\s*`|(?<![A-Za-z0-9_$])(?:shellScript|appleScript)\s*\()"#
    private static let dynamicPatterns = [
        #"\bexport\s+(?:async\s+)?function\s+actions\b"#,
        #"\bexport\s+(?:const|let|var)\s+actions\b"#,
        #"\b(?:module\.)?exports\.actions\s*="#,
        #"\bactions\s*:\s*(?:async\s+)?(?:function\b|\([^)]*\)\s*=>|[A-Za-z_$][A-Za-z0-9_$]*\s*=>|\[)"#,
        #"\bactions\s*\([^)]*\)\s*(?::\s*[^\{]+)?\{"#
    ]

    /// Scans JS/TS code (ignoring comments) to infer `.network`, `.script`, and `.dynamic` entitlements.
    public static func sniffEntitlements(in source: String) -> Set<ExtensionEntitlement> {
        guard !source.isEmpty else { return [] }
        let stripped = stripCommentsPreservingStrings(source)
        var result: Set<ExtensionEntitlement> = []

        if matches(networkPattern, in: stripped) {
            result.insert(.network)
        }
        if matches(scriptMethodPattern, in: stripped) || matches(shellTemplatePattern, in: stripped) {
            result.insert(.script)
        }
        for pattern in dynamicPatterns where matches(pattern, in: stripped) {
            result.insert(.dynamic)
            break
        }

        return result
    }

    private static func matches(_ pattern: String, in text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return false
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    /// Removes `//` and `/* ... */` comments while preserving string literals and template strings.
    static func stripCommentsPreservingStrings(_ source: String) -> String {
        let chars = Array(source)
        var out = ""
        out.reserveCapacity(chars.count)

        var i = 0
        var state: LexState = .code
        var prevNonWS: Character?

        enum LexState {
            case code
            case singleQuote
            case doubleQuote
            case templateLiteral
            case lineComment
            case blockComment
            case regexLiteral
        }

        while i < chars.count {
            let ch = chars[i]
            let next: Character? = (i + 1 < chars.count) ? chars[i + 1] : nil

            switch state {
            case .code:
                if ch == "/", next == "/" {
                    state = .lineComment
                    i += 2
                    continue
                }
                if ch == "/", next == "*" {
                    state = .blockComment
                    i += 2
                    continue
                }
                if ch == "'" {
                    state = .singleQuote
                    out.append(ch)
                } else if ch == "\"" {
                    state = .doubleQuote
                    out.append(ch)
                } else if ch == "`" {
                    state = .templateLiteral
                    out.append(ch)
                } else if ch == "/", isRegexStart(prevNonWS: prevNonWS) {
                    state = .regexLiteral
                    out.append(ch)
                } else {
                    out.append(ch)
                    if !ch.isWhitespace {
                        prevNonWS = ch
                    }
                }
                i += 1

            case .singleQuote:
                out.append(ch)
                if ch == "\\", let next {
                    out.append(next)
                    i += 2
                } else {
                    if ch == "'" { state = .code; prevNonWS = "'" }
                    i += 1
                }

            case .doubleQuote:
                out.append(ch)
                if ch == "\\", let next {
                    out.append(next)
                    i += 2
                } else {
                    if ch == "\"" { state = .code; prevNonWS = "\"" }
                    i += 1
                }

            case .templateLiteral:
                out.append(ch)
                if ch == "\\", let next {
                    out.append(next)
                    i += 2
                } else {
                    if ch == "`" { state = .code; prevNonWS = "`" }
                    i += 1
                }

            case .regexLiteral:
                out.append(ch)
                if ch == "\\", let next {
                    out.append(next)
                    i += 2
                } else if ch == "\n" {
                    state = .code
                } else {
                    if ch == "/" { state = .code; prevNonWS = "/" }
                    i += 1
                }

            case .lineComment:
                if ch == "\n" {
                    out.append("\n")
                    state = .code
                }
                i += 1

            case .blockComment:
                if ch == "*", next == "/" {
                    out.append(" ")
                    state = .code
                    i += 2
                } else {
                    if ch == "\n" { out.append("\n") }
                    i += 1
                }
            }
        }
        return out
    }

    private static func isRegexStart(prevNonWS: Character?) -> Bool {
        guard let prev = prevNonWS else { return true }
        return "=({[,;:!&|?+-*%^~<>".contains(prev)
    }
}
