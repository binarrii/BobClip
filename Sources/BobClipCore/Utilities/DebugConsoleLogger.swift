import Foundation
import os

/// Severity level for debug console log entries.
public enum DebugLogLevel: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case debug
    case info
    case warning
    case error
}

/// Structured log event emitted to BobClip's internal debug console.
public struct DebugLogEntry: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let level: DebugLogLevel
    public let category: String
    public let message: String
    public let privateDetail: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: DebugLogLevel = .info,
        category: String,
        message: String,
        privateDetail: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
        self.privateDetail = privateDetail
    }
}

/// Thread-safe ring-buffer logger with live `AsyncStream` streaming, pause control,
/// and automatic redaction of sensitive details unless `showPrivateData` is enabled.
public final class DebugConsoleLogger: Sendable {
    public static let redactedPlaceholder = "[REDACTED]"
    public static let shared = DebugConsoleLogger()

    private struct State {
        var capacity: Int
        var buffer: [DebugLogEntry] = []
        var isPaused: Bool
        var showPrivateData: Bool
        var continuations: [UUID: AsyncStream<DebugLogEntry>.Continuation] = [:]
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(
        capacity: Int = 500,
        isPaused: Bool = false,
        showPrivateData: Bool = false
    ) {
        let sanitizedCapacity = max(1, capacity)
        self.state = OSAllocatedUnfairLock(
            initialState: State(
                capacity: sanitizedCapacity,
                isPaused: isPaused,
                showPrivateData: showPrivateData
            )
        )
    }

    /// When `true`, incoming log entries are ignored until unpaused.
    public var isPaused: Bool {
        get { state.withLock { $0.isPaused } }
        set { state.withLock { $0.isPaused = newValue } }
    }

    /// When `false`, non-nil `privateDetail` payloads are replaced with `redactedPlaceholder`.
    public var showPrivateData: Bool {
        get { state.withLock { $0.showPrivateData } }
        set { state.withLock { $0.showPrivateData = newValue } }
    }

    /// Maximum number of entries retained in the ring buffer.
    public var capacity: Int {
        state.withLock { $0.capacity }
    }

    /// Appends a log entry to the ring buffer and broadcasts it to active stream subscribers.
    @discardableResult
    public func log(
        level: DebugLogLevel = .info,
        category: String,
        message: String,
        privateDetail: String? = nil
    ) -> DebugLogEntry? {
        let broadcast: (entry: DebugLogEntry, continuations: [AsyncStream<DebugLogEntry>.Continuation])? =
            state.withLock { state in
                guard !state.isPaused else { return nil }

                let sanitizedDetail: String?
                if let privateDetail {
                    sanitizedDetail = state.showPrivateData ? privateDetail : Self.redactedPlaceholder
                } else {
                    sanitizedDetail = nil
                }

                let entry = DebugLogEntry(
                    level: level,
                    category: category,
                    message: message,
                    privateDetail: sanitizedDetail
                )

                state.buffer.append(entry)
                if state.buffer.count > state.capacity {
                    let overflow = state.buffer.count - state.capacity
                    state.buffer.removeFirst(overflow)
                }

                return (entry, Array(state.continuations.values))
            }

        guard let broadcast else { return nil }
        for continuation in broadcast.continuations {
            continuation.yield(broadcast.entry)
        }
        return broadcast.entry
    }

    /// Returns a snapshot of currently buffered log entries in chronological order.
    public func entries() -> [DebugLogEntry] {
        state.withLock { $0.buffer }
    }

    /// Clears all buffered log entries.
    public func clear() {
        state.withLock { $0.buffer.removeAll(keepingCapacity: true) }
    }

    /// Creates an `AsyncStream` delivering newly logged entries (and optionally existing buffered entries).
    public func stream(replayBuffered: Bool = false) -> AsyncStream<DebugLogEntry> {
        let id = UUID()
        return AsyncStream { continuation in
            let buffered: [DebugLogEntry] = state.withLock { state in
                state.continuations[id] = continuation
                return replayBuffered ? state.buffer : []
            }
            for entry in buffered {
                continuation.yield(entry)
            }
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(id: id)
            }
        }
    }

    private func removeContinuation(id: UUID) {
        state.withLock { state in
            _ = state.continuations.removeValue(forKey: id)
        }
    }
}
