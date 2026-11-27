import XCTest
import BobClipCore
import ExtensionsRuntime
import Foundation

final class NextAITranslatorExtensionTests: XCTestCase {
    private func archiveURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Extensions/nextai-translator.popclipextz")
    }

    func testLoadAndParseNextAITranslatorArchive() throws {
        let url = archiveURL()
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing \(url.path)")

        let parsed = try ExtensionPackageLoader().loadExtension(at: url)
        XCTAssertEqual(parsed.format, .zipArchive)
        XCTAssertEqual(parsed.signature.status, .unsigned)

        XCTAssertEqual(parsed.summary.id, "xyz.yetone.apps.openai-translator.clip-extensions.popclip")
        XCTAssertEqual(parsed.summary.name, "NextAI Translator")
        XCTAssertEqual(parsed.summary.description, "Translate text with NextAI Translator.")
        XCTAssertEqual(parsed.summary.author, "NextAI Translator")
        XCTAssertEqual(parsed.summary.homepageURL, URL(string: "https://github.com/nextai-translator/nextai-translator"))
        XCTAssertEqual(parsed.summary.minMacOSVersion, "10.13")
        XCTAssertEqual(parsed.summary.icon, .bundle(path: "nextai-translator.png"))
        XCTAssertTrue(parsed.summary.entitlements.contains(.script))

        XCTAssertEqual(parsed.summary.actions.count, 1)
        let action = try XCTUnwrap(parsed.summary.actions.first)
        XCTAssertEqual(action.title, "NextAI Translator")
        XCTAssertEqual(action.icon, .bundle(path: "icon.png"))
        XCTAssertTrue(action.entitlements.contains(.script))
        // Default requirement parity: omitting Requirements in Config.plist defaults to ["text"].
        XCTAssertEqual(action.requirements, [.keyword(.text)])

        guard case .shellScript(let spec) = action.kind else {
            return XCTFail("Expected shellScript action, got \(action.kind)")
        }
        XCTAssertEqual(spec.scriptFile, "nextai-translator.sh")
        XCTAssertEqual(spec.shellMode, .login)
        let scriptText = try XCTUnwrap(spec.script)
        XCTAssertTrue(scriptText.contains("/tmp/openai-translator.sock"))
        XCTAssertTrue(scriptText.contains("POPCLIP_TEXT"))

        let pngHeader: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
        let iconFile = try XCTUnwrap(parsed.files.first(where: { $0.relativePath == "icon.png" }))
        let extIconFile = try XCTUnwrap(parsed.files.first(where: { $0.relativePath == "nextai-translator.png" }))
        XCTAssertTrue(iconFile.data.starts(with: pngHeader))
        XCTAssertTrue(extIconFile.data.starts(with: pngHeader))
    }

    func testExecuteNextAITranslatorActionAndShellSyntax() async throws {
        let parsed = try ExtensionPackageLoader().loadExtension(at: archiveURL())
        let action = try XCTUnwrap(parsed.summary.actions.first)
        guard case .shellScript(let spec) = action.kind, let script = spec.script else {
            return XCTFail("Expected shell script payload")
        }

        // Verify shell script parses cleanly under both /bin/sh and /bin/zsh
        let tempScriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nextai-syntax-\(UUID().uuidString).sh")
        try Data(script.utf8).write(to: tempScriptURL)
        defer { try? FileManager.default.removeItem(at: tempScriptURL) }

        for shell in ["/bin/sh", "/bin/zsh"] {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: shell)
            proc.arguments = ["-n", tempScriptURL.path]
            try proc.run()
            proc.waitUntilExit()
            XCTAssertEqual(proc.terminationStatus, 0, "\(shell) -n failed on nextai-translator.sh")
        }

        let executor = ActionExecutor()
        executor.registerPackage(parsed)
        let host = MockActionHost()
        let selected = "Translate this sentence cleanly."
        let context = SelectionContext(
            text: selected,
            trigger: .drag,
            grabStrategy: .accessibility,
            canCopy: true
        )

        let result = try await executor.execute(
            action: action,
            context: context,
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertTrue(result.succeeded)

        let calls = host.mockScriptRunner.shellScriptCalls
        XCTAssertEqual(calls.count, 1)
        let call = try XCTUnwrap(calls.first)
        XCTAssertEqual(call.shellMode, .login)
        XCTAssertNil(call.interpreter)
        XCTAssertEqual(call.script, script)
        XCTAssertEqual(call.standardInput, selected)
        XCTAssertEqual(call.environment["POPCLIP_TEXT"], selected)
        XCTAssertEqual(call.workingDirectory?.path, archiveURL().path)
    }

    func testWordSelectionAvailabilityAndRequirementsFiltering() async throws {
        let parsed = try ExtensionPackageLoader().loadExtension(at: archiveURL())
        let executor = ActionExecutor()
        executor.registerPackage(parsed)
        let host = MockActionHost()

        // Word selections across scripts, punctuation, trigger kinds, and read-only/editable states must all surface NextAI Translator.
        let validSelections: [(text: String, trigger: TriggerKind, editable: Bool)] = [
            ("serendipity", .multiClick, false),
            ("state-of-the-art", .multiClick, false),
            ("don't", .multiClick, true),
            ("划词翻译", .drag, false),
            ("翻訳", .drag, true),
            ("naïve", .shiftClick, false),
            ("café", .hold, false),
            ("42", .multiClick, false),
            ("Translate this full sentence.", .drag, false),
            ("Line one\nLine two", .drag, true),
            ("https://example.com", .multiClick, false),
            ("user@example.com", .multiClick, false)
        ]

        for sample in validSelections {
            let context = SelectionContext(
                text: sample.text,
                trigger: sample.trigger,
                grabStrategy: .accessibility,
                canCopy: true,
                canCut: sample.editable,
                canPaste: sample.editable
            )
            let resolved = try await executor.resolveDynamicActions(
                for: parsed.summary,
                files: parsed.files,
                context: context,
                options: [:],
                host: host,
                cancellation: .neverCancelled
            )
            XCTAssertEqual(
                resolved.map(\.title),
                ["NextAI Translator"],
                "Expected NextAI Translator to be available for selection '\(sample.text)' (trigger=\(sample.trigger.rawValue))"
            )
        }

        // Empty and whitespace-only selections must NOT surface NextAI Translator (default ["text"] requirement).
        for emptySample in ["", " ", "   \t\n  "] {
            let context = SelectionContext(
                text: emptySample,
                trigger: .hold,
                grabStrategy: .accessibility,
                canCopy: false,
                canCut: false,
                canPaste: true
            )
            let resolved = try await executor.resolveDynamicActions(
                for: parsed.summary,
                files: parsed.files,
                context: context,
                options: [:],
                host: host,
                cancellation: .neverCancelled
            )
            XCTAssertTrue(
                resolved.isEmpty,
                "Expected NextAI Translator to be hidden for empty/whitespace selection '\(emptySample.debugDescription)'"
            )
        }

        // Explicit empty requirements (`requirements: []`) must still be preserved by ExtensionParser,
        // including on submenu children inheriting parent requirements: [].
        let explicitEmptySnippet = """
        #popclip
        name: AlwaysVisible
        requirements: []
        shell script: echo ok
        """
        let explicitParsed = try ExtensionParser.parseSnippet(explicitEmptySnippet)
        XCTAssertEqual(explicitParsed.summary.actions.first?.requirements, [])

        let submenuConfigYAML = """
        name: SubmenuParent
        requirements: []
        actions:
          - title: Tools
            submenu:
              - title: ChildAction
                shell script: echo child
        """
        let submenuParsed = try ExtensionParser.parsePropertyListConfig(
            data: Data(submenuConfigYAML.utf8),
            sourceURL: URL(fileURLWithPath: "/tmp/Submenu.bobclipconfig")
        )
        let submenuAction = try XCTUnwrap(submenuParsed.summary.actions.first)
        XCTAssertEqual(submenuAction.requirements, [])
        XCTAssertEqual(submenuAction.submenuItems.first?.requirements, [])
    }

    func testNextAITranslatorExecutesAcrossWordTypesAndSpecialCharacters() async throws {
        let parsed = try ExtensionPackageLoader().loadExtension(at: archiveURL())
        let action = try XCTUnwrap(parsed.summary.actions.first)
        let executor = ActionExecutor()
        executor.registerPackage(parsed)
        let host = MockActionHost()

        let samples: [(text: String, trigger: TriggerKind, bundleID: String, appName: String)] = [
            ("serendipity", .multiClick, "com.apple.Safari", "Safari"),
            ("划词翻译", .drag, "com.apple.TextEdit", "TextEdit"),
            ("don't $HOME \"quote\" `id`", .shiftClick, "com.apple.Terminal", "Terminal")
        ]

        for sample in samples {
            let context = SelectionContext(
                text: sample.text,
                trigger: sample.trigger,
                grabStrategy: .accessibility,
                environment: EnvironmentContext(
                    bundleIdentifier: sample.bundleID,
                    appName: sample.appName
                ),
                canCopy: true
            )
            let result = try await executor.execute(
                action: action,
                context: context,
                options: [:],
                host: host,
                cancellation: .neverCancelled
            )
            XCTAssertTrue(result.succeeded, "Execution failed for '\(sample.text)'")

            let call = try XCTUnwrap(host.mockScriptRunner.shellScriptCalls.last)
            XCTAssertEqual(call.shellMode, .login)
            XCTAssertEqual(call.standardInput, sample.text)
            XCTAssertEqual(call.environment["POPCLIP_TEXT"], sample.text)
            XCTAssertEqual(call.environment["POPCLIP_FULL_TEXT"], sample.text)
            XCTAssertEqual(call.environment["POPCLIP_APP_IDENTIFIER"], sample.bundleID)
            XCTAssertEqual(call.environment["POPCLIP_APP_NAME"], sample.appName)
        }
        XCTAssertEqual(host.mockScriptRunner.shellScriptCalls.count, samples.count)
    }

    func testNextAITranslatorPropagatesScriptFailure() async throws {
        let parsed = try ExtensionPackageLoader().loadExtension(at: archiveURL())
        let action = try XCTUnwrap(parsed.summary.actions.first)
        let executor = ActionExecutor()
        executor.registerPackage(parsed)
        let host = MockActionHost()
        host.mockScriptRunner.setShellScriptResult(
            ScriptRunResult(
                exitCode: 7,
                standardOutput: "",
                standardError: "curl: (7) Failed to connect to nextai-translator"
            )
        )

        let context = SelectionContext(
            text: "word",
            trigger: .multiClick,
            grabStrategy: .accessibility,
            canCopy: true
        )
        let result = try await executor.execute(
            action: action,
            context: context,
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )

        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.errorMessage?.contains("Failed to connect") == true)
        if case .failureCross(let message) = result.feedback {
            XCTAssertTrue(message?.contains("Failed to connect") == true)
        } else {
            XCTFail("Expected failureCross feedback, got \(result.feedback)")
        }
    }
}
