import BobClipCore
import Foundation

/// The 5 sequential stages of BobClip's trigger and selection policy pipeline.
public enum PolicyStage: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case preprobe
    case probe
    case discover
    case grab
    case suppress
}

/// Diagnostic outcome recorded for an individual stage in ``PolicyPipeline``.
public struct PolicyStageResult: Codable, Sendable, Equatable, Hashable {
    public var stage: PolicyStage
    public var passed: Bool
    public var reason: String?

    public init(stage: PolicyStage, passed: Bool, reason: String? = nil) {
        self.stage = stage
        self.passed = passed
        self.reason = reason
    }
}

/// Full 5-stage evaluation result returned by ``PolicyPipeline/evaluate(trigger:environment:axRole:)``.
public struct PolicyEvaluationResult: Sendable, Equatable, Hashable {
    public var decision: PolicyDecision
    public var manifest: AppPolicyManifest
    public var stages: [PolicyStageResult]

    public init(
        decision: PolicyDecision,
        manifest: AppPolicyManifest,
        stages: [PolicyStageResult]
    ) {
        self.decision = decision
        self.manifest = manifest
        self.stages = stages
    }
}

/// Immutable configuration snapshot consumed by ``PolicyPipeline``.
public struct PolicyConfiguration: Sendable, Equatable {
    public var isEnabled: Bool
    public var dragTriggerEnabled: Bool
    public var multiClickTriggerEnabled: Bool
    public var shiftClickTriggerEnabled: Bool
    public var holdTriggerEnabled: Bool
    public var addressBarTriggerEnabled: Bool
    public var requiredModifiers: ModifierFlags
    public var preferredGrabOrder: [GrabStrategy]
    public var appRuleMode: AppRuleMode
    public var appRules: [AppRule]
    public var websiteRules: [WebsiteRule]
    public var enableBrowserURLDetection: Bool

    public init(
        isEnabled: Bool = true,
        dragTriggerEnabled: Bool = true,
        multiClickTriggerEnabled: Bool = true,
        shiftClickTriggerEnabled: Bool = true,
        holdTriggerEnabled: Bool = true,
        addressBarTriggerEnabled: Bool = true,
        requiredModifiers: ModifierFlags = [],
        preferredGrabOrder: [GrabStrategy] = DefaultsStore.defaultGrabOrder,
        appRuleMode: AppRuleMode = .exclude,
        appRules: [AppRule] = [],
        websiteRules: [WebsiteRule] = [],
        enableBrowserURLDetection: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.dragTriggerEnabled = dragTriggerEnabled
        self.multiClickTriggerEnabled = multiClickTriggerEnabled
        self.shiftClickTriggerEnabled = shiftClickTriggerEnabled
        self.holdTriggerEnabled = holdTriggerEnabled
        self.addressBarTriggerEnabled = addressBarTriggerEnabled
        self.requiredModifiers = requiredModifiers
        self.preferredGrabOrder = preferredGrabOrder.isEmpty ? DefaultsStore.defaultGrabOrder : preferredGrabOrder
        self.appRuleMode = appRuleMode
        self.appRules = appRules
        self.websiteRules = websiteRules
        self.enableBrowserURLDetection = enableBrowserURLDetection
    }

    public init(defaults: DefaultsStore, appRules: [AppRule] = [], websiteRules: [WebsiteRule] = []) {
        self.init(
            isEnabled: defaults.isEnabled,
            dragTriggerEnabled: defaults.dragTriggerEnabled,
            multiClickTriggerEnabled: defaults.doubleClickTriggerEnabled,
            shiftClickTriggerEnabled: defaults.shiftClickTriggerEnabled,
            holdTriggerEnabled: defaults.holdTriggerEnabled,
            addressBarTriggerEnabled: defaults.addressBarTriggerEnabled,
            requiredModifiers: defaults.requiredModifiers,
            preferredGrabOrder: defaults.preferredGrabOrder,
            appRuleMode: defaults.appRuleMode,
            appRules: appRules,
            websiteRules: websiteRules,
            enableBrowserURLDetection: defaults.enableBrowserURLDetection
        )
    }
}

/// Asynchronous provider supplying current policy settings and persisted rules.
public typealias PolicyConfigurationProvider = @Sendable () async -> PolicyConfiguration

/// Evaluates trigger eligibility across the 5-stage pipeline (`preprobe -> probe -> discover -> grab -> suppress`)
/// and filters candidate actions against `SelectionContext` requirements.
public final class PolicyPipeline: PolicyEvaluating, Sendable {
    private let configurationProvider: PolicyConfigurationProvider
    private let cursorDetector: any CursorDetecting
    private let rulesEngine: RulesEngine

    public init(
        configurationProvider: @escaping PolicyConfigurationProvider = {
            PolicyConfiguration(defaults: .shared)
        },
        cursorDetector: any CursorDetecting = CursorDetector(),
        rulesEngine: RulesEngine = RulesEngine()
    ) {
        self.configurationProvider = configurationProvider
        self.cursorDetector = cursorDetector
        self.rulesEngine = rulesEngine
    }

    public convenience init(
        configuration: PolicyConfiguration,
        cursorDetector: any CursorDetecting = CursorDetector(),
        rulesEngine: RulesEngine = RulesEngine()
    ) {
        self.init(
            configurationProvider: { configuration },
            cursorDetector: cursorDetector,
            rulesEngine: rulesEngine
        )
    }

    // MARK: - PolicyEvaluating

    public func shouldTrigger(
        trigger: TriggerKind,
        environment: EnvironmentContext
    ) async -> PolicyDecision {
        await evaluate(trigger: trigger, environment: environment, axRole: nil).decision
    }

    /// Evaluates all 5 stages and returns both the `PolicyDecision` and stage-by-stage diagnostics.
    public func evaluate(
        trigger: TriggerKind,
        environment: EnvironmentContext,
        axRole: String? = nil
    ) async -> PolicyEvaluationResult {
        let config = await configurationProvider()
        var stages: [PolicyStageResult] = []
        let isSyntheticTrigger = Self.isSynthetic(trigger)

        // Stage 1: preprobe
        if !config.isEnabled && !isSyntheticTrigger {
            let reason = "BobClip is disabled"
            stages.append(PolicyStageResult(stage: .preprobe, passed: false, reason: reason))
            return fail(reason: reason, manifest: AppPolicyManifest(bundleIdentifier: environment.bundleIdentifier), stages: stages)
        }

        if !isTriggerEnabled(trigger, config: config) {
            let reason = "Trigger \(trigger.rawValue) is disabled"
            stages.append(PolicyStageResult(stage: .preprobe, passed: false, reason: reason))
            return fail(reason: reason, manifest: AppPolicyManifest(bundleIdentifier: environment.bundleIdentifier), stages: stages)
        }

        if !isSyntheticTrigger && !config.requiredModifiers.isEmpty
            && !environment.modifiers.contains(config.requiredModifiers) {
            let reason = "Required modifier flags are not pressed"
            stages.append(PolicyStageResult(stage: .preprobe, passed: false, reason: reason))
            return fail(reason: reason, manifest: AppPolicyManifest(bundleIdentifier: environment.bundleIdentifier), stages: stages)
        }

        if environment.isSecureField {
            let reason = "Secure text input field suppressed"
            stages.append(PolicyStageResult(stage: .preprobe, passed: false, reason: reason))
            return fail(reason: reason, manifest: AppPolicyManifest(bundleIdentifier: environment.bundleIdentifier), stages: stages)
        }

        if !isSyntheticTrigger && BuiltInPolicyCatalog.isIncompatibleApp(bundleIdentifier: environment.bundleIdentifier) {
            let reason = "Application \(environment.bundleIdentifier ?? "<unknown>") is in IncompatibleApps"
            stages.append(PolicyStageResult(stage: .preprobe, passed: false, reason: reason))
            return fail(reason: reason, manifest: AppPolicyManifest(bundleIdentifier: environment.bundleIdentifier, isIncompatibleApp: true), stages: stages)
        }

        let appRuleOutcome = rulesEngine.evaluateAppRules(
            bundleIdentifier: environment.bundleIdentifier,
            mode: config.appRuleMode,
            rules: config.appRules
        )
        if !isSyntheticTrigger && !appRuleOutcome.allowed {
            stages.append(PolicyStageResult(stage: .preprobe, passed: false, reason: appRuleOutcome.reason))
            return fail(reason: appRuleOutcome.reason, manifest: AppPolicyManifest(bundleIdentifier: environment.bundleIdentifier), stages: stages)
        }

        if !isSyntheticTrigger && config.enableBrowserURLDetection {
            let websiteOutcome = rulesEngine.evaluateWebsiteRules(
                url: environment.browserURL,
                rules: config.websiteRules
            )
            if !websiteOutcome.allowed {
                stages.append(PolicyStageResult(stage: .preprobe, passed: false, reason: websiteOutcome.reason))
                return fail(reason: websiteOutcome.reason, manifest: AppPolicyManifest(bundleIdentifier: environment.bundleIdentifier), stages: stages)
            }
        }
        stages.append(PolicyStageResult(stage: .preprobe, passed: true))

        // Stage 2: probe
        if !isSyntheticTrigger, let axRole, BuiltInPolicyCatalog.blockedAXRoles.contains(axRole) {
            let reason = "Blocked non-text AX role: \(axRole)"
            stages.append(PolicyStageResult(stage: .probe, passed: false, reason: reason))
            return fail(reason: reason, manifest: AppPolicyManifest(bundleIdentifier: environment.bundleIdentifier), stages: stages)
        }

        if trigger == .addressBar && !environment.isAddressBarFocused {
            let reason = "Address bar trigger requires focused address bar"
            stages.append(PolicyStageResult(stage: .probe, passed: false, reason: reason))
            return fail(reason: reason, manifest: AppPolicyManifest(bundleIdentifier: environment.bundleIdentifier), stages: stages)
        }

        if !cursorDetector.isSelectionCursorPermitted(
            environment.cursorCategory,
            initialCategory: environment.initialCursorCategory,
            trigger: trigger,
            bundleIdentifier: environment.bundleIdentifier
        ) {
            let initialDesc = environment.initialCursorCategory.map { " (initial=\($0.rawValue))" } ?? ""
            let reason = "Cursor category \(environment.cursorCategory.rawValue)\(initialDesc) does not permit \(trigger.rawValue) in \(environment.bundleIdentifier ?? "unknown app")"
            stages.append(PolicyStageResult(stage: .probe, passed: false, reason: reason))
            return fail(reason: reason, manifest: AppPolicyManifest(bundleIdentifier: environment.bundleIdentifier), stages: stages)
        }
        stages.append(PolicyStageResult(stage: .probe, passed: true))

        // Stage 3: discover
        let manifest = BuiltInPolicyCatalog.manifest(
            for: environment.bundleIdentifier,
            axRole: axRole
        )
        stages.append(PolicyStageResult(stage: .discover, passed: true))

        // Stage 4: grab
        let strategies: [GrabStrategy]
        if let userOverride = appRuleOutcome.grabStrategyOverride {
            strategies = [userOverride]
        } else if let builtInOverride = manifest.grabStrategyOverride {
            strategies = builtInOverride
        } else {
            strategies = config.preferredGrabOrder
        }
        stages.append(PolicyStageResult(stage: .grab, passed: true))

        // Stage 5: suppress
        if !isSyntheticTrigger && manifest.suppressWebAreaInBooks {
            let reason = "Suppressed AXWebArea selection trigger in Apple Books"
            stages.append(PolicyStageResult(stage: .suppress, passed: false, reason: reason))
            return fail(reason: reason, manifest: manifest, stages: stages)
        }

        stages.append(PolicyStageResult(stage: .suppress, passed: true))
        return PolicyEvaluationResult(
            decision: PolicyDecision(allowed: true, reason: nil, grabStrategies: strategies),
            manifest: manifest,
            stages: stages
        )
    }

    // MARK: - Action Filtering

    /// Filters candidate actions by all 14 `RequirementKeyword`s, negations, `option-*` predicates,
    /// `excludedApps`/`includedApps`, and `regularExpression` filters.
    public func filterActions(
        _ actions: [ActionDefinition],
        for context: SelectionContext,
        optionValuesByCanonical: [String: [String: OptionValueModel]] = [:]
    ) -> [ActionDefinition] {
        actions.filter { action in
            shouldShowAction(
                action,
                for: context,
                optionValuesByCanonical: optionValuesByCanonical
            )
        }
    }

    public func shouldShowAction(
        _ action: ActionDefinition,
        for context: SelectionContext,
        optionValuesByCanonical: [String: [String: OptionValueModel]] = [:]
    ) -> Bool {
        // 0. Unified selected-text rule: only built-in Paste may appear without visible selected text.
        if !context.hasVisibleText && action.extensionIdentifier != "app.bobclip.builtin.paste" {
            return false
        }

        // 1. Per-action app inclusion / exclusion lists
        let bundleId = context.environment.bundleIdentifier
        if !action.includedApps.isEmpty {
            guard let bundleId,
                  action.includedApps.contains(where: { rulesEngine.matchesBundleIdentifier(bundleId, pattern: $0) }) else {
                return false
            }
        }
        if !action.excludedApps.isEmpty, let bundleId {
            if action.excludedApps.contains(where: { rulesEngine.matchesBundleIdentifier(bundleId, pattern: $0) }) {
                return false
            }
        }

        // 2. Requirements & option predicates
        let optionValues = resolvedOptionValues(for: action, optionValuesByCanonical: optionValuesByCanonical)
        for requirement in action.requirements {
            if !requirement.isSatisfied(by: context, optionValues: optionValues) {
                return false
            }
        }

        // 3. Regular expression filter (guarded to bounded length to stay ReDoS-safe)
        if let pattern = action.regularExpression, !pattern.isEmpty {
            let boundedText = ContentIntelligence.boundedText(context.text)
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
                return false
            }
            let range = NSRange(location: 0, length: (boundedText as NSString).length)
            if regex.firstMatch(in: boundedText, options: [], range: range) == nil {
                return false
            }
        }

        return true
    }

    // MARK: - Helpers

    private func resolvedOptionValues(
        for action: ActionDefinition,
        optionValuesByCanonical: [String: [String: OptionValueModel]]
    ) -> [String: OptionValueModel] {
        var merged = optionValuesByCanonical[action.extensionIdentifier] ?? [:]
        if let actionSpecific = optionValuesByCanonical[action.id] {
            merged.merge(actionSpecific) { _, specific in specific }
        }
        return merged
    }

    private func isTriggerEnabled(_ trigger: TriggerKind, config: PolicyConfiguration) -> Bool {
        switch trigger {
        case .drag: return config.dragTriggerEnabled
        case .multiClick: return config.multiClickTriggerEnabled
        case .shiftClick: return config.shiftClickTriggerEnabled
        case .hold: return config.holdTriggerEnabled
        case .addressBar: return config.addressBarTriggerEnabled
        case .manual, .appleScript, .urlScheme: return true
        }
    }

    private static func isSynthetic(_ trigger: TriggerKind) -> Bool {
        switch trigger {
        case .manual, .appleScript, .urlScheme:
            return true
        case .drag, .multiClick, .shiftClick, .hold, .addressBar:
            return false
        }
    }

    private func fail(
        reason: String?,
        manifest: AppPolicyManifest,
        stages: [PolicyStageResult]
    ) -> PolicyEvaluationResult {
        PolicyEvaluationResult(
            decision: PolicyDecision(allowed: false, reason: reason, grabStrategies: []),
            manifest: manifest,
            stages: stages
        )
    }
}
