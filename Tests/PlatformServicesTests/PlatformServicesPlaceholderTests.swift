import XCTest
@testable import PlatformServices

final class PlatformServicesPlaceholderTests: XCTestCase {
    func testModuleLinks() {
        XCTAssertEqual(PlatformServicesModule.moduleName, "PlatformServices")
    }
}
