import Foundation

/// Cleans HTML snippets by removing scripts, styles, comments, and noisy attributes.
public enum HTMLCleaner: Sendable {
    public static func cleanHtml(_ html: String) -> String {
        guard !html.isEmpty else { return "" }
        let nodes = HTMLNodeParser.parse(html)
        var out = ""
        for node in nodes {
            renderClean(node, into: &out)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let strippedTags: Set<String> = [
        "script", "style", "noscript", "template", "iframe", "object", "embed", "svg"
    ]

    private static let allowedAttributes: Set<String> = [
        "href", "src", "alt", "title", "colspan", "rowspan", "start", "align", "class"
    ]

    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"
    ]

    private static func renderClean(_ node: HTMLNode, into out: inout String) {
        switch node {
        case .text(let text):
            out.append(escapeHTMLText(text))
        case .comment:
            break
        case .element(let tag, let attributes, let children):
            if strippedTags.contains(tag) {
                return
            }
            var attrString = ""
            for (key, value) in attributes.sorted(by: { $0.key < $1.key }) where allowedAttributes.contains(key) {
                if (key == "href" || key == "src") && value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("javascript:") {
                    continue
                }
                attrString += " \(key)=\"\(escapeHTMLAttribute(value))\""
            }
            if voidTags.contains(tag) {
                out.append("<\(tag)\(attrString)>")
                return
            }
            out.append("<\(tag)\(attrString)>")
            for child in children {
                renderClean(child, into: &out)
            }
            out.append("</\(tag)>")
        }
    }

    private static func escapeHTMLText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func escapeHTMLAttribute(_ text: String) -> String {
        escapeHTMLText(text).replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// Clean-room HTML to GitHub-Flavored Markdown converter supporting headings, lists,
/// links, images, emphasis, code blocks, blockquotes, and tables.
public enum HTMLToMarkdownConverter: Sendable {
    public static func convert(_ html: String) -> String {
        guard !html.isEmpty else { return "" }
        let nodes = HTMLNodeParser.parse(html)
        var state = RenderState()
        renderNodes(nodes, state: &state)
        return postProcess(state.output)
    }

    private struct RenderState {
        var output = ""
        var listDepth = 0
        var blockquoteDepth = 0
        var inPre = false
        var preserveInlineWhitespace = false

        mutating func ensureBlankLine() {
            if output.isEmpty { return }
            while output.hasSuffix(" ") || output.hasSuffix("\t") {
                output.removeLast()
            }
            if output.hasSuffix("\n\n") { return }
            if output.hasSuffix("\n") {
                output.append("\n")
            } else {
                output.append("\n\n")
            }
        }

        mutating func ensureNewline() {
            if output.isEmpty { return }
            if !output.hasSuffix("\n") {
                output.append("\n")
            }
        }
    }

    private static let ignoredTags: Set<String> = [
        "script", "style", "noscript", "template", "head", "title", "meta", "link"
    ]

    private static let blockTags: Set<String> = [
        "p", "div", "section", "article", "header", "footer", "main", "aside", "nav",
        "h1", "h2", "h3", "h4", "h5", "h6",
        "ul", "ol", "li", "blockquote", "pre", "table", "hr", "figure", "figcaption"
    ]

    private static func renderNodes(_ nodes: [HTMLNode], state: inout RenderState) {
        for node in nodes {
            renderNode(node, state: &state)
        }
    }

    private static func renderNode(_ node: HTMLNode, state: inout RenderState) {
        switch node {
        case .comment:
            return
        case .text(let raw):
            if state.inPre {
                state.output.append(raw)
                return
            }
            let collapsed = collapseWhitespace(raw)
            if collapsed == " " {
                if state.output.isEmpty || state.output.hasSuffix("\n") || state.output.hasSuffix(" ") {
                    return
                }
                state.output.append(" ")
            } else if !collapsed.isEmpty {
                if (state.output.isEmpty || state.output.hasSuffix("\n")) && collapsed.hasPrefix(" ") {
                    state.output.append(String(collapsed.dropFirst()))
                } else {
                    state.output.append(collapsed)
                }
            }

        case .element(let tag, let attrs, let children):
            if ignoredTags.contains(tag) {
                return
            }
            switch tag {
            case "h1", "h2", "h3", "h4", "h5", "h6":
                let level = Int(String(tag.dropFirst())) ?? 1
                state.ensureBlankLine()
                let inner = renderInlineContent(children).trimmingCharacters(in: .whitespacesAndNewlines)
                if !inner.isEmpty {
                    state.output.append("\(String(repeating: "#", count: level)) \(inner)")
                    state.ensureBlankLine()
                }

            case "p", "div", "section", "article", "main", "header", "footer", "aside", "figure", "figcaption":
                let containsBlock = children.contains(where: isBlockNode)
                if tag == "p" || !containsBlock {
                    state.ensureBlankLine()
                    renderNodes(children, state: &state)
                    trimTrailingInlineSpaces(&state.output)
                    state.ensureBlankLine()
                } else {
                    state.ensureNewline()
                    renderNodes(children, state: &state)
                    state.ensureNewline()
                }

            case "br":
                state.output.append("  \n")

            case "hr":
                state.ensureBlankLine()
                state.output.append("---")
                state.ensureBlankLine()

            case "b", "strong":
                wrapInline(children, prefix: "**", suffix: "**", state: &state)

            case "i", "em":
                wrapInline(children, prefix: "*", suffix: "*", state: &state)

            case "s", "del", "strike":
                wrapInline(children, prefix: "~~", suffix: "~~", state: &state)

            case "code":
                if state.inPre {
                    renderNodes(children, state: &state)
                } else {
                    let raw = extractRawText(children)
                    let trimmed = raw.trimmingCharacters(in: .newlines)
                    let maxRun = longestBacktickRun(in: trimmed)
                    let fence = String(repeating: "`", count: maxRun + 1)
                    let pad = (trimmed.hasPrefix("`") || trimmed.hasSuffix("`")) ? " " : ""
                    state.output.append("\(fence)\(pad)\(trimmed)\(pad)\(fence)")
                }

            case "pre":
                state.ensureBlankLine()
                let language = detectCodeLanguage(children: children, preAttrs: attrs)
                let codeText = extractPreText(children)
                let maxRun = max(3, longestBacktickRun(in: codeText) + 1)
                let fence = String(repeating: "`", count: maxRun)
                state.output.append("\(fence)\(language)\n\(codeText)")
                if !codeText.hasSuffix("\n") {
                    state.output.append("\n")
                }
                state.output.append(fence)
                state.ensureBlankLine()

            case "a":
                let href = (attrs["href"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let label = renderInlineContent(children).trimmingCharacters(in: .whitespacesAndNewlines)
                if href.isEmpty {
                    state.output.append(label)
                } else {
                    let linkText = label.isEmpty ? href : label
                    if let title = attrs["title"], !title.isEmpty {
                        let escapedTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
                        state.output.append("[\(linkText)](\(href) \"\(escapedTitle)\")")
                    } else {
                        state.output.append("[\(linkText)](\(href))")
                    }
                }

            case "img":
                let src = (attrs["src"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let alt = (attrs["alt"] ?? "").replacingOccurrences(of: "\n", with: " ")
                if !src.isEmpty {
                    if let title = attrs["title"], !title.isEmpty {
                        let escapedTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
                        state.output.append("![\(alt)](\(src) \"\(escapedTitle)\")")
                    } else {
                        state.output.append("![\(alt)](\(src))")
                    }
                }

            case "blockquote":
                state.ensureBlankLine()
                var subState = RenderState(blockquoteDepth: state.blockquoteDepth + 1)
                renderNodes(children, state: &subState)
                let inner = postProcess(subState.output)
                if !inner.isEmpty {
                    let quoted = inner.components(separatedBy: "\n").map { line in
                        line.isEmpty ? ">" : "> \(line)"
                    }.joined(separator: "\n")
                    state.output.append(quoted)
                    state.ensureBlankLine()
                }

            case "ul", "ol":
                if state.listDepth == 0 {
                    state.ensureBlankLine()
                } else {
                    state.ensureNewline()
                }
                let ordered = tag == "ol"
                let startNumber = Int(attrs["start"] ?? "") ?? 1
                renderList(children, ordered: ordered, startNumber: startNumber, state: &state)
                if state.listDepth == 0 {
                    state.ensureBlankLine()
                }

            case "li":
                // Handled inside renderList, fallback if bare <li>
                renderList([node], ordered: false, startNumber: 1, state: &state)

            case "table":
                state.ensureBlankLine()
                let tableMD = renderGFMTable(children)
                if !tableMD.isEmpty {
                    state.output.append(tableMD)
                    state.ensureBlankLine()
                }

            default:
                renderNodes(children, state: &state)
            }
        }
    }

    private static func renderList(
        _ nodes: [HTMLNode],
        ordered: Bool,
        startNumber: Int,
        state: inout RenderState
    ) {
        let indent = String(repeating: "  ", count: state.listDepth)
        var counter = startNumber

        for node in nodes {
            guard case .element(let tag, _, let children) = node, tag == "li" else {
                continue
            }

            let bullet = ordered ? "\(counter). " : "- "
            counter += 1

            // Split inline/paragraph content from nested lists
            var leadNodes: [HTMLNode] = []
            var trailingBlocks: [HTMLNode] = []
            var seenNestedList = false

            for child in children {
                if case .element(let childTag, _, _) = child, childTag == "ul" || childTag == "ol" {
                    seenNestedList = true
                    trailingBlocks.append(child)
                } else if seenNestedList {
                    trailingBlocks.append(child)
                } else {
                    leadNodes.append(child)
                }
            }

            let leadText = renderListLead(leadNodes).trimmingCharacters(in: .whitespacesAndNewlines)
            state.ensureNewline()
            let lines = leadText.components(separatedBy: "\n")
            if let first = lines.first {
                state.output.append("\(indent)\(bullet)\(first)")
                for extra in lines.dropFirst() {
                    state.output.append("\n\(indent)  \(extra)")
                }
            } else {
                state.output.append("\(indent)\(bullet)")
            }

            if !trailingBlocks.isEmpty {
                state.listDepth += 1
                renderNodes(trailingBlocks, state: &state)
                state.listDepth -= 1
            }
            state.ensureNewline()
        }
    }

    private static func renderListLead(_ nodes: [HTMLNode]) -> String {
        var sub = RenderState()
        for node in nodes {
            if case .element(let tag, _, let children) = node, tag == "p" {
                if !sub.output.isEmpty { sub.output.append("\n") }
                renderNodes(children, state: &sub)
            } else {
                renderNode(node, state: &sub)
            }
        }
        return postProcess(sub.output)
    }

    private static func renderGFMTable(_ children: [HTMLNode]) -> String {
        var rows: [(cells: [String], alignments: [String], isHeader: Bool)] = []

        func collectRows(from nodes: [HTMLNode], inHeaderSection: Bool) {
            for node in nodes {
                guard case .element(let tag, _, let sub) = node else { continue }
                switch tag {
                case "thead":
                    collectRows(from: sub, inHeaderSection: true)
                case "tbody", "tfoot":
                    collectRows(from: sub, inHeaderSection: false)
                case "tr":
                    var cells: [String] = []
                    var alignments: [String] = []
                    var hasTH = false
                    for cellNode in sub {
                        guard case .element(let cellTag, let attrs, let cellChildren) = cellNode,
                              cellTag == "th" || cellTag == "td" else {
                            continue
                        }
                        if cellTag == "th" { hasTH = true }
                        let content = renderInlineContent(cellChildren)
                            .replacingOccurrences(of: "\n", with: " ")
                            .replacingOccurrences(of: "|", with: "\\|")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        cells.append(content)
                        alignments.append(extractAlignment(attrs))
                    }
                    if !cells.isEmpty {
                        rows.append((cells: cells, alignments: alignments, isHeader: inHeaderSection || hasTH))
                    }
                default:
                    collectRows(from: sub, inHeaderSection: inHeaderSection)
                }
            }
        }

        collectRows(from: children, inHeaderSection: false)
        guard !rows.isEmpty else { return "" }

        let columnCount = rows.map(\.cells.count).max() ?? 0
        guard columnCount > 0 else { return "" }

        let headerRow = rows[0]
        let bodyRows = Array(rows.dropFirst())

        func padCells(_ cells: [String]) -> [String] {
            if cells.count >= columnCount { return cells }
            return cells + Array(repeating: "", count: columnCount - cells.count)
        }

        var lines: [String] = []
        lines.append("| " + padCells(headerRow.cells).joined(separator: " | ") + " |")

        var separatorCells: [String] = []
        for idx in 0..<columnCount {
            let align = idx < headerRow.alignments.count ? headerRow.alignments[idx] : ""
            switch align {
            case "left": separatorCells.append(":---")
            case "center": separatorCells.append(":---:")
            case "right": separatorCells.append("---:")
            default: separatorCells.append("---")
            }
        }
        lines.append("| " + separatorCells.joined(separator: " | ") + " |")

        for row in bodyRows {
            lines.append("| " + padCells(row.cells).joined(separator: " | ") + " |")
        }

        return lines.joined(separator: "\n")
    }

    private static func extractAlignment(_ attrs: [String: String]) -> String {
        if let align = attrs["align"]?.lowercased() {
            if ["left", "center", "right"].contains(align) { return align }
        }
        if let style = attrs["style"]?.lowercased(), style.contains("text-align") {
            if style.contains("center") { return "center" }
            if style.contains("right") { return "right" }
            if style.contains("left") { return "left" }
        }
        return ""
    }

    private static func wrapInline(
        _ children: [HTMLNode],
        prefix: String,
        suffix: String,
        state: inout RenderState
    ) {
        let inner = renderInlineContent(children)
        let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if inner.hasPrefix(" ") && !state.output.isEmpty && !state.output.hasSuffix(" ") && !state.output.hasSuffix("\n") {
            state.output.append(" ")
        }
        state.output.append("\(prefix)\(trimmed)\(suffix)")
        if inner.hasSuffix(" ") {
            state.output.append(" ")
        }
    }

    private static func renderInlineContent(_ nodes: [HTMLNode]) -> String {
        var sub = RenderState()
        renderNodes(nodes, state: &sub)
        return sub.output
    }

    private static func extractRawText(_ nodes: [HTMLNode]) -> String {
        var out = ""
        for node in nodes {
            switch node {
            case .text(let s): out.append(s)
            case .element(let tag, _, let children):
                if tag == "br" {
                    out.append("\n")
                } else {
                    out.append(extractRawText(children))
                }
            case .comment:
                break
            }
        }
        return out
    }

    private static func extractPreText(_ nodes: [HTMLNode]) -> String {
        var raw = extractRawText(nodes)
        if raw.hasPrefix("\n") {
            raw.removeFirst()
        }
        while raw.hasSuffix("\n\n") {
            raw.removeLast()
        }
        return raw
    }

    private static func detectCodeLanguage(children: [HTMLNode], preAttrs: [String: String]) -> String {
        var classes = preAttrs["class"] ?? ""
        if let codeNode = children.first(where: {
            if case .element(let tag, _, _) = $0 { return tag == "code" }
            return false
        }), case .element(_, let codeAttrs, _) = codeNode {
            classes += " " + (codeAttrs["class"] ?? "")
        }
        for token in classes.split(whereSeparator: \.isWhitespace) {
            let s = String(token)
            if s.hasPrefix("language-") {
                return String(s.dropFirst("language-".count))
            }
            if s.hasPrefix("lang-") {
                return String(s.dropFirst("lang-".count))
            }
        }
        return ""
    }

    private static func longestBacktickRun(in text: String) -> Int {
        var longest = 0
        var current = 0
        for ch in text {
            if ch == "`" {
                current += 1
                longest = max(longest, current)
            } else {
                current = 0
            }
        }
        return longest
    }

    private static func isBlockNode(_ node: HTMLNode) -> Bool {
        if case .element(let tag, _, _) = node {
            return blockTags.contains(tag)
        }
        return false
    }

    private static func collapseWhitespace(_ raw: String) -> String {
        var out = ""
        var inWS = false
        for ch in raw {
            if ch.isWhitespace || ch.isNewline {
                if !inWS {
                    out.append(" ")
                    inWS = true
                }
            } else {
                out.append(ch)
                inWS = false
            }
        }
        return out
    }

    private static func trimTrailingInlineSpaces(_ text: inout String) {
        while text.hasSuffix(" ") || text.hasSuffix("\t") {
            text.removeLast()
        }
    }

    private static func postProcess(_ raw: String) -> String {
        let lines = raw
            .components(separatedBy: "\n")
            .map { line -> String in
                // Preserve intentional two trailing spaces for <br>
                if line.hasSuffix("  ") {
                    return line
                }
                var copy = line
                while copy.hasSuffix(" ") || copy.hasSuffix("\t") {
                    copy.removeLast()
                }
                return copy
            }
        var joined = lines.joined(separator: "\n")
        while joined.contains("\n\n\n") {
            joined = joined.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return joined.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Converts plain text into Markdown-safe text by escaping Markdown control characters.
public enum PlainTextMarkdownConverter: Sendable {
    public static func convert(_ plainText: String) -> String {
        guard !plainText.isEmpty else { return "" }
        let normalized = plainText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalized.components(separatedBy: "\n")
        let escapedLines = lines.map { escapeLine($0) }
        return escapedLines.joined(separator: "\n")
    }

    private static func escapeLine(_ line: String) -> String {
        var out = ""
        let chars = Array(line)
        for (idx, ch) in chars.enumerated() {
            switch ch {
            case "\\", "`", "*", "_", "{", "}", "[", "]", "|", "<", ">":
                out.append("\\")
                out.append(ch)
            case "#":
                let atLineStart = chars[..<idx].allSatisfy { $0 == " " || $0 == "\t" || $0 == "#" }
                if atLineStart {
                    out.append("\\#")
                } else {
                    out.append(ch)
                }
            case "+", "-":
                let atLineStart = chars[..<idx].allSatisfy { $0 == " " || $0 == "\t" }
                if atLineStart {
                    out.append("\\")
                    out.append(ch)
                } else {
                    out.append(ch)
                }
            default:
                out.append(ch)
            }
        }
        return out
    }
}

// MARK: - Lightweight Clean-Room HTML DOM Parser

private enum HTMLNode {
    case element(tag: String, attributes: [String: String], children: [HTMLNode])
    case text(String)
    case comment(String)
}

private enum HTMLNodeParser {
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"
    ]
    private static let rawTextTags: Set<String> = ["script", "style"]

    static func parse(_ html: String) -> [HTMLNode] {
        var tokenizer = Tokenizer(html)
        let tokens = tokenizer.tokenize()
        var index = 0
        return parseChildren(tokens: tokens, index: &index, stopTag: nil)
    }

    private static func parseChildren(
        tokens: [Token],
        index: inout Int,
        stopTag: String?
    ) -> [HTMLNode] {
        var nodes: [HTMLNode] = []

        while index < tokens.count {
            let token = tokens[index]
            switch token {
            case .text(let s):
                nodes.append(.text(decodeEntities(s)))
                index += 1

            case .comment(let c):
                nodes.append(.comment(c))
                index += 1

            case .closeTag(let tag):
                if let stopTag {
                    if tag == stopTag {
                        index += 1
                        return nodes
                    }
                    // Implicitly close if an ancestor tag closes
                    return nodes
                }
                index += 1

            case .openTag(let tag, let attrs, let selfClosing):
                index += 1
                if selfClosing || voidTags.contains(tag) {
                    nodes.append(.element(tag: tag, attributes: attrs, children: []))
                } else {
                    // Auto-close implicit peers like <li> inside <li>, <p> before <p>/<div>/<h1>
                    if stopTag == "li" && tag == "li" {
                        index -= 1
                        return nodes
                    }
                    if stopTag == "p" && ["p", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "blockquote", "pre", "table", "hr", "div"].contains(tag) {
                        index -= 1
                        return nodes
                    }
                    if (stopTag == "td" || stopTag == "th") && ["td", "th", "tr"].contains(tag) {
                        index -= 1
                        return nodes
                    }
                    if stopTag == "tr" && tag == "tr" {
                        index -= 1
                        return nodes
                    }
                    let children = parseChildren(tokens: tokens, index: &index, stopTag: tag)
                    nodes.append(.element(tag: tag, attributes: attrs, children: children))
                }
            }
        }

        return nodes
    }

    private enum Token {
        case openTag(tag: String, attributes: [String: String], selfClosing: Bool)
        case closeTag(tag: String)
        case text(String)
        case comment(String)
    }

    private struct Tokenizer {
        let chars: [Character]
        var idx = 0

        init(_ html: String) {
            self.chars = Array(html)
        }

        mutating func tokenize() -> [Token] {
            var tokens: [Token] = []
            while idx < chars.count {
                if chars[idx] == "<" {
                    if startsWith("<!--") {
                        tokens.append(readComment())
                    } else if startsWith("<!") || startsWith("<?") {
                        skipDeclaration()
                    } else if idx + 1 < chars.count && chars[idx + 1] == "/" {
                        tokens.append(readCloseTag())
                    } else if idx + 1 < chars.count && (chars[idx + 1].isLetter) {
                        let open = readOpenTag()
                        tokens.append(open)
                        if case .openTag(let tag, _, let selfClosing) = open, !selfClosing && rawTextTags.contains(tag) {
                            if let raw = readUntilCloseTag(tag) {
                                tokens.append(.text(raw))
                            }
                        }
                    } else {
                        tokens.append(.text("<"))
                        idx += 1
                    }
                } else {
                    let start = idx
                    while idx < chars.count && chars[idx] != "<" {
                        idx += 1
                    }
                    tokens.append(.text(String(chars[start..<idx])))
                }
            }
            return tokens
        }

        private func startsWith(_ prefix: String) -> Bool {
            let pChars = Array(prefix)
            guard idx + pChars.count <= chars.count else { return false }
            for offset in 0..<pChars.count where chars[idx + offset] != pChars[offset] {
                return false
            }
            return true
        }

        private mutating func readComment() -> Token {
            idx += 4 // <!--
            let start = idx
            while idx < chars.count {
                if startsWith("-->") {
                    let body = String(chars[start..<idx])
                    idx += 3
                    return .comment(body)
                }
                idx += 1
            }
            return .comment(String(chars[start..<chars.count]))
        }

        private mutating func skipDeclaration() {
            while idx < chars.count && chars[idx] != ">" {
                idx += 1
            }
            if idx < chars.count { idx += 1 }
        }

        private mutating func readCloseTag() -> Token {
            idx += 2 // </
            let start = idx
            while idx < chars.count && chars[idx] != ">" && !chars[idx].isWhitespace {
                idx += 1
            }
            let name = String(chars[start..<idx]).lowercased()
            while idx < chars.count && chars[idx] != ">" {
                idx += 1
            }
            if idx < chars.count { idx += 1 }
            return .closeTag(tag: name)
        }

        private mutating func readOpenTag() -> Token {
            idx += 1 // <
            let nameStart = idx
            while idx < chars.count && !chars[idx].isWhitespace && chars[idx] != ">" && chars[idx] != "/" {
                idx += 1
            }
            let tag = String(chars[nameStart..<idx]).lowercased()
            var attrs: [String: String] = [:]
            var selfClosing = false

            while idx < chars.count {
                skipWhitespace()
                if idx >= chars.count { break }
                if chars[idx] == ">" {
                    idx += 1
                    break
                }
                if chars[idx] == "/" {
                    selfClosing = true
                    idx += 1
                    continue
                }
                let attrStart = idx
                while idx < chars.count && !chars[idx].isWhitespace && chars[idx] != "=" && chars[idx] != ">" && chars[idx] != "/" {
                    idx += 1
                }
                let attrName = String(chars[attrStart..<idx]).lowercased()
                skipWhitespace()
                var attrValue = ""
                if idx < chars.count && chars[idx] == "=" {
                    idx += 1
                    skipWhitespace()
                    if idx < chars.count && (chars[idx] == "\"" || chars[idx] == "'") {
                        let quote = chars[idx]
                        idx += 1
                        let valStart = idx
                        while idx < chars.count && chars[idx] != quote {
                            idx += 1
                        }
                        attrValue = String(chars[valStart..<idx])
                        if idx < chars.count { idx += 1 }
                    } else {
                        let valStart = idx
                        while idx < chars.count && !chars[idx].isWhitespace && chars[idx] != ">" {
                            idx += 1
                        }
                        attrValue = String(chars[valStart..<idx])
                    }
                }
                if !attrName.isEmpty {
                    attrs[attrName] = decodeEntities(attrValue)
                }
            }

            return .openTag(tag: tag, attributes: attrs, selfClosing: selfClosing)
        }

        private mutating func readUntilCloseTag(_ tag: String) -> String? {
            let needle = "</\(tag)"
            let needleChars = Array(needle)
            let start = idx
            while idx < chars.count {
                if idx + needleChars.count <= chars.count {
                    var match = true
                    for j in 0..<needleChars.count {
                        if Character(chars[idx + j].lowercased()) != needleChars[j] {
                            match = false
                            break
                        }
                    }
                    if match {
                        return String(chars[start..<idx])
                    }
                }
                idx += 1
            }
            return nil
        }

        private mutating func skipWhitespace() {
            while idx < chars.count && chars[idx].isWhitespace {
                idx += 1
            }
        }
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if chars[i] == "&", let semi = chars[(i + 1)...].firstIndex(of: ";"), semi - i <= 12 {
                let entity = String(chars[(i + 1)..<semi])
                if let decoded = decodeEntity(entity) {
                    out.append(decoded)
                    i = semi + 1
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func decodeEntity(_ entity: String) -> String? {
        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos", "#39": return "'"
        case "nbsp": return " "
        case "mdash": return "—"
        case "ndash": return "–"
        case "hellip": return "…"
        case "copy": return "©"
        case "reg": return "®"
        case "trade": return "™"
        default:
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                if let code = UInt32(entity.dropFirst(2), radix: 16), let scalar = UnicodeScalar(code) {
                    return String(scalar)
                }
            } else if entity.hasPrefix("#") {
                if let code = UInt32(entity.dropFirst(1), radix: 10), let scalar = UnicodeScalar(code) {
                    return String(scalar)
                }
            }
            return nil
        }
    }
}
