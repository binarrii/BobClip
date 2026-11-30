import BobClipCore
@testable import SelectionEngine
import XCTest

final class PolicyPipelineAndRulesTests: XCTestCase {
    func testFiveStagePipelineSuccessAndDiagnostics() async {
        let pipeline = PolicyPipeline(configuration: PolicyConfiguration())
        let env = EnvironmentContext(
            bundleIdentifier: "com.apple.TextEdit",
            cursorCategory: .iBeam
        )

        let result = await pipeline.evaluate(trigger: .drag, environment: env, axRole: "AXTextArea")
        XCTAssertTrue(result.decision.allowed)
        XCTAssertEqual(result.decision.grabStrategies, DefaultsStore.defaultGrabOrder)
        XCTAssertEqual(result.stages.map(\.stage), [.preprobe, .probe, .discover, .grab, .suppress])
        XCTAssertTrue(result.stages.allSatisfy(\.passed))
    }

    func testBlockedAXRolesAndAppleBooksWebAreaSuppression() async {
        let pipeline = PolicyPipeline(configuration: PolicyConfiguration())
        let env = EnvironmentContext(bundleIdentifier: "com.apple.TextEdit", cursorCategory: .iBeam)

        let blockedRoles = [
            "AXButton", "AXCheckBox", "AXMenu", "AXMenuBar", "AXMenuItem",
            "AXScrollBar", "AXSlider", "AXToolbar", "AXSplitter", "AXTabGroup",
            "AXDisclosureTriangle", "AXBusyIndicator", "AXProgressIndicator"
        ]
        for role in blockedRoles {
            let eval = await pipeline.evaluate(trigger: .drag, environment: env, axRole: role)
            XCTAssertFalse(eval.decision.allowed, "Expected \(role) to be blocked")
            XCTAssertEqual(eval.stages.last?.stage, .probe)
        }

        let booksEnv = EnvironmentContext(bundleIdentifier: "com.apple.iBooksX", cursorCategory: .iBeam)
        let booksWebArea = await pipeline.evaluate(trigger: .drag, environment: booksEnv, axRole: "AXWebArea")
        XCTAssertFalse(booksWebArea.decision.allowed)
        XCTAssertEqual(booksWebArea.stages.last?.stage, .suppress)

        // Manual trigger in Apple Books still succeeds
        let booksManual = await pipeline.evaluate(trigger: .manual, environment: booksEnv, axRole: "AXWebArea")
        XCTAssertTrue(booksManual.decision.allowed)
    }

    func testDenyFormattingAndPerAppManifests() async {
        let pipeline = PolicyPipeline(configuration: PolicyConfiguration())

        // AXTextField forces deny-formatting in any app
        let richAppField = await pipeline.evaluate(
            trigger: .drag,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit", cursorCategory: .iBeam),
            axRole: "AXTextField"
        )
        XCTAssertTrue(richAppField.manifest.denyFormatting)

        // Plain-text / code apps force deny-formatting
        for codeBundle in [
            "com.apple.dt.Xcode",
            "com.apple.Terminal",
            "com.googlecode.iterm2",
            "com.barebones.bbedit",
            "com.sublimetext.4",
            "com.macromates.TextMate",
            "com.jetbrains.intellij",
            "com.apple.ScriptEditor2",
            "dev.zed.Zed"
        ] {
            let eval = await pipeline.evaluate(
                trigger: .drag,
                environment: EnvironmentContext(bundleIdentifier: codeBundle, cursorCategory: .iBeam),
                axRole: "AXTextArea"
            )
            XCTAssertTrue(eval.manifest.denyFormatting, "Expected denyFormatting for \(codeBundle)")
        }

        // Grab strategy overrides
        let obsidian = await pipeline.evaluate(trigger: .drag, environment: EnvironmentContext(bundleIdentifier: "md.obsidian"))
        XCTAssertEqual(obsidian.decision.grabStrategies, [.pasteboard])

        let skim = await pipeline.evaluate(trigger: .drag, environment: EnvironmentContext(bundleIdentifier: "net.sourceforge.skim-app.skim"))
        XCTAssertEqual(skim.decision.grabStrategies, [.pasteboard])

        let evernote = await pipeline.evaluate(trigger: .drag, environment: EnvironmentContext(bundleIdentifier: "com.evernote.Evernote"))
        XCTAssertEqual(evernote.decision.grabStrategies, [.pasteboard])

        let figma = await pipeline.evaluate(trigger: .drag, environment: EnvironmentContext(bundleIdentifier: "com.figma.Desktop"))
        XCTAssertEqual(figma.decision.grabStrategies, [.keyboardCopy])

        let jetbrains = await pipeline.evaluate(trigger: .drag, environment: EnvironmentContext(bundleIdentifier: "com.jetbrains.pycharm"))
        XCTAssertEqual(jetbrains.decision.grabStrategies, [.keyboardCopy])

        let spotlight = await pipeline.evaluate(trigger: .drag, environment: EnvironmentContext(bundleIdentifier: "com.apple.Spotlight"))
        XCTAssertEqual(spotlight.decision.grabStrategies, [.blindKeyboard])

        let ghostty = await pipeline.evaluate(trigger: .drag, environment: EnvironmentContext(bundleIdentifier: "com.mitchellh.ghostty"))
        XCTAssertEqual(ghostty.decision.grabStrategies, [.blindKeyboard])

        // No-archive & Incompatible apps
        let keepass = await pipeline.evaluate(trigger: .drag, environment: EnvironmentContext(bundleIdentifier: "org.keepassxc.keepassxc"))
        XCTAssertTrue(keepass.decision.allowed)
        XCTAssertFalse(keepass.manifest.archivePasteboard)

        let screenSharing = await pipeline.evaluate(trigger: .drag, environment: EnvironmentContext(bundleIdentifier: "com.apple.ScreenSharing"))
        XCTAssertFalse(screenSharing.decision.allowed)
    }

    func testAll14BrowsersAnd10LenientAppsAllowPointingHandAndArrow() async {
        let pipeline = PolicyPipeline(configuration: PolicyConfiguration())

        let all14Browsers = [
            "com.apple.Safari",
            "com.kagi.kagimacOS",
            "com.google.Chrome",
            "com.brave.Browser",
            "com.microsoft.edgemac",
            "com.vivaldi.Vivaldi",
            "com.operasoftware.Opera",
            "com.pushplaylabs.sidekick",
            "com.sigmaos.sigmaos.macos",
            "company.thebrowser.Browser",
            "company.thebrowser.dia",
            "org.mozilla.firefox",
            "app.zen-browser.zen",
            "com.duckduckgo.macos.browser"
        ]
        for bundleId in all14Browsers {
            let eval = await pipeline.evaluate(
                trigger: .drag,
                environment: EnvironmentContext(bundleIdentifier: bundleId, cursorCategory: .pointingHand)
            )
            XCTAssertTrue(eval.decision.allowed, "Browser \(bundleId) should permit pointingHand")
            XCTAssertTrue(eval.manifest.isKnownBrowser, "Expected isKnownBrowser for \(bundleId)")
            XCTAssertTrue(eval.manifest.isLenientCursorApp)
        }

        let all10LenientApps = [
            "com.microsoft.VSCode",
            "md.obsidian",
            "notion.id",
            "com.agiletortoise.Drafts-OSX",
            "com.ulyssesapp.mac",
            "com.1password.1password",
            "dev.zed.Zed",
            "net.ankiweb.dtop",
            "com.microsoft.Word",
            "com.apple.Preview"
        ]
        for bundleId in all10LenientApps {
            let eval = await pipeline.evaluate(
                trigger: .drag,
                environment: EnvironmentContext(bundleIdentifier: bundleId, cursorCategory: .arrow)
            )
            XCTAssertTrue(eval.decision.allowed, "Lenient app \(bundleId) should permit arrow cursor")
            XCTAssertTrue(eval.manifest.isLenientCursorApp)
        }
    }

    func testAppRulesAndWebsiteRules() async throws {
        let excludeConfig = PolicyConfiguration(
            appRuleMode: .exclude,
            appRules: [
                AppRule(bundleIdentifier: "com.apple.Notes", mode: .exclude),
                AppRule(bundleIdentifier: "com.apple.TextEdit", mode: .exclude, isEnabled: false)
            ],
            websiteRules: [
                WebsiteRule(pattern: "*.internal.example.com", mode: .exclude)
            ]
        )
        let excludePipeline = PolicyPipeline(configuration: excludeConfig)

        let notesDecision = await excludePipeline.shouldTrigger(
            trigger: .drag,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.Notes", cursorCategory: .iBeam)
        )
        XCTAssertFalse(notesDecision.allowed)

        let disabledRuleDecision = await excludePipeline.shouldTrigger(
            trigger: .drag,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit", cursorCategory: .iBeam)
        )
        XCTAssertTrue(disabledRuleDecision.allowed)

        let blockedSite = try XCTUnwrap(URL(string: "https://wiki.internal.example.com/page"))
        let safariBlocked = await excludePipeline.shouldTrigger(
            trigger: .drag,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.Safari", browserURL: blockedSite, cursorCategory: .arrow)
        )
        XCTAssertFalse(safariBlocked.allowed)

        let allowedSite = try XCTUnwrap(URL(string: "https://swift.org/documentation"))
        let safariAllowed = await excludePipeline.shouldTrigger(
            trigger: .drag,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.Safari", browserURL: allowedSite, cursorCategory: .arrow)
        )
        XCTAssertTrue(safariAllowed.allowed)

        // includeOnly mode
        let includeConfig = PolicyConfiguration(
            appRuleMode: .includeOnly,
            appRules: [
                AppRule(bundleIdentifier: "com.apple.Safari", mode: .includeOnly, grabStrategyOverride: .keyboardCopy)
            ]
        )
        let includePipeline = PolicyPipeline(configuration: includeConfig)

        let safariInclude = await includePipeline.shouldTrigger(
            trigger: .drag,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.Safari", cursorCategory: .iBeam)
        )
        XCTAssertTrue(safariInclude.allowed)
        XCTAssertEqual(safariInclude.grabStrategies, [.keyboardCopy])

        let mailInclude = await includePipeline.shouldTrigger(
            trigger: .drag,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.mail", cursorCategory: .iBeam)
        )
        XCTAssertFalse(mailInclude.allowed)
    }

    func testFilterActionsEvaluatesAllRequirementsOptionsAppsAndRegex() throws {
        let pipeline = PolicyPipeline()
        let url = try XCTUnwrap(URL(string: "https://example.com/docs"))
        let context = SelectionContext(
            text: "https://example.com/docs",
            html: "<b>https://example.com/docs</b>",
            environment: EnvironmentContext(bundleIdentifier: "com.apple.Safari"),
            extracted: ExtractedData(
                urls: [url],
                emails: ["team@example.com"],
                paths: ["/tmp/spec.md"],
                isUrl: true
            ),
            canCopy: true,
            canCut: false,
            canPaste: true,
            hasFormatting: true
        )

        let actions: [ActionDefinition] = [
            ActionDefinition(
                id: "ext.all14",
                extensionIdentifier: "ext",
                actionIdentifier: "all14",
                title: "All 14",
                kind: .builtIn(.copy),
                requirements: [
                    .keyword(.text), .keyword(.copy), .negatedKeyword(.cut), .keyword(.paste),
                    .keyword(.formatting), .keyword(.url), .keyword(.isurl), .keyword(.httpurl),
                    .keyword(.urls), .keyword(.httpurls), .keyword(.email), .keyword(.emails),
                    .keyword(.path), .keyword(.html),
                    .optionEquals(optionId: "mode", value: "fast", negated: false),
                    .optionFlag(optionId: "beta", negated: false)
                ],
                includedApps: ["com.apple.*"],
                regularExpression: #"^https://example\.com/\w+$"#
            ),
            ActionDefinition(
                id: "ext.excludedApp",
                extensionIdentifier: "ext",
                actionIdentifier: "excluded",
                title: "Excluded",
                kind: .builtIn(.copy),
                excludedApps: ["com.apple.Safari"]
            ),
            ActionDefinition(
                id: "ext.regexFail",
                extensionIdentifier: "ext",
                actionIdentifier: "regexFail",
                title: "Regex Fail",
                kind: .builtIn(.copy),
                regularExpression: #"^\d+$"#
            ),
            ActionDefinition(
                id: "ext.invalidRegex",
                extensionIdentifier: "ext",
                actionIdentifier: "invalidRegex",
                title: "Invalid Regex",
                kind: .builtIn(.copy),
                regularExpression: "[unclosed"
            ),
            ActionDefinition(
                id: "ext.optionFail",
                extensionIdentifier: "ext",
                actionIdentifier: "optionFail",
                title: "Option Fail",
                kind: .builtIn(.copy),
                requirements: [.optionEquals(optionId: "mode", value: "slow", negated: false)]
            )
        ]

        let options: [String: [String: OptionValueModel]] = [
            "ext": [
                "mode": .string("fast"),
                "beta": .bool(true)
            ]
        ]

        let filtered = pipeline.filterActions(actions, for: context, optionValuesByCanonical: options)
        XCTAssertEqual(filtered.map(\.id), ["ext.all14"])
    }

    func testChromiumAndElectronCatalogManifestsAndLenientCursors() async {
        let pipeline = PolicyPipeline(configuration: PolicyConfiguration())

        let chromiumApps = [
            "com.google.Chrome",
            "com.google.Chrome.app.Default-abc123",
            "com.brave.Browser",
            "com.brave.Browser.app.Default-xyz",
            "com.microsoft.edgemac",
            "com.microsoft.edgemac.app.Default-web",
            "company.thebrowser.Browser",
            "com.vivaldi.Vivaldi",
            "com.operasoftware.Opera"
        ]
        for bundleID in chromiumApps {
            XCTAssertTrue(BuiltInPolicyCatalog.isChromiumApp(bundleIdentifier: bundleID), bundleID)
            XCTAssertTrue(BuiltInPolicyCatalog.isKnownBrowser(bundleIdentifier: bundleID), bundleID)
            XCTAssertTrue(BuiltInPolicyCatalog.requiresEnhancedAccessibilityActivation(bundleIdentifier: bundleID), bundleID)
            let eval = await pipeline.evaluate(
                trigger: .multiClick,
                environment: EnvironmentContext(bundleIdentifier: bundleID, cursorCategory: .pointingHand)
            )
            XCTAssertTrue(eval.decision.allowed, bundleID)
            XCTAssertTrue(eval.manifest.requiresEnhancedAccessibilityActivation, bundleID)
        }

        let electronApps = [
            "com.microsoft.VSCode",
            "com.todesktop.230313mzl4w4u92", // Cursor
            "com.todesktop.customapp",       // Generic ToDesktop Electron wrapper
            "com.electron.mytool",           // Generic Electron bundle prefix
            "com.exafunction.windsurf",
            "com.tinyspeck.slackmacgap",     // Slack
            "com.hnc.discord",
            "com.linear",
            "md.obsidian",
            "notion.id"
        ]
        for bundleID in electronApps {
            XCTAssertTrue(BuiltInPolicyCatalog.isElectronApp(bundleIdentifier: bundleID), bundleID)
            XCTAssertTrue(BuiltInPolicyCatalog.requiresEnhancedAccessibilityActivation(bundleIdentifier: bundleID), bundleID)
            let eval = await pipeline.evaluate(
                trigger: .drag,
                environment: EnvironmentContext(bundleIdentifier: bundleID, cursorCategory: .arrow)
            )
            XCTAssertTrue(eval.decision.allowed, "Expected lenient arrow selection for \(bundleID)")
            XCTAssertTrue(eval.manifest.isLenientCursorApp, bundleID)
            XCTAssertTrue(eval.manifest.requiresEnhancedAccessibilityActivation, bundleID)
        }

        for nativeApp in ["com.apple.Safari", "com.apple.TextEdit", "com.apple.Terminal", "org.mozilla.firefox"] {
            XCTAssertFalse(BuiltInPolicyCatalog.requiresEnhancedAccessibilityActivation(bundleIdentifier: nativeApp), nativeApp)
            let manifest = BuiltInPolicyCatalog.manifest(for: nativeApp)
            XCTAssertFalse(manifest.requiresEnhancedAccessibilityActivation, nativeApp)
        }
    }

    func testPolicyPipelineAllowsOutOfBoundsReleaseWhenInitialCursorWasIBeam() async {
        let pipeline = PolicyPipeline(configuration: PolicyConfiguration())

        // Strict non-lenient app (e.g. uncatalogued Electron app or TextEdit):
        // mouseUp landed on `.pointingHand` (floating Quote button) or `.arrow` (blank right margin),
        // but the drag started on `.iBeam` -> must be allowed.
        for releaseCursor in [CursorCategory.arrow, .pointingHand] {
            let allowedEval = await pipeline.evaluate(
                trigger: .drag,
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.antigravity",
                    cursorCategory: releaseCursor,
                    initialCursorCategory: .iBeam
                )
            )
            XCTAssertTrue(allowedEval.decision.allowed, "Expected initial .iBeam to permit release cursor \(releaseCursor)")
        }

        // Without initial .iBeam (nil or .arrow), arrow/pointingHand drag in strict app stays blocked.
        for initialCursor in [nil, CursorCategory.arrow] {
            let blockedEval = await pipeline.evaluate(
                trigger: .drag,
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.antigravity",
                    cursorCategory: .arrow,
                    initialCursorCategory: initialCursor
                )
            )
            XCTAssertFalse(blockedEval.decision.allowed)
            XCTAssertEqual(blockedEval.stages.last?.stage, .probe)
        }
    }
}
