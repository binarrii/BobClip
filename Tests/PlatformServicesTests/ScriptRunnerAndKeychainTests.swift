import BobClipCore
import Foundation
import XCTest
@testable import PlatformServices

final class ScriptRunnerAndKeychainTests: XCTestCase {
    func testAppleScriptInProcessExecutionAndHandlerAndTimeout() async throws {
        let suite = "com.bobclip.tests.script.\(UUID().uuidString)"
        let ud = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { ud.removePersistentDomain(forName: suite) }

        let defaults = DefaultsStore(defaults: ud)
        defaults.useXPCScriptRunner = false
        let runner = ScriptRunnerService(defaults: defaults)

        // Simple expression
        let exprResult = try await runner.runAppleScript(
            source: #"return "BobClip-" & (2 + 3)"#,
            arguments: [],
            timeout: 5.0
        )
        XCTAssertTrue(exprResult.succeeded, "stderr: \(exprResult.standardError)")
        XCTAssertEqual(exprResult.standardOutput, "BobClip-5")

        // `on run argv` with arguments
        let argvResult = try await runner.runAppleScript(
            source: """
            on run argv
                return (item 1 of argv) & ":" & (item 2 of argv)
            end run
            """,
            arguments: ["alpha", "beta"],
            timeout: 5.0
        )
        XCTAssertTrue(argvResult.succeeded, "stderr: \(argvResult.standardError)")
        XCTAssertEqual(argvResult.standardOutput, "alpha:beta")

        // Custom handler execution
        let handlerResult = try await runner.runAppleScriptHandler(
            "greet",
            inSource: """
            on greet(who, suffix)
                return "Hello, " & who & suffix
            end greet
            """,
            arguments: ["World", "!"],
            timeout: 5.0
        )
        XCTAssertTrue(handlerResult.succeeded, "stderr: \(handlerResult.standardError)")
        XCTAssertEqual(handlerResult.standardOutput, "Hello, World!")

        // Syntax/runtime error reporting
        let badResult = try await runner.runAppleScript(
            source: "this is not valid applescript syntax !!!",
            arguments: [],
            timeout: 5.0
        )
        XCTAssertFalse(badResult.succeeded)
        XCTAssertFalse(badResult.standardError.isEmpty)

        // Timeout enforcement
        let timeoutResult = try await runner.runAppleScript(
            source: "delay 2\nreturn \"late\"",
            arguments: [],
            timeout: 0.2
        )
        XCTAssertTrue(timeoutResult.timedOut)
        XCTAssertFalse(timeoutResult.succeeded)

        // Compiled .scpt file execution & caching
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/osacompile") {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("bobclip-scpt-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let sourceURL = tempDir.appendingPathComponent("test.applescript")
            let scptURL = tempDir.appendingPathComponent("test.scpt")
            let scriptText = """
            on run argv
                return "compiled:" & (item 1 of argv)
            end run
            """
            try Data(scriptText.utf8).write(to: sourceURL)

            let compileProc = Process()
            compileProc.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
            compileProc.arguments = ["-o", scptURL.path, sourceURL.path]
            try compileProc.run()
            compileProc.waitUntilExit()
            XCTAssertEqual(compileProc.terminationStatus, 0)

            let compiledResult = try await runner.runCompiledAppleScript(
                at: scptURL,
                arguments: ["cached"],
                timeout: 5.0
            )
            XCTAssertTrue(compiledResult.succeeded, "stderr: \(compiledResult.standardError)")
            XCTAssertEqual(compiledResult.standardOutput, "compiled:cached")
        }

        // XPC fallback verification: when useXPCScriptRunner = true and XPC connection invalidates
        // outside a bundled .app, ScriptRunnerService seamlessly falls back to in-process AppleScript.
        defaults.useXPCScriptRunner = true
        let fallbackRunner = ScriptRunnerService(
            defaults: defaults,
            xpcServiceAvailable: { true }
        )
        let fallbackResult = try await fallbackRunner.runAppleScript(
            source: #"return "fallback-ok""#,
            arguments: [],
            timeout: 5.0
        )
        XCTAssertTrue(fallbackResult.succeeded, "stderr: \(fallbackResult.standardError)")
        XCTAssertEqual(fallbackResult.standardOutput, "fallback-ok")

        // Repeated subsequent shortcut / subprocess runs must remain clean after AppleScript timeouts
        for _ in 0..<2 {
            let postTimeoutResult = try await runner.runShellScript(
                script: "printf ok",
                interpreter: "/bin/sh",
                shellMode: .none,
                timeout: 5.0
            )
            XCTAssertEqual(postTimeoutResult.standardOutput, "ok")
        }
    }

    func testShellScriptModesEnvironmentStdinAndTimeout() async throws {
        let runner = ScriptRunnerService()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-shell-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // .none shell mode with extension environment variables, stdin, and working directory
        let result = try await runner.runShellScript(
            script: """
            input=$(cat)
            printf "%s|%s|%s" "$BOBCLIP_TEXT" "$input" "$(pwd -P)"
            """,
            interpreter: "/bin/sh",
            shellMode: .none,
            environment: ["BOBCLIP_TEXT": "SelectedText", "POPCLIP_TEXT": "SelectedText"],
            standardInput: "StdinPayload",
            workingDirectory: tempDir,
            timeout: 5.0
        )
        XCTAssertTrue(result.succeeded, "stderr: \(result.standardError)")
        let cResolved = realpath(tempDir.path, nil)
        let expectedPath = cResolved.map { ptr -> String in
            defer { free(ptr) }
            return String(cString: ptr)
        } ?? tempDir.resolvingSymlinksInPath().path
        XCTAssertEqual(result.standardOutput, "SelectedText|StdinPayload|\(expectedPath)")

        // .nonlogin and .login modes
        for mode in [ShellMode.nonlogin, ShellMode.login] {
            let modeResult = try await runner.runShellScript(
                script: "printf 'mode-ok'",
                interpreter: "/bin/sh",
                shellMode: mode,
                environment: [:],
                standardInput: nil,
                workingDirectory: nil,
                timeout: 5.0
            )
            XCTAssertTrue(modeResult.succeeded, "mode \(mode) failed: \(modeResult.standardError)")
            XCTAssertEqual(modeResult.standardOutput, "mode-ok")
        }

        // Large output (>128 KiB) must not deadlock pipe buffers
        let largeResult = try await runner.runShellScript(
            script: "dd if=/dev/zero bs=1024 count=160 2>/dev/null | tr '\\0' 'A'",
            interpreter: "/bin/sh",
            shellMode: .none,
            environment: [:],
            standardInput: nil,
            workingDirectory: nil,
            timeout: 5.0
        )
        XCTAssertTrue(largeResult.succeeded)
        XCTAssertEqual(largeResult.standardOutput.count, 160 * 1024)

        // Timeout
        let timeoutResult = try await runner.runShellScript(
            script: "sleep 3",
            interpreter: "/bin/sh",
            shellMode: .none,
            environment: [:],
            standardInput: nil,
            workingDirectory: nil,
            timeout: 0.2
        )
        XCTAssertTrue(timeoutResult.timedOut)
        XCTAssertFalse(timeoutResult.succeeded)
    }

    func testShellScriptHandlesArchiveFileAndMissingWorkingDirectory() async throws {
        let runner = ScriptRunnerService()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-wd-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Passing an archive file URL as workingDirectory must fall back to its parent directory instead of failing with ENOTDIR.
        let fakeArchive = tempDir.appendingPathComponent("demo.bobclipextz")
        try Data("zip-bytes".utf8).write(to: fakeArchive)

        let fileWDResult = try await runner.runShellScript(
            script: #"printf "%s|%s" "$BOBCLIP_TEXT" "$(pwd -P)""#,
            interpreter: nil,
            shellMode: .login,
            environment: ["BOBCLIP_TEXT": "serendipity"],
            standardInput: "serendipity",
            workingDirectory: fakeArchive,
            timeout: 5.0
        )
        XCTAssertTrue(fileWDResult.succeeded, "stderr: \(fileWDResult.standardError)")
        let cResolved = realpath(tempDir.path, nil)
        let expectedParent = cResolved.map { ptr -> String in
            defer { free(ptr) }
            return String(cString: ptr)
        } ?? tempDir.resolvingSymlinksInPath().path
        XCTAssertEqual(fileWDResult.standardOutput, "serendipity|\(expectedParent)")

        // Passing a non-existent directory must also succeed instead of throwing ENOENT.
        let missingDir = tempDir.appendingPathComponent("does-not-exist", isDirectory: true)
        let missingWDResult = try await runner.runShellScript(
            script: #"printf "%s" "$POPCLIP_TEXT""#,
            interpreter: nil,
            shellMode: .none,
            environment: ["POPCLIP_TEXT": "划词翻译"],
            standardInput: nil,
            workingDirectory: missingDir,
            timeout: 5.0
        )
        XCTAssertTrue(missingWDResult.succeeded, "stderr: \(missingWDResult.standardError)")
        XCTAssertEqual(missingWDResult.standardOutput, "划词翻译")
    }

    func testRunShortcutArgumentWiringWithMockExecutable() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-shortcut-mock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mockShortcutBin = tempDir.appendingPathComponent("mock-shortcuts")
        let script = """
        #!/bin/sh
        subcmd="$1"
        name="$2"
        shift 2
        in_file=""
        out_file=""
        while [ $# -gt 0 ]; do
          case "$1" in
            --input-path) in_file="$2"; shift 2 ;;
            --output-path) out_file="$2"; shift 2 ;;
            --output-type) shift 2 ;;
            *) shift ;;
          esac
        done
        in_val=$(cat "$in_file")
        printf "%s:%s:%s" "$subcmd" "$name" "$in_val" > "$out_file"
        """
        try Data(script.utf8).write(to: mockShortcutBin)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mockShortcutBin.path)

        let runner = ScriptRunnerService(shortcutsExecutablePath: mockShortcutBin.path)
        let result = try await runner.runShortcut(name: "Title Case", inputText: "hello", timeout: 5.0)
        XCTAssertTrue(result.succeeded, "stderr: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "run:Title Case:hello")
    }

    func testExtensionKeychainServiceScopesAndCodable() throws {
        let backing = InMemoryKeychainStore()
        let keychain = ExtensionKeychainService(store: backing)

        try keychain.writeSecret("local-tok", extensionIdentifier: "ext.demo", key: "token", scope: .local)
        try keychain.writeSecret("sync-tok", extensionIdentifier: "ext.demo", key: "token", scope: .sync)

        XCTAssertEqual(try keychain.readSecret(extensionIdentifier: "ext.demo", key: "token", scope: .local), "local-tok")
        XCTAssertEqual(try keychain.readSecret(extensionIdentifier: "ext.demo", key: "token", scope: .sync), "sync-tok")

        struct OAuthToken: Codable, Equatable {
            let accessToken: String
            let expiresIn: Int
        }
        let token = OAuthToken(accessToken: "abc", expiresIn: 3600)
        try keychain.writeCodable(token, extensionIdentifier: "ext.demo", key: "oauth", scope: .local)
        XCTAssertEqual(
            try keychain.readCodable(OAuthToken.self, extensionIdentifier: "ext.demo", key: "oauth", scope: .local),
            token
        )

        try keychain.deleteAllSecrets(extensionIdentifier: "ext.demo", scope: .local)
        XCTAssertNil(try keychain.readSecret(extensionIdentifier: "ext.demo", key: "token", scope: .local))
        XCTAssertEqual(try keychain.readSecret(extensionIdentifier: "ext.demo", key: "token", scope: .sync), "sync-tok")
    }
}
