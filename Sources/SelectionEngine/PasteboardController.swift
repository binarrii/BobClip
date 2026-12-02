import AppKit
import BobClipCore
import Foundation
import os

/// Low-level abstraction over a system or mock pasteboard for headless testability.
public protocol PasteboardBackend: Sendable {
    func changeCount() async -> Int
    func readItems() async -> [PasteboardItemSnapshot]
    func writeItems(_ items: [PasteboardItemSnapshot]) async
    func hasItems() async -> Bool
}

public extension PasteboardBackend {
    func hasItems() async -> Bool {
        !(await readItems().isEmpty)
    }
}

/// Live AppKit `NSPasteboard.general` backend dispatching pasteboard operations onto `@MainActor`.
public final class SystemPasteboardBackend: PasteboardBackend, Sendable {
    public static let shared = SystemPasteboardBackend()

    public init() {}

    public func changeCount() async -> Int {
        await MainActor.run {
            NSPasteboard.general.changeCount
        }
    }

    public func readItems() async -> [PasteboardItemSnapshot] {
        await MainActor.run {
            let pasteboard = NSPasteboard.general
            guard let nsItems = pasteboard.pasteboardItems else {
                return []
            }

            return nsItems.compactMap { item in
                var payloads: [String: Data] = [:]
                for type in item.types {
                    let rawType = type.rawValue
                    // Avoid triggering expensive promised file transfers during routine clipboard snapshots.
                    if rawType == "com.apple.pasteboard.promised-file-content"
                        || rawType == "NSFilesPromisePboardType" {
                        continue
                    }
                    if let data = item.data(forType: type) {
                        payloads[rawType] = data
                    }
                }
                return payloads.isEmpty ? nil : PasteboardItemSnapshot(payloadsByType: payloads)
            }
        }
    }

    public func writeItems(_ items: [PasteboardItemSnapshot]) async {
        await MainActor.run {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            guard !items.isEmpty else { return }

            let nsItems: [NSPasteboardItem] = items.compactMap { snapshot in
                guard !snapshot.payloadsByType.isEmpty else { return nil }
                let item = NSPasteboardItem()
                for (rawType, data) in snapshot.payloadsByType {
                    item.setData(data, forType: NSPasteboard.PasteboardType(rawValue: rawType))
                }
                return item
            }

            if !nsItems.isEmpty {
                pasteboard.writeObjects(nsItems)
            }
        }
    }

    public func hasItems() async -> Bool {
        await MainActor.run {
            guard let nsItems = NSPasteboard.general.pasteboardItems, !nsItems.isEmpty else {
                return false
            }
            return nsItems.contains { !$0.types.isEmpty }
        }
    }
}

/// Thread-safe in-memory pasteboard backend for headless unit tests.
public actor InMemoryPasteboardBackend: PasteboardBackend {
    private var currentChangeCount: Int
    private var items: [PasteboardItemSnapshot]

    public init(initialItems: [PasteboardItemSnapshot] = [], initialChangeCount: Int = 0) {
        self.items = initialItems
        self.currentChangeCount = initialChangeCount
    }

    public func changeCount() async -> Int {
        currentChangeCount
    }

    public func readItems() async -> [PasteboardItemSnapshot] {
        items
    }

    public func writeItems(_ items: [PasteboardItemSnapshot]) async {
        self.items = items
        self.currentChangeCount += 1
    }

    public func hasItems() async -> Bool {
        items.contains { !$0.payloadsByType.isEmpty }
    }

    /// Simulates an external application placing text/rich data onto the pasteboard (e.g. after Cmd+C).
    public func simulateCopy(
        text: String?,
        html: String? = nil,
        rtfData: Data? = nil,
        extraPayloads: [String: Data] = [:]
    ) async {
        var payloads = extraPayloads
        if let text, let textData = text.data(using: .utf8) {
            payloads[PasteboardController.plainTextType] = textData
        }
        if let html, let htmlData = html.data(using: .utf8) {
            payloads[PasteboardController.htmlType] = htmlData
        }
        if let rtfData {
            payloads[PasteboardController.rtfType] = rtfData
        }
        if payloads.isEmpty {
            await writeItems([])
        } else {
            await writeItems([PasteboardItemSnapshot(payloadsByType: payloads)])
        }
    }
}

/// Reads, writes, snapshots, and restores multi-type macOS pasteboard contents.
public final class PasteboardController: PasteboardControlling, Sendable {
    public static let plainTextType = NSPasteboard.PasteboardType.string.rawValue
    public static let legacyPlainTextType = "NSStringPboardType"
    public static let utf16PlainTextType = "public.utf16-plain-text"
    public static let htmlType = NSPasteboard.PasteboardType.html.rawValue
    public static let legacyHTMLType = "Apple HTML pasteboard type"
    public static let rtfType = NSPasteboard.PasteboardType.rtf.rawValue
    public static let rtfdType = NSPasteboard.PasteboardType.rtfd.rawValue
    public static let webArchiveType = "com.apple.webarchive"
    public static let fileURLType = NSPasteboard.PasteboardType.fileURL.rawValue
    public static let legacyFilenamesType = "NSFilenamesPboardType"

    private let backend: any PasteboardBackend
    private let pendingRestore = OSAllocatedUnfairLock<(expectedChangeCount: Int, snapshot: PasteboardSnapshot)?>(initialState: nil)

    public init(backend: any PasteboardBackend = SystemPasteboardBackend.shared) {
        self.backend = backend
    }

    /// Records a pre-grab pasteboard snapshot scheduled for delayed restoration so `hasContent()`
    /// reflects the user's actual clipboard rather than the transient `Cmd+C` grab payload.
    public func markPendingRestore(snapshot: PasteboardSnapshot, expectedChangeCount: Int) {
        pendingRestore.withLock { $0 = (expectedChangeCount, snapshot) }
    }

    /// Clears a previously recorded pending restore if its expected change count still matches.
    public func clearPendingRestore(expectedChangeCount: Int) {
        pendingRestore.withLock { state in
            if state?.expectedChangeCount == expectedChangeCount {
                state = nil
            }
        }
    }

    public func snapshot() async -> PasteboardSnapshot {
        let count = await backend.changeCount()
        let items = await backend.readItems()
        return PasteboardSnapshot(changeCount: count, items: items)
    }

    public func restore(_ snapshot: PasteboardSnapshot) async {
        pendingRestore.withLock { $0 = nil }
        await backend.writeItems(snapshot.items)
    }

    /// Restores `snapshot` only if the pasteboard has not been modified externally since `expectedChangeCount`.
    @discardableResult
    public func restoreIfUnchanged(_ snapshot: PasteboardSnapshot, expectedChangeCount: Int) async -> Bool {
        defer { clearPendingRestore(expectedChangeCount: expectedChangeCount) }
        let current = await backend.changeCount()
        guard current == expectedChangeCount else {
            return false
        }
        await backend.writeItems(snapshot.items)
        return true
    }

    public func hasContent() async -> Bool {
        let current = await backend.changeCount()
        if let pending = pendingRestore.withLock({ $0 }) {
            if pending.expectedChangeCount == current {
                return pending.snapshot.items.contains { !$0.payloadsByType.isEmpty }
            }
            // Clipboard changed externally; stale pending snapshot no longer applies.
            pendingRestore.withLock { state in
                if state?.expectedChangeCount == pending.expectedChangeCount {
                    state = nil
                }
            }
        }
        return await backend.hasItems()
    }

    /// Returns `true` when the user's effective clipboard (respecting any scheduled pre-grab
    /// pasteboard restore) yields at least one visible, non-whitespace character.
    public func hasVisibleText() async -> Bool {
        let current = await backend.changeCount()
        if let pending = pendingRestore.withLock({ $0 }) {
            if pending.expectedChangeCount == current {
                guard let text = extractText(from: pending.snapshot.items) else {
                    return false
                }
                return SelectionContext.containsVisibleText(text)
            }
            pendingRestore.withLock { state in
                if state?.expectedChangeCount == pending.expectedChangeCount {
                    state = nil
                }
            }
        }
        let items = await backend.readItems()
        guard let text = extractText(from: items) else {
            return false
        }
        return SelectionContext.containsVisibleText(text)
    }

    private static let emptySelectionMarkersUTF8: [Data] = [
        Data("\"isFromEmptySelection\":true".utf8),
        Data("\"isFromEmptySelection\": true".utf8)
    ]
    private static let emptySelectionMarkersUTF16LE: [Data] = [
        "\"isFromEmptySelection\":true".data(using: .utf16LittleEndian),
        "\"isFromEmptySelection\": true".data(using: .utf16LittleEndian)
    ].compactMap { $0 }

    /// Detects editor-specific pasteboard metadata indicating that a synthetic Copy (`Cmd+C`)
    /// copied the current line with NO text selected (e.g., VS Code / Antigravity / Cursor /
    /// Windsurf `vscode-editor-data` / `org.chromium.web-custom-data` `"isFromEmptySelection":true`,
    /// or Sublime Text `com.sublimetext.fullLine`).
    public func hasEmptySelectionCopyMarker() async -> Bool {
        let items = await backend.readItems()
        for item in items {
            for (rawType, data) in item.payloadsByType {
                if rawType == "com.sublimetext.fullLine" {
                    return true
                }
                if rawType == "vscode-editor-data"
                    || rawType == "org.chromium.web-custom-data"
                    || rawType.hasPrefix("dyn.") {
                    if Self.emptySelectionMarkersUTF8.contains(where: { data.range(of: $0) != nil })
                        || Self.emptySelectionMarkersUTF16LE.contains(where: { data.range(of: $0) != nil }) {
                        return true
                    }
                }
            }
        }
        return false
    }

    /// Detects pasteboard payloads representing copied file/folder objects (e.g. Finder,
    /// VS Code / Antigravity Explorer, or Xcode Navigator) rather than selected text.
    public func hasFileObjectPayload() async -> Bool {
        let items = await backend.readItems()
        for item in items {
            if item.payloadsByType[Self.fileURLType] != nil
                || item.payloadsByType[Self.legacyFilenamesType] != nil {
                return true
            }
        }
        return false
    }

    public func readText() async -> String? {
        let items = await backend.readItems()
        return extractText(from: items)
    }

    private func extractText(from items: [PasteboardItemSnapshot]) -> String? {
        guard !items.isEmpty else { return nil }

        var collected: [String] = []
        for item in items {
            if let text = extractPlainText(from: item) {
                collected.append(text)
            }
        }
        if !collected.isEmpty {
            return collected.joined(separator: "\n")
        }

        // Fall back to RTF or HTML extraction if no plain-text representation was provided.
        for item in items {
            if let rtfData = item.payloadsByType[Self.rtfType],
               let text = ContentIntelligence.convertRTFToPlainText(rtfData) {
                return text
            }
            if let html = extractHTML(from: item) {
                let plain = ContentIntelligence.stripHTMLToPlainText(html)
                if !plain.isEmpty {
                    return plain
                }
            }
        }
        return nil
    }

    public func readHTML() async -> String? {
        let items = await backend.readItems()
        for item in items {
            if let html = extractHTML(from: item) {
                return html
            }
        }
        return nil
    }

    public func readRTF() async -> Data? {
        let items = await backend.readItems()
        for item in items {
            if let rtf = item.payloadsByType[Self.rtfType], !rtf.isEmpty {
                return rtf
            }
        }
        return nil
    }

    public func writeText(_ text: String, plainTextOnly: Bool) async {
        await writeRichText(text, html: nil, rtfData: nil, plainTextOnly: plainTextOnly)
    }

    /// Writes text and optional rich representations (`html`, `rtfData`) onto the pasteboard.
    public func writeRichText(
        _ text: String,
        html: String? = nil,
        rtfData: Data? = nil,
        plainTextOnly: Bool = false
    ) async {
        var payloads: [String: Data] = [:]
        if let utf8 = text.data(using: .utf8) {
            payloads[Self.plainTextType] = utf8
        }
        if !plainTextOnly {
            if let html, let htmlData = html.data(using: .utf8) {
                payloads[Self.htmlType] = htmlData
            }
            if let rtfData, !rtfData.isEmpty {
                payloads[Self.rtfType] = rtfData
            }
        }
        let item = PasteboardItemSnapshot(payloadsByType: payloads)
        await backend.writeItems([item])
    }

    public func changeCount() async -> Int {
        await backend.changeCount()
    }

    // MARK: - Private Helpers

    private func extractPlainText(from item: PasteboardItemSnapshot) -> String? {
        if let data = item.payloadsByType[Self.plainTextType],
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        if let data = item.payloadsByType[Self.legacyPlainTextType],
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        if let data = item.payloadsByType[Self.utf16PlainTextType],
           let text = String(data: data, encoding: .utf16) {
            return text
        }
        return nil
    }

    private func extractHTML(from item: PasteboardItemSnapshot) -> String? {
        if let data = item.payloadsByType[Self.htmlType] ?? item.payloadsByType[Self.legacyHTMLType],
           let html = decodeHTMLData(data) {
            return html
        }
        if let webArchive = item.payloadsByType[Self.webArchiveType],
           let html = ContentIntelligence.extractHTML(fromWebArchiveData: webArchive) {
            return html
        }
        if let rtf = item.payloadsByType[Self.rtfType],
           let html = ContentIntelligence.convertRTFToHTML(rtf) {
            return html
        }
        if let rtfd = item.payloadsByType[Self.rtfdType],
           let html = ContentIntelligence.convertRTFDToHTML(rtfd) {
            return html
        }
        return nil
    }

    private func decodeHTMLData(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        return String(data: data, encoding: .utf16)
    }
}
