import XCTest
@testable import TuckCore

/// Edge-case coverage for `ShortcutRepeat` pairing: backwards timestamps, the
/// exact 0.5 s boundary, an interleaved different command/window, reset()
/// between presses, a slow second press via `isAtFirstPlacement`, and runs of
/// three or more presses.
final class LoopShortcutRepeatTests: XCTestCase {
    /// A same-command/same-window press whose timestamp arrives out of order
    /// (earlier than the pending press) must not re-anchor the pending press
    /// backwards. Otherwise a later, legitimate press that is within 0.5 s of
    /// the *original* pending press is measured against the older anchor, falls
    /// outside the 0.5 s window, and the repeat is dropped.
    func testBackwardsOutOfOrderPressDoesNotDiscardNewerPendingPress() {
        var repeatPress = ShortcutRepeat()
        XCTAssertFalse(repeatPress.receive(command: 1, window: 10, at: 10.0))  // pending first at 10.0
        XCTAssertFalse(repeatPress.receive(command: 1, window: 10, at: 9.8))   // out-of-order (backwards)
        // 0.4 s after the original pending press -> must still pair.
        XCTAssertTrue(repeatPress.receive(command: 1, window: 10, at: 10.4))
    }

    func testExactlyHalfSecondApartmentPairs() {
        var repeatPress = ShortcutRepeat()
        XCTAssertFalse(repeatPress.receive(command: 7, window: 3, at: 50))
        XCTAssertTrue(repeatPress.receive(command: 7, window: 3, at: 50.5))    // gap is exactly 0.5
    }

    func testDifferentCommandInBetweenCancelsPendingPress() {
        var repeatPress = ShortcutRepeat()
        XCTAssertFalse(repeatPress.receive(command: 1, window: 5, at: 0))
        XCTAssertFalse(repeatPress.receive(command: 2, window: 5, at: 0.1))    // different command re-anchors
        // Pending press is now (2, 5, 0.1); command 1 differs -> no pair.
        XCTAssertFalse(repeatPress.receive(command: 1, window: 5, at: 0.2))
    }

    func testDifferentWindowInBetweenCancelsPendingPress() {
        var repeatPress = ShortcutRepeat()
        XCTAssertFalse(repeatPress.receive(command: 1, window: 5, at: 0))
        XCTAssertFalse(repeatPress.receive(command: 1, window: 6, at: 0.1))    // different window re-anchors
        // Pending press is now (1, 6, 0.1); window 5 differs -> no pair.
        XCTAssertFalse(repeatPress.receive(command: 1, window: 5, at: 0.2))
    }

    func testResetClearsPendingPress() {
        var repeatPress = ShortcutRepeat()
        XCTAssertFalse(repeatPress.receive(command: 1, window: 5, at: 0))
        repeatPress.reset()
        XCTAssertFalse(repeatPress.receive(command: 1, window: 5, at: 0.1))    // cleared -> new pending
        XCTAssertTrue(repeatPress.receive(command: 1, window: 5, at: 0.2))     // pair
    }

    func testFirstPlacementAllowsSlowSecondPress() {
        var repeatPress = ShortcutRepeat()
        XCTAssertFalse(repeatPress.receive(command: 1, window: 5, at: 0))
        XCTAssertTrue(repeatPress.receive(command: 1, window: 5, at: 3, isAtFirstPlacement: true))
    }

    func testThreeConsecutivePressesPairInTwos() {
        var repeatPress = ShortcutRepeat()
        XCTAssertFalse(repeatPress.receive(command: 1, window: 5, at: 0))      // pending
        XCTAssertTrue(repeatPress.receive(command: 1, window: 5, at: 0.2))     // pair
        XCTAssertFalse(repeatPress.receive(command: 1, window: 5, at: 0.4))    // new pending
        XCTAssertTrue(repeatPress.receive(command: 1, window: 5, at: 0.6))     // pair
    }
}
