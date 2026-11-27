import XCTest
@testable import ExtensionsRuntime

final class ExtensionsRuntimePlaceholderTests: XCTestCase {
    func testModuleLinks() {
        XCTAssertEqual(ExtensionsRuntimeModule.moduleName, "ExtensionsRuntime")
    }
}
