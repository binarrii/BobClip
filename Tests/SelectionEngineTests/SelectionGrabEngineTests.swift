import AppKit
import BobClipCore
import os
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

    func testEditableGateRejectsMenuBarFalsePositivesAndAllowsStaleDisabledEditableInputs() async throws {
        let pasteboard = PasteboardController(backend: InMemoryPasteboardBackend())

        // 1. Read-only webpage text in Chrome/Electron where Edit->Cut/Paste menu items report enabled:
        //    must NOT set canCut, canPaste, or isEditableField.
        let readOnlyWebInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "Static article paragraph",
                axRole: "AXWebArea",
                isEditable: false,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            )
        )
        let readOnlyEngine = SelectionGrabEngine(pasteboard: pasteboard, accessibility: readOnlyWebInspector)
        for bundleID in ["com.google.Chrome", "com.tinyspeck.slackmacgap", "com.apple.Safari"] {
            let grabbed = try await readOnlyEngine.grabSelection(
                trigger: .drag,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(bundleIdentifier: bundleID, cursorCategory: .iBeam),
                cancellation: CancellationToken()
            )
            let ctx = try XCTUnwrap(grabbed)
            XCTAssertTrue(ctx.canCopy)
            XCTAssertFalse(ctx.canCut, "Read-only selection in \(bundleID) must not enable Cut")
            XCTAssertFalse(ctx.canPaste, "Read-only selection in \(bundleID) must not enable Paste")
            XCTAssertFalse(ctx.environment.isEditableField)
        }

        // 2. Verified editable input where unvalidated Edit menu reports Cut/Paste disabled:
        //    must still enable canCut and canPaste for selected text.
        let editableInputInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "draft reply",
                axRole: "AXTextField",
                isEditable: true,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: false,
                    canPaste: false,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            )
        )
        let editableEngine = SelectionGrabEngine(pasteboard: pasteboard, accessibility: editableInputInspector)
        let grabbedEditable = try await editableEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let editableCtx = try XCTUnwrap(grabbedEditable)
        XCTAssertTrue(editableCtx.canCopy)
        XCTAssertTrue(editableCtx.canCut)
        XCTAssertTrue(editableCtx.canPaste)
        XCTAssertTrue(editableCtx.environment.isEditableField)
    }

    func testEmptySelectionFastPathSkipsCopyFallbackAndRespectsTriggerKinds() async throws {
        let pasteboard = PasteboardController(backend: InMemoryPasteboardBackend())
        let editCopyInvocations = OSAllocatedUnfairLock(initialState: 0)
        let keyCopyInvocations = OSAllocatedUnfairLock(initialState: 0)

        let emptyEditableInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                selectionBounds: ScreenRect(x: 320, y: 400, width: 2, height: 18),
                axRole: "AXTextField",
                isEditable: true,
                confirmedEmptySelection: true,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                editCopyInvocations.withLock { $0 += 1 }
                return false
            }
        )
        let keyPoster = MockKeyEventPoster {
            keyCopyInvocations.withLock { $0 += 1 }
            return false
        }
        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: emptyEditableInspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.25)
        )

        // Eligible empty-selection triggers (.hold, .addressBar, .manual) return empty-text Paste context immediately
        for trigger in [TriggerKind.hold, .addressBar, .manual] {
            let grabbed = try await engine.grabSelection(
                trigger: trigger,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.Chrome",
                    isAddressBarFocused: trigger == .addressBar,
                    cursorCategory: .iBeam,
                    mouseLocation: ScreenPoint(x: 325, y: 405)
                ),
                cancellation: CancellationToken()
            )
            let ctx = try XCTUnwrap(grabbed)
            XCTAssertEqual(ctx.text, "")
            XCTAssertFalse(ctx.canCopy)
            XCTAssertFalse(ctx.canCut)
            XCTAssertTrue(ctx.canPaste)
            XCTAssertTrue(ctx.environment.isEditableField)
            XCTAssertEqual(ctx.selectionBounds, ScreenRect(x: 320, y: 400, width: 2, height: 18))
        }
        XCTAssertEqual(editCopyInvocations.withLock { $0 }, 0, "Fast-path must not invoke Edit->Copy on confirmed empty input")
        XCTAssertEqual(keyCopyInvocations.withLock { $0 }, 0, "Fast-path must not post Cmd+C on confirmed empty input")

        // Non-eligible triggers (.drag, .multiClick, .shiftClick) must NOT emit an empty-selection context
        for trigger in [TriggerKind.drag, .multiClick, .shiftClick] {
            let result = try await engine.grabSelection(
                trigger: trigger,
                preferredStrategies: [.accessibility],
                environment: EnvironmentContext(bundleIdentifier: "com.google.Chrome", cursorCategory: .iBeam),
                cancellation: CancellationToken()
            )
            XCTAssertNil(result, "Empty selection on \(trigger.rawValue) must not pop up")
        }
    }

    func testTerminalAndNonAXCodeEditorSelectionPermissions() async throws {
        let pasteboard = PasteboardController(backend: InMemoryPasteboardBackend())

        // 1. Terminal (Terminal.app exposes AXTextArea + isEditable: true):
        //    - With selected text: read-only (no Cut, no Paste)
        //    - Empty selection on .hold: Paste only (no Cut, no Copy)
        let terminalSelectedInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "git status",
                axRole: "AXTextArea",
                isEditable: true,
                capabilities: AccessibilityCapabilities(canCopy: true, canCut: false, canPaste: true)
            )
        )
        let terminalSelectedEngine = SelectionGrabEngine(pasteboard: pasteboard, accessibility: terminalSelectedInspector)
        for termBundle in ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty"] {
            let grabbed = try await terminalSelectedEngine.grabSelection(
                trigger: .drag,
                preferredStrategies: [.accessibility],
                environment: EnvironmentContext(bundleIdentifier: termBundle, cursorCategory: .iBeam),
                cancellation: CancellationToken()
            )
            let ctx = try XCTUnwrap(grabbed)
            XCTAssertTrue(ctx.canCopy)
            XCTAssertFalse(ctx.canCut)
            XCTAssertFalse(ctx.canPaste)
            XCTAssertFalse(ctx.environment.isEditableField)
        }

        let terminalEmptyInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXTextArea",
                isEditable: false,
                confirmedEmptySelection: true,
                capabilities: AccessibilityCapabilities(canCopy: false, canCut: false, canPaste: true)
            )
        )
        let terminalEmptyEngine = SelectionGrabEngine(pasteboard: pasteboard, accessibility: terminalEmptyInspector)
        let grabbedTermHold = try await terminalEmptyEngine.grabSelection(
            trigger: .hold,
            preferredStrategies: [.accessibility],
            environment: EnvironmentContext(bundleIdentifier: "com.mitchellh.ghostty", cursorCategory: .arrow),
            cancellation: CancellationToken()
        )
        let termHoldCtx = try XCTUnwrap(grabbedTermHold)
        XCTAssertEqual(termHoldCtx.text, "")
        XCTAssertFalse(termHoldCtx.canCopy)
        XCTAssertFalse(termHoldCtx.canCut)
        XCTAssertTrue(termHoldCtx.canPaste)

        // 2. Non-AX code editor (JetBrains / Zed) with I-Beam + menu capabilities:
        //    allows Cut & Paste on selected text and Paste on empty .hold.
        let jetBrainsSelectedInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "let x = 1",
                axRole: "AXGroup",
                isEditable: false,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            )
        )
        let jbEngine = SelectionGrabEngine(pasteboard: pasteboard, accessibility: jetBrainsSelectedInspector)
        for editorBundle in ["com.jetbrains.intellij", "dev.zed.zed", "com.sublimetext.4"] {
            let grabbed = try await jbEngine.grabSelection(
                trigger: .drag,
                preferredStrategies: [.accessibility],
                environment: EnvironmentContext(bundleIdentifier: editorBundle, cursorCategory: .iBeam),
                cancellation: CancellationToken()
            )
            let ctx = try XCTUnwrap(grabbed)
            XCTAssertTrue(ctx.canCut, "Non-AX code editor \(editorBundle) should allow Cut on I-Beam selection")
            XCTAssertTrue(ctx.canPaste, "Non-AX code editor \(editorBundle) should allow Paste on I-Beam selection")
            XCTAssertTrue(ctx.environment.isEditableField)
        }
    }

    func testPasteboardHasContentReflectsEmptyPreGrabClipboardWhileRestorePending() async throws {
        let backend = InMemoryPasteboardBackend(initialItems: [], initialChangeCount: 1)
        let pasteboard = PasteboardController(backend: backend)
        let initiallyHasContent = await pasteboard.hasContent()
        XCTAssertFalse(initiallyHasContent)

        let inspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXTextArea",
                isEditable: true,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                await backend.simulateCopy(text: "Transient Grabbed Selection")
                return true
            }
        )
        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: inspector,
            configuration: SelectionGrabEngine.Configuration(pasteboardRestoreDelay: 0.15)
        )

        let grabbed = try await engine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.pasteboard],
            environment: EnvironmentContext(bundleIdentifier: "md.obsidian", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let ctx = try XCTUnwrap(grabbed)
        XCTAssertEqual(ctx.text, "Transient Grabbed Selection")
        XCTAssertTrue(ctx.canPaste)
        // Even though the transient Cmd+C text is still on the backend awaiting delayed restore,
        // hasContent() and hasVisibleText() must report the user's true empty pre-grab clipboard.
        let hasContentDuringPendingRestore = await pasteboard.hasContent()
        let hasVisibleTextDuringPendingRestore = await pasteboard.hasVisibleText()
        XCTAssertFalse(hasContentDuringPendingRestore)
        XCTAssertFalse(hasVisibleTextDuringPendingRestore)

        await engine.waitForPendingPasteboardRestores()
        let hasContentAfterRestore = await pasteboard.hasContent()
        let hasVisibleTextAfterRestore = await pasteboard.hasVisibleText()
        XCTAssertFalse(hasContentAfterRestore)
        XCTAssertFalse(hasVisibleTextAfterRestore)

        // Image-only and whitespace-only clipboards must report hasVisibleText() == false,
        // while visible text reports true.
        await backend.writeItems([
            PasteboardItemSnapshot(payloadsByType: ["public.png": Data([0x89, 0x50, 0x4E, 0x47])])
        ])
        let imageHasContent = await pasteboard.hasContent()
        let imageHasVisibleText = await pasteboard.hasVisibleText()
        XCTAssertTrue(imageHasContent)
        XCTAssertFalse(imageHasVisibleText)

        await pasteboard.writeText("   \n\t\u{200B} ", plainTextOnly: true)
        let whitespaceHasVisibleText = await pasteboard.hasVisibleText()
        XCTAssertFalse(whitespaceHasVisibleText)

        await pasteboard.writeText("hello", plainTextOnly: true)
        let textHasVisibleText = await pasteboard.hasVisibleText()
        XCTAssertTrue(textHasVisibleText)
    }

    func testDirectEditabilityRejectsChromiumViewsAXGroupAndAcceptsRealInputs() {
        // 1. Chromium/Electron Views AXGroup containers report AXValue & AXSelectedText as settable,
        //    yet are layout wrappers outside AXWebArea and must NEVER be treated as editable.
        let chromiumViewsGroup = SystemAccessibilityInspector.AXElementEditabilitySnapshot(
            role: "AXGroup",
            subrole: nil,
            isEnabled: true,
            axEditable: nil,
            axDOMEditable: nil,
            hasValidEditableAncestor: false,
            isValueSettable: true,
            isSelectedTextSettable: true
        )
        XCTAssertFalse(SystemAccessibilityInspector.evaluateDirectEditability(chromiumViewsGroup))

        for nonTextRole in ["AXScrollArea", "AXWebArea", "AXPopUpButton", "AXRadioButton", "AXStaticText"] {
            let nonText = SystemAccessibilityInspector.AXElementEditabilitySnapshot(
                role: nonTextRole,
                subrole: nil,
                isEnabled: true,
                axEditable: nil,
                axDOMEditable: nil,
                hasValidEditableAncestor: false,
                isValueSettable: true,
                isSelectedTextSettable: true
            )
            XCTAssertFalse(
                SystemAccessibilityInspector.evaluateDirectEditability(nonText),
                "\(nonTextRole) with settable AXValue must not be treated as editable"
            )
        }

        // 2. Real writable AXTextArea / AXTextField controls (e.g. Antigravity "Message input") are editable.
        let messageInput = SystemAccessibilityInspector.AXElementEditabilitySnapshot(
            role: "AXTextArea",
            subrole: nil,
            isEnabled: true,
            axEditable: nil,
            axDOMEditable: nil,
            hasValidEditableAncestor: true,
            isValueSettable: true,
            isSelectedTextSettable: true
        )
        XCTAssertTrue(SystemAccessibilityInspector.evaluateDirectEditability(messageInput))

        let nativeTextField = SystemAccessibilityInspector.AXElementEditabilitySnapshot(
            role: "AXTextField",
            subrole: nil,
            isEnabled: true,
            axEditable: nil,
            axDOMEditable: nil,
            hasValidEditableAncestor: false,
            isValueSettable: true,
            isSelectedTextSettable: nil
        )
        XCTAssertTrue(SystemAccessibilityInspector.evaluateDirectEditability(nativeTextField))

        // 3. Read-only AXTextArea (e.g. Console/Mail viewer) and disabled/secure/explicitly non-editable controls are rejected.
        let readOnlyTextArea = SystemAccessibilityInspector.AXElementEditabilitySnapshot(
            role: "AXTextArea",
            subrole: nil,
            isEnabled: true,
            axEditable: nil,
            axDOMEditable: nil,
            hasValidEditableAncestor: false,
            isValueSettable: false,
            isSelectedTextSettable: false
        )
        XCTAssertFalse(SystemAccessibilityInspector.evaluateDirectEditability(readOnlyTextArea))

        let secureField = SystemAccessibilityInspector.AXElementEditabilitySnapshot(
            role: "AXTextField",
            subrole: "AXSecureTextField",
            isEnabled: true,
            axEditable: true,
            axDOMEditable: true,
            hasValidEditableAncestor: true,
            isValueSettable: true,
            isSelectedTextSettable: true
        )
        XCTAssertFalse(SystemAccessibilityInspector.evaluateDirectEditability(secureField))

        let disabledInput = SystemAccessibilityInspector.AXElementEditabilitySnapshot(
            role: "AXTextField",
            subrole: nil,
            isEnabled: false,
            axEditable: true,
            axDOMEditable: true,
            hasValidEditableAncestor: true,
            isValueSettable: true,
            isSelectedTextSettable: true
        )
        XCTAssertFalse(SystemAccessibilityInspector.evaluateDirectEditability(disabledInput))

        let explicitFalseInsideEditable = SystemAccessibilityInspector.AXElementEditabilitySnapshot(
            role: "AXGroup",
            subrole: nil,
            isEnabled: true,
            axEditable: false,
            axDOMEditable: nil,
            hasValidEditableAncestor: true,
            isValueSettable: true,
            isSelectedTextSettable: true
        )
        XCTAssertFalse(SystemAccessibilityInspector.evaluateDirectEditability(explicitFalseInsideEditable))

        // 4. Child AXStaticText inside a web contenteditable element (with valid AXEditableAncestor) is editable.
        let contentEditableChild = SystemAccessibilityInspector.AXElementEditabilitySnapshot(
            role: "AXStaticText",
            subrole: nil,
            isEnabled: true,
            axEditable: nil,
            axDOMEditable: nil,
            hasValidEditableAncestor: true,
            isValueSettable: false,
            isSelectedTextSettable: false
        )
        XCTAssertTrue(SystemAccessibilityInspector.evaluateDirectEditability(contentEditableChild))
    }

    func testTargetEditabilityRejectsReadOnlyWebAreaSelectionWhenComposerRemainsFocused() {
        // 1. Antigravity/Electron chat: user selects read-only reply in AXWebArea while
        //    "Message input" remains AXFocusedUIElement. Selection bounds hit-test proves read-only.
        let readOnlyChatWithFocusedComposer = SystemAccessibilityInspector.AXTargetEditabilityInput(
            hasNonEmptySelection: true,
            selectedElementEditable: false,
            selectionBoundsHitEditable: false,
            pointerHitEditabilities: [],
            dragStartHitEditable: nil,
            focusedEditable: true,
            focusedEqualsSelected: false,
            focusedHasConfirmedEmptySelection: true,
            focusedBoundsIntersectsSelectionBounds: false,
            focusedMatchesAnyPointerHit: false,
            candidatePointsEmpty: false,
            focusedContainsMouseLocation: false,
            focusedIsTinyProxyWithNonBlockedHit: false
        )
        XCTAssertFalse(SystemAccessibilityInspector.evaluateTargetEditability(readOnlyChatWithFocusedComposer))

        // 2. Drag starts in read-only chat and releases over "Message input" without selectionBounds:
        //    dragStartHitEditable == false must keep it read-only.
        let dragFromReadOnlyOntoComposer = SystemAccessibilityInspector.AXTargetEditabilityInput(
            hasNonEmptySelection: true,
            selectedElementEditable: false,
            selectionBoundsHitEditable: nil,
            pointerHitEditabilities: [true, false],
            dragStartHitEditable: false,
            focusedEditable: true,
            focusedEqualsSelected: false,
            focusedHasConfirmedEmptySelection: true,
            focusedBoundsIntersectsSelectionBounds: nil,
            focusedMatchesAnyPointerHit: true,
            candidatePointsEmpty: false,
            focusedContainsMouseLocation: false,
            focusedIsTinyProxyWithNonBlockedHit: false
        )
        XCTAssertFalse(SystemAccessibilityInspector.evaluateTargetEditability(dragFromReadOnlyOntoComposer))

        // 3. Drag starts inside editable composer and drifts out to read-only margin:
        //    dragStartHitEditable == true keeps it editable.
        let dragOutOfComposer = SystemAccessibilityInspector.AXTargetEditabilityInput(
            hasNonEmptySelection: true,
            selectedElementEditable: false,
            selectionBoundsHitEditable: nil,
            pointerHitEditabilities: [false, true],
            dragStartHitEditable: true,
            focusedEditable: true,
            focusedEqualsSelected: false,
            focusedHasConfirmedEmptySelection: false,
            focusedBoundsIntersectsSelectionBounds: nil,
            focusedMatchesAnyPointerHit: true,
            candidatePointsEmpty: false,
            focusedContainsMouseLocation: false,
            focusedIsTinyProxyWithNonBlockedHit: false
        )
        XCTAssertTrue(SystemAccessibilityInspector.evaluateTargetEditability(dragOutOfComposer))

        // 4. Manual hotkey on read-only chat (no pointer points, no selectionBounds) while composer
        //    has confirmed empty selection must NOT misclassify as editable.
        let manualReadOnlyWithEmptyFocusedComposer = SystemAccessibilityInspector.AXTargetEditabilityInput(
            hasNonEmptySelection: true,
            selectedElementEditable: false,
            selectionBoundsHitEditable: nil,
            pointerHitEditabilities: [],
            dragStartHitEditable: nil,
            focusedEditable: true,
            focusedEqualsSelected: false,
            focusedHasConfirmedEmptySelection: true,
            focusedBoundsIntersectsSelectionBounds: nil,
            focusedMatchesAnyPointerHit: false,
            candidatePointsEmpty: true,
            focusedContainsMouseLocation: false,
            focusedIsTinyProxyWithNonBlockedHit: false
        )
        XCTAssertFalse(SystemAccessibilityInspector.evaluateTargetEditability(manualReadOnlyWithEmptyFocusedComposer))

        // 5. Manual hotkey on contenteditable selection verified via selectionBounds hit-test -> editable.
        let manualContentEditable = SystemAccessibilityInspector.AXTargetEditabilityInput(
            hasNonEmptySelection: true,
            selectedElementEditable: false,
            selectionBoundsHitEditable: true,
            pointerHitEditabilities: [],
            dragStartHitEditable: nil,
            focusedEditable: true,
            focusedEqualsSelected: false,
            focusedHasConfirmedEmptySelection: false,
            focusedBoundsIntersectsSelectionBounds: true,
            focusedMatchesAnyPointerHit: false,
            candidatePointsEmpty: true,
            focusedContainsMouseLocation: false,
            focusedIsTinyProxyWithNonBlockedHit: false
        )
        XCTAssertTrue(SystemAccessibilityInspector.evaluateTargetEditability(manualContentEditable))

        // 6. Empty selection Hold in read-only chat while composer is focused elsewhere -> not editable.
        let emptyHoldReadOnlyChat = SystemAccessibilityInspector.AXTargetEditabilityInput(
            hasNonEmptySelection: false,
            selectedElementEditable: false,
            selectionBoundsHitEditable: nil,
            pointerHitEditabilities: [false],
            dragStartHitEditable: nil,
            focusedEditable: true,
            focusedEqualsSelected: false,
            focusedHasConfirmedEmptySelection: false,
            focusedBoundsIntersectsSelectionBounds: nil,
            focusedMatchesAnyPointerHit: false,
            candidatePointsEmpty: false,
            focusedContainsMouseLocation: false,
            focusedIsTinyProxyWithNonBlockedHit: false
        )
        XCTAssertFalse(SystemAccessibilityInspector.evaluateTargetEditability(emptyHoldReadOnlyChat))

        // 7. Empty selection Manual hotkey inside focused composer (resting mouse omitted) -> editable.
        let emptyManualInComposer = SystemAccessibilityInspector.AXTargetEditabilityInput(
            hasNonEmptySelection: false,
            selectedElementEditable: false,
            selectionBoundsHitEditable: nil,
            pointerHitEditabilities: [],
            dragStartHitEditable: nil,
            focusedEditable: true,
            focusedEqualsSelected: false,
            focusedHasConfirmedEmptySelection: false,
            focusedBoundsIntersectsSelectionBounds: nil,
            focusedMatchesAnyPointerHit: false,
            candidatePointsEmpty: true,
            focusedContainsMouseLocation: false,
            focusedIsTinyProxyWithNonBlockedHit: false
        )
        XCTAssertTrue(SystemAccessibilityInspector.evaluateTargetEditability(emptyManualInComposer))
    }

    func testAntigravityAndDynamicElectronActivationAndNonPointerMouseOmission() async throws {
        // 1. Runtime bundle detection recognizes Electron apps (like Antigravity) by their embedded
        //    Electron Framework without forcing strict-cursor apps into lenient cursor rules.
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("BobClipElectronDetect-\(UUID().uuidString)", isDirectory: true)
        let fakeElectronBundle = tempRoot.appendingPathComponent("FakeElectron.app", isDirectory: true)
        let fakeNativeBundle = tempRoot.appendingPathComponent("FakeNative.app", isDirectory: true)
        let electronFW = fakeElectronBundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: electronFW, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fakeNativeBundle.appendingPathComponent("Contents/Frameworks", isDirectory: true), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        XCTAssertTrue(SystemAccessibilityInspector.bundleContainsElectronFramework(at: fakeElectronBundle))
        XCTAssertFalse(SystemAccessibilityInspector.bundleContainsElectronFramework(at: fakeNativeBundle))

        // 2. Unlisted Electron apps (such as Antigravity) detected at runtime via isElectronAppOverride
        //    activate AXManualAccessibility without escalating to AXEnhancedUserInterface.
        var setCalls: [String] = []
        let dynamicElectronActivation = await SystemAccessibilityInspector.activateEnhancedAccessibilityIfNeeded(
            bundleIdentifier: "com.google.antigravity",
            initialSelectedText: nil,
            hasEnhancedUserInterface: false,
            maxRetryAttempts: 0,
            isElectronAppOverride: true,
            readBool: { attr in attr == "AXManualAccessibility" ? false : nil },
            setBool: { attr, value in
                setCalls.append("\(attr)=\(value)")
                return attr == "AXManualAccessibility"
            },
            reprobe: { () -> String? in nil },
            retryWait: { _ in false },
            hasTimeRemaining: { true }
        )
        XCTAssertEqual(setCalls, ["AXManualAccessibility=true"])
        XCTAssertEqual(dynamicElectronActivation.activatedAttribute, "AXManualAccessibility")
        XCTAssertFalse(dynamicElectronActivation.hasEnhancedUserInterface)

        // 3. Non-pointer triggers (.manual, .appleScript, .urlScheme) omit resting mouseLocation when probing.
        final class CapturingLocationInspector: AccessibilityInspecting, @unchecked Sendable {
            private let lock = NSLock()
            private var pairs: [(mouse: ScreenPoint?, start: ScreenPoint?)] = []

            var recorded: [(mouse: ScreenPoint?, start: ScreenPoint?)] {
                lock.withLock { pairs }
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
                lock.withLock { pairs.append((mouseLocation, dragStartLocation)) }
                return AccessibilityProbeResult(
                    selectedText: "Selected",
                    axRole: "AXWebArea",
                    isEditable: false
                )
            }

            func triggerEditCopyMenuItem(processIdentifier: Int32?) async -> Bool { false }
        }

        let capturingInspector = CapturingLocationInspector()
        let engine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: InMemoryPasteboardBackend()),
            accessibility: capturingInspector
        )
        let restingPoint = ScreenPoint(x: 900, y: 120)
        let startPoint = ScreenPoint(x: 850, y: 120)
        for nonPointer in [TriggerKind.manual, .appleScript, .urlScheme] {
            _ = try await engine.grabSelection(
                trigger: nonPointer,
                preferredStrategies: [.accessibility],
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.antigravity",
                    mouseLocation: restingPoint,
                    mouseDownLocation: startPoint
                ),
                cancellation: CancellationToken()
            )
        }
        _ = try await engine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.accessibility],
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.antigravity",
                mouseLocation: restingPoint,
                mouseDownLocation: startPoint
            ),
            cancellation: CancellationToken()
        )
        let recorded = capturingInspector.recorded
        XCTAssertEqual(recorded.count, 4)
        for idx in 0..<3 {
            XCTAssertNil(recorded[idx].mouse, "Non-pointer trigger must not pass resting mouseLocation")
            XCTAssertNil(recorded[idx].start, "Non-pointer trigger must not pass dragStartLocation")
        }
        XCTAssertEqual(recorded[3].mouse, restingPoint)
        XCTAssertEqual(recorded[3].start, startPoint)
    }

    func testHoldAndShiftClickWithNoSelectionNeverSynthesizeCopyInCodeEditorsOrReadOnlyTargets() async throws {
        // Simulates VS Code / Antigravity / JetBrains / Sublime `emptySelectionClipboard` where
        // invoking Edit -> Copy or Cmd+C with no selection copies the entire current line (or "\n").
        let pbBackend = InMemoryPasteboardBackend(initialChangeCount: 1)
        let pasteboard = PasteboardController(backend: pbBackend)
        let editCopyCount = OSAllocatedUnfairLock(initialState: 0)
        let keyCopyCount = OSAllocatedUnfairLock(initialState: 0)

        let keyPoster = MockKeyEventPoster {
            keyCopyCount.withLock { $0 += 1 }
            await pbBackend.simulateCopy(text: "    let currentLine = 42\n")
            return true
        }

        // 1. `.hold` in Antigravity / VS Code editor with NO selection and confirmedEmptySelection == false:
        //    must NEVER invoke Edit->Copy or Cmd+C; must emit Paste-only context (canCopy=false, canCut=false, canPaste=true).
        let unconfirmedEditableInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXTextArea",
                isEditable: true,
                confirmedEmptySelection: false,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                editCopyCount.withLock { $0 += 1 }
                await pbBackend.simulateCopy(text: "    let currentLine = 42\n")
                return true
            }
        )
        let unconfirmedEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: unconfirmedEditableInspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
        )
        for bundleID in ["com.google.antigravity", "com.microsoft.VSCode", "com.sublimetext.4", "dev.zed.zed"] {
            let grabbed = try await unconfirmedEngine.grabSelection(
                trigger: .hold,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(bundleIdentifier: bundleID, cursorCategory: .iBeam),
                cancellation: CancellationToken()
            )
            let ctx = try XCTUnwrap(grabbed, "Hold in editable \(bundleID) should emit Paste-only context")
            XCTAssertEqual(ctx.text, "")
            XCTAssertFalse(ctx.canCopy, "Hold without selection must never enable Copy in \(bundleID)")
            XCTAssertFalse(ctx.canCut, "Hold without selection must never enable Cut in \(bundleID)")
            XCTAssertTrue(ctx.canPaste)
        }

        // 2. `.hold` in non-AX code editor override (JetBrains [.keyboardCopy]) and Terminal override (Ghostty [.blindKeyboard]):
        //    must NEVER post Cmd+C; must emit Paste-only context.
        let nonAXHoldInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXGroup",
                isEditable: false,
                confirmedEmptySelection: false,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                editCopyCount.withLock { $0 += 1 }
                await pbBackend.simulateCopy(text: "\n")
                return true
            }
        )
        let nonAXHoldEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: nonAXHoldInspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
        )
        let jbHold = try await nonAXHoldEngine.grabSelection(
            trigger: .hold,
            preferredStrategies: [.keyboardCopy],
            environment: EnvironmentContext(bundleIdentifier: "com.jetbrains.intellij", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let jbHoldCtx = try XCTUnwrap(jbHold)
        XCTAssertEqual(jbHoldCtx.text, "")
        XCTAssertFalse(jbHoldCtx.canCopy)
        XCTAssertFalse(jbHoldCtx.canCut)
        XCTAssertTrue(jbHoldCtx.canPaste)

        let ghosttyHold = try await nonAXHoldEngine.grabSelection(
            trigger: .hold,
            preferredStrategies: [.blindKeyboard],
            environment: EnvironmentContext(bundleIdentifier: "com.mitchellh.ghostty", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let ghosttyHoldCtx = try XCTUnwrap(ghosttyHold)
        XCTAssertEqual(ghosttyHoldCtx.text, "")
        XCTAssertFalse(ghosttyHoldCtx.canCopy)
        XCTAssertFalse(ghosttyHoldCtx.canCut)
        XCTAssertTrue(ghosttyHoldCtx.canPaste)

        // 3. `.hold` and `.manual` on read-only target (both confirmedEmptySelection == true and false):
        //    must return nil without invoking Edit->Copy or Cmd+C.
        for confirmedEmpty in [true, false] {
            let readOnlyInspector = MockAccessibilityInspector(
                probeResult: AccessibilityProbeResult(
                    selectedText: nil,
                    axRole: "AXWebArea",
                    isEditable: false,
                    confirmedEmptySelection: confirmedEmpty,
                    capabilities: AccessibilityCapabilities(
                        canCopy: true,
                        canCut: true,
                        canPaste: true,
                        hasEditCopyMenuItem: true,
                        editCopyMenuItemEnabled: true
                    )
                ),
                onTriggerEditCopy: {
                    editCopyCount.withLock { $0 += 1 }
                    await pbBackend.simulateCopy(text: "stale line\n")
                    return true
                }
            )
            let readOnlyEngine = SelectionGrabEngine(
                pasteboard: pasteboard,
                accessibility: readOnlyInspector,
                keyPoster: keyPoster,
                configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
            )
            let holdResult = try await readOnlyEngine.grabSelection(
                trigger: .hold,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(bundleIdentifier: "com.google.antigravity", cursorCategory: .iBeam),
                cancellation: CancellationToken()
            )
            XCTAssertNil(holdResult, "Hold on read-only target (confirmedEmpty=\(confirmedEmpty)) must return nil")

            if confirmedEmpty {
                let manualResult = try await readOnlyEngine.grabSelection(
                    trigger: .manual,
                    preferredStrategies: DefaultsStore.defaultGrabOrder,
                    environment: EnvironmentContext(bundleIdentifier: "com.google.antigravity", cursorCategory: .iBeam),
                    cancellation: CancellationToken()
                )
                XCTAssertNil(manualResult, "Manual trigger on confirmed-empty read-only target must return nil")
            }
        }

        // 4. `.shiftClick` with NO selection (confirmedEmptySelection == true) using FULL defaultGrabOrder:
        //    must return nil and NEVER invoke Edit->Copy or Cmd+C (previously fell through and copied current line).
        let shiftEmptyInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXTextArea",
                isEditable: true,
                confirmedEmptySelection: true,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                editCopyCount.withLock { $0 += 1 }
                await pbBackend.simulateCopy(text: "    let currentLine = 42\n")
                return true
            }
        )
        let shiftEmptyEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: shiftEmptyInspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
        )
        for bundleID in ["com.google.antigravity", "com.microsoft.VSCode", "com.google.Chrome", "com.apple.TextEdit"] {
            let shiftResult = try await shiftEmptyEngine.grabSelection(
                trigger: .shiftClick,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(bundleIdentifier: bundleID, cursorCategory: .iBeam),
                cancellation: CancellationToken()
            )
            XCTAssertNil(shiftResult, "Shift+Click with confirmed empty selection in \(bundleID) must return nil")
        }

        // 5. `.shiftClick` with disabled Edit->Copy menu item and unconfirmed AX must NOT fire blindKeyboard Cmd+C.
        let disabledCopyShiftInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXTextArea",
                isEditable: true,
                confirmedEmptySelection: false,
                capabilities: AccessibilityCapabilities(
                    canCopy: false,
                    canCut: false,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: false
                )
            )
        )
        let disabledCopyShiftEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: disabledCopyShiftInspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
        )
        let disabledCopyShiftResult = try await disabledCopyShiftEngine.grabSelection(
            trigger: .shiftClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.antigravity", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        XCTAssertNil(disabledCopyShiftResult)

        XCTAssertEqual(editCopyCount.withLock { $0 }, 0, "No synthetic Edit->Copy may run on empty Hold or Shift+Click")
        XCTAssertEqual(keyCopyCount.withLock { $0 }, 0, "No synthetic Cmd+C may run on empty Hold or Shift+Click")

        // 6. Real `.shiftClick` and `.hold` selections exposed via AX continue to work normally,
        //    and `.drag` still falls back to pasteboard when AX misses (e.g. accessibilitySupport=off).
        let realSelectionInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "extended selection",
                axRole: "AXTextArea",
                isEditable: true,
                confirmedEmptySelection: false,
                capabilities: AccessibilityCapabilities(canCopy: true, canCut: true, canPaste: true)
            )
        )
        let realSelectionEngine = SelectionGrabEngine(pasteboard: pasteboard, accessibility: realSelectionInspector)
        for trigger in [TriggerKind.shiftClick, .hold] {
            let grabbed = try await realSelectionEngine.grabSelection(
                trigger: trigger,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(bundleIdentifier: "com.google.antigravity", cursorCategory: .iBeam),
                cancellation: CancellationToken()
            )
            let ctx = try XCTUnwrap(grabbed)
            XCTAssertEqual(ctx.text, "extended selection")
            XCTAssertTrue(ctx.canCopy)
            XCTAssertTrue(ctx.canCut)
            XCTAssertTrue(ctx.canPaste)
        }

        let dragFallbackResult = try await shiftEmptyEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.google.antigravity", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        XCTAssertEqual(dragFallbackResult?.text, "    let currentLine = 42\n")
        XCTAssertEqual(dragFallbackResult?.grabStrategy, .pasteboard)
        await shiftEmptyEngine.waitForPendingPasteboardRestores()
    }

    func testEvaluateElementSelectionConfirmedEmptyHandlesWebAreaMarkerRangesAndContentEditable() {
        // 1. Native AXTextField / AXTextArea with zero-length range or empty value or empty AXSelectedText.
        XCTAssertTrue(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXTextArea",
            selectedRangeLength: 0,
            hasMarkerRange: false,
            markerRangeConfirmedEmpty: false,
            selectedText: nil,
            value: "existing content",
            isExplicitlyEditable: false
        )))
        XCTAssertTrue(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXTextField",
            selectedRangeLength: nil,
            hasMarkerRange: false,
            markerRangeConfirmedEmpty: false,
            selectedText: nil,
            value: "",
            isExplicitlyEditable: false
        )))
        XCTAssertTrue(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXTextArea",
            selectedRangeLength: nil,
            hasMarkerRange: false,
            markerRangeConfirmedEmpty: false,
            selectedText: "",
            value: "existing content",
            isExplicitlyEditable: false
        )))

        // 2. Chromium / Electron / WebKit AXWebArea with collapsed zero-length marker range (even when AXSelectedText is nil)
        //    or empty AXSelectedText == "".
        XCTAssertTrue(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXWebArea",
            selectedRangeLength: 0,
            hasMarkerRange: true,
            markerRangeConfirmedEmpty: true,
            selectedText: nil,
            value: nil,
            isExplicitlyEditable: false
        )))
        XCTAssertTrue(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXWebArea",
            selectedRangeLength: nil,
            hasMarkerRange: true,
            markerRangeConfirmedEmpty: true,
            selectedText: nil,
            value: nil,
            isExplicitlyEditable: false
        )))
        XCTAssertTrue(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXWebArea",
            selectedRangeLength: nil,
            hasMarkerRange: false,
            markerRangeConfirmedEmpty: false,
            selectedText: "",
            value: nil,
            isExplicitlyEditable: false
        )))

        // 3. Contenteditable AXGroup with AXEditable/AXDOMEditable == true and AXSelectedText == "".
        XCTAssertTrue(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXGroup",
            selectedRangeLength: nil,
            hasMarkerRange: false,
            markerRangeConfirmedEmpty: false,
            selectedText: "",
            value: nil,
            isExplicitlyEditable: true
        )))

        // 4. Non-empty selection or positive range length must NEVER be confirmed empty.
        XCTAssertFalse(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXTextArea",
            selectedRangeLength: 5,
            hasMarkerRange: false,
            markerRangeConfirmedEmpty: false,
            selectedText: "hello",
            value: "hello world",
            isExplicitlyEditable: false
        )))
        XCTAssertFalse(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXWebArea",
            selectedRangeLength: 0,
            hasMarkerRange: true,
            markerRangeConfirmedEmpty: false,
            selectedText: nil,
            value: nil,
            isExplicitlyEditable: false
        )))
        // 5. Generic non-editable AXGroup without range or marker range is NOT confirmed empty.
        XCTAssertFalse(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXGroup",
            selectedRangeLength: nil,
            hasMarkerRange: false,
            markerRangeConfirmedEmpty: false,
            selectedText: "",
            value: nil,
            isExplicitlyEditable: false
        )))
    }

    func testShiftClickUnconfirmedEmptyAndEmptySelectionClipboardMarkersNeverTriggerCopyOrCut() async throws {
        // 1. `.shiftClick` with confirmedEmptySelection == false (e.g., AXWebArea with nil marker range,
        //    or non-AX code editors like Sublime/JetBrains/Zed) must NEVER invoke Edit->Copy or Cmd+C.
        let editCopyCount = OSAllocatedUnfairLock(initialState: 0)
        let keyCopyCount = OSAllocatedUnfairLock(initialState: 0)
        let backend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("User Clipboard".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: backend)

        let unconfirmedEmptyInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXWebArea",
                isEditable: true,
                confirmedEmptySelection: false,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                editCopyCount.withLock { $0 += 1 }
                await backend.simulateCopy(text: "whole line copied\n")
                return true
            }
        )
        let keyPoster = MockKeyEventPoster {
            keyCopyCount.withLock { $0 += 1 }
            await backend.simulateCopy(text: "whole line copied\n")
            return true
        }
        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: unconfirmedEmptyInspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
        )

        for (bundleID, strategies) in [
            ("com.google.antigravity", DefaultsStore.defaultGrabOrder),
            ("com.google.Chrome", DefaultsStore.defaultGrabOrder),
            ("com.sublimetext.4", DefaultsStore.defaultGrabOrder),
            ("com.jetbrains.intellij", [GrabStrategy.keyboardCopy]),
            ("com.mitchellh.ghostty", [GrabStrategy.blindKeyboard])
        ] {
            let result = try await engine.grabSelection(
                trigger: .shiftClick,
                preferredStrategies: strategies,
                environment: EnvironmentContext(bundleIdentifier: bundleID, cursorCategory: .iBeam),
                cancellation: CancellationToken()
            )
            XCTAssertNil(result, ".shiftClick with no AX selection in \(bundleID) must not synthesize copy")
        }
        XCTAssertEqual(editCopyCount.withLock { $0 }, 0)
        XCTAssertEqual(keyCopyCount.withLock { $0 }, 0)

        // 2. Even on `.drag`, pasteboard payloads carrying VS Code/Antigravity `isFromEmptySelection:true`
        //    or Sublime `com.sublimetext.fullLine` metadata must be rejected as `.empty` and restore clipboard.
        let vscodeEmptyLineInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXGroup",
                isEditable: true,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                await backend.simulateCopy(
                    text: "let untouchedLine = 42\n",
                    extraPayloads: [
                        "vscode-editor-data": Data(#"{"version":1,"isFromEmptySelection":true,"mode":"swift"}"#.utf8)
                    ]
                )
                return true
            }
        )
        let vscodeEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: vscodeEmptyLineInspector,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
        )
        let vscodeDrag = try await vscodeEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.pasteboard],
            environment: EnvironmentContext(bundleIdentifier: "com.google.antigravity", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        XCTAssertNil(vscodeDrag, "VS Code/Antigravity empty-selection line copy must be rejected")
        await vscodeEngine.waitForPendingPasteboardRestores()
        let restoredAfterVSCode = await pasteboard.readText()
        XCTAssertEqual(restoredAfterVSCode, "User Clipboard")

        let sublimeEmptyLineInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXGroup",
                isEditable: false,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    canCut: true,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                await backend.simulateCopy(
                    text: "sublime line\n",
                    extraPayloads: [
                        "com.sublimetext.fullLine": Data("1".utf8)
                    ]
                )
                return true
            }
        )
        let sublimeEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: sublimeEmptyLineInspector,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
        )
        let sublimeDrag = try await sublimeEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: [.pasteboard],
            environment: EnvironmentContext(bundleIdentifier: "com.sublimetext.4", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        XCTAssertNil(sublimeDrag, "Sublime full-line empty-selection copy must be rejected")
        await sublimeEngine.waitForPendingPasteboardRestores()
        let restoredAfterSublime = await pasteboard.readText()
        XCTAssertEqual(restoredAfterSublime, "User Clipboard")
    }

    func testMultiClickWithConfirmedEmptySelectionNeverSynthesizesCopyInReadOnlyOrEditableTargets() async throws {
        let backend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("User Clipboard".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: backend)
        let editCopyCount = OSAllocatedUnfairLock(initialState: 0)
        let keyCopyCount = OSAllocatedUnfairLock(initialState: 0)

        let keyPoster = MockKeyEventPoster {
            keyCopyCount.withLock { $0 += 1 }
            await backend.simulateCopy(text: "Accidental copied item")
            return true
        }

        for isEditable in [false, true] {
            let inspector = MockAccessibilityInspector(
                probeResult: AccessibilityProbeResult(
                    selectedText: nil,
                    axRole: isEditable ? "AXTextArea" : "AXWebArea",
                    isEditable: isEditable,
                    confirmedEmptySelection: true,
                    capabilities: AccessibilityCapabilities(
                        canCopy: true,
                        canCut: true,
                        canPaste: true,
                        hasEditCopyMenuItem: true,
                        editCopyMenuItemEnabled: true
                    )
                ),
                onTriggerEditCopy: {
                    editCopyCount.withLock { $0 += 1 }
                    await backend.simulateCopy(text: "Accidental copied item")
                    return true
                }
            )
            let engine = SelectionGrabEngine(
                pasteboard: pasteboard,
                accessibility: inspector,
                keyPoster: keyPoster,
                configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
            )
            for bundleID in ["com.google.Chrome", "com.google.antigravity", "com.microsoft.VSCode", "com.apple.Safari", "com.apple.TextEdit"] {
                for clicks in [2, 3] {
                    let result = try await engine.grabSelection(
                        trigger: .multiClick,
                        preferredStrategies: DefaultsStore.defaultGrabOrder,
                        environment: EnvironmentContext(
                            bundleIdentifier: bundleID,
                            cursorCategory: .iBeam,
                            mouseLocation: ScreenPoint(x: 400, y: 300),
                            clickCount: clicks
                        ),
                        cancellation: CancellationToken()
                    )
                    XCTAssertNil(
                        result,
                        "multiClick (clicks=\(clicks), editable=\(isEditable)) with confirmedEmptySelection in \(bundleID) must return nil"
                    )
                }
            }
        }

        XCTAssertEqual(editCopyCount.withLock { $0 }, 0)
        XCTAssertEqual(keyCopyCount.withLock { $0 }, 0)
    }

    func testMultiClickRejectsStaleSelectionFarFromClickPointWhileAllowingValidDoubleAndTripleClicks() async throws {
        // 1. Pure geometric validation tests
        let wordBounds = ScreenRect(x: 150, y: 700, width: 90, height: 20)
        // Exact word hit
        XCTAssertTrue(SelectionGrabEngine.isSelectionBoundsPlausibleForMultiClick(
            selectionBounds: wordBounds,
            mouseLocation: ScreenPoint(x: 195, y: 710),
            clickCount: 2
        ))
        // Slight drift within tolerance
        XCTAssertTrue(SelectionGrabEngine.isSelectionBoundsPlausibleForMultiClick(
            selectionBounds: wordBounds,
            mouseLocation: ScreenPoint(x: 290, y: 740),
            clickCount: 2
        ))
        // Vertically far stale selection (double-click & triple-click)
        XCTAssertFalse(SelectionGrabEngine.isSelectionBoundsPlausibleForMultiClick(
            selectionBounds: wordBounds,
            mouseLocation: ScreenPoint(x: 195, y: 200),
            clickCount: 2
        ))
        XCTAssertFalse(SelectionGrabEngine.isSelectionBoundsPlausibleForMultiClick(
            selectionBounds: wordBounds,
            mouseLocation: ScreenPoint(x: 195, y: 200),
            clickCount: 3
        ))
        // Side-by-side split pane: double-click far to the right at same Y -> stale
        XCTAssertFalse(SelectionGrabEngine.isSelectionBoundsPlausibleForMultiClick(
            selectionBounds: wordBounds,
            mouseLocation: ScreenPoint(x: 820, y: 710),
            clickCount: 2
        ))
        // Right-pane stale selection vs left-sidebar triple-click at same Y -> stale
        let rightPaneBounds = ScreenRect(x: 900, y: 400, width: 80, height: 20)
        XCTAssertFalse(SelectionGrabEngine.isSelectionBoundsPlausibleForMultiClick(
            selectionBounds: rightPaneBounds,
            mouseLocation: ScreenPoint(x: 100, y: 410),
            clickCount: 3
        ))
        // Legitimate triple-click in empty right margin of a short line -> allowed
        XCTAssertTrue(SelectionGrabEngine.isSelectionBoundsPlausibleForMultiClick(
            selectionBounds: wordBounds,
            mouseLocation: ScreenPoint(x: 680, y: 710),
            clickCount: 3
        ))
        // Hidden 1x1 Monaco/CodeMirror proxy rect or nil bounds -> allowed
        XCTAssertTrue(SelectionGrabEngine.isSelectionBoundsPlausibleForMultiClick(
            selectionBounds: ScreenRect(x: 10, y: 10, width: 1, height: 1),
            mouseLocation: ScreenPoint(x: 600, y: 500),
            clickCount: 2
        ))
        XCTAssertTrue(SelectionGrabEngine.isSelectionBoundsPlausibleForMultiClick(
            selectionBounds: nil,
            mouseLocation: ScreenPoint(x: 600, y: 500),
            clickCount: 2
        ))

        // 2. End-to-end grabSelection rejects stale selection WITHOUT falling back to synthetic Copy
        let backend = InMemoryPasteboardBackend(initialChangeCount: 1)
        let editCopyCount = OSAllocatedUnfairLock(initialState: 0)
        let keyCopyCount = OSAllocatedUnfairLock(initialState: 0)
        let staleInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "staleEarlierWord",
                selectionBounds: wordBounds,
                axRole: "AXWebArea",
                isEditable: false,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                editCopyCount.withLock { $0 += 1 }
                await backend.simulateCopy(text: "staleEarlierWord")
                return true
            }
        )
        let keyPoster = MockKeyEventPoster {
            keyCopyCount.withLock { $0 += 1 }
            await backend.simulateCopy(text: "staleEarlierWord")
            return true
        }
        let engine = SelectionGrabEngine(
            pasteboard: PasteboardController(backend: backend),
            accessibility: staleInspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
        )

        let staleResult = try await engine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.antigravity",
                cursorCategory: .iBeam,
                mouseLocation: ScreenPoint(x: 820, y: 200),
                clickCount: 2
            ),
            cancellation: CancellationToken()
        )
        XCTAssertNil(staleResult)
        XCTAssertEqual(editCopyCount.withLock { $0 }, 0)
        XCTAssertEqual(keyCopyCount.withLock { $0 }, 0)

        // Valid double-click on the actual word still succeeds
        let validResult = try await engine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.antigravity",
                cursorCategory: .iBeam,
                mouseLocation: ScreenPoint(x: 190, y: 710),
                clickCount: 2
            ),
            cancellation: CancellationToken()
        )
        XCTAssertEqual(validResult?.text, "staleEarlierWord")
        XCTAssertEqual(validResult?.grabStrategy, .accessibility)
    }

    func testMultiClickOnNonTextCursorBlockedChromeDisabledMenuAndFileCopySuppressesFalseTriggers() async throws {
        let backend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("User Clipboard".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: backend)
        let editCopyCount = OSAllocatedUnfairLock(initialState: 0)
        let keyCopyCount = OSAllocatedUnfairLock(initialState: 0)

        let unconfirmedInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXGroup",
                isEditable: false,
                confirmedEmptySelection: false,
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                editCopyCount.withLock { $0 += 1 }
                await backend.simulateCopy(text: "SidebarRowTitle")
                return true
            }
        )
        let keyPoster = MockKeyEventPoster {
            keyCopyCount.withLock { $0 += 1 }
            await backend.simulateCopy(text: "SidebarRowTitle")
            return true
        }
        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: unconfirmedInspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
        )

        // 1. Non-text cursor (.arrow / .pointingHand) on .multiClick in AX-capable apps with no AX
        //    selection must NEVER synthesize fallback Copy (while explicit non-AX overrides keep working).
        for cursor in [CursorCategory.arrow, .pointingHand] {
            for bundleID in [
                "com.google.Chrome",
                "com.google.antigravity",
                "com.microsoft.VSCode",
                "com.apple.Safari",
                "com.tinyspeck.slackmacgap"
            ] {
                let res = try await engine.grabSelection(
                    trigger: .multiClick,
                    preferredStrategies: DefaultsStore.defaultGrabOrder,
                    environment: EnvironmentContext(
                        bundleIdentifier: bundleID,
                        cursorCategory: cursor,
                        initialCursorCategory: cursor,
                        clickCount: 2
                    ),
                    cancellation: CancellationToken()
                )
                XCTAssertNil(res, "Non-text cursor \(cursor.rawValue) multiClick with no AX selection in \(bundleID) must not synthesize Copy")
            }
        }
        XCTAssertEqual(editCopyCount.withLock { $0 }, 0)
        XCTAssertEqual(keyCopyCount.withLock { $0 }, 0)

        // 2. Non-text cursor (.pointingHand) WITH direct AX selection still captures via .accessibility
        let directLinkInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: "LinkWord",
                selectionBounds: ScreenRect(x: 200, y: 300, width: 70, height: 18),
                axRole: "AXLink",
                capabilities: AccessibilityCapabilities(canCopy: true)
            )
        )
        let directLinkEngine = SelectionGrabEngine(pasteboard: pasteboard, accessibility: directLinkInspector)
        let linkGrab = try await directLinkEngine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.Chrome",
                cursorCategory: .pointingHand,
                mouseLocation: ScreenPoint(x: 230, y: 308),
                initialCursorCategory: .pointingHand,
                clickCount: 2
            ),
            cancellation: CancellationToken()
        )
        XCTAssertEqual(linkGrab?.text, "LinkWord")
        XCTAssertEqual(linkGrab?.grabStrategy, .accessibility)

        // 3. Blocked chrome roles (AXButton, AXImage, AXRadioButton, AXTab) on .multiClick in Chrome
        //    with selectedText == nil must NOT bypass blockedAXRoles even when Edit->Copy is enabled
        for blockedRole in ["AXButton", "AXImage", "AXRadioButton", "AXTab"] {
            let blockedInspector = MockAccessibilityInspector(
                probeResult: AccessibilityProbeResult(
                    selectedText: nil,
                    axRole: blockedRole,
                    capabilities: AccessibilityCapabilities(
                        canCopy: true,
                        hasEditCopyMenuItem: true,
                        editCopyMenuItemEnabled: true
                    )
                ),
                onTriggerEditCopy: {
                    editCopyCount.withLock { $0 += 1 }
                    await backend.simulateCopy(text: "ChromeButtonFallback")
                    return true
                }
            )
            let blockedEngine = SelectionGrabEngine(
                pasteboard: pasteboard,
                accessibility: blockedInspector,
                keyPoster: keyPoster
            )
            let blockedRes = try await blockedEngine.grabSelection(
                trigger: .multiClick,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.Chrome",
                    cursorCategory: .iBeam,
                    clickCount: 2
                ),
                cancellation: CancellationToken()
            )
            XCTAssertNil(blockedRes, "multiClick on \(blockedRole) with no AX selection must be suppressed in Chrome")
        }

        // 4. Non-browser .multiClick with Edit->Copy explicitly disabled must skip .blindKeyboard
        let disabledCopyInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXGroup",
                capabilities: AccessibilityCapabilities(
                    canCopy: false,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: false
                )
            )
        )
        let disabledCopyEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: disabledCopyInspector,
            keyPoster: keyPoster
        )
        let disabledCopyRes = try await disabledCopyEngine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.antigravity",
                cursorCategory: .iBeam,
                clickCount: 2
            ),
            cancellation: CancellationToken()
        )
        XCTAssertNil(disabledCopyRes)
        XCTAssertEqual(editCopyCount.withLock { $0 }, 0)
        XCTAssertEqual(keyCopyCount.withLock { $0 }, 0)

        // 5. Single-point hit role preference, ancestor stop at AXWebArea, and confirmed-empty extensions
        XCTAssertTrue(SystemAccessibilityInspector.shouldPreferSinglePointHitFallback(
            currentFallbackRole: "AXWebArea",
            candidateHitRole: "AXButton"
        ))
        XCTAssertTrue(SystemAccessibilityInspector.shouldPreferSinglePointHitFallback(
            currentFallbackRole: "AXWebArea",
            candidateHitRole: "AXImage"
        ))
        XCTAssertFalse(SystemAccessibilityInspector.shouldPreferSinglePointHitFallback(
            currentFallbackRole: "AXTextField",
            candidateHitRole: "AXGroup"
        ))

        // Nested webview AXWebArea (node 1) must stop ancestor walk and NOT steal selection from outer AXWebArea (node 3)
        let nestedWalkResult: String? = SystemAccessibilityInspector.findSelectionInAncestors(
            startingAt: 0,
            maxHops: 16,
            hasTimeRemaining: { true },
            parentOf: { idx in idx < 4 ? idx + 1 : nil },
            roleOf: { idx in
                switch idx {
                case 1, 3: return "AXWebArea"
                case 4: return "AXWindow"
                default: return "AXGroup"
                }
            },
            extractFrom: { idx in
                idx == 3 ? "outer-stale-selection" : nil
            }
        )
        XCTAssertNil(nestedWalkResult, "Ancestor walk must stop at enclosing AXWebArea and never steal outer AXWebArea selection")

        // Confirmed-empty recognizes AXWebArea with explicit kAXErrorNoValue and AXStaticText with ""
        XCTAssertTrue(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXWebArea",
            selectedRangeLength: nil,
            hasMarkerRange: false,
            markerRangeConfirmedEmpty: false,
            markerRangeExplicitlyNoValue: true,
            selectedText: nil,
            value: nil,
            isExplicitlyEditable: false
        )))
        XCTAssertTrue(SystemAccessibilityInspector.evaluateElementSelectionConfirmedEmpty(.init(
            role: "AXStaticText",
            selectedRangeLength: nil,
            hasMarkerRange: false,
            markerRangeConfirmedEmpty: false,
            selectedText: "",
            value: nil,
            isExplicitlyEditable: false
        )))

        // 6. Synthetic Copy yielding a file-object payload (`public.file-url` + filename text) is rejected & restored
        let fileCopyInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                axRole: "AXGroup",
                capabilities: AccessibilityCapabilities(
                    canCopy: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: true
                )
            ),
            onTriggerEditCopy: {
                await backend.simulateCopy(
                    text: "README.md",
                    extraPayloads: [
                        PasteboardController.fileURLType: Data("file:///Users/test/README.md".utf8)
                    ]
                )
                return true
            }
        )
        let fileCopyEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: fileCopyInspector,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05, pasteboardRestoreDelay: 0.01)
        )
        let fileCopyResult = try await fileCopyEngine.grabSelection(
            trigger: .multiClick,
            preferredStrategies: [.pasteboard],
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.antigravity",
                cursorCategory: .iBeam,
                clickCount: 2
            ),
            cancellation: CancellationToken()
        )
        XCTAssertNil(fileCopyResult, "Copied file object (public.file-url) must not be treated as selected text")
        await fileCopyEngine.waitForPendingPasteboardRestores()
        let restoredClipboard = await pasteboard.readText()
        XCTAssertEqual(restoredClipboard, "User Clipboard")
    }

    func testMultiClickRejectsWhitespaceInvisibleNonAXFullLineAndPreventsCopyCascade() async throws {
        // 1. Rejected .pasteboard payload (empty-selection marker or file-url) must NOT cascade
        //    into .keyboardCopy / .blindKeyboard and must preserve the original clipboard even
        //    with a realistic delayed restore window.
        for useFilePayload in [false, true] {
            let backend = InMemoryPasteboardBackend(
                initialItems: [
                    PasteboardItemSnapshot(payloadsByType: [
                        PasteboardController.plainTextType: Data("User Clipboard".utf8)
                    ])
                ],
                initialChangeCount: 1
            )
            let pasteboard = PasteboardController(backend: backend)
            let editCopyCount = OSAllocatedUnfairLock(initialState: 0)
            let keyCopyCount = OSAllocatedUnfairLock(initialState: 0)

            let inspector = MockAccessibilityInspector(
                probeResult: AccessibilityProbeResult(
                    selectedText: nil,
                    axRole: "AXGroup",
                    capabilities: AccessibilityCapabilities(
                        canCopy: true,
                        hasEditCopyMenuItem: true,
                        editCopyMenuItemEnabled: true
                    )
                ),
                onTriggerEditCopy: {
                    editCopyCount.withLock { $0 += 1 }
                    if useFilePayload {
                        await backend.simulateCopy(
                            text: "README.md",
                            extraPayloads: [
                                PasteboardController.fileURLType: Data("file:///Users/test/README.md".utf8)
                            ]
                        )
                    } else {
                        await backend.simulateCopy(
                            text: "let accidentalLine = true\n",
                            extraPayloads: [
                                "vscode-editor-data": Data("{\"isFromEmptySelection\":true}".utf8)
                            ]
                        )
                    }
                    return true
                }
            )
            let keyPoster = MockKeyEventPoster {
                keyCopyCount.withLock { $0 += 1 }
                await backend.simulateCopy(text: "CascadedKeyCopy")
                return true
            }
            let engine = SelectionGrabEngine(
                pasteboard: pasteboard,
                accessibility: inspector,
                keyPoster: keyPoster,
                configuration: SelectionGrabEngine.Configuration(
                    pasteboardPollTimeout: 0.05,
                    pasteboardRestoreDelay: 0.08
                )
            )
            let res = try await engine.grabSelection(
                trigger: .multiClick,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.antigravity",
                    cursorCategory: .iBeam,
                    clickCount: 2
                ),
                cancellation: CancellationToken()
            )
            XCTAssertNil(res, "Rejected pasteboard payload (file=\(useFilePayload)) must return nil")
            XCTAssertEqual(editCopyCount.withLock { $0 }, 1)
            XCTAssertEqual(
                keyCopyCount.withLock { $0 },
                0,
                "Rejected pasteboard payload must break strategy loop without cascading to keyboardCopy/blindKeyboard"
            )
            await engine.waitForPendingPasteboardRestores()
            let restored = await pasteboard.readText()
            XCTAssertEqual(restored, "User Clipboard")
        }

        // 2. Whitespace-only & invisible/attachment characters on .multiClick return nil without synthetic Copy,
        //    while .drag rejects invisible-only (\u{200B}/\u{FFFC}) yet still allows explicit space drag ("   ").
        let invisibleBackend = InMemoryPasteboardBackend(initialChangeCount: 1)
        let invisiblePasteboard = PasteboardController(backend: invisibleBackend)
        let invisibleEditCopies = OSAllocatedUnfairLock(initialState: 0)
        let invisibleKeyCopies = OSAllocatedUnfairLock(initialState: 0)
        let invisibleKeyPoster = MockKeyEventPoster {
            invisibleKeyCopies.withLock { $0 += 1 }
            await invisibleBackend.simulateCopy(text: "ShouldNeverRun")
            return true
        }

        for emptyLikeText in ["    ", "\n", "\u{200B}", "\u{FFFC}"] {
            let axInspector = MockAccessibilityInspector(
                probeResult: AccessibilityProbeResult(
                    selectedText: emptyLikeText,
                    axRole: "AXWebArea",
                    capabilities: AccessibilityCapabilities(
                        canCopy: true,
                        hasEditCopyMenuItem: true,
                        editCopyMenuItemEnabled: true
                    )
                ),
                onTriggerEditCopy: {
                    invisibleEditCopies.withLock { $0 += 1 }
                    await invisibleBackend.simulateCopy(text: "ShouldNeverRun")
                    return true
                }
            )
            let axEngine = SelectionGrabEngine(
                pasteboard: invisiblePasteboard,
                accessibility: axInspector,
                keyPoster: invisibleKeyPoster
            )
            let multiRes = try await axEngine.grabSelection(
                trigger: .multiClick,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.Chrome",
                    cursorCategory: .iBeam,
                    clickCount: 2
                ),
                cancellation: CancellationToken()
            )
            XCTAssertNil(multiRes, "multiClick with whitespace/invisible text must return nil")
        }
        XCTAssertEqual(invisibleEditCopies.withLock { $0 }, 0)
        XCTAssertEqual(invisibleKeyCopies.withLock { $0 }, 0)

        for invisibleOnly in ["\u{200B}", "\u{FFFC}"] {
            let dragEngine = SelectionGrabEngine(
                pasteboard: invisiblePasteboard,
                accessibility: MockAccessibilityInspector(
                    probeResult: AccessibilityProbeResult(selectedText: invisibleOnly, axRole: "AXTextArea")
                ),
                keyPoster: invisibleKeyPoster
            )
            let dragRes = try await dragEngine.grabSelection(
                trigger: .drag,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit", cursorCategory: .iBeam),
                cancellation: CancellationToken()
            )
            XCTAssertNil(dragRes, "drag with invisible/attachment-only scalar must return nil")
        }
        // Under the unified visible-text rule, pure spaces ("   ") count as no selected text:
        // `.drag` returns nil, while `.hold` inside an editable field falls back to empty-selection Paste-only context.
        let spaceDragEngine = SelectionGrabEngine(
            pasteboard: invisiblePasteboard,
            accessibility: MockAccessibilityInspector(
                probeResult: AccessibilityProbeResult(
                    selectedText: "   ",
                    axRole: "AXTextArea",
                    isEditable: true
                )
            )
        )
        let spaceDragRes = try await spaceDragEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        XCTAssertNil(spaceDragRes, "drag with pure whitespace must be treated as no selected text")

        let spaceHoldRes = try await spaceDragEngine.grabSelection(
            trigger: .hold,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(bundleIdentifier: "com.apple.TextEdit", cursorCategory: .iBeam),
            cancellation: CancellationToken()
        )
        let spaceHoldCtx = try XCTUnwrap(spaceHoldRes)
        XCTAssertEqual(spaceHoldCtx.text, "")
        XCTAssertFalse(spaceHoldCtx.canCopy)
        XCTAssertFalse(spaceHoldCtx.canCut)
        XCTAssertTrue(spaceHoldCtx.canPaste)

        // 3. Non-AX code editors (JetBrains, Zed): double-click (clickCount == 2) full-line copy ending
        //    in "\n" is rejected & clipboard restored, while genuine word double-click and triple-click
        //    (clickCount == 3) full-line selection succeed.
        for (bundleID, strategies) in [
            ("com.jetbrains.intellij", [GrabStrategy.keyboardCopy]),
            ("dev.zed.zed", DefaultsStore.defaultGrabOrder)
        ] {
            let editorBackend = InMemoryPasteboardBackend(
                initialItems: [
                    PasteboardItemSnapshot(payloadsByType: [
                        PasteboardController.plainTextType: Data("User Clipboard".utf8)
                    ])
                ],
                initialChangeCount: 1
            )
            let editorPasteboard = PasteboardController(backend: editorBackend)
            let copyPayload = OSAllocatedUnfairLock(initialState: "    let value = 42\n")
            let editorInspector = MockAccessibilityInspector(
                probeResult: AccessibilityProbeResult(
                    selectedText: nil,
                    axRole: "AXGroup",
                    capabilities: AccessibilityCapabilities(
                        canCopy: true,
                        canCut: true,
                        canPaste: true,
                        hasEditCopyMenuItem: true,
                        editCopyMenuItemEnabled: true
                    )
                ),
                onTriggerEditCopy: {
                    let payload = copyPayload.withLock { $0 }
                    await editorBackend.simulateCopy(text: payload)
                    return true
                }
            )
            let editorKeyPoster = MockKeyEventPoster {
                let payload = copyPayload.withLock { $0 }
                await editorBackend.simulateCopy(text: payload)
                return true
            }
            let editorEngine = SelectionGrabEngine(
                pasteboard: editorPasteboard,
                accessibility: editorInspector,
                keyPoster: editorKeyPoster,
                configuration: SelectionGrabEngine.Configuration(
                    pasteboardPollTimeout: 0.05,
                    pasteboardRestoreDelay: 0.01
                )
            )

            // Double-click empty-selection full-line copy -> rejected
            let fullLineDouble = try await editorEngine.grabSelection(
                trigger: .multiClick,
                preferredStrategies: strategies,
                environment: EnvironmentContext(
                    bundleIdentifier: bundleID,
                    cursorCategory: .iBeam,
                    clickCount: 2
                ),
                cancellation: CancellationToken()
            )
            XCTAssertNil(fullLineDouble, "Double-click full-line trailing-newline copy in \(bundleID) must be rejected")
            await editorEngine.waitForPendingPasteboardRestores()
            let restoredAfterReject = await editorPasteboard.readText()
            XCTAssertEqual(restoredAfterReject, "User Clipboard")

            // Triple-click full-line selection -> allowed
            let fullLineTriple = try await editorEngine.grabSelection(
                trigger: .multiClick,
                preferredStrategies: strategies,
                environment: EnvironmentContext(
                    bundleIdentifier: bundleID,
                    cursorCategory: .iBeam,
                    clickCount: 3
                ),
                cancellation: CancellationToken()
            )
            XCTAssertEqual(fullLineTriple?.text, "    let value = 42\n")
            await editorEngine.waitForPendingPasteboardRestores()

            // Genuine word double-click -> allowed
            copyPayload.withLock { $0 = "value" }
            let wordDouble = try await editorEngine.grabSelection(
                trigger: .multiClick,
                preferredStrategies: strategies,
                environment: EnvironmentContext(
                    bundleIdentifier: bundleID,
                    cursorCategory: .iBeam,
                    clickCount: 2
                ),
                cancellation: CancellationToken()
            )
            XCTAssertEqual(wordDouble?.text, "value")
            await editorEngine.waitForPendingPasteboardRestores()
        }
    }

    func testCollapsedCaretNormalizationAndEmptyInputLeadingCaret() {
        let inputQuartzFrame = CGRect(x: 81, y: 500, width: 889, height: 38)

        // 1. Zero-width marker/range caret (Chromium/Electron contenteditable) normalizes to 2pt width.
        let zeroWidthCaret = SystemAccessibilityInspector.normalizeCollapsedCaretQuartzRect(
            CGRect(x: 81, y: 508, width: 0, height: 20),
            elementQuartzFrame: inputQuartzFrame
        )
        XCTAssertEqual(zeroWidthCaret, CGRect(x: 81, y: 508, width: 2, height: 20))

        // 2. Blink empty-input 0x0 caret origin inside element synthesizes narrow caret rect.
        let zeroSizeCaret = SystemAccessibilityInspector.normalizeCollapsedCaretQuartzRect(
            CGRect(x: 84, y: 508, width: 0, height: 0),
            elementQuartzFrame: inputQuartzFrame
        )
        XCTAssertEqual(zeroSizeCaret, CGRect(x: 84, y: 508, width: 2, height: 22))

        // 3. Bogus (0,0,0,0) and wide container frames are rejected as collapsed caret rects.
        XCTAssertNil(
            SystemAccessibilityInspector.normalizeCollapsedCaretQuartzRect(
                .zero,
                elementQuartzFrame: inputQuartzFrame
            )
        )
        XCTAssertNil(
            SystemAccessibilityInspector.normalizeCollapsedCaretQuartzRect(
                inputQuartzFrame,
                elementQuartzFrame: inputQuartzFrame
            )
        )

        // 4. Confirmed-empty wide input box anchors at leading caret edge (never box midX = 525.5).
        let inputAppKitFrame = ScreenRect(x: 81, y: 200, width: 889, height: 38)
        let placeholderChild = ScreenRect(x: 84, y: 210, width: 260, height: 20)
        let withPlaceholder = SystemAccessibilityInspector.leadingCaretRectForEmptyInput(
            elementAppKitFrame: inputAppKitFrame,
            firstTextChildAppKitFrame: placeholderChild
        )
        XCTAssertEqual(withPlaceholder?.x, 84)
        XCTAssertEqual(withPlaceholder?.width, 2)
        XCTAssertEqual(withPlaceholder?.height, 20)

        let withoutPlaceholder = SystemAccessibilityInspector.leadingCaretRectForEmptyInput(
            elementAppKitFrame: inputAppKitFrame,
            firstTextChildAppKitFrame: nil
        )
        XCTAssertNotNil(withoutPlaceholder)
        XCTAssertEqual(withoutPlaceholder?.width, 2)
        XCTAssertLessThan(withoutPlaceholder?.x ?? 999, 90)
    }

    func testShouldDiscardProxySelectionBoundsForHiddenEditorProxies() {
        let clickPoint = ScreenPoint(x: 420, y: 500)

        // 1x1 hidden Monaco/CodeMirror proxy textarea bounds must be discarded on non-empty selection.
        XCTAssertTrue(
            SystemAccessibilityInspector.shouldDiscardProxySelectionBounds(
                selectionBounds: ScreenRect(x: 10, y: 10, width: 1, height: 1),
                targetElementBounds: ScreenRect(x: 10, y: 10, width: 1, height: 1),
                mouseLocation: clickPoint,
                hasNonEmptySelection: true
            )
        )

        // Off-pointer 1x16 hidden proxy textarea bounds at editor gutter must be discarded.
        XCTAssertTrue(
            SystemAccessibilityInspector.shouldDiscardProxySelectionBounds(
                selectionBounds: ScreenRect(x: 80, y: 492, width: 1, height: 16),
                targetElementBounds: ScreenRect(x: 80, y: 492, width: 1, height: 16),
                mouseLocation: clickPoint,
                hasNonEmptySelection: true
            )
        )

        // Real narrow glyph ("i") directly under the cursor must be preserved.
        XCTAssertFalse(
            SystemAccessibilityInspector.shouldDiscardProxySelectionBounds(
                selectionBounds: ScreenRect(x: 418, y: 492, width: 4, height: 16),
                targetElementBounds: ScreenRect(x: 418, y: 492, width: 4, height: 16),
                mouseLocation: clickPoint,
                hasNonEmptySelection: true
            )
        )

        // Real full-line selection bounds must be preserved (horizontal tracking handled in placement).
        XCTAssertFalse(
            SystemAccessibilityInspector.shouldDiscardProxySelectionBounds(
                selectionBounds: ScreenRect(x: 80, y: 492, width: 880, height: 22),
                targetElementBounds: ScreenRect(x: 80, y: 200, width: 920, height: 500),
                mouseLocation: clickPoint,
                hasNonEmptySelection: true
            )
        )
    }

    func testChromeNewTabFaviconClickNeverInheritsAutoFocusedOmniboxOrPastePermission() async throws {
        // AppKit coordinates (primary screen height = 1080):
        // - Omnibox AXTextField Quartz (1922, 81, 1435x24) -> AppKit (1922, 975, 1435x24)
        // - New Tab `+` / newly created tab favicon Quartz (2872, 50) -> AppKit (2872, 1030)
        let omniboxAppKitBounds = ScreenRect(x: 1922, y: 975, width: 1435, height: 24)
        let faviconClickPoint = ScreenPoint(x: 2872, y: 1030)

        // 1. Pure address-bar targeting helper:
        //    - Click or hold on Chrome tab strip / new tab favicon (`AXGroup`) while Omnibox is focused -> false
        XCTAssertFalse(
            SystemAccessibilityInspector.evaluateAddressBarTargeting(
                hasNonEmptySelection: false,
                selectedElementMatchesAddressBar: false,
                mouseLocation: faviconClickPoint,
                dragStartLocation: faviconClickPoint,
                isSinglePointClick: true,
                addressBarAppKitBounds: omniboxAppKitBounds,
                primaryHitRole: "AXGroup",
                anyHitMatchesAddressBar: false,
                hasAnyPointerHits: true
            )
        )
        //    - Boundary slip starting in tab strip (y = 1009.5) and releasing inside Omnibox pill top (y = 1003.6) -> false
        XCTAssertFalse(
            SystemAccessibilityInspector.evaluateAddressBarTargeting(
                hasNonEmptySelection: false,
                selectedElementMatchesAddressBar: false,
                mouseLocation: ScreenPoint(x: 2872, y: 1003.6),
                dragStartLocation: ScreenPoint(x: 2872, y: 1009.5),
                isSinglePointClick: true,
                addressBarAppKitBounds: omniboxAppKitBounds,
                primaryHitRole: "AXGroup",
                anyHitMatchesAddressBar: false,
                hasAnyPointerHits: true
            )
        )
        //    - Click on blocked button (`View site information` / `Bookmark this tab`) -> false
        XCTAssertFalse(
            SystemAccessibilityInspector.evaluateAddressBarTargeting(
                hasNonEmptySelection: false,
                selectedElementMatchesAddressBar: false,
                mouseLocation: ScreenPoint(x: 2100, y: 988),
                dragStartLocation: ScreenPoint(x: 2100, y: 988),
                isSinglePointClick: true,
                addressBarAppKitBounds: omniboxAppKitBounds,
                primaryHitRole: "AXPopUpButton",
                anyHitMatchesAddressBar: false,
                hasAnyPointerHits: true
            )
        )
        //    - Legitimate click inside Omnibox AXTextField or its 5pt pill padding (`AXGroup`) -> true
        XCTAssertTrue(
            SystemAccessibilityInspector.evaluateAddressBarTargeting(
                hasNonEmptySelection: false,
                selectedElementMatchesAddressBar: false,
                mouseLocation: ScreenPoint(x: 2100, y: 988),
                dragStartLocation: ScreenPoint(x: 2100, y: 988),
                isSinglePointClick: true,
                addressBarAppKitBounds: omniboxAppKitBounds,
                primaryHitRole: "AXTextField",
                anyHitMatchesAddressBar: true,
                hasAnyPointerHits: true
            )
        )
        XCTAssertTrue(
            SystemAccessibilityInspector.evaluateAddressBarTargeting(
                hasNonEmptySelection: false,
                selectedElementMatchesAddressBar: false,
                mouseLocation: ScreenPoint(x: 2100, y: 1002),
                dragStartLocation: ScreenPoint(x: 2100, y: 1002),
                isSinglePointClick: true,
                addressBarAppKitBounds: omniboxAppKitBounds,
                primaryHitRole: "AXGroup",
                anyHitMatchesAddressBar: false,
                hasAnyPointerHits: true
            )
        )
        //    - Keyboard `.manual` trigger omits mouseLocation -> true
        XCTAssertTrue(
            SystemAccessibilityInspector.evaluateAddressBarTargeting(
                hasNonEmptySelection: false,
                selectedElementMatchesAddressBar: false,
                mouseLocation: nil,
                dragStartLocation: nil,
                isSinglePointClick: false,
                addressBarAppKitBounds: omniboxAppKitBounds,
                primaryHitRole: nil,
                anyHitMatchesAddressBar: false,
                hasAnyPointerHits: false
            )
        )
        //    - Non-empty selection: true only when selection came from the address bar itself
        XCTAssertTrue(
            SystemAccessibilityInspector.evaluateAddressBarTargeting(
                hasNonEmptySelection: true,
                selectedElementMatchesAddressBar: true,
                mouseLocation: ScreenPoint(x: 2100, y: 800),
                dragStartLocation: ScreenPoint(x: 2100, y: 988),
                isSinglePointClick: false,
                addressBarAppKitBounds: omniboxAppKitBounds,
                primaryHitRole: "AXWebArea",
                anyHitMatchesAddressBar: false,
                hasAnyPointerHits: true
            )
        )
        XCTAssertFalse(
            SystemAccessibilityInspector.evaluateAddressBarTargeting(
                hasNonEmptySelection: true,
                selectedElementMatchesAddressBar: false,
                mouseLocation: ScreenPoint(x: 2100, y: 600),
                dragStartLocation: ScreenPoint(x: 2000, y: 600),
                isSinglePointClick: false,
                addressBarAppKitBounds: omniboxAppKitBounds,
                primaryHitRole: "AXWebArea",
                anyHitMatchesAddressBar: false,
                hasAnyPointerHits: true
            )
        )
        //    - Pointer click (`mouseLocation != nil`) when both AX bounds and pointer hit-testing fail mid-animation
        //      (`addressBarAppKitBounds == nil`, `hasAnyPointerHits == false`) MUST fail closed (`false`), never open!
        XCTAssertFalse(
            SystemAccessibilityInspector.evaluateAddressBarTargeting(
                hasNonEmptySelection: false,
                selectedElementMatchesAddressBar: false,
                mouseLocation: faviconClickPoint,
                dragStartLocation: faviconClickPoint,
                isSinglePointClick: true,
                addressBarAppKitBounds: nil,
                primaryHitRole: nil,
                anyHitMatchesAddressBar: false,
                hasAnyPointerHits: false
            ),
            "Missing address-bar bounds + missed pointer hit-test on a pointer trigger must return false"
        )
        //    - Slipping off an inline/adjacent button (`effectiveDownBlockedRole == "AXButton"`) into Omnibox -> false
        XCTAssertFalse(
            SystemAccessibilityInspector.evaluateAddressBarTargeting(
                hasNonEmptySelection: false,
                selectedElementMatchesAddressBar: false,
                mouseLocation: ScreenPoint(x: 2100, y: 988),
                dragStartLocation: ScreenPoint(x: 2097, y: 988),
                isSinglePointClick: true,
                addressBarAppKitBounds: omniboxAppKitBounds,
                primaryHitRole: "AXTextField",
                effectiveDownBlockedRole: "AXButton",
                anyHitMatchesAddressBar: true,
                hasAnyPointerHits: true
            )
        )

        // 2. When AX hit-testing fails mid-animation (`pointerHitEditabilities: []`) on a pointer trigger,
        //    focused element bounds that exclude `mouseLocation` (or are unavailable) must NOT mark the click editable.
        let missedHitTestOutsideOmnibox = SystemAccessibilityInspector.AXTargetEditabilityInput(
            hasNonEmptySelection: false,
            selectedElementEditable: false,
            selectionBoundsHitEditable: nil,
            pointerHitEditabilities: [],
            dragStartHitEditable: nil,
            focusedEditable: true,
            focusedEqualsSelected: false,
            focusedHasConfirmedEmptySelection: true,
            focusedBoundsIntersectsSelectionBounds: nil,
            focusedMatchesAnyPointerHit: false,
            candidatePointsEmpty: false,
            focusedContainsMouseLocation: false,
            focusedExcludesMouseLocation: true,
            focusedIsTinyProxyWithNonBlockedHit: false
        )
        XCTAssertFalse(SystemAccessibilityInspector.evaluateTargetEditability(missedHitTestOutsideOmnibox))

        // 3. Defense-in-depth in SelectionGrabEngine:
        //    (a) Stray `.addressBar` / `.hold` with non-editable `AXGroup` under pointer -> nil, 0 copies.
        //    (b) Timed-out / empty AX probe (`axRole == nil, isEditable == false, isAddressBarFocused == false`)
        //        on `.addressBar` with optimistic `environment.isAddressBarFocused == true` -> nil, 0 copies.
        //    (c) 4.5pt trackpad micro-drag (`.drag`) on Chrome 159's tab-strip overlay resolved to `"AXTabGroup"` -> nil, 0 copies.
        let backend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("Clipboard URL".utf8)
                ])
            ],
            initialChangeCount: 1
        )
        let pasteboard = PasteboardController(backend: backend)
        let copyCalls = OSAllocatedUnfairLock(initialState: 0)
        let tabStripGroupInspector = MockAccessibilityInspector(
            probeResult: AccessibilityProbeResult(
                selectedText: nil,
                selectionBounds: nil,
                axRole: "AXGroup",
                isEditable: false,
                isAddressBarFocused: false,
                confirmedEmptySelection: false,
                capabilities: AccessibilityCapabilities(
                    canCopy: false,
                    canCut: false,
                    canPaste: true,
                    hasEditCopyMenuItem: true,
                    editCopyMenuItemEnabled: false
                )
            ),
            onTriggerEditCopy: {
                copyCalls.withLock { $0 += 1 }
                return false
            }
        )
        let keyPoster = MockKeyEventPoster {
            copyCalls.withLock { $0 += 1 }
            return false
        }
        let engine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: tabStripGroupInspector,
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05)
        )

        for trigger in [TriggerKind.addressBar, .hold] {
            let result = try await engine.grabSelection(
                trigger: trigger,
                preferredStrategies: DefaultsStore.defaultGrabOrder,
                environment: EnvironmentContext(
                    bundleIdentifier: "com.google.Chrome",
                    isAddressBarFocused: trigger == .addressBar,
                    cursorCategory: .arrow,
                    mouseLocation: faviconClickPoint,
                    mouseDownLocation: faviconClickPoint
                ),
                cancellation: CancellationToken()
            )
            XCTAssertNil(result, "Clicking/holding Chrome tab favicon (\(trigger.rawValue)) must not emit a Paste selection context")
        }

        let timedOutProbeEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: MockAccessibilityInspector(
                probeResult: AccessibilityProbeResult(
                    selectedText: nil,
                    selectionBounds: nil,
                    axRole: nil,
                    isEditable: false,
                    isAddressBarFocused: false,
                    capabilities: AccessibilityCapabilities(
                        canCopy: false,
                        canCut: false,
                        canPaste: true,
                        hasEditCopyMenuItem: true,
                        editCopyMenuItemEnabled: false
                    )
                ),
                onTriggerEditCopy: {
                    copyCalls.withLock { $0 += 1 }
                    return false
                }
            ),
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05)
        )
        let timedOutAddressBarResult = try await timedOutProbeEngine.grabSelection(
            trigger: .addressBar,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.Chrome",
                isAddressBarFocused: true,
                cursorCategory: .arrow,
                mouseLocation: faviconClickPoint,
                mouseDownLocation: faviconClickPoint
            ),
            cancellation: CancellationToken()
        )
        XCTAssertNil(timedOutAddressBarResult, "Timed-out AX probe (axRole == nil) on .addressBar must fail closed instead of emitting Paste")

        let tabGroupOverlayEngine = SelectionGrabEngine(
            pasteboard: pasteboard,
            accessibility: MockAccessibilityInspector(
                probeResult: AccessibilityProbeResult(
                    selectedText: nil,
                    selectionBounds: nil,
                    axRole: "AXTabGroup",
                    isEditable: false,
                    isAddressBarFocused: false,
                    capabilities: AccessibilityCapabilities(
                        canCopy: false,
                        canCut: false,
                        canPaste: true,
                        hasEditCopyMenuItem: true,
                        editCopyMenuItemEnabled: false
                    )
                ),
                onTriggerEditCopy: {
                    copyCalls.withLock { $0 += 1 }
                    return false
                }
            ),
            keyPoster: keyPoster,
            configuration: SelectionGrabEngine.Configuration(pasteboardPollTimeout: 0.05)
        )
        let microDragOnFavicon = try await tabGroupOverlayEngine.grabSelection(
            trigger: .drag,
            preferredStrategies: DefaultsStore.defaultGrabOrder,
            environment: EnvironmentContext(
                bundleIdentifier: "com.google.Chrome",
                cursorCategory: .arrow,
                mouseLocation: ScreenPoint(x: 2876.5, y: 1030),
                mouseDownLocation: faviconClickPoint
            ),
            cancellation: CancellationToken()
        )
        XCTAssertNil(microDragOnFavicon)
        XCTAssertEqual(copyCalls.withLock { $0 }, 0, "Rejected tab-strip click/micro-drag must not invoke synthetic Copy or blind Cmd+C")
    }
}
