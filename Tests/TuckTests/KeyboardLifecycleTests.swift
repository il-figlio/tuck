import XCTest
@testable import TuckCore

final class KeyboardLifecycleTests: XCTestCase {
    func testShiftOptionFoldsKeepTheirPresetsAndPairOnlyWithinOneWindow() throws {
        var repeatPress = ShortcutRepeat()
        for (id, first, second) in [(UInt32(201), "left", "leftThird"), (202, "right", "rightThird"),
                                    (203, "middleThird", "bottom"), (204, "maximize", "top")] {
            let pair = try XCTUnwrap(Catalog.fold(hotkeyID: id))
            XCTAssertEqual(pair.first.id, first)
            XCTAssertEqual(pair.second.id, second)
            XCTAssertFalse(repeatPress.receive(command: id, window: 1, at: 1))
            XCTAssertFalse(repeatPress.receive(command: id, window: 2, at: 1.1))
            XCTAssertTrue(repeatPress.receive(command: id, window: 2, at: 1.2))
        }
    }

    func testRepeatPresetsPairDistinctPressesOnTheSameWindow() throws {
        let presets = ["left": "leftThird", "right": "rightThird", "top": "centerThird", "bottom": "maximize"]
        for (base, alternate) in presets {
            let command = try XCTUnwrap(Catalog.command(id: base))
            XCTAssertEqual(Catalog.repeatedShortcut(for: command)?.id, alternate)
            var repeatPress = ShortcutRepeat()
            XCTAssertFalse(repeatPress.receive(command: command.hotkeyID, window: 10, at: 0))
            XCTAssertTrue(repeatPress.receive(command: command.hotkeyID, window: 10, at: 0.5))
            XCTAssertFalse(repeatPress.receive(command: command.hotkeyID, window: 10, at: 0.6))
            XCTAssertFalse(repeatPress.receive(command: command.hotkeyID, window: 11, at: 0.7))
            XCTAssertFalse(repeatPress.receive(command: command.hotkeyID, window: 11, at: 1.3))
            repeatPress.reset()
            XCTAssertFalse(repeatPress.receive(command: command.hotkeyID, window: 11, at: 1.4))
            XCTAssertFalse(repeatPress.receive(command: 999, window: 11, at: 1.5))
            XCTAssertFalse(repeatPress.receive(command: command.hotkeyID, window: 11, at: 1.6))
        }
        XCTAssertNil(Catalog.repeatedShortcut(for: try XCTUnwrap(Catalog.command(id: "leftThird"))))
    }

    func testSettledFirstPlacementAllowsSlowerSecondPress() {
        var repeatPress = ShortcutRepeat()
        XCTAssertFalse(repeatPress.receive(command: 1, window: 10, at: 0))
        XCTAssertTrue(repeatPress.receive(command: 1, window: 10, at: 1, isAtFirstPlacement: true))
        XCTAssertFalse(repeatPress.receive(command: 1, window: 10, at: 2, isAtFirstPlacement: true))
        XCTAssertFalse(repeatPress.receive(command: 1, window: 11, at: 3, isAtFirstPlacement: true))
        XCTAssertFalse(repeatPress.receive(command: 1, window: 11, at: 2.5, isAtFirstPlacement: true))
    }
    private final class Driver {
        var tap = false, carbon = false, canStart = true
        var starts = 0, stops = 0, removals = 0
        var order: [String] = []
        func maintain(_ state: inout KeyboardLifecycle, registered: Bool = true, trusted: Bool = true) {
            state.maintain(registered: registered, trusted: trusted,
                removeCarbon: { self.order.append("removeCarbon"); self.carbon = false; self.removals += 1 },
                stopTap: { self.order.append("stopTap"); self.tap = false; self.stops += 1 },
                startOrRecoverTap: {
                    XCTAssertFalse(self.carbon, "Carbon must be gone before any tap is enabled")
                    self.order.append("tap")
                    if !self.tap { self.starts += 1 }
                    self.tap = self.canStart
                    return self.tap
                },
                startCarbon: {
                    XCTAssertFalse(self.tap, "Failed or revoked taps must be stopped before fallback")
                    self.order.append("carbon"); self.carbon = true
                })
        }
    }

    func testHealthyTapIsNotTornDownOnMaintenance() {
        let driver = Driver()
        var state = KeyboardLifecycle()
        driver.maintain(&state)
        driver.maintain(&state)
        XCTAssertEqual(state.backend, .tap)
        XCTAssertEqual(driver.starts, 1)
        XCTAssertEqual(driver.stops, 0)
    }

    func testFailedTapFallsBackAndRecoveryRemovesCarbonFirst() {
        let driver = Driver()
        var state = KeyboardLifecycle()
        driver.canStart = false
        driver.maintain(&state)
        XCTAssertEqual(state.backend, .carbon)
        XCTAssertEqual(driver.order, ["removeCarbon", "tap", "stopTap", "carbon"])
        driver.canStart = true
        driver.order = []
        driver.maintain(&state)
        XCTAssertEqual(driver.order, ["removeCarbon", "tap"])
        XCTAssertTrue(driver.tap)
        XCTAssertFalse(driver.carbon)
        XCTAssertEqual(state.backend, .tap)
    }

    func testRevocationStopsTapWithoutAttemptingToEnableIt() {
        let driver = Driver()
        var state = KeyboardLifecycle()
        driver.maintain(&state)
        driver.order = []
        driver.maintain(&state, trusted: false)
        XCTAssertEqual(driver.order, ["stopTap", "carbon"])
        XCTAssertFalse(driver.tap)
        XCTAssertEqual(state.backend, .carbon)
        driver.maintain(&state, trusted: true)
        XCTAssertEqual(state.backend, .tap)
        XCTAssertFalse(driver.carbon)
    }

    func testUnregisterClearsEitherBackendAndRepeatedStopIsSafe() {
        for trusted in [false, true] {
            let driver = Driver()
            var state = KeyboardLifecycle()
            driver.maintain(&state, trusted: trusted)
            driver.maintain(&state, registered: false, trusted: trusted)
            driver.maintain(&state, registered: false, trusted: trusted)
            XCTAssertFalse(driver.tap)
            XCTAssertFalse(driver.carbon)
            XCTAssertEqual(state.backend, .stopped)
            driver.maintain(&state)
            XCTAssertEqual(state.backend, .tap)
        }
    }

    func testInvalidTapCanBeReplacedOrFallBack() {
        let driver = Driver()
        var state = KeyboardLifecycle()
        driver.maintain(&state)
        driver.tap = false
        driver.maintain(&state)
        XCTAssertEqual(driver.starts, 2)
        XCTAssertEqual(state.backend, .tap)
        driver.canStart = false
        driver.maintain(&state)
        XCTAssertEqual(state.backend, .carbon)
    }

    func testCarbonDuplicatesAreSuppressedUntilReleaseAndResetRearms() {
        var state = KeyboardPressState()
        XCTAssertTrue(state.receive(1, pressed: true))
        XCTAssertFalse(state.receive(1, pressed: true))
        XCTAssertTrue(state.receive(2, pressed: true))
        XCTAssertFalse(state.receive(1, pressed: false))
        XCTAssertTrue(state.receive(1, pressed: true))
        state.reset()
        XCTAssertTrue(state.receive(1, pressed: true))
        XCTAssertFalse(state.receive(99, pressed: false))
    }

    func testRapidPhysicalCommandsAreNeverTimeDebounced() {
        var router = ShortcutRouter()
        let presses = [false, false, true, false, true, false]
        let actions = presses.map { router.receive(keyCode: 123, isRepeat: $0, command: 1) }
        // Physical release/press is not an OS autorepeat.
        XCTAssertEqual(actions, [.deliver(1), .deliver(1), .consume, .deliver(1), .consume, .deliver(1)])
    }

    func testHeldShortcutNeverReachesTheFrontApp() {
        var router = ShortcutRouter()
        XCTAssertEqual(router.receive(keyCode: 8, isRepeat: false, command: 22), .deliver(22))
        XCTAssertEqual(router.receive(keyCode: 8, isRepeat: true, command: 22), .consume)
        // Option lifts first: the repeat no longer matches, and would read as Control-C.
        XCTAssertEqual(router.receive(keyCode: 8, isRepeat: true, command: nil), .consume)
        // Adding the modifiers to a key that is already held is not a press either.
        router.reset()
        XCTAssertEqual(router.receive(keyCode: 8, isRepeat: true, command: 22), .consume)
    }

    func testOrdinaryKeysAndTheirRepeatsPass() {
        var router = ShortcutRouter()
        XCTAssertEqual(router.receive(keyCode: 0, isRepeat: false, command: nil), .pass)
        XCTAssertEqual(router.receive(keyCode: 0, isRepeat: true, command: nil), .pass)
        // Pressing the shortcut's key again on its own ends the held shortcut.
        _ = router.receive(keyCode: 8, isRepeat: false, command: 22)
        XCTAssertEqual(router.receive(keyCode: 0, isRepeat: true, command: nil), .pass)
        XCTAssertEqual(router.receive(keyCode: 8, isRepeat: false, command: nil), .pass)
        XCTAssertEqual(router.receive(keyCode: 8, isRepeat: true, command: nil), .pass)
    }
}
