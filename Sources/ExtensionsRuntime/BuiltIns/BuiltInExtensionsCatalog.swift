import BobClipCore
import Foundation

/// Catalog of BobClip's 8 built-in extensions, their schemas, dynamic requirement logic,
/// and runtime execution handlers.
public enum BuiltInExtensionsCatalog: Sendable {
    // MARK: - Canonical Identifiers

    public static let copyIdentifier = "app.bobclip.builtin.copy"
    public static let legacyCopyAliasIdentifier = "app.popclip.builtin.copy"
    public static let cutIdentifier = "app.bobclip.builtin.cut"
    public static let pasteIdentifier = "app.bobclip.builtin.paste"
    public static let dictionaryIdentifier = "app.bobclip.builtin.lookup"
    public static let openLinkIdentifier = "app.bobclip.builtin.openlink"
    public static let revealFileIdentifier = "app.bobclip.builtin.revealfile"
    public static let searchIdentifier = "app.bobclip.builtin.search"
    public static let spellingIdentifier = "app.bobclip.builtin.spelling"

    /// Preset web search engines supported by the Search built-in extension.
    public struct SearchEnginePreset: Codable, Sendable, Equatable, Hashable {
        public let id: String
        public let label: String
        public let urlTemplate: String

        public init(id: String, label: String, urlTemplate: String) {
            self.id = id
            self.label = label
            self.urlTemplate = urlTemplate
        }
    }

    public static let searchEnginePresets: [SearchEnginePreset] = [
        SearchEnginePreset(id: "baidu", label: "Baidu", urlTemplate: "https://www.baidu.com/s?wd=***"),
        SearchEnginePreset(id: "bing", label: "Bing", urlTemplate: "https://www.bing.com/search?q=***"),
        SearchEnginePreset(id: "brave", label: "Brave", urlTemplate: "https://search.brave.com/search?q=***"),
        SearchEnginePreset(id: "duckduckgo", label: "DuckDuckGo", urlTemplate: "https://duckduckgo.com/?q=***"),
        SearchEnginePreset(id: "ecosia", label: "Ecosia", urlTemplate: "https://www.ecosia.org/search?q=***"),
        SearchEnginePreset(id: "google", label: "Google", urlTemplate: "https://www.google.com/search?q=***"),
        SearchEnginePreset(id: "kagi", label: "Kagi", urlTemplate: "https://kagi.com/search?q=***"),
        SearchEnginePreset(id: "naver", label: "NAVER", urlTemplate: "https://search.naver.com/search.naver?query=***"),
        SearchEnginePreset(id: "startpage", label: "Startpage", urlTemplate: "https://www.startpage.com/do/search?query=***"),
        SearchEnginePreset(id: "yahoo", label: "Yahoo", urlTemplate: "https://search.yahoo.com/search?p=***"),
        SearchEnginePreset(id: "yahoojapan", label: "Yahoo Japan", urlTemplate: "https://search.yahoo.co.jp/search?p=***"),
        SearchEnginePreset(id: "yandex", label: "Yandex", urlTemplate: "https://yandex.com/search/?text=***")
    ]

    public static let maxOpenLinkCount = 25
    public static let maxDictionaryLength = 400
    public static let minSpellingLength = 3
    public static let maxSpellingLength = 400
    public static let maxSpellingGuessesPerLanguage = 5

    // MARK: - Package Definitions

    public static var allPackages: [ExtensionPackageSummary] {
        [
            copyPackage,
            cutPackage,
            pastePackage,
            dictionaryPackage,
            openLinkPackage,
            revealFilePackage,
            searchPackage,
            spellingPackage
        ]
    }

    public static func package(forIdentifier identifier: String) -> ExtensionPackageSummary? {
        if identifier == legacyCopyAliasIdentifier {
            return copyPackage
        }
        return allPackages.first { $0.id == identifier }
    }

    public static func isCopyIdentifier(_ identifier: String) -> Bool {
        identifier == copyIdentifier || identifier == legacyCopyAliasIdentifier
    }

    /// Returns the localized modifier-alternate title and badge symbol for a built-in action, if applicable.
    public static func localizedAlternateTitle(
        for action: ActionDefinition,
        language: AppLanguage = BobClipL10n.shared.currentLanguage
    ) -> (title: String, badge: String)? {
        switch action.extensionIdentifier {
        case copyIdentifier, legacyCopyAliasIdentifier:
            let map = localizedMap(en: "Copy Plain", es: "Copiar texto plano", zhHans: "拷贝纯文本", zhHK: "拷貝純文字")
            return (BobClipL10n.resolveLocalizedName(defaultName: "Copy Plain", localizedNames: map, language: language), "⇧")
        case cutIdentifier:
            let map = localizedMap(en: "Cut Plain", es: "Cortar texto plano", zhHans: "剪切纯文本", zhHK: "剪下純文字")
            return (BobClipL10n.resolveLocalizedName(defaultName: "Cut Plain", localizedNames: map, language: language), "⇧")
        case pasteIdentifier:
            let map = localizedMap(en: "Paste Plain", es: "Pegar texto plano", zhHans: "粘贴纯文本", zhHK: "貼上純文字")
            return (BobClipL10n.resolveLocalizedName(defaultName: "Paste Plain", localizedNames: map, language: language), "⇧")
        case dictionaryIdentifier:
            let map = localizedMap(en: "Copy Definition", es: "Copiar definición", zhHans: "拷贝释义", zhHK: "拷貝釋義")
            return (BobClipL10n.resolveLocalizedName(defaultName: "Copy Definition", localizedNames: map, language: language), "⇧")
        case openLinkIdentifier:
            let map = localizedMap(en: "Copy Links", es: "Copiar enlaces", zhHans: "拷贝链接", zhHK: "拷貝連結")
            return (BobClipL10n.resolveLocalizedName(defaultName: "Copy Links", localizedNames: map, language: language), "⌥")
        default:
            return nil
        }
    }

    private static func localizedMap(en: String, es: String, zhHans: String, zhHK: String) -> [String: String] {
        [
            "en": en,
            "es": es,
            "zh-Hans": zhHans,
            "zh-Hant": zhHK,
            "zh-HK": zhHK
        ]
    }

    public static var copyPackage: ExtensionPackageSummary {
        let names = localizedMap(en: "Copy", es: "Copiar", zhHans: "拷贝", zhHK: "拷貝")
        let action = ActionDefinition(
            id: "\(copyIdentifier).action",
            extensionIdentifier: copyIdentifier,
            actionIdentifier: "copy",
            title: "Copy",
            localizedTitles: names,
            icon: .symbol(name: "doc.on.doc"),
            kind: .builtIn(.copy),
            requirements: [.keyword(.copy)],
            restorePasteboard: false,
            metadata: [
                ActionDefinition.isPrimaryMetadataKey: "true",
                ActionDefinition.shiftTitleMetadataKey: "Copy Plain",
                "aliasIdentifier": legacyCopyAliasIdentifier
            ]
        )
        return ExtensionPackageSummary(
            id: copyIdentifier,
            name: "Copy",
            localizedNames: names,
            description: "Copy the selected text to the clipboard (hold Shift for plain text).",
            version: "1.0",
            author: "BobClip",
            icon: .symbol(name: "doc.on.doc"),
            packageURL: URL(fileURLWithPath: "/builtin/\(copyIdentifier)"),
            isBuiltIn: true,
            actions: [action]
        )
    }

    public static var cutPackage: ExtensionPackageSummary {
        let names = localizedMap(en: "Cut", es: "Cortar", zhHans: "剪切", zhHK: "剪下")
        let action = ActionDefinition(
            id: "\(cutIdentifier).action",
            extensionIdentifier: cutIdentifier,
            actionIdentifier: "cut",
            title: "Cut",
            localizedTitles: names,
            icon: .symbol(name: "scissors"),
            kind: .builtIn(.cut),
            requirements: [.keyword(.cut)],
            restorePasteboard: false,
            metadata: [
                ActionDefinition.shiftTitleMetadataKey: "Cut Plain"
            ]
        )
        return ExtensionPackageSummary(
            id: cutIdentifier,
            name: "Cut",
            localizedNames: names,
            description: "Cut the selected text to the clipboard (hold Shift for plain text).",
            version: "1.0",
            author: "BobClip",
            icon: .symbol(name: "scissors"),
            packageURL: URL(fileURLWithPath: "/builtin/\(cutIdentifier)"),
            isBuiltIn: true,
            actions: [action]
        )
    }

    public static var pastePackage: ExtensionPackageSummary {
        let names = localizedMap(en: "Paste", es: "Pegar", zhHans: "粘贴", zhHK: "貼上")
        let action = ActionDefinition(
            id: "\(pasteIdentifier).action",
            extensionIdentifier: pasteIdentifier,
            actionIdentifier: "paste",
            title: "Paste",
            localizedTitles: names,
            icon: .symbol(name: "doc.on.clipboard"),
            kind: .builtIn(.paste),
            requirements: [.keyword(.paste)],
            restorePasteboard: true,
            isDynamic: true,
            metadata: [
                ActionDefinition.isPrimaryMetadataKey: "true",
                ActionDefinition.shiftTitleMetadataKey: "Paste Plain"
            ]
        )
        return ExtensionPackageSummary(
            id: pasteIdentifier,
            name: "Paste",
            localizedNames: names,
            description: "Paste the clipboard contents (hold Shift for plain text).",
            version: "1.0",
            author: "BobClip",
            icon: .symbol(name: "doc.on.clipboard"),
            packageURL: URL(fileURLWithPath: "/builtin/\(pasteIdentifier)"),
            isBuiltIn: true,
            actions: [action]
        )
    }

    public static var dictionaryPackage: ExtensionPackageSummary {
        let names = localizedMap(en: "Dictionary", es: "Diccionario", zhHans: "词典", zhHK: "詞典")
        let defaultIcon = IconSpecifier.defaultBuiltInIcon(forCanonical: dictionaryIdentifier) ?? .symbol(name: "character.book.closed")
        let action = ActionDefinition(
            id: "\(dictionaryIdentifier).action",
            extensionIdentifier: dictionaryIdentifier,
            actionIdentifier: "lookup",
            title: "Dictionary",
            localizedTitles: names,
            icon: defaultIcon,
            kind: .builtIn(.dictionary),
            requirements: [.keyword(.text)],
            restorePasteboard: true,
            isDynamic: true,
            metadata: [
                ActionDefinition.shiftTitleMetadataKey: "Copy Definition"
            ]
        )
        return ExtensionPackageSummary(
            id: dictionaryIdentifier,
            name: "Dictionary",
            localizedNames: names,
            description: "Look up the selected word or phrase in Dictionary (hold Shift to copy definition).",
            version: "1.0",
            author: "BobClip",
            icon: defaultIcon,
            packageURL: URL(fileURLWithPath: "/builtin/\(dictionaryIdentifier)"),
            isBuiltIn: true,
            actions: [action]
        )
    }

    public static var openLinkPackage: ExtensionPackageSummary {
        let names = localizedMap(en: "Open Link", es: "Abrir enlace", zhHans: "打开链接", zhHK: "開啟連結")
        let action = ActionDefinition(
            id: "\(openLinkIdentifier).action",
            extensionIdentifier: openLinkIdentifier,
            actionIdentifier: "openlink",
            title: "Open Link",
            localizedTitles: names,
            icon: .symbol(name: "link"),
            kind: .builtIn(.openURL),
            requirements: [],
            restorePasteboard: true,
            isDynamic: true,
            metadata: [
                ActionDefinition.optionTitleMetadataKey: "Copy Links"
            ]
        )
        return ExtensionPackageSummary(
            id: openLinkIdentifier,
            name: "Open Link",
            localizedNames: names,
            description: "Open detected URLs (hold Option to copy all unique URLs).",
            version: "1.0",
            author: "BobClip",
            icon: .symbol(name: "link"),
            packageURL: URL(fileURLWithPath: "/builtin/\(openLinkIdentifier)"),
            isBuiltIn: true,
            actions: [action]
        )
    }

    public static var revealFilePackage: ExtensionPackageSummary {
        let names = localizedMap(en: "Reveal File", es: "Mostrar archivo", zhHans: "显示文件", zhHK: "顯示檔案")
        let defaultIcon = IconSpecifier.defaultBuiltInIcon(forCanonical: revealFileIdentifier) ?? .symbol(name: "doc.viewfinder")
        let action = ActionDefinition(
            id: "\(revealFileIdentifier).action",
            extensionIdentifier: revealFileIdentifier,
            actionIdentifier: "revealfile",
            title: "Reveal File",
            localizedTitles: names,
            icon: defaultIcon,
            kind: .builtIn(.revealFile),
            requirements: [.keyword(.path)],
            restorePasteboard: true,
            isDynamic: true
        )
        return ExtensionPackageSummary(
            id: revealFileIdentifier,
            name: "Reveal File",
            localizedNames: names,
            description: "Reveal the first detected file or folder path in Finder.",
            version: "1.0",
            author: "BobClip",
            icon: defaultIcon,
            packageURL: URL(fileURLWithPath: "/builtin/\(revealFileIdentifier)"),
            isBuiltIn: true,
            actions: [action]
        )
    }

    public static var searchPackage: ExtensionPackageSummary {
        let names = localizedMap(en: "Search", es: "Buscar", zhHans: "搜索", zhHK: "搜尋")
        let engineValues = searchEnginePresets.map(\.id) + ["custom"]
        var labels: [String: String] = ["custom": "Custom URL"]
        for preset in searchEnginePresets {
            labels[preset.id] = preset.label
        }

        let options = [
            ExtensionOptionDefinition(
                id: "engine",
                label: "Search Engine",
                type: .multiple,
                defaultValue: .string("google"),
                values: engineValues,
                valueLabels: labels
            ),
            ExtensionOptionDefinition(
                id: "customUrl",
                label: "Custom URL Template",
                description: "URL template using *** for the search query.",
                type: .string,
                defaultValue: .string("https://www.google.com/search?q=***"),
                dependsOn: [.optionEquals(optionId: "engine", value: "custom", negated: false)]
            )
        ]

        let action = ActionDefinition(
            id: "\(searchIdentifier).action",
            extensionIdentifier: searchIdentifier,
            actionIdentifier: "search",
            title: "Search",
            localizedTitles: names,
            icon: .symbol(name: "magnifyingglass"),
            kind: .builtIn(.search),
            requirements: [.keyword(.text)],
            restorePasteboard: true,
            allowMultipleInstances: true
        )

        return ExtensionPackageSummary(
            id: searchIdentifier,
            name: "Search",
            localizedNames: names,
            description: "Search the web using Google, DuckDuckGo, Kagi, Brave, or a custom URL template.",
            version: "1.0",
            author: "BobClip",
            icon: .symbol(name: "magnifyingglass"),
            packageURL: URL(fileURLWithPath: "/builtin/\(searchIdentifier)"),
            isBuiltIn: true,
            options: options,
            actions: [action]
        )
    }

    public static var spellingPackage: ExtensionPackageSummary {
        let names = localizedMap(en: "Spelling", es: "Ortografía", zhHans: "拼写", zhHK: "拼字")
        let options = [
            ExtensionOptionDefinition(
                id: "language1",
                label: "Primary Language",
                description: "Language code (e.g. en, fr, de) or empty for system default.",
                type: .string,
                defaultValue: .string("")
            ),
            ExtensionOptionDefinition(
                id: "language2",
                label: "Secondary Language",
                description: "Optional second language code for dual-language spellchecking.",
                type: .string,
                defaultValue: .string("")
            )
        ]

        let action = ActionDefinition(
            id: "\(spellingIdentifier).action",
            extensionIdentifier: spellingIdentifier,
            actionIdentifier: "spelling",
            title: "Spelling",
            localizedTitles: names,
            icon: .symbol(name: "textformat.abc.dottedunderline"),
            kind: .custom(name: "spelling"),
            requirements: [.keyword(.text), .keyword(.paste)],
            entitlements: [.dynamic],
            restorePasteboard: true,
            isDynamic: true
        )

        return ExtensionPackageSummary(
            id: spellingIdentifier,
            name: "Spelling",
            localizedNames: names,
            description: "Check spelling and replace misspelled words while preserving surrounding whitespace.",
            version: "1.0",
            author: "BobClip",
            icon: .symbol(name: "textformat.abc.dottedunderline"),
            packageURL: URL(fileURLWithPath: "/builtin/\(spellingIdentifier)"),
            isBuiltIn: true,
            entitlements: [.dynamic],
            options: options,
            actions: [action]
        )
    }

    // MARK: - Dynamic Availability & Submenu Resolution

    /// Evaluates dynamic availability and produces contextual actions for a built-in extension.
    public static func resolveDynamicActions(
        for extensionIdentifier: String,
        context: SelectionContext,
        options: [String: OptionValueModel] = [:],
        services: RuntimeSystemServices = RuntimeSystemServices()
    ) async -> [ActionDefinition] {
        switch extensionIdentifier {
        case cutIdentifier:
            guard context.canCut, context.hasVisibleText else {
                return []
            }
            return cutPackage.actions

        case pasteIdentifier:
            guard context.canPaste else {
                return []
            }
            if let pasteboard = services.pasteboard {
                guard await pasteboard.hasVisibleText() else {
                    return []
                }
            }
            return pastePackage.actions

        case dictionaryIdentifier:
            guard context.hasVisibleText,
                  let term = cleanedDictionaryTerm(from: context.text),
                  services.dictionaryLookup.hasDefinition(for: term) else {
                return []
            }
            return dictionaryPackage.actions

        case openLinkIdentifier:
            guard context.hasVisibleText else { return [] }
            let urls = deduplicatedOpenLinks(from: context.extracted)
            guard !urls.isEmpty else { return [] }
            return openLinkPackage.actions

        case revealFileIdentifier:
            guard context.hasVisibleText else { return [] }
            let existing = existingFilesystemPaths(from: context.extracted, fileRevealer: services.fileRevealer)
            guard !existing.isEmpty else { return [] }
            return revealFilePackage.actions

        case spellingIdentifier:
            guard context.hasVisibleText, context.canPaste else { return [] }
            let items = await spellingSuggestions(for: context, options: options, services: services)
            guard !items.isEmpty else { return [] }
            var submenuAction = spellingPackage.actions[0]
            if let encoded = try? JSONEncoder().encode(items),
               let json = String(data: encoded, encoding: .utf8) {
                submenuAction.kind = .custom(name: "submenu")
                submenuAction.metadata[ActionDefinition.submenuJSONMetadataKey] = json
            }
            return [submenuAction]

        default:
            guard context.hasVisibleText else { return [] }
            guard let pkg = package(forIdentifier: extensionIdentifier) else { return [] }
            return pkg.actions.filter { action in
                action.requirements.allSatisfy { $0.isSatisfied(by: context, optionValues: options) }
            }
        }
    }

    /// Expands tilde paths from `extracted.paths` and returns unique paths that actually exist on disk.
    public static func existingFilesystemPaths(
        from extracted: ExtractedData,
        fileRevealer: any FileRevealing = MacOSFileRevealer()
    ) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        for raw in extracted.paths where !raw.isEmpty {
            let expanded = NSString(string: raw).expandingTildeInPath
            guard !expanded.isEmpty, seen.insert(expanded).inserted else { continue }
            if fileRevealer.fileExists(atPath: expanded) {
                result.append(expanded)
            }
        }
        return result
    }

    /// Computes clean-room Dictionary lookup term (trimming whitespace and Unicode punctuation, max 400 chars).
    public static func cleanedDictionaryTerm(from text: String) -> String? {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let cleaned = text.trimmingCharacters(in: trimSet)
        guard !cleaned.isEmpty, cleaned.count <= maxDictionaryLength else {
            return nil
        }
        return cleaned
    }

    /// Selects `urls` over `nonHttpUrls` and deduplicates preserving first-seen order.
    public static func deduplicatedOpenLinks(from extracted: ExtractedData) -> [URL] {
        let source = !extracted.urls.isEmpty ? extracted.urls : extracted.nonHttpUrls
        var seen: Set<String> = []
        var unique: [URL] = []
        unique.reserveCapacity(source.count)
        for url in source {
            if seen.insert(url.absoluteString).inserted {
                unique.append(url)
            }
        }
        return unique
    }

    /// Resolves Search URL template from `options` (`engine` preset or custom `***` URL template).
    public static func resolveSearchTemplate(options: [String: OptionValueModel]) -> String {
        if let customTemplate = options["customUrl"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customTemplate.isEmpty {
            let engineChoice = options["engine"]?.stringValue?.lowercased()
            if engineChoice == "custom" || engineChoice == nil {
                return customTemplate
            }
        }
        if let urlOpt = options["url"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           urlOpt.contains("***")
            || urlOpt.lowercased().contains("{bobclip text}")
            || urlOpt.lowercased().contains("{popclip text}") {
            return urlOpt
        }
        if let engineRaw = options["engine"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !engineRaw.isEmpty {
            if engineRaw.contains("***")
                || engineRaw.lowercased().contains("{bobclip text}")
                || engineRaw.lowercased().contains("{popclip text}") {
                return engineRaw
            }
            let normalized = engineRaw.lowercased()
                .replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: "_", with: "")
            if let preset = searchEnginePresets.first(where: { $0.id == normalized }) {
                return preset.urlTemplate
            }
        }
        return "https://www.google.com/search?q=***"
    }

    /// Computes Spelling submenu suggestions (`NSSpellChecker` / injected `SpellChecking`) for 1 or 2 languages.
    public static func spellingSuggestions(
        for context: SelectionContext,
        options: [String: OptionValueModel] = [:],
        services: RuntimeSystemServices = RuntimeSystemServices()
    ) async -> [ActionDefinition] {
        let trimmed = context.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minSpellingLength, trimmed.count <= maxSpellingLength else {
            return []
        }
        guard !context.extracted.isUrl,
              context.extracted.urls.isEmpty,
              context.extracted.nonHttpUrls.isEmpty,
              context.extracted.emails.isEmpty else {
            return []
        }
        guard !trimmed.contains("_"), !trimmed.contains(":") else {
            return []
        }
        // Exclude camelCase identifiers (lowercase letter immediately followed by uppercase letter)
        if trimmed.range(of: #"\p{Ll}\p{Lu}"#, options: .regularExpression) != nil {
            return []
        }

        let activeLanguages = await resolveSpellingLanguages(options: options, spellChecker: services.spellChecker)
        guard !activeLanguages.isEmpty else { return [] }

        var resultsByLanguage: [(language: String, result: SpellCheckResult)] = []
        for lang in activeLanguages {
            guard let issue = await services.spellChecker.checkFirstMisspelling(in: context.text, language: lang) else {
                // Valid in at least one active language -> do not flag as misspelled
                return []
            }
            resultsByLanguage.append((language: lang, result: issue))
        }

        let withGuesses = resultsByLanguage.filter { !$0.result.guesses.isEmpty }
        guard !withGuesses.isEmpty else {
            return []
        }

        let dualLanguageMode = activeLanguages.count >= 2
        var items: [ActionDefinition] = []

        for (groupIndex, group) in withGuesses.enumerated() {
            if dualLanguageMode {
                if groupIndex > 0 {
                    items.append(ActionDefinition(
                        id: "\(spellingIdentifier).sep.\(groupIndex)",
                        extensionIdentifier: spellingIdentifier,
                        actionIdentifier: "separator-\(groupIndex)",
                        title: "",
                        kind: .custom(name: "separator"),
                        metadata: ["itemKind": "separator"]
                    ))
                }
                let langDisplayName = services.spellChecker.localizedLanguageName(for: group.language)
                items.append(ActionDefinition(
                    id: "\(spellingIdentifier).header.\(group.language)",
                    extensionIdentifier: spellingIdentifier,
                    actionIdentifier: "header-\(group.language)",
                    title: langDisplayName,
                    kind: .custom(name: "heading"),
                    metadata: [
                        ActionDefinition.headerTextMetadataKey: langDisplayName,
                        ActionDefinition.languageCodeMetadataKey: group.language
                    ]
                ))
            }

            let cappedGuesses = Array(group.result.guesses.prefix(maxSpellingGuessesPerLanguage))
            for (guessIndex, guess) in cappedGuesses.enumerated() {
                items.append(ActionDefinition(
                    id: "\(spellingIdentifier).replace.\(group.language).\(guessIndex)",
                    extensionIdentifier: spellingIdentifier,
                    actionIdentifier: "replace-\(group.language)-\(guessIndex)",
                    title: guess,
                    kind: .custom(name: "spellingReplace"),
                    restorePasteboard: true,
                    metadata: [
                        ActionDefinition.replacementTextMetadataKey: guess,
                        ActionDefinition.targetWordRangeLocationKey: String(group.result.location),
                        ActionDefinition.targetWordRangeLengthKey: String(group.result.length),
                        ActionDefinition.languageCodeMetadataKey: group.language,
                        ActionDefinition.showAsTextMetadataKey: "true"
                    ]
                ))
            }
        }

        return items
    }

    private static func resolveSpellingLanguages(
        options: [String: OptionValueModel],
        spellChecker: any SpellChecking
    ) async -> [String] {
        var langs: [String] = []
        if let arr = options["languages"], case .stringArray(let list) = arr {
            for code in list {
                let clean = code.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty && !langs.contains(clean) {
                    langs.append(clean)
                }
            }
        }
        if let l1 = options["language1"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !l1.isEmpty, l1.lowercased() != "auto" {
            if !langs.contains(l1) { langs.append(l1) }
        }
        if let l2 = options["language2"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !l2.isEmpty, l2.lowercased() != "none", l2.lowercased() != "off" {
            if !langs.contains(l2) { langs.append(l2) }
        }
        if langs.isEmpty {
            let preferred = await spellChecker.preferredLanguages()
            if let first = preferred.first, !first.isEmpty {
                langs.append(first)
            } else {
                langs.append("en")
            }
        }
        return Array(langs.prefix(2))
    }

    // MARK: - Execution

    public static func execute(
        builtInKind: BuiltInActionKind?,
        action: ActionDefinition,
        context: SelectionContext,
        options: [String: OptionValueModel],
        host: any ActionHostProviding,
        services: RuntimeSystemServices,
        cancellation: CancellationToken
    ) async throws -> ActionExecutionResult {
        try cancellation.throwIfCancelled()

        // Dispatch spelling replacement actions
        if case .custom(let name) = action.kind, name == "spellingReplace" {
            return try await executeSpellingReplacement(action: action, context: context, host: host)
        }

        // Dispatch Copy alias or Extension ID overrides
        if isCopyIdentifier(action.extensionIdentifier) || builtInKind == .copy {
            let plain = context.environment.modifiers.contains(.shift)
            if let richHost = host as? any RichPasteboardActionHost {
                try await richHost.copyRichText(
                    context.text,
                    html: plain ? nil : context.html,
                    rtfData: plain ? nil : context.rtfData,
                    plainTextOnly: plain
                )
            } else {
                try await host.copyText(context.text)
            }
            let msg = plain ? "Copied Plain" : "Copied"
            await host.showFeedback(.successTick(message: msg))
            return ActionExecutionResult(
                succeeded: true,
                outputText: context.text,
                feedback: .successTick(message: msg),
                shouldDismissPopup: true,
                shouldRestorePasteboard: false
            )
        }

        if action.extensionIdentifier == cutIdentifier || builtInKind == .cut {
            let plain = context.environment.modifiers.contains(.shift)
            let initialChangeCount: Int?
            if plain, let pasteboard = services.pasteboard {
                initialChangeCount = await pasteboard.changeCount()
            } else {
                initialChangeCount = nil
            }

            try await host.performKeyCombo(KeyComboSpec(keyCode: 7, key: "x", modifiers: .command))

            if plain {
                var cutText = context.text
                if let pasteboard = services.pasteboard, let startCount = initialChangeCount {
                    // Wait briefly for the target app to write the cut payload before stripping formatting
                    let deadline = ContinuousClock.now + .milliseconds(300)
                    while ContinuousClock.now < deadline {
                        try cancellation.throwIfCancelled()
                        let currentCount = await pasteboard.changeCount()
                        if currentCount != startCount {
                            break
                        }
                        try? await Task.sleep(nanoseconds: 15_000_000)
                    }
                    if let pbText = await pasteboard.readText(), !pbText.isEmpty {
                        cutText = pbText
                    }
                }
                try await host.copyText(cutText)
            }

            let msg = plain ? "Cut Plain" : "Cut"
            await host.showFeedback(.successTick(message: msg))
            return ActionExecutionResult(
                succeeded: true,
                outputText: context.text,
                feedback: .successTick(message: msg),
                shouldDismissPopup: true,
                shouldRestorePasteboard: false
            )
        }

        if action.extensionIdentifier == pasteIdentifier || builtInKind == .paste || builtInKind == .pastePlain {
            let plain = (builtInKind == .pastePlain) || context.environment.modifiers.contains(.shift)
            if plain {
                if let pasteboard = services.pasteboard, let clipText = await pasteboard.readText() {
                    try await host.pasteText(clipText, plainTextOnly: true)
                } else {
                    try await host.performKeyCombo(KeyComboSpec(keyCode: 9, key: "v", modifiers: [.command, .option, .shift]))
                }
            } else {
                // Preserve existing rich formatting / HTML / RTF / images already on the pasteboard
                try await host.performKeyCombo(KeyComboSpec(keyCode: 9, key: "v", modifiers: .command))
            }
            let msg = plain ? "Pasted Plain" : "Pasted"
            await host.showFeedback(.successTick(message: msg))
            return ActionExecutionResult(
                succeeded: true,
                feedback: .successTick(message: msg),
                shouldDismissPopup: true,
                shouldRestorePasteboard: true
            )
        }

        if action.extensionIdentifier == dictionaryIdentifier || builtInKind == .dictionary {
            guard let term = cleanedDictionaryTerm(from: context.text) else {
                await host.showFeedback(.failureCross(message: "No dictionary term"))
                return ActionExecutionResult(
                    succeeded: false,
                    feedback: .failureCross(message: "No dictionary term"),
                    errorMessage: "Selection is not a valid dictionary lookup term."
                )
            }
            let shiftHeld = context.environment.modifiers.contains(.shift)
            if shiftHeld {
                guard let definition = services.dictionaryLookup.definition(for: term), !definition.isEmpty else {
                    await host.showFeedback(.failureCross(message: "No definition found"))
                    return ActionExecutionResult(
                        succeeded: false,
                        feedback: .failureCross(message: "No definition found"),
                        errorMessage: "No dictionary definition available for '\(term)'."
                    )
                }
                try await host.copyText(definition)
                await host.showFeedback(.successTick(message: "Copied Definition"))
                return ActionExecutionResult(
                    succeeded: true,
                    outputText: definition,
                    feedback: .successTick(message: "Copied Definition"),
                    shouldDismissPopup: true,
                    shouldRestorePasteboard: false
                )
            }

            guard services.dictionaryLookup.hasDefinition(for: term) else {
                await host.showFeedback(.failureCross(message: "No definition found"))
                return ActionExecutionResult(
                    succeeded: false,
                    feedback: .failureCross(message: "No definition found"),
                    errorMessage: "No dictionary definition available for '\(term)'."
                )
            }
            let encoded = term.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? term
            guard let dictURL = URL(string: "dict:///\(encoded)") else {
                throw ActionExecutionError.invalidURL("dict:///\(encoded)")
            }
            try await host.openURL(dictURL, bundleIdentifier: nil, inBackground: false)
            return ActionExecutionResult(
                succeeded: true,
                outputText: dictURL.absoluteString,
                feedback: .none,
                shouldDismissPopup: true,
                shouldRestorePasteboard: true
            )
        }

        if action.extensionIdentifier == openLinkIdentifier || builtInKind == .openURL {
            let uniqueURLs = deduplicatedOpenLinks(from: context.extracted)
            guard !uniqueURLs.isEmpty else {
                await host.showFeedback(.failureCross(message: "No URL found"))
                return ActionExecutionResult(
                    succeeded: false,
                    feedback: .failureCross(message: "No URL found"),
                    errorMessage: "No URLs detected in selection."
                )
            }

            if context.environment.modifiers.contains(.option) {
                let joined = uniqueURLs.map(\.absoluteString).joined(separator: "\n")
                try await host.copyText(joined)
                await host.showFeedback(.successTick(message: "Copied \(uniqueURLs.count) URL(s)"))
                return ActionExecutionResult(
                    succeeded: true,
                    outputText: joined,
                    feedback: .successTick(message: "Copied \(uniqueURLs.count) URL(s)"),
                    shouldDismissPopup: true,
                    shouldRestorePasteboard: false
                )
            }

            for url in uniqueURLs.prefix(maxOpenLinkCount) {
                try cancellation.throwIfCancelled()
                try await host.openURL(url, bundleIdentifier: nil, inBackground: false)
            }
            return ActionExecutionResult(
                succeeded: true,
                outputText: uniqueURLs.prefix(maxOpenLinkCount).map(\.absoluteString).joined(separator: "\n"),
                feedback: .none,
                shouldDismissPopup: true,
                shouldRestorePasteboard: true
            )
        }

        if action.extensionIdentifier == revealFileIdentifier || builtInKind == .revealFile {
            let existingFirst = existingFilesystemPaths(from: context.extracted, fileRevealer: services.fileRevealer).first
            let fallbackFirst = context.extracted.paths.first.map { NSString(string: $0).expandingTildeInPath }
            guard let expanded = existingFirst ?? fallbackFirst, !expanded.isEmpty else {
                await host.showFeedback(.failureCross(message: "No file path found"))
                return ActionExecutionResult(
                    succeeded: false,
                    feedback: .failureCross(message: "No file path found"),
                    errorMessage: "No file path detected in selection."
                )
            }
            let fileURL = URL(fileURLWithPath: expanded)
            try await services.fileRevealer.revealFile(at: fileURL)
            await host.showFeedback(.successTick(message: nil))
            return ActionExecutionResult(
                succeeded: true,
                outputText: expanded,
                feedback: .successTick(message: nil),
                shouldDismissPopup: true,
                shouldRestorePasteboard: true
            )
        }

        if action.extensionIdentifier == searchIdentifier || builtInKind == .search {
            let template = resolveSearchTemplate(options: options)
            let url = try URLTemplateRenderer.renderURL(
                template: template,
                context: context,
                options: options,
                cleanQuery: true,
                spacesAsPlus: false
            )
            try await host.openURL(url, bundleIdentifier: nil, inBackground: false)
            return ActionExecutionResult(
                succeeded: true,
                outputText: url.absoluteString,
                feedback: .none,
                shouldDismissPopup: true,
                shouldRestorePasteboard: true
            )
        }

        if builtInKind == .composeEmail {
            let email = context.extracted.emails.first ?? context.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let encoded = email.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? email
            guard let mailto = URL(string: "mailto:\(encoded)") else {
                throw ActionExecutionError.invalidURL("mailto:\(encoded)")
            }
            try await host.openURL(mailto, bundleIdentifier: nil, inBackground: false)
            return ActionExecutionResult(succeeded: true, outputText: mailto.absoluteString)
        }

        if action.extensionIdentifier == spellingIdentifier {
            // If Spelling top-level is triggered directly, compute first replacement or return submenu metadata
            let items = await spellingSuggestions(for: context, options: options, services: services)
            guard let firstGuess = items.first(where: { !$0.isSeparator && !$0.isHeading }) else {
                await host.showFeedback(.successTick(message: "No Spelling Issues"))
                return ActionExecutionResult(
                    succeeded: true,
                    feedback: .successTick(message: "No Spelling Issues"),
                    shouldDismissPopup: true,
                    shouldRestorePasteboard: true
                )
            }
            return try await executeSpellingReplacement(action: firstGuess, context: context, host: host)
        }

        return ActionExecutionResult(succeeded: false, errorMessage: "Unsupported built-in action.")
    }

    private static func executeSpellingReplacement(
        action: ActionDefinition,
        context: SelectionContext,
        host: any ActionHostProviding
    ) async throws -> ActionExecutionResult {
        guard let replacement = action.metadata[ActionDefinition.replacementTextMetadataKey] else {
            return ActionExecutionResult(succeeded: false, errorMessage: "Missing spelling replacement text.")
        }

        let updatedText: String
        if let locStr = action.metadata[ActionDefinition.targetWordRangeLocationKey],
           let lenStr = action.metadata[ActionDefinition.targetWordRangeLengthKey],
           let location = Int(locStr),
           let length = Int(lenStr) {
            let nsString = context.text as NSString
            let range = NSRange(location: location, length: length)
            if location >= 0 && NSMaxRange(range) <= nsString.length {
                updatedText = nsString.replacingCharacters(in: range, with: replacement)
            } else {
                updatedText = preserveOuterWhitespace(original: context.text, replacement: replacement)
            }
        } else {
            updatedText = preserveOuterWhitespace(original: context.text, replacement: replacement)
        }

        try await host.pasteText(updatedText, plainTextOnly: true)
        await host.showFeedback(.successTick(message: nil))
        return ActionExecutionResult(
            succeeded: true,
            outputText: updatedText,
            feedback: .successTick(message: nil),
            shouldDismissPopup: true,
            shouldRestorePasteboard: true
        )
    }

    private static func preserveOuterWhitespace(original: String, replacement: String) -> String {
        let leading = original.prefix(while: { $0.isWhitespace || $0.isNewline })
        let trailingReversed = original.reversed().prefix(while: { $0.isWhitespace || $0.isNewline })
        let trailing = String(trailingReversed.reversed())
        return String(leading) + replacement + trailing
    }
}

/// Optional protocol extension on `ActionHostProviding` allowing rich HTML/RTF clipboard preservation
/// when `Shift` plain-text override is not active.
public protocol RichPasteboardActionHost: ActionHostProviding {
    func copyRichText(_ text: String, html: String?, rtfData: Data?, plainTextOnly: Bool) async throws
}
