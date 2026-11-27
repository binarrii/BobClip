import Foundation

/// Clean-room YAML subset parser supporting mappings, sequences, flow collections,
/// block scalars (`|`, `>`), quoted strings, comments, and scalar types.
enum YAMLSubsetParser {
    enum Error: Swift.Error, LocalizedError {
        case syntaxError(line: Int, message: String)

        var errorDescription: String? {
            switch self {
            case .syntaxError(let line, let message):
                return "YAML syntax error at line \(line): \(message)"
            }
        }
    }

    private struct Line {
        let number: Int
        let indent: Int
        let content: String
        let raw: String
    }

    static func parse(_ source: String) throws -> Any {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return [String: Any]()
        }

        // Fast-path JSON objects and arrays
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
           let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            return json
        }

        let rawLines = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var lines: [Line] = []
        for (idx, rawLine) in rawLines.enumerated() {
            let lineNumber = idx + 1
            let indent = rawLine.prefix(while: { $0 == " " }).count
            let withoutLeading = String(rawLine.dropFirst(indent))
            let stripped = stripInlineComment(withoutLeading).trimmingCharacters(in: .whitespaces)
            if stripped.isEmpty || stripped == "---" || stripped == "..." {
                // Keep blank lines in rawLines via index, but skip in structural list unless block scalar reads rawLines
                continue
            }
            lines.append(Line(number: lineNumber, indent: indent, content: stripped, raw: rawLine))
        }

        guard !lines.isEmpty else {
            return [String: Any]()
        }

        var cursor = 0
        return try parseBlock(lines: lines, rawLines: rawLines, cursor: &cursor, minIndent: lines[0].indent)
    }

    private static func parseBlock(
        lines: [Line],
        rawLines: [String],
        cursor: inout Int,
        minIndent: Int
    ) throws -> Any {
        guard cursor < lines.count else { return [String: Any]() }
        let first = lines[cursor]
        if isSequenceLine(first.content) {
            return try parseSequence(lines: lines, rawLines: rawLines, cursor: &cursor, expectedIndent: first.indent)
        }
        if first.content.hasPrefix("{") || first.content.hasPrefix("[") {
            let flow = collectFlowText(lines: lines, cursor: &cursor)
            return try parseFlowValue(flow, line: first.number)
        }
        if splitMappingEntry(first.content) != nil {
            return try parseMapping(lines: lines, rawLines: rawLines, cursor: &cursor, expectedIndent: first.indent)
        }
        cursor += 1
        return parseScalar(first.content)
    }

    private static func parseMapping(
        lines: [Line],
        rawLines: [String],
        cursor: inout Int,
        expectedIndent: Int
    ) throws -> [String: Any] {
        var result: [String: Any] = [:]

        while cursor < lines.count {
            let line = lines[cursor]
            if line.indent < expectedIndent {
                break
            }
            if line.indent > expectedIndent {
                throw Error.syntaxError(line: line.number, message: "Unexpected indentation in mapping")
            }
            if isSequenceLine(line.content) {
                break
            }
            guard let (rawKey, rawValue) = splitMappingEntry(line.content) else {
                throw Error.syntaxError(line: line.number, message: "Expected key: value pair")
            }
            let key = unquoteKey(rawKey)
            cursor += 1

            if let blockScalar = parseBlockScalarIndicator(rawValue) {
                let text = consumeBlockScalar(
                    rawLines: rawLines,
                    lines: lines,
                    cursor: &cursor,
                    startRawIndex: line.number,
                    parentIndent: expectedIndent,
                    folded: blockScalar.folded,
                    chomp: blockScalar.chomp
                )
                result[key] = text
                continue
            }

            if rawValue.isEmpty {
                if cursor < lines.count {
                    let next = lines[cursor]
                    if next.indent > expectedIndent || (next.indent == expectedIndent && isSequenceLine(next.content)) {
                        result[key] = try parseBlock(
                            lines: lines,
                            rawLines: rawLines,
                            cursor: &cursor,
                            minIndent: next.indent
                        )
                        continue
                    }
                }
                result[key] = NSNull()
            } else if rawValue.hasPrefix("[") || rawValue.hasPrefix("{") {
                var flow = rawValue
                while !isBalancedFlow(flow), cursor < lines.count {
                    flow += "\n" + lines[cursor].content
                    cursor += 1
                }
                result[key] = try parseFlowValue(flow, line: line.number)
            } else {
                result[key] = parseScalar(rawValue)
            }
        }

        return result
    }

    private static func parseSequence(
        lines: [Line],
        rawLines: [String],
        cursor: inout Int,
        expectedIndent: Int
    ) throws -> [Any] {
        var items: [Any] = []

        while cursor < lines.count {
            let line = lines[cursor]
            if line.indent < expectedIndent {
                break
            }
            if line.indent > expectedIndent {
                break
            }
            guard isSequenceLine(line.content) else {
                break
            }

            let afterDash = String(line.content.dropFirst()).trimmingCharacters(in: .whitespaces)
            cursor += 1

            if afterDash.isEmpty {
                if cursor < lines.count, lines[cursor].indent > expectedIndent {
                    let child = try parseBlock(
                        lines: lines,
                        rawLines: rawLines,
                        cursor: &cursor,
                        minIndent: lines[cursor].indent
                    )
                    items.append(child)
                } else {
                    items.append(NSNull())
                }
                continue
            }

            if isSequenceLine(afterDash) {
                // Nested compact sequence `- - item`
                let nestedIndent = expectedIndent + 2
                let synthetic = Line(number: line.number, indent: nestedIndent, content: afterDash, raw: line.raw)
                var subLines = [synthetic]
                while cursor < lines.count, lines[cursor].indent >= nestedIndent {
                    subLines.append(lines[cursor])
                    cursor += 1
                }
                var subCursor = 0
                let nested = try parseSequence(
                    lines: subLines,
                    rawLines: rawLines,
                    cursor: &subCursor,
                    expectedIndent: nestedIndent
                )
                items.append(nested)
                continue
            }

            if let (rawKey, rawValue) = splitMappingEntry(afterDash) {
                let inlineIndent = line.indent + 2
                var dict: [String: Any] = [:]
                let key = unquoteKey(rawKey)

                if let blockScalar = parseBlockScalarIndicator(rawValue) {
                    dict[key] = consumeBlockScalar(
                        rawLines: rawLines,
                        lines: lines,
                        cursor: &cursor,
                        startRawIndex: line.number,
                        parentIndent: inlineIndent,
                        folded: blockScalar.folded,
                        chomp: blockScalar.chomp
                    )
                } else if rawValue.isEmpty {
                    if cursor < lines.count {
                        let next = lines[cursor]
                        if next.indent > inlineIndent || (next.indent == inlineIndent && isSequenceLine(next.content)) {
                            dict[key] = try parseBlock(
                                lines: lines,
                                rawLines: rawLines,
                                cursor: &cursor,
                                minIndent: next.indent
                            )
                        } else {
                            dict[key] = NSNull()
                        }
                    } else {
                        dict[key] = NSNull()
                    }
                } else if rawValue.hasPrefix("[") || rawValue.hasPrefix("{") {
                    var flow = rawValue
                    while !isBalancedFlow(flow), cursor < lines.count {
                        flow += "\n" + lines[cursor].content
                        cursor += 1
                    }
                    dict[key] = try parseFlowValue(flow, line: line.number)
                } else {
                    dict[key] = parseScalar(rawValue)
                }

                if cursor < lines.count, lines[cursor].indent >= inlineIndent, !isSequenceLine(lines[cursor].content) {
                    let rest = try parseMapping(
                        lines: lines,
                        rawLines: rawLines,
                        cursor: &cursor,
                        expectedIndent: lines[cursor].indent
                    )
                    for (k, v) in rest {
                        dict[k] = v
                    }
                }

                items.append(dict)
                continue
            }

            if afterDash.hasPrefix("[") || afterDash.hasPrefix("{") {
                var flow = afterDash
                while !isBalancedFlow(flow), cursor < lines.count {
                    flow += "\n" + lines[cursor].content
                    cursor += 1
                }
                items.append(try parseFlowValue(flow, line: line.number))
            } else {
                items.append(parseScalar(afterDash))
            }
        }

        return items
    }

    private enum ChompMode {
        case clip
        case strip
        case keep
    }

    private static func parseBlockScalarIndicator(_ rawValue: String) -> (folded: Bool, chomp: ChompMode)? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespaces)
        guard trimmed == "|" || trimmed == "|-" || trimmed == "|+" ||
              trimmed == ">" || trimmed == ">-" || trimmed == ">+" else {
            return nil
        }
        let folded = trimmed.hasPrefix(">")
        let chomp: ChompMode
        if trimmed.hasSuffix("-") {
            chomp = .strip
        } else if trimmed.hasSuffix("+") {
            chomp = .keep
        } else {
            chomp = .clip
        }
        return (folded, chomp)
    }

    private static func consumeBlockScalar(
        rawLines: [String],
        lines: [Line],
        cursor: inout Int,
        startRawIndex: Int,
        parentIndent: Int,
        folded: Bool,
        chomp: ChompMode
    ) -> String {
        var collected: [String] = []
        var contentIndent: Int?
        var rawIdx = startRawIndex // 1-based next index into rawLines

        while rawIdx < rawLines.count {
            let raw = rawLines[rawIdx]
            let indent = raw.prefix(while: { $0 == " " }).count
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                collected.append("")
                rawIdx += 1
                continue
            }

            if contentIndent == nil {
                if indent <= parentIndent {
                    break
                }
                contentIndent = indent
            }

            if let required = contentIndent, indent < required {
                break
            }

            let dropCount = min(raw.count, contentIndent ?? indent)
            collected.append(String(raw.dropFirst(dropCount)))
            rawIdx += 1
        }

        // Advance structural line cursor past all lines consumed in the block scalar
        while cursor < lines.count, lines[cursor].number <= rawIdx {
            cursor += 1
        }

        while chomp != .keep, collected.last == "" {
            collected.removeLast()
        }

        var result: String
        if folded {
            var paragraphs: [String] = []
            var current: [String] = []
            for line in collected {
                if line.isEmpty {
                    if !current.isEmpty {
                        paragraphs.append(current.joined(separator: " "))
                        current.removeAll()
                    }
                    paragraphs.append("")
                } else {
                    current.append(line)
                }
            }
            if !current.isEmpty {
                paragraphs.append(current.joined(separator: " "))
            }
            result = paragraphs.joined(separator: "\n")
        } else {
            result = collected.joined(separator: "\n")
        }

        if chomp == .clip && !result.isEmpty {
            result += "\n"
        }
        return result
    }

    private static func collectFlowText(lines: [Line], cursor: inout Int) -> String {
        var text = lines[cursor].content
        cursor += 1
        while !isBalancedFlow(text), cursor < lines.count {
            text += "\n" + lines[cursor].content
            cursor += 1
        }
        return text
    }

    private static func isBalancedFlow(_ text: String) -> Bool {
        var depth = 0
        var inSingle = false
        var inDouble = false
        var escaped = false

        for ch in text {
            if escaped {
                escaped = false
                continue
            }
            if inDouble {
                if ch == "\\" { escaped = true }
                else if ch == "\"" { inDouble = false }
                continue
            }
            if inSingle {
                if ch == "'" { inSingle = false }
                continue
            }
            switch ch {
            case "\"": inDouble = true
            case "'": inSingle = true
            case "[", "{": depth += 1
            case "]", "}": depth -= 1
            default: break
            }
        }
        return depth <= 0 && !inSingle && !inDouble
    }

    private static func parseFlowValue(_ text: String, line: Int) throws -> Any {
        let chars = Array(text)
        var idx = 0

        func skipWhitespace() {
            while idx < chars.count && (chars[idx] == " " || chars[idx] == "\t" || chars[idx] == "\n" || chars[idx] == "\r") {
                idx += 1
            }
        }

        func parseValue() throws -> Any {
            skipWhitespace()
            guard idx < chars.count else {
                throw Error.syntaxError(line: line, message: "Unexpected end of flow collection")
            }
            let ch = chars[idx]
            if ch == "[" {
                return try parseFlowArray()
            } else if ch == "{" {
                return try parseFlowObject()
            } else if ch == "\"" {
                return try parseFlowDoubleQuoted()
            } else if ch == "'" {
                return try parseFlowSingleQuoted()
            } else {
                let start = idx
                while idx < chars.count && ![",", "]", "}", ":"].contains(chars[idx]) {
                    idx += 1
                }
                // Check for URLs or colons inside unquoted flow scalars like https://example.com
                while idx < chars.count && chars[idx] == ":" {
                    let nextIdx = idx + 1
                    if nextIdx < chars.count && (chars[nextIdx] == " " || chars[nextIdx] == "\t" || chars[nextIdx] == "," || chars[nextIdx] == "}") {
                        break
                    }
                    idx += 1
                    while idx < chars.count && ![",", "]", "}"].contains(chars[idx]) {
                        idx += 1
                    }
                }
                let raw = String(chars[start..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                return parseScalar(raw)
            }
        }

        func parseFlowDoubleQuoted() throws -> String {
            idx += 1
            var out = ""
            while idx < chars.count {
                let ch = chars[idx]
                idx += 1
                if ch == "\"" {
                    return out
                }
                if ch == "\\", idx < chars.count {
                    let esc = chars[idx]
                    idx += 1
                    switch esc {
                    case "n": out.append("\n")
                    case "r": out.append("\r")
                    case "t": out.append("\t")
                    case "\\": out.append("\\")
                    case "\"": out.append("\"")
                    case "/": out.append("/")
                    default: out.append(esc)
                    }
                } else {
                    out.append(ch)
                }
            }
            throw Error.syntaxError(line: line, message: "Unterminated string literal")
        }

        func parseFlowSingleQuoted() throws -> String {
            idx += 1
            var out = ""
            while idx < chars.count {
                let ch = chars[idx]
                idx += 1
                if ch == "'" {
                    if idx < chars.count && chars[idx] == "'" {
                        out.append("'")
                        idx += 1
                        continue
                    }
                    return out
                }
                out.append(ch)
            }
            throw Error.syntaxError(line: line, message: "Unterminated single-quoted string literal")
        }

        func parseFlowArray() throws -> [Any] {
            idx += 1 // '['
            var arr: [Any] = []
            while true {
                skipWhitespace()
                guard idx < chars.count else {
                    throw Error.syntaxError(line: line, message: "Unterminated flow array")
                }
                if chars[idx] == "]" {
                    idx += 1
                    return arr
                }
                arr.append(try parseValue())
                skipWhitespace()
                if idx < chars.count && chars[idx] == "," {
                    idx += 1
                    continue
                }
                if idx < chars.count && chars[idx] == "]" {
                    idx += 1
                    return arr
                }
                throw Error.syntaxError(line: line, message: "Expected ',' or ']' in flow array")
            }
        }

        func parseFlowObject() throws -> [String: Any] {
            idx += 1 // '{'
            var dict: [String: Any] = [:]
            while true {
                skipWhitespace()
                guard idx < chars.count else {
                    throw Error.syntaxError(line: line, message: "Unterminated flow object")
                }
                if chars[idx] == "}" {
                    idx += 1
                    return dict
                }
                let keyVal = try parseValue()
                let key = "\(keyVal)"
                skipWhitespace()
                guard idx < chars.count && chars[idx] == ":" else {
                    throw Error.syntaxError(line: line, message: "Expected ':' in flow object")
                }
                idx += 1
                let val = try parseValue()
                dict[key] = val
                skipWhitespace()
                if idx < chars.count && chars[idx] == "," {
                    idx += 1
                    continue
                }
                if idx < chars.count && chars[idx] == "}" {
                    idx += 1
                    return dict
                }
                throw Error.syntaxError(line: line, message: "Expected ',' or '}' in flow object")
            }
        }

        return try parseValue()
    }

    private static func isSequenceLine(_ content: String) -> Bool {
        content == "-" || content.hasPrefix("- ") || content.hasPrefix("-\t")
    }

    private static func splitMappingEntry(_ content: String) -> (key: String, value: String)? {
        let chars = Array(content)
        var inSingle = false
        var inDouble = false
        var escaped = false

        for i in 0..<chars.count {
            let ch = chars[i]
            if escaped {
                escaped = false
                continue
            }
            if inDouble {
                if ch == "\\" { escaped = true }
                else if ch == "\"" { inDouble = false }
                continue
            }
            if inSingle {
                if ch == "'" { inSingle = false }
                continue
            }
            if ch == "\"" {
                inDouble = true
                continue
            }
            if ch == "'" {
                inSingle = true
                continue
            }
            if ch == ":" {
                let isEnd = i + 1 == chars.count
                let followedBySpace = !isEnd && (chars[i + 1] == " " || chars[i + 1] == "\t")
                if isEnd || followedBySpace {
                    let key = String(chars[..<i]).trimmingCharacters(in: .whitespaces)
                    let value = isEnd ? "" : String(chars[(i + 1)...]).trimmingCharacters(in: .whitespaces)
                    return (key, value)
                }
            }
        }
        return nil
    }

    private static func stripInlineComment(_ line: String) -> String {
        let chars = Array(line)
        var inSingle = false
        var inDouble = false
        var escaped = false

        for i in 0..<chars.count {
            let ch = chars[i]
            if escaped {
                escaped = false
                continue
            }
            if inDouble {
                if ch == "\\" { escaped = true }
                else if ch == "\"" { inDouble = false }
                continue
            }
            if inSingle {
                if ch == "'" { inSingle = false }
                continue
            }
            if ch == "\"" {
                inDouble = true
            } else if ch == "'" {
                inSingle = true
            } else if ch == "#" {
                if i == 0 || chars[i - 1] == " " || chars[i - 1] == "\t" {
                    return String(chars[..<i])
                }
            }
        }
        return line
    }

    private static func unquoteKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") && trimmed.count >= 2 {
            return unescapeDoubleQuoted(String(trimmed.dropFirst().dropLast()))
        }
        if trimmed.hasPrefix("'") && trimmed.hasSuffix("'") && trimmed.count >= 2 {
            return String(trimmed.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return trimmed
    }

    static func parseScalar(_ raw: String) -> Any {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") && trimmed.count >= 2 {
            return unescapeDoubleQuoted(String(trimmed.dropFirst().dropLast()))
        }
        if trimmed.hasPrefix("'") && trimmed.hasSuffix("'") && trimmed.count >= 2 {
            return String(trimmed.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }

        switch trimmed.lowercased() {
        case "true", "yes", "on":
            return true
        case "false", "no", "off":
            return false
        case "null", "~":
            return NSNull()
        default:
            break
        }

        if let intVal = Int(trimmed) {
            return intVal
        }
        if let doubleVal = Double(trimmed), trimmed.contains(".") {
            return doubleVal
        }
        return trimmed
    }

    private static func unescapeDoubleQuoted(_ input: String) -> String {
        var result = ""
        let chars = Array(input)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\", i + 1 < chars.count {
                let next = chars[i + 1]
                switch next {
                case "n": result.append("\n")
                case "r": result.append("\r")
                case "t": result.append("\t")
                case "\\": result.append("\\")
                case "\"": result.append("\"")
                case "/": result.append("/")
                default: result.append(next)
                }
                i += 2
            } else {
                result.append(ch)
                i += 1
            }
        }
        return result
    }
}
