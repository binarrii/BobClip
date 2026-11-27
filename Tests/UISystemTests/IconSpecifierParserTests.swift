import BobClipCore
import XCTest
@testable import UISystem

final class IconSpecifierParserTests: XCTestCase {
    func testParseAllSpecifierSchemes() {
        let bundle = IconSpecifierParser.parse("bundle:copy")
        XCTAssertEqual(bundle?.specifier, .bundle(path: "copy"))

        let symbol = IconSpecifierParser.parse("symbol:magnifyingglass")
        XCTAssertEqual(symbol?.specifier, .symbol(name: "magnifyingglass"))

        let text = IconSpecifierParser.parse("text:AB")
        XCTAssertEqual(text?.specifier, .text("AB"))

        let iconifyColon = IconSpecifierParser.parse("iconify:mdi:home")
        XCTAssertEqual(iconifyColon?.specifier, .iconify(name: "mdi:home"))

        let iconifySlash = IconSpecifierParser.parse("iconify:lucide/scissors")
        XCTAssertEqual(iconifySlash?.specifier, .iconify(name: "lucide:scissors"))

        let file = IconSpecifierParser.parse("file:icons/custom.svg")
        XCTAssertEqual(file?.specifier, .localFile(path: "icons/custom.svg"))

        let dataURI = IconSpecifierParser.parse("data:image/svg+xml;base64,PHN2Zy8+")
        XCTAssertEqual(dataURI?.specifier, .dataURI("data:image/svg+xml;base64,PHN2Zy8+"))

        let https = IconSpecifierParser.parse("https://example.com/icon.png")
        XCTAssertEqual(https?.specifier, .http(URL(string: "https://example.com/icon.png")!))
    }

    func testParseAndRoundTripAllModifiers() {
        let raw = "symbol:star circle filled strike monospaced preserve color preserve aspect monochrome flip x flip y move x(0.25) move y(-0.5) scale(1.25) rotate(45) #ff8800 badge(NEW)"
        guard let parsed = IconSpecifierParser.parse(raw) else {
            return XCTFail("Expected valid parse")
        }

        XCTAssertEqual(parsed.specifier.modifiers.shape, .circle)
        XCTAssertTrue(parsed.specifier.modifiers.isFilled)
        XCTAssertTrue(parsed.extra.isStrikethrough)
        XCTAssertTrue(parsed.extra.isMonospaced)
        XCTAssertTrue(parsed.specifier.modifiers.preserveColor)
        XCTAssertTrue(parsed.extra.preserveAspect)
        XCTAssertTrue(parsed.specifier.modifiers.isMonochrome)
        XCTAssertTrue(parsed.specifier.modifiers.flipHorizontal)
        XCTAssertTrue(parsed.specifier.modifiers.flipVertical)
        XCTAssertEqual(parsed.extra.moveX, 0.25, accuracy: 0.0001)
        XCTAssertEqual(parsed.extra.moveY, -0.5, accuracy: 0.0001)
        XCTAssertEqual(parsed.specifier.modifiers.scale ?? 0, 1.25, accuracy: 0.0001)
        XCTAssertEqual(parsed.specifier.modifiers.rotationDegrees ?? 0, 45, accuracy: 0.0001)
        XCTAssertEqual(parsed.extra.colorHex, "#FF8800")
        XCTAssertEqual(parsed.specifier.modifiers.badgeText, "NEW")

        let formatted = IconSpecifierParser.format(parsed)
        let reparsed = IconSpecifierParser.parse(formatted)
        XCTAssertEqual(reparsed, parsed)
    }

    func testParseShapesAndAlternateModifierSyntax() {
        let square = IconSpecifierParser.parse("text:\"A B\" square move x -2 move y 3 scale 80% rotate -90deg #0af")
        XCTAssertEqual(square?.specifier, .text("A B", modifiers: IconModifier(
            shape: .square,
            rotationDegrees: -90,
            scale: 0.8
        )))
        XCTAssertEqual(square?.extra.moveX ?? 0, -2, accuracy: 0.0001)
        XCTAssertEqual(square?.extra.moveY ?? 0, 3, accuracy: 0.0001)
        XCTAssertEqual(square?.extra.colorHex, "#00AAFF")

        let search = IconSpecifierParser.parse("iconify:tabler:search search filled")
        XCTAssertEqual(search?.specifier.modifiers.shape, .search)
        XCTAssertTrue(search?.specifier.modifiers.isFilled == true)
    }

    func testInvalidInputsReturnNil() {
        XCTAssertNil(IconSpecifierParser.parse(""))
        XCTAssertNil(IconSpecifierParser.parse("   "))
        XCTAssertNil(IconSpecifierParser.parse("symbol:"))
        XCTAssertNil(IconSpecifierParser.parse("iconify:"))
        XCTAssertNil(IconSpecifierParser.parse("unknownscheme:foo"))
    }
}
