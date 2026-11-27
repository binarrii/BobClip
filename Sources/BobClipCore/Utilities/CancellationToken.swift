import Foundation
import os

/// Thread-safe cooperative cancellation token with callback registration and child propagation.
public final class CancellationToken: Sendable {
    private struct State {
        var isCancelled: Bool
        var handlers: [(id: UUID, handler: @Sendable () -> Void)] = []
    }

    private let cancellable: Bool
    private let state: OSAllocatedUnfairLock<State>

    /// A shared token that can never be cancelled.
    public static let neverCancelled = CancellationToken(cancellable: false)

    public init() {
        self.cancellable = true
        self.state = OSAllocatedUnfairLock(initialState: State(isCancelled: false))
    }

    private init(cancellable: Bool) {
        self.cancellable = cancellable
        self.state = OSAllocatedUnfairLock(initialState: State(isCancelled: false))
    }

    /// Whether cancellation has been requested on this token.
    public var isCancelled: Bool {
        guard cancellable else { return false }
        return state.withLock { $0.isCancelled }
    }

    /// Marks the token as cancelled and invokes all registered cancellation handlers once.
    public func cancel() {
        guard cancellable else { return }
        let handlersToInvoke: [@Sendable () -> Void] = state.withLock { state in
            guard !state.isCancelled else { return [] }
            state.isCancelled = true
            let handlers = state.handlers.map(\.handler)
            state.handlers.removeAll(keepingCapacity: false)
            return handlers
        }
        for handler in handlersToInvoke {
            handler()
        }
    }

    /// Throws `CancellationError` if the token has been cancelled.
    public func throwIfCancelled() throws {
        if isCancelled {
            throw CancellationError()
        }
    }

    /// Registers a callback invoked when the token is cancelled, or immediately if already cancelled.
    @discardableResult
    public func onCancel(_ handler: @Sendable @escaping () -> Void) -> UUID {
        let id = UUID()
        guard cancellable else { return id }
        let shouldInvokeImmediately = state.withLock { state -> Bool in
            if state.isCancelled {
                return true
            }
            state.handlers.append((id: id, handler: handler))
            return false
        }
        if shouldInvokeImmediately {
            handler()
        }
        return id
    }

    /// Unregisters a previously registered cancellation callback.
    public func removeHandler(_ id: UUID) {
        guard cancellable else { return }
        state.withLock { state in
            state.handlers.removeAll { $0.id == id }
        }
    }

    /// Creates a child token that automatically cancels when this parent token is cancelled.
    /// Cancelling the child does not cancel the parent.
    public func makeChild() -> CancellationToken {
        let child = CancellationToken()
        if cancellable {
            onCancel { [weak child] in
                child?.cancel()
            }
        }
        return child
    }
}
