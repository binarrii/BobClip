import AppKit
import BobClipCore
import SwiftUI

/// Live view model subscribing to `DebugConsoleLogger` (local mode) or host IPC stream (remote mode) for real-time diagnostics.
@MainActor
public final class DebugConsoleViewModel: ObservableObject {
    @Published public var entries: [DebugLogEntry] = []
    @Published public var isPaused: Bool
    @Published public var showPrivateData: Bool
    @Published public var searchQuery: String = ""
    @Published public var selectedLevel: DebugLogLevel?

    public let isRemoteMode: Bool
    public let capacity: Int
    public var onRemoteCommand: (@MainActor @Sendable (DebugConsoleIPCCommand) -> Void)?

    private let logger: DebugConsoleLogger?
    private var streamTask: Task<Void, Never>?

    public init(
        logger: DebugConsoleLogger = .shared,
        isRemoteMode: Bool = false,
        capacity: Int? = nil,
        onRemoteCommand: (@MainActor @Sendable (DebugConsoleIPCCommand) -> Void)? = nil
    ) {
        self.logger = isRemoteMode ? nil : logger
        self.isRemoteMode = isRemoteMode
        self.capacity = max(1, capacity ?? logger.capacity)
        self.onRemoteCommand = onRemoteCommand
        if isRemoteMode {
            self.isPaused = false
            self.showPrivateData = false
            self.entries = []
        } else {
            self.isPaused = logger.isPaused
            self.showPrivateData = logger.showPrivateData
            self.entries = logger.entries()
            startStreaming()
        }
    }

    deinit {
        streamTask?.cancel()
    }

    public func applyRemoteSnapshot(
        entries: [DebugLogEntry],
        isPaused: Bool,
        showPrivateData: Bool
    ) {
        if entries.count > capacity {
            self.entries = Array(entries.suffix(capacity))
        } else {
            self.entries = entries
        }
        self.isPaused = isPaused
        self.showPrivateData = showPrivateData
    }

    public func appendRemoteEntry(_ entry: DebugLogEntry) {
        entries.append(entry)
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    public var filteredEntries: [DebugLogEntry] {
        entries.filter { entry in
            if let selectedLevel, entry.level != selectedLevel {
                return false
            }
            let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !query.isEmpty else { return true }
            if entry.category.lowercased().contains(query) || entry.message.lowercased().contains(query) {
                return true
            }
            if let detail = entry.privateDetail, detail.lowercased().contains(query) {
                return true
            }
            return false
        }
    }

    public func togglePause() {
        isPaused.toggle()
        if isRemoteMode {
            onRemoteCommand?(.setPaused(isPaused))
        } else {
            logger?.isPaused = isPaused
        }
    }

    public func togglePrivateData() {
        showPrivateData.toggle()
        if isRemoteMode {
            onRemoteCommand?(.setShowPrivateData(showPrivateData))
        } else {
            logger?.showPrivateData = showPrivateData
        }
    }

    public func clear() {
        entries.removeAll()
        if isRemoteMode {
            onRemoteCommand?(.clear)
        } else {
            logger?.clear()
        }
    }

    public func formattedExportText() -> String {
        let formatter = ISO8601DateFormatter()
        return filteredEntries.map { entry in
            let ts = formatter.string(from: entry.timestamp)
            let detail = entry.privateDetail.map { " [\($0)]" } ?? ""
            return "\(ts) [\(entry.level.rawValue.uppercased())] [\(entry.category)] \(entry.message)\(detail)"
        }
        .joined(separator: "\n")
    }

    public func copyToPasteboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(formattedExportText(), forType: .string)
    }

    public func exportToFile() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "BobClip-DebugLog.txt"
        if panel.runModal() == .OK, let url = panel.url {
            try? formattedExportText().write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func startStreaming() {
        guard let logger else { return }
        streamTask?.cancel()
        let maxEntries = capacity
        streamTask = Task { [weak self, logger] in
            let stream = logger.stream(replayBuffered: false)
            for await entry in stream {
                guard !Task.isCancelled, let self else { break }
                self.entries.append(entry)
                if self.entries.count > maxEntries {
                    self.entries.removeFirst(self.entries.count - maxEntries)
                }
            }
        }
    }
}

/// SwiftUI view presenting live logs from `DebugConsoleLogger`.
public struct DebugConsoleView: View {
    @ObservedObject private var viewModel: DebugConsoleViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    public init(viewModel: DebugConsoleViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            List(viewModel.filteredEntries) { entry in
                HStack(alignment: .top, spacing: 8) {
                    Text(entry.timestamp, style: .time)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 72, alignment: .leading)

                    Text(entry.level.rawValue.uppercased())
                        .font(.system(.caption2, design: .monospaced).weight(.bold))
                        .foregroundColor(color(for: entry.level))
                        .frame(width: 56, alignment: .leading)

                    Text(entry.category)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .frame(width: 96, alignment: .leading)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.message)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        if let detail = entry.privateDetail {
                            Text(detail)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .frame(minWidth: 720, minHeight: 420)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            TextField(l10n.t("debug.filter_placeholder"), text: $viewModel.searchQuery)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)

            Picker(l10n.t("debug.level"), selection: $viewModel.selectedLevel) {
                Text(l10n.t("debug.level.all")).tag(DebugLogLevel?.none)
                ForEach(DebugLogLevel.allCases, id: \.self) { level in
                    Text(levelDisplayName(level)).tag(DebugLogLevel?.some(level))
                }
            }
            .frame(width: 110)

            Toggle(l10n.t("debug.private_data"), isOn: Binding(
                get: { viewModel.showPrivateData },
                set: { _ in viewModel.togglePrivateData() }
            ))
            .toggleStyle(.checkbox)

            Spacer()

            Button(viewModel.isPaused ? l10n.t("debug.resume") : l10n.t("debug.pause")) {
                viewModel.togglePause()
            }
            Button(l10n.t("common.clear")) {
                viewModel.clear()
            }
            Button(l10n.t("common.copy")) {
                viewModel.copyToPasteboard()
            }
            Button(l10n.t("debug.export")) {
                viewModel.exportToFile()
            }
        }
        .padding(10)
    }

    private func levelDisplayName(_ level: DebugLogLevel) -> String {
        switch level {
        case .debug: return l10n.t("debug.level.debug")
        case .info: return l10n.t("debug.level.info")
        case .warning: return l10n.t("debug.level.warning")
        case .error: return l10n.t("debug.level.error")
        }
    }

    private func color(for level: DebugLogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }
}
