import Foundation

/// Lightweight clean-room TypeScript type-stripping and ESM-to-CommonJS transpiler
/// enabling `.ts` and ESM `.js` extensions to run cleanly inside `JavaScriptCore`.
public enum TypeScriptTranspiler: Sendable {
    /// Transpiles TypeScript and ES Module syntax into ES2022 CommonJS JavaScript.
    public static func transpile(_ source: String) -> String {
        let tokens = tokenize(source)
        let stripped = transformTokens(tokens)
        return stripped
    }

    // MARK: - Lexer

    private enum TokenKind: Equatable {
        case whitespace
        case lineComment
        case blockComment
        case identifier
        case number
        case string
        case template
        case regex
        case punctuator
    }

    private struct Token {
        let kind: TokenKind
        let text: String
    }

    private static func tokenize(_ source: String) -> [Token] {
        let chars = Array(source)
        var tokens: [Token] = []
        var i = 0
        var lastSignificant: Token?

        func isRegexAllowed(after prev: Token?) -> Bool {
            guard let prev else { return true }
            if prev.kind == .identifier {
                return ["return", "typeof", "void", "delete", "throw", "case", "in", "of", "instanceof", "await", "yield", "new", "else"].contains(prev.text)
            }
            if prev.kind == .punctuator {
                return ["(", "[", "{", ",", ";", ":", "=", "==", "===", "!=", "!==", "!", "&", "&&", "|", "||", "?", "+", "-", "*", "/", "%", "<", "<=", ">", ">=", "=>", "~", "^", "..."].contains(prev.text)
            }
            return false
        }

        while i < chars.count {
            let ch = chars[i]

            if ch.isWhitespace || ch.isNewline {
                let start = i
                while i < chars.count && (chars[i].isWhitespace || chars[i].isNewline) {
                    i += 1
                }
                tokens.append(Token(kind: .whitespace, text: String(chars[start..<i])))
                continue
            }

            if ch == "/", i + 1 < chars.count, chars[i + 1] == "/" {
                let start = i
                i += 2
                while i < chars.count && chars[i] != "\n" {
                    i += 1
                }
                tokens.append(Token(kind: .lineComment, text: String(chars[start..<i])))
                continue
            }

            if ch == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                let start = i
                i += 2
                while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") {
                    i += 1
                }
                i = min(chars.count, i + 2)
                tokens.append(Token(kind: .blockComment, text: String(chars[start..<i])))
                continue
            }

            if ch == "'" || ch == "\"" {
                let quote = ch
                let start = i
                i += 1
                while i < chars.count {
                    if chars[i] == "\\" {
                        i = min(chars.count, i + 2)
                    } else if chars[i] == quote {
                        i += 1
                        break
                    } else {
                        i += 1
                    }
                }
                let tok = Token(kind: .string, text: String(chars[start..<i]))
                tokens.append(tok)
                lastSignificant = tok
                continue
            }

            if ch == "`" {
                let start = i
                i += 1
                var exprBraceDepth = 0
                while i < chars.count {
                    let c = chars[i]
                    if c == "\\" {
                        i = min(chars.count, i + 2)
                    } else if c == "$" && i + 1 < chars.count && chars[i + 1] == "{" {
                        exprBraceDepth += 1
                        i += 2
                    } else if c == "}" && exprBraceDepth > 0 {
                        exprBraceDepth -= 1
                        i += 1
                    } else if c == "`" && exprBraceDepth == 0 {
                        i += 1
                        break
                    } else {
                        i += 1
                    }
                }
                let tok = Token(kind: .template, text: String(chars[start..<i]))
                tokens.append(tok)
                lastSignificant = tok
                continue
            }

            if ch == "/", isRegexAllowed(after: lastSignificant) {
                let start = i
                i += 1
                var inClass = false
                while i < chars.count && chars[i] != "\n" {
                    if chars[i] == "\\" {
                        i = min(chars.count, i + 2)
                    } else if chars[i] == "[" {
                        inClass = true
                        i += 1
                    } else if chars[i] == "]" {
                        inClass = false
                        i += 1
                    } else if chars[i] == "/" && !inClass {
                        i += 1
                        while i < chars.count && chars[i].isLetter {
                            i += 1
                        }
                        break
                    } else {
                        i += 1
                    }
                }
                let tok = Token(kind: .regex, text: String(chars[start..<i]))
                tokens.append(tok)
                lastSignificant = tok
                continue
            }

            if ch.isLetter || ch == "_" || ch == "$" {
                let start = i
                while i < chars.count && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "$") {
                    i += 1
                }
                let tok = Token(kind: .identifier, text: String(chars[start..<i]))
                tokens.append(tok)
                lastSignificant = tok
                continue
            }

            if ch.isNumber {
                let start = i
                while i < chars.count && (chars[i].isNumber || chars[i] == "." || chars[i] == "_" || chars[i] == "x" || chars[i] == "X" || chars[i] == "b" || chars[i] == "o" || ("a"..."f").contains(chars[i].lowercased())) {
                    i += 1
                }
                let tok = Token(kind: .number, text: String(chars[start..<i]))
                tokens.append(tok)
                lastSignificant = tok
                continue
            }

            // Multi-character operators
            let threeChar = i + 2 < chars.count ? String(chars[i...i + 2]) : ""
            if ["===", "!==", "...", "??=", "**=", ">>>"].contains(threeChar) {
                let tok = Token(kind: .punctuator, text: threeChar)
                tokens.append(tok)
                lastSignificant = tok
                i += 3
                continue
            }

            let twoChar = i + 1 < chars.count ? String(chars[i...i + 1]) : ""
            if ["=>", "==", "!=", "<=", ">=", "&&", "||", "??", "?.", "++", "--", "+=", "-=", "*=", "/=", "%=", "**", "<<", ">>"].contains(twoChar) {
                let tok = Token(kind: .punctuator, text: twoChar)
                tokens.append(tok)
                lastSignificant = tok
                i += 2
                continue
            }

            let tok = Token(kind: .punctuator, text: String(ch))
            tokens.append(tok)
            lastSignificant = tok
            i += 1
        }

        return tokens
    }

    // MARK: - Transformation

    private enum ScopeKind {
        case paren
        case brace
        case bracket
    }

    private static func transformTokens(_ tokens: [Token]) -> String {
        var out = ""
        var i = 0
        var parenDepth = 0
        var braceDepth = 0
        var bracketDepth = 0
        var scopeStack: [ScopeKind] = []
        var lastNonTriviaText: String?

        func isTrivia(_ tok: Token) -> Bool {
            tok.kind == .whitespace || tok.kind == .lineComment || tok.kind == .blockComment
        }

        func nextSignificantIndex(from start: Int) -> Int? {
            var j = start
            while j < tokens.count {
                if !isTrivia(tokens[j]) { return j }
                j += 1
            }
            return nil
        }

        func nextSignificantToken(from start: Int) -> Token? {
            nextSignificantIndex(from: start).map { tokens[$0] }
        }

        func isStatementStart(_ idx: Int) -> Bool {
            var j = idx - 1
            while j >= 0 {
                let t = tokens[j]
                if t.kind == .lineComment || t.kind == .blockComment { j -= 1; continue }
                if t.kind == .whitespace {
                    if t.text.contains("\n") { return true }
                    j -= 1
                    continue
                }
                return t.text == ";" || t.text == "{" || t.text == "}"
            }
            return true
        }

        func skipTypeExpression(from start: Int, stopAtEquals: Bool = true, stopAtComma: Bool = true, stopAtCloseParen: Bool = true, stopAtArrow: Bool = true, stopAtOpenBrace: Bool = true) -> Int {
            var j = start
            var angle = 0
            var paren = 0
            var brace = 0
            var bracket = 0
            while j < tokens.count {
                let t = tokens[j]
                if isTrivia(t) {
                    if angle == 0 && paren == 0 && brace == 0 && bracket == 0 && t.kind == .whitespace && t.text.contains("\n") {
                        // Continue only if next line starts with | or & or extends
                        if let nextSig = nextSignificantToken(from: j + 1),
                           nextSig.text == "|" || nextSig.text == "&" {
                            j += 1
                            continue
                        }
                        if stopAtEquals || stopAtComma || stopAtOpenBrace {
                            // Check if this is a standalone newline terminating a type
                            if let nextSig = nextSignificantToken(from: j + 1),
                               !["|", "&", "=>", "{"].contains(nextSig.text) {
                                return j
                            }
                        }
                    }
                    j += 1
                    continue
                }

                if t.text == "<" { angle += 1 }
                else if t.text == ">" && angle > 0 { angle -= 1 }
                else if t.text == "(" { paren += 1 }
                else if t.text == ")" {
                    if paren == 0 && angle == 0 && brace == 0 && bracket == 0 && stopAtCloseParen { return j }
                    if paren > 0 { paren -= 1 }
                } else if t.text == "{" {
                    if paren == 0 && angle == 0 && brace == 0 && bracket == 0 && stopAtOpenBrace { return j }
                    brace += 1
                } else if t.text == "}" {
                    if brace == 0 && paren == 0 && angle == 0 && bracket == 0 { return j }
                    if brace > 0 { brace -= 1 }
                } else if t.text == "[" { bracket += 1 }
                else if t.text == "]" { if bracket > 0 { bracket -= 1 } }
                else if angle == 0 && paren == 0 && brace == 0 && bracket == 0 {
                    if t.text == ";" { return j }
                    if stopAtComma && t.text == "," { return j }
                    if stopAtEquals && t.text == "=" { return j }
                    if stopAtArrow && t.text == "=>" { return j }
                    if t.kind == .identifier && ["in", "of", "as", "satisfies"].contains(t.text) {
                        return j
                    }
                }
                j += 1
            }
            return j
        }

        func skipBalanced(_ open: String, _ close: String, from start: Int) -> Int {
            var j = start
            var depth = 0
            while j < tokens.count {
                let t = tokens[j]
                if t.text == open { depth += 1 }
                else if t.text == close {
                    depth -= 1
                    if depth == 0 { return j + 1 }
                }
                j += 1
            }
            return j
        }

        func skipStatement(from start: Int) -> Int {
            var j = start
            var p = 0
            var b = 0
            var br = 0
            while j < tokens.count {
                let t = tokens[j]
                if t.text == "(" { p += 1 }
                else if t.text == ")" { p = max(0, p - 1) }
                else if t.text == "{" { b += 1 }
                else if t.text == "}" {
                    b = max(0, b - 1)
                    if b == 0 && p == 0 && br == 0 {
                        // For interface/declare blocks ending with '}'
                        if let nextSig = nextSignificantToken(from: j + 1), nextSig.text == ";" {
                            return (nextSignificantIndex(from: j + 1) ?? j) + 1
                        }
                        return j + 1
                    }
                } else if t.text == "[" { br += 1 }
                else if t.text == "]" { br = max(0, br - 1) }
                else if p == 0 && b == 0 && br == 0 {
                    if t.text == ";" { return j + 1 }
                    if t.kind == .whitespace && t.text.contains("\n") {
                        // Look ahead to see if next token continues a type union/intersection
                        if let nextSig = nextSignificantToken(from: j + 1),
                           nextSig.text != "|" && nextSig.text != "&" && nextSig.text != "{" && nextSig.text != "=" {
                            return j
                        }
                    }
                }
                j += 1
            }
            return j
        }

        while i < tokens.count {
            let tok = tokens[i]

            if tok.kind == .whitespace || tok.kind == .lineComment || tok.kind == .blockComment {
                out.append(tok.text)
                i += 1
                continue
            }

            // Track bracket depths & enclosing scope stack for contextual stripping
            if tok.text == "(" { parenDepth += 1; scopeStack.append(.paren) }
            else if tok.text == ")" {
                parenDepth = max(0, parenDepth - 1)
                if scopeStack.last == .paren { scopeStack.removeLast() }
            }
            else if tok.text == "{" { braceDepth += 1; scopeStack.append(.brace) }
            else if tok.text == "}" {
                braceDepth = max(0, braceDepth - 1)
                if scopeStack.last == .brace { scopeStack.removeLast() }
            }
            else if tok.text == "[" { bracketDepth += 1; scopeStack.append(.bracket) }
            else if tok.text == "]" {
                bracketDepth = max(0, bracketDepth - 1)
                if scopeStack.last == .bracket { scopeStack.removeLast() }
            }

            // 1. Top-level ESM import / export / interface / type / declare / enum
            if braceDepth == 0 && parenDepth == 0 && bracketDepth == 0 && isStatementStart(i) {
                if tok.kind == .identifier && tok.text == "import" {
                    let (jsCode, nextIdx) = transpileImport(tokens: tokens, start: i)
                    out.append(jsCode)
                    i = nextIdx
                    lastNonTriviaText = ";"
                    continue
                }
                if tok.kind == .identifier && tok.text == "export" {
                    if let next = nextSignificantToken(from: i + 1), next.kind == .identifier {
                        if next.text == "interface" || next.text == "type" || next.text == "declare" {
                            i = skipStatement(from: i)
                            lastNonTriviaText = ";"
                            continue
                        }
                    }
                    let (jsCode, nextIdx) = transpileExport(tokens: tokens, start: i)
                    out.append(jsCode)
                    i = nextIdx
                    lastNonTriviaText = ";"
                    continue
                }
                if tok.kind == .identifier && (tok.text == "interface" || tok.text == "declare") {
                    if let next = nextSignificantToken(from: i + 1), next.kind == .identifier || tok.text == "declare" {
                        i = skipStatement(from: i)
                        lastNonTriviaText = ";"
                        continue
                    }
                }
                if tok.kind == .identifier && tok.text == "type" {
                    // `type Name = ...` vs variable `type = ...`
                    if let first = nextSignificantIndex(from: i + 1),
                       tokens[first].kind == .identifier {
                        if let afterName = nextSignificantToken(from: first + 1),
                           afterName.text == "=" || afterName.text == "<" {
                            i = skipStatement(from: i)
                            lastNonTriviaText = ";"
                            continue
                        }
                    }
                }
                if tok.kind == .identifier && tok.text == "enum" {
                    if let (jsCode, nextIdx) = transpileEnum(tokens: tokens, start: i) {
                        out.append(jsCode)
                        i = nextIdx
                        lastNonTriviaText = ";"
                        continue
                    }
                }
            }

            // 2. Strip parameter modifiers (`public`/`private`/`protected`/`readonly`) inside `(...)`
            if parenDepth > 0 && tok.kind == .identifier && ["public", "private", "protected", "readonly"].contains(tok.text) {
                if let prev = lastNonTriviaText, ["(", ","].contains(prev) {
                    if let next = nextSignificantToken(from: i + 1), next.kind == .identifier {
                        i += 1
                        continue
                    }
                }
            }

            // 3. Strip `as Type` and `satisfies Type`
            if tok.kind == .identifier && (tok.text == "as" || tok.text == "satisfies") {
                if let prev = lastNonTriviaText, ![".", "const", "let", "var", "function", "{", ",", "import", "export"].contains(prev) {
                    let nextIdx = skipTypeExpression(
                        from: i + 1,
                        stopAtEquals: true,
                        stopAtComma: true,
                        stopAtCloseParen: true,
                        stopAtArrow: true,
                        stopAtOpenBrace: false
                    )
                    i = nextIdx
                    continue
                }
            }

            // 4. Strip `<T>` generic parameters on function declarations or call expressions `foo<Bar>(...)`
            if tok.text == "<", let prev = lastNonTriviaText, prev != "<" {
                if let closeAngle = matchGenericArgumentList(tokens: tokens, start: i) {
                    if let afterAngle = nextSignificantToken(from: closeAngle) {
                        if afterAngle.text == "(" {
                            i = closeAngle
                            continue
                        }
                    }
                }
            }

            // 5. Strip optional param `?` (`x?: string`) inside parameter list
            if tok.text == "?" && parenDepth > 0 {
                if let next = nextSignificantToken(from: i + 1), next.text == ":" || next.text == "," || next.text == ")" {
                    i += 1
                    continue
                }
            }

            // 6. Strip `: Type` in variable declarations or function parameters / return types
            if tok.text == ":" {
                if shouldStripTypeColon(tokens: tokens, colonIndex: i, innermostScope: scopeStack.last) {
                    let isReturnType = lastNonTriviaText == ")"
                    let nextIdx = skipTypeExpression(
                        from: i + 1,
                        stopAtEquals: true,
                        stopAtComma: true,
                        stopAtCloseParen: true,
                        stopAtArrow: true,
                        stopAtOpenBrace: isReturnType
                    )
                    i = nextIdx
                    continue
                }
            }

            // 7. Strip postfix non-null assertion `!` (`expr!.foo`, `expr!`)
            if tok.text == "!", let prev = lastNonTriviaText {
                let isPostfixTarget = prev == ")" || prev == "]" || isIdentifierOrLiteral(prev)
                if isPostfixTarget {
                    if let next = nextSignificantToken(from: i + 1) {
                        if [".", "[", "(", ",", ";", ")", "]", "}", "?", ":", "=", "==", "===", "!=", "!==", "+", "-", "*", "/", "&", "|", "&&", "||", "??"].contains(next.text) {
                            i += 1
                            continue
                        }
                    } else {
                        i += 1
                        continue
                    }
                }
            }

            if tok.kind == .template, tok.text.contains("${") {
                out.append(transpileTemplateLiteral(tok.text))
            } else {
                out.append(tok.text)
            }
            lastNonTriviaText = tok.text
            i += 1
        }

        _ = skipBalanced
        return out
    }

    private static func transpileTemplateLiteral(_ literal: String) -> String {
        let chars = Array(literal)
        var out = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "\\" {
                out.append(chars[i])
                if i + 1 < chars.count {
                    out.append(chars[i + 1])
                    i += 2
                } else {
                    i += 1
                }
                continue
            }
            if chars[i] == "$", i + 1 < chars.count, chars[i + 1] == "{" {
                out.append("${")
                i += 2
                let exprStart = i
                var depth = 1
                var inSingle = false
                var inDouble = false
                var inNestedTemplate = false
                while i < chars.count && depth > 0 {
                    let c = chars[i]
                    if c == "\\" {
                        i = min(chars.count, i + 2)
                        continue
                    }
                    if inSingle {
                        if c == "'" { inSingle = false }
                    } else if inDouble {
                        if c == "\"" { inDouble = false }
                    } else if inNestedTemplate {
                        if c == "`" { inNestedTemplate = false }
                    } else {
                        if c == "'" { inSingle = true }
                        else if c == "\"" { inDouble = true }
                        else if c == "`" { inNestedTemplate = true }
                        else if c == "{" { depth += 1 }
                        else if c == "}" {
                            depth -= 1
                            if depth == 0 { break }
                        }
                    }
                    i += 1
                }
                let expr = String(chars[exprStart..<i])
                out.append(transformTokens(tokenize(expr)))
                if i < chars.count && chars[i] == "}" {
                    out.append("}")
                    i += 1
                }
                continue
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func shouldStripTypeColon(
        tokens: [Token],
        colonIndex: Int,
        innermostScope: ScopeKind?
    ) -> Bool {
        // Return type annotation after `)` followed by `Type {` or `Type =>`
        var prevIdx = colonIndex - 1
        while prevIdx >= 0 && (tokens[prevIdx].kind == .whitespace || tokens[prevIdx].kind == .lineComment || tokens[prevIdx].kind == .blockComment) {
            prevIdx -= 1
        }
        guard prevIdx >= 0 else { return false }
        let prev = tokens[prevIdx]

        if prev.text == ")" {
            // Ensure this is not a ternary `cond ? (a) : (b)`
            var scan = prevIdx
            var depth = 0
            while scan >= 0 {
                let t = tokens[scan]
                if t.text == ")" { depth += 1 }
                else if t.text == "(" {
                    depth -= 1
                    if depth == 0 { break }
                }
                scan -= 1
            }
            // Look after the type to verify `{` or `=>` follows
            var forward = colonIndex + 1
            var angle = 0
            var p = 0
            var b = 0
            var br = 0
            while forward < tokens.count {
                let t = tokens[forward]
                if t.text == "<" { angle += 1 }
                else if t.text == ">" && angle > 0 { angle -= 1 }
                else if t.text == "(" { p += 1 }
                else if t.text == ")" { if p == 0 { return false }; p -= 1 }
                else if t.text == "[" { br += 1 }
                else if t.text == "]" { if br == 0 { return false }; br -= 1 }
                else if t.text == "{" {
                    if angle == 0 && p == 0 && b == 0 && br == 0 { return true }
                    b += 1
                } else if t.text == "}" {
                    if b == 0 { return false }
                    b -= 1
                } else if t.text == "=>" && angle == 0 && p == 0 && b == 0 && br == 0 {
                    return true
                } else if t.text == ";" && angle == 0 && p == 0 && b == 0 && br == 0 {
                    return false
                }
                forward += 1
            }
            return false
        }

        // Inside parameter list `(...)` when innermost scope is parentheses (never `{ ... }` object literal)
        if innermostScope == .paren {
            // Check previous token wasn't `?` from ternary (ternary `?` inside `(...)` has `?` before `:` at same depth)
            if hasUnmatchedTernaryQuestion(tokens: tokens, before: colonIndex) {
                return false
            }
            if prev.kind == .identifier || prev.text == "}" || prev.text == "]" {
                return true
            }
        }

        // Variable declaration: `const x: Type = ...` or `let x: Type;`
        if prev.kind == .identifier || prev.text == "}" || prev.text == "]" {
            var scan = prevIdx - 1
            var brDepth = 0
            while scan >= 0 {
                let t = tokens[scan]
                if t.kind == .whitespace || t.kind == .lineComment || t.kind == .blockComment {
                    scan -= 1
                    continue
                }
                if t.text == "}" || t.text == "]" { brDepth += 1; scan -= 1; continue }
                if t.text == "{" || t.text == "[" {
                    if brDepth > 0 { brDepth -= 1; scan -= 1; continue }
                    return false
                }
                if t.kind == .identifier && ["const", "let", "var"].contains(t.text) && brDepth == 0 {
                    return true
                }
                if [";", "=", "(", ")", "=>", "?"].contains(t.text) {
                    return false
                }
                scan -= 1
            }
        }

        return false
    }

    private static func hasUnmatchedTernaryQuestion(tokens: [Token], before colonIndex: Int) -> Bool {
        var j = colonIndex - 1
        var p = 0
        var b = 0
        var br = 0
        while j >= 0 {
            let t = tokens[j]
            if t.text == ")" { p += 1 }
            else if t.text == "(" { if p == 0 { return false }; p -= 1 }
            else if t.text == "}" { b += 1 }
            else if t.text == "{" { if b == 0 { return false }; b -= 1 }
            else if t.text == "]" { br += 1 }
            else if t.text == "[" { if br == 0 { return false }; br -= 1 }
            else if p == 0 && b == 0 && br == 0 {
                if t.text == "?" {
                    // Distinguish optional param `x?:` from ternary `a ? b : c`
                    if let prevSig = previousSignificantToken(tokens: tokens, before: j),
                       let nextSig = nextSignificantToken(tokens: tokens, after: j) {
                        if prevSig.kind == .identifier && nextSig.text == ":" {
                            return false
                        }
                    }
                    return true
                }
                if [",", ";", "="].contains(t.text) { return false }
            }
            j -= 1
        }
        return false
    }

    private static func previousSignificantToken(tokens: [Token], before index: Int) -> Token? {
        var j = index - 1
        while j >= 0 {
            let t = tokens[j]
            if t.kind != .whitespace && t.kind != .lineComment && t.kind != .blockComment { return t }
            j -= 1
        }
        return nil
    }

    private static func nextSignificantToken(tokens: [Token], after index: Int) -> Token? {
        var j = index + 1
        while j < tokens.count {
            let t = tokens[j]
            if t.kind != .whitespace && t.kind != .lineComment && t.kind != .blockComment { return t }
            j += 1
        }
        return nil
    }

    private static func matchGenericArgumentList(tokens: [Token], start: Int) -> Int? {
        var j = start + 1
        var depth = 1
        while j < tokens.count {
            let t = tokens[j]
            if [";", "&&", "||"].contains(t.text) { return nil }
            if t.text == "<" { depth += 1 }
            else if t.text == ">" {
                depth -= 1
                if depth == 0 { return j + 1 }
            }
            if j - start > 80 { return nil }
            j += 1
        }
        return nil
    }

    private static func isIdentifierOrLiteral(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        return first.isLetter || first.isNumber || first == "_" || first == "$" || first == "\"" || first == "'" || first == "`"
    }

    // MARK: - ESM Import / Export / Enum Lowering

    private static func transpileImport(tokens: [Token], start: Int) -> (String, Int) {
        var j = start + 1
        var clauseTokens: [Token] = []
        var moduleSpecifier: String?

        // Collect up to `;` or newline outside `{}`
        var brace = 0
        while j < tokens.count {
            let t = tokens[j]
            if t.text == "{" { brace += 1 }
            else if t.text == "}" { brace = max(0, brace - 1) }

            if brace == 0 && (t.text == ";" || (t.kind == .whitespace && t.text.contains("\n") && moduleSpecifier != nil)) {
                if t.text == ";" { j += 1 }
                break
            }
            clauseTokens.append(t)
            if t.kind == .string {
                moduleSpecifier = t.text
            }
            j += 1
        }

        let clause = clauseTokens.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)

        // `import type ...`
        if clause.hasPrefix("type ") || clause.hasPrefix("type{") {
            return ("", j)
        }

        // `import "mod"`
        if let mod = moduleSpecifier, clause == mod {
            return ("require(\(mod));", j)
        }

        guard let fromRange = clause.range(of: #"\bfrom\s+(["'][^"']+["'])$"#, options: .regularExpression) else {
            return (clauseTokens.map(\.text).joined(), j)
        }
        let specPart = String(clause[clause.range(of: #"["'][^"']+["']$"#, options: .regularExpression)!])
        let bindingPart = String(clause[..<fromRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)

        // `import * as ns from "mod"`
        if bindingPart.hasPrefix("*"),
           let asRange = bindingPart.range(of: #"\bas\s+([A-Za-z_$][A-Za-z0-9_$]*)"#, options: .regularExpression) {
            let name = String(bindingPart[asRange]).replacingOccurrences(of: "as", with: "").trimmingCharacters(in: .whitespaces)
            return ("const \(name) = require(\(specPart));", j)
        }

        // Split default import and `{ named }` import
        var defaultName: String?
        var namedSection: String?
        if let braceStart = bindingPart.firstIndex(of: "{"), let braceEnd = bindingPart.lastIndex(of: "}") {
            let prefix = String(bindingPart[..<braceStart]).trimmingCharacters(in: CharacterSet(charactersIn: ", \t\n"))
            if !prefix.isEmpty { defaultName = prefix }
            namedSection = String(bindingPart[bindingPart.index(after: braceStart)..<braceEnd])
        } else if !bindingPart.isEmpty {
            defaultName = bindingPart
        }

        var statements: [String] = []
        let tempVar = "__mod_\(start)"
        statements.append("const \(tempVar) = require(\(specPart));")

        if let defaultName {
            statements.append("const \(defaultName) = (\(tempVar) && \(tempVar).__esModule && \(tempVar).default !== undefined) ? \(tempVar).default : \(tempVar);")
        }

        if let namedSection {
            let pairs = namedSection
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !$0.hasPrefix("type ") }
                .map { item -> String in
                    let parts = item.components(separatedBy: " as ")
                    if parts.count == 2 {
                        let orig = parts[0].replacingOccurrences(of: "type ", with: "").trimmingCharacters(in: .whitespaces)
                        let alias = parts[1].trimmingCharacters(in: .whitespaces)
                        return "\(orig): \(alias)"
                    }
                    return item
                }
            if !pairs.isEmpty {
                statements.append("const { \(pairs.joined(separator: ", ")) } = \(tempVar);")
            }
        }

        return (statements.joined(separator: " "), j)
    }

    private static func transpileExport(tokens: [Token], start: Int) -> (String, Int) {
        var idx = start + 1
        while idx < tokens.count && (tokens[idx].kind == .whitespace || tokens[idx].kind == .lineComment || tokens[idx].kind == .blockComment) {
            idx += 1
        }
        guard idx < tokens.count else { return ("", idx) }

        let next = tokens[idx]

        // `export default ...`
        if next.kind == .identifier && next.text == "default" {
            return ("module.exports.default =", idx + 1)
        }

        // `export { a, b as c }`
        if next.text == "{" {
            var j = idx + 1
            var items: [String] = []
            var current = ""
            while j < tokens.count && tokens[j].text != "}" {
                if tokens[j].text == "," {
                    items.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                    current = ""
                } else {
                    current.append(tokens[j].text)
                }
                j += 1
            }
            if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                items.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if j < tokens.count && tokens[j].text == "}" { j += 1 }
            // Check optional `from "mod"`
            var look = j
            while look < tokens.count && tokens[look].kind == .whitespace { look += 1 }
            if look < tokens.count && tokens[look].text == "from" {
                look += 1
                while look < tokens.count && tokens[look].kind == .whitespace { look += 1 }
                if look < tokens.count && tokens[look].kind == .string {
                    let mod = tokens[look].text
                    look += 1
                    while look < tokens.count && tokens[look].text == ";" { look += 1 }
                    let lines = items.compactMap { item -> String? in
                        let clean = item.trimmingCharacters(in: .whitespaces)
                        guard !clean.isEmpty, !clean.hasPrefix("type ") else { return nil }
                        let parts = clean.components(separatedBy: " as ")
                        if parts.count == 2 {
                            return "exports.\(parts[1].trimmingCharacters(in: .whitespaces)) = __reexp.\(parts[0].trimmingCharacters(in: .whitespaces));"
                        }
                        return "exports.\(clean) = __reexp.\(clean);"
                    }
                    return ("const __reexp = require(\(mod)); \(lines.joined(separator: " "))", look)
                }
            }
            while j < tokens.count && tokens[j].text == ";" { j += 1 }
            let lines = items.compactMap { item -> String? in
                let clean = item.trimmingCharacters(in: .whitespaces)
                guard !clean.isEmpty, !clean.hasPrefix("type ") else { return nil }
                let parts = clean.components(separatedBy: " as ")
                if parts.count == 2 {
                    return "exports.\(parts[1].trimmingCharacters(in: .whitespaces)) = \(parts[0].trimmingCharacters(in: .whitespaces));"
                }
                return "exports.\(clean) = \(clean);"
            }
            return (lines.joined(separator: " "), j)
        }

        // `export async function foo` / `export function foo` / `export class Foo` / `export const x = ...`
        var declTokens: [Token] = []
        var j = idx
        var p = 0
        var b = 0
        var br = 0
        var isBlockDecl = false
        var exportedName: String?

        // Determine exported declaration name
        var scan = idx
        while scan < tokens.count && declTokens.count < 8 {
            let t = tokens[scan]
            if t.kind == .identifier && !["async", "function", "class", "const", "let", "var"].contains(t.text) {
                exportedName = t.text
                break
            }
            if t.text == "{" || t.text == "[" {
                break
            }
            scan += 1
        }

        // Check if function/class declaration
        if next.text == "function" || next.text == "class" ||
           (next.text == "async" && nextSignificantToken(tokens: tokens, after: idx)?.text == "function") {
            isBlockDecl = true
        }

        while j < tokens.count {
            let t = tokens[j]
            if t.text == "(" { p += 1 }
            else if t.text == ")" { p = max(0, p - 1) }
            else if t.text == "{" { b += 1 }
            else if t.text == "}" {
                b = max(0, b - 1)
                declTokens.append(t)
                j += 1
                if isBlockDecl && b == 0 && p == 0 && br == 0 {
                    break
                }
                continue
            } else if t.text == "[" { br += 1 }
            else if t.text == "]" { br = max(0, br - 1) }
            else if !isBlockDecl && p == 0 && b == 0 && br == 0 {
                if t.text == ";" {
                    declTokens.append(t)
                    j += 1
                    break
                }
                if t.kind == .whitespace && t.text.contains("\n") && declTokens.contains(where: { $0.text == "=" }) {
                    // Check if previous non-trivia was an incomplete expression operator
                    if let prev = declTokens.last(where: { $0.kind != .whitespace }),
                       ![",", "=", "+", "-", "*", "/", ".", "(", "[", "{", "=>", "?", ":"].contains(prev.text) {
                        declTokens.append(t)
                        j += 1
                        break
                    }
                }
            }
            declTokens.append(t)
            j += 1
        }

        let innerSource = declTokens.map(\.text).joined()
        let transformed = transformTokens(tokenize(innerSource))
        if let exportedName {
            return ("\(transformed)\nexports.\(exportedName) = \(exportedName);", j)
        }
        return (transformed, j)
    }

    private static func transpileEnum(tokens: [Token], start: Int) -> (String, Int)? {
        var j = start + 1
        while j < tokens.count && tokens[j].kind == .whitespace { j += 1 }
        guard j < tokens.count && tokens[j].kind == .identifier else { return nil }
        let name = tokens[j].text
        j += 1
        while j < tokens.count && tokens[j].kind == .whitespace { j += 1 }
        guard j < tokens.count && tokens[j].text == "{" else { return nil }
        j += 1

        var entries: [String] = []
        var nextNumeric = 0
        var currentKey: String?
        var currentVal = ""
        var readingValue = false

        while j < tokens.count {
            let t = tokens[j]
            if t.text == "}" {
                if let key = currentKey {
                    let val = currentVal.trimmingCharacters(in: .whitespacesAndNewlines)
                    if val.isEmpty {
                        entries.append("\(key): \(nextNumeric)")
                        nextNumeric += 1
                    } else {
                        entries.append("\(key): \(val)")
                        if let n = Int(val) { nextNumeric = n + 1 }
                    }
                }
                j += 1
                break
            } else if t.text == "," {
                if let key = currentKey {
                    let val = currentVal.trimmingCharacters(in: .whitespacesAndNewlines)
                    if val.isEmpty {
                        entries.append("\(key): \(nextNumeric)")
                        nextNumeric += 1
                    } else {
                        entries.append("\(key): \(val)")
                        if let n = Int(val) { nextNumeric = n + 1 }
                    }
                }
                currentKey = nil
                currentVal = ""
                readingValue = false
            } else if t.text == "=" && !readingValue {
                readingValue = true
            } else if !readingValue && (t.kind == .identifier || t.kind == .string) {
                currentKey = t.text
            } else if readingValue {
                currentVal.append(t.text)
            }
            j += 1
        }
        return ("const \(name) = { \(entries.joined(separator: ", ")) };", j)
    }
}
