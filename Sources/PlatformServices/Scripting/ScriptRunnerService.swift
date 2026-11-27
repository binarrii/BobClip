import BobClipCore
import Foundation
import os

/// In-process-process-isolated AppleScript fallback runner executing scripts via `/usr/bin/osascript`
/// so timeouts and cancellations terminate cleanly without corrupting host HIToolbox/CFRunLoop state.
public final class InProcessAppleScriptRunner: @unchecked Sendable {
    private let cache = NSCache<NSString, NSURL>()
    private let cacheLock = NSLock()
    private let osascriptPath: String
    private let osacompilePath: String
    private let cacheDirectory: URL
    private let processQueue = DispatchQueue(
        label: "com.bobclip.platform.applescript-process",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public init(
        cacheLimit: Int = 64,
        osascriptPath: String = "/usr/bin/osascript",
        osacompilePath: String = "/usr/bin/osacompile"
    ) {
        self.osascriptPath = osascriptPath
        self.osacompilePath = osacompilePath
        self.cacheDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-applescript-cache-\(UUID().uuidString)", isDirectory: true)
        cache.countLimit = max(1, cacheLimit)
    }

    deinit {
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    public func executeSource(
        _ source: String,
        arguments: [String] = [],
        timeout: TimeInterval = 15.0
    ) async -> ScriptRunResult {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-as-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            return ScriptRunResult(
                exitCode: 1,
                standardOutput: "",
                standardError: "Failed to prepare AppleScript workspace: \(error.localizedDescription)"
            )
        }
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scriptURL = tempDir.appendingPathComponent("script.applescript")
        do {
            try Data(source.utf8).write(to: scriptURL)
        } catch {
            return ScriptRunResult(
                exitCode: 1,
                standardOutput: "",
                standardError: "Failed to write AppleScript source: \(error.localizedDescription)"
            )
        }

        let result = await runOSAScriptProcess(
            arguments: [scriptURL.path] + arguments,
            timeout: timeout
        )
        return Self.normalizeAppleScriptOutput(result)
    }

    public func executeCompiledFile(
        atPath path: String,
        arguments: [String] = [],
        timeout: TimeInterval = 15.0
    ) async -> ScriptRunResult {
        guard FileManager.default.fileExists(atPath: path) else {
            return ScriptRunResult(
                exitCode: 1,
                standardOutput: "",
                standardError: "Compiled AppleScript file does not exist at \(path)."
            )
        }
        let result = await runOSAScriptProcess(
            arguments: [path] + arguments,
            timeout: timeout
        )
        return Self.normalizeAppleScriptOutput(result)
    }

    public func executeHandler(
        _ handlerName: String,
        inSource source: String,
        arguments: [String] = [],
        timeout: TimeInterval = 15.0
    ) async -> ScriptRunResult {
        if handlerName.caseInsensitiveCompare("run") == .orderedSame {
            return await executeSource(source, arguments: arguments, timeout: timeout)
        }

        guard Self.isValidHandlerIdentifier(handlerName) else {
            return ScriptRunResult(
                exitCode: 1,
                standardOutput: "",
                standardError: "Invalid AppleScript handler identifier '\(handlerName)'."
            )
        }

        let wrappedSource = Self.wrapHandlerSource(
            handlerName: handlerName,
            source: source,
            argumentCount: arguments.count
        )
        return await executeSource(wrappedSource, arguments: arguments, timeout: timeout)
    }

    public func clearCache() {
        cacheLock.lock()
        cache.removeAllObjects()
        cacheLock.unlock()
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    private func runOSAScriptProcess(
        arguments: [String],
        timeout: TimeInterval
    ) async -> ScriptRunResult {
        do {
            return try await SubprocessRunner.run(
                executablePath: osascriptPath,
                arguments: arguments,
                environment: ProcessInfo.processInfo.environment,
                standardInput: nil,
                workingDirectory: nil,
                timeout: timeout,
                queue: processQueue
            )
        } catch {
            return ScriptRunResult(
                exitCode: 1,
                standardOutput: "",
                standardError: error.localizedDescription
            )
        }
    }

    private static func normalizeAppleScriptOutput(_ result: ScriptRunResult) -> ScriptRunResult {
        guard result.succeeded else { return result }
        var output = result.standardOutput
        if output.hasSuffix("\r\n") {
            output.removeLast(2)
        } else if output.hasSuffix("\n") {
            output.removeLast()
        }
        if output == "missing value" {
            output = ""
        }
        var updated = result
        updated.standardOutput = output
        return updated
    }

    private static func isValidHandlerIdentifier(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter || first == "_" else {
            return false
        }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private static func wrapHandlerSource(
        handlerName: String,
        source: String,
        argumentCount: Int
    ) -> String {
        let lines = source.components(separatedBy: .newlines)
        var preambleLines: [String] = []
        var bodyLines: [String] = []
        var inPreamble = true

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces).lowercased()
            if inPreamble && (trimmed.isEmpty || trimmed.hasPrefix("use ")) {
                preambleLines.append(line)
            } else {
                inPreamble = false
                bodyLines.append(line)
            }
        }

        let argExprs = (1...max(1, argumentCount)).prefix(argumentCount).map { "item \($0) of argv" }
        let callArgs = argExprs.joined(separator: ", ")
        let preamble = preambleLines.isEmpty ? "" : preambleLines.joined(separator: "\n") + "\n"
        let body = bodyLines.joined(separator: "\n")

        return """
        \(preamble)script __bobclipTarget
        \(body)
        end script
        on run argv
            tell __bobclipTarget to return \(handlerName)(\(callArgs))
        end run
        """
    }
}

private final class UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) {
        self.value = value
    }
}

/// Shared deadlock-free subprocess execution with timeout & task cancellation support.
private enum SubprocessRunner {
    static func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String],
        standardInput: Data?,
        workingDirectory: URL?,
        timeout: TimeInterval,
        queue: DispatchQueue
    ) async throws -> ScriptRunResult {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw ScriptRunnerError.invalidExecutable(executablePath)
        }

        let processBox = UncheckedSendableBox(Process())
        let process = processBox.value
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = environment
        if let workingDirectory {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: workingDirectory.path, isDirectory: &isDir) {
                process.currentDirectoryURL = isDir.boolValue
                    ? workingDirectory
                    : workingDirectory.deletingLastPathComponent()
            }
        }

        let stdoutPipe = UncheckedSendableBox(Pipe())
        let stderrPipe = UncheckedSendableBox(Pipe())
        process.standardOutput = stdoutPipe.value
        process.standardError = stderrPipe.value

        let stdinPipe: UncheckedSendableBox<Pipe>?
        if standardInput != nil {
            let pipe = Pipe()
            process.standardInput = pipe
            stdinPipe = UncheckedSendableBox(pipe)
        } else {
            process.standardInput = FileHandle.nullDevice
            stdinPipe = nil
        }

        let effectiveTimeout = max(0.05, timeout)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let stdoutData = OSAllocatedUnfairLock(initialState: Data())
                let stderrData = OSAllocatedUnfairLock(initialState: Data())
                let resolved = OSAllocatedUnfairLock(initialState: false)
                let timedOutFlag = OSAllocatedUnfairLock(initialState: false)

                let ioGroup = DispatchGroup()

                ioGroup.enter()
                stdoutPipe.value.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        ioGroup.leave()
                    } else {
                        stdoutData.withLock { $0.append(chunk) }
                    }
                }

                ioGroup.enter()
                stderrPipe.value.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        ioGroup.leave()
                    } else {
                        stderrData.withLock { $0.append(chunk) }
                    }
                }

                ioGroup.enter()
                process.terminationHandler = { _ in
                    ioGroup.leave()
                }

                let finish: @Sendable (Result<ScriptRunResult, Error>) -> Void = { result in
                    stdoutPipe.value.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.value.fileHandleForReading.readabilityHandler = nil
                    let shouldResume = resolved.withLock { done -> Bool in
                        guard !done else { return false }
                        done = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(with: result)
                    }
                }

                let timeoutWork = UncheckedSendableBox(DispatchWorkItem {
                    timedOutFlag.withLock { $0 = true }
                    if processBox.value.isRunning {
                        processBox.value.terminate()
                        let pid = processBox.value.processIdentifier
                        if pid > 0 {
                            queue.asyncAfter(deadline: .now() + 0.15) {
                                if processBox.value.isRunning {
                                    kill(pid, SIGKILL)
                                }
                            }
                        }
                    }
                    let out = String(data: stdoutData.withLock { $0 }, encoding: .utf8) ?? ""
                    let err = String(data: stderrData.withLock { $0 }, encoding: .utf8) ?? ""
                    finish(.success(ScriptRunResult(
                        exitCode: -1,
                        standardOutput: out,
                        standardError: err.isEmpty ? "Process timed out after \(effectiveTimeout)s." : err,
                        timedOut: true
                    )))
                })

                do {
                    try process.run()
                } catch {
                    timeoutWork.value.cancel()
                    stdoutPipe.value.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.value.fileHandleForReading.readabilityHandler = nil
                    finish(.failure(ScriptRunnerError.processLaunchFailed(error.localizedDescription)))
                    return
                }

                if let stdinPipe, let inputData = standardInput {
                    queue.async {
                        if !inputData.isEmpty {
                            stdinPipe.value.fileHandleForWriting.write(inputData)
                        }
                        try? stdinPipe.value.fileHandleForWriting.close()
                    }
                }

                queue.asyncAfter(deadline: .now() + effectiveTimeout, execute: timeoutWork.value)

                ioGroup.notify(queue: queue) {
                    timeoutWork.value.cancel()
                    let didTimeout = timedOutFlag.withLock { $0 }
                    let out = String(data: stdoutData.withLock { $0 }, encoding: .utf8) ?? ""
                    let err = String(data: stderrData.withLock { $0 }, encoding: .utf8) ?? ""
                    if didTimeout {
                        finish(.success(ScriptRunResult(
                            exitCode: -1,
                            standardOutput: out,
                            standardError: err,
                            timedOut: true
                        )))
                    } else {
                        finish(.success(ScriptRunResult(
                            exitCode: processBox.value.terminationStatus,
                            standardOutput: out,
                            standardError: err,
                            timedOut: false
                        )))
                    }
                }
            }
        } onCancel: {
            if processBox.value.isRunning {
                processBox.value.terminate()
            }
        }
    }
}

/// Errors thrown by `ScriptRunnerService`.
public enum ScriptRunnerError: Error, Sendable, Equatable {
    case invalidExecutable(String)
    case processLaunchFailed(String)
}

/// Executes AppleScripts (via `BobClipScriptRunner.xpc` with safe subprocess fallback),
/// shell scripts (`login`, `nonlogin`, `none`), and Apple Shortcuts.
public final class ScriptRunnerService: ScriptRunning, Sendable {
    private let defaults: DefaultsStore
    private let inProcessAppleScript: InProcessAppleScriptRunner
    private let xpcServiceAvailable: @Sendable () -> Bool
    private let shortcutsExecutablePath: String
    private let processQueue = DispatchQueue(
        label: "com.bobclip.platform.process-runner",
        qos: .userInitiated,
        attributes: .concurrent
    )

    public init(
        defaults: DefaultsStore = .shared,
        inProcessAppleScript: InProcessAppleScriptRunner = InProcessAppleScriptRunner(),
        shortcutsExecutablePath: String = "/usr/bin/shortcuts",
        xpcServiceAvailable: (@Sendable () -> Bool)? = nil
    ) {
        self.defaults = defaults
        self.inProcessAppleScript = inProcessAppleScript
        self.shortcutsExecutablePath = shortcutsExecutablePath
        self.xpcServiceAvailable = xpcServiceAvailable ?? { Self.isEmbeddedXPCBundlePresent() }
    }

    public static func isEmbeddedXPCBundlePresent(bundle: Bundle = .main) -> Bool {
        let xpcURL = bundle.bundleURL
            .appendingPathComponent("Contents/XPCServices/BobClipScriptRunner.xpc", isDirectory: true)
        return FileManager.default.fileExists(atPath: xpcURL.path)
    }

    // MARK: - AppleScript

    public func runAppleScript(
        source: String,
        arguments: [String] = [],
        timeout: TimeInterval = 15.0
    ) async throws -> ScriptRunResult {
        try Task.checkCancellation()
        if defaults.useXPCScriptRunner && xpcServiceAvailable() {
            if let xpcResult = await runAppleScriptViaXPC(
                source: source,
                arguments: arguments,
                timeout: timeout
            ) {
                return xpcResult
            }
        }
        return await inProcessAppleScript.executeSource(
            source,
            arguments: arguments,
            timeout: timeout
        )
    }

    public func runCompiledAppleScript(
        at url: URL,
        arguments: [String] = [],
        timeout: TimeInterval = 15.0
    ) async throws -> ScriptRunResult {
        try Task.checkCancellation()
        if defaults.useXPCScriptRunner && xpcServiceAvailable() {
            if let xpcResult = await runCompiledAppleScriptViaXPC(
                path: url.path,
                arguments: arguments,
                timeout: timeout
            ) {
                return xpcResult
            }
        }
        return await inProcessAppleScript.executeCompiledFile(
            atPath: url.path,
            arguments: arguments,
            timeout: timeout
        )
    }

    public func runAppleScriptHandler(
        _ handlerName: String,
        inSource source: String,
        arguments: [String] = [],
        timeout: TimeInterval = 15.0
    ) async throws -> ScriptRunResult {
        try Task.checkCancellation()
        if defaults.useXPCScriptRunner && xpcServiceAvailable() {
            if let xpcResult = await runAppleScriptHandlerViaXPC(
                handlerName: handlerName,
                source: source,
                arguments: arguments,
                timeout: timeout
            ) {
                return xpcResult
            }
        }
        return await inProcessAppleScript.executeHandler(
            handlerName,
            inSource: source,
            arguments: arguments,
            timeout: timeout
        )
    }

    private func runAppleScriptViaXPC(
        source: String,
        arguments: [String],
        timeout: TimeInterval
    ) async -> ScriptRunResult? {
        await invokeXPC(timeout: timeout) { proxy, reply in
            proxy.executeSource(source, arguments: arguments, timeout: timeout, reply: reply)
        }
    }

    private func runCompiledAppleScriptViaXPC(
        path: String,
        arguments: [String],
        timeout: TimeInterval
    ) async -> ScriptRunResult? {
        await invokeXPC(timeout: timeout) { proxy, reply in
            proxy.executeCompiledFile(atPath: path, arguments: arguments, timeout: timeout, reply: reply)
        }
    }

    private func runAppleScriptHandlerViaXPC(
        handlerName: String,
        source: String,
        arguments: [String],
        timeout: TimeInterval
    ) async -> ScriptRunResult? {
        await invokeXPC(timeout: timeout) { proxy, reply in
            proxy.executeHandler(handlerName, inSource: source, arguments: arguments, timeout: timeout, reply: reply)
        }
    }

    private func invokeXPC(
        timeout: TimeInterval,
        call: @escaping @Sendable (
            BobClipScriptRunnerXPCProtocol,
            @escaping @Sendable (Int32, String, String, Bool) -> Void
        ) -> Void
    ) async -> ScriptRunResult? {
        await withCheckedContinuation { continuation in
            let connectionBox = UncheckedSendableBox(NSXPCConnection(serviceName: AppInfo.scriptRunnerServiceName))
            connectionBox.value.remoteObjectInterface = NSXPCInterface(with: BobClipScriptRunnerXPCProtocol.self)

            let resolved = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (ScriptRunResult?) -> Void = { result in
                let shouldResume = resolved.withLock { done -> Bool in
                    guard !done else { return false }
                    done = true
                    return true
                }
                if shouldResume {
                    connectionBox.value.invalidate()
                    continuation.resume(returning: result)
                }
            }

            connectionBox.value.invalidationHandler = {
                finish(nil)
            }
            connectionBox.value.interruptionHandler = {
                finish(nil)
            }
            connectionBox.value.resume()

            guard let proxy = connectionBox.value.remoteObjectProxyWithErrorHandler({ _ in
                finish(nil)
            }) as? BobClipScriptRunnerXPCProtocol else {
                finish(nil)
                return
            }

            let guardTimer = UncheckedSendableBox(DispatchWorkItem {
                finish(ScriptRunResult(
                    exitCode: -1,
                    standardOutput: "",
                    standardError: "XPC script execution timed out after \(timeout)s.",
                    timedOut: true
                ))
            })
            processQueue.asyncAfter(deadline: .now() + max(0.1, timeout + 0.5), execute: guardTimer.value)

            call(proxy) { exitCode, stdout, stderr, timedOut in
                guardTimer.value.cancel()
                finish(ScriptRunResult(
                    exitCode: exitCode,
                    standardOutput: stdout,
                    standardError: stderr,
                    timedOut: timedOut
                ))
            }
        }
    }

    // MARK: - Shell Scripts

    public func runShellScript(
        script: String,
        interpreter: String? = nil,
        shellMode: ShellMode = .login,
        environment: [String: String] = [:],
        standardInput: String? = nil,
        workingDirectory: URL? = nil,
        timeout: TimeInterval = 15.0
    ) async throws -> ScriptRunResult {
        try Task.checkCancellation()

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-script-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scriptFileURL = tempDir.appendingPathComponent("run.sh")
        try Data(script.utf8).write(to: scriptFileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptFileURL.path)

        let invocation = buildShellInvocation(
            script: script,
            scriptFileURL: scriptFileURL,
            interpreter: interpreter,
            shellMode: shellMode
        )

        var mergedEnv = ProcessInfo.processInfo.environment
        if mergedEnv["PATH"]?.isEmpty != false {
            mergedEnv["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        }
        for (key, value) in environment {
            mergedEnv[key] = value
        }

        return try await SubprocessRunner.run(
            executablePath: invocation.executable,
            arguments: invocation.arguments,
            environment: mergedEnv,
            standardInput: standardInput.map { Data($0.utf8) },
            workingDirectory: workingDirectory,
            timeout: timeout,
            queue: processQueue
        )
    }

    private func buildShellInvocation(
        script: String,
        scriptFileURL: URL,
        interpreter: String?,
        shellMode: ShellMode
    ) -> (executable: String, arguments: [String]) {
        let userShell = resolveUserShell()
        let trimmedInterpreter = interpreter?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let interp = trimmedInterpreter, !interp.isEmpty {
            let parts = parseInterpreterParts(interp)
            let binary = parts[0]
            let extraArgs = Array(parts.dropFirst())
            let isShellBinary = isShellPath(binary)

            switch shellMode {
            case .login:
                if isShellBinary {
                    return (binary, extraArgs + ["-l", scriptFileURL.path])
                }
                return (
                    userShell,
                    ["-l", "-c", "exec \"$@\"", "_", binary] + extraArgs + [scriptFileURL.path]
                )
            case .nonlogin, .none:
                return (binary, extraArgs + [scriptFileURL.path])
            }
        }

        let hasShebang = script.hasPrefix("#!")
        switch shellMode {
        case .login:
            if hasShebang {
                return (userShell, ["-l", "-c", "exec \"$1\"", "_", scriptFileURL.path])
            }
            return (userShell, ["-l", scriptFileURL.path])
        case .nonlogin:
            if hasShebang {
                return (scriptFileURL.path, [])
            }
            return (userShell, [scriptFileURL.path])
        case .none:
            if hasShebang {
                return (scriptFileURL.path, [])
            }
            return ("/bin/sh", [scriptFileURL.path])
        }
    }

    private func resolveUserShell() -> String {
        if let envShell = ProcessInfo.processInfo.environment["SHELL"],
           !envShell.isEmpty,
           isShellPath(envShell),
           FileManager.default.isExecutableFile(atPath: envShell) {
            return envShell
        }
        if FileManager.default.isExecutableFile(atPath: "/bin/zsh") {
            return "/bin/zsh"
        }
        return "/bin/sh"
    }

    private func parseInterpreterParts(_ interpreter: String) -> [String] {
        if FileManager.default.isExecutableFile(atPath: interpreter) {
            return [interpreter]
        }
        let split = interpreter.split(whereSeparator: \.isWhitespace).map(String.init)
        return split.isEmpty ? ["/bin/sh"] : split
    }

    private func isShellPath(_ path: String) -> Bool {
        let name = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        return name == "sh" || name == "bash" || name == "zsh" || name == "dash" || name == "ksh"
    }

    // MARK: - Shortcuts

    public func runShortcut(
        name: String,
        inputText: String? = nil,
        timeout: TimeInterval = 30.0
    ) async throws -> ScriptRunResult {
        try Task.checkCancellation()

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bobclip-shortcut-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var arguments = ["run", name]
        if let inputText {
            let inputURL = tempDir.appendingPathComponent("input.txt")
            try Data(inputText.utf8).write(to: inputURL)
            arguments.append(contentsOf: ["--input-path", inputURL.path])
        }

        let outputURL = tempDir.appendingPathComponent("output.txt")
        arguments.append(contentsOf: ["--output-path", outputURL.path, "--output-type", "public.utf8-plain-text"])

        var result = try await SubprocessRunner.run(
            executablePath: shortcutsExecutablePath,
            arguments: arguments,
            environment: ProcessInfo.processInfo.environment,
            standardInput: nil,
            workingDirectory: nil,
            timeout: timeout,
            queue: processQueue
        )

        if result.succeeded,
           FileManager.default.fileExists(atPath: outputURL.path),
           let outputData = try? Data(contentsOf: outputURL),
           let fileOutput = String(data: outputData, encoding: .utf8),
           !fileOutput.isEmpty {
            result.standardOutput = fileOutput
        }
        return result
    }
}
