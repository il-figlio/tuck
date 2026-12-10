import XCTest
@testable import TuckCore

final class LoopSnapRetryTests: XCTestCase {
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

    /// A fresh snap for the same key lands while the old retry's writes are still
    /// finishing. The old watch must report cancellation exactly once and must not
    /// disturb the replacement ticket or its pending state.
    func testNewBeginDuringDeferredRetryCancelsOldOnceAndKeepsReplacement() {
        let controller = SnapRetryController(), clock = Clock()
        let old = controller.begin(key: "w1")
        var done: (() -> Void)?
        var completions: [SnapRetryController.Completion] = []
        controller.watch(old, schedule: clock.schedule,
            matches: { false },
            retryThen: { done = $0 },
            completion: { completions.append($0) })
        clock.drain()
        XCTAssertNotNil(done, "two mismatched reads arm the deferred retry")
        XCTAssertTrue(completions.isEmpty)

        let replacement = controller.begin(key: "w1")
        done?()   // the old retry's writes finish late
        clock.drain()

        XCTAssertEqual(completions, [.cancelled], "old watch reports cancellation exactly once")
        XCTAssertTrue(controller.isCurrent(replacement), "replacement must stay current")
        XCTAssertEqual(controller.pendingCount, 1, "only the replacement remains pending")
    }

    /// Cancellation mid-watch is reported when the next scheduled check runs, the
    /// retry write never happens, and the pending state is cleaned up.
    func testCancelMidWatchReportsCancelledOnceAndCleansUp() {
        let controller = SnapRetryController(), clock = Clock()
        let ticket = controller.begin(key: "w1")
        var writes = 0
        var completions: [SnapRetryController.Completion] = []
        controller.watch(ticket, schedule: clock.schedule,
            matches: { false }, retry: { writes += 1 },
            completion: { completions.append($0) })
        clock.tick()              // first mismatching read schedules the second
        controller.cancel(key: "w1")
        clock.drain()
        XCTAssertEqual(completions, [.cancelled])
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(controller.pendingCount, 0)
    }

    /// An unavailable read ends verification instead of guessing a write is needed.
    func testUnavailableReadEndsVerificationWithoutWriting() {
        let controller = SnapRetryController(), clock = Clock()
        let ticket = controller.begin(key: "w1")
        var writes = 0
        var completions: [SnapRetryController.Completion] = []
        controller.watch(ticket, schedule: clock.schedule,
            matches: { nil }, retry: { writes += 1 },
            completion: { completions.append($0) })
        clock.drain()
        XCTAssertEqual(completions, [.unavailable])
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(controller.pendingCount, 0)
    }

    /// A read after the retry observes the post-retry state: recovery after one
    /// mismatching pair reports .matched, with the read budget fully consumed.
    func testRecoveryAfterOneRetryReportsMatchedOnce() {
        let controller = SnapRetryController(), clock = Clock()
        let ticket = controller.begin(key: "w1")
        var reads = [false, false, true], writes = 0
        var completions: [SnapRetryController.Completion] = []
        controller.watch(ticket, schedule: clock.schedule,
            matches: { reads.removeFirst() }, retry: { writes += 1 },
            completion: { completions.append($0) })
        clock.drain()
        XCTAssertEqual(completions, [.matched])
        XCTAssertEqual(writes, 1)
        XCTAssertTrue(reads.isEmpty)
        XCTAssertEqual(controller.pendingCount, 0)
    }

    /// Tickets for different keys are independent: cancelling one key must not
    /// cancel or complete a watch on another key.
    func testDifferentKeysDoNotAffectEachOther() {
        let controller = SnapRetryController(), clock = Clock()
        let t1 = controller.begin(key: "w1")
        let t2 = controller.begin(key: "w2")
        var c1: [SnapRetryController.Completion] = []
        var c2: [SnapRetryController.Completion] = []
        controller.watch(t1, schedule: clock.schedule, matches: { false },
            retry: {}, completion: { c1.append($0) })
        controller.watch(t2, schedule: clock.schedule, matches: { true },
            retry: {}, completion: { c2.append($0) })
        controller.cancel(key: "w1")
        clock.drain()
        XCTAssertEqual(c1, [.cancelled])
        XCTAssertEqual(c2, [.matched], "w2 must still match")
        XCTAssertEqual(controller.pendingCount, 0)
        XCTAssertFalse(controller.isCurrent(t2), "w2 completed and cleaned up")
    }

    /// Completion fires exactly once per watch even when a retry is in flight and an
    /// unrelated key is cancelled concurrently.
    func testCompletionFiresExactlyOnceWithConcurrentCrossKeyCancel() {
        let controller = SnapRetryController(), clock = Clock()
        let ticket = controller.begin(key: "w1")
        let other = controller.begin(key: "w9")
        var c1: [SnapRetryController.Completion] = []
        var co: [SnapRetryController.Completion] = []
        var reads = [false, false, true]
        controller.watch(ticket, schedule: clock.schedule,
            matches: { reads.removeFirst() }, retry: {},
            completion: { c1.append($0) })
        controller.watch(other, schedule: clock.schedule, matches: { false },
            retry: {}, completion: { co.append($0) })
        controller.cancel(key: "w9")
        clock.drain()
        XCTAssertEqual(c1, [.matched], "w1 recovers after one retry")
        XCTAssertEqual(co, [.cancelled])
        XCTAssertTrue(reads.isEmpty)
        XCTAssertEqual(controller.pendingCount, 0)
    }
}
