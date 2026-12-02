import BobClipCore
import CryptoKit
import Foundation

/// Parses inline extension snippets (`#bobclip` and legacy headers), YAML/JSON/Plist configs, bundles, and ZIP archives.
public enum ExtensionParser: Sendable {
    public static let maxInceptionSnippetLength = 5_000
    private static let snippetMarkers = ["#bobclip", "#popclip"]

    // MARK: - Public Parsing APIs

    /// Statically scans JS/TS source code for `.network`, `.script`, and `.dynamic` entitlements.
    public static func sniffEntitlements(in source: String) -> Set<ExtensionEntitlement> {
        EntitlementSniffer.sniffEntitlements(in: source)
    }

    /// Detects whether selected text represents an installable inline snippet (<= 5,000 chars).
    public static func detectInceptionSnippet(
        in text: String,
        maxLength: Int = maxInceptionSnippetLength
    ) -> InceptionSnippetMatch? {
        guard !text.isEmpty, text.count <= maxLength else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength else {
            return nil
        }
        guard hasSnippetDirective(in: trimmed) else {
            return nil
        }
        guard let parsed = try? parseSnippet(trimmed) else {
            return nil
        }
        let hasExecutableAction = !parsed.summary.actions.isEmpty || parsed.summary.entitlements.contains(.dynamic)
        guard hasExecutableAction else {
            return nil
        }
        return InceptionSnippetMatch(snippetText: trimmed, package: parsed)
    }

    /// Parses an inline extension snippet string (comment-prefixed JS/TS/AppleScript/Shell, YAML, or JSON).
    public static func parseSnippet(
        _ snippetText: String,
        sourceURL: URL? = nil
    ) throws -> ParsedExtensionPackage {
        let normalized = snippetText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ExtensionParserError.emptyInput
        }

        let extracted = try extractSnippetHeaderAndBody(from: trimmed)
        var configDict = try parseConfigDictionary(from: extracted.headerText)
        let syntheticURL = sourceURL ?? URL(fileURLWithPath: "/snippet/\(deterministicSnippetID(trimmed)).bobcliptxt")

        if let body = extracted.bodyText?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
            let inferredLanguage = inferLanguage(
                config: configDict,
                commentStyle: extracted.commentStyle,
                shebang: extracted.shebang,
                body: body
            )
            switch inferredLanguage {
            case .javascript, .typescript:
                let fullBody = body
                if !hasKey(configDict, normalized: "javascript") &&
                    !hasKey(configDict, normalized: "typescript") &&
                    !hasKey(configDict, normalized: "code") &&
                    !hasKey(configDict, normalized: "module") {
                    if inferredLanguage == .typescript {
                        configDict["typescript"] = fullBody
                    } else {
                        configDict["javascript"] = fullBody
                    }
                }
            case .applescript:
                if !hasKey(configDict, normalized: "applescript") {
                    configDict["applescript"] = body
                }
            case .shell:
                let fullShell: String
                if let shebang = extracted.shebang, !body.hasPrefix("#!") {
                    fullShell = "\(shebang)\n\(body)"
                } else {
                    fullShell = body
                }
                if !hasKey(configDict, normalized: "shellscript") && !hasKey(configDict, normalized: "script") {
                    configDict["shell script"] = fullShell
                }
                if !hasKey(configDict, normalized: "interpreter"), let shebang = extracted.shebang {
                    if let interpreter = interpreterFromShebang(shebang) {
                        configDict["interpreter"] = interpreter
                    }
                }
            case .jsonConfig:
                if let bodyDict = try? parseConfigDictionary(from: body) {
                    for (k, v) in bodyDict where configDict[k] == nil {
                        configDict[k] = v
                    }
                }
            case .none:
                break
            }
        }

        let fileData = Data(snippetText.utf8)
        let files = [LoadedPackageFile(relativePath: "Snippet.txt", absoluteURL: syntheticURL, data: fileData)]

        let ext = sourceURL?.pathExtension.lowercased()
        let isTextConfig = (ext == "bobcliptxt" || ext == "popcliptxt")
        return try buildPackage(
            from: configDict,
            files: files,
            packageURL: syntheticURL,
            format: isTextConfig ? .textConfig : .snippet,
            isSnippet: true,
            sourceSnippet: trimmed,
            signatureVerifier: ExtensionSignatureVerifier()
        )
    }

    /// Parses a property list (`.bobclipconfig`, `.plist`, or legacy plist config extension) or JSON/YAML config data.
    public static func parsePropertyListConfig(
        data: Data,
        sourceURL: URL,
        files: [LoadedPackageFile] = [],
        signatureVerifier: ExtensionSignatureVerifier = ExtensionSignatureVerifier()
    ) throws -> ParsedExtensionPackage {
        let dict = try parseConfigData(data, fileExtension: sourceURL.pathExtension)
        return try buildPackage(
            from: dict,
            files: files,
            packageURL: sourceURL,
            format: .plistConfig,
            isSnippet: false,
            sourceSnippet: nil,
            signatureVerifier: signatureVerifier
        )
    }

    /// Parses an in-memory extension bundle from loaded package files.
    public static func parseBundle(
        files: [LoadedPackageFile],
        packageURL: URL,
        format: ExtensionInstallFormat = .directory,
        signatureVerifier: ExtensionSignatureVerifier = ExtensionSignatureVerifier()
    ) throws -> ParsedExtensionPackage {
        // Locate Config.{plist,yaml,yml,json} or a standalone text/plist config file
        let normalizedFiles = stripSingleRootFolderPrefixIfNeeded(files)

        if let configFile = findPrimaryConfigFile(in: normalizedFiles) {
            let ext = (configFile.relativePath as NSString).pathExtension.lowercased()
            let dict = try parseConfigData(configFile.data, fileExtension: ext)
            return try buildPackage(
                from: dict,
                files: normalizedFiles,
                packageURL: packageURL,
                format: format,
                isSnippet: false,
                sourceSnippet: nil,
                signatureVerifier: signatureVerifier
            )
        }

        if let snippetFile = normalizedFiles.first(where: {
            let lower = $0.relativePath.lowercased()
            return !$0.isDirectory && (lower.hasSuffix(".bobcliptxt") || lower.hasSuffix(".popcliptxt"))
        }), let text = snippetFile.textContent {
            var parsed = try parseSnippet(text, sourceURL: packageURL)
            parsed.files = normalizedFiles
            parsed.signature = signatureVerifier.verify(files: normalizedFiles)
            return parsed
        }

        throw ExtensionParserError.missingConfigFile
    }

    /// Parses an extension ZIP archive from raw bytes.
    public static func parseZipArchive(
        data: Data,
        archiveURL: URL,
        signatureVerifier: ExtensionSignatureVerifier = ExtensionSignatureVerifier()
    ) throws -> ParsedExtensionPackage {
        let entries = try ZipArchiveExtractor.extractEntries(from: data)
        let files = entries.map { entry in
            LoadedPackageFile(
                relativePath: entry.relativePath,
                absoluteURL: archiveURL.appendingPathComponent(entry.relativePath, isDirectory: entry.isDirectory),
                data: entry.data,
                isDirectory: entry.isDirectory
            )
        }
        return try parseBundle(
            files: files,
            packageURL: archiveURL,
            format: .zipArchive,
            signatureVerifier: signatureVerifier
        )
    }

    // MARK: - Snippet Header & Language Extraction

    private enum CommentStyle {
        case slashSlash
        case slashStar
        case hash
        case dashDash
        case parenStar
        case bareYAML
    }

    private enum SnippetLanguage {
        case javascript
        case typescript
        case applescript
        case shell
        case jsonConfig
        case none
    }

    private struct ExtractedSnippet {
        let headerText: String
        let bodyText: String?
        let commentStyle: CommentStyle
        let shebang: String?
    }

    private static func hasSnippetDirective(in trimmed: String) -> Bool {
        let lines = trimmed.components(separatedBy: "\n")
        var idx = 0
        if idx < lines.count, lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix("#!") {
            idx += 1
        }
        while idx < lines.count && lines[idx].trimmingCharacters(in: .whitespaces).isEmpty {
            idx += 1
        }
        guard idx < lines.count else { return false }
        let line = lines[idx].trimmingCharacters(in: .whitespaces)
        return snippetMarkers.contains { marker in
            line == marker
                || line.hasPrefix("\(marker) ")
                || line.hasPrefix("// \(marker)")
                || line.hasPrefix("//\(marker)")
                || line.hasPrefix("# \(marker)")
                || line.hasPrefix("#\(marker)")
                || line.hasPrefix("-- \(marker)")
                || line.hasPrefix("--\(marker)")
                || line.hasPrefix("/* \(marker)")
                || line.hasPrefix("/*\(marker)")
                || line.hasPrefix("(* \(marker)")
                || line.hasPrefix("(*\(marker)")
        }
    }

    private static func extractSnippetHeaderAndBody(from trimmed: String) throws -> ExtractedSnippet {
        var lines = trimmed.components(separatedBy: "\n")
        var shebang: String?
        if let first = lines.first?.trimmingCharacters(in: .whitespaces), first.hasPrefix("#!") {
            shebang = first
            lines.removeFirst()
        }
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }

        guard let firstLine = lines.first?.trimmingCharacters(in: .whitespaces) else {
            throw ExtensionParserError.invalidSnippetHeader
        }

        // C-style block comment header (`/* <marker> ... */`)
        if let blockMarker = snippetMarkers.first(where: { firstLine.hasPrefix("/* \($0)") || firstLine.hasPrefix("/*\($0)") }) {
            let joined = lines.joined(separator: "\n")
            guard let closeRange = joined.range(of: "*/") else {
                throw ExtensionParserError.invalidSnippetHeader
            }
            var header = String(joined[..<closeRange.lowerBound])
            if let markerRange = header.range(of: blockMarker) {
                header = String(header[markerRange.upperBound...])
            }
            let body = String(joined[closeRange.upperBound...])
            return ExtractedSnippet(
                headerText: cleanBlockCommentHeader(header),
                bodyText: body,
                commentStyle: .slashStar,
                shebang: shebang
            )
        }

        // AppleScript block comment header (`(* <marker> ... *)`)
        if let asMarker = snippetMarkers.first(where: { firstLine.hasPrefix("(* \($0)") || firstLine.hasPrefix("(*\($0)") }) {
            let joined = lines.joined(separator: "\n")
            guard let closeRange = joined.range(of: "*)") else {
                throw ExtensionParserError.invalidSnippetHeader
            }
            var header = String(joined[..<closeRange.lowerBound])
            if let markerRange = header.range(of: asMarker) {
                header = String(header[markerRange.upperBound...])
            }
            let body = String(joined[closeRange.upperBound...])
            return ExtractedSnippet(
                headerText: cleanBlockCommentHeader(header),
                bodyText: body,
                commentStyle: .parenStar,
                shebang: shebang
            )
        }

        // Line comment styles
        let lineCommentPrefixes: [(prefix: String, style: CommentStyle)] = [
            ("//", .slashSlash),
            ("--", .dashDash),
            ("#", .hash)
        ]

        for (prefix, style) in lineCommentPrefixes {
            let matchesMarker = snippetMarkers.contains { marker in
                firstLine == "\(prefix) \(marker)"
                    || firstLine == "\(prefix)\(marker)"
                    || firstLine.hasPrefix("\(prefix) \(marker) ")
                    || firstLine.hasPrefix("\(prefix)\(marker) ")
            }
            if matchesMarker {
                var headerLines: [String] = []
                var bodyStartIndex = lines.count
                for idx in 1..<lines.count {
                    let rawLine = lines[idx]
                    let leadingTrimmed = rawLine.drop(while: { $0 == " " || $0 == "\t" })
                    if leadingTrimmed.hasPrefix(prefix) {
                        var stripped = String(leadingTrimmed.dropFirst(prefix.count))
                        if stripped.hasPrefix(" ") {
                            stripped.removeFirst()
                        }
                        headerLines.append(stripped)
                    } else {
                        bodyStartIndex = idx
                        break
                    }
                }
                let bodyLines = bodyStartIndex < lines.count ? Array(lines[bodyStartIndex...]) : []
                let bodyText = bodyLines.joined(separator: "\n")
                return ExtractedSnippet(
                    headerText: headerLines.joined(separator: "\n"),
                    bodyText: bodyText.isEmpty ? nil : bodyText,
                    commentStyle: style,
                    shebang: shebang
                )
            }
        }

        // Bare YAML or JSON snippet header
        if let bareMarker = snippetMarkers.first(where: { firstLine == $0 || firstLine.hasPrefix("\($0) ") }) {
            let restOfFirst = String(firstLine.dropFirst(bareMarker.count)).trimmingCharacters(in: .whitespaces)
            var remaining = Array(lines.dropFirst())
            if !restOfFirst.isEmpty {
                remaining.insert(restOfFirst, at: 0)
            }
            return ExtractedSnippet(
                headerText: remaining.joined(separator: "\n"),
                bodyText: nil,
                commentStyle: .bareYAML,
                shebang: shebang
            )
        }

        throw ExtensionParserError.invalidSnippetHeader
    }

    private static func cleanBlockCommentHeader(_ raw: String) -> String {
        raw.components(separatedBy: "\n").map { line in
            var s = line
            let trimmedLeading = s.drop(while: { $0 == " " || $0 == "\t" })
            if trimmedLeading.hasPrefix("* ") {
                s = String(trimmedLeading.dropFirst(2))
            } else if trimmedLeading == "*" {
                s = ""
            }
            return s
        }.joined(separator: "\n")
    }

    private static func inferLanguage(
        config: [String: Any],
        commentStyle: CommentStyle,
        shebang: String?,
        body: String
    ) -> SnippetLanguage {
        if let rawLang = stringValue(in: config, keys: ["language", "scriptlanguage", "type"])?.lowercased() {
            switch rawLang {
            case "javascript", "js": return .javascript
            case "typescript", "ts": return .typescript
            case "applescript", "osa", "osascript": return .applescript
            case "shell", "shellscript", "sh", "bash", "zsh", "python", "python3", "ruby", "perl": return .shell
            case "json": return .jsonConfig
            default: break
            }
        }
        if hasKey(config, normalized: "interpreter") || shebang != nil {
            return .shell
        }
        switch commentStyle {
        case .slashSlash, .slashStar:
            let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedBody.hasPrefix("{") && trimmedBody.hasSuffix("}"),
               let data = trimmedBody.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) is [String: Any],
               !trimmedBody.contains("=>"), !trimmedBody.contains("function") {
                return .jsonConfig
            }
            return .javascript
        case .dashDash, .parenStar:
            return .applescript
        case .hash:
            return .shell
        case .bareYAML:
            return .none
        }
    }

    private static func interpreterFromShebang(_ shebang: String) -> String? {
        var stripped = shebang.trimmingCharacters(in: .whitespacesAndNewlines)
        guard stripped.hasPrefix("#!") else { return nil }
        stripped.removeFirst(2)
        stripped = stripped.trimmingCharacters(in: .whitespaces)
        return stripped.isEmpty ? nil : stripped
    }

    private static func deterministicSnippetID(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        let prefix = digest.prefix(6).map { String(format: "%02x", $0) }.joined()
        return "app.bobclip.snippet.\(prefix)"
    }

    // MARK: - Config Format Decoding

    private static func parseConfigData(_ data: Data, fileExtension: String) throws -> [String: Any] {
        let ext = fileExtension.lowercased()
        if ext == "plist" || ext == "popclipconfig" {
            if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
                if let dict = plist as? [String: Any] {
                    return dict
                }
                throw ExtensionParserError.malformedConfig("Root property list must be a dictionary.")
            }
        }

        if ext == "json" {
            let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            guard let dict = obj as? [String: Any] else {
                throw ExtensionParserError.malformedConfig("Root JSON value must be an object.")
            }
            return dict
        }

        if let text = String(data: data, encoding: .utf8) {
            // Try plist XML if it looks like XML plist
            if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<?xml") ||
               text.contains("<plist") {
                if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                   let dict = plist as? [String: Any] {
                    return dict
                }
            }
            return try parseConfigDictionary(from: text)
        }

        throw ExtensionParserError.unsupportedConfigFormat(fileExtension)
    }

    private static func parseConfigDictionary(from text: String) throws -> [String: Any] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return [:]
        }
        if trimmed.hasPrefix("{") {
            if let data = trimmed.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] {
                return json
            }
        }
        let parsed = try YAMLSubsetParser.parse(trimmed)
        guard let dict = parsed as? [String: Any] else {
            throw ExtensionParserError.malformedConfig("Extension configuration must be a key/value mapping.")
        }
        return dict
    }

    // MARK: - Bundle File Discovery

    private static func stripSingleRootFolderPrefixIfNeeded(_ files: [LoadedPackageFile]) -> [LoadedPackageFile] {
        let nonDir = files.filter { !$0.isDirectory && !$0.relativePath.isEmpty }
        guard !nonDir.isEmpty else { return files }

        let hasTopLevelConfig = nonDir.contains { !$0.relativePath.contains("/") && isConfigFilename($0.relativePath) }
        if hasTopLevelConfig {
            return files
        }

        let firstComponents = Set(nonDir.compactMap { $0.relativePath.split(separator: "/").first.map(String.init) })
        if firstComponents.count == 1, let rootDir = firstComponents.first {
            let prefix = rootDir + "/"
            return files.compactMap { file in
                if file.relativePath == rootDir { return nil }
                guard file.relativePath.hasPrefix(prefix) else { return file }
                let trimmedPath = String(file.relativePath.dropFirst(prefix.count))
                return LoadedPackageFile(
                    relativePath: trimmedPath,
                    absoluteURL: file.absoluteURL,
                    data: file.data,
                    isDirectory: file.isDirectory
                )
            }
        }

        return files
    }

    private static func findPrimaryConfigFile(in files: [LoadedPackageFile]) -> LoadedPackageFile? {
        let preferredNames = ["config.plist", "config.yaml", "config.yml", "config.json"]
        for name in preferredNames {
            if let match = files.first(where: {
                !$0.isDirectory && $0.relativePath.lowercased() == name
            }) {
                return match
            }
        }
        if let plistConfig = files.first(where: {
            let lower = $0.relativePath.lowercased()
            return !$0.isDirectory && (lower.hasSuffix(".bobclipconfig") || lower.hasSuffix(".popclipconfig"))
        }) {
            return plistConfig
        }
        return nil
    }

    private static func isConfigFilename(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "config.plist"
            || lower == "config.yaml"
            || lower == "config.yml"
            || lower == "config.json"
            || lower.hasSuffix(".bobclipconfig")
            || lower.hasSuffix(".popclipconfig")
    }

    // MARK: - Building Summary & Actions

    private static func buildPackage(
        from rawDict: [String: Any],
        files: [LoadedPackageFile],
        packageURL: URL,
        format: ExtensionInstallFormat,
        isSnippet: Bool,
        sourceSnippet: String?,
        signatureVerifier: ExtensionSignatureVerifier
    ) throws -> ParsedExtensionPackage {
        let config = normalizeKeys(rawDict)

        let rawNames = value(in: config, keys: ["name", "extensionname"])
        let (name, localizedNames) = extractLocalizedString(rawNames, fallback: packageURL.deletingPathExtension().lastPathComponent)

        let identifier = stringValue(in: config, keys: ["identifier", "extensionidentifier", "id"])
            ?? (isSnippet ? deterministicSnippetID(sourceSnippet ?? name) : "app.bobclip.ext.\(sanitizeIdentifier(name))")

        let description = stringValue(in: config, keys: ["description", "extensiondescription"])
        let version = stringValue(in: config, keys: ["version"])
        let (creditsAuthor, creditsHomepage) = extractCreditsMetadata(value(in: config, keys: ["credits"]))
        let author = stringValue(in: config, keys: ["author"]) ?? creditsAuthor
        let homepageURL = stringValue(in: config, keys: ["homepage", "homepageurl", "website"]).flatMap { URL(string: $0) } ?? creditsHomepage
        let minMacOSVersion = stringValue(in: config, keys: ["macosversion", "minmacosversion", "requiredosversion"])
        let minHostVersion = stringValue(in: config, keys: ["bobclipversion", "popclipversion", "minhostversion", "requiredsoftwareversion"])

        let iconString = stringValue(in: config, keys: ["icon", "extensionimage", "extensionimagefile", "imagefile"])
        let packageIcon = iconString.flatMap { parseIconSpecifier($0, files: files) }

        let authScope: AuthKeychainScope?
        if let rawAuth = stringValue(in: config, keys: ["authkeychain", "authscope", "auth"])?.lowercased() {
            authScope = AuthKeychainScope(rawValue: rawAuth)
        } else if let authDict = config["auth"] as? [String: Any],
                  let keychainStr = stringValue(in: normalizeKeys(authDict), keys: ["keychain", "scope"])?.lowercased() {
            authScope = AuthKeychainScope(rawValue: keychainStr)
        } else {
            authScope = nil
        }

        let (options, allowOtherIds) = parseOptions(value(in: config, keys: ["options"]))

        let explicitEntitlements = parseExplicitEntitlements(value(in: config, keys: ["entitlements"]))
        let hasTopLevelRequirements = hasKey(config, normalized: "requirements")
        let topLevelRequirements = parseRequirements(value(in: config, keys: ["requirements"]))
        let topLevelExcludedApps = parseStringArray(value(in: config, keys: ["excludedapps", "apps"]))
        let topLevelIncludedApps = parseStringArray(value(in: config, keys: ["includedapps"]))
        let allowMultipleInstances = boolValue(in: config, keys: ["offersmultipleinstances", "allowmultipleinstances"]) ?? false

        var actions: [ActionDefinition] = []
        var aggregatedEntitlements = explicitEntitlements ?? []

        if let rawActions = value(in: config, keys: ["actions"]) as? [Any] {
            for (index, item) in rawActions.enumerated() {
                if let action = parseActionItem(
                    item,
                    index: index,
                    extensionID: identifier,
                    extensionName: name,
                    defaultIcon: packageIcon,
                    topLevelRequirements: topLevelRequirements,
                    hasTopLevelRequirements: hasTopLevelRequirements,
                    topLevelExcludedApps: topLevelExcludedApps,
                    topLevelIncludedApps: topLevelIncludedApps,
                    allowMultipleInstances: allowMultipleInstances,
                    packageURL: packageURL,
                    files: files,
                    explicitEntitlements: explicitEntitlements
                ) {
                    actions.append(action)
                    aggregatedEntitlements.formUnion(action.entitlements)
                }
            }
        } else if let action = parseSingleAction(
            config: config,
            index: 0,
            extensionID: identifier,
            extensionName: name,
            defaultIcon: packageIcon,
            topLevelRequirements: [],
            hasTopLevelRequirements: false,
            topLevelExcludedApps: [],
            topLevelIncludedApps: [],
            allowMultipleInstances: allowMultipleInstances,
            packageURL: packageURL,
            files: files,
            explicitEntitlements: explicitEntitlements
        ) {
            actions.append(action)
            aggregatedEntitlements.formUnion(action.entitlements)
        }

        // Also sniff module/script files referenced at package level if no actions were statically defined (dynamic JS)
        if let moduleFile = stringValue(in: config, keys: ["module", "javascriptfile", "typescriptfile"]),
           let fileSource = resolveFileText(moduleFile, files: files) {
            let sniffed = sniffEntitlements(in: fileSource)
            if explicitEntitlements == nil {
                aggregatedEntitlements.formUnion(sniffed)
            }
            if actions.isEmpty && sniffed.contains(.dynamic) {
                let isTS = moduleFile.lowercased().hasSuffix(".ts")
                var meta: [String: String] = [
                    ActionDefinition.packageBasePathMetadataKey: packageURL.path
                ]
                if isTS {
                    meta["language"] = "typescript"
                }
                let dynamicAction = ActionDefinition(
                    id: "\(identifier).dynamic",
                    extensionIdentifier: identifier,
                    actionIdentifier: "dynamic",
                    title: name,
                    localizedTitles: localizedNames,
                    icon: packageIcon,
                    kind: .javaScript(JavaScriptActionSpec(script: fileSource, scriptFile: moduleFile)),
                    requirements: topLevelRequirements,
                    excludedApps: topLevelExcludedApps,
                    includedApps: topLevelIncludedApps,
                    entitlements: explicitEntitlements ?? sniffed,
                    allowMultipleInstances: allowMultipleInstances,
                    isDynamic: true,
                    metadata: meta
                )
                actions.append(dynamicAction)
            }
        }

        // Handle inline JS/TS snippet with `actions` function and no explicit `actions` config key
        if actions.count == 1,
           case .javaScript(let jsSpec) = actions[0].kind,
           let src = jsSpec.script,
           sniffEntitlements(in: src).contains(.dynamic) {
            actions[0].isDynamic = true
            actions[0].entitlements.insert(.dynamic)
            aggregatedEntitlements.insert(.dynamic)
        }

        // Propagate authScope into every parsed action and nested submenu item
        if let authScope {
            actions = actions.map { Self.attachingAuthScope(authScope, to: $0) }
        }

        let sigResult = signatureVerifier.verify(files: files)

        let summary = ExtensionPackageSummary(
            id: identifier,
            name: name,
            localizedNames: localizedNames,
            description: description,
            version: version,
            author: author,
            homepageURL: homepageURL,
            icon: packageIcon,
            packageURL: packageURL,
            isBuiltIn: false,
            isSnippet: isSnippet,
            entitlements: aggregatedEntitlements,
            options: options,
            actions: actions,
            minHostVersion: minHostVersion,
            minMacOSVersion: minMacOSVersion,
            authScope: authScope
        )

        return ParsedExtensionPackage(
            summary: summary,
            files: files,
            signature: sigResult,
            format: format,
            allowOtherOptionIds: allowOtherIds,
            sourceSnippet: sourceSnippet
        )
    }

    private static func parseActionItem(
        _ rawItem: Any,
        index: Int,
        extensionID: String,
        extensionName: String,
        defaultIcon: IconSpecifier?,
        topLevelRequirements: [RequirementSpec],
        hasTopLevelRequirements: Bool = false,
        topLevelExcludedApps: [String],
        topLevelIncludedApps: [String],
        allowMultipleInstances: Bool,
        packageURL: URL,
        files: [LoadedPackageFile],
        explicitEntitlements: Set<ExtensionEntitlement>?
    ) -> ActionDefinition? {
        if let str = rawItem as? String {
            let lower = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == "separator" || lower == "---" || lower == "-" {
                return ActionDefinition(
                    id: "\(extensionID).separator.\(index)",
                    extensionIdentifier: extensionID,
                    actionIdentifier: "separator-\(index)",
                    title: "",
                    kind: .custom(name: "separator"),
                    metadata: ["itemKind": "separator"]
                )
            }
            return nil
        }

        guard let rawDict = rawItem as? [String: Any] else {
            return nil
        }

        let norm = normalizeKeys(rawDict)
        return parseSingleAction(
            config: norm,
            index: index,
            extensionID: extensionID,
            extensionName: extensionName,
            defaultIcon: defaultIcon,
            topLevelRequirements: topLevelRequirements,
            hasTopLevelRequirements: hasTopLevelRequirements,
            topLevelExcludedApps: topLevelExcludedApps,
            topLevelIncludedApps: topLevelIncludedApps,
            allowMultipleInstances: allowMultipleInstances,
            packageURL: packageURL,
            files: files,
            explicitEntitlements: explicitEntitlements
        )
    }

    private static func parseSingleAction(
        config: [String: Any],
        index: Int,
        extensionID: String,
        extensionName: String,
        defaultIcon: IconSpecifier?,
        topLevelRequirements: [RequirementSpec],
        hasTopLevelRequirements: Bool = false,
        topLevelExcludedApps: [String],
        topLevelIncludedApps: [String],
        allowMultipleInstances: Bool,
        packageURL: URL,
        files: [LoadedPackageFile],
        explicitEntitlements: Set<ExtensionEntitlement>?
    ) -> ActionDefinition? {
        // Separator check
        if boolValue(in: config, keys: ["separator"]) == true ||
            stringValue(in: config, keys: ["type", "kind"])?.lowercased() == "separator" {
            return ActionDefinition(
                id: "\(extensionID).separator.\(index)",
                extensionIdentifier: extensionID,
                actionIdentifier: "separator-\(index)",
                title: "",
                kind: .custom(name: "separator"),
                metadata: ["itemKind": "separator"]
            )
        }

        // Heading check
        if let headingTitle = stringValue(in: config, keys: ["heading"]),
           stringValue(in: config, keys: ["url", "javascript", "applescript", "shellscript"]) == nil {
            return ActionDefinition(
                id: "\(extensionID).heading.\(index)",
                extensionIdentifier: extensionID,
                actionIdentifier: "heading-\(index)",
                title: headingTitle,
                kind: .custom(name: "heading"),
                metadata: [ActionDefinition.headerTextMetadataKey: headingTitle]
            )
        }

        let actionID = stringValue(in: config, keys: ["identifier", "actionidentifier", "id"])
            ?? (index == 0 ? "default" : "action-\(index)")
        let rawTitle = value(in: config, keys: ["title", "name", "extensionname"])
        let (title, localizedTitles) = extractLocalizedString(rawTitle, fallback: extensionName)

        let icon = stringValue(in: config, keys: ["icon", "imagefile", "extensionimage", "extensionimagefile"])
            .flatMap { parseIconSpecifier($0, files: files) } ?? defaultIcon

        let hasExplicitRequirements = hasTopLevelRequirements || hasKey(config, normalized: "requirements")
        var requirements = topLevelRequirements
        requirements.append(contentsOf: parseRequirements(value(in: config, keys: ["requirements"])))

        let excludedApps = topLevelExcludedApps + parseStringArray(value(in: config, keys: ["excludedapps", "apps"]))
        let includedApps = topLevelIncludedApps + parseStringArray(value(in: config, keys: ["includedapps"]))

        let beforeHook = stringValue(in: config, keys: ["before"]).flatMap(BeforeHook.init(configValue:))
        let afterHook = stringValue(in: config, keys: ["after"]).flatMap(AfterHook.init(configValue:))
        let restorePasteboard = boolValue(in: config, keys: ["restorepasteboard"]) ?? true
        let preserveFormatting = boolValue(in: config, keys: ["preserveformatting"]) ?? false
        let staysVisible = boolValue(in: config, keys: ["staysvisible", "stayvisible"]) ?? false
        let regex = stringValue(in: config, keys: ["regularexpression", "regex"])
        let captureHtml = boolValue(in: config, keys: ["capturehtml", "passhtml"]) ?? false
        let actionMultiple = boolValue(in: config, keys: ["offersmultipleinstances", "allowmultipleinstances"]) ?? allowMultipleInstances

        var metadata: [String: String] = [
            ActionDefinition.packageBasePathMetadataKey: packageURL.path
        ]
        if boolValue(in: config, keys: ["cleanquery"]) == true {
            metadata[ActionDefinition.cleanQueryMetadataKey] = "true"
        }
        if boolValue(in: config, keys: ["spacesasplus"]) == true {
            metadata[ActionDefinition.spacesAsPlusMetadataKey] = "true"
        }
        if boolValue(in: config, keys: ["showastext"]) == true {
            metadata[ActionDefinition.showAsTextMetadataKey] = "true"
        }
        if boolValue(in: config, keys: ["primary"]) == true {
            metadata[ActionDefinition.isPrimaryMetadataKey] = "true"
        }
        if let shiftTitle = stringValue(in: config, keys: ["shifttitle", "alternatetitle"]) {
            metadata[ActionDefinition.shiftTitleMetadataKey] = shiftTitle
        }
        if let optionTitle = stringValue(in: config, keys: ["optiontitle"]) {
            metadata[ActionDefinition.optionTitleMetadataKey] = optionTitle
        }

        // Submenu check
        if let rawSubmenu = value(in: config, keys: ["submenu", "items"]) as? [Any] {
            var childActions: [ActionDefinition] = []
            var subEntitlements: Set<ExtensionEntitlement> = explicitEntitlements ?? []
            for (subIdx, childItem) in rawSubmenu.enumerated() {
                if let child = parseActionItem(
                    childItem,
                    index: subIdx,
                    extensionID: extensionID,
                    extensionName: title,
                    defaultIcon: icon,
                    topLevelRequirements: [],
                    hasTopLevelRequirements: hasExplicitRequirements,
                    topLevelExcludedApps: excludedApps,
                    topLevelIncludedApps: includedApps,
                    allowMultipleInstances: actionMultiple,
                    packageURL: packageURL,
                    files: files,
                    explicitEntitlements: explicitEntitlements
                ) {
                    childActions.append(child)
                    subEntitlements.formUnion(child.entitlements)
                }
            }
            if let encoded = try? JSONEncoder().encode(childActions),
               let json = String(data: encoded, encoding: .utf8) {
                metadata[ActionDefinition.submenuJSONMetadataKey] = json
            }
            return ActionDefinition(
                id: "\(extensionID).\(actionID)",
                extensionIdentifier: extensionID,
                actionIdentifier: actionID,
                title: title,
                localizedTitles: localizedTitles,
                icon: icon,
                kind: .custom(name: "submenu"),
                requirements: requirements,
                excludedApps: excludedApps,
                includedApps: includedApps,
                beforeHook: beforeHook,
                afterHook: afterHook,
                entitlements: subEntitlements,
                restorePasteboard: restorePasteboard,
                preserveFormatting: preserveFormatting,
                staysVisible: staysVisible,
                allowMultipleInstances: actionMultiple,
                regularExpression: regex,
                captureHtml: captureHtml,
                metadata: metadata
            )
        }

        var entitlements: Set<ExtensionEntitlement> = explicitEntitlements ?? []
        var kind: ActionKind?
        var isDynamic = false

        // 1. JavaScript / TypeScript
        let jsInline = stringValue(in: config, keys: ["javascript", "typescript", "code"])
        let jsFile = stringValue(in: config, keys: ["javascriptfile", "typescriptfile", "module"])
        let fnName = stringValue(in: config, keys: ["function", "functionname"])
        if jsInline != nil || jsFile != nil {
            let resolvedSource = jsInline ?? jsFile.flatMap { resolveFileText($0, files: files) }
            let isTS = hasKey(config, normalized: "typescript")
                || hasKey(config, normalized: "typescriptfile")
                || (jsFile?.lowercased().hasSuffix(".ts") == true)
                || stringValue(in: config, keys: ["language"])?.lowercased() == "typescript"
            if isTS {
                metadata["language"] = "typescript"
            }
            if let resolvedSource {
                let sniffed = sniffEntitlements(in: resolvedSource)
                if explicitEntitlements == nil {
                    entitlements.formUnion(sniffed)
                }
                if sniffed.contains(.dynamic) {
                    isDynamic = true
                }
            }
            kind = .javaScript(JavaScriptActionSpec(script: resolvedSource, scriptFile: jsFile, functionName: fnName))
        }

        // 2. AppleScript
        if kind == nil {
            let osaInline = stringValue(in: config, keys: ["applescript"])
            let osaFile = stringValue(in: config, keys: ["applescriptfile"])
            let scriptFile = stringValue(in: config, keys: ["scriptfile"])
            let interpreter = stringValue(in: config, keys: ["interpreter", "scriptinterpreter"])?.lowercased()
            if osaInline != nil || osaFile != nil || (interpreter == "osascript" && (stringValue(in: config, keys: ["script"]) != nil || scriptFile != nil)) {
                let fileRef = osaFile ?? scriptFile
                let resolved = osaInline ?? stringValue(in: config, keys: ["script"]) ?? fileRef.flatMap { resolveFileText($0, files: files) }
                if explicitEntitlements == nil {
                    entitlements.insert(.script)
                }
                kind = .appleScript(AppleScriptSpec(script: resolved, scriptFile: fileRef))
            }
        }

        // 3. Shell script
        if kind == nil {
            let shellInline = stringValue(in: config, keys: ["shellscript", "script"])
            let shellFile = stringValue(in: config, keys: ["shellscriptfile", "scriptfile"])
            if shellInline != nil || shellFile != nil {
                let resolved = shellInline ?? shellFile.flatMap { resolveFileText($0, files: files) }
                let interpreter = stringValue(in: config, keys: ["interpreter", "scriptinterpreter"])
                let modeRaw = stringValue(in: config, keys: ["shellmode"])?.lowercased() ?? "login"
                let shellMode = ShellMode(rawValue: modeRaw) ?? .login
                let stdinMode = stringValue(in: config, keys: ["stdin", "stdinmode"])
                if explicitEntitlements == nil {
                    entitlements.insert(.script)
                }
                kind = .shellScript(ShellScriptSpec(
                    script: resolved,
                    scriptFile: shellFile,
                    interpreter: interpreter,
                    shellMode: shellMode,
                    stdinMode: stdinMode
                ))
            }
        }

        // 4. URL
        if kind == nil, let urlTemplate = stringValue(in: config, keys: ["url"]) {
            let bundleID = stringValue(in: config, keys: ["bundleidentifier", "app", "browser"])
            let inBackground = boolValue(in: config, keys: ["openinbackground", "background"]) ?? false
            kind = .url(URLActionSpec(urlTemplate: urlTemplate, bundleIdentifier: bundleID, openInBackground: inBackground))
        }

        // 5. Key Combo / Keypress
        if kind == nil, let rawKey = value(in: config, keys: ["keypress", "keycombo"]) {
            let targetRaw = stringValue(in: config, keys: ["keycombotarget", "target"])?.lowercased() ?? "session"
            let target = KeyComboTarget(rawValue: targetRaw) ?? .session
            if let combo = KeyComboParser.parse(rawKey, defaultTarget: target) {
                kind = .keyCombo(combo)
            }
        }

        // 6. macOS Service
        if kind == nil, let serviceName = stringValue(in: config, keys: ["servicename", "service"]) {
            kind = .service(ServiceActionSpec(serviceName: serviceName))
        }

        // 7. Apple Shortcut
        if kind == nil, let shortcutName = stringValue(in: config, keys: ["shortcutname", "shortcut"]) {
            if explicitEntitlements == nil {
                entitlements.insert(.script)
            }
            kind = .shortcut(ShortcutActionSpec(shortcutName: shortcutName))
        }

        guard let resolvedKind = kind else {
            return nil
        }

        // Default: static actions without explicit `requirements` require non-whitespace visible text,
        // and mutating hooks (`paste-result`, `paste`, `cut`) additionally require an editable target.
        if !hasExplicitRequirements && !isDynamic && requirements.isEmpty {
            requirements = [.keyword(.text)]
            if let mutatingReq = Self.defaultMutatingRequirement(beforeHook: beforeHook, afterHook: afterHook) {
                requirements.append(mutatingReq)
            }
        }

        return ActionDefinition(
            id: "\(extensionID).\(actionID)",
            extensionIdentifier: extensionID,
            actionIdentifier: actionID,
            title: title,
            localizedTitles: localizedTitles,
            icon: icon,
            kind: resolvedKind,
            requirements: requirements,
            excludedApps: excludedApps,
            includedApps: includedApps,
            beforeHook: beforeHook,
            afterHook: afterHook,
            entitlements: entitlements,
            restorePasteboard: restorePasteboard,
            preserveFormatting: preserveFormatting,
            staysVisible: staysVisible,
            allowMultipleInstances: actionMultiple,
            regularExpression: regex,
            captureHtml: captureHtml,
            isDynamic: isDynamic,
            metadata: metadata
        )
    }

    /// Returns the implicit editable-target requirement (`.cut` or `.paste`) for actions using
    /// mutating `before`/`after` hooks when `requirements` is not explicitly specified.
    public static func defaultMutatingRequirement(
        beforeHook: BeforeHook?,
        afterHook: AfterHook?
    ) -> RequirementSpec? {
        if beforeHook == .cut || afterHook == .cut {
            return .keyword(.cut)
        }
        if beforeHook == .paste
            || beforeHook == .pastePlain
            || afterHook == .paste
            || afterHook == .pastePlain
            || afterHook == .pasteResult {
            return .keyword(.paste)
        }
        return nil
    }

    // MARK: - Options Parsing

    private static func parseOptions(_ raw: Any?) -> ([ExtensionOptionDefinition], Set<String>) {
        guard let list = raw as? [Any] else { return ([], []) }
        var options: [ExtensionOptionDefinition] = []
        var allowOtherIDs: Set<String> = []

        for item in list {
            guard let rawDict = item as? [String: Any] else { continue }
            let norm = normalizeKeys(rawDict)

            let id = stringValue(in: norm, keys: ["identifier", "optionidentifier", "id"])
                ?? "option-\(options.count)"
            let (label, _) = extractLocalizedString(value(in: norm, keys: ["label", "optionlabel", "title", "name"]), fallback: id)
            let description = stringValue(in: norm, keys: ["description", "optiondescription"])

            let rawType = stringValue(in: norm, keys: ["type", "optiontype"])?.lowercased() ?? "string"
            let type: ExtensionOptionType
            switch rawType {
            case "boolean", "bool": type = .boolean
            case "secret", "password": type = .secret
            case "multiple", "select", "enum": type = .multiple
            case "integer", "int", "number": type = .integer
            case "heading", "header": type = .heading
            default: type = .string
            }

            let defaultValue = parseOptionValue(value(in: norm, keys: ["defaultvalue", "optiondefaultvalue", "default"]))
            let values = parseStringArray(value(in: norm, keys: ["values", "optionvalues"]))
            let valueLabels = parseValueLabels(
                rawLabels: value(in: norm, keys: ["valuelabels", "optionvaluelabels"]),
                values: values
            )
            let isSecret = boolValue(in: norm, keys: ["secret", "issecret"]) ?? (type == .secret)
            let dependsOn = parseRequirements(value(in: norm, keys: ["dependson", "requirements"]))
            let inset = boolValue(in: norm, keys: ["inset"]) ?? false
            if boolValue(in: norm, keys: ["allowother", "optionallowother"]) == true {
                allowOtherIDs.insert(id)
            }

            options.append(ExtensionOptionDefinition(
                id: id,
                label: label,
                description: description,
                type: type,
                defaultValue: defaultValue,
                values: values,
                valueLabels: valueLabels,
                isSecret: isSecret,
                dependsOn: dependsOn,
                inset: inset
            ))
        }

        return (options, allowOtherIDs)
    }

    private static func parseOptionValue(_ raw: Any?) -> OptionValueModel? {
        guard let raw, !(raw is NSNull) else { return nil }
        if let b = raw as? Bool {
            // In Swift, NSNumber bridging can confuse Int and Bool; check CFBoolean explicitly
            if let num = raw as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .bool(b)
            }
            if type(of: raw) == Bool.self {
                return .bool(b)
            }
        }
        if let i = raw as? Int {
            return .int(i)
        }
        if let d = raw as? Double {
            return .double(d)
        }
        if let s = raw as? String {
            return .string(s)
        }
        if let arr = raw as? [String] {
            return .stringArray(arr)
        }
        return nil
    }

    private static func parseValueLabels(rawLabels: Any?, values: [String]) -> [String: String] {
        if let dict = rawLabels as? [String: Any] {
            var mapped: [String: String] = [:]
            for (k, v) in dict {
                if let str = v as? String {
                    mapped[k] = str
                }
            }
            return mapped
        }
        if let arr = rawLabels as? [String] {
            var mapped: [String: String] = [:]
            for (idx, val) in values.enumerated() where idx < arr.count {
                mapped[val] = arr[idx]
            }
            return mapped
        }
        return [:]
    }

    // MARK: - Icon Specifier Parsing

    public static func parseIconSpecifier(_ raw: String, files: [LoadedPackageFile] = []) -> IconSpecifier? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var modifiers = IconModifier()
        let tokens = tokenizeIconSpecifier(trimmed)
        var targetTokens: [String] = []
        var index = 0

        while index < tokens.count {
            if let consumed = consumeIconModifier(tokens: tokens, at: index, into: &modifiers) {
                index += consumed
                continue
            }
            targetTokens.append(tokens[index])
            index += 1
        }

        let target = targetTokens.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return nil }

        if target.hasPrefix("symbol:") {
            let name = unquoteIconValue(String(target.dropFirst("symbol:".count)))
            return .symbol(name: name, modifiers: modifiers)
        }
        if target.hasPrefix("text:") {
            let text = unquoteIconValue(String(target.dropFirst("text:".count)), trimWhitespace: false)
            return .text(text, modifiers: modifiers)
        }
        if target.hasPrefix("iconify:") {
            let name = unquoteIconValue(String(target.dropFirst("iconify:".count)))
            return .iconify(name: name, modifiers: modifiers)
        }
        if target.hasPrefix("file:") {
            let path = unquoteIconValue(String(target.dropFirst("file:".count)))
            return .localFile(path: path, modifiers: modifiers)
        }
        if target.hasPrefix("data:") {
            return .dataURI(target, modifiers: modifiers)
        }
        if target.hasPrefix("http://") || target.hasPrefix("https://"), let url = URL(string: target) {
            return .http(url, modifiers: modifiers)
        }
        if target.hasPrefix("bundle:") {
            let path = unquoteIconValue(String(target.dropFirst("bundle:".count)))
            return .bundle(path: path, modifiers: modifiers)
        }

        if files.contains(where: { !$0.isDirectory && $0.relativePath.caseInsensitiveCompare(target) == .orderedSame }) {
            return .bundle(path: target, modifiers: modifiers)
        }
        if target.contains(".") && (target.hasSuffix(".png") || target.hasSuffix(".svg") || target.hasSuffix(".pdf")) {
            return .bundle(path: target, modifiers: modifiers)
        }
        if target.count <= 3 && !target.contains(".") && !target.contains(":") {
            return .text(target, modifiers: modifiers)
        }
        return .symbol(name: target, modifiers: modifiers)
    }

    private static func tokenizeIconSpecifier(_ raw: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        var parenDepth = 0

        for ch in raw {
            if let q = quote {
                current.append(ch)
                if ch == q { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                current.append(ch)
                continue
            }
            if ch == "(" {
                parenDepth += 1
                current.append(ch)
                continue
            }
            if ch == ")" {
                parenDepth = max(0, parenDepth - 1)
                current.append(ch)
                continue
            }
            if ch.isWhitespace && parenDepth == 0 {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func consumeIconModifier(
        tokens: [String],
        at index: Int,
        into modifiers: inout IconModifier
    ) -> Int? {
        let token = tokens[index]
        let lower = token.lowercased()

        // Explicit source-prefixed tokens are never modifiers
        if lower.hasPrefix("symbol:") || lower.hasPrefix("text:") || lower.hasPrefix("iconify:") ||
           lower.hasPrefix("file:") || lower.hasPrefix("data:") || lower.hasPrefix("http://") ||
           lower.hasPrefix("https://") || lower.hasPrefix("bundle:") {
            return nil
        }

        // Two-word modifier phrases
        if index + 1 < tokens.count {
            let nextToken = tokens[index + 1]
            let nextLower = nextToken.lowercased()
            let pair = "\(lower) \(nextLower)"

            if pair == "preserve color" {
                modifiers.preserveColor = true
                return 2
            }
            if pair == "preserve aspect" {
                return 2
            }
            if pair == "flip x" || pair == "flip horizontal" {
                modifiers.flipHorizontal = true
                return 2
            }
            if pair == "flip y" || pair == "flip vertical" {
                modifiers.flipVertical = true
                return 2
            }
            if pair == "move x" || pair == "move y" {
                if index + 2 < tokens.count, parseIconNumeric(tokens[index + 2]) != nil {
                    return 3
                }
            }
            if parseParenOrEqualsIconNumeric(prefix: "move x", combined: pair) != nil ||
               parseParenOrEqualsIconNumeric(prefix: "move y", combined: pair) != nil {
                return 2
            }
            if lower == "move",
               (parsePrefixedIconNumeric(token: nextToken, prefixes: ["x(", "x=", "x:"]) != nil ||
                parsePrefixedIconNumeric(token: nextToken, prefixes: ["y(", "y=", "y:"]) != nil) {
                return 2
            }
        }

        // Space-separated numeric modifiers: `scale 1.2`, `rotate 45`
        if (lower == "scale" || lower == "rotate"),
           index + 1 < tokens.count,
           let val = parseIconNumeric(tokens[index + 1]) {
            if lower == "scale" {
                modifiers.scale = val
            } else {
                modifiers.rotationDegrees = val
            }
            return 2
        }

        switch lower {
        case "circle":
            modifiers.shape = .circle
            return 1
        case "square":
            modifiers.shape = .square
            return 1
        case "search":
            modifiers.shape = .search
            return 1
        case "filled", "fill":
            modifiers.isFilled = true
            return 1
        case "monochrome":
            modifiers.isMonochrome = true
            return 1
        case "monospaced", "mono", "strike", "strikethrough", "preserve-color", "preservecolor", "preserve-aspect", "preserveaspect":
            if lower == "preserve-color" || lower == "preservecolor" {
                modifiers.preserveColor = true
            }
            return 1
        case "flip-x", "flipx":
            modifiers.flipHorizontal = true
            return 1
        case "flip-y", "flipy":
            modifiers.flipVertical = true
            return 1
        default:
            break
        }

        if isHexColorModifier(token) {
            return 1
        }
        if let scaleValue = parsePrefixedIconNumeric(token: token, prefixes: ["scale(", "scale=", "scale:"]) {
            modifiers.scale = scaleValue
            return 1
        }
        if let rotateValue = parsePrefixedIconNumeric(token: token, prefixes: ["rotate(", "rotate=", "rotate:"]) {
            modifiers.rotationDegrees = rotateValue
            return 1
        }
        if parsePrefixedIconNumeric(token: token, prefixes: ["move-x(", "move-x=", "move-x:", "movex(", "movex=", "movex:"]) != nil ||
           parsePrefixedIconNumeric(token: token, prefixes: ["move-y(", "move-y=", "move-y:", "movey(", "movey=", "movey:"]) != nil {
            return 1
        }
        if let badge = parseIconBadgeToken(token) {
            modifiers.badgeText = badge
            return 1
        }
        return nil
    }

    private static func unquoteIconValue(_ raw: String, trimWhitespace: Bool = true) -> String {
        let s = trimWhitespace ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : raw
        if s.count >= 2, (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    private static func parseIconNumeric(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "()deg°"))
        return Double(cleaned)
    }

    private static func parsePrefixedIconNumeric(token: String, prefixes: [String]) -> Double? {
        let lower = token.lowercased()
        for prefix in prefixes where lower.hasPrefix(prefix) {
            var tail = String(token.dropFirst(prefix.count))
            if prefix.hasSuffix("("), tail.hasSuffix(")") {
                tail.removeLast()
            }
            return parseIconNumeric(tail)
        }
        return nil
    }

    private static func parseParenOrEqualsIconNumeric(prefix: String, combined: String) -> Double? {
        let lower = combined.lowercased()
        for sep in ["(", "=", ":"] {
            let fullPrefix = "\(prefix)\(sep)"
            if lower.hasPrefix(fullPrefix) {
                var tail = String(combined.dropFirst(fullPrefix.count))
                if sep == "(", tail.hasSuffix(")") {
                    tail.removeLast()
                }
                return parseIconNumeric(tail)
            }
        }
        return nil
    }

    private static func isHexColorModifier(_ token: String) -> Bool {
        guard token.hasPrefix("#") else { return false }
        let hex = String(token.dropFirst())
        guard hex.count == 3 || hex.count == 6 || hex.count == 8 else { return false }
        return hex.allSatisfy(\.isHexDigit)
    }

    private static func parseIconBadgeToken(_ token: String) -> String? {
        let lower = token.lowercased()
        if lower.hasPrefix("badge(") && token.hasSuffix(")") {
            return unquoteIconValue(String(token.dropFirst("badge(".count).dropLast()), trimWhitespace: false)
        }
        if lower.hasPrefix("badge=") {
            return unquoteIconValue(String(token.dropFirst("badge=".count)), trimWhitespace: false)
        }
        if lower.hasPrefix("badge:") {
            return unquoteIconValue(String(token.dropFirst("badge:".count)), trimWhitespace: false)
        }
        return nil
    }

    private static func attachingAuthScope(_ scope: AuthKeychainScope, to action: ActionDefinition) -> ActionDefinition {
        var copy = action
        copy.metadata[ActionDefinition.authScopeMetadataKey] = scope.rawValue
        if copy.isSubmenu {
            let children = copy.submenuItems.map { attachingAuthScope(scope, to: $0) }
            if let encoded = try? JSONEncoder().encode(children),
               let json = String(data: encoded, encoding: .utf8) {
                copy.metadata[ActionDefinition.submenuJSONMetadataKey] = json
            }
        }
        return copy
    }

    // MARK: - Helpers

    private static func normalizeKeys(_ dict: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (k, v) in dict {
            result[normalizeKey(k)] = v
        }
        return result
    }

    private static func normalizeKey(_ key: String) -> String {
        key.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
    }

    private static func hasKey(_ dict: [String: Any], normalized target: String) -> Bool {
        dict.keys.contains { normalizeKey($0) == target }
    }

    private static func value(in normalizedDict: [String: Any], keys: [String]) -> Any? {
        for key in keys {
            if let val = normalizedDict[key], !(val is NSNull) {
                return val
            }
        }
        return nil
    }

    private static func stringValue(in normalizedDict: [String: Any], keys: [String]) -> String? {
        guard let val = value(in: normalizedDict, keys: keys) else { return nil }
        if let str = val as? String {
            return str
        }
        if let num = val as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
            return num.stringValue
        }
        return nil
    }

    private static func boolValue(in normalizedDict: [String: Any], keys: [String]) -> Bool? {
        guard let val = value(in: normalizedDict, keys: keys) else { return nil }
        if let b = val as? Bool {
            return b
        }
        if let str = val as? String {
            switch str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: return nil
            }
        }
        return nil
    }

    private static func extractLocalizedString(_ raw: Any?, fallback: String) -> (String, [String: String]) {
        if let str = raw as? String {
            return (str, [:])
        }
        if let dict = raw as? [String: Any] {
            var localized: [String: String] = [:]
            for (k, v) in dict {
                if let str = v as? String {
                    localized[k] = str
                }
            }
            let primary = localized["en"] ?? localized["en-US"] ?? localized.values.first ?? fallback
            return (primary, localized)
        }
        return (fallback, [:])
    }

    private static func extractCreditsMetadata(_ raw: Any?) -> (author: String?, homepageURL: URL?) {
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed.isEmpty ? nil : trimmed, nil)
        }
        if let strings = raw as? [String] {
            let joined = strings.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
            return (joined.isEmpty ? nil : joined, nil)
        }
        if let entries = raw as? [Any] {
            var names: [String] = []
            var firstLink: URL?
            for entry in entries {
                if let str = entry as? String {
                    let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { names.append(trimmed) }
                } else if let dict = entry as? [String: Any] {
                    let norm = normalizeKeys(dict)
                    if let name = stringValue(in: norm, keys: ["name", "author"]), !name.isEmpty {
                        names.append(name)
                    }
                    if firstLink == nil,
                       let linkStr = stringValue(in: norm, keys: ["link", "url", "homepage"]),
                       let url = URL(string: linkStr) {
                        firstLink = url
                    }
                }
            }
            let author = names.isEmpty ? nil : names.joined(separator: ", ")
            return (author, firstLink)
        }
        return (nil, nil)
    }

    private static func parseRequirements(_ raw: Any?) -> [RequirementSpec] {
        let strings = parseStringArray(raw)
        return strings.compactMap(RequirementSpec.init(rawValue:))
    }

    private static func parseExplicitEntitlements(_ raw: Any?) -> Set<ExtensionEntitlement>? {
        guard let raw else { return nil }
        let items = parseStringArray(raw)
        var set: Set<ExtensionEntitlement> = []
        for item in items {
            if let ent = ExtensionEntitlement(rawValue: item.lowercased()) {
                set.insert(ent)
            }
        }
        return set
    }

    private static func parseStringArray(_ raw: Any?) -> [String] {
        if let arr = raw as? [String] {
            return arr
        }
        if let arr = raw as? [Any] {
            return arr.compactMap { $0 as? String }
        }
        if let str = raw as? String {
            return str
                .split(whereSeparator: { $0 == "," || $0 == " " })
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return []
    }

    private static func resolveFileText(_ relativePath: String, files: [LoadedPackageFile]) -> String? {
        let clean = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "./", with: "")
        if let match = files.first(where: {
            !$0.isDirectory && ($0.relativePath == clean || $0.relativePath.caseInsensitiveCompare(clean) == .orderedSame)
        }) {
            return match.textContent
        }
        return nil
    }

    private static func sanitizeIdentifier(_ name: String) -> String {
        let lowered = name.lowercased()
        let allowed = lowered.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "." || ch == "-" {
                return ch
            }
            return "-"
        }
        return String(allowed).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
