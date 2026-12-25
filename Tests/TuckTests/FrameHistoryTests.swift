import CoreGraphics
import XCTest
@testable import TuckCore

final class FrameHistoryTests: XCTestCase {
    private let original = CGRect(x: 200, y: 150, width: 600, height: 400)
    private let left = CGRect(x: 0, y: 0, width: 720, height: 800)

    func testOnlyAWindowStillWhereTuckLeftItIsUnchanged() {
        var history = FrameHistory()
        history.begin(id: 1, pid: 10, frame: original)
        XCTAssertNil(history.isUnchanged(id: 1, pid: 10, frame: left), "not settled yet")
        history.settle(id: 1, pid: 10, frame: left, target: left)
        XCTAssertEqual(history.isUnchanged(id: 1, pid: 10, frame: left), true)
        // The user resizes it by an edge, or moves it.
        XCTAssertEqual(history.isUnchanged(id: 1, pid: 10, frame: CGRect(x: 0, y: 0, width: 1100, height: 800)), false)
        XCTAssertEqual(history.isUnchanged(id: 1, pid: 10, frame: left.offsetBy(dx: 50, dy: 0)), false)
        XCTAssertNil(history.isUnchanged(id: 1, pid: 11, frame: left), "a reused window number")
    }

    func testCellSizedAndMinimumSizedWindowsCompareWithWhereTheySettled() {
        var history = FrameHistory()
        // Terminal lands 13 pt narrower than the left half: outside the 8 pt second-press check.
        let cells = CGRect(x: 0, y: 6, width: 707, height: 794)
        history.begin(id: 1, pid: 10, frame: original)
        history.settle(id: 1, pid: 10, frame: cells, target: left)
        XCTAssertEqual(history.isUnchanged(id: 1, pid: 10, frame: cells), true)
        XCTAssertTrue(history.isPlaced(id: 1, pid: 10, frame: cells, target: left))
        XCTAssertFalse(history.isPlaced(id: 1, pid: 10, frame: cells.offsetBy(dx: 40, dy: 0), target: left))
        // Resting where some other placement left it is not this shortcut's first press.
        XCTAssertFalse(history.isPlaced(id: 1, pid: 10, frame: cells, target: left.offsetBy(dx: 720, dy: 0)))
    }

    func testANewPlacementKeepsTheFirstFrameAndWaitsToSettleAgain() {
        var history = FrameHistory()
        history.begin(id: 1, pid: 10, frame: original)
        history.settle(id: 1, pid: 10, frame: left, target: left)
        history.begin(id: 1, pid: 10, frame: left)
        XCTAssertEqual(history.original(id: 1, pid: 10), original)
        XCTAssertNil(history.isUnchanged(id: 1, pid: 10, frame: left))
        // Another process now owns the number, so its frame replaces the old one.
        history.begin(id: 1, pid: 11, frame: left)
        XCTAssertNil(history.original(id: 1, pid: 10))
        XCTAssertEqual(history.original(id: 1, pid: 11), left)
    }

    func testSettlingNeedsASavedFrameAndPruningFollowsOwners() {
        var history = FrameHistory()
        history.settle(id: 1, pid: 10, frame: left, target: left)
        XCTAssertTrue(history.isEmpty)
        history.begin(id: 1, pid: 10, frame: original)
        history.begin(id: 2, pid: 20, frame: original)
        history.prune(owners: [1: 10, 2: 21])
        XCTAssertNotNil(history.original(id: 1, pid: 10))
        XCTAssertNil(history.original(id: 2, pid: 20))
        history.remove(id: 1)
        XCTAssertTrue(history.isEmpty)
    }
}
