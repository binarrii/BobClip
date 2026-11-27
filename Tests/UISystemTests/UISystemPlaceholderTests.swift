import XCTest
@testable import UISystem

final class UISystemPlaceholderTests: XCTestCase {
    func testModuleLinks() {
        XCTAssertEqual(UISystemModule.moduleName, "UISystem")
    }
}
