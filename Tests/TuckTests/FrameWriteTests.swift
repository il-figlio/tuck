import Foundation
import XCTest
@testable import TuckCore

final class FrameWriteTests: XCTestCase {
    private let large = CGRect(x: 0, y: 0, width: 1200, height: 800)
    private let right = CGRect(x: 600, y: 0, width: 600, height: 800)

    private func writes(from current: CGRect?, to target: CGRect, resizeFirst: Bool = false) -> [String] {
        var operations: [String] = []
        FrameWrite.apply(from: current, to: target, within: large, resizeFirstWhenUnknown: resizeFirst,
                         position: { operations.append("position") }, size: { operations.append("size") })
        return operations
    }

    func testRightTileFitsWithoutASecondMoveWhenTheWindowConstrainsPosition() {
        var frame = large
        FrameWrite.apply(from: frame, to: right, within: large, position: {
            frame.origin.x = min(right.minX, large.maxX - frame.width)
        }, size: { frame.size = right.size })
        XCTAssertEqual(frame, right)
        XCTAssertEqual(writes(from: right, to: large), ["position", "size"])
    }

    func testUpperLeftAXCoordinatesAndOnlyChangedAttributes() {
        XCTAssertEqual(writes(from: large, to: large), [])
        XCTAssertEqual(writes(from: right, to: right.offsetBy(dx: -200, dy: -10)), ["position"])
        let short = CGRect(x: 0, y: 300, width: 1000, height: 500)
        XCTAssertEqual(writes(from: large, to: short), ["size"])
        XCTAssertEqual(writes(from: large, to: CGRect(x: 0, y: 0, width: 1000, height: 500)), ["size", "position"])
        let ordinary = CGRect(x: 120, y: 120, width: 480, height: 300)
        let inBounds = CGRect(x: 160, y: 160, width: 400, height: 250)
        XCTAssertEqual(writes(from: ordinary, to: inBounds), ["position", "size"])
        XCTAssertEqual(writes(from: nil, to: right), ["position", "size"])
        XCTAssertEqual(writes(from: nil, to: right, resizeFirst: true), ["size", "position"])
    }

    func testAConstrainedMinimumStillFailsVerificationAfterOneRetry() {
        let minimum = CGFloat(900)
        var frame = large, reads = 0, retries = 0
        let control = SnapRetryController()
        let ticket = control.begin(key: "owned-window")
        var queue: [() -> Void] = []
        func write() {
            FrameWrite.apply(from: frame, to: right, within: large, position: {
                frame.origin.x = min(right.minX, large.maxX - frame.width)
            }, size: { frame.size.width = max(minimum, right.width) })
        }
        write()
        var result: SnapRetryController.Completion?
        control.watch(ticket, schedule: { _, action in queue.append(action) },
                      matches: { reads += 1; return frame == self.right },
                      retry: { retries += 1; write() }, completion: { result = $0 })
        while !queue.isEmpty { queue.removeFirst()() }
        XCTAssertEqual(result, .mismatched)
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(retries, 1)
        XCTAssertEqual(frame.width, minimum)
    }

    func testLateSettlementWaitsAndReplacedOrOtherWindowWorkStaysIsolated() {
        let control = SnapRetryController()
        var queue: [() -> Void] = []
        var allowedWrites: [String] = [], result: [String: SnapRetryController.Completion] = [:]
        let a = control.begin(key: "a"), b = control.begin(key: "b")
        var aReads = 0
        control.watch(a, schedule: { _, action in queue.append(action) },
                      matches: { aReads += 1; return aReads == 2 },
                      retry: { allowedWrites.append("a") }, completion: { result["a"] = $0 })
        control.watch(b, schedule: { _, action in queue.append(action) },
                      matches: { false }, retry: { allowedWrites.append("b") }, completion: { result["b"] = $0 })
        let newerB = control.begin(key: "b")
        while !queue.isEmpty { queue.removeFirst()() }
        XCTAssertEqual(result["a"], .matched)
        XCTAssertEqual(result["b"], .cancelled)
        XCTAssertTrue(control.isCurrent(newerB))
        XCTAssertEqual(aReads, 2)
        XCTAssertTrue(allowedWrites.isEmpty)
    }
}
