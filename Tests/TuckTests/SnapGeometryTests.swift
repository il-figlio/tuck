import CoreGraphics
import XCTest
@testable import TuckCore

final class SnapGeometryTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 800)

    func testShortcutModifierBits() {
        let mods = ShortcutMatch.carbonModifiers(control: true, option: true, shift: false, command: false)
        XCTAssertEqual(mods, CarbonMod.control | CarbonMod.option)
        let shortcut = Shortcut(keyCode: 123, carbonModifiers: mods)
        XCTAssertTrue(ShortcutMatch.same(shortcut, keyCode: 123, carbonModifiers: mods))
        XCTAssertFalse(ShortcutMatch.same(shortcut, keyCode: 124, carbonModifiers: mods))
        let withCommand = ShortcutMatch.carbonModifiers(control: true, option: true, shift: false, command: true)
        XCTAssertEqual(withCommand, CarbonMod.control | CarbonMod.option | CarbonMod.command)
    }

    func testHalvesWithNoMarginTileTheScreen() {
        let left = SnapGeometry.frame(for: placement("left"), visible: screen, margin: 0, fitTightly: false)
        let right = SnapGeometry.frame(for: placement("right"), visible: screen, margin: 0, fitTightly: false)
        XCTAssertEqual(left, CGRect(x: 0, y: 0, width: 720, height: 800))
        XCTAssertEqual(right, CGRect(x: 720, y: 0, width: 720, height: 800))
    }

    func testHalvesLeaveAGapAndAnOuterMargin() {
        let left = SnapGeometry.frame(for: placement("left"), visible: screen, margin: 8, fitTightly: false)!
        let right = SnapGeometry.frame(for: placement("right"), visible: screen, margin: 8, fitTightly: false)!
        XCTAssertEqual(left, CGRect(x: 8, y: 8, width: 708, height: 784))
        XCTAssertEqual(right.minX, left.maxX + 8, accuracy: 0.01)
        XCTAssertEqual(right.maxX, 1432, accuracy: 0.01)
    }

    func testFitTightlyDropsTheOuterMarginAndKeepsTheGap() {
        let left = SnapGeometry.frame(for: placement("left"), visible: screen, margin: 8, fitTightly: true)!
        XCTAssertEqual(left.minX, 0, accuracy: 0.01)
        XCTAssertEqual(left.minY, 0, accuracy: 0.01)
        XCTAssertEqual(left.height, 800, accuracy: 0.01)
        XCTAssertEqual(left.width, 716, accuracy: 0.01)
    }

    func testQuarters() {
        let topLeft = SnapGeometry.frame(for: placement("topLeft"), visible: screen, margin: 0, fitTightly: false)
        XCTAssertEqual(topLeft, CGRect(x: 0, y: 400, width: 720, height: 400))
    }

    func testThirdsAndTwoThirdsShareEdges() {
        let left = SnapGeometry.frame(for: placement("leftThird"), visible: screen, margin: 0, fitTightly: false)!
        let center = SnapGeometry.frame(for: placement("centerThird"), visible: screen, margin: 0, fitTightly: false)!
        let two = SnapGeometry.frame(for: placement("leftTwoThirds"), visible: screen, margin: 0, fitTightly: false)!
        XCTAssertEqual(left.width, 480, accuracy: 0.01)
        XCTAssertEqual(center.minX, 480, accuracy: 0.01)
        XCTAssertEqual(two.width, 960, accuracy: 0.01)
        XCTAssertEqual(two.maxX, center.maxX, accuracy: 0.01)
    }

    func testCenterTwoThirdsIsSymmetric() {
        let frame = SnapGeometry.frame(for: placement("centerTwoThirds"), visible: screen, margin: 0, fitTightly: false)!
        XCTAssertEqual(frame.width, 960, accuracy: 0.01)
        XCTAssertEqual(frame.minX, 240, accuracy: 0.01)
        XCTAssertEqual(frame.height, 800, accuracy: 0.01)
    }

    func testTopThird() {
        let frame = SnapGeometry.frame(for: placement("topThird"), visible: screen, margin: 0, fitTightly: false)!
        XCTAssertEqual(frame.minY, 800.0 * 2.0 / 3.0, accuracy: 0.01)
        XCTAssertEqual(frame.height, 800.0 / 3.0, accuracy: 0.01)
        XCTAssertEqual(frame.width, 1440, accuracy: 0.01)
    }

    func testMaximizeInsetsByTheMargin() {
        let frame = SnapGeometry.frame(for: placement("maximize"), visible: screen, margin: 10, fitTightly: false)!
        XCTAssertEqual(frame, screen.insetBy(dx: 10, dy: 10))
    }

    func testCenterShrinksAWindowThatDoesNotFit() {
        let frame = SnapGeometry.centered(size: CGSize(width: 2000, height: 400), visible: screen, margin: 0, fitTightly: false)
        XCTAssertEqual(frame.width, 1440, accuracy: 0.01)
        XCTAssertEqual(frame.height, 400, accuracy: 0.01)
        XCTAssertEqual(frame.midX, 720, accuracy: 0.01)
    }

    func testRestoreAfterUnplugUsesNearestWorkAreaAndPreservesSizeWhenPossible() {
        let work = CGRect(x: -1200, y: 45, width: 1200, height: 700)
        let displays = [Display(frame: screen, visibleFrame: screen),
                        Display(frame: CGRect(x: -1200, y: 0, width: 1200, height: 800), visibleFrame: work)]
        let original = CGRect(x: -2300, y: 100, width: 600, height: 410)
        XCTAssertEqual(SnapGeometry.restored(original, displays: displays), CGRect(x: -1200, y: 100, width: 600, height: 410))
        XCTAssertEqual(SnapGeometry.restored(CGRect(x: -2300, y: -80, width: 1600, height: 950), displays: displays), work)
        let visible = CGRect(x: -804, y: 76, width: 770, height: 658)
        XCTAssertEqual(SnapGeometry.restored(visible, displays: displays), visible)
        XCTAssertNil(SnapGeometry.restored(original, displays: []))
    }

    func testNextDisplayClampsOntoTheDestination() {
        let displays = [
            Display(frame: screen, visibleFrame: screen),
            Display(frame: CGRect(x: 1440, y: 0, width: 1000, height: 700), visibleFrame: CGRect(x: 1440, y: 0, width: 1000, height: 700)),
        ]
        let window = CGRect(x: 100, y: 50, width: 1200, height: 800)
        let moved = SnapGeometry.adjacent(window: window, displays: displays, forward: true)
        XCTAssertEqual(moved.width, 1000, accuracy: 0.01)
        XCTAssertEqual(moved.height, 700, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(moved.minX, 1440)
        XCTAssertLessThanOrEqual(moved.maxX, 2440)
    }

    func testPreviousDisplayWraps() {
        let displays = [
            Display(frame: CGRect(x: 0, y: 0, width: 100, height: 100), visibleFrame: CGRect(x: 0, y: 0, width: 100, height: 100)),
            Display(frame: CGRect(x: 100, y: 0, width: 100, height: 100), visibleFrame: CGRect(x: 100, y: 0, width: 100, height: 100)),
        ]
        let window = CGRect(x: 10, y: 10, width: 40, height: 40)
        let moved = SnapGeometry.adjacent(window: window, displays: displays, forward: false)
        XCTAssertEqual(moved.minX, 110, accuracy: 0.01)
    }

    /// Sorted by x as the app does, so the wrong fallback picks the left display.
    private let sideBySide = [
        Display(frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055)),
        Display(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 870)),
    ]

    func testAWindowHangingOffTheBottomStaysWithItsOwnDisplay() {
        let hanging = CGRect(x: 300, y: -560, width: 800, height: 700)
        XCTAssertEqual(SnapGeometry.adjacent(window: hanging, displays: sideBySide, forward: true).maxX, -820)
        XCTAssertEqual(SnapGeometry.displayIndex(for: hanging, among: sideBySide), 1)
    }

    func testDisplayIsTheLargestOverlapThenTheNearest() {
        func index(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 400) -> Int? {
            SnapGeometry.displayIndex(for: CGRect(x: x, y: y, width: width, height: 300), among: sideBySide)
        }
        XCTAssertEqual(index(-300, 100), 0)
        XCTAssertEqual(index(-100, 100), 1)
        // The center is above the right display, but only the left one shows any of it.
        XCTAssertEqual(index(-350, 1000, 800), 0)
        XCTAssertEqual(index(1700, 1200), 1, "off every display")
        XCTAssertEqual(index(-2600, -900), 0, "off every display")
        XCTAssertEqual(index(-200, 100), 0, "an even split keeps display order")
        XCTAssertNil(SnapGeometry.displayIndex(for: .zero, among: []))
    }

    func testAWindowThatRefusesToShrinkMovesInsideWithoutResizing() {
        let area = CGRect(x: 0, y: 40, width: 1440, height: 830)
        func moved(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect? {
            SnapGeometry.movedInside(CGRect(x: x, y: y, width: width, height: height), area: area)
        }
        // Right third of 1440 with a 1000 pt minimum, then a bottom half that stays 600 tall.
        XCTAssertEqual(moved(960, 40, 1000, 830), CGRect(x: 440, y: 40, width: 1000, height: 830))
        XCTAssertEqual(moved(0, -145, 1440, 600), CGRect(x: 0, y: 40, width: 1440, height: 600))
        // Larger than the display: the top-left corner stays reachable.
        XCTAssertEqual(moved(960, -200, 1600, 1070), CGRect(x: 0, y: -200, width: 1600, height: 1070))
        XCTAssertNil(moved(720, 40, 720, 830))
        XCTAssertNil(moved(723, 37, 720, 830), "within the placement tolerance")
        XCTAssertNil(moved(0, -200, 1600, 1070), "already as far inside as it can be")
    }

    func testUnsnapKeepsTheTopEdge() {
        let current = CGRect(x: 40, y: 10, width: 800, height: 500)
        let frame = SnapGeometry.unsnapped(current: current, originalSize: CGSize(width: 300, height: 200))
        XCTAssertEqual(frame, CGRect(x: 40, y: 310, width: 300, height: 200))
    }

    func testDragZones() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        XCTAssertEqual(SnapGeometry.dragZone(at: CGPoint(x: 4, y: 400), on: screen, edge: 8, corner: 140), .left)
        XCTAssertEqual(SnapGeometry.dragZone(at: CGPoint(x: 4, y: 790), on: screen, edge: 8, corner: 140), .topLeft)
        XCTAssertEqual(SnapGeometry.dragZone(at: CGPoint(x: 4, y: 700), on: screen, edge: 8, corner: 140), .topLeft)
        XCTAssertEqual(SnapGeometry.dragZone(at: CGPoint(x: 4, y: 640), on: screen, edge: 8, corner: 140), .left)
        XCTAssertEqual(SnapGeometry.dragZone(at: CGPoint(x: 500, y: 796), on: screen, edge: 8, corner: 140), .maximize)
        XCTAssertEqual(SnapGeometry.dragZone(at: CGPoint(x: 200, y: 796), on: screen, edge: 8, corner: 140), .top)
        XCTAssertEqual(SnapGeometry.dragZone(at: CGPoint(x: 996, y: 4), on: screen, edge: 8, corner: 140), .bottomRight)
        XCTAssertNil(SnapGeometry.dragZone(at: CGPoint(x: 500, y: 400), on: screen, edge: 8, corner: 140))
    }

    func testInsideAScreenDoesNotHitTheNeighbor() {
        let screens = [
            CGRect(x: 0, y: 0, width: 1000, height: 800),
            CGRect(x: 1000, y: 0, width: 800, height: 800),
        ]
        XCTAssertNil(SnapGeometry.dragTarget(at: CGPoint(x: 500, y: 400), screens: screens, edge: 8, corner: 80))
        let hit = SnapGeometry.dragTarget(at: CGPoint(x: 996, y: 400), screens: screens, edge: 8, corner: 80)
        XCTAssertEqual(hit?.zone, .right)
        XCTAssertEqual(hit?.screen, screens[0])
    }

    func testDefaultShortcutsAreUnique() {
        let shortcuts = Catalog.all.map(\.defaultShortcut)
        XCTAssertEqual(Set(shortcuts).count, shortcuts.count)
        XCTAssertEqual(Keys.shortcutText(placementCommand("left").defaultShortcut), "⌃⌥←")
        XCTAssertEqual(Keys.shortcutText(placementCommand("maximize").defaultShortcut), "⌃⌥↩")
        XCTAssertEqual(Keys.shortcutText(placementCommand("nextDisplay").defaultShortcut), "⌃⌥⌘→")
    }

    private func placement(_ id: String) -> Placement {
        Catalog.command(id: id)!.placement
    }

    private func placementCommand(_ id: String) -> Command {
        Catalog.command(id: id)!
    }
}
