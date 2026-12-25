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
        }, size: { frame.size = self.right.size })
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

    func testGrowingMoveResizesOnlyAfterTheMoveSettles() {
        // Cocoa coordinates: a floating window below the top must move up and grow to the left half.
        let screen = CGRect(x: 0, y: 0, width: 3440, height: 1332)
        let left = CGRect(x: 0, y: 0, width: 1720, height: 1332)
        let floating = CGRect(x: 300, y: 532, width: 800, height: 500)
        // Model an app that applies a move later: a size written before then is
        // capped by the space below the old top edge and cancels the move.
        func snap(settling: Bool) -> CGRect {
            var frame = floating, pendingMove: CGPoint?, queue: [() -> Void] = [], done = false
            FrameWrite.apply(from: frame, to: left, within: screen, position: { pendingMove = left.origin }, size: {
                if pendingMove != nil { pendingMove = nil }
                let top = frame.maxY
                frame.size = CGSize(width: left.width, height: min(left.height, top - screen.minY))
                frame.origin.y = top - frame.height
            }, settle: settling ? { queue.append($0) } : nil, completion: { done = true })
            queue.append { if let move = pendingMove { frame.origin = CGPoint(x: move.x, y: move.y + left.height - frame.height) } }
            if settling { XCTAssertFalse(done, "size must wait for the move to settle") }
            queue.reverse() // the move lands before the delayed size write runs
            while !queue.isEmpty { queue.removeFirst()() }
            XCTAssertTrue(done)
            return frame
        }
        XCTAssertEqual(snap(settling: false).height, 1032)
        XCTAssertEqual(snap(settling: true), left)
        // Chrome drops a size write while its move animates, even when the new size
        // would fit at the old corner, so every move that also resizes waits.
        var writes: [String] = [], settled: [() -> Void] = []
        FrameWrite.apply(from: CGRect(x: 300, y: 832, width: 800, height: 500), to: left, within: screen,
                         position: { writes.append("position") }, size: { writes.append("size") },
                         settle: { settled.append($0) })
        XCTAssertEqual(writes, ["position"], "size must wait even when it fits in place")
        settled.forEach { $0() }
        XCTAssertEqual(writes, ["position", "size"])
    }

    func testMoveWaitResizesWhenTheCornerLandsAtTheLimitOrOnCancel() {
        let target = CGRect(x: 0, y: 0, width: 1720, height: 1332)
        let floating = CGRect(x: 300, y: 532, width: 800, height: 500)
        // The corner lands on the 12th read (about 0.24 s at 20 ms), as TextEdit's did.
        func run(landsAfter reads: Int?, unreadable: Bool = false,
                 current: @escaping (Int) -> Bool = { _ in true }) -> (polls: Int, result: Bool?) {
            var queue: [() -> Void] = [], polls = 0, result: Bool?
            FrameWrite.awaitMove(to: target, read: {
                polls += 1
                if unreadable { return nil }
                if let reads, polls >= reads { return CGRect(x: 0, y: 1332 - 500, width: 800, height: 500) }
                return floating
            }, schedule: { _, action in queue.append(action) }, isCurrent: { current(polls) }, then: {
                XCTAssertNil(result, "then must run once"); result = $0
            })
            while !queue.isEmpty { queue.removeFirst()() }
            return (polls, result)
        }
        let landed = run(landsAfter: 12)
        XCTAssertEqual(landed.polls, 12)
        XCTAssertEqual(landed.result, true)
        let stuck = run(landsAfter: nil)
        XCTAssertEqual(stuck.polls, 50, "1 s at 20 ms")
        XCTAssertEqual(stuck.result, true)
        XCTAssertEqual(run(landsAfter: nil, unreadable: true).polls, 50, "an unreadable window waits the full limit")
        let cancelled = run(landsAfter: nil, current: { $0 < 3 })
        XCTAssertEqual(cancelled.polls, 3)
        XCTAssertEqual(cancelled.result, false)
    }

    func testLeavingFullScreenWaitsForTheWindowsOwnFrame() {
        let full = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let own = CGRect(x: 200, y: 150, width: 800, height: 500)
        func run(_ frames: [CGRect?], current: @escaping (Int) -> Bool = { _ in true }) -> (reads: Int, calls: Int, frame: CGRect?) {
            var queue: [() -> Void] = [], reads = 0, calls = 0, result: CGRect?
            FrameWrite.awaitWindowed(leaving: full, read: {
                reads += 1
                return frames[min(reads, frames.count) - 1]
            }, schedule: { _, action in queue.append(action) }, isCurrent: { current(reads) }, then: {
                calls += 1; result = $0
            })
            while !queue.isEmpty { queue.removeFirst()() }
            return (reads, calls, result)
        }
        // Still full screen, flag cleared but not shrinking yet, animating, then settled.
        let shrinking = CGRect(x: 90, y: 60, width: 1150, height: 720)
        let left = run([nil, nil, full, full, shrinking, own, own])
        XCTAssertEqual(left.reads, 7)
        XCTAssertEqual(left.frame, own)
        XCTAssertEqual(left.calls, 1)
        let stuck = run([full])
        XCTAssertNil(stuck.frame, "never report the full-screen frame")
        XCTAssertEqual(stuck.calls, 1)
        XCTAssertEqual(run([nil]).reads, 20, "2 s at 0.1 s")
        XCTAssertEqual(run([nil, own], current: { $0 < 2 }).calls, 0, "a newer command replaces this one")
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
            }, size: { frame.size.width = max(minimum, self.right.width) })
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

    func testTerminalCellSizedFrameCountsAsPlacedOnlyOnceItHoldsAfterTheRewrite() {
        // Cocoa coordinates. Terminal keeps the top-left corner and rounds 616×743 down to whole cells.
        let wanted = CGRect(x: 16, y: 100, width: 616, height: 743)
        let cells = CGRect(x: 16, y: 106, width: 619, height: 737)
        XCTAssertFalse(FrameWrite.matches(cells, wanted))
        XCTAssertFalse(FrameWrite.settledInSteps(cells, beforeRetry: nil, wanted: wanted))
        XCTAssertTrue(FrameWrite.settledInSteps(cells, beforeRetry: cells, wanted: wanted))
        // Still moving between reads, a moved corner, or a size far off is never accepted.
        XCTAssertFalse(FrameWrite.settledInSteps(cells, beforeRetry: cells.offsetBy(dx: 30, dy: 0), wanted: wanted))
        let lowCorner = CGRect(x: 16, y: 90, width: 616, height: 743)
        XCTAssertFalse(FrameWrite.settledInSteps(lowCorner, beforeRetry: lowCorner, wanted: wanted))
        let floating = CGRect(x: 16, y: 443, width: 560, height: 400)
        XCTAssertFalse(FrameWrite.settledInSteps(floating, beforeRetry: floating, wanted: wanted))
    }
}
