import CoreGraphics
import XCTest
@testable import TuckCore

final class SpacemanLayoutTests: XCTestCase {
    func testFrameVerificationAcceptsGridRoundingAndRejectsOverflow() {
        let tile = CGRect(x: 20, y: 30, width: 640, height: 500)
        let grid = CGRect(x: 21, y: 48, width: 630, height: 482)
        XCTAssertTrue(SpacemanLayout.fits(grid, in: tile))
        XCTAssertFalse(SpacemanLayout.fits(tile.insetBy(dx: -12, dy: 0), in: tile))
        XCTAssertFalse(SpacemanLayout.fits(tile.offsetBy(dx: 20, dy: 0), in: tile))
        XCTAssertFalse(SpacemanLayout.fits(CGRect(x: 20, y: 200, width: 200, height: 330), in: tile))
    }
    func testVerificationRejectsOversizeThatWouldCoverASmallGap() {
        var layout = SpacemanLayout()
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 600)
        XCTAssertTrue(layout.insert(1, in: screen, gap: 2, minimum: minimum))
        XCTAssertTrue(layout.insert(2, in: screen, gap: 2, minimum: minimum))
        let tiles = layout.frames(in: screen, gap: 2)
        let left = tiles[0].frame
        let right = tiles[1].frame
        let oversize = CGRect(x: left.minX, y: left.minY, width: left.width + 5, height: left.height)
        XCTAssertTrue(oversize.intersects(right))
        XCTAssertFalse(SpacemanLayout.fits(oversize, in: left, gap: 2))
        XCTAssertFalse(SpacemanLayout.fits(right.offsetBy(dx: -5, dy: 0), in: right, gap: 2))
        // Up to half the gap on each side leaves neighbours apart.
        XCTAssertTrue(SpacemanLayout.fits(CGRect(x: left.minX, y: left.minY, width: left.width + 1, height: left.height),
                                          in: left, gap: 2))
        XCTAssertEqual(SpacemanLayout.learnedMinimum(actual: oversize, target: left, previous: minimum, gap: 2),
                       CGSize(width: oversize.width, height: minimum.height))
    }

    func testVerificationAtZeroGapKeepsExactAndInwardGridFrames() {
        let tile = CGRect(x: 20, y: 30, width: 640, height: 500)
        XCTAssertEqual(SpacemanLayout.overflowAllowance(gap: 0), 0)
        XCTAssertEqual(SpacemanLayout.overflowAllowance(gap: -4), 0)
        XCTAssertEqual(SpacemanLayout.overflowAllowance(gap: .nan), 0)
        XCTAssertEqual(SpacemanLayout.overflowAllowance(gap: 0.4), 0)
        XCTAssertEqual(SpacemanLayout.overflowAllowance(gap: 2.5), 1.5)
        XCTAssertEqual(SpacemanLayout.overflowAllowance(gap: 12), 5)
        XCTAssertEqual(SpacemanLayout.overflowAllowance(gap: nil), 5)
        XCTAssertTrue(SpacemanLayout.fits(tile, in: tile, gap: 0))
        XCTAssertTrue(SpacemanLayout.fits(CGRect(x: 21, y: 48, width: 630, height: 482), in: tile, gap: 0))
        XCTAssertTrue(SpacemanLayout.fits(CGRect(x: 20.5, y: 30, width: 639.5, height: 499.5), in: tile, gap: 0))
        XCTAssertFalse(SpacemanLayout.fits(tile.insetBy(dx: -1, dy: 0), in: tile, gap: 0))
        XCTAssertFalse(SpacemanLayout.fits(tile.offsetBy(dx: 0, dy: 1), in: tile, gap: 0))
    }

    func testFractionalNeighboursNeverOverlapInEitherAxis() {
        for gap: CGFloat in [0, 0.4, 1, 2.5, 3] {
            for horizontal in [true, false] {
                var layout = SpacemanLayout()
                let screen = horizontal ? CGRect(x: 0.5, y: 33.5, width: 1001, height: 600.5)
                                        : CGRect(x: 0.5, y: 33.5, width: 600.5, height: 1001)
                XCTAssertTrue(layout.insert(1, in: screen, gap: gap, minimum: minimum))
                XCTAssertTrue(layout.insert(2, in: screen, gap: gap, minimum: minimum))
                let tiles = layout.frames(in: screen, gap: gap)
                let a = tiles[0].frame
                let b = tiles[1].frame
                for step in 1...20 {
                    let d = CGFloat(step) / 4   // 0.25...5pt towards the neighbour
                    let grown = horizontal ? CGRect(x: a.minX, y: a.minY, width: a.width + d, height: a.height)
                                           : CGRect(x: a.minX, y: a.minY - d, width: a.width, height: a.height + d)
                    let shifted = horizontal ? b.offsetBy(dx: -d, dy: 0) : b.offsetBy(dx: 0, dy: d)
                    let overlap = grown.intersection(b).width > 0 && grown.intersection(b).height > 0
                    if overlap { XCTAssertFalse(SpacemanLayout.fits(grown, in: a, gap: gap)) }
                    let crossed = shifted.intersection(a).width > 0 && shifted.intersection(a).height > 0
                    if crossed { XCTAssertFalse(SpacemanLayout.fits(shifted, in: b, gap: gap)) }
                    if SpacemanLayout.fits(grown, in: a, gap: gap) && SpacemanLayout.fits(shifted, in: b, gap: gap) {
                        let both = grown.intersection(shifted)
                        XCTAssertFalse(both.width > 0 && both.height > 0)
                    }
                }
            }
        }
    }

    private let minimum = CGSize(width: 320, height: 220)

    func testOpeningAndClosingRebalancesExistingBranches() {
        var layout = SpacemanLayout()
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for id in UInt32(1)...3 {
            XCTAssertTrue(layout.insert(id, in: screen, gap: 0, minimum: minimum))
        }
        var frames = Dictionary(uniqueKeysWithValues: layout.frames(in: screen, gap: 0).map { ($0.id, $0.frame) })
        XCTAssertEqual(frames[1], CGRect(x: 0, y: 450, width: 960, height: 450))
        XCTAssertEqual(frames[2], CGRect(x: 960, y: 0, width: 480, height: 900))
        XCTAssertEqual(frames[3], CGRect(x: 0, y: 0, width: 960, height: 450))

        XCTAssertTrue(layout.insert(4, in: screen, gap: 0, minimum: minimum))
        XCTAssertEqual(layout.frames(in: screen, gap: 0).map(\.frame.size),
                       Array(repeating: CGSize(width: 720, height: 450), count: 4))

        layout.remove([3, 4])
        frames = Dictionary(uniqueKeysWithValues: layout.frames(in: screen, gap: 0).map { ($0.id, $0.frame) })
        XCTAssertEqual(frames[1], CGRect(x: 0, y: 0, width: 720, height: 900))
        XCTAssertEqual(frames[2], CGRect(x: 720, y: 0, width: 720, height: 900))
        layout.remove([1])
        XCTAssertEqual(layout.frames(in: screen, gap: 0).map(\.frame), [screen])
    }

    func testCrowdedScreenRejectsInsertionAndPreservesGap() {
        var layout = SpacemanLayout()
        let screen = CGRect(x: -650, y: 50, width: 650, height: 420)
        XCTAssertTrue(layout.insert(1, in: screen, gap: 8, minimum: minimum))
        XCTAssertTrue(layout.insert(2, in: screen, gap: 8, minimum: minimum))
        XCTAssertFalse(layout.insert(3, in: screen, gap: 8, minimum: minimum))
        XCTAssertFalse(layout.insert(1, in: screen, gap: 8, minimum: minimum))
        let tiles = layout.frames(in: screen, gap: 8)
        XCTAssertEqual(tiles.map(\.id), [1, 2])
        XCTAssertEqual(tiles.map(\.frame), [
            CGRect(x: -650, y: 50, width: 321, height: 420),
            CGRect(x: -321, y: 50, width: 321, height: 420),
        ])
    }

    func testPortraitScreenSplitsAboveAndBelow() {
        var layout = SpacemanLayout()
        let screen = CGRect(x: 1440, y: -100, width: 650, height: 1000)
        XCTAssertTrue(layout.insert(1, in: screen, gap: 6, minimum: minimum))
        XCTAssertTrue(layout.insert(2, in: screen, gap: 6, minimum: minimum))
        XCTAssertEqual(layout.frames(in: screen, gap: 6).map(\.frame), [
            CGRect(x: 1440, y: 403, width: 650, height: 497),
            CGRect(x: 1440, y: -100, width: 650, height: 497),
        ])
    }

    func testLaptopLayoutMakesRoomForMinimumWidthWithGap() {
        var layout = SpacemanLayout()
        let screen = CGRect(x: 0, y: 33, width: 1470, height: 840)
        let minimums: [UInt32: CGSize] = [2: CGSize(width: 620, height: 340)]
        for id in UInt32(1)...3 {
            XCTAssertTrue(layout.insert(id, in: screen, gap: 8, minimum: minimum, windowMinimums: minimums))
        }
        let frames = Dictionary(uniqueKeysWithValues: layout.frames(in: screen, gap: 8, minimum: minimum,
                                                                     windowMinimums: minimums))
        XCTAssertEqual(frames[2], CGRect(x: 850, y: 33, width: 620, height: 840))
        XCTAssertEqual(frames[1]?.width, 842)
        XCTAssertEqual(frames[3]?.width, 842)
    }

    func testWideNewcomerCanTakeAFullRowWithoutSplittingAnExistingTile() {
        var layout = SpacemanLayout()
        let screen = CGRect(x: 0, y: 33, width: 1470, height: 840)
        let minimums: [UInt32: CGSize] = [3: CGSize(width: 1180, height: 450)]
        for id in UInt32(1)...2 {
            XCTAssertTrue(layout.insert(id, in: screen, gap: 4, minimum: minimum))
        }
        let original = layout.frames(in: screen, gap: 4).map(\.frame)
        XCTAssertTrue(layout.insert(3, in: screen, gap: 4, minimum: minimum, windowMinimums: minimums))
        XCTAssertEqual(layout.frames(in: screen, gap: 4, minimum: minimum, windowMinimums: minimums).map(\.frame), [
            CGRect(x: 0, y: 487, width: 733, height: 386),
            CGRect(x: 737, y: 487, width: 733, height: 386),
            CGRect(x: 0, y: 33, width: 1470, height: 450),
        ])
        layout.remove([3])
        XCTAssertEqual(layout.frames(in: screen, gap: 4).map(\.frame), original)
    }

    func testWideWindowsCanStackAndCapacityReturnsAfterClose() {
        var layout = SpacemanLayout()
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 840)
        let minimums = Dictionary(uniqueKeysWithValues: (UInt32(1)...3).map {
            ($0, CGSize(width: 900, height: 300))
        })
        XCTAssertTrue(layout.insert(1, in: screen, gap: 8, minimum: minimum, windowMinimums: minimums))
        XCTAssertTrue(layout.insert(2, in: screen, gap: 8, minimum: minimum, windowMinimums: minimums))
        XCTAssertFalse(layout.insert(3, in: screen, gap: 8, minimum: minimum, windowMinimums: minimums))
        XCTAssertEqual(layout.frames(in: screen, gap: 8, windowMinimums: minimums).map(\.frame.size),
                       Array(repeating: CGSize(width: 1470, height: 416), count: 2))
        layout.remove([2])
        XCTAssertTrue(layout.insert(3, in: screen, gap: 8, minimum: minimum, windowMinimums: minimums))
    }

    func testProjectionFillsSpaceAndPreservesWindowFramesOnReturn() {
        var layout = SpacemanLayout()
        let screen = CGRect(x: 0, y: 78, width: 3440, height: 1332)
        for id in UInt32(1)...3 {
            XCTAssertTrue(layout.insert(id, in: screen, gap: 0, minimum: minimum))
        }
        let original = Dictionary(uniqueKeysWithValues: layout.frames(in: screen, gap: 0).map { ($0.id, $0.frame) })
        for id in UInt32(1)...3 {
            let visible = layout.frames(in: screen, gap: 0, excluding: [id])
            XCTAssertEqual(Set(visible.map(\.id)), Set(original.keys).subtracting([id]))
            XCTAssertEqual(visible.map(\.frame.size), Array(repeating: CGSize(width: 1720, height: 1332), count: 2))
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: layout.frames(in: screen, gap: 0).map { ($0.id, $0.frame) }),
                           original)
        }
    }

    func testNewWindowCanUseSpaceWhileAnotherWindowIsAbsent() {
        var layout = SpacemanLayout()
        let screen = CGRect(x: 0, y: 0, width: 650, height: 420)
        XCTAssertTrue(layout.insert(1, in: screen, gap: 8, minimum: minimum))
        XCTAssertTrue(layout.insert(2, in: screen, gap: 8, minimum: minimum))
        XCTAssertFalse(layout.insert(3, in: screen, gap: 8, minimum: minimum))
        XCTAssertTrue(layout.insert(3, in: screen, gap: 8, minimum: minimum, excluding: [1]))
        XCTAssertFalse(layout.insert(1, in: screen, gap: 8, minimum: minimum, excluding: [1]))
        XCTAssertFalse(layout.canFit(in: screen, gap: 8, minimum: minimum, windowMinimums: [:], excluding: []))
        XCTAssertEqual(layout.frames(in: screen, gap: 8, excluding: [1]).map(\.id), [2, 3])
        XCTAssertEqual(layout.frames(in: screen, gap: 8, excluding: [1, 2, 3]).count, 0)

        layout.remove([2])
        XCTAssertTrue(layout.canFit(in: screen, gap: 8, minimum: minimum, windowMinimums: [:], excluding: []))
        XCTAssertEqual(layout.frames(in: screen, gap: 8, minimum: minimum).map(\.id), [1, 3])
    }
}
