import XCTest
@testable import TuckCore

final class SnapRetryTests: XCTestCase {
    private final class Clock {
        var actions: [() -> Void] = []
        var delays: [TimeInterval] = []
        func schedule(_ delay: TimeInterval, _ action: @escaping () -> Void) {
            delays.append(delay)
            actions.append(action)
        }
        func tick() { actions.removeFirst()() }
        func drain() { while !actions.isEmpty { tick() } }
    }

    func testCompletionReportsObservedResultExactlyOnce() {
        let cases: [([Bool?], SnapRetryController.Completion, Int)] = [
            ([true], .matched, 0),
            ([nil], .unavailable, 0),
            ([false, false, true], .matched, 1),
            ([false, false, false], .mismatched, 1),
            ([false, false, nil], .unavailable, 1),
        ]
        for (values, expected, expectedWrites) in cases {
            let controller = SnapRetryController(), clock = Clock()
            let ticket = controller.begin(key: "w1")
            var reads = values, writes = 0
            var completions: [SnapRetryController.Completion] = []
            controller.watch(ticket, schedule: clock.schedule, matches: { reads.removeFirst() },
                retry: { writes += 1 }, completion: { completions.append($0) })
            XCTAssertTrue(completions.isEmpty)
            clock.drain()
            XCTAssertEqual(completions, [expected])
            XCTAssertEqual(writes, expectedWrites)
            XCTAssertTrue(reads.isEmpty)
            XCTAssertEqual(controller.pendingCount, 0)
        }
    }

    func testDeferredRetryIsReadOnlyAfterItsWritesFinish() {
        let controller = SnapRetryController(), clock = Clock()
        let ticket = controller.begin(key: "w1")
        var landed = false, finish: (() -> Void)?
        var completions: [SnapRetryController.Completion] = []
        controller.watch(ticket, schedule: clock.schedule, matches: { landed },
                         retryThen: { finish = $0 }, completion: { completions.append($0) })
        clock.drain()
        XCTAssertNotNil(finish, "two mismatched reads start the retry")
        XCTAssertTrue(completions.isEmpty, "no verdict before the retry's writes finish")
        landed = true
        finish?()
        clock.drain()
        XCTAssertEqual(completions, [.matched])
        XCTAssertEqual(controller.pendingCount, 0)
    }

    func testCompletionReportsCancellationWithoutReadingOrRemovingNewWork() {
        for cancelAfterRetry in [false, true] {
            let controller = SnapRetryController(), clock = Clock()
            let ticket = controller.begin(key: "w1")
            var reads = 0
            var completions: [SnapRetryController.Completion] = []
            controller.watch(ticket, schedule: clock.schedule, matches: { reads += 1; return false },
                retry: {}, completion: { completions.append($0) })
            if cancelAfterRetry { clock.tick(); clock.tick() }
            let replacement = controller.begin(key: "w1")
            clock.drain()
            XCTAssertEqual(completions, [.cancelled])
            XCTAssertEqual(reads, cancelAfterRetry ? 2 : 0)
            XCTAssertTrue(controller.isCurrent(replacement))
        }
    }

    func testClickDoesNotCancelButFirstArmedDragDoes() {
        let controller = SnapRetryController()
        let ticket = controller.begin(key: "w1")
        for point in [CGPoint.zero, CGPoint(x: 4, y: 0)] {
            if DragRelease.shouldArm(from: .zero, to: point, alreadyArmed: false) {
                controller.cancel(key: "w1")
            }
            XCTAssertTrue(controller.isCurrent(ticket))
        }
        XCTAssertTrue(DragRelease.shouldArm(from: .zero, to: CGPoint(x: 5, y: 0), alreadyArmed: false))
        controller.cancel(key: "w1")
        XCTAssertFalse(controller.isCurrent(ticket))
        XCTAssertFalse(DragRelease.shouldArm(from: .zero, to: CGPoint(x: 20, y: 0), alreadyArmed: true))
    }

    func testMatchingReadFinishesWithoutRetry() {
        let controller = SnapRetryController(), clock = Clock()
        let ticket = controller.begin(key: "w1")
        var writes = 0
        controller.watch(ticket, schedule: clock.schedule, matches: { true }, retry: { writes += 1 })
        clock.drain()
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(controller.pendingCount, 0)
        XCTAssertEqual(clock.delays, [0.15])
    }

    func testDragReleaseRequiresTheWindowToMove() {
        let frame = CGRect(x: -600, y: 100, width: 500, height: 300)
        XCTAssertFalse(DragRelease.didMoveWindow(from: frame, to: frame))
        XCTAssertFalse(DragRelease.didMoveWindow(from: frame, to: frame.offsetBy(dx: 0.5, dy: 0)))
        let resizedFromBottom = CGRect(x: -600, y: 120, width: 520, height: 280)
        XCTAssertFalse(DragRelease.didMoveWindow(from: frame, to: resizedFromBottom))
        XCTAssertTrue(DragRelease.didMoveWindow(from: frame, to: frame.offsetBy(dx: 18, dy: -4)))
        XCTAssertTrue(DragRelease.didMoveWindow(from: frame, to: frame.offsetBy(dx: 0, dy: -12)))
    }

    func testTwoMissesAllowExactlyOneRetryAndCleanUp() {
        let controller = SnapRetryController(), clock = Clock()
        let ticket = controller.begin(key: "w1")
        var reads = 0, writes = 0, settled = 0
        controller.watch(ticket, schedule: clock.schedule, matches: { reads += 1; return false },
                         retry: { writes += 1 }, settled: { settled += 1 })
        clock.tick()
        XCTAssertEqual(writes, 0)
        clock.tick()
        XCTAssertEqual(writes, 1)
        clock.drain()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(settled, 1)
        XCTAssertEqual(controller.pendingCount, 0)
        XCTAssertEqual(clock.delays, [0.15, 0.15, 0.15])
    }

    func testUnavailableReadDoesNotTriggerAWrite() {
        let controller = SnapRetryController(), clock = Clock()
        let ticket = controller.begin(key: "w1")
        var writes = 0
        controller.watch(ticket, schedule: clock.schedule, matches: { nil }, retry: { writes += 1 })
        clock.drain()
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(controller.pendingCount, 0)
    }

    func testManualGrabCancelsRetryAfterFirstMiss() {
        let controller = SnapRetryController(), clock = Clock()
        let ticket = controller.begin(key: "w1")
        var reads = 0, writes = 0
        controller.watch(ticket, schedule: clock.schedule, matches: { reads += 1; return false }, retry: { writes += 1 })
        clock.tick()
        controller.cancel(key: "w1")
        clock.drain()
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(controller.pendingCount, 0)
    }

    func testOldWorkCannotWriteOrRemoveNewWork() {
        let controller = SnapRetryController(), clock = Clock()
        let old = controller.begin(key: "w1")
        var writes = 0
        controller.watch(old, schedule: clock.schedule, matches: { false }, retry: { writes += 1 })
        let new = controller.begin(key: "w1")
        controller.finish(old)
        clock.drain()
        XCTAssertTrue(controller.isCurrent(new))
        XCTAssertEqual(writes, 0)
        controller.finish(new)
        XCTAssertEqual(controller.pendingCount, 0)
    }

    func testCancellationAlsoInvalidatesDelayedInitialWrite() {
        let controller = SnapRetryController()
        let ticket = controller.begin(key: "w1")
        controller.cancel(key: "w1")
        XCTAssertFalse(controller.isCurrent(ticket))
    }

    func testNoOpReleasesNeverResolveWindow() {
        var resolutions = 0
        for (restore, size) in [(false, CGSize?.none), (true, nil), (false, CGSize(width: 400, height: 300))] {
            let performed = DragRelease.perform(target: nil, originalSize: size, restore: restore,
                resolve: { resolutions += 1; return 1 },
                snap: { _, _ in XCTFail("Unexpected snap") },
                unsnap: { _, _ in XCTFail("Unexpected restore") })
            XCTAssertFalse(performed)
        }
        XCTAssertEqual(resolutions, 0)
    }

    func testSnapTakesPriorityOverRestoreAndResolvesOnce() {
        var resolutions = 0, snaps = 0
        let target = CGRect(x: 0, y: 0, width: 700, height: 800)
        XCTAssertTrue(DragRelease.perform(target: target, originalSize: CGSize(width: 300, height: 200), restore: true,
            resolve: { resolutions += 1; return 42 },
            snap: { window, frame in XCTAssertEqual(window, 42); XCTAssertEqual(frame, target); snaps += 1 },
            unsnap: { _, _ in XCTFail("Snap must take priority") }))
        XCTAssertEqual(resolutions, 1)
        XCTAssertEqual(snaps, 1)
    }

    func testRestoreAndMissingWindow() {
        let size = CGSize(width: 300, height: 200)
        var restores = 0
        XCTAssertTrue(DragRelease.perform(target: nil, originalSize: size, restore: true,
            resolve: { 42 }, snap: { _, _ in XCTFail() },
            unsnap: { _, got in XCTAssertEqual(got, size); restores += 1 }))
        XCTAssertEqual(restores, 1)
        XCTAssertFalse(DragRelease.perform(target: .zero, originalSize: nil, restore: false,
            resolve: { Optional<Int>.none }, snap: { _, _ in XCTFail() }, unsnap: { _, _ in XCTFail() }))
    }
}
