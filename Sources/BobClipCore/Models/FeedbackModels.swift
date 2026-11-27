import Foundation

/// Execution spinner indicator state shown on the popup action button or overlay.
public enum SpinnerState: Codable, Sendable, Equatable, Hashable {
    case idle
    case running(actionId: String, message: String?)
    case completed(actionId: String, success: Bool)
}

/// User-triggered action available inside a preview or result overlay.
public enum OverlayAction: Codable, Sendable, Equatable, Hashable {
    case copyToPasteboard(String)
    case pasteText(String)
    case openURL(URL)
    case dismiss
}

/// Visual feedback presented to the user during or after action execution.
public enum ExecutionFeedback: Codable, Sendable, Equatable, Hashable {
    case none
    case successTick(message: String?)
    case failureCross(message: String?)
    case inlineResult(text: String, title: String?, copyable: Bool)
    case previewResult(text: String, title: String?, actions: [OverlayAction])
    case statusText(String)
    case spinner(SpinnerState)
    case shakeError(reason: String?)
    case openPopup
}

/// Result returned by executing a single action.
public struct ActionExecutionResult: Codable, Sendable, Equatable, Hashable {
    public var succeeded: Bool
    public var outputText: String?
    public var feedback: ExecutionFeedback
    public var errorMessage: String?
    public var shouldDismissPopup: Bool
    public var shouldRestorePasteboard: Bool

    public init(
        succeeded: Bool,
        outputText: String? = nil,
        feedback: ExecutionFeedback = .none,
        errorMessage: String? = nil,
        shouldDismissPopup: Bool = true,
        shouldRestorePasteboard: Bool = true
    ) {
        self.succeeded = succeeded
        self.outputText = outputText
        self.feedback = feedback
        self.errorMessage = errorMessage
        self.shouldDismissPopup = shouldDismissPopup
        self.shouldRestorePasteboard = shouldRestorePasteboard
    }
}
