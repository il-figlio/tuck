import XCTest
@testable import TuckCore

final class EnhancedUIScopeTests: XCTestCase {
    func testPreviouslyEnabledModeSurroundsOnlyTheFrameWritesAndIsRestoredSynchronously() {
        var state = true, events: [String] = []
        let result = EnhancedUIScope.perform(eligible: true, sameTarget: { true }, current: { state },
            writable: { true }, set: { state = $0; events.append($0 ? "enable" : "disable"); return true },
            writeFrame: { XCTAssertFalse(state); events.append("frame") })
        XCTAssertTrue(state)
        XCTAssertEqual(result, .restored)
        XCTAssertEqual(events, ["disable","frame","enable"])
    }

    func testIneligiblePreviouslyOffUnknownAndUnwritableTargetsKeepTheirOwnMode() {
        for (eligible, state, mutable) in [(false, true as Bool?, true), (true,false,true), (true,nil,true), (true,true,false)] {
            var reads = 0, frames = 0
            let result = EnhancedUIScope.perform(eligible: eligible, sameTarget: { true }, current: { reads += 1; return state },
                writable: { mutable }, set: { _ in XCTFail("Unexpected accessibility change"); return false },
                writeFrame: { frames += 1 })
            XCTAssertEqual(result, .unchanged)
            XCTAssertEqual(frames,1)
            if !eligible { XCTAssertEqual(reads,0) }
        }
    }

    func testPossiblyDeliveredDisableAndTemporaryRestoreFailureRecoverInSameCall() {
        var state = true, updates: [Bool] = []
        let result = EnhancedUIScope.perform(eligible:true,sameTarget:{true},current:{state},writable:{true},set:{ value in
            updates.append(value)
            if updates.count != 2 { state = value }
            return false // timeout is ambiguous
        },writeFrame:{ XCTAssertFalse(state) })
        XCTAssertEqual(result,.restored)
        XCTAssertEqual(updates,[false,true,true])
        XCTAssertTrue(state)
    }

    func testUnconfirmedDisableRestoresOriginalStateBeforeTheOrdinaryFrameWrite() {
        var order: [String] = []
        let result = EnhancedUIScope.perform(eligible: true, sameTarget: { true }, current: { true },
            writable: { true }, set: { value in order.append(value ? "enable" : "disable"); return !value },
            writeFrame: { order.append("frame") })
        XCTAssertEqual(result, .suppressionUnconfirmed)
        XCTAssertEqual(order, ["disable", "enable", "frame"])
    }

    func testUnrecoverableRestoreIsReportedAndWorkRemainsBounded() {
        var attempts = 0, state = true
        let result = EnhancedUIScope.perform(eligible:true,sameTarget:{true},current:{state},writable:{true},set:{value in
            attempts += 1
            if !value { state = false }
            return !value
        },writeFrame:{})
        XCTAssertEqual(result,.restoreFailed)
        XCTAssertEqual(attempts,3)
    }

    func testUnconfirmedDisableAndFailedRestoreDoesNotFallBackToAnOrdinaryWrite() {
        var first = true, reads = 0, writes: [Bool] = []
        let result = EnhancedUIScope.perform(eligible: true, sameTarget: { true }, current: {
            reads += 1
            if first { first = false; return true }
            return nil
        }, writable: { true }, set: { value in writes.append(value); return false },
           writeFrame: { XCTFail("Cannot snap with unknown accessibility state") })
        XCTAssertEqual(result, .restoreFailed)
        XCTAssertEqual(writes, [false, true, true])
        XCTAssertEqual(reads, 4)
    }

    func testExitedOriginalProcessReceivesNeitherFrameNorRestoreInReplacement() {
        var alive = true, changes: [Bool] = []
        let result = EnhancedUIScope.perform(eligible:true,sameTarget:{alive},current:{true},writable:{true},set:{value in
            changes.append(value); alive = false; return true
        },writeFrame:{ XCTFail("Original process exited") })
        XCTAssertEqual(result,.targetExited)
        XCTAssertEqual(changes,[false])
        let alreadyGone = EnhancedUIScope.perform(eligible:true,sameTarget:{false},current:{XCTFail(); return nil},writable:{false},
            set:{_ in XCTFail(); return false},writeFrame:{ XCTFail() })
        XCTAssertEqual(alreadyGone,.targetExited)
    }
}
