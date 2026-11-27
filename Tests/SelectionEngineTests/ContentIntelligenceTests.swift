import AppKit
import BobClipCore
@testable import SelectionEngine
import XCTest

final class ContentIntelligenceTests: XCTestCase {
    func testHTTPURLsAndIsUrlDetection() {
        let single = ContentIntelligence.extractData(from: "  https://example.com/docs/intro?v=1#top  ")
        XCTAssertEqual(single.urls.map(\.absoluteString), ["https://example.com/docs/intro?v=1#top"])
        XCTAssertTrue(single.nonHttpUrls.isEmpty)
        XCTAssertTrue(single.paths.isEmpty)
        XCTAssertTrue(single.isUrl)
        XCTAssertTrue(single.isHttpUrl)

        let multi = ContentIntelligence.extractData(
            from: "Visit https://apple.com and (https://en.wikipedia.org/wiki/Swift_(programming_language)). Also https://apple.com again."
        )
        XCTAssertEqual(
            multi.urls.map(\.absoluteString),
            ["https://apple.com", "https://en.wikipedia.org/wiki/Swift_(programming_language)"]
        )
        XCTAssertFalse(multi.isUrl)
        XCTAssertFalse(multi.isHttpUrl)
        XCTAssertTrue(multi.paths.isEmpty)
    }

    func testAll14CustomNonHttpSchemes() {
        let samples = [
            "evernote:///view/123/s1/abc/abc/",
            "omnifocus:///task/xyz",
            "spotify:track:6rqhFgbbKwnb9MLmUQDhG6",
            "ftp://ftp.example.com/pub/archive.tar.gz",
            "bluesky://profile/alice.bsky.social",
            "hook://file/abc123",
            "craftdocs://open?blockId=123",
            "x-devonthink-item://12345678-1234-1234-1234-1234567890AB",
            "kmtrigger://macro=RunBuild",
            "message://%3Cmessage-id@example.com%3E",
            "lt:check-grammar",
            "mailto:hello@example.com",
            "dict:///serendipity",
            "file:///Users/alice/notes.md"
        ]

        XCTAssertEqual(ContentIntelligence.supportedNonHttpSchemes.count, 14)

        for sample in samples {
            let extracted = ContentIntelligence.extractData(from: sample)
            XCTAssertEqual(extracted.nonHttpUrls.count, 1, "Failed to extract custom scheme from: \(sample)")
            XCTAssertTrue(extracted.urls.isEmpty, "Custom scheme leaked into HTTP urls for: \(sample)")
            XCTAssertTrue(extracted.isUrl, "Expected isUrl = true for standalone: \(sample)")
            XCTAssertFalse(extracted.isHttpUrl)
        }
    }

    func testEmailsPathsAndURLPathIsolation() {
        let bareEmail = ContentIntelligence.extractData(from: "alice.smith+dev@example.org")
        XCTAssertEqual(bareEmail.emails, ["alice.smith+dev@example.org"])
        XCTAssertTrue(bareEmail.nonHttpUrls.isEmpty)
        XCTAssertTrue(bareEmail.urls.isEmpty)
        XCTAssertFalse(bareEmail.isUrl)

        let mixed = ContentIntelligence.extractData(
            from: "Email dev@bobclip.app, check ~/Desktop/todo.txt or /usr/local/bin/swift and \"/tmp/my file.txt\", and https://bobclip.app/guide/setup"
        )
        XCTAssertEqual(mixed.emails, ["dev@bobclip.app"])
        XCTAssertEqual(mixed.urls.map(\.absoluteString), ["https://bobclip.app/guide/setup"])
        XCTAssertEqual(mixed.paths, ["/tmp/my file.txt", "~/Desktop/todo.txt", "/usr/local/bin/swift"])
    }

    func testWebArchiveRTFAndFormattingConversion() throws {
        let htmlDoc = "<html><body><p>Hello <b>BobClip</b></p></body></html>"
        let plist: [String: Any] = [
            "WebMainResource": [
                "WebResourceData": Data(htmlDoc.utf8),
                "WebResourceMIMEType": "text/html",
                "WebResourceTextEncodingName": "UTF-8"
            ]
        ]
        let archiveData = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        XCTAssertEqual(ContentIntelligence.extractHTML(fromWebArchiveData: archiveData), htmlDoc)
        XCTAssertEqual(ContentIntelligence.stripHTMLToPlainText(htmlDoc), "Hello BobClip")

        let boldFont = NSFont.boldSystemFont(ofSize: 13)
        let attr = NSAttributedString(string: "Rich Text", attributes: [.font: boldFont])
        let rtfData = try attr.data(
            from: NSRange(location: 0, length: attr.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )

        let convertedHTML = try XCTUnwrap(ContentIntelligence.convertRTFToHTML(rtfData))
        XCTAssertTrue(convertedHTML.contains("Rich Text"))
        XCTAssertEqual(ContentIntelligence.convertRTFToPlainText(rtfData), "Rich Text")

        XCTAssertTrue(ContentIntelligence.detectFormatting(html: nil, rtfData: rtfData, denyFormatting: false))
        XCTAssertFalse(ContentIntelligence.detectFormatting(html: htmlDoc, rtfData: rtfData, denyFormatting: true))
        XCTAssertTrue(ContentIntelligence.detectFormatting(html: "<b>Bold</b>", rtfData: nil, denyFormatting: false))
        XCTAssertFalse(ContentIntelligence.detectFormatting(html: "<html><body>Plain</body></html>", rtfData: nil, denyFormatting: false))
    }

    func testLengthGuardsAndSnippetLimit() {
        XCTAssertEqual(ContentIntelligence.maxTextProcessingLength, 50 * 1024)
        XCTAssertEqual(ContentIntelligence.maxSnippetLength, 5_000)

        let validSnippet = "#popclip\nname: Test\njavascript: popclip.pasteText('hi')"
        XCTAssertTrue(ContentIntelligence.isSnippetCandidate(validSnippet))

        let oversizedSnippet = "#popclip\n" + String(repeating: "a", count: 5_000)
        XCTAssertFalse(ContentIntelligence.isSnippetCandidate(oversizedSnippet))

        let hugePayload = "https://before.example.com " + String(repeating: "x", count: 80_000) + " https://after.example.com"
        let result = ContentIntelligence.analyze(text: hugePayload)
        XCTAssertTrue(result.wasTruncatedForAnalysis)
        XCTAssertEqual(result.stats.characterCount, hugePayload.count)
        XCTAssertEqual(result.extracted.urls.map(\.absoluteString), ["https://before.example.com"])
    }
}
