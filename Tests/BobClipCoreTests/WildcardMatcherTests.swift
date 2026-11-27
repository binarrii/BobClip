import XCTest
@testable import BobClipCore

final class WildcardMatcherTests: XCTestCase {
    func testGlobMatching() {
        XCTAssertTrue(WildcardMatcher.matchesGlob("hello.swift", pattern: "*.swift"))
        XCTAssertTrue(WildcardMatcher.matchesGlob("HELLO.SWIFT", pattern: "*.swift"))
        XCTAssertFalse(WildcardMatcher.matchesGlob("HELLO.SWIFT", pattern: "*.swift", caseSensitive: true))
        XCTAssertTrue(WildcardMatcher.matchesGlob("file1", pattern: "file?"))
        XCTAssertFalse(WildcardMatcher.matchesGlob("file12", pattern: "file?"))
        XCTAssertTrue(WildcardMatcher.matchesGlob("anything", pattern: "*"))
    }

    func testExactAndSubdomainMatching() {
        XCTAssertTrue(WildcardMatcher.matchesDomain("example.com", pattern: "example.com"))
        XCTAssertTrue(WildcardMatcher.matchesDomain("EXAMPLE.COM.", pattern: "example.com"))
        XCTAssertFalse(WildcardMatcher.matchesDomain("sub.example.com", pattern: "example.com"))
        XCTAssertTrue(
            WildcardMatcher.matchesDomain(
                "sub.example.com",
                pattern: "example.com",
                includeSubdomainsForBareDomain: true
            )
        )

        XCTAssertTrue(WildcardMatcher.matchesDomain("docs.google.com", pattern: "*.google.com"))
        XCTAssertTrue(WildcardMatcher.matchesDomain("a.b.google.com", pattern: "*.google.com"))
        XCTAssertFalse(WildcardMatcher.matchesDomain("evilgoogle.com", pattern: "*.google.com"))
        XCTAssertFalse(WildcardMatcher.matchesDomain("google.com", pattern: "*.google.com"))
        XCTAssertTrue(
            WildcardMatcher.matchesDomain(
                "google.com",
                pattern: "*.google.com",
                includeApexForLeadingWildcard: true
            )
        )
    }

    func testWebsiteRuleMatching() throws {
        let docsURL = try XCTUnwrap(URL(string: "https://docs.google.com/document/d/123"))
        let apexURL = try XCTUnwrap(URL(string: "https://google.com/search?q=bobclip"))
        let otherURL = try XCTUnwrap(URL(string: "https://notgoogle.com/"))

        XCTAssertTrue(WildcardMatcher.matchesWebsiteRule(docsURL, pattern: "*.google.com"))
        XCTAssertTrue(WildcardMatcher.matchesWebsiteRule(apexURL, pattern: "*.google.com"))
        XCTAssertTrue(WildcardMatcher.matchesWebsiteRule(docsURL, pattern: "google.com"))
        XCTAssertTrue(WildcardMatcher.matchesWebsiteRule(docsURL, pattern: "docs.google.com/document/*"))
        XCTAssertFalse(WildcardMatcher.matchesWebsiteRule(otherURL, pattern: "*.google.com"))
        XCTAssertFalse(WildcardMatcher.matchesWebsiteRule(docsURL, pattern: "http://docs.google.com/*"))
    }
}
