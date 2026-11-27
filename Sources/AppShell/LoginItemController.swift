import BobClipCore
import Foundation
import ServiceManagement

/// Manages launch-at-login registration via `SMAppService.mainApp`,
/// gracefully handling unsigned or non-bundled execution environments.
@MainActor
public final class LoginItemController {
    private let defaultsStore: DefaultsStore
    private let logger: DebugConsoleLogger

    public init(
        defaultsStore: DefaultsStore = .shared,
        logger: DebugConsoleLogger = .shared
    ) {
        self.defaultsStore = defaultsStore
        self.logger = logger
    }

    public var currentStatus: SMAppService.Status {
        SMAppService.mainApp.status
    }

    public var isRegistered: Bool {
        currentStatus == .enabled
    }

    @discardableResult
    public func register() -> Bool {
        defaultsStore.launchAtLogin = true
        do {
            try SMAppService.mainApp.register()
            return true
        } catch {
            logger.log(
                level: .warning,
                category: "LoginItem",
                message: "Could not register login item (expected in unsigned/CLI builds): \(error.localizedDescription)"
            )
            return false
        }
    }

    @discardableResult
    public func unregister() -> Bool {
        defaultsStore.launchAtLogin = false
        do {
            try SMAppService.mainApp.unregister()
            return true
        } catch {
            logger.log(
                level: .warning,
                category: "LoginItem",
                message: "Could not unregister login item: \(error.localizedDescription)"
            )
            return false
        }
    }

    @discardableResult
    public func sync(enabled: Bool) -> Bool {
        enabled ? register() : unregister()
    }
}
