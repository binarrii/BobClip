import AppKit
import BobClipCore
@testable import SelectionEngine
import XCTest

private final class StubInputBackend: InputEventBackend, @unchecked Sendable {
    let shouldFailStart: Bool
    var startedCount = 0
    var stoppedCount = 0

    init(shouldFailStart: Bool = false) {
        self.shouldFailStart = shouldFailStart
    }

    func start(
        onRawEvent: @escaping @Sendable (RawInputEvent) -> Void,
        onDirectTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) async throws {
        _ = onRawEvent
        _ = onDirectTrigger
        if shouldFailStart {
            throw NSError(domain: "Test", code: 1)
        }
        startedCount += 1
    }

    func stop() async {
        stoppedCount += 1
    }
}

final class EventMonitorAndGestureTests: XCTestCase {
    func testDragAndWindowDragFiltering() {
        let detector = SelectionGestureDetector(configuration: SelectionGestureDetector.Configuration())

        // 1. Short accidental twitch (< 0.075s and < 40px) must NOT trigger drag
        _ = detector.process(.mouseDown(
            location: ScreenPoint(x: 100, y: 100),
            timestamp: 10.000,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit",
            windowBounds: ScreenRect(x: 50, y: 50, width: 600, height: 400)
        ))
        _ = detector.process(.mouseDragged(
            location: ScreenPoint(x: 120, y: 100),
            timestamp: 10.020,
            modifiers: [],
            windowBounds: ScreenRect(x: 50, y: 50, width: 600, height: 400)
        ))
        let twitchUp = detector.process(.mouseUp(
            location: ScreenPoint(x: 120, y: 100),
            timestamp: 10.040,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit",
            windowBounds: ScreenRect(x: 50, y: 50, width: 600, height: 400)
        ))
        XCTAssertNil(twitchUp.trigger)

        // 2. Normal drag (>= 0.075s, >= 4px) DOES trigger .drag
        _ = detector.process(.mouseDown(
            location: ScreenPoint(x: 100, y: 100),
            timestamp: 20.000,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit",
            windowBounds: ScreenRect(x: 50, y: 50, width: 600, height: 400)
        ))
        _ = detector.process(.mouseDragged(
            location: ScreenPoint(x: 118, y: 100),
            timestamp: 20.050,
            modifiers: []
        ))
        let slowDragUp = detector.process(.mouseUp(
            location: ScreenPoint(x: 118, y: 100),
            timestamp: 20.100,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit",
            windowBounds: ScreenRect(x: 50, y: 50, width: 600, height: 400)
        ))
        XCTAssertEqual(slowDragUp.trigger?.kind, .drag)

        // 3. Fast flick drag (< 0.075s, >= 40px) DOES trigger .drag
        _ = detector.process(.mouseDown(
            location: ScreenPoint(x: 100, y: 100),
            timestamp: 30.000,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit"
        ))
        _ = detector.process(.mouseDragged(
            location: ScreenPoint(x: 155, y: 100),
            timestamp: 30.020,
            modifiers: []
        ))
        let fastDragUp = detector.process(.mouseUp(
            location: ScreenPoint(x: 155, y: 100),
            timestamp: 30.035,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit"
        ))
        XCTAssertEqual(fastDragUp.trigger?.kind, .drag)

        // 4. Dragging a window (windowBounds origin shifted) suppresses .drag
        _ = detector.process(.mouseDown(
            location: ScreenPoint(x: 200, y: 60),
            timestamp: 40.000,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit",
            windowBounds: ScreenRect(x: 50, y: 50, width: 600, height: 400)
        ))
        _ = detector.process(.mouseDragged(
            location: ScreenPoint(x: 350, y: 110),
            timestamp: 40.150,
            modifiers: [],
            windowBounds: ScreenRect(x: 200, y: 100, width: 600, height: 400)
        ))
        let windowMoveUp = detector.process(.mouseUp(
            location: ScreenPoint(x: 350, y: 110),
            timestamp: 40.250,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.TextEdit",
            windowBounds: ScreenRect(x: 200, y: 100, width: 600, height: 400)
        ))
        XCTAssertNil(windowMoveUp.trigger)
    }

    func testMultiClickShiftClickHoldAndAddressBar() throws {
        let detector = SelectionGestureDetector(
            configuration: SelectionGestureDetector.Configuration(holdTriggerDuration: 0.25)
        )

        // Double-click
        _ = detector.process(.mouseDown(location: ScreenPoint(x: 50, y: 50), timestamp: 1.0, clickCount: 2, modifiers: []))
        let doubleUp = detector.process(.mouseUp(location: ScreenPoint(x: 51, y: 50), timestamp: 1.05, clickCount: 2, modifiers: []))
        XCTAssertEqual(doubleUp.trigger?.kind, .multiClick)
        XCTAssertEqual(doubleUp.trigger?.clickCount, 2)

        // Shift-click
        let downShift = detector.process(.mouseDown(location: ScreenPoint(x: 80, y: 80), timestamp: 2.0, clickCount: 1, modifiers: [.shift]))
        XCTAssertNil(downShift.scheduledHold)
        let upShift = detector.process(.mouseUp(location: ScreenPoint(x: 80, y: 80), timestamp: 2.05, clickCount: 1, modifiers: [.shift]))
        XCTAssertEqual(upShift.trigger?.kind, .shiftClick)

        // Address bar single click
        _ = detector.process(.mouseDown(location: ScreenPoint(x: 300, y: 40), timestamp: 3.0, clickCount: 1, modifiers: [], isAddressBarFocused: true))
        let addressUp = detector.process(.mouseUp(location: ScreenPoint(x: 300, y: 40), timestamp: 3.04, clickCount: 1, modifiers: [], isAddressBarFocused: true))
        XCTAssertEqual(addressUp.trigger?.kind, .addressBar)

        // Click-and-hold timer fires and blocks duplicate trigger on mouseUp
        let holdDown = detector.process(.mouseDown(location: ScreenPoint(x: 120, y: 120), timestamp: 4.0, clickCount: 1, modifiers: []))
        let holdTimer = try XCTUnwrap(holdDown.scheduledHold)
        let firedHold = detector.evaluateHoldTimer(generation: holdTimer.generation, timestamp: 4.25)
        XCTAssertEqual(firedHold?.kind, .hold)
        let afterHoldUp = detector.process(.mouseUp(location: ScreenPoint(x: 120, y: 120), timestamp: 4.30, clickCount: 1, modifiers: []))
        XCTAssertNil(afterHoldUp.trigger)

        // KeyDown cancels pending hold
        let cancelledDown = detector.process(.mouseDown(location: ScreenPoint(x: 140, y: 140), timestamp: 5.0, clickCount: 1, modifiers: []))
        let cancelledTimer = try XCTUnwrap(cancelledDown.scheduledHold)
        let keyOut = detector.process(.keyDown(timestamp: 5.1, modifiers: []))
        XCTAssertEqual(keyOut.cancelledHoldGeneration, cancelledTimer.generation)
        XCTAssertNil(detector.evaluateHoldTimer(generation: cancelledTimer.generation, timestamp: 5.3))

        // Dragging after holdFired must still emit `.drag` on mouseUp so empty-input Paste transitions to selection
        let holdDragDown = detector.process(.mouseDown(location: ScreenPoint(x: 200, y: 200), timestamp: 6.0, clickCount: 1, modifiers: []))
        let holdDragTimer = try XCTUnwrap(holdDragDown.scheduledHold)
        let firedHoldBeforeDrag = detector.evaluateHoldTimer(generation: holdDragTimer.generation, timestamp: 6.26)
        XCTAssertEqual(firedHoldBeforeDrag?.kind, .hold)
        _ = detector.process(.mouseDragged(location: ScreenPoint(x: 260, y: 200), timestamp: 6.32, modifiers: []))
        let afterHoldDragUp = detector.process(.mouseUp(location: ScreenPoint(x: 260, y: 200), timestamp: 6.38, clickCount: 1, modifiers: []))
        XCTAssertEqual(afterHoldDragUp.trigger?.kind, .drag)
    }

    func testEventMonitorServiceStreamsHoldFallbackAndSyntheticTriggers() async throws {
        let failingOutOfProcess = StubInputBackend(shouldFailStart: true)
        let fallbackInProcess = StubInputBackend(shouldFailStart: false)

        let service = EventMonitorService(
            gestureDetector: SelectionGestureDetector(
                configuration: SelectionGestureDetector.Configuration(holdTriggerDuration: 0.06)
            ),
            useOutOfProcessProvider: { true },
            outOfProcessBackendFactory: { failingOutOfProcess },
            inProcessBackendFactory: { fallbackInProcess }
        )

        try await service.start()
        let running = await service.isRunning
        XCTAssertTrue(running)
        XCTAssertEqual(fallbackInProcess.startedCount, 1)

        var iterator = service.events.makeAsyncIterator()

        // Synthetic trigger (.manual / .appleScript)
        service.injectSyntheticTrigger(
            kind: .appleScript,
            location: ScreenPoint(x: 42, y: 84),
            bundleIdentifier: "com.apple.Safari"
        )
        let first = await iterator.next()
        XCTAssertEqual(first?.kind, .appleScript)
        XCTAssertEqual(first?.bundleIdentifier, "com.apple.Safari")

        // Real async hold timer trigger
        service.handleRawInput(.mouseDown(location: ScreenPoint(x: 200, y: 200), timestamp: 100.0, clickCount: 1, modifiers: []))
        let holdEvent = await iterator.next()
        XCTAssertEqual(holdEvent?.kind, .hold)
        service.handleRawInput(.mouseUp(location: ScreenPoint(x: 200, y: 200), timestamp: 100.2, clickCount: 1, modifiers: []))

        await service.stop()
        let stoppedRunning = await service.isRunning
        XCTAssertFalse(stoppedRunning)
        XCTAssertEqual(fallbackInProcess.stoppedCount, 1)
    }

    func testIPCWireProtocolRoundTripAndBareTriggerCompatibility() throws {
        let trigger = SelectionTriggerEvent(
            kind: .multiClick,
            location: ScreenPoint(x: 12, y: 34),
            modifiers: [.command],
            clickCount: 2,
            bundleIdentifier: "com.apple.Notes"
        )

        let envelope = EventMonitorIPCMessage.trigger(trigger)
        let encodedEnvelope = try EventMonitorIPCMessage.encodeLine(envelope)
        let decodedEnvelope = try EventMonitorIPCMessage.decodeLine(encodedEnvelope)
        guard case .trigger(let roundTripped) = decodedEnvelope else {
            return XCTFail("Expected .trigger message")
        }
        XCTAssertEqual(roundTripped.kind, .multiClick)
        XCTAssertEqual(roundTripped.clickCount, 2)
        XCTAssertEqual(roundTripped.bundleIdentifier, "com.apple.Notes")

        // Bare SelectionTriggerEvent JSON must also decode cleanly into .trigger
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let bareData = try encoder.encode(trigger)
        let decodedBare = try EventMonitorIPCMessage.decodeLine(bareData)
        guard case .trigger(let bareEvent) = decodedBare else {
            return XCTFail("Expected .trigger from bare JSON")
        }
        XCTAssertEqual(bareEvent.id, trigger.id)
    }

    func testPostDragStabilizationDelayAndCancellationByNextClick() async throws {
        let backend = StubInputBackend()
        let service = EventMonitorService(
            gestureDetector: SelectionGestureDetector(configuration: SelectionGestureDetector.Configuration()),
            useOutOfProcessProvider: { false },
            inProcessBackendFactory: { backend },
            stabilizationDelayProvider: { 0.075 }
        )
        try await service.start()
        var iterator = service.events.makeAsyncIterator()

        // First drag cancelled by quick second mouseDown before 0.075s elapses
        service.handleRawInput(.mouseDown(location: ScreenPoint(x: 10, y: 10), timestamp: 1.000, clickCount: 1, modifiers: []))
        service.handleRawInput(.mouseDragged(location: ScreenPoint(x: 80, y: 10), timestamp: 1.050, modifiers: []))
        service.handleRawInput(.mouseUp(location: ScreenPoint(x: 80, y: 10), timestamp: 1.100, clickCount: 1, modifiers: []))

        try await Task.sleep(nanoseconds: 20_000_000)
        // New mouseDown cancels the pending stabilized drag, then becomes a double click
        service.handleRawInput(.mouseDown(location: ScreenPoint(x: 85, y: 10), timestamp: 1.120, clickCount: 2, modifiers: []))
        service.handleRawInput(.mouseUp(location: ScreenPoint(x: 85, y: 10), timestamp: 1.150, clickCount: 2, modifiers: []))

        let event = await iterator.next()
        XCTAssertEqual(event?.kind, .multiClick)
        await service.stop()
    }

    func testOutOfProcessBackendMissingExecutableThrowsAndStopsCleanly() async {
        let missingURL = URL(fileURLWithPath: "/nonexistent/BobClipEventMonitor")
        let backend = OutOfProcessEventMonitorBackend(
            executableURL: missingURL,
            transportMode: .pipe,
            heartbeatInterval: 0.5,
            acceptTimeout: 0.2
        )
        do {
            try await backend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
            XCTFail("Expected error when helper executable is missing")
        } catch {
            // expected
        }
        await backend.stop()
    }

    func testScreenCoordinateConverterQuartzAndAppKitRoundTrip() {
        let primaryHeight = 1080.0

        // Primary display point: Quartz (250, 100) -> AppKit (250, 980)
        let appKitPt = ScreenCoordinateConverter.quartzToAppKit(
            point: CGPoint(x: 250, y: 100),
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(appKitPt, ScreenPoint(x: 250, y: 980))
        XCTAssertEqual(
            ScreenCoordinateConverter.appKitToQuartz(point: appKitPt, primaryScreenHeight: primaryHeight),
            CGPoint(x: 250, y: 100)
        )

        // Primary display rect: Quartz (100, 200, 300, 40) -> bottom is y=240 in Quartz -> y=840 in AppKit
        let appKitRect = ScreenCoordinateConverter.quartzToAppKit(
            rect: CGRect(x: 100, y: 200, width: 300, height: 40),
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(appKitRect, ScreenRect(x: 100, y: 840, width: 300, height: 40))
        XCTAssertEqual(
            ScreenCoordinateConverter.appKitToQuartz(rect: appKitRect, primaryScreenHeight: primaryHeight),
            CGRect(x: 100, y: 200, width: 300, height: 40)
        )

        // Secondary display positioned above primary display (Quartz y = -500, height = 50 -> AppKit y = 1080 + 450 = 1530)
        let upperDisplayRect = ScreenCoordinateConverter.quartzToAppKit(
            rect: CGRect(x: 50, y: -500, width: 200, height: 50),
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(upperDisplayRect, ScreenRect(x: 50, y: 1530, width: 200, height: 50))
    }

    func testLiveConfigurationUpdateAndCustomDefaultsStore() async throws {
        let suiteName = "com.bobclip.selection.tests.\(UUID().uuidString)"
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { userDefaults.removePersistentDomain(forName: suiteName) }

        let customDefaults = DefaultsStore(defaults: userDefaults)
        customDefaults.dragTriggerEnabled = false
        customDefaults.doubleClickTriggerEnabled = true
        customDefaults.useOutOfProcessEventMonitor = false

        let recordingBackend = RecordingConfigBackend()
        let service = EventMonitorService(
            defaultsStore: customDefaults,
            inProcessBackendFactory: { recordingBackend }
        )
        try await service.start()
        var iterator = service.events.makeAsyncIterator()

        // Drag disabled via customDefaults must suppress drag
        service.handleRawInput(.mouseDown(location: ScreenPoint(x: 10, y: 10), timestamp: 1.0, clickCount: 1, modifiers: []))
        service.handleRawInput(.mouseDragged(location: ScreenPoint(x: 90, y: 10), timestamp: 1.1, modifiers: []))
        service.handleRawInput(.mouseUp(location: ScreenPoint(x: 90, y: 10), timestamp: 1.2, clickCount: 1, modifiers: []))

        // Double click enabled still fires immediately
        service.handleRawInput(.mouseDown(location: ScreenPoint(x: 20, y: 20), timestamp: 2.0, clickCount: 2, modifiers: []))
        service.handleRawInput(.mouseUp(location: ScreenPoint(x: 20, y: 20), timestamp: 2.05, clickCount: 2, modifiers: []))
        let doubleEvent = await iterator.next()
        XCTAssertEqual(doubleEvent?.kind, .multiClick)

        // Enable drag dynamically via customDefaults + applyDefaults
        customDefaults.dragTriggerEnabled = true
        customDefaults.requiredModifiers = [.option]
        await service.applyDefaults(customDefaults)
        XCTAssertEqual(recordingBackend.lastConfig?.dragEnabled, true)
        XCTAssertEqual(recordingBackend.lastConfig?.requiredModifiers, [.option])

        // Drag without .option is suppressed; drag with .option fires
        service.handleRawInput(.mouseDown(location: ScreenPoint(x: 10, y: 10), timestamp: 3.0, clickCount: 1, modifiers: []))
        service.handleRawInput(.mouseDragged(location: ScreenPoint(x: 90, y: 10), timestamp: 3.1, modifiers: []))
        service.handleRawInput(.mouseUp(location: ScreenPoint(x: 90, y: 10), timestamp: 3.2, clickCount: 1, modifiers: []))

        service.handleRawInput(.mouseDown(location: ScreenPoint(x: 10, y: 10), timestamp: 4.0, clickCount: 1, modifiers: [.option]))
        service.handleRawInput(.mouseDragged(location: ScreenPoint(x: 90, y: 10), timestamp: 4.1, modifiers: [.option]))
        service.handleRawInput(.mouseUp(location: ScreenPoint(x: 90, y: 10), timestamp: 4.2, clickCount: 1, modifiers: [.option]))

        let dragEvent = await iterator.next()
        XCTAssertEqual(dragEvent?.kind, .drag)
        XCTAssertEqual(dragEvent?.modifiers, [.option])

        // IPC config message round-trip
        let ipcConfig = EventMonitorRuntimeConfiguration(
            holdTriggerDuration: 0.5,
            dragEnabled: false,
            multiClickEnabled: true,
            shiftClickEnabled: false,
            holdEnabled: true,
            addressBarEnabled: false,
            requiredModifiers: [.command]
        )
        let encoded = try EventMonitorIPCMessage.encodeLine(.config(ipcConfig))
        let decoded = try EventMonitorIPCMessage.decodeLine(encoded)
        XCTAssertEqual(decoded, .config(ipcConfig))

        await service.stop()
    }

    func testIPCReadyMessageRoundTripWithCaptureModeAndLegacyCompatibility() throws {
        let richReady = EventMonitorIPCMessage.ready(
            pid: 4242,
            captureMode: .nsEventMonitor,
            isAccessibilityTrusted: false
        )
        let encoded = try EventMonitorIPCMessage.encodeLine(richReady)
        let decoded = try EventMonitorIPCMessage.decodeLine(encoded)
        XCTAssertEqual(decoded, richReady)

        // Legacy payload without captureMode or isAccessibilityTrusted must still decode cleanly.
        let legacyJSON = Data(#"{"type":"ready","pid":99}"#.utf8)
        let decodedLegacy = try EventMonitorIPCMessage.decodeLine(legacyJSON)
        XCTAssertEqual(decodedLegacy, .ready(pid: 99, captureMode: nil, isAccessibilityTrusted: nil))
    }

    func testOutOfProcessPipeHandshakeTriggerDeliveryAndConfigSync() async throws {
        let helperURL = try makeTempMockHelperScript(body: """
        #!/bin/sh
        printf '{"type":"ready","pid":%d,"captureMode":"cgEventTap","isAccessibilityTrusted":true}\\n' "$$"
        printf '{"type":"trigger","event":{"id":"11111111-2222-3333-4444-555555555555","kind":"multiClick","location":{"x":120,"y":240},"modifiers":0,"clickCount":2,"timestamp":"2026-01-01T00:00:00Z","bundleIdentifier":"com.google.Chrome"}}\\n'
        while IFS= read -r line; do
            case "$line" in
                *'"type":"shutdown"'*) exit 0 ;;
            esac
        done
        """)
        defer { try? FileManager.default.removeItem(at: helperURL.deletingLastPathComponent()) }

        let service = EventMonitorService(
            useOutOfProcessProvider: { true },
            outOfProcessBackendFactory: {
                OutOfProcessEventMonitorBackend(
                    executableURL: helperURL,
                    transportMode: .pipe,
                    heartbeatInterval: 5.0,
                    readyTimeout: 2.0,
                    accessibilityTrustProvider: { true }
                )
            },
            inProcessBackendFactory: { StubInputBackend() }
        )

        try await service.start()
        XCTAssertEqual(service.activeBackendKind, .outOfProcess)
        XCTAssertEqual(service.activeCaptureMode, .cgEventTap)

        var iterator = service.events.makeAsyncIterator()
        let event = await iterator.next()
        XCTAssertEqual(event?.kind, .multiClick)
        XCTAssertEqual(event?.bundleIdentifier, "com.google.Chrome")
        XCTAssertEqual(event?.clickCount, 2)

        await service.stop()
        XCTAssertEqual(service.activeBackendKind, .stopped)
    }

    func testOutOfProcessAdHocTCCTrustMismatchFallsBackToInProcessBackend() async throws {
        // Simulates ad-hoc-signed child BobClipEventMonitor failing CGEventTap and falling back to
        // untrusted NSEvent inside the child while parent BobClip.app IS Accessibility-trusted.
        let untrustedHelperURL = try makeTempMockHelperScript(body: """
        #!/bin/sh
        printf '{"type":"ready","pid":%d,"captureMode":"nsEventMonitor","isAccessibilityTrusted":false}\\n' "$$"
        while IFS= read -r line; do
            case "$line" in
                *'"type":"shutdown"'*) exit 0 ;;
            esac
        done
        """)
        defer { try? FileManager.default.removeItem(at: untrustedHelperURL.deletingLastPathComponent()) }

        // 1. Direct OutOfProcessEventMonitorBackend rejects the degraded child with structured error
        // (both when child fell back to nsEventMonitor AND when listen-only cgEventTap reports untrusted).
        let untrustedTapHelperURL = try makeTempMockHelperScript(body: """
        #!/bin/sh
        printf '{"type":"ready","pid":%d,"captureMode":"cgEventTap","isAccessibilityTrusted":false}\\n' "$$"
        while IFS= read -r line; do
            case "$line" in
                *'"type":"shutdown"'*) exit 0 ;;
            esac
        done
        """)
        defer { try? FileManager.default.removeItem(at: untrustedTapHelperURL.deletingLastPathComponent()) }

        for helperURL in [untrustedHelperURL, untrustedTapHelperURL] {
            let directBackend = OutOfProcessEventMonitorBackend(
                executableURL: helperURL,
                transportMode: .pipe,
                heartbeatInterval: 5.0,
                readyTimeout: 2.0,
                accessibilityTrustProvider: { true }
            )
            do {
                try await directBackend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
                XCTFail("Expected helperLacksParentAccessibilityTrust error for \(helperURL.lastPathComponent)")
            } catch let error as EventMonitorBackendError {
                XCTAssertEqual(error, .helperLacksParentAccessibilityTrust)
            }
            await directBackend.stop()
        }

        // 2. EventMonitorService catches the mismatch and transparently falls back to trusted in-process backend.
        let fallbackInProcess = StubInputBackend()
        let service = EventMonitorService(
            useOutOfProcessProvider: { true },
            outOfProcessBackendFactory: {
                OutOfProcessEventMonitorBackend(
                    executableURL: untrustedHelperURL,
                    transportMode: .pipe,
                    heartbeatInterval: 5.0,
                    readyTimeout: 2.0,
                    accessibilityTrustProvider: { true }
                )
            },
            inProcessBackendFactory: { fallbackInProcess }
        )

        try await service.start()
        let isRunning = await service.isRunning
        XCTAssertTrue(isRunning)
        XCTAssertEqual(service.activeBackendKind, .inProcess)
        XCTAssertEqual(fallbackInProcess.startedCount, 1)
        await service.stop()

        // 3. Conversely, when parent is ALSO untrusted, NSEvent child helper IS accepted.
        let untrustedParentService = EventMonitorService(
            useOutOfProcessProvider: { true },
            outOfProcessBackendFactory: {
                OutOfProcessEventMonitorBackend(
                    executableURL: untrustedHelperURL,
                    transportMode: .pipe,
                    heartbeatInterval: 5.0,
                    readyTimeout: 2.0,
                    accessibilityTrustProvider: { false }
                )
            },
            inProcessBackendFactory: { StubInputBackend() }
        )
        try await untrustedParentService.start()
        XCTAssertEqual(untrustedParentService.activeBackendKind, .outOfProcess)
        XCTAssertEqual(untrustedParentService.activeCaptureMode, .nsEventMonitor)
        await untrustedParentService.stop()
    }

    func testOutOfProcessUnavailableEarlyExitAndTimeoutErrors() async throws {
        // 1. Helper reports captureMode = unavailable
        let unavailableURL = try makeTempMockHelperScript(body: """
        #!/bin/sh
        printf '{"type":"ready","pid":%d,"captureMode":"unavailable","isAccessibilityTrusted":false}\\n' "$$"
        exit 2
        """)
        defer { try? FileManager.default.removeItem(at: unavailableURL.deletingLastPathComponent()) }

        let unavailableBackend = OutOfProcessEventMonitorBackend(
            executableURL: unavailableURL,
            transportMode: .pipe,
            readyTimeout: 2.0,
            accessibilityTrustProvider: { false }
        )
        do {
            try await unavailableBackend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
            XCTFail("Expected helperCaptureUnavailable")
        } catch let error as EventMonitorBackendError {
            XCTAssertEqual(error, .helperCaptureUnavailable)
        }

        // 2. Helper exits immediately before sending ready
        let crashBeforeReadyURL = try makeTempMockHelperScript(body: """
        #!/bin/sh
        exit 1
        """)
        defer { try? FileManager.default.removeItem(at: crashBeforeReadyURL.deletingLastPathComponent()) }

        let crashBackend = OutOfProcessEventMonitorBackend(
            executableURL: crashBeforeReadyURL,
            transportMode: .pipe,
            readyTimeout: 2.0
        )
        do {
            try await crashBackend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
            XCTFail("Expected helperExitedBeforeReady")
        } catch let error as EventMonitorBackendError {
            XCTAssertEqual(error, .helperExitedBeforeReady)
        }

        // 3. Helper hangs without sending ready within readyTimeout
        let hangURL = try makeTempMockHelperScript(body: """
        #!/bin/sh
        sleep 5
        """)
        defer { try? FileManager.default.removeItem(at: hangURL.deletingLastPathComponent()) }

        let hangBackend = OutOfProcessEventMonitorBackend(
            executableURL: hangURL,
            transportMode: .pipe,
            readyTimeout: 0.15
        )
        do {
            try await hangBackend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
            XCTFail("Expected helperReadyTimeout")
        } catch let error as EventMonitorBackendError {
            XCTAssertEqual(error, .helperReadyTimeout)
        }
    }

    func testOutOfProcessUnexpectedRuntimeDisconnectFailsOverToInProcess() async throws {
        // Helper starts cleanly as cgEventTap, then exits unexpectedly after 80ms.
        let crashingHelperURL = try makeTempMockHelperScript(body: """
        #!/bin/sh
        printf '{"type":"ready","pid":%d,"captureMode":"cgEventTap","isAccessibilityTrusted":true}\\n' "$$"
        sleep 0.08
        exit 1
        """)
        defer { try? FileManager.default.removeItem(at: crashingHelperURL.deletingLastPathComponent()) }

        let fallbackInProcess = StubInputBackend()
        let service = EventMonitorService(
            useOutOfProcessProvider: { true },
            outOfProcessBackendFactory: {
                OutOfProcessEventMonitorBackend(
                    executableURL: crashingHelperURL,
                    transportMode: .pipe,
                    heartbeatInterval: 5.0,
                    readyTimeout: 2.0,
                    accessibilityTrustProvider: { true }
                )
            },
            inProcessBackendFactory: { fallbackInProcess }
        )

        try await service.start()
        XCTAssertEqual(service.activeBackendKind, .outOfProcess)

        // Wait for helper exit and automatic failover to in-process backend.
        let deadline = Date(timeIntervalSinceNow: 2.0)
        while service.activeBackendKind != .inProcess && Date() < deadline {
            try await Task.sleep(nanoseconds: 15_000_000)
        }

        let stillRunning = await service.isRunning
        XCTAssertTrue(stillRunning)
        XCTAssertEqual(service.activeBackendKind, .inProcess)
        XCTAssertEqual(fallbackInProcess.startedCount, 1)

        await service.stop()
    }

    func testInProcessBackendCaptureModeFallbackOrder() async throws {
        // 1. Default (`preferNSEventMonitor == true`):
        // prefers pure asynchronous `NSEvent.addGlobalMonitorForEvents` first and does NOT create
        // a CGEventTap unless NSEvent monitor installation fails.
        let trustBox = NSLockBox(false)
        let cgInvoked = NSLockBox(false)
        let nsBackend = InProcessEventMonitorBackend(
            accessibilityTrustProvider: { trustBox.get() },
            cgTapInstaller: { _ in
                cgInvoked.set(true)
                return true
            },
            nsMonitorInstaller: { _ in true }
        )
        try await nsBackend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
        XCTAssertEqual(nsBackend.activeCaptureMode, .nsEventMonitor)
        XCTAssertFalse(nsBackend.hasPrivilegedEventAccess)
        XCTAssertFalse(cgInvoked.get(), "Must prefer non-blocking NSEvent monitor before attempting CGEventTap")

        // When Accessibility trust transitions false -> true and backend restarts, NSEvent monitor reports privileged access.
        trustBox.set(true)
        try await nsBackend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
        XCTAssertEqual(nsBackend.activeCaptureMode, .nsEventMonitor)
        XCTAssertTrue(nsBackend.hasPrivilegedEventAccess)
        XCTAssertFalse(cgInvoked.get())

        // Revoking trust and restarting immediately drops privileged access.
        trustBox.set(false)
        try await nsBackend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
        XCTAssertEqual(nsBackend.activeCaptureMode, .nsEventMonitor)
        XCTAssertFalse(nsBackend.hasPrivilegedEventAccess)
        await nsBackend.stop()
        XCTAssertEqual(nsBackend.activeCaptureMode, .unavailable)
        XCTAssertFalse(nsBackend.hasPrivilegedEventAccess)

        // 2. If NSEvent monitor installation fails -> falls back to CGEventTap -> activeCaptureMode == .cgEventTap.
        let cgFallbackBackend = InProcessEventMonitorBackend(
            cgTapInstaller: { _ in true },
            nsMonitorInstaller: { _ in false }
        )
        try await cgFallbackBackend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
        XCTAssertEqual(cgFallbackBackend.activeCaptureMode, .cgEventTap)
        XCTAssertTrue(cgFallbackBackend.hasPrivilegedEventAccess)
        await cgFallbackBackend.stop()
        XCTAssertEqual(cgFallbackBackend.activeCaptureMode, .unavailable)

        // 3. Explicit `preferNSEventMonitor: false` tries CGEventTap first -> NSEvent fallback if CG fails.
        let explicitNSInvoked = NSLockBox(false)
        let explicitCGBackend = InProcessEventMonitorBackend(
            preferNSEventMonitor: false,
            cgTapInstaller: { _ in true },
            nsMonitorInstaller: { _ in
                explicitNSInvoked.set(true)
                return true
            }
        )
        try await explicitCGBackend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
        XCTAssertEqual(explicitCGBackend.activeCaptureMode, .cgEventTap)
        XCTAssertFalse(explicitNSInvoked.get())
        await explicitCGBackend.stop()

        // 4. Both fail -> throws inProcessCaptureUnavailable.
        let failingBackend = InProcessEventMonitorBackend(
            cgTapInstaller: { _ in false },
            nsMonitorInstaller: { _ in false }
        )
        do {
            try await failingBackend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
            XCTFail("Expected inProcessCaptureUnavailable")
        } catch let error as EventMonitorBackendError {
            XCTAssertEqual(error, .inProcessCaptureUnavailable)
        }
        XCTAssertEqual(failingBackend.activeCaptureMode, .unavailable)
    }

    func testOutOfProcessImmediateExitAfterReadyDoesNotClobberFailover() async throws {
        // Repro for post-ready race: helper emits `.ready` and exits immediately (0 ms sleep).
        // Previously OutOfProcessEventMonitorBackend.start() overwrote captureMode back to .cgEventTap
        // after readLoop had already hit EOF, silently preventing failover.
        let instantExitHelperURL = try makeTempMockHelperScript(body: """
        #!/bin/sh
        printf '{"type":"ready","pid":%d,"captureMode":"cgEventTap","isAccessibilityTrusted":true}\\n' "$$"
        exit 0
        """)
        defer { try? FileManager.default.removeItem(at: instantExitHelperURL.deletingLastPathComponent()) }

        // Run multiple iterations to stress the scheduling race between readLoop EOF and start() return.
        for _ in 0..<5 {
            let fallbackInProcess = StubInputBackend()
            let service = EventMonitorService(
                useOutOfProcessProvider: { true },
                outOfProcessBackendFactory: {
                    OutOfProcessEventMonitorBackend(
                        executableURL: instantExitHelperURL,
                        transportMode: .pipe,
                        heartbeatInterval: 5.0,
                        readyTimeout: 2.0,
                        accessibilityTrustProvider: { true }
                    )
                },
                inProcessBackendFactory: { fallbackInProcess }
            )

            try await service.start()
            let deadline = Date(timeIntervalSinceNow: 2.0)
            while service.activeBackendKind != .inProcess && Date() < deadline {
                try await Task.sleep(nanoseconds: 10_000_000)
            }

            let stillRunning = await service.isRunning
            XCTAssertTrue(stillRunning)
            XCTAssertEqual(service.activeBackendKind, .inProcess)
            XCTAssertEqual(fallbackInProcess.startedCount, 1)
            await service.stop()
        }
    }

    func testOutOfProcessDoubleDisconnectDoesNotLeakDuplicateInProcessBackend() async throws {
        let manualDisconnectBackend = ManualDisconnectBackend()
        let createdInProcessCount = NSLockBox(0)
        let startedInProcessCount = NSLockBox(0)

        let service = EventMonitorService(
            useOutOfProcessProvider: { true },
            outOfProcessBackendFactory: { manualDisconnectBackend },
            inProcessBackendFactory: {
                createdInProcessCount.set(createdInProcessCount.get() + 1)
                return SlowStartStubBackend(onStarted: {
                    startedInProcessCount.set(startedInProcessCount.get() + 1)
                })
            }
        )

        try await service.start()
        XCTAssertEqual(service.activeBackendKind, .outOfProcess)

        // Fire disconnect handler twice back-to-back while the first failover is still starting.
        manualDisconnectBackend.triggerDisconnect()
        manualDisconnectBackend.triggerDisconnect()

        let deadline = Date(timeIntervalSinceNow: 2.0)
        while service.activeBackendKind != .inProcess && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertEqual(service.activeBackendKind, .inProcess)
        XCTAssertEqual(createdInProcessCount.get(), 1, "Duplicate failover must not allocate a second in-process backend")
        XCTAssertEqual(startedInProcessCount.get(), 1, "Duplicate failover must not start a leaked in-process backend")
        await service.stop()
    }

    func testOutOfProcessUnixSocketEarlyHelperExitFailsFast() async throws {
        // Helper exits immediately without connecting to --socket; backend must fail fast with
        // helperExitedBeforeReady instead of blocking for the full 5.0s acceptTimeout.
        let instantCrashURL = try makeTempMockHelperScript(body: """
        #!/bin/sh
        exit 1
        """)
        defer { try? FileManager.default.removeItem(at: instantCrashURL.deletingLastPathComponent()) }

        let backend = OutOfProcessEventMonitorBackend(
            executableURL: instantCrashURL,
            transportMode: .unixSocket,
            acceptTimeout: 5.0,
            readyTimeout: 2.0
        )

        let startTime = CFAbsoluteTimeGetCurrent()
        do {
            try await backend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
            XCTFail("Expected helperExitedBeforeReady on early unixSocket child exit")
        } catch let error as EventMonitorBackendError {
            XCTAssertEqual(error, .helperExitedBeforeReady)
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - startTime
        XCTAssertLessThan(elapsed, 1.5, "Unix socket accept waited too long (\(elapsed)s) after child exited")
        await backend.stop()
    }

    func testOutOfProcessPreferNSEventForwardsFlagAndAcceptsMode() async throws {
        let helperURL = try makeTempMockHelperScript(body: """
        #!/bin/sh
        mode="cgEventTap"
        for arg in "$@"; do
            if [ "$arg" = "--prefer-nsevent" ]; then
                mode="nsEventMonitor"
            fi
        done
        printf '{"type":"ready","pid":%d,"captureMode":"%s","isAccessibilityTrusted":true}\\n' "$$" "$mode"
        while IFS= read -r line; do
            case "$line" in
                *'"type":"shutdown"'*) exit 0 ;;
            esac
        done
        """)
        defer { try? FileManager.default.removeItem(at: helperURL.deletingLastPathComponent()) }

        let backend = OutOfProcessEventMonitorBackend(
            executableURL: helperURL,
            transportMode: .pipe,
            heartbeatInterval: 5.0,
            readyTimeout: 2.0,
            preferNSEventMonitor: true,
            accessibilityTrustProvider: { true }
        )
        try await backend.start(onRawEvent: { _ in }, onDirectTrigger: { _ in })
        XCTAssertEqual(backend.activeCaptureMode, .nsEventMonitor)
        await backend.stop()
    }

    func testSafeClickCountDoesNotCrashOnNonMouseNSEvents() throws {
        let keyDown = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "a",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: 0
        ))
        XCTAssertEqual(InProcessEventMonitorBackend.safeClickCount(for: keyDown), 1)

        let flagsChanged = try XCTUnwrap(NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: [.shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: 56
        ))
        XCTAssertEqual(InProcessEventMonitorBackend.safeClickCount(for: flagsChanged), 1)

        let doubleClickDown = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 100, y: 100),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 1,
            clickCount: 2,
            pressure: 1.0
        ))
        XCTAssertEqual(InProcessEventMonitorBackend.safeClickCount(for: doubleClickDown), 2)

        let tripleClickUp = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: NSPoint(x: 100, y: 100),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 2,
            clickCount: 3,
            pressure: 0.0
        ))
        XCTAssertEqual(InProcessEventMonitorBackend.safeClickCount(for: tripleClickUp), 3)
    }

    func testCrossWindowDragAndMultiClickNotSuppressedByWindowBoundsChange() {
        let detector = SelectionGestureDetector(configuration: SelectionGestureDetector.Configuration())

        // 1. Clicking directly from Terminal into an inactive Chrome window and dragging a word:
        // bundleIdentifier and windowNumber change between mouseDown and mouseUp -> must NOT be
        // misclassified as a window drag.
        _ = detector.process(.mouseDown(
            location: ScreenPoint(x: 200, y: 300),
            timestamp: 10.000,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.apple.Terminal",
            windowBounds: ScreenRect(x: 0, y: 0, width: 600, height: 400),
            windowNumber: 10
        ))
        _ = detector.process(.mouseDragged(
            location: ScreenPoint(x: 260, y: 300),
            timestamp: 10.050,
            modifiers: []
        ))
        let crossAppDrag = detector.process(.mouseUp(
            location: ScreenPoint(x: 260, y: 300),
            timestamp: 10.120,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome",
            windowBounds: ScreenRect(x: 120, y: 80, width: 1200, height: 800),
            windowNumber: 20
        ))
        XCTAssertEqual(crossAppDrag.trigger?.kind, .drag)
        XCTAssertEqual(crossAppDrag.trigger?.bundleIdentifier, "com.google.Chrome")

        // 2. Chrome hover/tooltip overlay changes windowNumber during drag -> must NOT suppress drag.
        _ = detector.process(.mouseDown(
            location: ScreenPoint(x: 200, y: 300),
            timestamp: 20.000,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome",
            windowBounds: ScreenRect(x: 120, y: 80, width: 1200, height: 800),
            windowNumber: 20
        ))
        _ = detector.process(.mouseDragged(
            location: ScreenPoint(x: 270, y: 300),
            timestamp: 20.060,
            modifiers: []
        ))
        let overlayDrag = detector.process(.mouseUp(
            location: ScreenPoint(x: 270, y: 300),
            timestamp: 20.130,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome",
            windowBounds: ScreenRect(x: 250, y: 280, width: 180, height: 40),
            windowNumber: 99
        ))
        XCTAssertEqual(overlayDrag.trigger?.kind, .drag)

        // 3. Double-click in Chrome must NEVER be suppressed by window bounds changes.
        _ = detector.process(.mouseDown(
            location: ScreenPoint(x: 300, y: 320),
            timestamp: 30.000,
            clickCount: 2,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome",
            windowBounds: ScreenRect(x: 120, y: 80, width: 1200, height: 800),
            windowNumber: 20
        ))
        let doubleClickUp = detector.process(.mouseUp(
            location: ScreenPoint(x: 301, y: 320),
            timestamp: 30.040,
            clickCount: 2,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome",
            windowBounds: ScreenRect(x: 290, y: 300, width: 140, height: 32),
            windowNumber: 20
        ))
        XCTAssertEqual(doubleClickUp.trigger?.kind, .multiClick)

        // 4. Genuine titlebar drag of the SAME Chrome window (same windowNumber + shifted origin) IS still suppressed.
        _ = detector.process(.mouseDown(
            location: ScreenPoint(x: 300, y: 860),
            timestamp: 40.000,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome",
            windowBounds: ScreenRect(x: 120, y: 80, width: 1200, height: 800),
            windowNumber: 20
        ))
        _ = detector.process(.mouseDragged(
            location: ScreenPoint(x: 420, y: 820),
            timestamp: 40.080,
            modifiers: []
        ))
        let realWindowDrag = detector.process(.mouseUp(
            location: ScreenPoint(x: 420, y: 820),
            timestamp: 40.150,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome",
            windowBounds: ScreenRect(x: 240, y: 40, width: 1200, height: 800),
            windowNumber: 20
        ))
        XCTAssertNil(realWindowDrag.trigger)
    }

    func testEventTapCandidatesNeverUseBlockingDefaultTapAndRequireBothPermissions() {
        let fullMask: CGEventMask = 0xFF
        let mouseMask: CGEventMask = 0x0F

        // 1. Accessibility granted WITHOUT Input Monitoring:
        // must return `[]` so BobClip NEVER creates a blocking `.defaultTap` in `WindowServer`,
        // using pure async `NSEvent.addGlobalMonitorForEvents` instead.
        let axOnly = InProcessEventMonitorBackend.eventTapCandidates(
            hasListenEventAccess: false,
            isAccessibilityTrusted: true,
            fullMask: fullMask,
            mouseOnlyMask: mouseMask
        )
        XCTAssertTrue(axOnly.isEmpty)
        XCTAssertFalse(axOnly.contains { $0.options == .defaultTap })

        // 2. Cached `CGPreflightListenEventAccess() == true` after Accessibility was revoked (`false`):
        // must ALSO return `[]` so stale cached ListenEvent access never creates/re-arms a CGEventTap.
        let staleListenWithoutAX = InProcessEventMonitorBackend.eventTapCandidates(
            hasListenEventAccess: true,
            isAccessibilityTrusted: false,
            fullMask: fullMask,
            mouseOnlyMask: mouseMask
        )
        XCTAssertTrue(staleListenWithoutAX.isEmpty)
        XCTAssertFalse(staleListenWithoutAX.contains { $0.options == .defaultTap })

        // 3. Both ListenEvent and Accessibility active: ONLY passive `.listenOnly` full -> `.listenOnly` mouse-only.
        let withListenAndAX = InProcessEventMonitorBackend.eventTapCandidates(
            hasListenEventAccess: true,
            isAccessibilityTrusted: true,
            fullMask: fullMask,
            mouseOnlyMask: mouseMask
        )
        XCTAssertEqual(withListenAndAX.map(\.options), [.listenOnly, .listenOnly])
        XCTAssertEqual(withListenAndAX.map(\.mask), [fullMask, mouseMask])
        XCTAssertFalse(withListenAndAX.contains { $0.options == .defaultTap })

        // 4. Neither permission granted yet: empty.
        let untrusted = InProcessEventMonitorBackend.eventTapCandidates(
            hasListenEventAccess: false,
            isAccessibilityTrusted: false,
            fullMask: fullMask,
            mouseOnlyMask: mouseMask
        )
        XCTAssertTrue(untrusted.isEmpty)
    }

    func testTapDisableTrackerNeverReenablesUserInputDisableOrRevokedPermissionAndTripsCircuitBreaker() {
        var tracker = TapDisableTracker(
            windowSeconds: 3.0,
            maxTimeoutsInWindow: 2,
            retryDelaySeconds: 0.25
        )

        // 1. User-input disable immediately invalidates instead of re-enabling.
        XCTAssertEqual(
            tracker.actionForDisable(
                isDisabledByUserInput: true,
                isAccessibilityTrusted: true,
                hasListenEventPermission: true,
                now: 10.0
            ),
            .invalidateTap
        )

        // 2. Revoked ListenEvent permission immediately invalidates.
        XCTAssertEqual(
            tracker.actionForDisable(
                isDisabledByUserInput: false,
                isAccessibilityTrusted: true,
                hasListenEventPermission: false,
                now: 11.0
            ),
            .invalidateTap
        )

        // 3. Revoked Accessibility trust immediately invalidates EVEN IF `hasListenEventPermission` is still cached true.
        XCTAssertEqual(
            tracker.actionForDisable(
                isDisabledByUserInput: false,
                isAccessibilityTrusted: false,
                hasListenEventPermission: true,
                now: 12.0
            ),
            .invalidateTap
        )

        // 4. Single timeout while BOTH permissions are valid retries after delay;
        // a second timeout within 3.0s trips the circuit breaker and invalidates.
        XCTAssertEqual(
            tracker.actionForDisable(
                isDisabledByUserInput: false,
                isAccessibilityTrusted: true,
                hasListenEventPermission: true,
                now: 20.0
            ),
            .retryEnableAfterDelay(0.25)
        )
        XCTAssertEqual(
            tracker.actionForDisable(
                isDisabledByUserInput: false,
                isAccessibilityTrusted: true,
                hasListenEventPermission: true,
                now: 21.0
            ),
            .invalidateTap
        )

        // 5. Isolated timeout outside the 3.0s window recovers cleanly after window expiration.
        var spacedTracker = TapDisableTracker(windowSeconds: 3.0, maxTimeoutsInWindow: 2, retryDelaySeconds: 0.25)
        XCTAssertEqual(
            spacedTracker.actionForDisable(
                isDisabledByUserInput: false,
                isAccessibilityTrusted: true,
                hasListenEventPermission: true,
                now: 100.0
            ),
            .retryEnableAfterDelay(0.25)
        )
        XCTAssertEqual(
            spacedTracker.actionForDisable(
                isDisabledByUserInput: false,
                isAccessibilityTrusted: true,
                hasListenEventPermission: true,
                now: 105.0
            ),
            .retryEnableAfterDelay(0.25)
        )
    }

    func testBuiltInPolicyCatalogExcludesSystemSettingsAndSecurityAgents() async {
        let pipeline = PolicyPipeline(configuration: PolicyConfiguration())
        for bundleID in [
            "com.apple.systempreferences",
            "com.apple.settings",
            "com.apple.universalaccessauthwarn",
            "com.apple.coreservices.uiagent"
        ] {
            XCTAssertTrue(
                BuiltInPolicyCatalog.isIncompatibleApp(bundleIdentifier: bundleID),
                "Expected \(bundleID) to be excluded in BuiltInPolicyCatalog.incompatibleBundleIDs"
            )
            let evaluation = await pipeline.evaluate(
                trigger: .drag,
                environment: EnvironmentContext(bundleIdentifier: bundleID, cursorCategory: .iBeam),
                axRole: nil
            )
            XCTAssertFalse(evaluation.decision.allowed, "Trigger must be denied inside \(bundleID)")
        }
    }

    func testResolveTargetApplicationPrefersClickedChromeWindowOverStaleFrontmostApp() {
        // Clicking directly into Chrome while BobClip or Terminal is still frontmost resolves Chrome.
        let fromBobClip = InProcessEventMonitorBackend.resolveTargetApplication(
            frontmostBundleID: AppInfo.bundleIdentifier,
            frontmostPID: 100,
            windowUnderPointOwnerPID: 200,
            windowUnderPointBundleID: "com.google.Chrome",
            windowContainsPoint: true
        )
        XCTAssertEqual(fromBobClip.bundleIdentifier, "com.google.Chrome")
        XCTAssertEqual(fromBobClip.processIdentifier, 200)

        let fromTerminal = InProcessEventMonitorBackend.resolveTargetApplication(
            frontmostBundleID: "com.apple.Terminal",
            frontmostPID: 101,
            windowUnderPointOwnerPID: 200,
            windowUnderPointBundleID: "com.google.Chrome",
            windowContainsPoint: true
        )
        XCTAssertEqual(fromTerminal.bundleIdentifier, "com.google.Chrome")
        XCTAssertEqual(fromTerminal.processIdentifier, 200)

        // Clicking on BobClip's own window must NOT override frontmost Chrome with BobClip's bundle ID.
        let bobClipWindow = InProcessEventMonitorBackend.resolveTargetApplication(
            frontmostBundleID: "com.google.Chrome",
            frontmostPID: 200,
            windowUnderPointOwnerPID: 100,
            windowUnderPointBundleID: AppInfo.bundleIdentifier,
            windowContainsPoint: true
        )
        XCTAssertEqual(bobClipWindow.bundleIdentifier, "com.google.Chrome")
        XCTAssertEqual(bobClipWindow.processIdentifier, 200)

        // Non-containing fallback window must NOT override frontmost application.
        let nonContaining = InProcessEventMonitorBackend.resolveTargetApplication(
            frontmostBundleID: "com.apple.Terminal",
            frontmostPID: 101,
            windowUnderPointOwnerPID: 200,
            windowUnderPointBundleID: "com.google.Chrome",
            windowContainsPoint: false
        )
        XCTAssertEqual(nonContaining.bundleIdentifier, "com.apple.Terminal")
        XCTAssertEqual(nonContaining.processIdentifier, 101)
    }

    func testGestureDetectorRecordsStartLocationAndInitialOrMidDragIBeamCursor() throws {
        let detector = SelectionGestureDetector(configuration: SelectionGestureDetector.Configuration())

        // 1. Direct mouseDown with .iBeam -> mouseUp past text bounds preserves startLocation & .iBeam
        let start1 = ScreenPoint(x: 180, y: 420)
        let end1 = ScreenPoint(x: 680, y: 420)
        _ = detector.process(.mouseDown(
            location: start1,
            timestamp: 100.0,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.antigravity",
            cursorCategory: .iBeam
        ))
        _ = detector.process(.mouseDragged(
            location: end1,
            timestamp: 100.06,
            modifiers: [],
            cursorCategory: .arrow
        ))
        let out1 = detector.process(.mouseUp(
            location: end1,
            timestamp: 100.12,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.antigravity",
            cursorCategory: .pointingHand
        ))
        let trigger1 = try XCTUnwrap(out1.trigger)
        XCTAssertEqual(trigger1.kind, .drag)
        XCTAssertEqual(trigger1.location, end1)
        XCTAssertEqual(trigger1.startLocation, start1)
        XCTAssertEqual(trigger1.initialCursorCategory, .iBeam)

        // 2. Starting slightly in left margin (.arrow), crossing text (.iBeam on drag), releasing in right margin (.arrow)
        let start2 = ScreenPoint(x: 90, y: 420)
        let end2 = ScreenPoint(x: 700, y: 420)
        _ = detector.process(.mouseDown(
            location: start2,
            timestamp: 200.0,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.antigravity",
            cursorCategory: .arrow
        ))
        _ = detector.process(.mouseDragged(
            location: ScreenPoint(x: 320, y: 420),
            timestamp: 200.05,
            modifiers: [],
            cursorCategory: .iBeam
        ))
        let out2 = detector.process(.mouseUp(
            location: end2,
            timestamp: 200.12,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.antigravity",
            cursorCategory: .arrow
        ))
        let trigger2 = try XCTUnwrap(out2.trigger)
        XCTAssertEqual(trigger2.startLocation, start2)
        XCTAssertEqual(trigger2.initialCursorCategory, .iBeam)

        // 3. Async CGEventTap .cursorObserved matches downTimestamp and ignores stale timestamps
        let start3 = ScreenPoint(x: 200, y: 300)
        let end3 = ScreenPoint(x: 450, y: 300)
        _ = detector.process(.mouseDown(
            location: start3,
            timestamp: 300.0,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.antigravity"
        ))
        _ = detector.process(.cursorObserved(category: .arrow, downTimestamp: 299.0)) // stale, ignored
        _ = detector.process(.cursorObserved(category: .iBeam, downTimestamp: 300.0))
        _ = detector.process(.mouseDragged(location: end3, timestamp: 300.08, modifiers: []))
        let out3 = detector.process(.mouseUp(
            location: end3,
            timestamp: 300.15,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.antigravity"
        ))
        let trigger3 = try XCTUnwrap(out3.trigger)
        XCTAssertEqual(trigger3.startLocation, start3)
        XCTAssertEqual(trigger3.initialCursorCategory, .iBeam)

        // 4. IPC round-trip preserves startLocation and initialCursorCategory
        let encoded = try EventMonitorIPCMessage.encodeLine(.trigger(trigger1))
        let decoded = try EventMonitorIPCMessage.decodeLine(encoded)
        guard case .trigger(let roundTripped) = decoded else {
            return XCTFail("Expected .trigger")
        }
        XCTAssertEqual(roundTripped.startLocation, start1)
        XCTAssertEqual(roundTripped.initialCursorCategory, .iBeam)
    }

    func testTripleClickCoalescesDoubleClickAndPreservesModifierFlagsAfterDoubleClick() async throws {
        let backend = StubInputBackend()
        let service = EventMonitorService(
            gestureDetector: SelectionGestureDetector(configuration: SelectionGestureDetector.Configuration()),
            useOutOfProcessProvider: { false },
            inProcessBackendFactory: { backend },
            multiClickCoalesceDelayProvider: { 0.08 }
        )
        try await service.start()
        var iterator = service.events.makeAsyncIterator()

        // 1. Rapid triple-click (click 1 -> click 2 -> click 3 within 80ms coalesce window):
        // must cancel the pending clickCount==2 trigger and emit ONLY clickCount==3 once.
        let pt = ScreenPoint(x: 220, y: 310)
        service.handleRawInput(.mouseDown(location: pt, timestamp: 1.000, clickCount: 1, modifiers: [], bundleIdentifier: "com.apple.Safari"))
        service.handleRawInput(.mouseUp(location: pt, timestamp: 1.030, clickCount: 1, modifiers: [], bundleIdentifier: "com.apple.Safari"))
        service.handleRawInput(.mouseDown(location: pt, timestamp: 1.080, clickCount: 2, modifiers: [], bundleIdentifier: "com.apple.Safari"))
        service.handleRawInput(.mouseUp(location: pt, timestamp: 1.110, clickCount: 2, modifiers: [], bundleIdentifier: "com.apple.Safari"))

        try await Task.sleep(nanoseconds: 25_000_000) // 25ms < 80ms coalesce window
        service.handleRawInput(.mouseDown(location: pt, timestamp: 1.135, clickCount: 3, modifiers: [], bundleIdentifier: "com.apple.Safari"))
        service.handleRawInput(.mouseUp(location: pt, timestamp: 1.165, clickCount: 3, modifiers: [], bundleIdentifier: "com.apple.Safari"))

        let firstEvent = await iterator.next()
        XCTAssertEqual(firstEvent?.kind, .multiClick)
        XCTAssertEqual(firstEvent?.clickCount, 3, "Triple-click must coalesce the intermediate double-click and emit only clickCount==3")

        // 2. Double-click followed by Shift key press (flagsChanged) must NOT cancel the pending double-click.
        service.handleRawInput(.mouseDown(location: pt, timestamp: 2.000, clickCount: 2, modifiers: [], bundleIdentifier: "com.apple.Safari"))
        service.handleRawInput(.mouseUp(location: pt, timestamp: 2.030, clickCount: 2, modifiers: [], bundleIdentifier: "com.apple.Safari"))
        service.handleRawInput(.flagsChanged(timestamp: 2.045, modifiers: [.shift]))

        let secondEvent = await iterator.next()
        XCTAssertEqual(secondEvent?.kind, .multiClick)
        XCTAssertEqual(secondEvent?.clickCount, 2)

        // 3. Double-click immediately cancelled by a single mouseDown elsewhere within the coalesce window.
        service.handleRawInput(.mouseDown(location: pt, timestamp: 3.000, clickCount: 2, modifiers: [], bundleIdentifier: "com.apple.Safari"))
        service.handleRawInput(.mouseUp(location: pt, timestamp: 3.030, clickCount: 2, modifiers: [], bundleIdentifier: "com.apple.Safari"))
        try await Task.sleep(nanoseconds: 20_000_000)
        service.handleRawInput(.mouseDown(location: ScreenPoint(x: 500, y: 500), timestamp: 3.050, clickCount: 1, modifiers: [], bundleIdentifier: "com.apple.Safari"))
        service.handleRawInput(.mouseUp(location: ScreenPoint(x: 500, y: 500), timestamp: 3.080, clickCount: 1, modifiers: [], bundleIdentifier: "com.apple.Safari"))

        // Emit a synthetic marker after the coalesce window; if the cancelled clickCount==2 had fired, it would arrive first.
        try await Task.sleep(nanoseconds: 100_000_000)
        service.injectSyntheticTrigger(kind: .manual, location: pt, bundleIdentifier: "com.apple.Safari")
        let thirdEvent = await iterator.next()
        XCTAssertEqual(thirdEvent?.kind, .manual, "Cancelled double-click must not emit before subsequent manual trigger")

        await service.stop()
    }

    func testAddressBarClickTargetValidationRejectsNewTabFaviconAndButtonsWhilePermittingOmniboxPill() {
        // Real Chrome top-chrome geometry (Quartz top-left coordinates):
        // - Tab strip: y = 30..71; `+` New Tab button at (2858, 30, 28x41) -> click at (2872, 50)
        //   shifts `+` right and places the newly opened tab's favicon at (2872, 50) while auto-focusing Omnibox.
        // - Omnibox pill `AXGroup`: (1885, 76, 1516x34)
        // - `View site information` `AXPopUpButton`: (1890, 81, 24x24)
        // - Omnibox `AXTextField`: (1922, 81, 1435x24)
        // - `Bookmark this tab` `AXButton`: (3365, 81, 24x24)
        let omniboxQuartzFrame = CGRect(x: 1922, y: 81, width: 1435, height: 24)

        // 1. Clicking Chrome's `+` New Tab button / newly opened tab favicon at (2872, 50)
        //    (hitting Chrome's tab-strip overlay `AXGroup`) must NEVER count as an address-bar click.
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 2872, y: 50),
                quartzDownLocation: CGPoint(x: 2872, y: 50),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXGroup",
                hitMatchesOrDescendsFromAddressBar: false
            )
        )

        // 2. Boundary slip: mouseDown on bottom edge of `+` New Tab button (y = 70.5) slipping 5.9pt
        //    down onto top pixel of Omnibox pill (y = 76.4) must still be rejected via quartzDownLocation.
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 2872, y: 76.4),
                quartzDownLocation: CGPoint(x: 2872, y: 70.5),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXGroup",
                hitMatchesOrDescendsFromAddressBar: false
            )
        )

        // 3. Clicking adjacent or inline buttons (`View site information`, `Bookmark this tab`, inline `Translate`)
        //    must be rejected both by frame bounds and by blocked AX role.
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 1902, y: 92),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXPopUpButton",
                hitMatchesOrDescendsFromAddressBar: false
            )
        )
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 3375, y: 92),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXButton",
                hitMatchesOrDescendsFromAddressBar: false
            )
        )
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 3350, y: 92),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXButton",
                hitMatchesOrDescendsFromAddressBar: true
            ),
            "Inline AXButton inside address bar bounds (e.g. Safari Reload / Chrome action chip) must not trigger .addressBar"
        )

        // 4. Legitimate single-click inside Omnibox AXTextField (2100, 92) and inside its 5pt pill padding (2100, 78) -> true.
        XCTAssertTrue(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 2100, y: 92),
                quartzDownLocation: CGPoint(x: 2100, y: 92),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXTextField",
                hitMatchesOrDescendsFromAddressBar: true
            )
        )
        XCTAssertTrue(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 2100, y: 78),
                quartzDownLocation: CGPoint(x: 2100, y: 78),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXGroup",
                hitMatchesOrDescendsFromAddressBar: false
            )
        )

        // 5. Fallback when browser omits AXPosition/AXSize on focused address bar: requires non-blocked hit matching/descending from address bar.
        XCTAssertTrue(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 400, y: 90),
                addressBarQuartzFrame: nil,
                directHitRole: "AXTextField",
                hitMatchesOrDescendsFromAddressBar: true
            )
        )
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 400, y: 50),
                addressBarQuartzFrame: nil,
                directHitRole: "AXGroup",
                hitMatchesOrDescendsFromAddressBar: false
            )
        )
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 410, y: 90),
                quartzDownLocation: CGPoint(x: 400, y: 90),
                addressBarQuartzFrame: nil,
                directHitRole: "AXTextField",
                hitMatchesOrDescendsFromAddressBar: true
            ),
            "Missing AX bounds must still reject pointer movement > 6pt"
        )

        // 6. Presentational child (`AXGroup` / `AXStaticText`) inside an inline or adjacent blocked control
        //    (`AXButton`, `AXPopUpButton`, `AXRadioButton`, `AXTabGroup`), Chrome 159's tab-strip sibling
        //    overlay `AXGroup`, or slipping off a blocked button at `mouseDown` must all be rejected,
        //    while Chrome's Omnibox pill (`AXGroup` inside `AXToolbar`) remains permitted.
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 3350, y: 92),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXGroup",
                ancestorRolesBeforeBoundary: ["AXButton"],
                hitMatchesOrDescendsFromAddressBar: true
            ),
            "AXGroup child inside an inline AXButton must be rejected via ancestor role"
        )
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 3350, y: 92),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXStaticText",
                ancestorRolesBeforeBoundary: ["AXPopUpButton"],
                hitMatchesOrDescendsFromAddressBar: false
            )
        )
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 2872, y: 50),
                addressBarQuartzFrame: nil,
                directHitRole: "AXGroup",
                overlaysTabGroupSibling: true,
                hitMatchesOrDescendsFromAddressBar: true
            ),
            "Chrome 159 tab-strip overlay AXGroup covering a sibling AXTabGroup must resolve to blocked AXTabGroup"
        )
        XCTAssertFalse(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 1924, y: 92),
                quartzDownLocation: CGPoint(x: 1920, y: 92),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXTextField",
                effectiveDownBlockedRole: "AXPopUpButton",
                hitMatchesOrDescendsFromAddressBar: true
            ),
            "Slipping off an inline/adjacent button at mouseDown into AXTextField at mouseUp must be rejected"
        )
        XCTAssertTrue(
            InProcessEventMonitorBackend.isAddressBarClickTargetValid(
                quartzClickLocation: CGPoint(x: 2100, y: 78),
                quartzDownLocation: CGPoint(x: 2100, y: 78),
                addressBarQuartzFrame: omniboxQuartzFrame,
                directHitRole: "AXGroup",
                ancestorRolesBeforeBoundary: ["AXToolbar"],
                hitMatchesOrDescendsFromAddressBar: false
            ),
            "AXToolbar encloses the browser address bar pill itself and must not block Omnibox pill padding"
        )

        // 7. Multi-display negative Quartz Y coordinates (secondary display arranged above primary screen):
        let upperDisplayOmnibox = CGRect(x: 420, y: -999, width: 1100, height: 24)
        let upperPrimaryHeight = 1117.0
        let upperFaviconAppKit = ScreenCoordinateConverter.quartzToAppKit(
            point: CGPoint(x: 880, y: -1030),
            primaryScreenHeight: upperPrimaryHeight
        )
        let upperOmniboxAppKit = ScreenCoordinateConverter.quartzToAppKit(
            point: CGPoint(x: 700, y: -988),
            primaryScreenHeight: upperPrimaryHeight
        )
        XCTAssertFalse(
            AddressBarClickPolicy.isClickTargetValid(
                quartzClickLocation: ScreenCoordinateConverter.appKitToQuartz(
                    point: upperFaviconAppKit,
                    primaryScreenHeight: upperPrimaryHeight
                ),
                addressBarQuartzFrame: upperDisplayOmnibox,
                effectiveClickBlockedRole: nil,
                hitMatchesOrDescendsFromAddressBar: false
            )
        )
        XCTAssertTrue(
            AddressBarClickPolicy.isClickTargetValid(
                quartzClickLocation: ScreenCoordinateConverter.appKitToQuartz(
                    point: upperOmniboxAppKit,
                    primaryScreenHeight: upperPrimaryHeight
                ),
                addressBarQuartzFrame: upperDisplayOmnibox,
                effectiveClickBlockedRole: nil,
                hitMatchesOrDescendsFromAddressBar: true
            )
        )
    }

    func testPhysicalMouseReleaseImmediatelyPreventsPhantomHoldDuringDelayedMouseUpIPC() async throws {
        let config = SelectionGestureDetector.Configuration(
            holdTriggerDuration: 0.06,
            holdEnabled: true,
            addressBarEnabled: true
        )
        let detector = SelectionGestureDetector(configuration: config)
        let service = EventMonitorService(
            gestureDetector: detector,
            useOutOfProcessProvider: { false },
            inProcessBackendFactory: { StubInputBackend() },
            multiClickCoalesceDelayProvider: { 0 }
        )
        try await service.start()
        var iterator = service.events.makeAsyncIterator()

        let clickPt = ScreenPoint(x: 2395, y: 1067)

        // 1. Normal 25ms click (< 60ms hold duration) where physical release happens at t=25ms,
        //    but async `.mouseUp` delivery is delayed by 110ms (simulating slow AX IPC during Chrome New Tab creation):
        //    MUST NOT emit a phantom `.hold` trigger while `.mouseUp` is in flight.
        detector.notePhysicalMouseDown()
        service.handleRawInput(.mouseDown(
            location: clickPt,
            timestamp: 10.000,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome"
        ))
        try await Task.sleep(nanoseconds: 25_000_000)
        _ = detector.notePhysicalMouseRelease()

        // Wait past the 60ms hold timer deadline before delivering `.mouseUp`.
        try await Task.sleep(nanoseconds: 90_000_000)
        service.handleRawInput(.mouseUp(
            location: clickPt,
            timestamp: 10.025,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome",
            isAddressBarFocused: false
        ))

        // 2. Ultra-fast 2ms tap where physical down + physical release BOTH occur on the callback thread
        //    before `.mouseDown` is processed on the async queue: MUST NOT schedule a phantom `.hold`.
        detector.notePhysicalMouseDown()
        _ = detector.notePhysicalMouseRelease()
        service.handleRawInput(.mouseDown(
            location: clickPt,
            timestamp: 20.000,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome"
        ))
        try await Task.sleep(nanoseconds: 90_000_000)
        service.handleRawInput(.mouseUp(
            location: clickPt,
            timestamp: 20.002,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome",
            isAddressBarFocused: false
        ))

        // 3. Subsequent genuine physical press-and-hold (button kept physically pressed) MUST still fire `.hold`.
        let holdPt = ScreenPoint(x: 2100, y: 988)
        detector.notePhysicalMouseDown()
        service.handleRawInput(.mouseDown(
            location: holdPt,
            timestamp: 30.000,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome"
        ))

        let nextTrigger = await iterator.next()
        XCTAssertEqual(nextTrigger?.kind, .hold, "Only the genuine physical hold may emit; released clicks must never emit phantom .hold")
        XCTAssertEqual(nextTrigger?.location, holdPt)

        _ = detector.notePhysicalMouseRelease()
        service.handleRawInput(.mouseUp(
            location: holdPt,
            timestamp: 30.120,
            clickCount: 1,
            modifiers: [],
            bundleIdentifier: "com.google.Chrome",
            isAddressBarFocused: false
        ))
        await service.stop()
    }

    private func makeTempMockHelperScript(body: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-mock-helper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scriptURL = dir.appendingPathComponent("BobClipEventMonitor")
        try Data(body.utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        return scriptURL
    }
}

private final class NSLockBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) { self.value = value }
    func get() -> T { lock.withLock { value } }
    func set(_ newValue: T) { lock.withLock { value = newValue } }
}

private final class RecordingConfigBackend: InputEventBackend, @unchecked Sendable {
    var lastConfig: EventMonitorRuntimeConfiguration?

    func start(
        onRawEvent: @escaping @Sendable (RawInputEvent) -> Void,
        onDirectTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) async throws {
        _ = onRawEvent
        _ = onDirectTrigger
    }

    func updateConfiguration(_ config: EventMonitorRuntimeConfiguration) async {
        lastConfig = config
    }

    func stop() async {}
}

private final class ManualDisconnectBackend: InputEventBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable () -> Void)?
    private var mode: EventMonitorCaptureMode = .unavailable

    var activeCaptureMode: EventMonitorCaptureMode { lock.withLock { mode } }

    func start(
        onRawEvent: @escaping @Sendable (RawInputEvent) -> Void,
        onDirectTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) async throws {
        _ = onRawEvent
        _ = onDirectTrigger
        lock.withLock { mode = .cgEventTap }
    }

    func setDisconnectHandler(_ handler: (@Sendable () -> Void)?) {
        lock.withLock { self.handler = handler }
    }

    func triggerDisconnect() {
        let callback = lock.withLock { () -> (@Sendable () -> Void)? in
            mode = .unavailable
            return handler
        }
        callback?()
    }

    func stop() async {
        lock.withLock {
            mode = .unavailable
            handler = nil
        }
    }
}

private final class SlowStartStubBackend: InputEventBackend, @unchecked Sendable {
    private let onStarted: @Sendable () -> Void

    init(onStarted: @escaping @Sendable () -> Void) {
        self.onStarted = onStarted
    }

    func start(
        onRawEvent: @escaping @Sendable (RawInputEvent) -> Void,
        onDirectTrigger: @escaping @Sendable (SelectionTriggerEvent) -> Void
    ) async throws {
        _ = onRawEvent
        _ = onDirectTrigger
        try? await Task.sleep(nanoseconds: 40_000_000)
        onStarted()
    }

    func stop() async {}
}
