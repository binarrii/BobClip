import AppKit
import BobClipCore
@testable import SelectionEngine
import XCTest

private final class MockAccessibilityInspector: AccessibilityInspecting, @unchecked Sendable {
    var probeResult: AccessibilityProbeResult
    var onTriggerEditCopy: @Sendable () async -> Bool

    init(
        probeResult: AccessibilityProbeResult,
        onTriggerEditCopy: @escaping @Sendable () async -> Bool = { false }
    ) {
        self.probeResult = probeResult
        self.onTriggerEditCopy = onTriggerEditCopy
    }

    func probeFocusedSelection(
        processIdentifier: Int32?,
        timeout: TimeInterval,
        maxDepth: Int,
        maxElementVisits: Int
    ) async -> AccessibilityProbeResult {
        probeResult
    }

    func triggerEditCopyMenuItem(processIdentifier: Int32?) async -> Bool {
        await onTriggerEditCopy()
    }
}

private final class MockKeyEventPoster: KeyEventPosting, @unchecked Sendable {
    var onPostCopy: @Sendable () async -> Bool

    init(onPostCopy: @escaping @Sendable () async -> Bool = { false }) {
        self.onPostCopy = onPostCopy
    }

    func postCopyShortcut() async -> Bool {
        await onPostCopy()
    }
}

final class SelectionGrabEngineTests: XCTestCase {
    func testAccessibilityGrabSuccessAndCapabilities() async throws {
        let pasteboardBackend = InMemoryPasteboardBackend()
        let pasteboard = PasteboardController(backend: pasteboardBackend)
        let inspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "https://swift.org",
                selectionBounds: ScreenRect(x: 100, y: 200, width: 120, height: 22),
                axRole: "AXTextArea",
                isEditable: true,
                isSecure: false,
                windowTitle: "Notes",
                hasRichAttributes: true,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            )
        )

        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: inspector,
            keyPoster: MockKeyEventPoster()
        )

        let grabbed = try await engine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit"),
            cancellation: CancellationToken()
        )
        let context = try XCTUnwrap(grabbed)

        XCTAssertEqual(context.text, "https://swift.org")
        XCTAssertEqual(context.grabStrategy, .accessibility)
        XCTAssertEqual(context.selectionBounds, ScreenRect(x: 100, y: 200, width: 120, height: 22))
        XCTAssertTrue(context.canCopy)
        XCTAssertTrue(context.canCut)
        XCTAssertTrue(context.canPaste)
        XCTAssertTrue(context.hasFormatting)
        XCTAssertTrue(context.extracted.isHttpUrl)
        XCTAssertEqual(context.environment.windowTitle, "Notes")
    }

    func testSecureFieldAndDenyFormattingBehavior() async throws {
        let pasteboard = PasteboardController(backend: InMemoryPasteboardBackend())
        let secureInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "super-secret",
                axRole: "AXTextField",
                axSubrole: "AXSecureTextField",
                isSecure: true
            )
        )
        let secureEngine = SelectionGrabEngine(pasteboard: pasteboard, accessibility: secureInspector)
        let secureResult = try await secureEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.Safari"),
            cancellation: CancellationToken()
        )
        XCTAssertNil(secureResult)

        // AXTextField strips formatting (`deny-formatting`)
        let textFieldInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "plain input",
                axRole: "AXTextField",
                hasRichAttributes: true
            )
        )
        let textFieldEngine = SelectionGrabEngine(pasteboard: pasteboard, accessibility: textFieldInspector)
        let grabbedField = try await textFieldEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.accessibility],
            environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit"),
            cancellation: CancellationToken()
        )
        let textFieldResult = try XCTUnwrap(grabbedField)
        XCTAssertFalse(textFieldResult.hasFormatting)
    }

    func testPasteboardStrategySnapshotsAndRestoresUserClipboard() async throws {
        let backend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("Original User Clipboard".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: backend)

        let inspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXWebArea",
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: false,
                    canPaste: false,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                await backend.simulateCopy(
                    text: "Selected Phrase",
                    html: "<b>Selected Phrase</b>"
                )
                return true
            }
        )

        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: inspector,
            keyPoster: MockKeyEventPoster(),
            configuration: SelectionGrabEngine.Configuration(pasteboardRestoreDelay: 0.02)
        )

        let grabbed = try await engine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.accessibility, .pasteboard],
            environment: EnvironmentContext(bundleIdentifier: "md.obsidian"),
            cancellation: CancellationToken()
        )
        let context = try XCTUnwrap(grabbed)

        XCTAssertEqual(context.text, "Selected Phrase")
        XCTAssertEqual(context.html, "<b>Selected Phrase</b>")
        XCTAssertEqual(context.grabStrategy, .pasteboard)
        XCTAssertTrue(context.hasFormatting)

        await engine.waitForPendingPasteboardRestores()
        let restoredText = await pasteboard.readText()
        XCTAssertEqual(restoredText, "Original User Clipboard")
    }

    func testKeyboardCopyRequiresEditMenuWhereasBlindKeyboardDoesNot() async throws {
        let backend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("Before".utf8)
                ])
            ],
            initialChangeCount: 5
        )
        let pasteboard = PasteboardController(backend: backend)

        // No Edit -> Copy menu item available
        let inspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    hasEditCopyMenuItem: false,
                    editCopyMenuItemEnabled: false
                )
            )
        )
        let keyPoster = MockKeyEventPoster {
            await backend.simulateCopy(text: "Blindly Copied")
            return true
        }
        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: inspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardRestoreDelay: 0.01)
        )

        // keyboardCopy skips when Edit->Copy menu item is missing
        let kbOnly = try await engine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.keyboardCopy],
            environment: EnvironmentContext(bundleIdentifier: "com.figma.Desktop"),
            cancellation: CancellationToken()
        )
        XCTAssertNil(kbOnly)

        // blindKeyboard succeeds without Edit->Copy menu item
        let blindGrabbed = try await engine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.keyboardCopy, .blindKeyboard],
            environment: EnvironmentContext(bundleIdentifier: "com.apple.Spotlight"),
            cancellation: CancellationToken()
        )
        let blind = try XCTUnwrap(blindGrabbed)
        XCTAssertEqual(blind.text, "Blindly Copied")
        XCTAssertEqual(blind.grabStrategy, .blindKeyboard)

        await engine.waitForPendingPasteboardRestores()
        let afterRestore = await pasteboard.readText()
        XCTAssertEqual(afterRestore, "Before")
    }

    func testNoArchiveAppDoesNotRestorePasteboard() async throws {
        let backend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("User Clip".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: backend)
        let inspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                capabilities: AccessibilityCapabilities(hasEditCopyMenuItem: true, editCopyMenuItemEnabled: true)
            )
        )
        let keyPoster = MockKeyEventPoster {
            await backend.simulateCopy(text: "Vault Item")
            return true
        }
        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: inspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardRestoreDelay: 0.01)
        )

        let grabbed = try await engine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.keyboardCopy],
            environment: EnvironmentContext(bundleIdentifier: "org.keepassxc.keepassxc"),
            cancellation: CancellationToken()
        )
        let result = try XCTUnwrap(grabbed)
        XCTAssertEqual(result.text, "Vault Item")
        await engine.waitForPendingPasteboardRestores()
        // For no-archive apps, BobClip does not archive/restore pasteboard
        let current = await pasteboard.readText()
        XCTAssertEqual(current, "Vault Item")
    }

    func testMaxSelectionLengthGuardAndCancellation() async throws {
        let pasteboard = PasteboardController(backend: InMemoryPasteboardBackend())
        let inspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(selectedText: String(repeating: "z", count: 500))
        )
        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: inspector,
            keyPoster: MockKeyEventPoster {
                XCTFail("Should not fall back to Cmd+C when selection exceeded maxSelectionTextLength")
                return false
            },
            configuration: SelectionGrabEngine.Configuration(maxSelectionTextLength: 100)
        )

        let oversized = try await engine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit"),
            cancellation: CancellationToken()
        )
        XCTAssertNil(oversized)

        // Pre-cancelled token throws CancellationError
        let token = CancellationToken()
        token.cancel()
        do {
            _ = try await engine.grabSelection(
                trigger: .drag,
                preferredStrategies: [.accessibility],
                environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit"),
                cancellation: token
            )
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // expected
        }
    }

    func testStrategyFallbackTimeoutAndMidPollCancellation() async throws {
        XCTAssertEqual(SelectionGrabEngine.Configuration.hardMaxSelectionLengthBytes, 10 * 1024 * 1024)

        let backend = InMemoryPasteboardBackend(initialChangeCount: 1)
        let pasteboard = PasteboardController(backend: backend)
        let inspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                // Simulate Edit->Copy failing to update pasteboard so pasteboard strategy times out
                true
            }
        )
        let keyPoster = MockKeyEventPoster {
            await backend.simulateCopy(text: "Recovered via Cmd+C")
            return true
        }

        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: inspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(
                pasteboardPollTimeout: 0.04,
                pasteboardPollInterval: 0.01,
                pasteboardRestoreDelay: 0.01
            )
        )

        let grabbed = try await engine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.accessibility, .pasteboard, .keyboardCopy],
            environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit"),
            cancellation: CancellationToken()
        )
        let context = try XCTUnwrap(grabbed)
        XCTAssertEqual(context.text, "Recovered via Cmd+C")
        XCTAssertEqual(context.grabStrategy, .keyboardCopy)
        await engine.waitForPendingPasteboardRestores()

        // Mid-poll cancellation on an isolated pasteboard
        let cancelPasteboard = PasteboardController(backend: InMemoryPasteboardBackend())
        let silentPoster = MockKeyEventPoster { true }
        let cancelEngine = SelectionGrabEngine(
            pasteboard: cancelPasteboard,
            accessibility: inspector,
            keyPoster: silentPoster,
            configuration: SelectionGrabEngine.Configuration(
                pasteboardPollTimeout: 0.5,
                pasteboardPollInterval: 0.01
            )
        )
        let midToken = CancellationToken()
        Task {
            try? await Task.sleep(nanoseconds: 25_000_000)
            midToken.cancel()
        }
        do {
            _ = try await cancelEngine.grabSelection(
                trigger: .drag,
                preferredStrategies: [.blindKeyboard],
                environment: EnvironmentContext(bundleIdentifier: "com.apple.Spotlight"),
                cancellation: midToken
            )
            XCTFail("Expected CancellationError mid-poll")
        } catch is CancellationError {
            // expected
        }
    }

    func testEnhancedAccessibilityActivationPrefersManualForElectronAndFallsBackToEnhancedForChromium() async {
        // 1. Electron apps (VS Code, Cursor, Slack): prefers AXManualAccessibility and never touches AXEnhancedUserInterface once text is recovered.
        for bundleID in ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.tinyspeck.slackmacgap"] {
            var writtenAttributes: [String] = []
            var manualEnabled = false
            var waitCount = 0

            let result = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
                bundleIdentifier: bundleID,
                initialSelectedText: nil,
                hasEnhancedUserInterface: false,
                readBool: { attr in
                    attr == "AXManualAccessibility" ? manualEnabled : false
                },
                setBool: { attr, value in
                    writtenAttributes.append(attr)
                    if attr == "AXManualAccessibility" {
                        manualEnabled = value
                        return true
                    }
                    return true
                },
                reprobe: { () -> String? in
                    // Simulate Electron populating AXSelectedText on the 2nd retry after brief IPC yields.
                    (manualEnabled && waitCount >= 2) ? "serendipity" : nil
                },
                retryWait: { _ in
                    waitCount += 1
                    return true
                },
                hasTimeRemaining: { true }
            )

            XCTAssertEqual(result.payload, "serendipity", "Failed for \(bundleID)")
            XCTAssertEqual(result.activatedAttribute, "AXManualAccessibility", "Failed for \(bundleID)")
            XCTAssertEqual(writtenAttributes, ["AXManualAccessibility"], "Should not set AXEnhancedUserInterface for \(bundleID)")
            XCTAssertFalse(result.hasEnhancedUserInterface)
            XCTAssertEqual(waitCount, 2)
        }

        // 1b. Electron app where AXManualAccessibility succeeds (or is already enabled) on an empty selection
        // must NEVER escalate to AXEnhancedUserInterface (avoiding VoiceOver/window-animation side effects).
        for (alreadyManual, expectedWrites) in [(false, ["AXManualAccessibility"]), (true, [] as [String])] {
            var writtenAttributes: [String] = []
            var manualState = alreadyManual
            var waitCount = 0

            let emptyResult = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
                bundleIdentifier: "com.microsoft.VSCode",
                initialSelectedText: nil,
                hasEnhancedUserInterface: false,
                maxRetryAttempts: 2,
                readBool: { attr in
                    attr == "AXManualAccessibility" ? manualState : false
                },
                setBool: { attr, value in
                    writtenAttributes.append(attr)
                    if attr == "AXManualAccessibility" {
                        manualState = value
                        return true
                    }
                    return true
                },
                reprobe: { () -> String? in nil },
                retryWait: { _ in
                    waitCount += 1
                    return true
                },
                hasTimeRemaining: { true }
            )

            XCTAssertNil(emptyResult.payload)
            XCTAssertFalse(emptyResult.hasEnhancedUserInterface)
            XCTAssertEqual(writtenAttributes, expectedWrites)
            XCTAssertEqual(waitCount, alreadyManual ? 0 : 2)
        }

        // 1c. Legacy Electron rejecting AXManualAccessibility falls back to AXEnhancedUserInterface.
        do {
            var writtenAttributes: [String] = []
            var enhancedState = false
            let legacyResult = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
                bundleIdentifier: "com.tinyspeck.slackmacgap",
                initialSelectedText: nil,
                hasEnhancedUserInterface: false,
                readBool: { _ in false },
                setBool: { attr, value in
                    writtenAttributes.append(attr)
                    if attr == "AXManualAccessibility" { return false }
                    if attr == "AXEnhancedUserInterface" {
                        enhancedState = value
                        return true
                    }
                    return false
                },
                reprobe: { () -> String? in enhancedState ? "legacy-word" : nil },
                retryWait: { _ in true },
                hasTimeRemaining: { true }
            )
            XCTAssertEqual(legacyResult.payload, "legacy-word")
            XCTAssertEqual(legacyResult.activatedAttribute, "AXEnhancedUserInterface")
            XCTAssertEqual(writtenAttributes, ["AXManualAccessibility", "AXEnhancedUserInterface"])
            XCTAssertTrue(legacyResult.hasEnhancedUserInterface)
        }

        // 2. Chromium browsers (Chrome, Brave, Edge, Arc): when AXManualAccessibility is unsupported,
        // falls back to AXEnhancedUserInterface and recovers AXSelectedText.
        for bundleID in ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser"] {
            var writtenAttributes: [String] = []
            var enhancedEnabled = false

            let result = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
                bundleIdentifier: bundleID,
                initialSelectedText: nil,
                hasEnhancedUserInterface: false,
                readBool: { attr in
                    attr == "AXEnhancedUserInterface" ? enhancedEnabled : false
                },
                setBool: { attr, value in
                    writtenAttributes.append(attr)
                    if attr == "AXManualAccessibility" {
                        return false // Simulate Chromium build rejecting AXManualAccessibility
                    }
                    if attr == "AXEnhancedUserInterface" {
                        enhancedEnabled = value
                        return true
                    }
                    return false
                },
                reprobe: { () -> String? in
                    enhancedEnabled ? "划词翻译" : nil
                },
                retryWait: { _ in true },
                hasTimeRemaining: { true }
            )

            XCTAssertEqual(result.payload, "划词翻译", "Failed for \(bundleID)")
            XCTAssertEqual(result.activatedAttribute, "AXEnhancedUserInterface", "Failed for \(bundleID)")
            XCTAssertEqual(writtenAttributes, ["AXManualAccessibility", "AXEnhancedUserInterface"])
            XCTAssertTrue(result.hasEnhancedUserInterface)
        }

        // 2b. Progressive polling stops immediately when retryWait reports insufficient deadline budget.
        do {
            var reprobeCalls = 0
            let budgetStopped = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
                bundleIdentifier: "com.google.Chrome",
                initialSelectedText: nil,
                hasEnhancedUserInterface: false,
                maxRetryAttempts: 3,
                readBool: { _ in false },
                setBool: { attr, _ in attr == "AXEnhancedUserInterface" },
                reprobe: { () -> String? in
                    reprobeCalls += 1
                    return nil
                },
                retryWait: { _ in false },
                hasTimeRemaining: { true }
            )
            XCTAssertNil(budgetStopped.payload)
            XCTAssertEqual(reprobeCalls, 1)
            XCTAssertTrue(budgetStopped.hasEnhancedUserInterface)
        }

        // 3. Initial text already available in Chrome -> never mutates AX attributes.
        var writesWhenTextPresent = 0
        let alreadyFound = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
            bundleIdentifier: "com.google.Chrome",
            initialSelectedText: "already-here",
            hasEnhancedUserInterface: false,
            readBool: { _ in false },
            setBool: { _, _ in
                writesWhenTextPresent += 1
                return true
            },
            reprobe: { () -> String? in nil },
            retryWait: { _ in true },
            hasTimeRemaining: { true }
        )
        XCTAssertEqual(writesWhenTextPresent, 0)
        XCTAssertNil(alreadyFound.activatedAttribute)

        // 4. Native macOS apps -> NEVER mutates AXManualAccessibility or AXEnhancedUserInterface.
        for nativeBundle in ["com.apple.Safari", "com.apple.TextEdit", "com.apple.dt.Xcode", nil] {
            var nativeWrites = 0
            let nativeResult = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
                bundleIdentifier: nativeBundle,
                initialSelectedText: nil,
                hasEnhancedUserInterface: false,
                readBool: { _ in false },
                setBool: { _, _ in
                    nativeWrites += 1
                    return true
                },
                reprobe: { () -> String? in "should-not-run" },
                retryWait: { _ in true },
                hasTimeRemaining: { true }
            )
            XCTAssertEqual(nativeWrites, 0, "Native app \(nativeBundle ?? "nil") must never be mutated")
            XCTAssertNil(nativeResult.payload)
            XCTAssertNil(nativeResult.activatedAttribute)
        }

        // 5. Already-enabled AXEnhancedUserInterface is not redundantly rewritten, and expired deadline exits immediately.
        var redundantWrites = 0
        let alreadyEnhanced = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
            bundleIdentifier: "com.google.Chrome",
            initialSelectedText: nil,
            hasEnhancedUserInterface: true,
            readBool: { _ in true },
            setBool: { _, _ in
                redundantWrites += 1
                return true
            },
            reprobe: { () -> String? in nil },
            retryWait: { _ in true },
            hasTimeRemaining: { true }
        )
        XCTAssertEqual(redundantWrites, 0)
        XCTAssertTrue(alreadyEnhanced.hasEnhancedUserInterface)

        var expiredWrites = 0
        let expiredResult = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
            bundleIdentifier: "com.google.Chrome",
            initialSelectedText: nil,
            hasEnhancedUserInterface: false,
            readBool: { _ in false },
            setBool: { _, _ in
                expiredWrites += 1
                return true
            },
            reprobe: { () -> String? in "late" },
            retryWait: { _ in true },
            hasTimeRemaining: { false }
        )
        XCTAssertEqual(expiredWrites, 0)
        XCTAssertNil(expiredResult.payload)
    }

    func testSelectionGrabEngineForwardsBundleIdentifierToAccessibilityInspector() async throws {
        final class RecordingBundleInspector: AccessibilityInspecting, @unchecked Sendable {
            private let lock = NSLock()
            private var capturedBundleIDs: [String?] = []

            var recordedBundleIDs: [String?] { lock.withLock { capturedBundleIDs } }

            func probeFocusedSelection(
                processIdentifier: Int32?,
                timeout: TimeInterval,
                maxDepth: Int,
                maxElementVisits: Int
            ) async -> AccessibilityProbeResult {
                AccessibilityProbeResult()
            }

            func probeFocusedSelection(
                processIdentifier: Int32?,
                bundleIdentifier: String?,
                timeout: TimeInterval,
                maxDepth: Int,
                maxElementVisits: Int
            ) async -> AccessibilityProbeResult {
                lock.withLock { capturedBundleIDs.append(bundleIdentifier) }
                return AccessibilityProbeResult(
                    selectedText: "chromium-word",
                    axRole: "AXStaticText",
                    hasEnhancedAccessibility: BuiltInPolicyCatalog.requiresEnhancedAccessibilityActivation(bundleIdentifier: bundleIdentifier)
                )
            }

            func triggerEditCopyMenuItem(processIdentifier: Int32?) async -> Bool { false }
        }

        let inspector = RecordingBundleInspector()
        let engine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            accessibility: inspector
        )

        let grabbed = try await engine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: [.accessibility],
            environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome", processIdentifier: 1234),
            cancellation: CancellationToken()
        )
        let context = try XCTUnwrap(grabbed)
        XCTAssertEqual(context.text, "chromium-word")
        XCTAssertEqual(inspector.recordedBundleIDs, ["com.google.Chrome"])
    }

    func testBlockedAXRoleDoesNotSuppressChromeSelectionWhenTextOrEditCopyIsAvailable() async throws {
        // 1. Chrome focus sits on AXButton (e.g. clickable card / web app button), but AX selected text IS present.
        let directInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "serendipity",
                axRole: "AXButton",
                capabilities: AccessibilityCapabilities(canCopy: true)
            )
        )
        let directEngine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            accessibility: directInspector
        )
        let directGrabbed = try await directEngine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome"),
            cancellation: CancellationToken()
        )
        XCTAssertEqual(directGrabbed?.text, "serendipity")
        XCTAssertEqual(directGrabbed?.grabStrategy, .accessibility)

        // 2. Chrome focus sits on AXButton with no AXSelectedText, but Edit -> Copy is enabled:
        // must fall back to pasteboard copy and capture selected webpage word.
        let pbBackend = InMemoryPasteboardBackend(initialChangeCount: 1)
        let copyEnabledInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXButton",
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                await pbBackend.simulateCopy(text: "ChromeSelection")
                return true
            }
        )
        let pbEngine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: pbBackend),
            accessibility: copyEnabledInspector,
            configuration: SelectionGrabEngine.Configuration(pasteboardRestoreDelay: 0.01)
        )
        let pbGrabbed = try await pbEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome"),
            cancellation: CancellationToken()
        )
        XCTAssertEqual(pbGrabbed?.text, "ChromeSelection")
        XCTAssertEqual(pbGrabbed?.grabStrategy, .pasteboard)
        XCTAssertEqual(pbGrabbed?.canCopy, true)
        await pbEngine.waitForPendingPasteboardRestores()

        // 3. Chrome clicking a toolbar/button with NO text and Edit -> Copy disabled MUST still be suppressed.
        let emptyButtonInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXButton",
                capabilities: AccessibilityCapabilities(
                    canCopy: false,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: false
                )
            )
        )
        let emptyButtonEngine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            accessibility: emptyButtonInspector,
            keyPoster: MockKeyEventPoster {
                XCTFail("Should not fire blindKeyboard when Chrome button has no copyable selection")
                return false
            }
        )
        let suppressed = try await emptyButtonEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome"),
            cancellation: CancellationToken()
        )
        XCTAssertNil(suppressed)

        // 4. Native non-browser app clicking AXButton with no AXSelectedText stays suppressed.
        let nativeButtonEngine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            accessibility: copyEnabledInspector
        )
        let nativeSuppressed = try await nativeButtonEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit"),
            cancellation: CancellationToken()
        )
        XCTAssertNil(nativeSuppressed)
    }

    func testBlindKeyboardSuccessMarksCanCopyTrueAndForwardsMouseLocation() async throws {
        final class RecordingMouseInspector: AccessibilityInspecting, @unchecked Sendable {
            private let lock = NSLock()
            private var capturedLocations: [ScreenPoint?] = []

            var recordedLocations: [ScreenPoint?] { lock.withLock { capturedLocations } }

            func probeFocusedSelection(
                processIdentifier: Int32?,
                timeout: TimeInterval,
                maxDepth: Int,
                maxElementVisits: Int
            ) async -> AccessibilityProbeResult {
                AccessibilityProbeResult()
            }

            func probeFocusedSelection(
                processIdentifier: Int32?,
                bundleIdentifier: String?,
                mouseLocation: ScreenPoint?,
                timeout: TimeInterval,
                maxDepth: Int,
                maxElementVisits: Int
            ) async -> AccessibilityProbeResult {
                lock.withLock { capturedLocations.append(mouseLocation) }
                // Simulate stale Edit->Copy AXEnabled == false in Chrome before menu validation.
                return AccessibilityProbeResult(
                    selectedText: nil,
                    axRole: "AXWebArea",
                    capabilities: AccessibilityCapabilities(
                        canCopy: false,
                        hasEditCopyMenuItem: true,
                        editCopyMenuItemEnabled: false
                    )
                )
            }

            func triggerEditCopyMenuItem(processIdentifier: Int32?) async -> Bool { false }
        }

        let pbBackend = InMemoryPasteboardBackend(initialChangeCount: 1)
        let inspector = RecordingMouseInspector()
        let keyPoster = MockKeyEventPoster {
            await pbBackend.simulateCopy(text: "translated")
            return true
        }
        let engine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: pbBackend),
            accessibility: inspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardRestoreDelay: 0.01)
        )

        let expectedPoint = ScreenPoint(x: 412, y: 530)
        let grabbed = try await engine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.Chrome",
                mouseLocation: expectedPoint
            ),
            cancellation: CancellationToken()
        )
        let context = try XCTUnwrap(grabbed)
        XCTAssertEqual(context.text, "translated")
        XCTAssertEqual(context.grabStrategy, .blindKeyboard)
        XCTAssertTrue(context.canCopy, "Successful pasteboard/keyboard capture must mark canCopy=true")
        XCTAssertEqual(inspector.recordedLocations, [expectedPoint])
        await engine.waitForPendingPasteboardRestores()
    }

    func testDeepChromeDOMAncestorWalkReachesWebAreaAndSkipsGroupProbes() {
        // Simulate a 35-level deep React/GitHub Chrome DOM:
        // AXStaticText (0) -> 35x AXGroup (1...35) -> AXWebArea (36, holds selection) -> AXWindow (37)
        let webAreaIndex = 36
        var probedIndices: [Int] = []

        let result: String? = SystemAccessibilityInspector.findSelectionInAncestors(
            startingAt: 0,
            maxHops: 64,
            hasTimeRemaining: { true },
            parentOf: { idx in idx < 37 ? idx + 1 : nil },
            roleOf: { idx in
                if idx == webAreaIndex { return "AXWebArea" }
                if idx == 37 { return "AXWindow" }
                return "AXGroup"
            },
            extractFrom: { idx in
                probedIndices.append(idx)
                return idx == webAreaIndex ? "deep-dom-word" : nil
            }
        )

        XCTAssertEqual(result, "deep-dom-word")
        XCTAssertEqual(probedIndices, [webAreaIndex], "Should skip AXSelectedText IPC probes on all 35 intermediate AXGroup wrappers")

        // Also verify deadline guard stops traversal cleanly.
        var checks = 0
        let timedOut: String? = SystemAccessibilityInspector.findSelectionInAncestors(
            startingAt: 0,
            maxHops: 64,
            hasTimeRemaining: {
                checks += 1
                return checks <= 5
            },
            parentOf: { $0 + 1 },
            roleOf: { _ in "AXGroup" },
            extractFrom: { _ in "never-reached" }
        )
        XCTAssertNil(timedOut)
        XCTAssertEqual(checks, 6)
    }

    func testChromeAccessibilitySelectionMarksCanCopyTrueEvenWhenEditMenuReportsDisabled() async throws {
        let staleMenuInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "ephemeral",
                axRole: "AXWebArea",
                capabilities: AccessibilityCapabilities(
                    canCopy: false,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: false
                )
            )
        )
        let engine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            accessibility: staleMenuInspector
        )

        let grabbed = try await engine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome"),
            cancellation: CancellationToken()
        )
        let context = try XCTUnwrap(grabbed)
        XCTAssertEqual(context.text, "ephemeral")
        XCTAssertEqual(context.grabStrategy, .accessibility)
        XCTAssertTrue(context.canCopy, "Chrome AX selection must keep Copy available even when unvalidated Edit->Copy reports AXEnabled==false")
    }

    func testHitTestCandidatePointsAndFallbackRoleUpgradeHeuristics() {
        // Click / tiny movement (< 4pt): single endpoint only
        let clickPts = SystemAccessibilityInspector.hitTestCandidatePoints(
            mouseLocation: ScreenPoint(x: 200, y: 300),
            dragStartLocation: ScreenPoint(x: 202, y: 301)
        )
        XCTAssertEqual(clickPts, [ScreenPoint(x: 200, y: 300)])

        // Short drag (4pt <= dist < 12pt): [end, start]
        let shortDragPts = SystemAccessibilityInspector.hitTestCandidatePoints(
            mouseLocation: ScreenPoint(x: 208, y: 300),
            dragStartLocation: ScreenPoint(x: 200, y: 300)
        )
        XCTAssertEqual(shortDragPts, [ScreenPoint(x: 208, y: 300), ScreenPoint(x: 200, y: 300)])

        // Wide out-of-bounds drag (>= 12pt): [end, start, midpoint]
        let wideDragPts = SystemAccessibilityInspector.hitTestCandidatePoints(
            mouseLocation: ScreenPoint(x: 680, y: 300),
            dragStartLocation: ScreenPoint(x: 200, y: 300)
        )
        XCTAssertEqual(wideDragPts, [
            ScreenPoint(x: 680, y: 300),
            ScreenPoint(x: 200, y: 300),
            ScreenPoint(x: 440, y: 300)
        ])

        // Fallback role upgrade: blocked AXButton (e.g. Quote overlay at mouseUp) upgrades to content role
        XCTAssertTrue(SystemAccessibilityInspector.shouldPreferHitFallback(currentFallbackRole: nil, candidateHitRole: "AXStaticText"))
        XCTAssertTrue(SystemAccessibilityInspector.shouldPreferHitFallback(currentFallbackRole: "AXButton", candidateHitRole: "AXStaticText"))
        XCTAssertTrue(SystemAccessibilityInspector.shouldPreferHitFallback(currentFallbackRole: "AXToolbar", candidateHitRole: "AXGroup"))
        // All-blocked button drag does NOT upgrade
        XCTAssertFalse(SystemAccessibilityInspector.shouldPreferHitFallback(currentFallbackRole: "AXButton", candidateHitRole: "AXButton"))
        // Existing non-blocked focused text field is preserved
        XCTAssertFalse(SystemAccessibilityInspector.shouldPreferHitFallback(currentFallbackRole: "AXTextField", candidateHitRole: "AXGroup"))
    }

    func testSelectionGrabEngineForwardsDragStartLocationAndHandlesIBeamOverlayButtonFallback() async throws {
        // 1. Out-of-bounds mouseUp misses while dragStartLocation recovers selected text & bounds
        final class MultiPointAXInspector: AccessibilityInspecting, @unchecked Sendable {
            private let lock = NSLock()
            private var capturedPairs: [(end: ScreenPoint?, start: ScreenPoint?)] = []

            var recordedPairs: [(end: ScreenPoint?, start: ScreenPoint?)] {
                lock.withLock { capturedPairs }
            }

            func probeFocusedSelection(
                processIdentifier: Int32?,
                timeout: TimeInterval,
                maxDepth: Int,
                maxElementVisits: Int
            ) async -> AccessibilityProbeResult {
                AccessibilityProbeResult()
            }

            func probeFocusedSelection(
                processIdentifier: Int32?,
                bundleIdentifier: String?,
                mouseLocation: ScreenPoint?,
                dragStartLocation: ScreenPoint?,
                timeout: TimeInterval,
                maxDepth: Int,
                maxElementVisits: Int
            ) async -> AccessibilityProbeResult {
                lock.withLock { capturedPairs.append((mouseLocation, dragStartLocation)) }
                let points = SystemAccessibilityInspector.hitTestCandidatePoints(
                    mouseLocation: mouseLocation,
                    dragStartLocation: dragStartLocation
                )
                // Text spans x: 180...520; mouseUp at x=680 is out-of-bounds, but start/midpoint hits text.
                let hitInsideText = points.contains { $0.x >= 180 && $0.x <= 520 }
                if hitInsideText {
                    return AccessibilityProbeResult(
                        selectedText: "为什么浏览器和部分编辑器又不拦截箭头光标？",
                        selectionBounds: ScreenRect(x: 180, y: 290, width: 340, height: 24),
                        axRole: "AXWebArea",
                        capabilities: AccessibilityCapabilities(canCopy: true)
                    )
                }
                return AccessibilityProbeResult(selectedText: nil, axRole: "AXButton")
            }

            func triggerEditCopyMenuItem(processIdentifier: Int32?) async -> Bool { false }
        }

        let multiInspector = MultiPointAXInspector()
        let multiEngine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            accessibility: multiInspector
        )
        let startPt = ScreenPoint(x: 200, y: 300)
        let endPt = ScreenPoint(x: 680, y: 300)
        let grabbed = try await multiEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.antigravity",
                cursorCategory: .pointingHand,
                mouseLocation: endPt,
                mouseDownLocation: startPt,
                initialCursorCategory: .iBeam
            ),
            cancellation: CancellationToken()
        )
        let context = try XCTUnwrap(grabbed)
        XCTAssertEqual(context.text, "为什么浏览器和部分编辑器又不拦截箭头光标？")
        XCTAssertEqual(context.grabStrategy, .accessibility)
        XCTAssertEqual(context.selectionBounds, ScreenRect(x: 180, y: 290, width: 340, height: 24))
        XCTAssertEqual(multiInspector.recordedPairs.count, 1)
        XCTAssertEqual(multiInspector.recordedPairs.first?.end, endPt)
        XCTAssertEqual(multiInspector.recordedPairs.first?.start, startPt)

        // 2. Dormant Electron AX tree where mouseUp hits Quote AXButton (selectedText == nil),
        //    Edit -> Copy is enabled, and drag started on .iBeam -> falls back cleanly to pasteboard.
        let pbBackend = InMemoryPasteboardBackend(initialChangeCount: 1)
        let buttonOverlayInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXButton",
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                await pbBackend.simulateCopy(text: "RecoveredViaEditCopy")
                return true
            }
        )
        let pbEngine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: pbBackend),
            accessibility: buttonOverlayInspector,
            configuration: SelectionGrabEngine.Configuration(pasteboardRestoreDelay: 0.01)
        )
        let recovered = try await pbEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.antigravity",
                cursorCategory: .pointingHand,
                mouseLocation: endPt,
                mouseDownLocation: startPt,
                initialCursorCategory: .iBeam
            ),
            cancellation: CancellationToken()
        )
        XCTAssertEqual(recovered?.text, "RecoveredViaEditCopy")
        XCTAssertEqual(recovered?.grabStrategy, .pasteboard)
        await pbEngine.waitForPendingPasteboardRestores()

        // 3. Same AXButton probe WITHOUT initial .iBeam stays suppressed.
        let suppressedWithoutIBeam = try await pbEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.antigravity",
                cursorCategory: .arrow,
                mouseLocation: endPt,
                mouseDownLocation: startPt,
                initialCursorCategory: nil
            ),
            cancellation: CancellationToken()
        )
        XCTAssertNil(suppressedWithoutIBeam)
    }
}
