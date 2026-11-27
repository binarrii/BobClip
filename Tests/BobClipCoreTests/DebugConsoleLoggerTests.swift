import XCTest
@testable import BobClipCore

final class DebugConsoleLoggerTests: XCTestCase {
    func testRingBufferCapacityAndClear() {
        let logger = DebugConsoleLogger(capacity: 3)
        logger.log(category: "test", message: "one")
        logger.log(category: "test", message: "two")
        logger.log(category: "test", message: "three")
        logger.log(category: "test", message: "four")

        let entries = logger.entries()
        XCTAssertEqual(entries.map(\.message), ["two", "three", "four"])

        logger.clear()
        XCTAssertTrue(logger.entries().isEmpty)
    }

    func testPauseStopsCapture() {
        let logger = DebugConsoleLogger(capacity: 10)
        logger.log(category: "test", message: "before")
        logger.isPaused = true
        let dropped = logger.log(category: "test", message: "during")
        XCTAssertNil(dropped)
        logger.isPaused = false
        logger.log(category: "test", message: "after")

        XCTAssertEqual(logger.entries().map(\.message), ["before", "after"])
    }

    func testPrivateDetailRedaction() {
        let logger = DebugConsoleLogger(capacity: 10, showPrivateData: false)
        logger.log(category: "auth", message: "token loaded", privateDetail: "secret-abc")
        XCTAssertEqual(logger.entries().last?.privateDetail, DebugConsoleLogger.redactedPlaceholder)

        logger.showPrivateData = true
        logger.log(category: "auth", message: "token loaded", privateDetail: "secret-xyz")
        XCTAssertEqual(logger.entries().last?.privateDetail, "secret-xyz")
    }

    func testAsyncStreamDelivery() async {
        let logger = DebugConsoleLogger(capacity: 10)
        let stream = logger.stream()

        let task = Task<[String], Never> {
            var collected: [String] = []
            for await entry in stream {
                collected.append(entry.message)
                if collected.count == 2 {
                    break
                }
            }
            return collected
        }

        // Allow the consumer task to subscribe before logging
        await Task.yield()
        logger.log(category: "stream", message: "first")
        logger.log(category: "stream", message: "second")

        let messages = await task.value
        XCTAssertEqual(messages, ["first", "second"])
    }
}
