import AppKit
import BobClipCore
@testable import SelectionEngine
import XCTest

final class PasteboardControllerTests: XCTestCase {
    func testSnapshotAndRestoreMultiTypePayloads() async throws {
        let customUTI = "com.bobclip.custom-payload"
        let customData = Data([0x01, 0x02, 0x03, 0x04])
        let html = "<b>Saved</b>"

        let backend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.plainTextType: Data("Saved".utf8),
                    PasteboardController.htmlType: Data(html.utf8),
                    customUTI: customData
                ])
            ],
            initialChangeCount: 10
        )
        let controller = PasteboardController(backend: backend)

        let snap = await controller.snapshot()
        XCTAssertEqual(snap.changeCount, 10)
        let initialText = await controller.readText()
        let initialHTML = await controller.readHTML()
        XCTAssertEqual(initialText, "Saved")
        XCTAssertEqual(initialHTML, html)

        await controller.writeText("Transient Copy", plainTextOnly: true)
        let updatedCount = await controller.changeCount()
        let transientText = await controller.readText()
        let transientHTML = await controller.readHTML()
        XCTAssertEqual(updatedCount, 11)
        XCTAssertEqual(transientText, "Transient Copy")
        XCTAssertNil(transientHTML)

        // If pasteboard changed externally again, restoreIfUnchanged must NOT overwrite the newer copy
        let aborted = await controller.restoreIfUnchanged(snap, expectedChangeCount: 999)
        XCTAssertFalse(aborted)
        let afterAbortText = await controller.readText()
        XCTAssertEqual(afterAbortText, "Transient Copy")

        let restored = await controller.restoreIfUnchanged(snap, expectedChangeCount: 11)
        XCTAssertTrue(restored)
        let restoredText = await controller.readText()
        let restoredHTML = await controller.readHTML()
        XCTAssertEqual(restoredText, "Saved")
        XCTAssertEqual(restoredHTML, html)

        let itemsAfter = await backend.readItems()
        XCTAssertEqual(itemsAfter.first?.payloadsByType[customUTI], customData)
    }

    func testReadHTMLFromWebArchiveAndRTF() async throws {
        let htmlDoc = "<html><body><i>WebArchive</i></body></html>"
        let plist: [String: Any] = [
            "WebMainResource": [
                "WebResourceData": Data(htmlDoc.utf8),
                "WebResourceMIMEType": "text/html",
                "WebResourceTextEncodingName": "UTF-8"
            ]
        ]
        let archiveData = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)

        let backend = InMemoryPasteboardBackend(
            initialItems: [
                PasteboardItemSnapshot(payloadsByType: [
                    PasteboardController.webArchiveType: archiveData
                ])
            ]
        )
        let controller = PasteboardController(backend: backend)
        let webHTML = await controller.readHTML()
        let webText = await controller.readText()
        XCTAssertEqual(webHTML, htmlDoc)
        XCTAssertEqual(webText, "WebArchive")

        // RTF -> HTML & RTF -> plain text fallback
        let attr = NSAttributedString(
            string: "Styled RTF",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]
        )
        let rtfData = try attr.data(
            from: NSRange(location: 0, length: attr.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        await backend.writeItems([
            PasteboardItemSnapshot(payloadsByType: [
                PasteboardController.rtfType: rtfData
            ])
        ])

        let rtfText = await controller.readText()
        let rtfHTMLOptional = await controller.readHTML()
        XCTAssertEqual(rtfText, "Styled RTF")
        let rtfHTML = try XCTUnwrap(rtfHTMLOptional)
        XCTAssertTrue(rtfHTML.contains("Styled RTF"))
    }
}
