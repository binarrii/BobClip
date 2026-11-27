import BobClipCore
import CryptoKit
import XCTest
@testable import ExtensionsRuntime

final class ExtensionParserAndLoaderTests: XCTestCase {
    func testParseSlashSlashJSSnippetWithCompleteSchema() throws {
        let snippet = """
        // #popclip
        // name: Title Case
        // identifier: com.example.titlecase
        // description: Converts selected text to title case
        // version: 1.2.0
        // author: Test Author
        // icon: circle filled symbol:textformat
        // requirements: [text, !paste, option-mode=smart, option-enabled]
        // before: copy
        // after: paste-result
        // offers multiple instances: true
        // auth keychain: sync
        // options:
        //   - identifier: mode
        //     label: Mode
        //     type: multiple
        //     values: [smart, strict]
        //     value labels:
        //       smart: Smart Title
        //       strict: Strict Title
        //     default value: smart
        //     allow other: true
        //   - identifier: enabled
        //     label: Enabled
        //     type: boolean
        //     default value: true
        //   - identifier: apiKey
        //     label: API Key
        //     type: secret
        //   - identifier: limit
        //     label: Limit
        //     type: integer
        //     default value: 42
        //   - identifier: section1
        //     label: Advanced
        //     type: heading
        //     inset: true
        export default function(input, options) {
            return input.text.toUpperCase();
        }
        """

        let parsed = try ExtensionParser.parseSnippet(snippet)
        let summary = parsed.summary

        XCTAssertEqual(summary.id, "com.example.titlecase")
        XCTAssertEqual(summary.name, "Title Case")
        XCTAssertEqual(summary.description, "Converts selected text to title case")
        XCTAssertEqual(summary.version, "1.2.0")
        XCTAssertEqual(summary.author, "Test Author")
        XCTAssertEqual(summary.authScope, .sync)
        XCTAssertTrue(summary.isSnippet)
        XCTAssertEqual(parsed.format, .snippet)
        XCTAssertEqual(summary.icon, .symbol(name: "textformat", modifiers: IconModifier(shape: .circle, isFilled: true)))
        XCTAssertEqual(summary.options.count, 5)
        XCTAssertTrue(parsed.allowOtherOptionIds.contains("mode"))
        XCTAssertEqual(summary.options[0].type, .multiple)
        XCTAssertEqual(summary.options[0].values, ["smart", "strict"])
        XCTAssertEqual(summary.options[0].valueLabels["smart"], "Smart Title")
        XCTAssertEqual(summary.options[1].type, .boolean)
        XCTAssertEqual(summary.options[2].type, .secret)
        XCTAssertTrue(summary.options[2].isSecret)
        XCTAssertEqual(summary.options[3].type, .integer)
        XCTAssertEqual(summary.options[3].defaultValue, .int(42))
        XCTAssertEqual(summary.options[4].type, .heading)
        XCTAssertTrue(summary.options[4].inset)

        let action = try XCTUnwrap(summary.actions.first)
        XCTAssertEqual(action.beforeHook, .copy)
        XCTAssertEqual(action.afterHook, .pasteResult)
        XCTAssertTrue(action.allowMultipleInstances)
        XCTAssertEqual(action.requirements.count, 4)
        XCTAssertEqual(action.requirements[0], .keyword(.text))
        XCTAssertEqual(action.requirements[1], .negatedKeyword(.paste))
        XCTAssertEqual(action.requirements[2], .optionEquals(optionId: "mode", value: "smart", negated: false))
        XCTAssertEqual(action.requirements[3], .optionFlag(optionId: "enabled", negated: false))
        if case .javaScript(let spec) = action.kind {
            XCTAssertTrue(spec.script?.contains("toUpperCase") == true)
        } else {
            XCTFail("Expected JavaScript action kind")
        }
    }

    func testParseBlockCommentAndShellAndAppleScriptAndJSONSnippets() throws {
        let blockTS = """
        /* #popclip
         * name: Block TS
         * language: typescript
         */
        const transform = (s: string): string => s.trim();
        """
        let tsPkg = try ExtensionParser.parseSnippet(blockTS)
        XCTAssertEqual(tsPkg.summary.name, "Block TS")
        XCTAssertEqual(tsPkg.summary.actions.first?.metadata["language"], "typescript")

        let shellSnippet = """
        #!/bin/zsh
        # #popclip
        # name: Word Count
        # shell mode: nonlogin
        # stdin: text
        # after: show-result
        wc -w
        """
        let shPkg = try ExtensionParser.parseSnippet(shellSnippet)
        let shAction = try XCTUnwrap(shPkg.summary.actions.first)
        XCTAssertEqual(shAction.afterHook, .showResult)
        XCTAssertTrue(shPkg.summary.entitlements.contains(.script))
        if case .shellScript(let spec) = shAction.kind {
            XCTAssertEqual(spec.interpreter, "/bin/zsh")
            XCTAssertEqual(spec.shellMode, .nonlogin)
            XCTAssertEqual(spec.stdinMode, "text")
            XCTAssertTrue(spec.script?.contains("wc -w") == true)
        } else {
            XCTFail("Expected shellScript action")
        }

        let appleScriptSnippet = """
        -- #popclip
        -- name: Speak
        say "{popclip text}"
        """
        let osaPkg = try ExtensionParser.parseSnippet(appleScriptSnippet)
        if case .appleScript(let osa) = osaPkg.summary.actions.first?.kind {
            XCTAssertTrue(osa.script?.contains("say") == true)
        } else {
            XCTFail("Expected appleScript action")
        }

        let jsonSnippet = """
        // #popclip
        {
          "name": "JSON URL",
          "url": "https://example.com/search?q=***",
          "clean query": true,
          "spaces as plus": true
        }
        """
        let jsonPkg = try ExtensionParser.parseSnippet(jsonSnippet)
        let urlAction = try XCTUnwrap(jsonPkg.summary.actions.first)
        XCTAssertTrue(urlAction.cleanQuery)
        XCTAssertTrue(urlAction.spacesAsPlus)
        if case .url(let spec) = urlAction.kind {
            XCTAssertEqual(spec.urlTemplate, "https://example.com/search?q=***")
        } else {
            XCTFail("Expected url action")
        }
    }

    func testParseAllActionKindsSubmenuAndSeparatorInYAML() throws {
        let yaml = """
        #popclip
        name: Kitchen Sink
        identifier: com.example.sink
        actions:
          - title: Open URL
            url: https://example.com/?q=***
            open in background: true
            bundle identifier: com.apple.Safari
          - separator
          - title: Key Combo
            keypress: command+shift+v
            key combo target: hid
          - title: Run Service
            service name: Make New Sticky Note
          - title: Run Shortcut
            shortcut name: Summarize Text
          - title: Tools Submenu
            submenu:
              - title: Nested Shell
                shell script: echo hi
                interpreter: /bin/bash
              - title: Nested OSA
                apple script: return "ok"
        """

        let parsed = try ExtensionParser.parseSnippet(yaml)
        let actions = parsed.summary.actions
        XCTAssertEqual(actions.count, 6)

        if case .url(let urlSpec) = actions[0].kind {
            XCTAssertTrue(urlSpec.openInBackground)
            XCTAssertEqual(urlSpec.bundleIdentifier, "com.apple.Safari")
        } else {
            XCTFail("Expected url")
        }

        XCTAssertTrue(actions[1].isSeparator)

        if case .keyCombo(let combo) = actions[2].kind {
            XCTAssertEqual(combo.modifiers, [.command, .shift])
            XCTAssertEqual(combo.key, "v")
            XCTAssertEqual(combo.target, .hid)
        } else {
            XCTFail("Expected keyCombo")
        }

        if case .service(let svc) = actions[3].kind {
            XCTAssertEqual(svc.serviceName, "Make New Sticky Note")
        } else {
            XCTFail("Expected service")
        }

        if case .shortcut(let sc) = actions[4].kind {
            XCTAssertEqual(sc.shortcutName, "Summarize Text")
        } else {
            XCTFail("Expected shortcut")
        }

        XCTAssertTrue(actions[5].isSubmenu)
        XCTAssertEqual(actions[5].submenuItems.count, 2)
    }

    func testInceptionDetectionValidAndRejectedCases() {
        let valid = """
        #popclip
        name: Quick Search
        url: https://example.com/?q=***
        """
        let match = ExtensionParser.detectInceptionSnippet(in: valid)
        XCTAssertNotNil(match)
        XCTAssertEqual(match?.package.summary.name, "Quick Search")

        // Prose containing a snippet marker mid-sentence must NOT match
        let prose = "I really enjoy writing #bobclip and #popclip extensions for productivity."
        XCTAssertNil(ExtensionParser.detectInceptionSnippet(in: prose))

        // Over 5,000 characters should NOT match
        let oversized = "#popclip\nname: Huge\nurl: https://example.com/?q=***\n# " + String(repeating: "a", count: 5100)
        XCTAssertNil(ExtensionParser.detectInceptionSnippet(in: oversized))

        // Snippet with no action should NOT match
        let noAction = "#popclip\nname: Metadata Only\ndescription: Missing action"
        XCTAssertNil(ExtensionParser.detectInceptionSnippet(in: noAction))
    }

    func testStaticEntitlementSniffing() {
        let netSource = """
        // comment mentioning runShellScript should be ignored!
        /* another comment with actions() {} */
        const res = await fetch("https://api.example.com");
        const xhr = new XMLHttpRequest();
        """
        XCTAssertEqual(ExtensionParser.sniffEntitlements(in: netSource), [.network])

        let axiosAndScriptAndDynamic = """
        import axios from 'axios';
        export function actions(input) {
            return [{
                title: "Run",
                code: async () => {
                    await popclip.runShellScript("ls");
                    await axios.get("https://example.com");
                }
            }];
        }
        """
        XCTAssertEqual(ExtensionParser.sniffEntitlements(in: axiosAndScriptAndDynamic), [.network, .script, .dynamic])

        let appleScriptSource = """
        defineExtension({
            action: async () => await popclip.runAppleScript('return 1')
        });
        """
        XCTAssertEqual(ExtensionParser.sniffEntitlements(in: appleScriptSource), [.script])
    }

    func testLoadDirectoryArchivePlistAndSignatureVerification() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("BobClipParserTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // 1. Extension folder with Config.yaml + main.js + _Signature.plist
        let extFolder = tempRoot.appendingPathComponent("Hello.popclipext", isDirectory: true)
        try FileManager.default.createDirectory(at: extFolder, withIntermediateDirectories: true)

        let configYAML = """
        name: Folder Extension
        identifier: com.example.folder
        javascript file: main.js
        after: copy-result
        """
        let mainJS = """
        export default function(input) {
            return input.text.trim();
        }
        """
        try configYAML.write(to: extFolder.appendingPathComponent("Config.yaml"), atomically: true, encoding: .utf8)
        try mainJS.write(to: extFolder.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)

        let unsignedLoader = ExtensionPackageLoader()
        let unsignedPkg = try unsignedLoader.loadExtension(at: extFolder)
        XCTAssertEqual(unsignedPkg.signature.status, .unsigned)
        XCTAssertEqual(unsignedPkg.summary.id, "com.example.folder")
        XCTAssertEqual(unsignedPkg.format, .directory)

        // Sign with Ed25519
        let privateKey = Curve25519.Signing.PrivateKey()
        let sigPlist = try ExtensionSignatureVerifier.createSignaturePlist(
            for: unsignedPkg.files,
            privateKey: privateKey,
            keyIdentifier: "test-key-1"
        )
        try sigPlist.write(to: extFolder.appendingPathComponent("_Signature.plist"))

        let verifier = ExtensionSignatureVerifier(trustedPublicKeysByID: ["test-key-1": privateKey.publicKey.rawRepresentation])
        let verifiedLoader = ExtensionPackageLoader(signatureVerifier: verifier)
        let verifiedPkg = try verifiedLoader.loadExtension(at: extFolder)
        XCTAssertEqual(verifiedPkg.signature.status, .verified)
        XCTAssertEqual(verifiedPkg.signature.keyIdentifier, "test-key-1")

        // 2. Compressed ZIP extension archive round-trip
        let zipEntries: [(relativePath: String, data: Data)] = [
            ("Hello.popclipext/Config.yaml", Data(configYAML.utf8)),
            ("Hello.popclipext/main.js", Data(mainJS.utf8)),
            ("Hello.popclipext/_Signature.plist", sigPlist)
        ]
        let zipData = try ZipArchiveExtractor.createArchive(entries: zipEntries, compress: true)
        let zipURL = tempRoot.appendingPathComponent("Hello.popclipextz")
        try zipData.write(to: zipURL)

        let zipPkg = try verifiedLoader.loadExtension(at: zipURL)
        XCTAssertEqual(zipPkg.format, .zipArchive)
        XCTAssertEqual(zipPkg.summary.id, "com.example.folder")
        XCTAssertEqual(zipPkg.signature.status, .verified)

        // Tampered file fails verification
        try "tampered!".write(to: extFolder.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
        let tamperedPkg = try verifiedLoader.loadExtension(at: extFolder)
        XCTAssertEqual(tamperedPkg.signature.status, .invalid)

        // 3. Property list extension config
        let plistObj: [String: Any] = [
            "Extension Name": "Plist Search",
            "Extension Identifier": "com.example.plist",
            "URL": "https://example.org/?q=***"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plistObj, format: .xml, options: 0)
        let configURL = tempRoot.appendingPathComponent("Test.popclipconfig")
        try plistData.write(to: configURL)
        let configPkg = try unsignedLoader.loadExtension(at: configURL)
        XCTAssertEqual(configPkg.format, .plistConfig)
        XCTAssertEqual(configPkg.summary.name, "Plist Search")

        // 4. Zip path traversal protection
        let evilZip = try ZipArchiveExtractor.createArchiveInternal(
            entries: [("../outside.txt", Data("bad".utf8))],
            compress: false,
            validatePaths: false
        )
        XCTAssertThrowsError(try ZipArchiveExtractor.extractEntries(from: evilZip))
    }

    func testIconSpecifierSuffixAndExtendedModifiers() {
        let suffix = ExtensionParser.parseIconSpecifier("symbol:star circle filled preserve color flip x monochrome strike #FF5500 badge(3) scale(1.25) rotate 45")
        XCTAssertEqual(suffix, .symbol(
            name: "star",
            modifiers: IconModifier(
                shape: .circle,
                isFilled: true,
                preserveColor: true,
                isMonochrome: true,
                flipHorizontal: true,
                rotationDegrees: 45,
                scale: 1.25,
                badgeText: "3"
            )
        ))

        let monospacedText = ExtensionParser.parseIconSpecifier("text:AB square monospaced")
        XCTAssertEqual(monospacedText, .text("AB", modifiers: IconModifier(shape: .square, isMonochrome: false)))
    }
}
