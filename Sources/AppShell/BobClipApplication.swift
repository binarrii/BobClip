import AppKit
import BobClipCore
import Foundation
import UISystem

/// `NSApplication` subclass registered as `NSPrincipalClass` in `Resources/Info.plist`,
/// exposing AppleScript KVC properties and commands defined in `Resources/BobClip.sdef`.
@objc(BobClipApplication)
@MainActor
public final class BobClipApplication: NSApplication {
    public var coordinator: AppCoordinator?

    /// Scriptable `enabled` property (`BobE`) backed by `DefaultsStore.shared.isEnabled`
    /// and synchronized with `AppCoordinator` when attached.
    @objc public var scriptingIsEnabled: Bool {
        get {
            coordinator?.isEnabled ?? DefaultsStore.shared.isEnabled
        }
        set {
            DefaultsStore.shared.isEnabled = newValue
            coordinator?.setEnabled(newValue)
        }
    }

    /// Invoked by AppleScript `appear` (`BobCperf`).
    public func performScriptingAppear(text: String?) {
        if let coordinator {
            Task { @MainActor in
                await coordinator.triggerAppear(overrideText: text)
            }
        }
    }

    /// Invoked by AppleScript `show settings` (`BobCsett`).
    /// Returns `false` when `pane` is non-nil and does not match `"General"`, `"Actions"`, `"App"`, or `"About"`.
    @discardableResult
    public func performScriptingShowSettings(pane: String?) -> Bool {
        if let pane {
            guard SettingsPane(paneName: pane) != nil else {
                return false
            }
        }
        if let coordinator {
            coordinator.showSettings(pane: pane)
        } else {
            SettingsWindowController.shared.showSettings(pane: pane)
        }
        return true
    }

    /// Invoked by AppleScript `show icon picker` (`BobCicon`).
    public func performScriptingShowIconPicker() {
        if let coordinator {
            coordinator.showIconPicker()
        } else {
            IconPickerWindowController.shared.showIconPicker()
        }
    }
}

// MARK: - AppleScript Command Handlers (`BobClip.sdef`)

@objc(BobClipAppearCommand)
public final class BobClipAppearCommand: NSScriptCommand {
    public override func performDefaultImplementation() -> Any? {
        let text = evaluatedArguments?["text"] as? String
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                (NSApp as? BobClipApplication)?.performScriptingAppear(text: text)
            }
        } else {
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    (NSApp as? BobClipApplication)?.performScriptingAppear(text: text)
                }
            }
        }
        return nil
    }
}

@objc(BobClipShowSettingsCommand)
public final class BobClipShowSettingsCommand: NSScriptCommand {
    public override func performDefaultImplementation() -> Any? {
        let pane = evaluatedArguments?["pane"] as? String
        if let pane, SettingsPane(paneName: pane) == nil {
            scriptErrorNumber = NSArgumentsWrongScriptError
            scriptErrorString = "Invalid settings pane '\(pane)'. Expected General, Actions, or App."
            return nil
        }

        if Thread.isMainThread {
            MainActor.assumeIsolated {
                _ = (NSApp as? BobClipApplication)?.performScriptingShowSettings(pane: pane)
            }
        } else {
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    _ = (NSApp as? BobClipApplication)?.performScriptingShowSettings(pane: pane)
                }
            }
        }
        return nil
    }
}

@objc(BobClipShowIconPickerCommand)
public final class BobClipShowIconPickerCommand: NSScriptCommand {
    public override func performDefaultImplementation() -> Any? {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                (NSApp as? BobClipApplication)?.performScriptingShowIconPicker()
            }
        } else {
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    (NSApp as? BobClipApplication)?.performScriptingShowIconPicker()
                }
            }
        }
        return nil
    }
}
