import BobClipCore
import XCTest
@testable import ExtensionsRuntime

final class JSRuntimeAndShimsTests: XCTestCase {
    func testWebAndNodeShimsInJavaScriptCore() async throws {
        let host = MockActionHost()
        let engine = JSRuntimeEngine()
        let script = """
        export default async function(input) {
            if (window !== globalThis) throw new Error("window != globalThis");

            // URL & URLSearchParams
            const u = new URL("https://example.com/path?a=1&b=hello+world#sec");
            if (u.hostname !== "example.com") throw new Error("bad host");
            if (u.searchParams.get("b") !== "hello world") throw new Error("bad param b");
            u.searchParams.set("c", "3");
            if (!u.href.includes("c=3")) throw new Error("searchParams did not sync href");

            // TextEncoder / TextDecoder & btoa / atob
            const enc = new TextEncoder();
            const dec = new TextDecoder();
            const bytes = enc.encode("BobClip 🚀");
            if (dec.decode(bytes) !== "BobClip 🚀") throw new Error("UTF-8 roundtrip failed");
            if (atob(btoa("hello")) !== "hello") throw new Error("btoa/atob failed");

            // Buffer
            const buf = Buffer.from("hello", "utf8");
            const hex = buf.toString("hex");
            const b64u = Buffer.from(hex, "hex").toString("base64url");
            if (Buffer.from(b64u, "base64url").toString("utf8") !== "hello") throw new Error("Buffer failed");

            // Blob
            const blob = new Blob(["abc", "123"], { type: "text/plain" });
            if (blob.size !== 6 || (await blob.text()) !== "abc123") throw new Error("Blob failed");

            // structuredClone with circular ref & Map/Set
            const orig = { arr: [1, 2], map: new Map([["k", "v"]]), set: new Set([42]) };
            orig.self = orig;
            const cloned = structuredClone(orig);
            if (cloned === orig || cloned.self !== cloned || cloned.map.get("k") !== "v" || !cloned.set.has(42)) {
                throw new Error("structuredClone failed");
            }

            // sleep + console
            await util.sleep(5);
            console.log("shims-ok");
            return "shims-passed";
        }
        """

        let outcome = try await engine.executeAction(
            source: script,
            extensionIdentifier: "com.test.shims",
            entitlements: [],
            context: SelectionContext(text: "hi"),
            options: [:],
            host: host
        )

        XCTAssertEqual(outcome.outputText, "shims-passed")
        XCTAssertTrue(host.logs.contains { $0.contains("shims-ok") })
    }

    func testNetworkEntitlementEnforcementForFetchAndXHR() async throws {
        let host = MockActionHost()
        host.setHTTPResponder { req in
            let body = req.body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return HTTPResponseSpec(
                statusCode: 200,
                headers: ["X-Method": req.method.rawValue],
                body: Data("{\"echo\":\"\(body)\"}".utf8)
            )
        }
        let engine = JSRuntimeEngine()

        // 1. fetch DENIED without .network
        let fetchScript = """
        export default async function(input) {
            const resp = await fetch("https://api.example.com/echo", {
                method: "POST",
                body: input.text
            });
            const data = await resp.json();
            return data.echo;
        }
        """

        do {
            _ = try await engine.executeAction(
                source: fetchScript,
                extensionIdentifier: "com.test.net",
                entitlements: [],
                context: SelectionContext(text: "secret"),
                options: [:],
                host: host
            )
            XCTFail("Expected fetch to be denied without .network entitlement")
        } catch let error as JSRuntimeError {
            guard case .entitlementDenied(.network, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(host.httpRequests.count, 0)

        // 2. fetch ALLOWED with .network
        let allowedOutcome = try await engine.executeAction(
            source: fetchScript,
            extensionIdentifier: "com.test.net",
            entitlements: [.network],
            context: SelectionContext(text: "hello-fetch"),
            options: [:],
            host: host
        )
        XCTAssertEqual(allowedOutcome.outputText, "hello-fetch")
        XCTAssertEqual(host.httpRequests.count, 1)

        // 3. Synchronous XMLHttpRequest ALLOWED with .network & DENIED without .network
        let syncXHRScript = """
        const xhr = new XMLHttpRequest();
        xhr.open("POST", "https://api.example.com/sync", false);
        xhr.send("sync-body");
        JSON.parse(xhr.responseText).echo;
        """
        do {
            _ = try await engine.executeAction(
                source: syncXHRScript,
                extensionIdentifier: "com.test.xhr",
                entitlements: [],
                context: SelectionContext(text: "hi"),
                options: [:],
                host: host
            )
            XCTFail("Expected XHR to be denied without .network")
        } catch let error as JSRuntimeError {
            guard case .entitlementDenied(.network, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        let xhrOutcome = try await engine.executeAction(
            source: syncXHRScript,
            extensionIdentifier: "com.test.xhr",
            entitlements: [.network],
            context: SelectionContext(text: "hi"),
            options: [:],
            host: host
        )
        XCTAssertEqual(xhrOutcome.outputText, "sync-body")
    }

    func testScriptEntitlementEnforcementAndHostAPIMethods() async throws {
        let host = MockActionHost()
        let services = RuntimeSystemServices(
            dictionaryLookup: MockDictionaryLookup(["swift": "A fast programming language."]),
            spellChecker: MockSpellChecker(),
            servicePerformer: MockServicePerformer(),
            fileRevealer: MockFileRevealer(),
            sharePresenter: MockSharePresenter()
        )
        let engine = JSRuntimeEngine(systemServices: services)

        let scriptCheck = """
        export default async function() {
            return await popclip.runAppleScript("return 42");
        }
        """

        do {
            _ = try await engine.executeAction(
                source: scriptCheck,
                extensionIdentifier: "com.test.osa",
                entitlements: [],
                context: SelectionContext(text: "x"),
                options: [:],
                host: host
            )
            XCTFail("Expected runAppleScript to require .script entitlement")
        } catch let error as JSRuntimeError {
            guard case .entitlementDenied(.script, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        let allowed = try await engine.executeAction(
            source: scriptCheck,
            extensionIdentifier: "com.test.osa",
            entitlements: [.script],
            context: SelectionContext(text: "x"),
            options: [:],
            host: host
        )
        XCTAssertEqual(allowed.outputText, "osa-ok")

        // Test input, context, modifiers, credentials, copyText, pasteText, showText, util on host APIs
        let fullAPIScript = """
        export default async function(input, options, context) {
            if (input.matchedText !== "123") throw new Error("bad regex match");
            if (context.appName !== "Notes") throw new Error("bad appName");
            if (!popclip.modifiers.shift) throw new Error("expected shift");
            if (options.prefix !== ">>") throw new Error("bad option");
            if (!util.hasDictionaryDefinition("swift")) throw new Error("expected dict");

            await popclip.setCredential("tok_123", "token");
            const tok = await popclip.getCredential("token");
            await popclip.copyText(tok);
            await popclip.pasteText(options.prefix + input.text, { plain: true });
            await popclip.showText("Done", { preview: false });
            return util.markdownOfPlainText("# plain");
        }
        """

        let ctx = SelectionContext(
            text: "id-123",
            environment: EnvironmentContext(appName: "Notes", modifiers: [.shift])
        )
        let apiOutcome = try await engine.executeAction(
            source: fullAPIScript,
            extensionIdentifier: "com.test.api",
            entitlements: [],
            context: ctx,
            regularExpression: #"(\d+)"#,
            options: ["prefix": .string(">>")],
            host: host
        )
        XCTAssertEqual(apiOutcome.outputText, "\\# plain")
        XCTAssertTrue(apiOutcome.copiedToPasteboard)
        XCTAssertEqual(host.copiedTexts, ["tok_123"])
        XCTAssertEqual(host.pastedCalls.first?.text, ">>id-123")
        XCTAssertEqual(host.pastedCalls.first?.plainTextOnly, true)
    }

    func testHTMLToMarkdownAndCleanHTMLAndTypeScriptTranspiler() async throws {
        let html = """
        <div>
          <script>alert('xss')</script>
          <h1>Main Title</h1>
          <p>Hello <strong>World</strong> and <em>Swift</em> and <del>old</del>!</p>
          <p>Visit <a href="https://example.com" title="Ex">Example</a> or see <img src="img.png" alt="Logo"></p>
          <blockquote><p>Quoted line</p></blockquote>
          <ul>
            <li>One<ul><li>Nested</li></ul></li>
            <li>Two</li>
          </ul>
          <pre><code class="language-swift">let x = 1 &amp; 2</code></pre>
          <table>
            <thead><tr><th align="left">Name</th><th align="right">Score</th></tr></thead>
            <tbody><tr><td>Ada</td><td>100</td></tr></tbody>
          </table>
        </div>
        """

        let cleaned = HTMLCleaner.cleanHtml(html)
        XCTAssertFalse(cleaned.contains("<script>"))
        XCTAssertTrue(cleaned.contains("<strong>World</strong>"))

        let md = HTMLToMarkdownConverter.convert(html)
        XCTAssertTrue(md.contains("# Main Title"))
        XCTAssertTrue(md.contains("Hello **World** and *Swift* and ~~old~~!"))
        XCTAssertTrue(md.contains("[Example](https://example.com \"Ex\")"))
        XCTAssertTrue(md.contains("![Logo](img.png)"))
        XCTAssertTrue(md.contains("> Quoted line"))
        XCTAssertTrue(md.contains("- One"))
        XCTAssertTrue(md.contains("  - Nested"))
        XCTAssertTrue(md.contains("```swift\nlet x = 1 & 2\n```"))
        XCTAssertTrue(md.contains("| Name | Score |"))
        XCTAssertTrue(md.contains("| :--- | ---: |"))
        XCTAssertTrue(md.contains("| Ada | 100 |"))

        // TypeScript transpilation & execution with relative require
        let tsSource = """
        import { prefix } from "./helper";
        import type { Unused } from "./types";

        interface Payload {
            value: string;
        }
        enum Kind {
            Upper = "UPPER"
        }

        export default defineExtension({
            action: (input: { text: string }): string => {
                const p: Payload = { value: input.text.trim() as string };
                return `${prefix}:${Kind.Upper}:${p.value!.toUpperCase()}`;
            }
        });
        """
        let helperFile = LoadedPackageFile(
            relativePath: "helper.ts",
            absoluteURL: URL(fileURLWithPath: "/ext/helper.ts"),
            data: Data("export const prefix: string = 'TS';".utf8)
        )

        let engine = JSRuntimeEngine()
        let host = MockActionHost()
        let tsOutcome = try await engine.executeAction(
            source: tsSource,
            isTypeScript: true,
            extensionIdentifier: "com.test.ts",
            entitlements: [],
            context: SelectionContext(text: "  bob  "),
            options: [:],
            files: [helperFile],
            host: host
        )
        XCTAssertEqual(tsOutcome.outputText, "TS:UPPER:BOB")
    }

    func testDynamicJSActionGeneratorAndSubmenuExecution() async throws {
        let dynamicSource = """
        export default defineExtension({
            actions(input) {
                return [
                    {
                        title: "Upper " + input.text,
                        code: (inp) => inp.text.toUpperCase()
                    },
                    { separator: true },
                    {
                        title: "More",
                        actions: [
                            { title: "Search", url: "https://example.com/?q=***" }
                        ]
                    }
                ];
            }
        });
        """

        let executor = ActionExecutor()
        let host = MockActionHost()
        let summary = ExtensionPackageSummary(
            id: "com.test.dynamic",
            name: "Dynamic",
            packageURL: URL(fileURLWithPath: "/ext/dynamic"),
            entitlements: [.dynamic],
            actions: [
                ActionDefinition(
                    id: "com.test.dynamic.main",
                    extensionIdentifier: "com.test.dynamic",
                    actionIdentifier: "dynamic",
                    title: "Dynamic",
                    kind: .javaScript(JavaScriptActionSpec(script: dynamicSource)),
                    afterHook: .copyResult,
                    entitlements: [.dynamic],
                    isDynamic: true
                )
            ]
        )

        let resolved = try await executor.resolveDynamicActions(
            for: summary,
            context: SelectionContext(text: "abc"),
            host: host
        )
        XCTAssertEqual(resolved.count, 3)
        XCTAssertEqual(resolved[0].title, "Upper abc")
        XCTAssertTrue(resolved[1].isSeparator)
        XCTAssertTrue(resolved[2].isSubmenu)
        XCTAssertEqual(resolved[2].submenuItems.first?.title, "Search")

        let execResult = try await executor.execute(
            action: resolved[0],
            context: SelectionContext(text: "abc"),
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertTrue(execResult.succeeded)
        XCTAssertEqual(execResult.outputText, "ABC")
        XCTAssertEqual(host.copiedTexts, ["ABC"])
        XCTAssertFalse(execResult.shouldRestorePasteboard)
    }

    func testAsyncXHRErrorHandlingCancellationAndCoreServicesIntegrations() async throws {
        let host = MockActionHost()
        host.setHTTPResponder { req in
            HTTPResponseSpec(statusCode: 201, headers: ["X-Custom": "yes"], body: Data("async-xhr-ok".utf8))
        }
        let fileRevealer = MockFileRevealer()
        let sharePresenter = MockSharePresenter()
        let servicePerformer = MockServicePerformer()
        let engine = JSRuntimeEngine(systemServices: RuntimeSystemServices(
            dictionaryLookup: CoreServicesDictionaryLookup(),
            spellChecker: NSSpellCheckerAdapter(),
            servicePerformer: servicePerformer,
            fileRevealer: fileRevealer,
            sharePresenter: sharePresenter
        ))

        // 1. Async XMLHttpRequest + revealFile + share + performService + runShellScript + runShortcut
        let script = """
        export default async function(input) {
            const xhrText = await new Promise((resolve, reject) => {
                const xhr = new XMLHttpRequest();
                xhr.open("GET", "https://example.com/async", true);
                xhr.onload = () => resolve(xhr.responseText + ":" + xhr.getResponseHeader("x-custom"));
                xhr.onerror = () => reject(new Error("xhr failed"));
                xhr.send();
            });
            await popclip.revealFile("/tmp/sample.txt");
            await popclip.share(["shared-item"]);
            await popclip.performService("Test Service", "svc-input");
            const sh = await popclip.runShellScript("echo hi");
            const sc = await popclip.runShortcut("TestShortcut", "sc-in");
            return xhrText + "|" + sh.stdout + "|" + sc;
        }
        """

        let outcome = try await engine.executeAction(
            source: script,
            extensionIdentifier: "com.test.async",
            entitlements: [.network, .script],
            context: SelectionContext(text: "hello"),
            options: [:],
            host: host
        )
        XCTAssertEqual(outcome.outputText, "async-xhr-ok:yes|shell-ok|shortcut-ok")
        XCTAssertEqual(fileRevealer.revealedURLs.first?.path, "/tmp/sample.txt")
        XCTAssertEqual(sharePresenter.sharedBatches.first, ["shared-item"])
        XCTAssertEqual(servicePerformer.calls.first?.name, "Test Service")

        // 2. signInRequiredError & settingsRequiredError
        do {
            _ = try await engine.executeAction(
                source: "popclip.signInRequiredError('Auth needed');",
                extensionIdentifier: "com.test.auth",
                entitlements: [],
                context: SelectionContext(text: "x"),
                options: [:],
                host: host
            )
            XCTFail("Expected signInRequired error")
        } catch let err as JSRuntimeError {
            guard case .signInRequired("Auth needed") = err else {
                return XCTFail("Unexpected error: \(err)")
            }
        }

        do {
            _ = try await engine.executeAction(
                source: "popclip.settingsRequiredError('Configure key');",
                extensionIdentifier: "com.test.settings",
                entitlements: [],
                context: SelectionContext(text: "x"),
                options: [:],
                host: host
            )
            XCTFail("Expected settingsRequired error")
        } catch let err as JSRuntimeError {
            guard case .settingsRequired("Configure key") = err else {
                return XCTFail("Unexpected error: \(err)")
            }
        }

        // 3. Mid-execution cancellation during sleep()
        let token = CancellationToken()
        Task {
            try? await Task.sleep(nanoseconds: 25_000_000)
            token.cancel()
        }
        do {
            _ = try await engine.executeAction(
                source: "export default async function() { await sleep(5000); return 'done'; }",
                extensionIdentifier: "com.test.cancel",
                entitlements: [],
                context: SelectionContext(text: "x"),
                options: [:],
                host: host,
                cancellation: token
            )
            XCTFail("Expected JSRuntimeError.cancelled")
        } catch JSRuntimeError.cancelled {
            // Expected
        }
    }

    func testAuthKeychainSyncScopeAndConcurrentSyncXHRIsolation() async throws {
        // 1. auth keychain: sync parsed and propagated through ActionExecutor -> JSRuntimeEngine
        let syncSnippet = """
        // #bobclip
        // name: Sync Auth Ext
        // identifier: com.test.syncauth
        // auth keychain: sync
        export default async function(input) {
            await bobclip.setCredential("sync-secret", "api");
            return await bobclip.getCredential("api");
        }
        """
        let parsed = try ExtensionParser.parseSnippet(syncSnippet)
        let action = try XCTUnwrap(parsed.summary.actions.first)
        XCTAssertEqual(parsed.summary.authScope, .sync)
        XCTAssertEqual(action.authScope, .sync)

        let host = MockActionHost()
        let executor = ActionExecutor()
        let res = try await executor.execute(
            action: action,
            context: SelectionContext(text: "hi"),
            options: [:],
            host: host,
            cancellation: .neverCancelled
        )
        XCTAssertEqual(res.outputText, "sync-secret")
        let storedInSync = try await host.readSecret(extensionId: "com.test.syncauth", key: "api", scope: .sync)
        let storedInLocal = try await host.readSecret(extensionId: "com.test.syncauth", key: "api", scope: .local)
        XCTAssertEqual(storedInSync, "sync-secret")
        XCTAssertNil(storedInLocal)

        // 2. Concurrent execution: slow sync XHR in session 1 must NOT block session 2, and cancels cleanly
        let slowHost = MockActionHost()
        slowHost.setAsyncHTTPResponder { req in
            if req.url.path == "/slow" {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                return HTTPResponseSpec(statusCode: 200, body: Data("slow".utf8))
            }
            return HTTPResponseSpec(statusCode: 200, body: Data("fast".utf8))
        }

        let engine = JSRuntimeEngine()
        let slowToken = CancellationToken()
        async let slowTask: JSExecutionOutcome = engine.executeAction(
            source: """
            const xhr = new XMLHttpRequest();
            xhr.open("GET", "https://example.com/slow", false);
            xhr.send();
            xhr.responseText;
            """,
            extensionIdentifier: "com.test.slow",
            entitlements: [.network],
            context: SelectionContext(text: "a"),
            options: [:],
            host: slowHost,
            cancellation: slowToken
        )

        // Give session 1 a brief moment to enter sync wait, then run fast session 2 concurrently
        try await Task.sleep(nanoseconds: 30_000_000)
        let fastOutcome = try await engine.executeAction(
            source: "export default function(input) { return 'fast:' + input.text; }",
            extensionIdentifier: "com.test.fast",
            entitlements: [],
            context: SelectionContext(text: "ok"),
            options: [:],
            host: slowHost
        )
        XCTAssertEqual(fastOutcome.outputText, "fast:ok")

        slowToken.cancel()
        do {
            _ = try await slowTask
            XCTFail("Expected slow sync XHR to cancel promptly")
        } catch JSRuntimeError.cancelled {
            // Expected
        }
    }
}
