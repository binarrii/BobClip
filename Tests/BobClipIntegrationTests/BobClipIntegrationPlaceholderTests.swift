import XCTest
@testable import AppShell
import BobClipCore

final class BobClipIntegrationPlaceholderTests: XCTestCase {
    @MainActor
    func testModulesAssemble() {
        XCTAssertEqual(AppShellBootstrap.moduleNames.first, AppInfo.appName)
        XCTAssertEqual(AppShellBootstrap.moduleNames.count, 5)
    }
}
