import XCTest
@testable import SelectionEngine

final class SelectionEnginePlaceholderTests: XCTestCase {
    func testModuleLinks() {
        XCTAssertEqual(SelectionEngineModule.moduleName, "SelectionEngine")
    }
}
