import BobClipCore
import Foundation
import os

/// Errors raised during action execution or URL template expansion.
public enum ActionExecutionError: Error, LocalizedError, Sendable, Equatable {
    case invalidURL(String)
    case missingScript(String)
    case serviceFailed(String)
    case scriptFailed(exitCode: Int32, message: String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Invalid URL produced from template: \(raw)"
        case .missingScript(let detail):
            return "Missing script source: \(detail)"
        case .serviceFailed(let name):
            return "macOS Service '\(name)' failed or is unavailable."
        case .scriptFailed(let code, let message):
            return message.isEmpty ? "Script exited with status \(code)." : message
        case .cancelled:
            return "Action execution was cancelled."
        }
    }
}

/// Renders URL templates containing `***` or `{bobclip ...}` (and legacy alias) placeholders.
public enum URLTemplateRenderer: Sendable {
    public static func renderURL(
        template: String,
        context: SelectionContext,
        options: [String: OptionValueModel],
        cleanQuery: Bool,
        spacesAsPlus: Bool
    ) throws -> URL {
        var rawQueryText = context.text
        if cleanQuery {
            rawQueryText = cleanSearchQuery(rawQueryText)
        }

        let trimmedTemplate = template.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Preserve URL structure when template is solely a direct text placeholder
        if (trimmedTemplate == "***" || trimmedTemplate == "{bobclip text}" || trimmedTemplate == "{popclip text}"),
           let directURL = URL(string: rawQueryText.trimmingCharacters(in: .whitespacesAndNewlines)),
           directURL.scheme != nil {
            return directURL
        }

        let encodedQuery = encodeQueryComponent(rawQueryText, spacesAsPlus: spacesAsPlus)
        var rendered = template.replacingOccurrences(of: "***", with: encodedQuery)

        // Replace template placeholders case-insensitively
        rendered = replaceTemplatePlaceholders(
            in: rendered,
            rawQueryText: rawQueryText,
            encodedQuery: encodedQuery,
            context: context,
            options: options,
            spacesAsPlus: spacesAsPlus
        )

        guard let url = URL(string: rendered) else {
            throw ActionExecutionError.invalidURL(rendered)
        }
        return url
    }

    public static func cleanSearchQuery(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let components = trimmed.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return components.joined(separator: " ")
    }

    public static func encodeQueryComponent(_ text: String, spacesAsPlus: Bool) -> String {
        // Strict RFC 3986 unreserved set (+ space handling)
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        if spacesAsPlus {
            // Encode each space-separated piece or temporarily keep space -> '+'
            let parts = text.components(separatedBy: " ")
            return parts.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0 }
                .joined(separator: "+")
        }
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    private static func replaceTemplatePlaceholders(
        in template: String,
        rawQueryText: String,
        encodedQuery: String,
        context: SelectionContext,
        options: [String: OptionValueModel],
        spacesAsPlus: Bool
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\{(?:bobclip|popclip)\s+([^}]+)\}"#, options: [.caseInsensitive]) else {
            return template
        }
        let nsTemplate = template as NSString
        let matches = regex.matches(in: template, range: NSRange(location: 0, length: nsTemplate.length))
        guard !matches.isEmpty else { return template }

        var mutable = template
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2,
                  let fullRange = Range(match.range(at: 0), in: mutable),
                  let keyRange = Range(match.range(at: 1), in: mutable) else {
                continue
            }
            let key = String(mutable[keyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement: String
            switch key.lowercased() {
            case "text":
                replacement = encodedQuery
            case "html":
                replacement = encodeQueryComponent(context.html ?? "", spacesAsPlus: spacesAsPlus)
            case "browserurl":
                replacement = encodeQueryComponent(context.environment.browserURL?.absoluteString ?? "", spacesAsPlus: spacesAsPlus)
            case "browsertitle":
                replacement = encodeQueryComponent(context.environment.browserPageTitle ?? "", spacesAsPlus: spacesAsPlus)
            case "appname":
                replacement = encodeQueryComponent(context.environment.appName ?? "", spacesAsPlus: spacesAsPlus)
            default:
                if key.lowercased().hasPrefix("option ") {
                    let optId = String(key.dropFirst("option ".count)).trimmingCharacters(in: .whitespaces)
                    let val = options[optId]?.stringValue ?? ""
                    replacement = encodeQueryComponent(val, spacesAsPlus: spacesAsPlus)
                } else {
                    replacement = encodedQuery
                }
            }
            mutable.replaceSubrange(fullRange, with: replacement)
        }
        return mutable
    }
}

/// Executes parsed or built-in `ActionDefinition`s with `before`/`after` lifecycle hooks,
/// cancellation, entitlement enforcement, and dynamic action generation.
public final class ActionExecutor: ActionExecuting, Sendable {
    public let jsEngine: JSRuntimeEngine
    public let systemServices: RuntimeSystemServices
    private let registeredFilesByExtension = OSAllocatedUnfairLock<[String: [LoadedPackageFile]]>(initialState: [:])

    public init(
        jsEngine: JSRuntimeEngine? = nil,
        systemServices: RuntimeSystemServices = RuntimeSystemServices()
    ) {
        self.systemServices = systemServices
        self.jsEngine = jsEngine ?? JSRuntimeEngine(systemServices: systemServices)
    }

    /// Registers loaded files for an extension identifier so `scriptFile` and `require()` resolve in memory.
    public func registerPackage(_ package: ParsedExtensionPackage) {
        registeredFilesByExtension.withLock { $0[package.summary.id] = package.files }
    }

    /// Resolves dynamic actions (e.g. JS `actions(...)` or built-in Dictionary/Open Link/Spelling).
    public func resolveDynamicActions(
        for package: ExtensionPackageSummary,
        files: [LoadedPackageFile] = [],
        context: SelectionContext,
        options: [String: OptionValueModel] = [:],
        host: any ActionHostProviding,
        cancellation: CancellationToken = .neverCancelled
    ) async throws -> [ActionDefinition] {
        try cancellation.throwIfCancelled()

        if package.isBuiltIn {
            return await BuiltInExtensionsCatalog.resolveDynamicActions(
                for: package.id,
                context: context,
                options: options,
                services: systemServices
            )
        }

        // Unified selected-text rule: all third-party extensions require visible selected text.
        guard context.hasVisibleText else {
            return []
        }

        let effectiveFiles = !files.isEmpty ? files : (registeredFilesByExtension.withLock { $0[package.id] } ?? [])

        var resolved: [ActionDefinition] = []
        for action in package.actions {
            if action.isDynamic, case .javaScript(let jsSpec) = action.kind {
                let source = try loadScriptText(
                    inline: jsSpec.script,
                    scriptFile: jsSpec.scriptFile,
                    action: action,
                    files: effectiveFiles
                )
                let isTS = action.metadata["language"] == "typescript" || (jsSpec.scriptFile?.lowercased().hasSuffix(".ts") == true)
                let dynamicItems = try await jsEngine.evaluateDynamicActions(
                    source: source,
                    isTypeScript: isTS,
                    extensionIdentifier: package.id,
                    authScope: package.authScope ?? action.authScope,
                    baseAction: action,
                    entitlements: action.entitlements,
                    context: context,
                    options: options,
                    files: effectiveFiles,
                    host: host,
                    cancellation: cancellation
                )
                resolved.append(contentsOf: dynamicItems)
            } else {
                let satisfied = action.requirements.allSatisfy { $0.isSatisfied(by: context, optionValues: options) }
                if satisfied {
                    resolved.append(action)
                }
            }
        }
        return resolved
    }

    // MARK: - ActionExecuting

    public func execute(
        action: ActionDefinition,
        context: SelectionContext,
        options: [String: OptionValueModel],
        host: any ActionHostProviding,
        cancellation: CancellationToken
    ) async throws -> ActionExecutionResult {
        try cancellation.throwIfCancelled()

        // 1. Before hook
        if let beforeHook = action.beforeHook {
            try await runBeforeHook(beforeHook, context: context, host: host)
        }

        try cancellation.throwIfCancelled()

        // 2. Execute core action kind
        var shouldRestorePasteboard = action.restorePasteboard
        let shouldDismissPopup = !action.staysVisible
        var outputText: String?
        var primaryFeedback: ExecutionFeedback = .none

        do {
            switch action.kind {
            case .builtIn(let builtInKind):
                let res = try await BuiltInExtensionsCatalog.execute(
                    builtInKind: builtInKind,
                    action: action,
                    context: context,
                    options: options,
                    host: host,
                    services: systemServices,
                    cancellation: cancellation
                )
                return try await finalizeWithAfterHook(res, action: action, context: context, host: host)

            case .custom(let customName):
                if customName == "spelling" || customName == "spellingReplace" ||
                   BuiltInExtensionsCatalog.isCopyIdentifier(action.extensionIdentifier) {
                    let res = try await BuiltInExtensionsCatalog.execute(
                        builtInKind: nil,
                        action: action,
                        context: context,
                        options: options,
                        host: host,
                        services: systemServices,
                        cancellation: cancellation
                    )
                    return try await finalizeWithAfterHook(res, action: action, context: context, host: host)
                }
                return ActionExecutionResult(
                    succeeded: false,
                    feedback: .failureCross(message: "Unsupported custom action '\(customName)'"),
                    errorMessage: "Unsupported custom action '\(customName)'"
                )

            case .url(let spec):
                let url = try URLTemplateRenderer.renderURL(
                    template: spec.urlTemplate,
                    context: context,
                    options: options,
                    cleanQuery: action.cleanQuery,
                    spacesAsPlus: action.spacesAsPlus
                )
                try await host.openURL(url, bundleIdentifier: spec.bundleIdentifier, inBackground: spec.openInBackground)
                outputText = url.absoluteString

            case .keyCombo(let combo):
                try await host.performKeyCombo(combo)

            case .service(let spec):
                let ok = try await systemServices.servicePerformer.performService(
                    named: spec.serviceName,
                    inputText: context.text
                )
                if !ok {
                    throw ActionExecutionError.serviceFailed(spec.serviceName)
                }
                primaryFeedback = .successTick(message: nil)

            case .shellScript(let spec):
                let files = registeredFilesByExtension.withLock { $0[action.extensionIdentifier] } ?? []
                let scriptSource = try loadScriptText(
                    inline: spec.script,
                    scriptFile: spec.scriptFile,
                    action: action,
                    files: files
                )
                let preparedScript = substituteScriptPlaceholders(scriptSource, context: context)
                let env = buildShellEnvironment(context: context, options: options)
                let stdinPayload: String?
                switch spec.stdinMode?.lowercased() {
                case "none": stdinPayload = nil
                case "html": stdinPayload = context.html ?? context.text
                default: stdinPayload = context.text
                }
                let workingDir = action.metadata[ActionDefinition.packageBasePathMetadataKey].map {
                    URL(fileURLWithPath: $0, isDirectory: true)
                }
                let result = try await host.scriptRunner.runShellScript(
                    script: preparedScript,
                    interpreter: spec.interpreter,
                    shellMode: spec.shellMode,
                    environment: env,
                    standardInput: stdinPayload,
                    workingDirectory: workingDir,
                    timeout: DefaultsStore.shared.scriptExecutionTimeout
                )
                guard result.succeeded else {
                    throw ActionExecutionError.scriptFailed(exitCode: result.exitCode, message: result.standardError)
                }
                outputText = result.standardOutput

            case .appleScript(let spec):
                let files = registeredFilesByExtension.withLock { $0[action.extensionIdentifier] } ?? []
                let rawSource = try loadScriptText(
                    inline: spec.script,
                    scriptFile: spec.scriptFile,
                    action: action,
                    files: files
                )
                let source = substituteAppleScriptPlaceholders(rawSource, context: context)
                let result = try await host.scriptRunner.runAppleScript(
                    source: source,
                    arguments: [context.text],
                    timeout: DefaultsStore.shared.scriptExecutionTimeout
                )
                guard result.succeeded else {
                    throw ActionExecutionError.scriptFailed(exitCode: result.exitCode, message: result.standardError)
                }
                outputText = result.standardOutput

            case .shortcut(let spec):
                let result = try await host.scriptRunner.runShortcut(
                    name: spec.shortcutName,
                    inputText: context.text,
                    timeout: DefaultsStore.shared.scriptExecutionTimeout
                )
                guard result.succeeded else {
                    throw ActionExecutionError.scriptFailed(exitCode: result.exitCode, message: result.standardError)
                }
                outputText = result.standardOutput

            case .javaScript(let spec):
                let files = registeredFilesByExtension.withLock { $0[action.extensionIdentifier] } ?? []
                let source = try loadScriptText(
                    inline: spec.script,
                    scriptFile: spec.scriptFile,
                    action: action,
                    files: files
                )
                let isTS = action.metadata["language"] == "typescript" || (spec.scriptFile?.lowercased().hasSuffix(".ts") == true)
                let dynamicIndex = action.metadata[ActionDefinition.dynamicActionIndexMetadataKey].flatMap(Int.init)
                let outcome = try await jsEngine.executeAction(
                    source: source,
                    isTypeScript: isTS,
                    functionName: spec.functionName,
                    dynamicActionIndex: dynamicIndex,
                    extensionIdentifier: action.extensionIdentifier,
                    authScope: action.authScope,
                    entitlements: action.entitlements,
                    context: context,
                    regularExpression: action.regularExpression,
                    options: options,
                    files: files,
                    host: host,
                    cancellation: cancellation
                )
                outputText = outcome.outputText
                if outcome.copiedToPasteboard {
                    shouldRestorePasteboard = false
                }
                if let fb = outcome.feedback {
                    primaryFeedback = fb
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch JSRuntimeError.cancelled {
            throw CancellationError()
        } catch let jsErr as JSRuntimeError {
            let reason = jsErr.localizedDescription
            let feedback: ExecutionFeedback
            switch jsErr {
            case .signInRequired, .settingsRequired:
                feedback = .shakeError(reason: reason)
            default:
                feedback = .failureCross(message: reason)
            }
            await host.showFeedback(feedback)
            return ActionExecutionResult(
                succeeded: false,
                outputText: nil,
                feedback: feedback,
                errorMessage: reason,
                shouldDismissPopup: true,
                shouldRestorePasteboard: true
            )
        } catch {
            let msg = error.localizedDescription
            let fb = ExecutionFeedback.failureCross(message: msg)
            await host.showFeedback(fb)
            return ActionExecutionResult(
                succeeded: false,
                outputText: nil,
                feedback: fb,
                errorMessage: msg,
                shouldDismissPopup: true,
                shouldRestorePasteboard: true
            )
        }

        let baseResult = ActionExecutionResult(
            succeeded: true,
            outputText: outputText,
            feedback: primaryFeedback,
            shouldDismissPopup: shouldDismissPopup,
            shouldRestorePasteboard: shouldRestorePasteboard
        )
        return try await finalizeWithAfterHook(baseResult, action: action, context: context, host: host)
    }

    // MARK: - Hooks

    private func runBeforeHook(
        _ hook: BeforeHook,
        context: SelectionContext,
        host: any ActionHostProviding
    ) async throws {
        switch hook {
        case .copy:
            if !context.text.isEmpty {
                try await host.copyText(context.text)
            } else {
                try await host.performKeyCombo(KeyComboSpec(keyCode: 8, key: "c", modifiers: .command))
            }
        case .cut:
            try await host.performKeyCombo(KeyComboSpec(keyCode: 7, key: "x", modifiers: .command))
        case .paste:
            try await host.performKeyCombo(KeyComboSpec(keyCode: 9, key: "v", modifiers: .command))
        case .pastePlain:
            try await host.performKeyCombo(KeyComboSpec(keyCode: 9, key: "v", modifiers: [.command, .option, .shift]))
        }
    }

    private func finalizeWithAfterHook(
        _ result: ActionExecutionResult,
        action: ActionDefinition,
        context: SelectionContext,
        host: any ActionHostProviding
    ) async throws -> ActionExecutionResult {
        guard result.succeeded, let afterHook = action.afterHook else {
            return result
        }

        var updated = result
        let output = result.outputText ?? ""

        switch afterHook {
        case .copy:
            try await host.performKeyCombo(KeyComboSpec(keyCode: 8, key: "c", modifiers: .command))
            updated.shouldRestorePasteboard = false

        case .cut:
            try await host.performKeyCombo(KeyComboSpec(keyCode: 7, key: "x", modifiers: .command))
            updated.shouldRestorePasteboard = false

        case .paste:
            try await host.performKeyCombo(KeyComboSpec(keyCode: 9, key: "v", modifiers: .command))

        case .pastePlain:
            try await host.performKeyCombo(KeyComboSpec(keyCode: 9, key: "v", modifiers: [.command, .option, .shift]))

        case .copyResult:
            try await host.copyText(output)
            updated.shouldRestorePasteboard = false
            let fb = ExecutionFeedback.successTick(message: "Copied")
            updated.feedback = fb
            await host.showFeedback(fb)

        case .pasteResult:
            try await host.pasteText(output, plainTextOnly: !action.preserveFormatting)

        case .showResult:
            let fb = ExecutionFeedback.inlineResult(text: output, title: action.title, copyable: true)
            updated.feedback = fb
            await host.showFeedback(fb)

        case .previewResult:
            var overlayActions: [OverlayAction] = [.copyToPasteboard(output), .pasteText(output)]
            if let url = URL(string: output.trimmingCharacters(in: .whitespacesAndNewlines)),
               let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                overlayActions.append(.openURL(url))
            }
            overlayActions.append(.dismiss)
            let fb = ExecutionFeedback.previewResult(text: output, title: action.title, actions: overlayActions)
            updated.feedback = fb
            await host.showFeedback(fb)

        case .showStatus:
            let statusText = output.isEmpty ? action.title : output
            let fb = ExecutionFeedback.statusText(statusText)
            updated.feedback = fb
            await host.showFeedback(fb)

        case .copySelection:
            try await host.copyText(context.text)
            updated.shouldRestorePasteboard = false

        case .appearPopup:
            updated.shouldDismissPopup = false
            updated.feedback = .openPopup
            await host.showFeedback(.openPopup)
        }

        return updated
    }

    // MARK: - Helpers

    private func loadScriptText(
        inline: String?,
        scriptFile: String?,
        action: ActionDefinition,
        files: [LoadedPackageFile]
    ) throws -> String {
        if let inline, !inline.isEmpty {
            return inline
        }
        if let scriptFile, !scriptFile.isEmpty {
            let clean = scriptFile.replacingOccurrences(of: "./", with: "")
            if let inMemory = files.first(where: {
                !$0.isDirectory && ($0.relativePath == clean || $0.relativePath.caseInsensitiveCompare(clean) == .orderedSame)
            }), let text = inMemory.textContent {
                return text
            }
            if let basePath = action.metadata[ActionDefinition.packageBasePathMetadataKey] {
                let candidateURL = URL(fileURLWithPath: basePath).appendingPathComponent(clean)
                if let text = try? String(contentsOf: candidateURL, encoding: .utf8) {
                    return text
                }
            }
        }
        throw ActionExecutionError.missingScript(scriptFile ?? action.actionIdentifier)
    }

    private func buildShellEnvironment(context: SelectionContext, options: [String: OptionValueModel]) -> [String: String] {
        let urlsJoined = context.extracted.urls.map(\.absoluteString).joined(separator: "\n")
        let firstURL = context.extracted.urls.first?.absoluteString ?? ""
        let emailsJoined = context.extracted.emails.joined(separator: "\n")
        let firstEmail = context.extracted.emails.first ?? ""
        let pathsJoined = context.extracted.paths.joined(separator: "\n")
        let firstPath = context.extracted.paths.first ?? ""
        let browserURL = context.environment.browserURL?.absoluteString ?? ""
        let browserTitle = context.environment.browserPageTitle ?? ""
        let appName = context.environment.appName ?? ""
        let bundleID = context.environment.bundleIdentifier ?? ""
        let modifierFlags = String(context.environment.modifiers.rawValue)

        var env: [String: String] = [
            "BOBCLIP_TEXT": context.text,
            "BOBCLIP_FULL_TEXT": context.text,
            "BOBCLIP_HTML": context.html ?? "",
            "BOBCLIP_URLS": urlsJoined,
            "BOBCLIP_URL": firstURL,
            "BOBCLIP_EMAILS": emailsJoined,
            "BOBCLIP_EMAIL": firstEmail,
            "BOBCLIP_PATHS": pathsJoined,
            "BOBCLIP_PATH": firstPath,
            "BOBCLIP_BROWSER_URL": browserURL,
            "BOBCLIP_BROWSER_TITLE": browserTitle,
            "BOBCLIP_APP_NAME": appName,
            "BOBCLIP_APP_IDENTIFIER": bundleID,
            "BOBCLIP_MODIFIER_FLAGS": modifierFlags,
            // Legacy compatibility environment variables
            "POPCLIP_TEXT": context.text,
            "POPCLIP_FULL_TEXT": context.text,
            "POPCLIP_HTML": context.html ?? "",
            "POPCLIP_URLS": urlsJoined,
            "POPCLIP_URL": firstURL,
            "POPCLIP_EMAILS": emailsJoined,
            "POPCLIP_EMAIL": firstEmail,
            "POPCLIP_PATHS": pathsJoined,
            "POPCLIP_PATH": firstPath,
            "POPCLIP_BROWSER_URL": browserURL,
            "POPCLIP_BROWSER_TITLE": browserTitle,
            "POPCLIP_APP_NAME": appName,
            "POPCLIP_APP_IDENTIFIER": bundleID,
            "POPCLIP_MODIFIER_FLAGS": modifierFlags
        ]
        for (key, value) in options {
            let normalizedKey = key
                .uppercased()
                .replacingOccurrences(of: "-", with: "_")
                .replacingOccurrences(of: " ", with: "_")
            if let str = value.stringValue {
                env["BOBCLIP_OPTION_" + normalizedKey] = str
                env["POPCLIP_OPTION_" + normalizedKey] = str
            }
        }
        return env
    }

    private func substituteScriptPlaceholders(_ script: String, context: SelectionContext) -> String {
        guard script.contains("{") else { return script }
        var output = script
        output = output.replacingOccurrences(of: "{bobclip text}", with: context.text, options: .caseInsensitive)
        output = output.replacingOccurrences(of: "{bobclip html}", with: context.html ?? "", options: .caseInsensitive)
        output = output.replacingOccurrences(of: "{popclip text}", with: context.text, options: .caseInsensitive)
        output = output.replacingOccurrences(of: "{popclip html}", with: context.html ?? "", options: .caseInsensitive)
        return output
    }

    private func substituteAppleScriptPlaceholders(_ script: String, context: SelectionContext) -> String {
        guard script.contains("{") else { return script }
        let escapedText = context.text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        var output = script.replacingOccurrences(of: "{bobclip text}", with: escapedText, options: .caseInsensitive)
        output = output.replacingOccurrences(of: "{popclip text}", with: escapedText, options: .caseInsensitive)
        return output
    }
}
