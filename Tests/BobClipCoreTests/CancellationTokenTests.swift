import XCTest
@testable import BobClipCore

final class CancellationTokenTests: XCTestCase {
    func testInitialStateAndCancel() {
        let token = CancellationToken()
        XCTAssertFalse(token.isCancelled)
        XCTAssertNoThrow(try token.throwIfCancelled())

        token.cancel()
        XCTAssertTrue(token.isCancelled)
        XCTAssertThrowsError(try token.throwIfCancelled()) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testCancelCallbacksAndChildPropagation() {
        let parent = CancellationToken()
        let child = parent.makeChild()
        let counter = LockBox(0)

        let id = parent.onCancel {
            counter.increment()
        }
        let removedId = parent.onCancel {
            counter.increment()
        }
        parent.removeHandler(removedId)

        child.onCancel {
            counter.increment()
        }

        XCTAssertEqual(counter.value, 0)
        parent.cancel()

        XCTAssertTrue(parent.isCancelled)
        XCTAssertTrue(child.isCancelled)
        XCTAssertEqual(counter.value, 2)

        // Registering after cancel fires immediately
        parent.onCancel {
            counter.increment()
        }
        XCTAssertEqual(counter.value, 3)

        // Re-cancelling is idempotent
        parent.cancel()
        parent.removeHandler(id)
        XCTAssertEqual(counter.value, 3)
    }

    func testNeverCancelledToken() {
        let token = CancellationToken.neverCancelled
        token.cancel()
        XCTAssertFalse(token.isCancelled)
        XCTAssertNoThrow(try token.throwIfCancelled())
    }
}

private final class LockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Int

    init(_ initial: Int) {
        self.storage = initial
    }

    var value: Int {
        lock.withLock { storage }
    }

    func increment() {
        lock.withLock { storage += 1 }
    }
}
