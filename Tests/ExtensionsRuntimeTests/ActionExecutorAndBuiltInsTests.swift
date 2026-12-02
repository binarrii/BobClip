import BobClipCore
import XCTest
@testable import ExtensionsRuntime

final class ActionExecutorAndBuiltInsTests: XCTestCase {
    func testBeforeAndAfterHooksAcrossActionKinds() async throws {
        let host = MockActionHost()
        let servicePerformer = MockServicePerformer()
        let executor = ActionExecutor(systemServices: RuntimeSystemServices(servicePerformer: servicePerformer))

        // 1. URL with clean query + spaces as plus
        let urlAction = ActionDefinition(
            id: "ext.url",
            extensionIdentifier: "ext",
            actionIdentifier: "url",
            title: "Search",
            kind: .url(URLActionSpec(urlTemplate: "https://example.com/?q=***")),
            metadata: [
                ActionDefinition.cleanQueryMetadataKey: "true",
                ActionDefinition.spacesAsPlusMetadataKey: "true"
            ]
        )
        let urlRes = try await executor.execute(
            action: urlAction,
            context: SelectionContext(text: "  hello\n   world!  "),
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertTrue(urlRes.succeeded)
        XCTAssertEqual(host.openedURLs.first?.url.absoluteString, "https://example.com/?q=hello+world%21")

        // 2. Shell script with before: copy and after: preview-result
        host.mockScriptRunner.setShellScriptResult(ScriptRunResult(exitCode: 0, standardOutput: "https://preview.example.com"))
        let shellAction = ActionDefinition(
            id: "ext.sh",
            extensionIdentifier: "ext",
            actionIdentifier: "sh",
            title: "Shell Preview",
            kind: .shellScript(ShellScriptSpec(script: "echo \"$POPCLIP_TEXT\"", interpreter: "/bin/zsh", shellMode: .nonlogin)),
            beforeHook: .copy,
            afterHook: .previewResult,
            entitlements: [.script]
        )
        let shRes = try await executor.execute(
            action: shellAction,
            context: SelectionContext(text: "hello shell"),
            options: ["apiMode": .string("fast")],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertTrue(shRes.succeeded)
        XCTAssertEqual(host.copiedTexts.first, "hello shell")
        XCTAssertEqual(host.mockScriptRunner.shellScriptCalls.first?.environment["POPCLIP_OPTION_APIMODE"], "fast")
        if case .previewResult(let text, _, let overlayActions) = shRes.feedback {
            XCTAssertEqual(text, "https://preview.example.com")
            XCTAssertTrue(overlayActions.contains(where: { if case .openURL = $0 { return true }; return false }))
        } else {
            XCTFail("Expected previewResult feedback")
        }

        // 3. Service + after: bobclip-appear / legacy appear alias
        let svcAction = ActionDefinition(
            id: "ext.svc",
            extensionIdentifier: "ext",
            actionIdentifier: "svc",
            title: "Run Svc",
            kind: .service(ServiceActionSpec(serviceName: "Summarize")),
            afterHook: .appearPopup
        )
        let svcRes = try await executor.execute(
            action: svcAction,
            context: SelectionContext(text: "paragraph"),
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertTrue(svcRes.succeeded)
        XCTAssertFalse(svcRes.shouldDismissPopup)
        XCTAssertEqual(svcRes.feedback, .openPopup)
        XCTAssertEqual(servicePerformer.calls.first?.name, "Summarize")

        // 4. Cancellation check
        let token = CancellationToken()
        token.cancel()
        do {
            _ = try await executor.execute(
                action: urlAction,
                context: SelectionContext(text: "abc"),
                options: [:],
                host: host,
                cancellation: token
            )
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        }
    }

    func testBuiltInCopyCutAndPaste() async throws {
        let host = MockActionHost()
        let pasteboard = MockPasteboardController(initialText: "from-clipboard")
        let executor = ActionExecutor(systemServices: RuntimeSystemServices(pasteboard: pasteboard))

        // Copy (including legacy alias)
        XCTAssertNotNil(BuiltInExtensionsCatalog.package(forIdentifier: BuiltInExtensionsCatalog.legacyCopyAliasIdentifier))
        let copyAction = try XCTUnwrap(BuiltInExtensionsCatalog.copyPackage.actions.first)
        XCTAssertFalse(copyAction.showAsText)
        XCTAssertTrue(copyAction.isPrimary)
        XCTAssertEqual(
            BuiltInExtensionsCatalog.localizedAlternateTitle(for: copyAction, language: .simplifiedChinese)?.title,
            "拷贝纯文本"
        )

        let richContext = SelectionContext(
            text: "Rich Text",
            html: "<b>Rich Text</b>",
            environment: EnvironmentContext(modifiers: []),
            canCopy: true,
            hasFormatting: true
        )
        let richCopyResult = try await executor.execute(
            action: copyAction,
            context: richContext,
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertTrue(richCopyResult.succeeded)
        XCTAssertFalse(richCopyResult.shouldRestorePasteboard)
        XCTAssertEqual(host.richCopyCalls.last?.plainTextOnly, false)
        XCTAssertEqual(host.richCopyCalls.last?.html, "<b>Rich Text</b>")

        // Shift = Plain copy
        var plainContext = richContext
        plainContext.environment.modifiers = [.shift]
        _ = try await executor.execute(
            action: copyAction,
            context: plainContext,
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertEqual(host.richCopyCalls.last?.plainTextOnly, true)
        XCTAssertNil(host.richCopyCalls.last?.html)

        // Cut (with Shift = waits for pasteboard write from Cmd+X before writing plain text)
        host.setKeyComboHandler { combo in
            if combo.key == "x" && combo.modifiers.contains(.command) {
                try? await Task.sleep(nanoseconds: 30_000_000)
                await pasteboard.writeText("app-cut-text", plainTextOnly: false)
            }
        }
        let cutAction = try XCTUnwrap(BuiltInExtensionsCatalog.cutPackage.actions.first)
        XCTAssertFalse(cutAction.showAsText)
        let cutResult = try await executor.execute(
            action: cutAction,
            context: plainContext,
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertTrue(cutResult.succeeded)
        XCTAssertFalse(cutResult.shouldRestorePasteboard)
        XCTAssertEqual(host.keyCombos.last?.key, "x")
        XCTAssertEqual(host.keyCombos.last?.modifiers, .command)
        XCTAssertEqual(host.copiedTexts.last, "app-cut-text")

        // Paste (normal preserves rich pasteboard via Cmd+V; Shift = plain text via pasteText)
        await pasteboard.writeText("from-clipboard", plainTextOnly: false)
        let pasteAction = try XCTUnwrap(BuiltInExtensionsCatalog.pastePackage.actions.first)
        XCTAssertFalse(pasteAction.showAsText)
        XCTAssertTrue(pasteAction.isPrimary)
        _ = try await executor.execute(
            action: pasteAction,
            context: SelectionContext(text: "old", canPaste: true),
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertEqual(host.keyCombos.last?.key, "v")
        XCTAssertEqual(host.keyCombos.last?.modifiers, .command)
        XCTAssertTrue(host.pastedCalls.isEmpty)

        _ = try await executor.execute(
            action: pasteAction,
            context: SelectionContext(text: "old", environment: EnvironmentContext(modifiers: [.shift]), canPaste: true),
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertEqual(host.pastedCalls.last?.text, "from-clipboard")
        XCTAssertEqual(host.pastedCalls.last?.plainTextOnly, true)
    }

    func testBuiltInDictionaryOpenLinkRevealFileAndSearch() async throws {
        let host = MockActionHost()
        let dictMock = MockDictionaryLookup(["ephemeral": "Lasting for a very short time."])
        let fileRevealer = MockFileRevealer()
        let services = RuntimeSystemServices(dictionaryLookup: dictMock, fileRevealer: fileRevealer)
        let executor = ActionExecutor(systemServices: services)

        // Dictionary: trims whitespace & Unicode punctuation, max 400 chars
        let dictAvailable = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.dictionaryIdentifier,
            context: SelectionContext(text: "  «ephemeral!»  "),
            services: services
        )
        XCTAssertEqual(dictAvailable.count, 1)

        let dictUnavailable = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.dictionaryIdentifier,
            context: SelectionContext(text: String(repeating: "a", count: 401)),
            services: services
        )
        XCTAssertTrue(dictUnavailable.isEmpty)

        let dictAction = try XCTUnwrap(dictAvailable.first)
        let dictOpen = try await executor.execute(
            action: dictAction,
            context: SelectionContext(text: "  “ephemeral,” "),
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertTrue(dictOpen.succeeded)
        XCTAssertEqual(host.openedURLs.last?.url.absoluteString, "dict:///ephemeral")

        // Shift = copies definition
        let dictCopy = try await executor.execute(
            action: dictAction,
            context: SelectionContext(text: "ephemeral", environment: EnvironmentContext(modifiers: [.shift])),
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertEqual(dictCopy.outputText, "Lasting for a very short time.")
        XCTAssertFalse(dictCopy.shouldRestorePasteboard)
        XCTAssertEqual(host.copiedTexts.last, "Lasting for a very short time.")

        // Open Link: prefers urls over nonHttpUrls, deduplicates, caps click at 25, Option copies ALL
        let openLinkAction = try XCTUnwrap(BuiltInExtensionsCatalog.openLinkPackage.actions.first)
        let thirtyURLs = (1...30).compactMap { URL(string: "https://example.com/\($0)") }
        let duplicated = [thirtyURLs[0], thirtyURLs[1], thirtyURLs[0]] + thirtyURLs.dropFirst(2)
        let nonHttp = [URL(string: "mailto:dev@example.com")!]

        host.clearOpenedURLs()
        let linkCtx = SelectionContext(
            text: "many urls",
            extracted: ExtractedData(urls: duplicated, nonHttpUrls: nonHttp)
        )
        _ = try await executor.execute(action: openLinkAction, context: linkCtx, options: [:], host: host, cancellation: .neverCancelled)
        XCTAssertEqual(host.openedURLs.count, 25)
        XCTAssertEqual(host.openedURLs.last?.url.absoluteString, "https://example.com/25")

        // Option copies ALL 30 unique URLs newline-joined
        var optLinkCtx = linkCtx
        optLinkCtx.environment.modifiers = [.option]
        let copyLinksRes = try await executor.execute(action: openLinkAction, context: optLinkCtx, options: [:], host: host, cancellation: .neverCancelled)
        XCTAssertFalse(copyLinksRes.shouldRestorePasteboard)
        XCTAssertEqual(host.copiedTexts.last?.components(separatedBy: "\n").count, 30)

        // Falls back to nonHttpUrls when urls is empty
        host.clearOpenedURLs()
        let nonHttpCtx = SelectionContext(text: "mailto:dev@example.com", extracted: ExtractedData(urls: [], nonHttpUrls: nonHttp))
        _ = try await executor.execute(action: openLinkAction, context: nonHttpCtx, options: [:], host: host, cancellation: .neverCancelled)
        XCTAssertEqual(host.openedURLs.first?.url.absoluteString, "mailto:dev@example.com")

        // Reveal File
        let revealAction = try XCTUnwrap(BuiltInExtensionsCatalog.revealFilePackage.actions.first)
        let revealRes = try await executor.execute(
            action: revealAction,
            context: SelectionContext(text: "/tmp/demo.txt", extracted: ExtractedData(paths: ["/tmp/demo.txt"])),
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertTrue(revealRes.succeeded)
        XCTAssertEqual(fileRevealer.revealedURLs.first?.path, "/tmp/demo.txt")

        // Search: all 12 preset engines + custom URL template
        XCTAssertEqual(BuiltInExtensionsCatalog.searchEnginePresets.count, 12)
        let searchAction = try XCTUnwrap(BuiltInExtensionsCatalog.searchPackage.actions.first)

        // Default is Google
        _ = try await executor.execute(
            action: searchAction,
            context: SelectionContext(text: "swift concurrency"),
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertEqual(host.openedURLs.last?.url.absoluteString, "https://www.google.com/search?q=swift%20concurrency")

        // DuckDuckGo preset
        _ = try await executor.execute(
            action: searchAction,
            context: SelectionContext(text: "kagi"),
            options: ["engine": .string("duckduckgo")],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertEqual(host.openedURLs.last?.url.absoluteString, "https://duckduckgo.com/?q=kagi")

        // Custom *** template
        _ = try await executor.execute(
            action: searchAction,
            context: SelectionContext(text: "bobclip"),
            options: ["engine": .string("custom"), "customUrl": .string("https://search.internal/?term=***")],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertEqual(host.openedURLs.last?.url.absoluteString, "https://search.internal/?term=bobclip")
    }

    func testBuiltInSpellingExclusionsDualLanguageAndWhitespacePreservation() async throws {
        let host = MockActionHost()
        let spellMock = MockSpellChecker()
        let services = RuntimeSystemServices(spellChecker: spellMock)
        let executor = ActionExecutor(systemServices: services)

        // Exclusions: URL, email, < 3 chars, > 400 chars, camelCase, underscore, colon
        let excludedContexts: [SelectionContext] = [
            SelectionContext(text: "https://exmple.com", extracted: ExtractedData(urls: [URL(string: "https://exmple.com")!], isUrl: true)),
            SelectionContext(text: "dev@exmple.com", extracted: ExtractedData(emails: ["dev@exmple.com"])),
            SelectionContext(text: "ab"),
            SelectionContext(text: String(repeating: "x", count: 401)),
            SelectionContext(text: "camelCaseWord"),
            SelectionContext(text: "snake_case_word"),
            SelectionContext(text: "ns:identifier")
        ]
        for ctx in excludedContexts {
            let items = await BuiltInExtensionsCatalog.spellingSuggestions(for: ctx, services: services)
            XCTAssertTrue(items.isEmpty, "Expected no spelling suggestions for '\(ctx.text.prefix(30))'")
        }

        // Dual-language spellcheck: up to 5 guesses per language, headers + separator when 2 languages active
        spellMock.configure(
            preferred: ["en"],
            resultsByLanguage: [
                "en": SpellCheckResult(
                    word: "helo",
                    location: 2,
                    length: 4,
                    language: "en",
                    guesses: ["hello", "help", "held", "hell", "hero", "helm"] // 6 -> cap at 5
                ),
                "fr": SpellCheckResult(
                    word: "helo",
                    location: 2,
                    length: 4,
                    language: "fr",
                    guesses: ["halo", "hélas"]
                )
            ]
        )

        let textWithPadding = "  helo  "
        let context = SelectionContext(text: textWithPadding, canPaste: true)
        let submenuList = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.spellingIdentifier,
            context: context,
            options: ["language1": .string("en"), "language2": .string("fr")],
            services: services
        )
        let submenu = try XCTUnwrap(submenuList.first)
        XCTAssertTrue(submenu.isSubmenu)
        let children = submenu.submenuItems
        // Expected: Heading("English"), 5 en guesses, Separator, Heading("French"), 2 fr guesses = 10 items
        XCTAssertEqual(children.count, 10)
        XCTAssertTrue(children[0].isHeading)
        XCTAssertEqual(children[0].title, "English")
        XCTAssertEqual(children[1].title, "hello")
        XCTAssertEqual(children[5].title, "hero")
        XCTAssertTrue(children[6].isSeparator)
        XCTAssertTrue(children[7].isHeading)
        XCTAssertEqual(children[7].title, "French")
        XCTAssertEqual(children[8].title, "halo")

        // Execute replacement -> preserves surrounding whitespace and requests pasteboard restoration
        let execResult = try await executor.execute(
            action: children[1],
            context: context,
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertTrue(execResult.succeeded)
        XCTAssertTrue(execResult.shouldRestorePasteboard)
        XCTAssertEqual(execResult.outputText, "  hello  ")
        XCTAssertEqual(host.pastedCalls.last?.text, "  hello  ")

        // If valid in at least one active dual language -> no spelling suggestions
        spellMock.configure(
            preferred: ["en"],
            resultsByLanguage: [
                "en": SpellCheckResult(word: "bonjour", location: 0, length: 7, language: "en", guesses: ["bonbon"]),
                "fr": nil
            ]
        )
        let bilingualValid = await BuiltInExtensionsCatalog.spellingSuggestions(
            for: SelectionContext(text: "bonjour", canPaste: true),
            options: ["language1": .string("en"), "language2": .string("fr")],
            services: services
        )
        XCTAssertTrue(bilingualValid.isEmpty)
    }

    func testBuiltInExtensionsProvideAllRequiredLocalizations() {
        let requiredLangs = ["en", "es", "zh-Hans", "zh-Hant", "zh-HK"]
        let packages = BuiltInExtensionsCatalog.allPackages
        XCTAssertEqual(packages.count, 8)
        for package in packages {
            for lang in requiredLangs {
                XCTAssertFalse(
                    (package.localizedNames[lang] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Missing localizedNames[\(lang)] on \(package.id)"
                )
                XCTAssertFalse(
                    (package.actions.first?.localizedTitles[lang] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Missing action localizedTitles[\(lang)] on \(package.id)"
                )
            }
        }
    }

    func testBuiltInExtensionsHaveDistinctDefaultIconsAlignedWithCore() throws {
        let packages = BuiltInExtensionsCatalog.allPackages
        XCTAssertEqual(packages.count, 8)

        var symbolNames = Set<String>()
        for package in packages {
            let expected = try XCTUnwrap(
                IconSpecifier.defaultBuiltInIcon(forCanonical: package.id),
                "Missing IconSpecifier.defaultBuiltInIcon for \(package.id)"
            )
            XCTAssertEqual(package.icon, expected, "Package icon mismatch for \(package.id)")
            let action = try XCTUnwrap(package.actions.first)
            XCTAssertEqual(action.icon, expected, "Action icon mismatch for \(package.id)")

            guard case .symbol(let name, _) = expected else {
                return XCTFail("Expected SF Symbol default icon for \(package.id)")
            }
            XCTAssertNotEqual(name, "sparkles", "Built-in \(package.id) must not fall back to sparkles")
            XCTAssertNotEqual(name, "folder", "Built-in \(package.id) must be distinct from layout folders")
            XCTAssertTrue(symbolNames.insert(name).inserted, "Duplicate built-in default icon '\(name)' on \(package.id)")
        }

        XCTAssertEqual(symbolNames.count, 8)
        XCTAssertEqual(
            IconSpecifier.defaultBuiltInIcon(forCanonical: BuiltInExtensionsCatalog.legacyCopyAliasIdentifier),
            IconSpecifier.defaultBuiltInIcon(forCanonical: BuiltInExtensionsCatalog.copyIdentifier)
        )
    }

    func testBuiltInCutAndPasteDynamicAvailabilityChecksEditabilityAndClipboardContent() async {
        let pasteboard = MockPasteboardController(initialText: nil)
        let services = RuntimeSystemServices(pasteboard: pasteboard)

        // 1. Cut requires canCut == true AND non-empty selection
        let emptyCut = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.cutIdentifier,
            context: SelectionContext(text: "", canCut: true, canPaste: true),
            services: services
        )
        XCTAssertTrue(emptyCut.isEmpty)

        let readOnlyCut = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.cutIdentifier,
            context: SelectionContext(text: "hello", canCut: false, canPaste: false),
            services: services
        )
        XCTAssertTrue(readOnlyCut.isEmpty)

        let editableCut = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.cutIdentifier,
            context: SelectionContext(text: "hello", canCut: true, canPaste: true),
            services: services
        )
        XCTAssertEqual(editableCut.count, 1)

        // 2. Paste requires canPaste == true AND visible non-whitespace text on clipboard
        let editableContext = SelectionContext(text: "", canCopy: false, canCut: false, canPaste: true)
        let emptyClipboardPaste = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.pasteIdentifier,
            context: editableContext,
            services: services
        )
        XCTAssertTrue(emptyClipboardPaste.isEmpty, "Built-in Paste must hide when clipboard is completely empty")

        pasteboard.setHasNonTextItems(true)
        let imageClipboardPaste = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.pasteIdentifier,
            context: editableContext,
            services: services
        )
        XCTAssertTrue(imageClipboardPaste.isEmpty, "Built-in Paste must hide when clipboard holds only non-text items (e.g. image)")

        pasteboard.clear()
        await pasteboard.writeText("   \n\t\u{200B} ", plainTextOnly: true)
        let whitespaceClipboardPaste = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.pasteIdentifier,
            context: editableContext,
            services: services
        )
        XCTAssertTrue(whitespaceClipboardPaste.isEmpty, "Built-in Paste must hide when clipboard contains only whitespace/invisible text")

        pasteboard.clear()
        await pasteboard.writeText("copied text", plainTextOnly: true)
        let textClipboardPaste = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.pasteIdentifier,
            context: editableContext,
            services: services
        )
        XCTAssertEqual(textClipboardPaste.count, 1)

        let readOnlyPaste = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.pasteIdentifier,
            context: SelectionContext(text: "hello", canCopy: true, canCut: false, canPaste: false),
            services: services
        )
        XCTAssertTrue(readOnlyPaste.isEmpty, "Built-in Paste must stay hidden on read-only targets even with clipboard text")

        // 3. Reveal File dynamically requires an existing file/directory on disk (rejecting /boost, /grill-me, /api/v1/users)
        let tempFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-reveal-check-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: tempFileURL.path, contents: Data("ok".utf8))
        defer { try? FileManager.default.removeItem(at: tempFileURL) }

        let existingReveal = await BuiltInExtensionsCatalog.resolveDynamicActions(
            for: BuiltInExtensionsCatalog.revealFileIdentifier,
            context: SelectionContext(
                text: tempFileURL.path,
                extracted: ExtractedData(paths: [tempFileURL.path])
            ),
            services: services
        )
        XCTAssertEqual(existingReveal.count, 1, "Reveal File must appear for a path that exists on disk")

        for fakePath in ["/boost", "/grill-me", "/api/v1/users", "/tmp/definitely-missing-\(UUID().uuidString)"] {
            let missingReveal = await BuiltInExtensionsCatalog.resolveDynamicActions(
                for: BuiltInExtensionsCatalog.revealFileIdentifier,
                context: SelectionContext(
                    text: fakePath,
                    extracted: ExtractedData(paths: [fakePath])
                ),
                services: services
            )
            XCTAssertTrue(missingReveal.isEmpty, "Reveal File must hide for non-existent path \(fakePath)")
        }

        // 4. Third-party extensions: mutating hooks (after: paste-result / before: cut) default to requiring editable target,
        //    and ALL third-party extensions (even with explicit `requirements: [paste]`) hide when selected text has no visible chars.
        let pasteResultSnippet = """
        // #popclip
        // name: Uppercase Replace
        // identifier: com.example.upperreplace
        // after: paste-result
        return popclip.input.text.toUpperCase();
        """
        let cutHookSnippet = """
        // #popclip
        // name: Cut Wrapper
        // identifier: com.example.cutwrapper
        // before: cut
        return popclip.input.text;
        """
        let explicitPasteOnlySnippet = """
        // #popclip
        // name: Custom Paste Helper
        // identifier: com.example.custompaste
        // requirements: [paste]
        return "inserted";
        """
        let parsedPasteResult = try! ExtensionParser.parseSnippet(pasteResultSnippet)
        let parsedCutHook = try! ExtensionParser.parseSnippet(cutHookSnippet)
        let parsedExplicitPasteOnly = try! ExtensionParser.parseSnippet(explicitPasteOnlySnippet)

        XCTAssertEqual(parsedPasteResult.summary.actions.first?.requirements, [.keyword(.text), .keyword(.paste)])
        XCTAssertEqual(parsedCutHook.summary.actions.first?.requirements, [.keyword(.text), .keyword(.cut)])

        let executor = ActionExecutor(systemServices: services)
        let host = MockActionHost()

        let readOnlyTextCtx = SelectionContext(text: "hello", canCopy: true, canCut: false, canPaste: false)
        let editableTextCtx = SelectionContext(text: "hello", canCopy: true, canCut: true, canPaste: true)
        let emptyEditableCtx = SelectionContext(text: "", canCopy: false, canCut: false, canPaste: true)

        let pasteResultOnReadOnly = try! await executor.resolveDynamicActions(
            for: parsedPasteResult.summary,
            files: parsedPasteResult.files,
            context: readOnlyTextCtx,
            host: host
        )
        XCTAssertTrue(pasteResultOnReadOnly.isEmpty, "after: paste-result extension must hide on read-only targets")

        let pasteResultOnEditable = try! await executor.resolveDynamicActions(
            for: parsedPasteResult.summary,
            files: parsedPasteResult.files,
            context: editableTextCtx,
            host: host
        )
        XCTAssertEqual(pasteResultOnEditable.count, 1)

        let cutHookOnReadOnly = try! await executor.resolveDynamicActions(
            for: parsedCutHook.summary,
            files: parsedCutHook.files,
            context: readOnlyTextCtx,
            host: host
        )
        XCTAssertTrue(cutHookOnReadOnly.isEmpty, "before: cut extension must hide on read-only targets")

        let cutHookOnEditable = try! await executor.resolveDynamicActions(
            for: parsedCutHook.summary,
            files: parsedCutHook.files,
            context: editableTextCtx,
            host: host
        )
        XCTAssertEqual(cutHookOnEditable.count, 1)

        let customPasteOnEmpty = try! await executor.resolveDynamicActions(
            for: parsedExplicitPasteOnly.summary,
            files: parsedExplicitPasteOnly.files,
            context: emptyEditableCtx,
            host: host
        )
        XCTAssertTrue(customPasteOnEmpty.isEmpty, "Third-party extension must hide on empty selection even with requirements: [paste]")
    }
}
