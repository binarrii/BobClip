import BobClipCore
import Foundation

/// Objective-C XPC interface exported by `BobClipScriptRunner.xpc`.
@objc public protocol BobClipScriptRunnerXPCProtocol {
    func ping(reply: @escaping @Sendable (String) -> Void)

    func executeSource(
        _ source: String,
        arguments: [String],
        timeout: Double,
        reply: @escaping @Sendable (Int32, String, String, Bool) -> Void
    )

    func executeCompiledFile(
        atPath path: String,
        arguments: [String],
        timeout: Double,
        reply: @escaping @Sendable (Int32, String, String, Bool) -> Void
    )

    func executeHandler(
        _ handlerName: String,
        inSource source: String,
        arguments: [String],
        timeout: Double,
        reply: @escaping @Sendable (Int32, String, String, Bool) -> Void
    )
}

private final class CachedAppleScriptBox: @unchecked Sendable {
    let script: NSAppleScript
    let lock = NSLock()

    init(script: NSAppleScript) {
        self.script = script
    }
}

/// Executes and caches compiled `NSAppleScript` instances inside the XPC service process.
private final class XPCAppleScriptExecutor: @unchecked Sendable {
    private let cache = NSCache<NSString, CachedAppleScriptBox>()
    private let cacheLock = NSLock()
    private let timeoutQueue = DispatchQueue(
        label: "com.bobclip.app.script-runner.timeout",
        qos: .userInitiated,
        attributes: .concurrent
    )

    init() {
        cache.countLimit = 64
    }

    func executeSource(
        _ source: String,
        arguments: [String],
        timeout: TimeInterval
    ) -> (exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        let cacheKey = "src:\(source)"
        return runWithTimeout(timeout: timeout) { [self] in
            let box = cachedOrCompiledScript(key: cacheKey) {
                NSAppleScript(source: source)
            }
            guard let box else {
                return (1, "", "Failed to initialize NSAppleScript from source.", false)
            }
            return executeBox(box, handlerName: nil, arguments: arguments, isRunHandler: !arguments.isEmpty)
        }
    }

    func executeCompiledFile(
        atPath path: String,
        arguments: [String],
        timeout: TimeInterval
    ) -> (exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        let fileURL = URL(fileURLWithPath: path)
        let modDate = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let cacheKey = "file:\(path):\(modDate)"

        return runWithTimeout(timeout: timeout) { [self] in
            var loadError: NSDictionary?
            let box = cachedOrCompiledScript(key: cacheKey) {
                NSAppleScript(contentsOf: fileURL, error: &loadError)
            }
            guard let box else {
                let message = (loadError?[NSAppleScript.errorMessage] as? String)
                    ?? "Failed to load compiled AppleScript at \(path)."
                return (1, "", message, false)
            }
            return executeBox(box, handlerName: nil, arguments: arguments, isRunHandler: !arguments.isEmpty)
        }
    }

    func executeHandler(
        _ handlerName: String,
        inSource source: String,
        arguments: [String],
        timeout: TimeInterval
    ) -> (exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        let cacheKey = "src:\(source)"
        return runWithTimeout(timeout: timeout) { [self] in
            let box = cachedOrCompiledScript(key: cacheKey) {
                NSAppleScript(source: source)
            }
            guard let box else {
                return (1, "", "Failed to initialize NSAppleScript from source.", false)
            }
            let isRun = handlerName.caseInsensitiveCompare("run") == .orderedSame
            return executeBox(box, handlerName: isRun ? nil : handlerName, arguments: arguments, isRunHandler: isRun && !arguments.isEmpty)
        }
    }

    private func cachedOrCompiledScript(
        key: String,
        factory: () -> NSAppleScript?
    ) -> CachedAppleScriptBox? {
        let nsKey = key as NSString
        cacheLock.lock()
        let existing = cache.object(forKey: nsKey)
        cacheLock.unlock()
        if let existing {
            return existing
        }
        guard let script = factory() else { return nil }
        var compileError: NSDictionary?
        _ = script.compileAndReturnError(&compileError)
        let box = CachedAppleScriptBox(script: script)
        cacheLock.lock()
        cache.setObject(box, forKey: nsKey)
        cacheLock.unlock()
        return box
    }

    private func executeBox(
        _ box: CachedAppleScriptBox,
        handlerName: String?,
        arguments: [String],
        isRunHandler: Bool
    ) -> (exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        // Avoid piling up blocked GCD threads if a prior invocation of the same script is still
        // stuck waiting on a macOS Automation consent prompt or unresponsive target app.
        guard box.lock.try() else {
            return (-1, "", "AppleScript invocation skipped because a previous execution is still pending.", true)
        }
        defer { box.lock.unlock() }

        var errorInfo: NSDictionary?
        let descriptor: NSAppleEventDescriptor?
        if isRunHandler {
            let event = Self.makeOpenApplicationRunEvent(arguments: arguments)
            descriptor = box.script.executeAppleEvent(event, error: &errorInfo)
        } else if let handlerName {
            let event = Self.makeSubroutineEvent(
                handlerName: handlerName,
                arguments: arguments
            )
            descriptor = box.script.executeAppleEvent(event, error: &errorInfo)
        } else {
            descriptor = box.script.executeAndReturnError(&errorInfo)
        }

        if let errorInfo {
            let message = (errorInfo[NSAppleScript.errorMessage] as? String)
                ?? (errorInfo[NSAppleScript.errorBriefMessage] as? String)
                ?? "AppleScript execution failed."
            let number = (errorInfo[NSAppleScript.errorNumber] as? Int32) ?? 1
            return (number == 0 ? 1 : number, "", message, false)
        }

        let output = Self.extractString(from: descriptor)
        return (0, output, "", false)
    }

    private func runWithTimeout(
        timeout: TimeInterval,
        work: @escaping @Sendable () -> (exitCode: Int32, stdout: String, stderr: String, timedOut: Bool)
    ) -> (exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        let effectiveTimeout = max(0.05, timeout)
        let semaphore = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            var value: (exitCode: Int32, stdout: String, stderr: String, timedOut: Bool)?
        }
        let resultBox = Box()

        // Execute on concurrent `timeoutQueue` (each cached NSAppleScript box has its own lock)
        // so one slow or Automation-blocked script cannot permanently wedge unrelated scripts.
        timeoutQueue.async {
            resultBox.value = work()
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + effectiveTimeout) == .timedOut {
            return (-1, "", "AppleScript execution timed out after \(effectiveTimeout)s.", true)
        }
        return resultBox.value ?? (1, "", "AppleScript execution produced no result.", false)
    }

    private static func makeOpenApplicationRunEvent(
        arguments: [String]
    ) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: AEEventClass(0x6165_7674), // 'aevt' kCoreEventClass
            eventID: AEEventID(0x6F61_7070),        // 'oapp' kAEOpenApplication
            targetDescriptor: NSAppleEventDescriptor.null(),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        let argList = NSAppleEventDescriptor.list()
        for (index, arg) in arguments.enumerated() {
            argList.insert(NSAppleEventDescriptor(string: arg), at: index + 1)
        }
        event.setParam(argList, forKeyword: AEKeyword(0x2D2D_2D2D)) // '----' keyDirectObject
        return event
    }

    private static func makeSubroutineEvent(
        handlerName: String,
        arguments: [String]
    ) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: AEEventClass(0x6173_6372), // 'ascr' kASAppleScriptSuite
            eventID: AEEventID(0x7073_6272),        // 'psbr' kASSubroutineEvent
            targetDescriptor: NSAppleEventDescriptor.null(),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )

        let nameDescriptor = NSAppleEventDescriptor(string: handlerName)
        event.setParam(nameDescriptor, forKeyword: AEKeyword(0x736E_616D)) // 'snam' keyASSubroutineName

        let argList = NSAppleEventDescriptor.list()
        for (index, arg) in arguments.enumerated() {
            argList.insert(NSAppleEventDescriptor(string: arg), at: index + 1)
        }
        event.setParam(argList, forKeyword: AEKeyword(0x2D2D_2D2D)) // '----' keyDirectObject
        return event
    }

    private static func extractString(from descriptor: NSAppleEventDescriptor?) -> String {
        guard let descriptor else { return "" }
        // 'msng' = missing value, 'null' = null descriptor
        if descriptor.descriptorType == 0x6D73_6E67 || descriptor.descriptorType == 0x6E75_6C6C {
            return ""
        }
        if let text = descriptor.stringValue {
            return text
        }
        if descriptor.descriptorType == 0x6C69_7374 && descriptor.numberOfItems > 0 {
            var parts: [String] = []
            for idx in 1...descriptor.numberOfItems {
                if let item = descriptor.atIndex(idx) {
                    parts.append(extractString(from: item))
                }
            }
            return parts.joined(separator: "\n")
        }
        return ""
    }
}

final class ScriptRunnerXPCService: NSObject, BobClipScriptRunnerXPCProtocol, Sendable {
    private let executor = XPCAppleScriptExecutor()

    func ping(reply: @escaping @Sendable (String) -> Void) {
        reply("pong:\(AppInfo.scriptRunnerServiceName)")
    }

    func executeSource(
        _ source: String,
        arguments: [String],
        timeout: Double,
        reply: @escaping @Sendable (Int32, String, String, Bool) -> Void
    ) {
        let result = executor.executeSource(source, arguments: arguments, timeout: timeout)
        reply(result.exitCode, result.stdout, result.stderr, result.timedOut)
    }

    func executeCompiledFile(
        atPath path: String,
        arguments: [String],
        timeout: Double,
        reply: @escaping @Sendable (Int32, String, String, Bool) -> Void
    ) {
        let result = executor.executeCompiledFile(atPath: path, arguments: arguments, timeout: timeout)
        reply(result.exitCode, result.stdout, result.stderr, result.timedOut)
    }

    func executeHandler(
        _ handlerName: String,
        inSource source: String,
        arguments: [String],
        timeout: Double,
        reply: @escaping @Sendable (Int32, String, String, Bool) -> Void
    ) {
        let result = executor.executeHandler(handlerName, inSource: source, arguments: arguments, timeout: timeout)
        reply(result.exitCode, result.stdout, result.stderr, result.timedOut)
    }
}

final class ScriptRunnerServiceDelegate: NSObject, NSXPCListenerDelegate, Sendable {
    private let exportedService = ScriptRunnerXPCService()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: BobClipScriptRunnerXPCProtocol.self)
        newConnection.exportedObject = exportedService
        newConnection.resume()
        return true
    }
}

@main
enum ScriptRunnerMain {
    private static let retainedDelegate = ScriptRunnerServiceDelegate()

    static func main() {
        let listener = NSXPCListener.service()
        listener.delegate = retainedDelegate
        withExtendedLifetime(retainedDelegate) {
            listener.resume()
        }
    }
}
