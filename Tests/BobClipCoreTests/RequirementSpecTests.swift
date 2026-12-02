import XCTest
@testable import BobClipCore

final class RequirementSpecTests: XCTestCase {
    func testAllRequirementKeywordsParseAndRoundTrip() {
        XCTAssertEqual(RequirementKeyword.allCases.count, 14)

        for keyword in RequirementKeyword.allCases {
            let positive = RequirementSpec(rawValue: keyword.rawValue)
            XCTAssertEqual(positive, .keyword(keyword))
            XCTAssertEqual(positive?.rawValue, keyword.rawValue)

            let negated = RequirementSpec(rawValue: "!\(keyword.rawValue)")
            XCTAssertEqual(negated, .negatedKeyword(keyword))
            XCTAssertEqual(negated?.rawValue, "!\(keyword.rawValue)")
        }

        XCTAssertNil(RequirementSpec(rawValue: ""))
        XCTAssertNil(RequirementSpec(rawValue: "nonexistent"))
    }

    func testOptionRequirementsParseAndEvaluate() {
        let eq = RequirementSpec(rawValue: "option-mode=fast")
        XCTAssertEqual(eq, .optionEquals(optionId: "mode", value: "fast", negated: false))
        XCTAssertEqual(eq?.rawValue, "option-mode=fast")

        let negEq = RequirementSpec(rawValue: "!option-mode=fast")
        XCTAssertEqual(negEq, .optionEquals(optionId: "mode", value: "fast", negated: true))

        let flag = RequirementSpec(rawValue: "option-enabled")
        XCTAssertEqual(flag, .optionFlag(optionId: "enabled", negated: false))

        let negFlag = RequirementSpec(rawValue: "!option-enabled")
        XCTAssertEqual(negFlag, .optionFlag(optionId: "enabled", negated: true))

        let context = SelectionContext(text: "hello")
        let options: [String: OptionValueModel] = [
            "mode": .string("fast"),
            "enabled": .bool(true)
        ]

        XCTAssertTrue(eq?.isSatisfied(by: context, optionValues: options) == true)
        XCTAssertFalse(negEq?.isSatisfied(by: context, optionValues: options) == true)
        XCTAssertTrue(flag?.isSatisfied(by: context, optionValues: options) == true)
        XCTAssertFalse(negFlag?.isSatisfied(by: context, optionValues: options) == true)
    }

    func testSelectionEvaluationAcrossAll14Keywords() throws {
        let httpURL = try XCTUnwrap(URL(string: "https://example.com"))
        let customURL = try XCTUnwrap(URL(string: "bobclip://settings"))

        let context = SelectionContext(
            text: "https://example.com",
            html: "<b>https://example.com</b>",
            extracted: ExtractedData(
                urls: [httpURL],
                nonHttpUrls: [],
                emails: ["dev@example.com"],
                paths: ["/tmp/demo.txt"],
                isUrl: true
            ),
            canCopy: true,
            canCut: false,
            canPaste: true,
            hasFormatting: true
        )

        XCTAssertTrue(RequirementSpec.keyword(.text).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.copy).isSatisfied(by: context))
        XCTAssertFalse(RequirementSpec.keyword(.cut).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.negatedKeyword(.cut).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.paste).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.formatting).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.url).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.isurl).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.httpurl).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.urls).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.httpurls).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.email).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.emails).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.path).isSatisfied(by: context))
        XCTAssertTrue(RequirementSpec.keyword(.html).isSatisfied(by: context))

        let customSchemeContext = SelectionContext(
            text: "bobclip://settings",
            extracted: ExtractedData(
                urls: [],
                nonHttpUrls: [customURL],
                isUrl: true
            )
        )
        XCTAssertTrue(RequirementSpec.keyword(.url).isSatisfied(by: customSchemeContext))
        XCTAssertTrue(RequirementSpec.keyword(.urls).isSatisfied(by: customSchemeContext))
        XCTAssertTrue(RequirementSpec.keyword(.isurl).isSatisfied(by: customSchemeContext))
        XCTAssertFalse(RequirementSpec.keyword(.httpurl).isSatisfied(by: customSchemeContext))
        XCTAssertFalse(RequirementSpec.keyword(.httpurls).isSatisfied(by: customSchemeContext))
    }

    func testCodableRoundTrip() throws {
        let specs: [RequirementSpec] = [
            .keyword(.text),
            .negatedKeyword(.paste),
            .optionEquals(optionId: "provider", value: "duckduckgo", negated: false),
            .optionFlag(optionId: "beta", negated: true)
        ]
        let data = try JSONEncoder().encode(specs)
        let decoded = try JSONDecoder().decode([RequirementSpec].self, from: data)
        XCTAssertEqual(decoded, specs)
    }

    func testCopyAndCutRequireNonEmptyTextWhilePasteAllowsEmptySelection() {
        let emptyEditableContext = SelectionContext(
            text: "",
            canCopy: true,
            canCut: true,
            canPaste: true
        )
        XCTAssertFalse(RequirementSpec.keyword(.copy).isSatisfied(by: emptyEditableContext))
        XCTAssertFalse(RequirementSpec.keyword(.cut).isSatisfied(by: emptyEditableContext))
        XCTAssertTrue(RequirementSpec.keyword(.paste).isSatisfied(by: emptyEditableContext))
        XCTAssertFalse(RequirementSpec.keyword(.text).isSatisfied(by: emptyEditableContext))

        let whitespaceSelection = SelectionContext(
            text: "   ",
            canCopy: true,
            canCut: true,
            canPaste: true
        )
        XCTAssertFalse(RequirementSpec.keyword(.copy).isSatisfied(by: whitespaceSelection))
        XCTAssertFalse(RequirementSpec.keyword(.cut).isSatisfied(by: whitespaceSelection))
        XCTAssertTrue(RequirementSpec.keyword(.paste).isSatisfied(by: whitespaceSelection))
        XCTAssertFalse(RequirementSpec.keyword(.text).isSatisfied(by: whitespaceSelection))

        let invisibleSelection = SelectionContext(
            text: "\u{200B}\u{FFFC}",
            canCopy: true,
            canCut: true,
            canPaste: true
        )
        XCTAssertFalse(RequirementSpec.keyword(.copy).isSatisfied(by: invisibleSelection))
        XCTAssertFalse(RequirementSpec.keyword(.cut).isSatisfied(by: invisibleSelection))
        XCTAssertTrue(RequirementSpec.keyword(.paste).isSatisfied(by: invisibleSelection))
        XCTAssertFalse(RequirementSpec.keyword(.text).isSatisfied(by: invisibleSelection))

        let visibleSelection = SelectionContext(
            text: "hello",
            canCopy: true,
            canCut: true,
            canPaste: true
        )
        XCTAssertTrue(RequirementSpec.keyword(.copy).isSatisfied(by: visibleSelection))
        XCTAssertTrue(RequirementSpec.keyword(.cut).isSatisfied(by: visibleSelection))
        XCTAssertTrue(RequirementSpec.keyword(.paste).isSatisfied(by: visibleSelection))
        XCTAssertTrue(RequirementSpec.keyword(.text).isSatisfied(by: visibleSelection))
    }
}
