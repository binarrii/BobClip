import BobClipCore
import Foundation
@preconcurrency import JavaScriptCore
import os

/// Errors thrown by `JSRuntimeEngine`.
public enum JSRuntimeError: Error, LocalizedError, Sendable, Equatable {
    case missingScriptSource
    case entitlementDenied(ExtensionEntitlement, detail: String)
    case scriptException(String)
    case signInRequired(String)
    case settingsRequired(String)
    case cancelled
    case invalidActionReturn(String)

    public var errorDescription: String? {
        switch self {
        case .missingScriptSource:
            return "JavaScript action has no script source or file."
        case .entitlementDenied(let entitlement, let detail):
            return "Entitlement '\(entitlement.rawValue)' denied: \(detail)"
        case .scriptException(let message):
            return "JavaScript error: \(message)"
        case .signInRequired(let message):
            return message
        case .settingsRequired(let message):
            return message
        case .cancelled:
            return "JavaScript execution was cancelled."
        case .invalidActionReturn(let detail):
            return "Invalid JS action return value: \(detail)"
        }
    }
}

/// Result returned by executing a JavaScript/TypeScript action in `JSRuntimeEngine`.
public struct JSExecutionOutcome: Sendable, Equatable {
    public var outputText: String?
    public var copiedToPasteboard: Bool
    public var showedFeedback: Bool
    public var feedback: ExecutionFeedback?

    public init(
        outputText: String? = nil,
        copiedToPasteboard: Bool = false,
        showedFeedback: Bool = false,
        feedback: ExecutionFeedback? = nil
    ) {
        self.outputText = outputText
        self.copiedToPasteboard = copiedToPasteboard
        self.showedFeedback = showedFeedback
        self.feedback = feedback
    }
}

/// Embedded `JavaScriptCore` runtime executing JS and transpiled TS extensions with
/// full Web/Node shims, `bobclip.*` (and legacy compatibility) APIs, `util.*` bridges,
/// entitlement enforcement, and dynamic action generation.
public final class JSRuntimeEngine: @unchecked Sendable {
    private let systemServices: RuntimeSystemServices

    public init(systemServices: RuntimeSystemServices = RuntimeSystemServices()) {
        self.systemServices = systemServices
    }

    /// Evaluates a JavaScript or TypeScript extension action.
    public func executeAction(
        source: String,
        isTypeScript: Bool = false,
        functionName: String? = nil,
        dynamicActionIndex: Int? = nil,
        extensionIdentifier: String,
        authScope: AuthKeychainScope = .local,
        entitlements: Set<ExtensionEntitlement>,
        context: SelectionContext,
        regularExpression: String? = nil,
        options: [String: OptionValueModel],
        files: [LoadedPackageFile] = [],
        host: any ActionHostProviding,
        cancellation: CancellationToken = .neverCancelled
    ) async throws -> JSExecutionOutcome {
        try cancellation.throwIfCancelled()

        let preparedSource = prepareSource(source, forceTranspile: isTypeScript)
        let sessionQueue = DispatchQueue(label: "com.bobclip.extensions.jsruntime.\(UUID().uuidString)")
        let session = ExecutionSession(
            extensionIdentifier: extensionIdentifier,
            authScope: authScope,
            entitlements: entitlements,
            context: context,
            regularExpression: regularExpression,
            options: options,
            files: files,
            host: host,
            systemServices: systemServices,
            queue: sessionQueue,
            cancellation: cancellation
        )

        return try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard self != nil else {
                    continuation.resume(throwing: JSRuntimeError.cancelled)
                    return
                }
                session.runAction(
                    preparedSource: preparedSource,
                    functionName: functionName,
                    dynamicActionIndex: dynamicActionIndex,
                    continuation: continuation
                )
            }
        }
    }

    /// Evaluates a dynamic extension's `actions` generator at popup time to produce contextual actions / submenus.
    public func evaluateDynamicActions(
        source: String,
        isTypeScript: Bool = false,
        extensionIdentifier: String,
        authScope: AuthKeychainScope = .local,
        baseAction: ActionDefinition,
        entitlements: Set<ExtensionEntitlement>,
        context: SelectionContext,
        options: [String: OptionValueModel],
        files: [LoadedPackageFile] = [],
        host: any ActionHostProviding,
        cancellation: CancellationToken = .neverCancelled
    ) async throws -> [ActionDefinition] {
        try cancellation.throwIfCancelled()

        let preparedSource = prepareSource(source, forceTranspile: isTypeScript)
        let sessionQueue = DispatchQueue(label: "com.bobclip.extensions.jsruntime.\(UUID().uuidString)")
        let session = ExecutionSession(
            extensionIdentifier: extensionIdentifier,
            authScope: authScope,
            entitlements: entitlements,
            context: context,
            regularExpression: baseAction.regularExpression,
            options: options,
            files: files,
            host: host,
            systemServices: systemServices,
            queue: sessionQueue,
            cancellation: cancellation
        )

        return try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async {
                session.runDynamicActions(
                    preparedSource: preparedSource,
                    rawOriginalSource: source,
                    isTypeScript: isTypeScript,
                    baseAction: baseAction,
                    continuation: continuation
                )
            }
        }
    }

    private func prepareSource(_ source: String, forceTranspile: Bool) -> String {
        if forceTranspile || needsTranspilation(source) {
            return TypeScriptTranspiler.transpile(source)
        }
        return source
    }

    private func needsTranspilation(_ source: String) -> Bool {
        // Detect ESM import/export or obvious TypeScript syntax
        let patterns = [
            #"(?m)^\s*import\s+"#,
            #"(?m)^\s*export\s+"#,
            #"(?m)^\s*(?:export\s+)?interface\s+"#,
            #"(?m)^\s*(?:export\s+)?type\s+\w+\s*="#,
            #"(?m)^\s*(?:export\s+)?enum\s+\w+\s*\{"#,
            #":\s*(?:string|number|boolean|void|any|unknown|never|Promise<|Record<)"#,
            #"\)\s*:\s*[A-Za-z_$][A-Za-z0-9_$<>|&\s\[\]]*\s*(?:\{|=>)"#,
            #"\bas\s+[A-Za-z_$]"#
        ]
        let nsRange = NSRange(source.startIndex..<source.endIndex, in: source)
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               regex.firstMatch(in: source, range: nsRange) != nil {
                return true
            }
        }
        return false
    }
}

// MARK: - Execution Session (confined to serial GCD queue)

private final class ExecutionSession: @unchecked Sendable {
    let extensionIdentifier: String
    let authScope: AuthKeychainScope
    let entitlements: Set<ExtensionEntitlement>
    let context: SelectionContext
    let regularExpression: String?
    let options: [String: OptionValueModel]
    let files: [LoadedPackageFile]
    let host: any ActionHostProviding
    let systemServices: RuntimeSystemServices
    let queue: DispatchQueue
    let cancellation: CancellationToken

    private var vm: JSVirtualMachine?
    private var jsContext: JSContext?
    private var timers: [Int: DispatchSourceTimer] = [:]
    private var cancellationHandlerID: UUID?
    private var isCompleted = false
    private var lastCapturedException: JSValue?

    private struct SyncWaitState: Sendable {
        var semaphore: DispatchSemaphore?
        var task: Task<Void, Never>?
    }
    private let activeSyncWait = OSAllocatedUnfairLock<SyncWaitState>(initialState: SyncWaitState())

    // Observed side-effects during execution
    var copiedToPasteboard = false
    var showedFeedback = false
    var lastFeedback: ExecutionFeedback?
    var moduleCache: [String: JSValue] = [:]

    init(
        extensionIdentifier: String,
        authScope: AuthKeychainScope,
        entitlements: Set<ExtensionEntitlement>,
        context: SelectionContext,
        regularExpression: String?,
        options: [String: OptionValueModel],
        files: [LoadedPackageFile],
        host: any ActionHostProviding,
        systemServices: RuntimeSystemServices,
        queue: DispatchQueue,
        cancellation: CancellationToken
    ) {
        self.extensionIdentifier = extensionIdentifier
        self.authScope = authScope
        self.entitlements = entitlements
        self.context = context
        self.regularExpression = regularExpression
        self.options = options
        self.files = files
        self.host = host
        self.systemServices = systemServices
        self.queue = queue
        self.cancellation = cancellation
    }

    func runAction(
        preparedSource: String,
        functionName: String?,
        dynamicActionIndex: Int?,
        continuation: CheckedContinuation<JSExecutionOutcome, any Error>
    ) {
        let cancelID = cancellation.onCancel { [weak self] in
            guard let session = self else { return }
            session.cancelActiveSyncWait()
            session.queue.async {
                guard !session.isCompleted else { return }
                session.finishWithError(JSRuntimeError.cancelled, continuation: continuation)
            }
        }
        self.cancellationHandlerID = cancelID

        guard !cancellation.isCancelled else {
            finishWithError(JSRuntimeError.cancelled, continuation: continuation)
            return
        }

        let ctx = setupContext()

        // Execute user code with CommonJS module support
        lastCapturedException = nil
        ctx.exceptionHandler = { [weak self] _, exception in
            self?.lastCapturedException = exception
        }

        let evalResult = evaluateModule(preparedSource, in: ctx)
        if let exc = lastCapturedException {
            finishWithError(mapJSException(exc), continuation: continuation)
            return
        }

        // Determine callable target
        if let dynamicActionIndex {
            invokeDynamicGeneratedAction(
                at: dynamicActionIndex,
                in: ctx,
                onComplete: { [weak self] resultVal, err in
                    guard let self else { return }
                    if let err {
                        self.finishWithError(err, continuation: continuation)
                        return
                    }
                    self.completeActionWithReturnValue(resultVal, continuation: continuation)
                }
            )
            return
        }

        let targetInvocation: JSValue?
        if let functionName, !functionName.isEmpty {
            targetInvocation = invokeNamedFunction(functionName, in: ctx)
        } else {
            targetInvocation = invokePrimaryAction(in: ctx, evalResult: evalResult)
        }

        if let exc = lastCapturedException {
            finishWithError(mapJSException(exc), continuation: continuation)
            return
        }

        completeActionWithReturnValue(targetInvocation, continuation: continuation)
    }

    private func completeActionWithReturnValue(
        _ resultValue: JSValue?,
        continuation: CheckedContinuation<JSExecutionOutcome, any Error>
    ) {
        guard let resultValue else {
            finishWithSuccess(outputText: nil, continuation: continuation)
            return
        }

        if isPromiseLike(resultValue) {
            attachPromiseHandlers(
                promise: resultValue,
                onResolve: { [weak self] resolvedValue in
                    guard let self else { return }
                    let text = self.extractOutputString(from: resolvedValue)
                    self.finishWithSuccess(outputText: text, continuation: continuation)
                },
                onReject: { [weak self] reasonValue in
                    guard let self else { return }
                    self.finishWithError(self.mapJSException(reasonValue), continuation: continuation)
                }
            )
            return
        }

        let text = extractOutputString(from: resultValue)
        finishWithSuccess(outputText: text, continuation: continuation)
    }

    func runDynamicActions(
        preparedSource: String,
        rawOriginalSource: String,
        isTypeScript: Bool,
        baseAction: ActionDefinition,
        continuation: CheckedContinuation<[ActionDefinition], any Error>
    ) {
        let cancelID = cancellation.onCancel { [weak self] in
            guard let session = self else { return }
            session.cancelActiveSyncWait()
            session.queue.async {
                guard !session.isCompleted else { return }
                session.finishDynamicWithError(JSRuntimeError.cancelled, continuation: continuation)
            }
        }
        self.cancellationHandlerID = cancelID

        guard !cancellation.isCancelled else {
            finishDynamicWithError(JSRuntimeError.cancelled, continuation: continuation)
            return
        }

        let ctx = setupContext()
        lastCapturedException = nil
        ctx.exceptionHandler = { [weak self] _, exception in
            self?.lastCapturedException = exception
        }

        let evalResult = evaluateModule(preparedSource, in: ctx)
        if let exc = lastCapturedException {
            finishDynamicWithError(mapJSException(exc), continuation: continuation)
            return
        }

        // Resolve `actions` (function or array) from defineExtension / module.exports / globalThis
        let actionsObj = resolveActionsMember(in: ctx, evalResult: evalResult)
        guard let actionsObj, !actionsObj.isUndefined, !actionsObj.isNull else {
            finishDynamicWithSuccess([], continuation: continuation)
            return
        }

        let computed: JSValue?
        if isFunction(actionsObj, in: ctx) {
            let hostObj = ctx.objectForKeyedSubscript("bobclip")!
            let input = hostObj.objectForKeyedSubscript("input")!
            let opts = hostObj.objectForKeyedSubscript("options")!
            let pContext = hostObj.objectForKeyedSubscript("context")!
            computed = actionsObj.call(withArguments: [input, opts, pContext])
        } else {
            computed = actionsObj
        }

        if let exc = lastCapturedException {
            finishDynamicWithError(mapJSException(exc), continuation: continuation)
            return
        }

        guard let computed else {
            finishDynamicWithSuccess([], continuation: continuation)
            return
        }

        if isPromiseLike(computed) {
            attachPromiseHandlers(
                promise: computed,
                onResolve: { [weak self] resolvedArray in
                    guard let self else { return }
                    let defs = self.convertJSActionsArray(
                        resolvedArray,
                        rawSource: rawOriginalSource,
                        isTypeScript: isTypeScript,
                        baseAction: baseAction,
                        indexPathPrefix: ""
                    )
                    self.finishDynamicWithSuccess(defs, continuation: continuation)
                },
                onReject: { [weak self] errVal in
                    guard let self else { return }
                    self.finishDynamicWithError(self.mapJSException(errVal), continuation: continuation)
                }
            )
            return
        }

        let defs = convertJSActionsArray(
            computed,
            rawSource: rawOriginalSource,
            isTypeScript: isTypeScript,
            baseAction: baseAction,
            indexPathPrefix: ""
        )
        finishDynamicWithSuccess(defs, continuation: continuation)
    }

    // MARK: - Context Setup & Bridges

    private func setupContext() -> JSContext {
        let vm = JSVirtualMachine()!
        let ctx = JSContext(virtualMachine: vm)!
        self.vm = vm
        self.jsContext = ctx

        installHostBridges(on: ctx)
        ctx.evaluateScript(JSShimScripts.bootstrapScript)
        return ctx
    }

    private func installHostBridges(on ctx: JSContext) {
        // Logging
        let logFn: @convention(block) (String, String) -> Void = { [weak self] level, message in
            guard let self else { return }
            let extId = self.extensionIdentifier
            Task.detached { [host = self.host] in
                await host.logMessage("[\(extId)] [\(level)] \(message)", privateDetail: nil)
            }
        }
        ctx.setObject(unsafeBitCast(logFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_log" as NSString)

        // Timers
        let scheduleTimerFn: @convention(block) (Int, Double, Bool, JSValue) -> Void = { [weak self, weak ctx] timerID, ms, repeats, callback in
            guard let self, let ctx else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            let interval = DispatchTimeInterval.milliseconds(max(1, Int(ms)))
            if repeats {
                timer.schedule(deadline: .now() + interval, repeating: interval)
            } else {
                timer.schedule(deadline: .now() + interval)
            }
            let managed = JSManagedValue(value: callback)
            ctx.virtualMachine.addManagedReference(managed, withOwner: ctx)
            timer.setEventHandler { [weak self] in
                guard let self, !self.isCompleted else {
                    timer.cancel()
                    return
                }
                if !repeats {
                    self.timers.removeValue(forKey: timerID)
                    timer.cancel()
                }
                managed?.value?.call(withArguments: [])
            }
            self.timers[timerID] = timer
            timer.resume()
        }
        ctx.setObject(unsafeBitCast(scheduleTimerFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_scheduleTimer" as NSString)

        let cancelTimerFn: @convention(block) (Int) -> Void = { [weak self] timerID in
            guard let self else { return }
            if let timer = self.timers.removeValue(forKey: timerID) {
                timer.cancel()
            }
        }
        ctx.setObject(unsafeBitCast(cancelTimerFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_cancelTimer" as NSString)

        // URL parsing & formatting
        let parseURLFn: @convention(block) (String, JSValue) -> [String: Any] = { rawURL, baseVal in
            let baseURL = baseVal.isString ? URL(string: baseVal.toString() ?? "") : nil
            guard let resolved = URL(string: rawURL, relativeTo: baseURL)?.absoluteURL,
                  let comps = URLComponents(url: resolved, resolvingAgainstBaseURL: true),
                  let scheme = comps.scheme else {
                return ["error": "Invalid URL"]
            }
            let protocolStr = scheme.lowercased() + ":"
            let host = comps.host ?? ""
            let port = comps.port.map(String.init) ?? ""
            let origin: String
            if !host.isEmpty && ["http", "https", "ws", "wss", "ftp"].contains(scheme.lowercased()) {
                origin = port.isEmpty ? "\(protocolStr)//\(host)" : "\(protocolStr)//\(host):\(port)"
            } else {
                origin = "null"
            }
            let path = comps.percentEncodedPath.isEmpty ? (host.isEmpty ? "" : "/") : comps.percentEncodedPath
            let search = comps.percentEncodedQuery.map { $0.isEmpty ? "" : "?\($0)" } ?? ""
            let hash = comps.percentEncodedFragment.map { "#\($0)" } ?? ""
            return [
                "href": resolved.absoluteString,
                "protocol": protocolStr,
                "username": comps.percentEncodedUser ?? "",
                "password": comps.percentEncodedPassword ?? "",
                "hostname": host,
                "port": port,
                "origin": origin,
                "pathname": path,
                "search": search,
                "hash": hash
            ]
        }
        ctx.setObject(unsafeBitCast(parseURLFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_parseURL" as NSString)

        let formatURLFn: @convention(block) ([String: Any]) -> String? = { parts in
            var comps = URLComponents()
            let proto = (parts["protocol"] as? String ?? "").replacingOccurrences(of: ":", with: "")
            if !proto.isEmpty { comps.scheme = proto }
            if let u = parts["username"] as? String, !u.isEmpty { comps.percentEncodedUser = u }
            if let p = parts["password"] as? String, !p.isEmpty { comps.percentEncodedPassword = p }
            if let h = parts["hostname"] as? String, !h.isEmpty { comps.host = h }
            if let portStr = parts["port"] as? String, let portInt = Int(portStr) { comps.port = portInt }
            if let path = parts["pathname"] as? String { comps.percentEncodedPath = path }
            if let search = parts["search"] as? String, !search.isEmpty {
                comps.percentEncodedQuery = search.hasPrefix("?") ? String(search.dropFirst()) : search
            }
            if let hash = parts["hash"] as? String, !hash.isEmpty {
                comps.percentEncodedFragment = hash.hasPrefix("#") ? String(hash.dropFirst()) : hash
            }
            return comps.string
        }
        ctx.setObject(unsafeBitCast(formatURLFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_formatURL" as NSString)

        // Entitlement checks
        let hasNetFn: @convention(block) () -> Bool = { [weak self] in
            self?.entitlements.contains(.network) ?? false
        }
        ctx.setObject(unsafeBitCast(hasNetFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_hasNetworkEntitlement" as NSString)

        let hasScriptFn: @convention(block) () -> Bool = { [weak self] in
            self?.entitlements.contains(.script) ?? false
        }
        ctx.setObject(unsafeBitCast(hasScriptFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_hasScriptEntitlement" as NSString)

        // HTTP Async
        let httpAsyncFn: @convention(block) (String, String, [String: String], JSValue, Double, JSValue) -> Void = {
            [weak self, weak ctx] urlString, methodString, headers, bodyB64Val, timeout, callback in
            guard let self, let ctx else { return }
            guard self.entitlements.contains(.network) else {
                callback.call(withArguments: ["EntitlementError: Extension lacks 'network' entitlement."])
                return
            }
            guard let url = URL(string: urlString) else {
                callback.call(withArguments: ["TypeError: Invalid URL '\(urlString)'"])
                return
            }
            let method = HTTPMethod(rawValue: methodString.uppercased()) ?? .get
            let bodyData: Data? = bodyB64Val.isString ? Data(base64Encoded: bodyB64Val.toString() ?? "") : nil
            let spec = HTTPRequestSpec(url: url, method: method, headers: headers, body: bodyData, timeout: max(1.0, timeout))

            let managedCB = JSManagedValue(value: callback)
            ctx.virtualMachine.addManagedReference(managedCB, withOwner: ctx)

            Task.detached { [weak self, host = self.host, queue = self.queue] in
                do {
                    let response = try await host.performHTTPRequest(spec)
                    queue.async { [weak self] in
                        guard let session = self, !session.isCompleted else { return }
                        let payload: [String: Any] = [
                            "statusCode": response.statusCode,
                            "headers": response.headers,
                            "bodyBase64": response.body.base64EncodedString()
                        ]
                        managedCB?.value?.call(withArguments: [NSNull(), payload])
                    }
                } catch {
                    let msg = error.localizedDescription
                    queue.async { [weak self] in
                        guard let session = self, !session.isCompleted else { return }
                        managedCB?.value?.call(withArguments: [msg])
                    }
                }
            }
        }
        ctx.setObject(unsafeBitCast(httpAsyncFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_httpAsync" as NSString)

        // HTTP Sync (for synchronous XMLHttpRequest)
        let httpSyncFn: @convention(block) (String, String, [String: String], JSValue, Double) -> [String: Any] = {
            [weak self] urlString, methodString, headers, bodyB64Val, timeout in
            guard let self else { return ["error": "Session cancelled"] }
            guard self.entitlements.contains(.network) else {
                return ["error": "EntitlementError: Extension lacks 'network' entitlement."]
            }
            guard let url = URL(string: urlString) else {
                return ["error": "TypeError: Invalid URL '\(urlString)'"]
            }
            let method = HTTPMethod(rawValue: methodString.uppercased()) ?? .get
            let bodyData: Data? = bodyB64Val.isString ? Data(base64Encoded: bodyB64Val.toString() ?? "") : nil
            let spec = HTTPRequestSpec(url: url, method: method, headers: headers, body: bodyData, timeout: max(1.0, timeout))

            guard !self.cancellation.isCancelled else {
                return ["error": "Session cancelled"]
            }

            let semaphore = DispatchSemaphore(value: 0)
            let box = SyncResultBox<Result<HTTPResponseSpec, Error>>()
            let task = Task.detached { [host = self.host] in
                do {
                    let response = try await host.performHTTPRequest(spec)
                    box.value = .success(response)
                } catch {
                    box.value = .failure(error)
                }
                semaphore.signal()
            }
            self.activeSyncWait.withLock {
                $0.semaphore = semaphore
                $0.task = task
            }
            defer {
                self.activeSyncWait.withLock {
                    $0.semaphore = nil
                    $0.task = nil
                }
            }
            if self.cancellation.isCancelled {
                task.cancel()
                semaphore.signal()
                return ["error": "Session cancelled"]
            }
            _ = semaphore.wait(timeout: .now() + max(2.0, timeout + 1.0))
            if self.cancellation.isCancelled {
                return ["error": "Session cancelled"]
            }
            switch box.value {
            case .success(let response):
                return [
                    "statusCode": response.statusCode,
                    "headers": response.headers,
                    "bodyBase64": response.body.base64EncodedString()
                ]
            case .failure(let error):
                return ["error": error.localizedDescription]
            case nil:
                return ["error": "HTTP request timed out"]
            }
        }
        ctx.setObject(unsafeBitCast(httpSyncFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_httpSync" as NSString)

        // util bridges
        let cleanHtmlFn: @convention(block) (String) -> String = { html in
            HTMLCleaner.cleanHtml(html)
        }
        ctx.setObject(unsafeBitCast(cleanHtmlFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_cleanHtml" as NSString)

        let htmlToMDFn: @convention(block) (String) -> String = { html in
            HTMLToMarkdownConverter.convert(html)
        }
        ctx.setObject(unsafeBitCast(htmlToMDFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_htmlToMarkdown" as NSString)

        let plainToMDFn: @convention(block) (String) -> String = { text in
            PlainTextMarkdownConverter.convert(text)
        }
        ctx.setObject(unsafeBitCast(plainToMDFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_markdownOfPlainText" as NSString)

        let hasDictFn: @convention(block) (String) -> Bool = { [systemServices = self.systemServices] word in
            systemServices.dictionaryLookup.hasDefinition(for: word)
        }
        ctx.setObject(unsafeBitCast(hasDictFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_hasDictionaryDefinition" as NSString)

        let getDictFn: @convention(block) (String) -> Any = { [systemServices = self.systemServices] word in
            (systemServices.dictionaryLookup.definition(for: word) as Any?) ?? (NSNull() as Any)
        }
        ctx.setObject(unsafeBitCast(getDictFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_getDictionaryDefinition" as NSString)

        let spellCheckFn: @convention(block) (String, JSValue) -> Any = { [systemServices = self.systemServices] text, langVal in
            let semaphore = DispatchSemaphore(value: 0)
            let box = SyncResultBox<SendableJSBridgeValue>()
            let requestedLang = langVal.isString ? langVal.toString() : nil
            Task.detached {
                let lang: String
                if let requestedLang, !requestedLang.isEmpty {
                    lang = requestedLang
                } else {
                    lang = await systemServices.spellChecker.preferredLanguages().first ?? "en"
                }
                if let issue = await systemServices.spellChecker.checkFirstMisspelling(in: text, language: lang) {
                    box.value = .dict([
                        "misspelled": .bool(true),
                        "word": .string(issue.word),
                        "language": .string(issue.language),
                        "range": .dict(["location": .int(issue.location), "length": .int(issue.length)]),
                        "guesses": .array(issue.guesses.map(SendableJSBridgeValue.string))
                    ])
                } else {
                    box.value = .dict([
                        "misspelled": .bool(false),
                        "language": .string(lang),
                        "guesses": .array([])
                    ])
                }
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 5.0)
            return box.value?.toObjC() ?? ["misspelled": false, "guesses": []]
        }
        ctx.setObject(unsafeBitCast(spellCheckFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_spellCheck" as NSString)

        // Initial host API properties
        let inputFn: @convention(block) () -> [String: Any] = { [weak self] in
            self?.buildInputDictionary() ?? [:]
        }
        ctx.setObject(unsafeBitCast(inputFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_initialInput" as NSString)

        let contextFn: @convention(block) () -> [String: Any] = { [weak self] in
            self?.buildContextDictionary() ?? [:]
        }
        ctx.setObject(unsafeBitCast(contextFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_initialContext" as NSString)

        let modifiersFn: @convention(block) () -> [String: Bool] = { [weak self] in
            guard let mods = self?.context.environment.modifiers else {
                return ["shift": false, "option": false, "command": false, "control": false]
            }
            return [
                "shift": mods.contains(.shift),
                "option": mods.contains(.option),
                "command": mods.contains(.command),
                "control": mods.contains(.control)
            ]
        }
        ctx.setObject(unsafeBitCast(modifiersFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_initialModifiers" as NSString)

        let optionsFn: @convention(block) () -> [String: Any] = { [weak self] in
            self?.buildOptionsDictionary() ?? [:]
        }
        ctx.setObject(unsafeBitCast(optionsFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_initialOptions" as NSString)

        // Async host method invocation
        let invokeAsyncFn: @convention(block) (String, [Any], JSValue) -> Void = {
            [weak self, weak ctx] methodName, args, callback in
            guard let self, let ctx else { return }
            let managedCB = JSManagedValue(value: callback)
            ctx.virtualMachine.addManagedReference(managedCB, withOwner: ctx)
            let sendableArgs = args.map(SendableJSBridgeValue.init(any:))

            Task.detached { [weak self] in
                guard let self else { return }
                do {
                    let result = try await self.dispatchHostMethod(name: methodName, args: sendableArgs)
                    self.queue.async {
                        guard !self.isCompleted else { return }
                        managedCB?.value?.call(withArguments: [NSNull(), result.toObjC()])
                    }
                } catch {
                    let msg = error.localizedDescription
                    self.queue.async {
                        guard !self.isCompleted else { return }
                        managedCB?.value?.call(withArguments: [msg])
                    }
                }
            }
        }
        ctx.setObject(unsafeBitCast(invokeAsyncFn, to: AnyObject.self), forKeyedSubscript: "__bobclip_invokeAsync" as NSString)

        // CommonJS require(...)
        let requireFn: @convention(block) (String) -> JSValue = { [weak self, weak ctx] spec in
            guard let self, let ctx else { return JSValue(undefinedIn: JSContext.current()) }
            return self.resolveRequire(spec, in: ctx)
        }
        ctx.setObject(unsafeBitCast(requireFn, to: AnyObject.self), forKeyedSubscript: "require" as NSString)
    }

    private func dispatchHostMethod(name: String, args: [SendableJSBridgeValue]) async throws -> SendableJSBridgeValue {
        switch name {
        case "pasteText":
            let text = args.first?.stringValue ?? ""
            let plain = args.dropFirst().first?.boolValue ?? false
            try await host.pasteText(text, plainTextOnly: plain)
            return .undefined

        case "copyText":
            let text = args.first?.stringValue ?? ""
            copiedToPasteboard = true
            try await host.copyText(text)
            return .undefined

        case "showText":
            let text = args.first?.stringValue ?? ""
            let preview = args.dropFirst().first?.boolValue ?? false
            let title = args.dropFirst(2).first?.stringValue
            showedFeedback = true
            let fb: ExecutionFeedback
            if preview {
                var actions: [OverlayAction] = [.copyToPasteboard(text), .pasteText(text)]
                if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                   let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    actions.append(.openURL(url))
                }
                actions.append(.dismiss)
                fb = .previewResult(text: text, title: title, actions: actions)
            } else {
                fb = .inlineResult(text: text, title: title, copyable: true)
            }
            lastFeedback = fb
            await host.showFeedback(fb)
            return .undefined

        case "pasteItems", "copyItems", "showItems":
            let items = args.first?.arrayValue ?? []
            let joined = items.compactMap { item -> String? in
                if let str = item.stringValue { return str }
                if let dict = item.dictValue {
                    return dict["text"]?.stringValue ?? dict["html"]?.stringValue ?? dict["markdown"]?.stringValue
                }
                return nil
            }.joined(separator: "\n")

            if name == "copyItems" {
                copiedToPasteboard = true
                try await host.copyText(joined)
            } else if name == "pasteItems" {
                try await host.pasteText(joined, plainTextOnly: false)
            } else {
                showedFeedback = true
                let fb = ExecutionFeedback.inlineResult(text: joined, title: nil, copyable: true)
                lastFeedback = fb
                await host.showFeedback(fb)
            }
            return .undefined

        case "performCommand":
            let cmd = (args.first?.stringValue ?? "").lowercased()
            switch cmd {
            case "copy":
                try await host.performKeyCombo(KeyComboSpec(keyCode: 8, key: "c", modifiers: .command))
            case "cut":
                try await host.performKeyCombo(KeyComboSpec(keyCode: 7, key: "x", modifiers: .command))
            case "paste":
                try await host.performKeyCombo(KeyComboSpec(keyCode: 9, key: "v", modifiers: .command))
            case "paste-plain", "pasteplain":
                try await host.performKeyCombo(KeyComboSpec(keyCode: 9, key: "v", modifiers: [.command, .option, .shift]))
            default:
                break
            }
            return .undefined

        case "performPaste":
            let plain = args.first?.boolValue ?? false
            let mods: ModifierFlags = plain ? [.command, .option, .shift] : [.command]
            try await host.performKeyCombo(KeyComboSpec(keyCode: 9, key: "v", modifiers: mods))
            return .undefined

        case "openUrl":
            let urlStr = args.first?.stringValue ?? ""
            guard let url = URL(string: urlStr) else {
                throw JSRuntimeError.scriptException("Invalid URL: \(urlStr)")
            }
            let appBundle = args.dropFirst().first?.stringValue
            let bg = args.dropFirst(2).first?.boolValue ?? false
            try await host.openURL(url, bundleIdentifier: appBundle, inBackground: bg)
            return .undefined

        case "pressKey":
            guard let arg = args.first else {
                throw JSRuntimeError.scriptException("Missing keyCombo argument")
            }
            let obj = arg.toObjC()
            guard let combo = KeyComboParser.parse(obj) else {
                throw JSRuntimeError.scriptException("Invalid key combo specification")
            }
            try await host.performKeyCombo(combo)
            return .undefined

        case "runAppleScript":
            guard entitlements.contains(.script) else {
                throw JSRuntimeError.entitlementDenied(.script, detail: "runAppleScript requires 'script' entitlement.")
            }
            let source = args.first?.stringValue ?? ""
            let scriptArgs = args.dropFirst().first?.arrayValue?.compactMap(\.stringValue) ?? []
            let res = try await host.scriptRunner.runAppleScript(
                source: source,
                arguments: scriptArgs,
                timeout: DefaultsStore.shared.scriptExecutionTimeout
            )
            if !res.succeeded {
                throw JSRuntimeError.scriptException(res.standardError.isEmpty ? "AppleScript failed (\(res.exitCode))" : res.standardError)
            }
            return .string(res.standardOutput)

        case "runShellScript":
            guard entitlements.contains(.script) else {
                throw JSRuntimeError.entitlementDenied(.script, detail: "runShellScript requires 'script' entitlement.")
            }
            let script = args.first?.stringValue ?? ""
            let optsDict = args.dropFirst().first?.dictValue ?? [:]
            let interpreter = optsDict["interpreter"]?.stringValue
            let modeStr = optsDict["shellMode"]?.stringValue?.lowercased() ?? "login"
            let shellMode = ShellMode(rawValue: modeStr) ?? .login
            let stdinStr = optsDict["stdin"]?.stringValue
            var env: [String: String] = [:]
            if let envMap = optsDict["env"]?.dictValue {
                for (k, v) in envMap {
                    if let s = v.stringValue { env[k] = s }
                }
            }
            let res = try await host.scriptRunner.runShellScript(
                script: script,
                interpreter: interpreter,
                shellMode: shellMode,
                environment: env,
                standardInput: stdinStr,
                workingDirectory: nil,
                timeout: DefaultsStore.shared.scriptExecutionTimeout
            )
            return .dict([
                "code": .int(Int(res.exitCode)),
                "exitCode": .int(Int(res.exitCode)),
                "stdout": .string(res.standardOutput),
                "stderr": .string(res.standardError),
                "succeeded": .bool(res.succeeded)
            ])

        case "runShortcut":
            guard entitlements.contains(.script) else {
                throw JSRuntimeError.entitlementDenied(.script, detail: "runShortcut requires 'script' entitlement.")
            }
            let shortcutName = args.first?.stringValue ?? ""
            let input = args.dropFirst().first?.stringValue
            let res = try await host.scriptRunner.runShortcut(
                name: shortcutName,
                inputText: input,
                timeout: DefaultsStore.shared.scriptExecutionTimeout
            )
            if !res.succeeded {
                throw JSRuntimeError.scriptException(res.standardError.isEmpty ? "Shortcut failed" : res.standardError)
            }
            return .string(res.standardOutput)

        case "performService":
            let serviceName = args.first?.stringValue ?? ""
            let input = args.dropFirst().first?.stringValue ?? context.text
            let ok = try await systemServices.servicePerformer.performService(named: serviceName, inputText: input)
            return .bool(ok)

        case "revealFile":
            let rawPath = args.first?.stringValue ?? ""
            let expanded = NSString(string: rawPath).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            try await systemServices.fileRevealer.revealFile(at: url)
            return .undefined

        case "share":
            let items = args.first?.arrayValue?.compactMap(\.stringValue) ?? []
            try await systemServices.sharePresenter.share(items: items)
            return .undefined

        case "showSuccess":
            showedFeedback = true
            let fb = ExecutionFeedback.successTick(message: nil)
            lastFeedback = fb
            await host.showFeedback(fb)
            return .undefined

        case "showFailure":
            let msg = args.first?.stringValue
            showedFeedback = true
            let fb = ExecutionFeedback.failureCross(message: msg)
            lastFeedback = fb
            await host.showFeedback(fb)
            return .undefined

        case "showSettings":
            await systemServices.onOpenSettings?()
            return .undefined

        case "getCredential":
            let key = args.first?.stringValue ?? "auth"
            if let val = try await host.readSecret(extensionId: extensionIdentifier, key: key, scope: authScope) {
                return .string(val)
            }
            return .null

        case "setCredential":
            let value = args.first?.stringValue
            let key = args.dropFirst().first?.stringValue ?? "auth"
            try await host.writeSecret(value, extensionId: extensionIdentifier, key: key, scope: authScope)
            return .undefined

        default:
            return .undefined
        }
    }

    // MARK: - Module Evaluation & Action Resolution

    private func resolveRequire(_ specifier: String, in ctx: JSContext) -> JSValue {
        switch specifier {
        case "bobclip", "@bobclip/bobclip", "popclip", "@popclip/popclip":
            return ctx.objectForKeyedSubscript("bobclip") ?? JSValue(undefinedIn: ctx)
        case "util":
            return ctx.objectForKeyedSubscript("util") ?? JSValue(undefinedIn: ctx)
        default:
            break
        }

        if let cached = moduleCache[specifier] {
            return cached
        }

        let clean = specifier.hasPrefix("./") ? String(specifier.dropFirst(2)) : specifier
        let candidatePaths = [
            clean,
            "\(clean).js",
            "\(clean).ts",
            "\(clean).json",
            "\(clean)/index.js",
            "\(clean)/index.ts"
        ]

        guard let file = candidatePaths.compactMap({ path in
            files.first { !$0.isDirectory && $0.relativePath.caseInsensitiveCompare(path) == .orderedSame }
        }).first, let source = file.textContent else {
            ctx.exception = JSValue(newErrorFromMessage: "Cannot find module '\(specifier)'", in: ctx)
            return JSValue(undefinedIn: ctx)
        }

        if file.relativePath.lowercased().hasSuffix(".json") {
            let parsed = ctx.evaluateScript("JSON.parse(\(jsonLiteral(source)))") ?? JSValue(undefinedIn: ctx)!
            moduleCache[specifier] = parsed
            return parsed
        }

        let transpiled = TypeScriptTranspiler.transpile(source)
        let wrapped = """
        (function() {
            var module = { exports: {} };
            var exports = module.exports;
            (function(exports, require, module) {
        \(transpiled)
            })(exports, require, module);
            return module.exports;
        })()
        """
        let exported = ctx.evaluateScript(wrapped) ?? JSValue(undefinedIn: ctx)!
        moduleCache[specifier] = exported
        return exported
    }

    private func evaluateModule(_ source: String, in ctx: JSContext) -> JSValue? {
        ctx.evaluateScript("var module = { exports: {} }; var exports = module.exports;")
        let result = ctx.evaluateScript(source)
        if let exc = lastCapturedException {
            // Retry inside a function wrapper if script used top-level `return`
            let excStr = exc.toString() ?? ""
            if excStr.contains("Return statements are only valid inside functions") || excStr.contains("SyntaxError") {
                lastCapturedException = nil
                let wrapped = "(function(exports, require, module) {\n\(source)\n})(exports, require, module);"
                return ctx.evaluateScript(wrapped)
            }
        }
        return result
    }

    private func invokePrimaryAction(in ctx: JSContext, evalResult: JSValue?) -> JSValue? {
        let hostObj = ctx.objectForKeyedSubscript("bobclip")!
        let input = hostObj.objectForKeyedSubscript("input")!
        let opts = hostObj.objectForKeyedSubscript("options")!
        let pContext = hostObj.objectForKeyedSubscript("context")!

        // 1. defineExtension(...)
        if let defined = ctx.objectForKeyedSubscript("__bobclipDefinedExtension"), !defined.isUndefined && !defined.isNull {
            if isFunction(defined, in: ctx) {
                return defined.call(withArguments: [input, opts, pContext])
            }
            if let action = defined.objectForKeyedSubscript("action"), isFunction(action, in: ctx) {
                return action.call(withArguments: [input, opts, pContext])
            }
        }

        // 2. module.exports
        if let mod = ctx.objectForKeyedSubscript("module"),
           let modExp = mod.objectForKeyedSubscript("exports"),
           !modExp.isUndefined && !modExp.isNull {
            if isFunction(modExp, in: ctx) {
                return modExp.call(withArguments: [input, opts, pContext])
            }
            if let defExp = modExp.objectForKeyedSubscript("default"), !defExp.isUndefined && !defExp.isNull {
                if isFunction(defExp, in: ctx) {
                    return defExp.call(withArguments: [input, opts, pContext])
                }
                if let action = defExp.objectForKeyedSubscript("action"), isFunction(action, in: ctx) {
                    return action.call(withArguments: [input, opts, pContext])
                }
            }
            if let action = modExp.objectForKeyedSubscript("action"), isFunction(action, in: ctx) {
                return action.call(withArguments: [input, opts, pContext])
            }
        }

        // 3. global action(...)
        if let globalAction = ctx.objectForKeyedSubscript("action"), isFunction(globalAction, in: ctx) {
            return globalAction.call(withArguments: [input, opts, pContext])
        }

        // 4. Top-level script return/eval value
        return evalResult
    }

    private func invokeNamedFunction(_ name: String, in ctx: JSContext) -> JSValue? {
        let hostObj = ctx.objectForKeyedSubscript("bobclip")!
        let input = hostObj.objectForKeyedSubscript("input")!
        let opts = hostObj.objectForKeyedSubscript("options")!
        let pContext = hostObj.objectForKeyedSubscript("context")!

        let candidates: [JSValue?] = [
            ctx.objectForKeyedSubscript("__bobclipDefinedExtension")?.objectForKeyedSubscript(name),
            ctx.objectForKeyedSubscript("module")?.objectForKeyedSubscript("exports")?.objectForKeyedSubscript(name),
            ctx.objectForKeyedSubscript("module")?.objectForKeyedSubscript("exports")?.objectForKeyedSubscript("default")?.objectForKeyedSubscript(name),
            ctx.objectForKeyedSubscript(name)
        ]

        for fn in candidates {
            if let fn, isFunction(fn, in: ctx) {
                return fn.call(withArguments: [input, opts, pContext])
            }
        }

        lastCapturedException = ctx.evaluateScript("new Error('Function \\'' + \(jsonLiteral(name)) + '\\' not found');")
        return nil
    }

    private func invokeDynamicGeneratedAction(
        at index: Int,
        in ctx: JSContext,
        onComplete: @escaping (JSValue?, Error?) -> Void
    ) {
        let hostObj = ctx.objectForKeyedSubscript("bobclip")!
        let input = hostObj.objectForKeyedSubscript("input")!
        let opts = hostObj.objectForKeyedSubscript("options")!
        let pContext = hostObj.objectForKeyedSubscript("context")!

        guard let actionsMember = resolveActionsMember(in: ctx, evalResult: nil) else {
            onComplete(nil, nil)
            return
        }

        var capturedErr: JSValue?
        let previousHandler = ctx.exceptionHandler
        ctx.exceptionHandler = { _, exc in capturedErr = exc }

        let initialVal: JSValue?
        if isFunction(actionsMember, in: ctx) {
            initialVal = actionsMember.call(withArguments: [input, opts, pContext])
        } else {
            initialVal = actionsMember
        }
        ctx.exceptionHandler = previousHandler

        if let exc = capturedErr {
            onComplete(nil, mapJSException(exc))
            return
        }

        func invokeItem(from arrayVal: JSValue) {
            guard arrayVal.isArray else {
                onComplete(nil, nil)
                return
            }
            guard let item = arrayVal.objectAtIndexedSubscript(index), !item.isUndefined && !item.isNull else {
                onComplete(nil, nil)
                return
            }
            var callErr: JSValue?
            let prev = ctx.exceptionHandler
            ctx.exceptionHandler = { _, exc in callErr = exc }
            var callResult: JSValue?
            if let codeFn = item.objectForKeyedSubscript("code"), isFunction(codeFn, in: ctx) {
                callResult = codeFn.call(withArguments: [input, opts, pContext])
            } else if let actionFn = item.objectForKeyedSubscript("action"), isFunction(actionFn, in: ctx) {
                callResult = actionFn.call(withArguments: [input, opts, pContext])
            }
            ctx.exceptionHandler = prev
            if let callErr {
                onComplete(nil, mapJSException(callErr))
            } else {
                onComplete(callResult, nil)
            }
        }

        guard let initialVal else {
            onComplete(nil, nil)
            return
        }
        if isPromiseLike(initialVal) {
            attachPromiseHandlers(
                promise: initialVal,
                onResolve: { resolvedArray in
                    invokeItem(from: resolvedArray)
                },
                onReject: { [weak self] errVal in
                    onComplete(nil, self?.mapJSException(errVal) ?? JSRuntimeError.scriptException("Dynamic actions failed"))
                }
            )
        } else {
            invokeItem(from: initialVal)
        }
    }

    private func resolveActionsMember(in ctx: JSContext, evalResult: JSValue?) -> JSValue? {
        if let defined = ctx.objectForKeyedSubscript("__bobclipDefinedExtension"), !defined.isUndefined && !defined.isNull {
            if let actions = defined.objectForKeyedSubscript("actions"), !actions.isUndefined && !actions.isNull {
                return actions
            }
        }
        if let modExp = ctx.objectForKeyedSubscript("module")?.objectForKeyedSubscript("exports") {
            if let actions = modExp.objectForKeyedSubscript("actions"), !actions.isUndefined && !actions.isNull {
                return actions
            }
            if let defActions = modExp.objectForKeyedSubscript("default")?.objectForKeyedSubscript("actions"), !defActions.isUndefined && !defActions.isNull {
                return defActions
            }
        }
        if let globalActions = ctx.objectForKeyedSubscript("actions"), !globalActions.isUndefined && !globalActions.isNull {
            return globalActions
        }
        return nil
    }

    // MARK: - Dynamic Actions Conversion

    private func convertJSActionsArray(
        _ value: JSValue,
        rawSource: String,
        isTypeScript: Bool,
        baseAction: ActionDefinition,
        indexPathPrefix: String
    ) -> [ActionDefinition] {
        guard value.isArray, let length = value.objectForKeyedSubscript("length")?.toInt32(), length > 0 else {
            return []
        }

        var result: [ActionDefinition] = []
        for idx in 0..<Int(length) {
            guard let item = value.objectAtIndexedSubscript(idx), !item.isUndefined && !item.isNull else { continue }

            let separator = item.objectForKeyedSubscript("separator")?.toBool() ?? false
            if separator {
                result.append(ActionDefinition(
                    id: "\(extensionIdentifier).dynamic.sep.\(indexPathPrefix)\(idx)",
                    extensionIdentifier: extensionIdentifier,
                    actionIdentifier: "separator-\(indexPathPrefix)\(idx)",
                    title: "",
                    kind: .custom(name: "separator"),
                    metadata: ["itemKind": "separator"]
                ))
                continue
            }

            if let heading = item.objectForKeyedSubscript("heading"), heading.isString, let headingStr = heading.toString() {
                result.append(ActionDefinition(
                    id: "\(extensionIdentifier).dynamic.heading.\(indexPathPrefix)\(idx)",
                    extensionIdentifier: extensionIdentifier,
                    actionIdentifier: "heading-\(indexPathPrefix)\(idx)",
                    title: headingStr,
                    kind: .custom(name: "heading"),
                    metadata: [ActionDefinition.headerTextMetadataKey: headingStr]
                ))
                continue
            }

            let title = item.objectForKeyedSubscript("title")?.toString() ?? baseAction.title
            let iconStr = item.objectForKeyedSubscript("icon")?.toString()
            let icon = iconStr.flatMap { ExtensionParser.parseIconSpecifier($0, files: files) } ?? baseAction.icon
            let staysVisible = item.objectForKeyedSubscript("staysVisible")?.toBool() ?? baseAction.staysVisible
            let preserveFormatting = item.objectForKeyedSubscript("preserveFormatting")?.toBool() ?? baseAction.preserveFormatting
            let restorePasteboard = item.objectForKeyedSubscript("restorePasteboard")?.toBool() ?? baseAction.restorePasteboard
            let afterStr = item.objectForKeyedSubscript("after")?.toString()
            let afterHook = afterStr.flatMap(AfterHook.init(configValue:)) ?? baseAction.afterHook
            let beforeStr = item.objectForKeyedSubscript("before")?.toString()
            let beforeHook = beforeStr.flatMap(BeforeHook.init(configValue:)) ?? baseAction.beforeHook

            var requirements: [RequirementSpec] = [.keyword(.text)]
            if let reqVal = item.objectForKeyedSubscript("requirements"), reqVal.isArray,
               let reqStrings = reqVal.toArray() as? [String] {
                requirements = reqStrings.compactMap(RequirementSpec.init(rawValue:))
                if !requirements.contains(.keyword(.text)) {
                    requirements.insert(.keyword(.text), at: 0)
                }
            } else if let mutatingReq = ExtensionParser.defaultMutatingRequirement(beforeHook: beforeHook, afterHook: afterHook) {
                requirements.append(mutatingReq)
            }

            // Nested submenu (`actions` or `submenu` array on item)
            let nestedArray = item.objectForKeyedSubscript("actions")
            let nestedSubmenu = item.objectForKeyedSubscript("submenu")
            let chosenNested = (nestedArray?.isArray == true) ? nestedArray : ((nestedSubmenu?.isArray == true) ? nestedSubmenu : nil)
            if let chosenNested {
                let children = convertJSActionsArray(
                    chosenNested,
                    rawSource: rawSource,
                    isTypeScript: isTypeScript,
                    baseAction: baseAction,
                    indexPathPrefix: "\(indexPathPrefix)\(idx)."
                )
                var meta = baseAction.metadata
                if let encoded = try? JSONEncoder().encode(children),
                   let json = String(data: encoded, encoding: .utf8) {
                    meta[ActionDefinition.submenuJSONMetadataKey] = json
                }
                result.append(ActionDefinition(
                    id: "\(extensionIdentifier).dynamic.submenu.\(indexPathPrefix)\(idx)",
                    extensionIdentifier: extensionIdentifier,
                    actionIdentifier: "dynamic-submenu-\(indexPathPrefix)\(idx)",
                    title: title,
                    icon: icon,
                    kind: .custom(name: "submenu"),
                    requirements: requirements,
                    beforeHook: beforeHook,
                    afterHook: afterHook,
                    entitlements: entitlements,
                    restorePasteboard: restorePasteboard,
                    preserveFormatting: preserveFormatting,
                    staysVisible: staysVisible,
                    metadata: meta
                ))
                continue
            }

            // URL / AppleScript / ShellScript / KeyCombo / Service / Shortcut / JS code
            var kind: ActionKind?
            if let urlStr = item.objectForKeyedSubscript("url"), urlStr.isString, let template = urlStr.toString() {
                kind = .url(URLActionSpec(urlTemplate: template))
            } else if let osa = item.objectForKeyedSubscript("applescript"), osa.isString {
                kind = .appleScript(AppleScriptSpec(script: osa.toString()))
            } else if let sh = item.objectForKeyedSubscript("shellscript"), sh.isString {
                kind = .shellScript(ShellScriptSpec(script: sh.toString()))
            } else if let kp = item.objectForKeyedSubscript("keypress"), !kp.isUndefined && !kp.isNull,
                      let obj = kp.toObject(), let combo = KeyComboParser.parse(obj) {
                kind = .keyCombo(combo)
            } else if let svc = item.objectForKeyedSubscript("service"), svc.isString {
                kind = .service(ServiceActionSpec(serviceName: svc.toString()))
            } else if let sc = item.objectForKeyedSubscript("shortcut"), sc.isString {
                kind = .shortcut(ShortcutActionSpec(shortcutName: sc.toString()))
            }

            var meta = baseAction.metadata
            if kind == nil {
                meta[ActionDefinition.dynamicActionIndexMetadataKey] = "\(idx)"
                if isTypeScript {
                    meta["language"] = "typescript"
                }
                kind = .javaScript(JavaScriptActionSpec(script: rawSource))
            }

            if let kind {
                result.append(ActionDefinition(
                    id: "\(extensionIdentifier).dynamic.\(indexPathPrefix)\(idx)",
                    extensionIdentifier: extensionIdentifier,
                    actionIdentifier: "dynamic-\(indexPathPrefix)\(idx)",
                    title: title,
                    icon: icon,
                    kind: kind,
                    requirements: requirements,
                    beforeHook: beforeHook,
                    afterHook: afterHook,
                    entitlements: entitlements,
                    restorePasteboard: restorePasteboard,
                    preserveFormatting: preserveFormatting,
                    staysVisible: staysVisible,
                    isDynamic: true,
                    metadata: meta
                ))
            }
        }
        return result
    }

    // MARK: - Helpers

    private func buildInputDictionary() -> [String: Any] {
        var matchedText = context.text
        var regexResult: Any = NSNull()
        if let pattern = regularExpression, !pattern.isEmpty,
           let regex = try? NSRegularExpression(pattern: pattern) {
            let nsString = context.text as NSString
            let fullRange = NSRange(location: 0, length: nsString.length)
            if let match = regex.firstMatch(in: context.text, range: fullRange) {
                var groups: [Any] = []
                for idx in 0..<match.numberOfRanges {
                    let r = match.range(at: idx)
                    if r.location != NSNotFound {
                        groups.append(nsString.substring(with: r))
                    } else {
                        groups.append(NSNull())
                    }
                }
                if let first = groups.first as? String {
                    matchedText = first
                }
                regexResult = groups
            }
        }

        let htmlStr = context.html ?? ""
        let xhtmlStr = htmlStr.isEmpty ? "" : HTMLCleaner.cleanHtml(htmlStr)
        let markdownStr = htmlStr.isEmpty ? context.text : HTMLToMarkdownConverter.convert(htmlStr)
        let rtfStr = context.rtfData.flatMap { String(data: $0, encoding: .utf8) } ?? ""

        return [
            "text": context.text,
            "matchedText": matchedText,
            "regexResult": regexResult,
            "data": [
                "urls": context.extracted.urls.map(\.absoluteString),
                "nonHttpUrls": context.extracted.nonHttpUrls.map(\.absoluteString),
                "emails": context.extracted.emails,
                "paths": context.extracted.paths
            ] as [String: Any],
            "html": htmlStr,
            "xhtml": xhtmlStr,
            "markdown": markdownStr,
            "rtf": rtfStr,
            "content": [
                "text": context.text,
                "html": htmlStr,
                "markdown": markdownStr,
                "rtf": rtfStr
            ] as [String: Any],
            "stats": [
                "characterCount": context.stats.characterCount,
                "trimmedCharacterCount": context.stats.trimmedCharacterCount,
                "wordCount": context.stats.wordCount,
                "lineCount": context.stats.lineCount,
                "isWhitespaceOnly": context.stats.isWhitespaceOnly,
                "containsNewlines": context.stats.containsNewlines
            ] as [String: Any],
            "isUrl": context.extracted.isUrl
        ]
    }

    private func buildContextDictionary() -> [String: Any] {
        [
            "browserUrl": context.environment.browserURL?.absoluteString ?? "",
            "browserTitle": context.environment.browserPageTitle ?? "",
            "canPaste": context.canPaste,
            "canCopy": context.canCopy,
            "canCut": context.canCut,
            "appName": context.environment.appName ?? "",
            "appIdentifier": context.environment.bundleIdentifier ?? "",
            "hasFormatting": context.hasFormatting
        ]
    }

    private func buildOptionsDictionary() -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in options {
            switch value {
            case .string(let s): result[key] = s
            case .bool(let b): result[key] = b
            case .int(let i): result[key] = i
            case .double(let d): result[key] = d
            case .stringArray(let arr): result[key] = arr
            }
        }
        return result
    }

    private func isFunction(_ value: JSValue, in ctx: JSContext) -> Bool {
        guard let fn = ctx.evaluateScript("(function(v){ return typeof v === 'function'; })") else {
            return false
        }
        return fn.call(withArguments: [value])?.toBool() ?? false
    }

    private func isPromiseLike(_ value: JSValue) -> Bool {
        guard !value.isUndefined && !value.isNull && value.isObject else { return false }
        guard let thenProp = value.objectForKeyedSubscript("then"), !thenProp.isUndefined && !thenProp.isNull else {
            return false
        }
        return value.context.evaluateScript("(function(v){ return typeof v === 'function'; })")?
            .call(withArguments: [thenProp])?.toBool() ?? false
    }

    private func attachPromiseHandlers(
        promise: JSValue,
        onResolve: @escaping (JSValue) -> Void,
        onReject: @escaping (JSValue) -> Void
    ) {
        let resolveBlock: @convention(block) (JSValue) -> Void = { val in
            onResolve(val)
        }
        let rejectBlock: @convention(block) (JSValue) -> Void = { err in
            onReject(err)
        }
        let resJS = JSValue(object: unsafeBitCast(resolveBlock, to: AnyObject.self), in: promise.context)!
        let rejJS = JSValue(object: unsafeBitCast(rejectBlock, to: AnyObject.self), in: promise.context)!
        promise.invokeMethod("then", withArguments: [resJS, rejJS])
    }

    private func extractOutputString(from value: JSValue) -> String? {
        if value.isUndefined || value.isNull {
            return nil
        }
        if value.isString {
            return value.toString()
        }
        if value.isNumber || value.isBoolean {
            return value.toString()
        }
        return nil
    }

    private func mapJSException(_ exc: JSValue) -> Error {
        if exc.isObject {
            let code = exc.objectForKeyedSubscript("code")?.toString() ?? ""
            let msg = exc.objectForKeyedSubscript("message")?.toString() ?? exc.toString() ?? "Unknown JS error"
            if code == "SignInRequired" {
                return JSRuntimeError.signInRequired(msg)
            }
            if code == "SettingsRequired" {
                return JSRuntimeError.settingsRequired(msg)
            }
            if msg.contains("EntitlementError:") {
                if msg.contains("'network'") {
                    return JSRuntimeError.entitlementDenied(.network, detail: msg)
                }
                if msg.contains("'script'") {
                    return JSRuntimeError.entitlementDenied(.script, detail: msg)
                }
            }
            return JSRuntimeError.scriptException(msg)
        }
        let str = exc.toString() ?? "Unknown JS error"
        if str.contains("EntitlementError:") {
            if str.contains("'network'") {
                return JSRuntimeError.entitlementDenied(.network, detail: str)
            }
            if str.contains("'script'") {
                return JSRuntimeError.entitlementDenied(.script, detail: str)
            }
        }
        return JSRuntimeError.scriptException(str)
    }

    private func finishWithSuccess(
        outputText: String?,
        continuation: CheckedContinuation<JSExecutionOutcome, any Error>
    ) {
        guard !isCompleted else { return }
        isCompleted = true
        let cancelled = cancellation.isCancelled
        cleanup()
        if cancelled {
            continuation.resume(throwing: JSRuntimeError.cancelled)
        } else {
            continuation.resume(returning: JSExecutionOutcome(
                outputText: outputText,
                copiedToPasteboard: copiedToPasteboard,
                showedFeedback: showedFeedback,
                feedback: lastFeedback
            ))
        }
    }

    private func finishWithError(
        _ error: Error,
        continuation: CheckedContinuation<JSExecutionOutcome, any Error>
    ) {
        guard !isCompleted else { return }
        isCompleted = true
        let resolvedError = cancellation.isCancelled ? JSRuntimeError.cancelled : error
        cleanup()
        continuation.resume(throwing: resolvedError)
    }

    private func finishDynamicWithSuccess(
        _ actions: [ActionDefinition],
        continuation: CheckedContinuation<[ActionDefinition], any Error>
    ) {
        guard !isCompleted else { return }
        isCompleted = true
        let cancelled = cancellation.isCancelled
        cleanup()
        if cancelled {
            continuation.resume(throwing: JSRuntimeError.cancelled)
        } else {
            continuation.resume(returning: actions)
        }
    }

    private func finishDynamicWithError(
        _ error: Error,
        continuation: CheckedContinuation<[ActionDefinition], any Error>
    ) {
        guard !isCompleted else { return }
        isCompleted = true
        let resolvedError = cancellation.isCancelled ? JSRuntimeError.cancelled : error
        cleanup()
        continuation.resume(throwing: resolvedError)
    }

    private func cleanup() {
        if let id = cancellationHandlerID {
            cancellation.removeHandler(id)
            cancellationHandlerID = nil
        }
        for (_, timer) in timers {
            timer.cancel()
        }
        timers.removeAll()
        moduleCache.removeAll()
        lastCapturedException = nil
        jsContext?.exceptionHandler = nil
        jsContext = nil
        vm = nil
    }

    private func cancelActiveSyncWait() {
        let pending = activeSyncWait.withLock { state -> SyncWaitState in
            let copy = state
            state.semaphore = nil
            state.task = nil
            return copy
        }
        pending.task?.cancel()
        pending.semaphore?.signal()
    }

    private func jsonLiteral(_ string: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [string]),
           let arr = String(data: data, encoding: .utf8),
           arr.count >= 2 {
            return String(arr.dropFirst().dropLast())
        }
        return "\"\""
    }
}

// MARK: - Sendable Transfer Wrappers

private final class SyncResultBox<T: Sendable>: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<T?>(initialState: nil)
    var value: T? {
        get { lock.withLock { $0 } }
        set { lock.withLock { $0 = newValue } }
    }
}

private enum SendableJSBridgeValue: Sendable {
    case undefined
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([SendableJSBridgeValue])
    case dict([String: SendableJSBridgeValue])

    init(any value: Any) {
        if value is NSNull {
            self = .null
        } else if let b = value as? Bool, let num = value as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
            self = .bool(b)
        } else if let n = value as? NSNumber {
            if CFNumberIsFloatType(n) {
                self = .double(n.doubleValue)
            } else {
                self = .int(n.intValue)
            }
        } else if let s = value as? String {
            self = .string(s)
        } else if let arr = value as? [Any] {
            self = .array(arr.map(SendableJSBridgeValue.init(any:)))
        } else if let dict = value as? [String: Any] {
            var mapped: [String: SendableJSBridgeValue] = [:]
            for (k, v) in dict {
                mapped[k] = SendableJSBridgeValue(any: v)
            }
            self = .dict(mapped)
        } else {
            self = .string(String(describing: value))
        }
    }

    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .string(let s): return s.lowercased() == "true"
        default: return nil
        }
    }

    var arrayValue: [SendableJSBridgeValue]? {
        if case .array(let arr) = self { return arr }
        return nil
    }

    var dictValue: [String: SendableJSBridgeValue]? {
        if case .dict(let d) = self { return d }
        return nil
    }

    func toObjC() -> Any {
        switch self {
        case .undefined, .null: return NSNull()
        case .bool(let b): return b
        case .int(let i): return i
        case .double(let d): return d
        case .string(let s): return s
        case .array(let arr): return arr.map { $0.toObjC() }
        case .dict(let d):
            var out: [String: Any] = [:]
            for (k, v) in d { out[k] = v.toObjC() }
            return out
        }
    }
}
