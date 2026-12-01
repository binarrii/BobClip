import Foundation

/// Canonical `UserDefaults` keys for all BobClip user-facing and hidden settings.
public enum DefaultsKey: String, CaseIterable, Sendable {
    // Core behavior
    case isEnabled = "BobClipEnabled"
    case appLanguage = "BobClipAppLanguage"
    case launchAtLogin = "BobClipLaunchAtLogin"
    case showMenuBarIcon = "BobClipShowMenuBarIcon"
    case checkForUpdatesAutomatically = "BobClipCheckForUpdatesAutomatically"
    case automaticallyInstallUpdates = "BobClipAutomaticallyInstallUpdates"
    case skippedUpdateVersion = "BobClipSkippedUpdateVersion"
    case lastUpdateCheckTimestamp = "BobClipLastUpdateCheckTimestamp"
    case onboardingCompleted = "BobClipOnboardingCompleted"
    case activationDelay = "BobClipActivationDelay"
    case holdTriggerEnabled = "BobClipHoldTriggerEnabled"
    case holdTriggerDuration = "BobClipHoldTriggerDuration"
    case shiftClickTriggerEnabled = "BobClipShiftClickTriggerEnabled"
    case doubleClickTriggerEnabled = "BobClipDoubleClickTriggerEnabled"
    case dragTriggerEnabled = "BobClipDragTriggerEnabled"
    case addressBarTriggerEnabled = "BobClipAddressBarTriggerEnabled"
    case requiredModifiersRaw = "BobClipRequiredModifiers"

    // Popup appearance & layout
    case popupTheme = "BobClipPopupTheme"
    case popupPosition = "BobClipPopupPosition"
    case popupSize = "BobClipPopupSize"
    case presentationMode = "BobClipPresentationMode"
    case showActionLabels = "BobClipShowActionLabels"
    case maxActionsPerRow = "BobClipMaxActionsPerRow"
    case popupCornerRadius = "BobClipPopupCornerRadius"
    case popupAnimationDuration = "BobClipPopupAnimationDuration"

    // Selection & pasteboard
    case preferredGrabOrder = "BobClipPreferredGrabOrder"
    case restorePasteboardAfterAction = "BobClipRestorePasteboardAfterAction"
    case pasteboardRestoreDelay = "BobClipPasteboardRestoreDelay"
    case copyShortcutTimeout = "BobClipCopyShortcutTimeout"
    case maxSelectionTextLength = "BobClipMaxSelectionTextLength"
    case autoDismissTimeout = "BobClipAutoDismissTimeout"

    // Rules & sync
    case appRuleMode = "BobClipAppRuleMode"
    case enableBrowserURLDetection = "BobClipEnableBrowserURLDetection"
    case iCloudSyncEnabled = "BobClipICloudSyncEnabled"

    // Hidden & developer defaults
    case enableDebugConsole = "BobClipEnableDebugConsole"
    case debugShowPrivateData = "BobClipDebugShowPrivateData"
    case useOutOfProcessEventMonitor = "BobClipUseOutOfProcessEventMonitor"
    case useXPCScriptRunner = "BobClipUseXPCScriptRunner"
    case disableAnimations = "BobClipDisableAnimations"
    case allowUnsignedExtensions = "BobClipAllowUnsignedExtensions"
    case scriptExecutionTimeout = "BobClipScriptExecutionTimeout"
    case networkRequestTimeout = "BobClipNetworkRequestTimeout"
    case customExtensionsDirectoryPath = "BobClipCustomExtensionsDirectoryPath"
}

/// Thread-safe typed wrapper over `UserDefaults` for all BobClip application and hidden settings.
public final class DefaultsStore: @unchecked Sendable {
    public static let shared = DefaultsStore(defaults: .standard)

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Core Behavior

    public var isEnabled: Bool {
        get { bool(for: .isEnabled, default: true) }
        set { set(newValue, for: .isEnabled) }
    }

    public var appLanguage: AppLanguage {
        get { rawRepresentable(for: .appLanguage, default: .system) }
        set { set(newValue.rawValue, for: .appLanguage) }
    }

    public var launchAtLogin: Bool {
        get { bool(for: .launchAtLogin, default: false) }
        set { set(newValue, for: .launchAtLogin) }
    }

    public var showMenuBarIcon: Bool {
        get { bool(for: .showMenuBarIcon, default: true) }
        set { set(newValue, for: .showMenuBarIcon) }
    }

    public var checkForUpdatesAutomatically: Bool {
        get { bool(for: .checkForUpdatesAutomatically, default: true) }
        set { set(newValue, for: .checkForUpdatesAutomatically) }
    }

    public var automaticallyInstallUpdates: Bool {
        get { bool(for: .automaticallyInstallUpdates, default: false) }
        set { set(newValue, for: .automaticallyInstallUpdates) }
    }

    public var skippedUpdateVersion: String? {
        get {
            guard let raw = defaults.string(forKey: DefaultsKey.skippedUpdateVersion.rawValue) else {
                return nil
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                defaults.removeObject(forKey: DefaultsKey.skippedUpdateVersion.rawValue)
            } else {
                defaults.set(trimmed, forKey: DefaultsKey.skippedUpdateVersion.rawValue)
            }
        }
    }

    public var lastUpdateCheckTimestamp: TimeInterval {
        get { double(for: .lastUpdateCheckTimestamp, default: 0) }
        set { set(newValue, for: .lastUpdateCheckTimestamp) }
    }

    public var onboardingCompleted: Bool {
        get { bool(for: .onboardingCompleted, default: false) }
        set { set(newValue, for: .onboardingCompleted) }
    }

    public var activationDelay: TimeInterval {
        get { double(for: .activationDelay, default: 0.0) }
        set { set(newValue, for: .activationDelay) }
    }

    public var holdTriggerEnabled: Bool {
        get { bool(for: .holdTriggerEnabled, default: true) }
        set { set(newValue, for: .holdTriggerEnabled) }
    }

    public var holdTriggerDuration: TimeInterval {
        get { double(for: .holdTriggerDuration, default: 0.35) }
        set { set(newValue, for: .holdTriggerDuration) }
    }

    public var shiftClickTriggerEnabled: Bool {
        get { bool(for: .shiftClickTriggerEnabled, default: true) }
        set { set(newValue, for: .shiftClickTriggerEnabled) }
    }

    public var doubleClickTriggerEnabled: Bool {
        get { bool(for: .doubleClickTriggerEnabled, default: true) }
        set { set(newValue, for: .doubleClickTriggerEnabled) }
    }

    public var dragTriggerEnabled: Bool {
        get { bool(for: .dragTriggerEnabled, default: true) }
        set { set(newValue, for: .dragTriggerEnabled) }
    }

    public var addressBarTriggerEnabled: Bool {
        get { bool(for: .addressBarTriggerEnabled, default: true) }
        set { set(newValue, for: .addressBarTriggerEnabled) }
    }

    public var requiredModifiers: ModifierFlags {
        get {
            guard defaults.object(forKey: DefaultsKey.requiredModifiersRaw.rawValue) != nil else {
                return []
            }
            let raw = UInt(max(0, defaults.integer(forKey: DefaultsKey.requiredModifiersRaw.rawValue)))
            return ModifierFlags(rawValue: raw)
        }
        set {
            defaults.set(Int(newValue.rawValue), forKey: DefaultsKey.requiredModifiersRaw.rawValue)
        }
    }

    // MARK: - Popup Appearance & Layout

    public var popupTheme: PopupTheme {
        get { rawRepresentable(for: .popupTheme, default: .auto) }
        set { set(newValue.rawValue, for: .popupTheme) }
    }

    public var popupPosition: PopupPosition {
        get { rawRepresentable(for: .popupPosition, default: .above) }
        set { set(newValue.rawValue, for: .popupPosition) }
    }

    public var popupSize: PopupSize {
        get { rawRepresentable(for: .popupSize, default: .normal) }
        set { set(newValue.rawValue, for: .popupSize) }
    }

    public var presentationMode: PresentationMode {
        get { rawRepresentable(for: .presentationMode, default: .automatic) }
        set { set(newValue.rawValue, for: .presentationMode) }
    }

    public var showActionLabels: Bool {
        get { bool(for: .showActionLabels, default: false) }
        set { set(newValue, for: .showActionLabels) }
    }

    public var maxActionsPerRow: Int {
        get { integer(for: .maxActionsPerRow, default: 0) }
        set { set(newValue, for: .maxActionsPerRow) }
    }

    public var popupCornerRadius: Double {
        get { double(for: .popupCornerRadius, default: 10.0) }
        set { set(newValue, for: .popupCornerRadius) }
    }

    public var popupAnimationDuration: TimeInterval {
        get { double(for: .popupAnimationDuration, default: 0.14) }
        set { set(newValue, for: .popupAnimationDuration) }
    }

    // MARK: - Selection & Pasteboard

    public static let defaultGrabOrder: [GrabStrategy] = [
        .accessibility,
        .pasteboard,
        .keyboardCopy,
        .blindKeyboard
    ]

    public var preferredGrabOrder: [GrabStrategy] {
        get {
            guard let rawValues = defaults.stringArray(forKey: DefaultsKey.preferredGrabOrder.rawValue) else {
                return Self.defaultGrabOrder
            }
            let parsed = rawValues.compactMap(GrabStrategy.init(rawValue:))
            return parsed.isEmpty ? Self.defaultGrabOrder : parsed
        }
        set {
            defaults.set(newValue.map(\.rawValue), forKey: DefaultsKey.preferredGrabOrder.rawValue)
        }
    }

    public var restorePasteboardAfterAction: Bool {
        get { bool(for: .restorePasteboardAfterAction, default: true) }
        set { set(newValue, for: .restorePasteboardAfterAction) }
    }

    public var pasteboardRestoreDelay: TimeInterval {
        get { double(for: .pasteboardRestoreDelay, default: 0.25) }
        set { set(newValue, for: .pasteboardRestoreDelay) }
    }

    public var copyShortcutTimeout: TimeInterval {
        get { double(for: .copyShortcutTimeout, default: 0.4) }
        set { set(newValue, for: .copyShortcutTimeout) }
    }

    public var maxSelectionTextLength: Int {
        get { integer(for: .maxSelectionTextLength, default: 100_000) }
        set { set(newValue, for: .maxSelectionTextLength) }
    }

    public var autoDismissTimeout: TimeInterval {
        get { double(for: .autoDismissTimeout, default: 0.0) }
        set { set(newValue, for: .autoDismissTimeout) }
    }

    // MARK: - Rules & Sync

    public var appRuleMode: AppRuleMode {
        get { rawRepresentable(for: .appRuleMode, default: .exclude) }
        set { set(newValue.rawValue, for: .appRuleMode) }
    }

    public var enableBrowserURLDetection: Bool {
        get { bool(for: .enableBrowserURLDetection, default: true) }
        set { set(newValue, for: .enableBrowserURLDetection) }
    }

    public var iCloudSyncEnabled: Bool {
        get { bool(for: .iCloudSyncEnabled, default: false) }
        set { set(newValue, for: .iCloudSyncEnabled) }
    }

    // MARK: - Hidden & Developer Defaults

    public var enableDebugConsole: Bool {
        get { bool(for: .enableDebugConsole, default: false) }
        set { set(newValue, for: .enableDebugConsole) }
    }

    public var debugShowPrivateData: Bool {
        get { bool(for: .debugShowPrivateData, default: false) }
        set { set(newValue, for: .debugShowPrivateData) }
    }

    public var useOutOfProcessEventMonitor: Bool {
        get { bool(for: .useOutOfProcessEventMonitor, default: false) }
        set { set(newValue, for: .useOutOfProcessEventMonitor) }
    }

    public var useXPCScriptRunner: Bool {
        get { bool(for: .useXPCScriptRunner, default: true) }
        set { set(newValue, for: .useXPCScriptRunner) }
    }

    public var disableAnimations: Bool {
        get { bool(for: .disableAnimations, default: false) }
        set { set(newValue, for: .disableAnimations) }
    }

    public var allowUnsignedExtensions: Bool {
        get { bool(for: .allowUnsignedExtensions, default: true) }
        set { set(newValue, for: .allowUnsignedExtensions) }
    }

    public var scriptExecutionTimeout: TimeInterval {
        get { double(for: .scriptExecutionTimeout, default: 15.0) }
        set { set(newValue, for: .scriptExecutionTimeout) }
    }

    public var networkRequestTimeout: TimeInterval {
        get { double(for: .networkRequestTimeout, default: 20.0) }
        set { set(newValue, for: .networkRequestTimeout) }
    }

    public var customExtensionsDirectoryPath: String? {
        get { defaults.string(forKey: DefaultsKey.customExtensionsDirectoryPath.rawValue) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: DefaultsKey.customExtensionsDirectoryPath.rawValue)
            } else {
                defaults.removeObject(forKey: DefaultsKey.customExtensionsDirectoryPath.rawValue)
            }
        }
    }

    // MARK: - Management

    public func hasValue(for key: DefaultsKey) -> Bool {
        defaults.object(forKey: key.rawValue) != nil
    }

    public func removeValue(for key: DefaultsKey) {
        defaults.removeObject(forKey: key.rawValue)
    }

    public func resetAll() {
        for key in DefaultsKey.allCases {
            defaults.removeObject(forKey: key.rawValue)
        }
    }

    // MARK: - Helpers

    private func bool(for key: DefaultsKey, default defaultValue: Bool) -> Bool {
        guard defaults.object(forKey: key.rawValue) != nil else { return defaultValue }
        return defaults.bool(forKey: key.rawValue)
    }

    private func integer(for key: DefaultsKey, default defaultValue: Int) -> Int {
        guard defaults.object(forKey: key.rawValue) != nil else { return defaultValue }
        return defaults.integer(forKey: key.rawValue)
    }

    private func double(for key: DefaultsKey, default defaultValue: Double) -> Double {
        guard defaults.object(forKey: key.rawValue) != nil else { return defaultValue }
        return defaults.double(forKey: key.rawValue)
    }

    private func rawRepresentable<T: RawRepresentable>(for key: DefaultsKey, default defaultValue: T) -> T where T.RawValue == String {
        guard let raw = defaults.string(forKey: key.rawValue),
              let value = T(rawValue: raw) else {
            return defaultValue
        }
        return value
    }

    private func set(_ value: Any, for key: DefaultsKey) {
        defaults.set(value, forKey: key.rawValue)
    }
}
