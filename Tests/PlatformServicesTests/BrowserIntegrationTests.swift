import BobClipCore
import Foundation
import os
import XCTest
@testable import PlatformServices

private final class MockScriptRunner: ScriptRunning, Sendable {
    let recordedAppleScripts = OSAllocatedUnfairLock<[String]>(initialState: [])
    let nextResult: ScriptRunResult

    init(nextResult: ScriptRunResult = ScriptRunResult()) {
        self.nextResult = nextResult
    }

    func runAppleScript(
        source: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> ScriptRunResult {
        recordedAppleScripts.withLock { $0.append(source) }
        return nextResult
    }

    func runShellScript(
        script: String,
        interpreter: String?,
        shellMode: ShellMode,
        environment: [String: String],
        standardInput: String?,
        workingDirectory: URL?,
        timeout: TimeInterval
    ) async throws -> ScriptRunResult {
        ScriptRunResult()
    }

    func runShortcut(
        name: String,
        inputText: String?,
        timeout: TimeInterval
    ) async throws -> ScriptRunResult {
        ScriptRunResult()
    }
}

final class BrowserIntegrationTests: XCTestCase {
    func testSupportedBundleIdentifiersAndFamilies() {
        let browser = BrowserIntegration(scriptRunner: MockScriptRunner())

        XCTAssertEqual(browser.family(for: "com.apple.Safari"), .safari)
        XCTAssertEqual(browser.family(for: "com.kagi.kagimacOS"), .safari)

        let chromiumBundles = [
            "com.google.Chrome",
            "com.brave.Browser",
            "com.microsoft.edgemac",
            "com.vivaldi.Vivaldi",
            "com.operasoftware.Opera",
            "com.pushplaylabs.sidekick",
            "com.sigmaos.sigmaos.macos",
            "ai.perplexity.comet",
            "com.openai.atlas",
            "net.imput.helium",
            "com.ecosia.macos"
        ]
        for bundleID in chromiumBundles {
            XCTAssertTrue(browser.supportsBundleIdentifier(bundleID), "Expected support for \(bundleID)")
            XCTAssertEqual(browser.family(for: bundleID), .chromium)
        }

        XCTAssertEqual(browser.family(for: "company.thebrowser.Browser"), .arc)
        XCTAssertEqual(browser.family(for: "company.thebrowser.dia"), .arc)
        XCTAssertEqual(browser.family(for: "dev.serafim.fast"), .yab)
        XCTAssertFalse(browser.supportsBundleIdentifier("com.apple.TextEdit"))
        XCTAssertNil(browser.family(for: "com.apple.TextEdit"))
    }

    func testActiveTabTemplateRenderingAndNonLaunchingGuard() {
        let browser = BrowserIntegration(scriptRunner: MockScriptRunner())

        let safariScript = browser.activeTabAppleScript(for: "com.apple.Safari")
        XCTAssertNotNil(safariScript)
        XCTAssertTrue(safariScript?.contains(#"if application id "com.apple.Safari" is not running then return missing value"#) == true)
        XCTAssertTrue(safariScript?.contains("with timeout of 3 seconds") == true)
        XCTAssertTrue(safariScript?.contains("current tab of front window") == true)

        let chromeScript = browser.activeTabAppleScript(for: "com.google.Chrome")
        XCTAssertTrue(chromeScript?.contains("active tab of front window") == true)
        XCTAssertTrue(chromeScript?.contains("title of targetTab") == true)

        let arcScript = browser.activeTabAppleScript(for: "company.thebrowser.Browser")
        XCTAssertTrue(arcScript?.contains("active tab of front window") == true)

        let yabScript = browser.activeTabAppleScript(for: "dev.serafim.fast")
        XCTAssertTrue(yabScript?.contains(#"if application id "dev.serafim.fast" is not running then return missing value"#) == true)
    }

    func testQueryActiveTabAndOpenTabExecutionWithMockRunner() async throws {
        let mock = MockScriptRunner(
            nextResult: ScriptRunResult(
                exitCode: 0,
                standardOutput: "https://swift.org/documentation\nSwift Documentation"
            )
        )
        let browser = BrowserIntegration(scriptRunner: mock)

        let info = try await browser.queryActiveTab(bundleIdentifier: "com.google.Chrome")
        XCTAssertEqual(info?.url, URL(string: "https://swift.org/documentation"))
        XCTAssertEqual(info?.title, "Swift Documentation")

        let targetURL = try XCTUnwrap(URL(string: "https://example.com/q?x=1"))
        let opened = try await browser.openTab(
            url: targetURL,
            bundleIdentifier: "com.google.Chrome",
            inBackground: true,
            atEnd: false
        )
        XCTAssertTrue(opened)

        let scripts = mock.recordedAppleScripts.withLock { $0 }
        XCTAssertEqual(scripts.count, 2)
        XCTAssertTrue(scripts[1].contains("active tab index of front window"))
        XCTAssertTrue(scripts[1].contains("after active tab of front window"))

        // Non-running browser returns missing value -> nil BrowserTabInfo
        let nonRunningMock = MockScriptRunner(nextResult: ScriptRunResult(exitCode: 0, standardOutput: ""))
        let nonRunningBrowser = BrowserIntegration(scriptRunner: nonRunningMock)
        let nilInfo = try await nonRunningBrowser.queryActiveTab(bundleIdentifier: "com.apple.Safari")
        XCTAssertNil(nilInfo)
    }
}
