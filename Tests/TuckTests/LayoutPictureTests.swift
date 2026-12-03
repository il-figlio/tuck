import CoreGraphics
import XCTest
@testable import TuckCore

final class LayoutPictureTests: XCTestCase {
    func testLeftHalfFillsTheLeftCells() {
        let picture = LayoutPicture.make(for: placement("left"))
        XCTAssertEqual(picture.widthLabel, "½")
        XCTAssertNil(picture.heightLabel)
        for row in 0..<LayoutPicture.rows {
            for column in 0..<LayoutPicture.columns {
                XCTAssertEqual(picture.isActive(column: column, row: row), column < 6)
            }
        }
    }

    func testTopHalfFillsTheUpperCells() {
        let picture = LayoutPicture.make(for: placement("top"))
        XCTAssertNil(picture.widthLabel)
        XCTAssertEqual(picture.heightLabel, "½")
        for row in 0..<LayoutPicture.rows {
            XCTAssertEqual(picture.isActive(column: 0, row: row), row < 3)
        }
    }

    func testTopLeftQuarter() {
        let picture = LayoutPicture.make(for: placement("topLeft"))
        XCTAssertEqual(picture.widthLabel, "½")
        XCTAssertEqual(picture.heightLabel, "½")
        XCTAssertTrue(picture.isActive(column: 0, row: 0))
        XCTAssertFalse(picture.isActive(column: 6, row: 0))
        XCTAssertFalse(picture.isActive(column: 0, row: 3))
    }

    func testThirdsAndTwoThirds() {
        let left = LayoutPicture.make(for: placement("leftThird"))
        let two = LayoutPicture.make(for: placement("leftTwoThirds"))
        XCTAssertEqual(left.widthLabel, "⅓")
        XCTAssertEqual(two.widthLabel, "⅔")
        XCTAssertTrue(left.isActive(column: 3, row: 0))
        XCTAssertFalse(left.isActive(column: 4, row: 0))
        XCTAssertTrue(two.isActive(column: 7, row: 0))
        XCTAssertFalse(two.isActive(column: 8, row: 0))
    }

    func testLeftDragDotsStayOnTheMiddleOfTheLeftEdge() {
        let dots = ActivationDots.make(zone: .left, edge: 8, corner: 140)
        var count = 0
        for row in 0..<ActivationDots.rows {
            for column in 0..<ActivationDots.columns where dots.isActive(column: column, row: row) {
                XCTAssertEqual(column, 0)
                XCTAssertGreaterThan(row, 0)
                XCTAssertLessThan(row, ActivationDots.rows - 1)
                count += 1
            }
        }
        XCTAssertGreaterThanOrEqual(count, 3)
    }

    func testMaximizeDotsAreTheMiddleOfTheTopEdge() {
        let dots = ActivationDots.make(zone: .maximize, edge: 8, corner: 140)
        var count = 0
        for row in 0..<ActivationDots.rows {
            for column in 0..<ActivationDots.columns where dots.isActive(column: column, row: row) {
                XCTAssertEqual(row, 0)
                XCTAssertGreaterThan(column, 2)
                XCTAssertLessThan(column, ActivationDots.columns - 3)
                count += 1
            }
        }
        XCTAssertGreaterThanOrEqual(count, 3)
    }

    func testThirdsHaveNoDragDots() {
        let dots = ActivationDots.make(zone: nil)
        XCTAssertFalse(dots.active.contains(true))
    }

    private func placement(_ id: String) -> Placement {
        Catalog.command(id: id)!.placement
    }
}
