import BobClipCore
import Foundation

/// Objective-C XPC protocol matching the interface exported by `BobClipScriptRunner.xpc`.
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
