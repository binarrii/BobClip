import BobClipCore
import ExtensionsRuntime
import Foundation
import os

final class MockScriptRunner: ScriptRunning, @unchecked Sendable {
    struct AppleScriptCall: Equatable, Sendable {
        let source: String
        let arguments: [String]
    }

    struct ShellScriptCall: Equatable, Sendable {
        let script: String
        let interpreter: String?
        let shellMode: ShellMode
        let environment: [String: String]
        let standardInput: String?
        let workingDirectory: URL?
    }

    struct ShortcutCall: Equatable, Sendable {
        let name: String
        let inputText: String?
    }

    private struct State {
        var appleScriptCalls: [AppleScriptCall] = []
        var shellScriptCalls: [ShellScriptCall] = []
        var shortcutCalls: [ShortcutCall] = []
        var appleScriptResult = ScriptRunResult(exitCode: 0, standardOutput: "osa-ok")
        var shellScriptResult = ScriptRunResult(exitCode: 0, standardOutput: "shell-ok")
        var shortcutResult = ScriptRunResult(exitCode: 0, standardOutput: "shortcut-ok")
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var appleScriptCalls: [AppleScriptCall] { state.withLock { $0.appleScriptCalls } }
    var shellScriptCalls: [ShellScriptCall] { state.withLock { $0.shellScriptCalls } }
    var shortcutCalls: [ShortcutCall] { state.withLock { $0.shortcutCalls } }

    func setAppleScriptResult(_ result: ScriptRunResult) {
        state.withLock { $0.appleScriptResult = result }
    }

    func setShellScriptResult(_ result: ScriptRunResult) {
        state.withLock { $0.shellScriptResult = result }
    }

    func setShortcutResult(_ result: ScriptRunResult) {
        state.withLock { $0.shortcutResult = result }
    }

    func runAppleScript(source: String, arguments: [String], timeout: TimeInterval) async throws -> ScriptRunResult {
        state.withLock {
            $0.appleScriptCalls.append(AppleScriptCall(source: source, arguments: arguments))
            return $0.appleScriptResult
        }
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
        state.withLock {
            $0.shellScriptCalls.append(ShellScriptCall(
                script: script,
                interpreter: interpreter,
                shellMode: shellMode,
                environment: environment,
                standardInput: standardInput,
                workingDirectory: workingDirectory
            ))
            return $0.shellScriptResult
        }
    }

    func runShortcut(name: String, inputText: String?, timeout: TimeInterval) async throws -> ScriptRunResult {
        state.withLock {
            $0.shortcutCalls.append(ShortcutCall(name: name, inputText: inputText))
            return $0.shortcutResult
        }
    }
}

final class MockActionHost: ActionHostProviding, RichPasteboardActionHost, @unchecked Sendable {
    struct RichCopyCall: Equatable, Sendable {
        let text: String
        let html: String?
        let rtfData: Data?
        let plainTextOnly: Bool
    }

    struct PasteCall: Equatable, Sendable {
        let text: String
        let plainTextOnly: Bool
    }

    struct OpenURLCall: Equatable, Sendable {
        let url: URL
        let bundleIdentifier: String?
        let inBackground: Bool
    }

    let mockScriptRunner = MockScriptRunner()
    var scriptRunner: any ScriptRunning { mockScriptRunner }

    private struct State {
        var copiedTexts: [String] = []
        var richCopyCalls: [RichCopyCall] = []
        var pastedCalls: [PasteCall] = []
        var keyCombos: [KeyComboSpec] = []
        var openedURLs: [OpenURLCall] = []
        var feedbacks: [ExecutionFeedback] = []
        var secrets: [String: String] = [:]
        var httpRequests: [HTTPRequestSpec] = []
        var logs: [String] = []
        var httpResponder: (@Sendable (HTTPRequestSpec) throws -> HTTPResponseSpec)?
        var asyncHTTPResponder: (@Sendable (HTTPRequestSpec) async throws -> HTTPResponseSpec)?
        var keyComboHandler: (@Sendable (KeyComboSpec) async -> Void)?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var copiedTexts: [String] { state.withLock { $0.copiedTexts } }
    var richCopyCalls: [RichCopyCall] { state.withLock { $0.richCopyCalls } }
    var pastedCalls: [PasteCall] { state.withLock { $0.pastedCalls } }
    var keyCombos: [KeyComboSpec] { state.withLock { $0.keyCombos } }
    var openedURLs: [OpenURLCall] { state.withLock { $0.openedURLs } }
    var feedbacks: [ExecutionFeedback] { state.withLock { $0.feedbacks } }
    var httpRequests: [HTTPRequestSpec] { state.withLock { $0.httpRequests } }
    var logs: [String] { state.withLock { $0.logs } }

    func clearOpenedURLs() {
        state.withLock { $0.openedURLs.removeAll() }
    }

    func setHTTPResponder(_ responder: @escaping @Sendable (HTTPRequestSpec) throws -> HTTPResponseSpec) {
        state.withLock { $0.httpResponder = responder }
    }

    func setAsyncHTTPResponder(_ responder: @escaping @Sendable (HTTPRequestSpec) async throws -> HTTPResponseSpec) {
        state.withLock { $0.asyncHTTPResponder = responder }
    }

    func setKeyComboHandler(_ handler: @escaping @Sendable (KeyComboSpec) async -> Void) {
        state.withLock { $0.keyComboHandler = handler }
    }

    func copyText(_ text: String) async throws {
        state.withLock { $0.copiedTexts.append(text) }
    }

    func copyRichText(_ text: String, html: String?, rtfData: Data?, plainTextOnly: Bool) async throws {
        state.withLock {
            $0.copiedTexts.append(text)
            $0.richCopyCalls.append(RichCopyCall(text: text, html: html, rtfData: rtfData, plainTextOnly: plainTextOnly))
        }
    }

    func pasteText(_ text: String, plainTextOnly: Bool) async throws {
        state.withLock { $0.pastedCalls.append(PasteCall(text: text, plainTextOnly: plainTextOnly)) }
    }

    func performKeyCombo(_ combo: KeyComboSpec) async throws {
        let handler = state.withLock { state -> (@Sendable (KeyComboSpec) async -> Void)? in
            state.keyCombos.append(combo)
            return state.keyComboHandler
        }
        await handler?(combo)
    }

    func openURL(_ url: URL, bundleIdentifier: String?, inBackground: Bool) async throws {
        state.withLock { $0.openedURLs.append(OpenURLCall(url: url, bundleIdentifier: bundleIdentifier, inBackground: inBackground)) }
    }

    func showFeedback(_ feedback: ExecutionFeedback) async {
        state.withLock { $0.feedbacks.append(feedback) }
    }

    func readSecret(extensionId: String, key: String, scope: AuthKeychainScope) async throws -> String? {
        state.withLock { $0.secrets["\(scope.rawValue):\(extensionId):\(key)"] }
    }

    func writeSecret(_ value: String?, extensionId: String, key: String, scope: AuthKeychainScope) async throws {
        state.withLock {
            let k = "\(scope.rawValue):\(extensionId):\(key)"
            if let value {
                $0.secrets[k] = value
            } else {
                $0.secrets.removeValue(forKey: k)
            }
        }
    }

    func performHTTPRequest(_ request: HTTPRequestSpec) async throws -> HTTPResponseSpec {
        let (syncResp, asyncResp) = state.withLock { state -> (
            (@Sendable (HTTPRequestSpec) throws -> HTTPResponseSpec)?,
            (@Sendable (HTTPRequestSpec) async throws -> HTTPResponseSpec)?
        ) in
            state.httpRequests.append(request)
            return (state.httpResponder, state.asyncHTTPResponder)
        }
        if let asyncResp {
            return try await asyncResp(request)
        }
        if let syncResp {
            return try syncResp(request)
        }
        return HTTPResponseSpec(statusCode: 200, headers: ["Content-Type": "application/json"], body: Data("{\"ok\":true}".utf8))
    }

    func logMessage(_ message: String, privateDetail: String?) async {
        state.withLock { $0.logs.append(message) }
    }
}

final class MockDictionaryLookup: DictionaryLookupProviding, @unchecked Sendable {
    private let definitions = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    init(_ initial: [String: String] = [:]) {
        definitions.withLock { $0 = initial }
    }

    func hasDefinition(for term: String) -> Bool {
        definitions.withLock { $0[term] != nil }
    }

    func definition(for term: String) -> String? {
        definitions.withLock { $0[term] }
    }
}

final class MockSpellChecker: SpellChecking, @unchecked Sendable {
    private struct State {
        var preferred: [String] = ["en"]
        var resultsByLanguage: [String: SpellCheckResult?] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func configure(preferred: [String], resultsByLanguage: [String: SpellCheckResult?]) {
        state.withLock {
            $0.preferred = preferred
            $0.resultsByLanguage = resultsByLanguage
        }
    }

    func preferredLanguages() async -> [String] {
        state.withLock { $0.preferred }
    }

    func checkFirstMisspelling(in text: String, language: String) async -> SpellCheckResult? {
        state.withLock { $0.resultsByLanguage[language] ?? nil }
    }

    func localizedLanguageName(for code: String) -> String {
        switch code {
        case "en": return "English"
        case "fr": return "French"
        case "de": return "German"
        default: return code
        }
    }
}

final class MockServicePerformer: ServicePerforming, @unchecked Sendable {
    private struct State {
        var calls: [(name: String, input: String)] = []
        var shouldSucceed = true
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var calls: [(name: String, input: String)] { state.withLock { $0.calls } }

    func setShouldSucceed(_ value: Bool) {
        state.withLock { $0.shouldSucceed = value }
    }

    func performService(named serviceName: String, inputText: String) async throws -> Bool {
        state.withLock {
            $0.calls.append((serviceName, inputText))
            return $0.shouldSucceed
        }
    }
}

final class MockFileRevealer: FileRevealing, @unchecked Sendable {
    private let urls = OSAllocatedUnfairLock<[URL]>(initialState: [])
    var revealedURLs: [URL] { urls.withLock { $0 } }

    func revealFile(at url: URL) async throws {
        urls.withLock { $0.append(url) }
    }
}

final class MockSharePresenter: SharePresenting, @unchecked Sendable {
    private let shared = OSAllocatedUnfairLock<[[String]]>(initialState: [])
    var sharedBatches: [[String]] { shared.withLock { $0 } }

    func share(items: [String]) async throws {
        shared.withLock { $0.append(items) }
    }
}

final class MockPasteboardController: PasteboardControlling, @unchecked Sendable {
    private struct State {
        var text: String?
        var hasNonTextItems: Bool = false
        var changeCount: Int = 1
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    init(initialText: String? = nil, hasNonTextItems: Bool = false) {
        state.withLock {
            $0.text = initialText
            $0.hasNonTextItems = hasNonTextItems
        }
    }

    func setHasNonTextItems(_ value: Bool) {
        state.withLock {
            $0.hasNonTextItems = value
            $0.changeCount += 1
        }
    }

    func clear() {
        state.withLock {
            $0.text = nil
            $0.hasNonTextItems = false
            $0.changeCount += 1
        }
    }

    func snapshot() async -> PasteboardSnapshot { PasteboardSnapshot() }
    func restore(_ snapshot: PasteboardSnapshot) async {}
    func readText() async -> String? { state.withLock { $0.text } }
    func readHTML() async -> String? { nil }
    func writeText(_ newText: String, plainTextOnly: Bool) async {
        state.withLock {
            $0.text = newText
            $0.changeCount += 1
        }
    }
    func changeCount() async -> Int { state.withLock { $0.changeCount } }
    func hasContent() async -> Bool { state.withLock { $0.text != nil || $0.hasNonTextItems } }
    func hasVisibleText() async -> Bool { state.withLock { $0.text.map(SelectionContext.containsVisibleText) ?? false } }
}
