import AppKit
import BobClipCore
import Foundation

/// Low-level abstraction over a system or mock pasteboard for headless testability.
public protocol PasteboardBackend: Sendable {
    func changeCount() async -> Int
    func readItems() async -> [PasteboardItemSnapshot]
    func writeItems(_ items: [PasteboardItemSnapshot]) async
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

    private let backend: any PasteboardBackend

    public init(backend: any PasteboardBackend = SystemPasteboardBackend.shared) {
        self.backend = backend
    }

    public func snapshot() async -> PasteboardSnapshot {
        let count = await backend.changeCount()
        let items = await backend.readItems()
        return PasteboardSnapshot(changeCount: count, items: items)
    }

    public func restore(_ snapshot: PasteboardSnapshot) async {
        await backend.writeItems(snapshot.items)
    }

    /// Restores `snapshot` only if the pasteboard has not been modified externally since `expectedChangeCount`.
    @discardableResult
    public func restoreIfUnchanged(_ snapshot: PasteboardSnapshot, expectedChangeCount: Int) async -> Bool {
        let current = await backend.changeCount()
        guard current == expectedChangeCount else {
            return false
        }
        await backend.writeItems(snapshot.items)
        return true
    }

    public func readText() async -> String? {
        let items = await backend.readItems()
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
