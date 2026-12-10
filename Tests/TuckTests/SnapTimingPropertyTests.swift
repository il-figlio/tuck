import XCTest
@testable import TuckCore

/// Drives FrameWrite, ShortcutRepeat and SnapRetryController the way the app does,
/// against a simulated window whose moves animate, across app timings and press rhythms.
final class SnapTimingPropertyTests: XCTestCase {
    private final class Clock {
        var now: TimeInterval = 0
        private var queue: [(at: TimeInterval, order: Int, action: () -> Void)] = []
        private var order = 0
        func after(_ delay: TimeInterval, _ action: @escaping () -> Void) {
            order += 1
            queue.append((now + delay, order, action))
        }
        func run(until end: TimeInterval) {
            while let i = queue.indices.min(by: { (queue[$0].at, queue[$0].order) < (queue[$1].at, queue[$1].order) }),
                  queue[i].at <= end {
                let next = queue.remove(at: i)
                now = next.at
                next.action()
            }
            now = end
        }
    }

    /// What an app does with a size write that arrives while its move is still animating.
    private enum MidMoveSize: CaseIterable { case dropped, cappedAtCurrentCorner, applied }

    private final class Window {
        let clock: Clock, visible: CGRect, slowestMove: TimeInterval, midMove: MidMoveSize
        var size: CGSize
        var target: CGPoint, from: CGPoint, started: TimeInterval = -100, duration: TimeInterval = 0
        init(clock: Clock, visible: CGRect, frame: CGRect, slowestMove: TimeInterval, midMove: MidMoveSize) {
            self.clock = clock; self.visible = visible; self.slowestMove = slowestMove; self.midMove = midMove
            size = frame.size
            target = CGPoint(x: frame.minX, y: frame.maxY)
            from = target
        }
        var moving: Bool { clock.now - started < duration }
        var corner: CGPoint {
            guard duration > 0 else { return target }
            let p = min(1, max(0, (clock.now - started) / duration))
            return CGPoint(x: from.x + (target.x - from.x) * p, y: from.y + (target.y - from.y) * p)
        }
        var onScreen: CGRect { CGRect(x: corner.x, y: corner.y - size.height, width: size.width, height: size.height) }
        func move(to point: CGPoint) {
            from = corner
            target = point
            started = clock.now
            // Short moves animate briefly; a full-screen move takes the app's slowest time.
            duration = slowestMove * min(1, hypot(point.x - from.x, point.y - from.y) / 400)
        }
        func resize(to wanted: CGSize) {
            let anchor: CGPoint
            switch (moving, midMove) {
            case (true, .dropped): return
            case (true, .cappedAtCurrentCorner): anchor = corner
            default: anchor = target
            }
            size = CGSize(width: min(wanted.width, visible.maxX - anchor.x),
                          height: min(wanted.height, anchor.y - visible.minY))
        }
    }

    private final class Snapper {
        let clock: Clock, window: Window, visible: CGRect
        let retries = SnapRetryController()
        var pairing = ShortcutRepeat()
        var earlySizeWrites = 0
        init(clock: Clock, window: Window, visible: CGRect) { self.clock = clock; self.window = window; self.visible = visible }

        func frame(_ id: String) -> CGRect {
            SnapGeometry.frame(for: Catalog.command(id: id)!.placement, visible: visible, margin: 0, fitTightly: false)!.integral
        }
        static func near(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat) -> Bool {
            abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance
                && abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
        }

        /// Returns the layout the press selected.
        func press(_ id: String) -> String {
            let command = Catalog.command(id: id)!
            let current = window.onScreen
            var selected = command
            if let alternate = Catalog.repeatedShortcut(for: command),
               pairing.receive(command: command.hotkeyID, window: 1, at: clock.now,
                               isAtFirstPlacement: Self.near(frame(id), current, 8)) {
                selected = alternate
            }
            setFrame(frame(selected.id), from: current)
            return selected.id
        }

        private func write(_ rect: CGRect, from current: CGRect?, settle: @escaping (@escaping () -> Void) -> Void,
                           then: @escaping () -> Void) {
            FrameWrite.apply(from: current, to: rect, within: visible,
                             position: { self.window.move(to: CGPoint(x: rect.minX, y: rect.maxY)) },
                             size: {
                                 let w = self.window
                                 // Within a point of the corner counts as landed, as in FrameWrite.
                                 if w.target == CGPoint(x: rect.minX, y: rect.maxY),
                                    hypot(w.corner.x - w.target.x, w.corner.y - w.target.y) >= 1 { self.earlySizeWrites += 1 }
                                 self.window.resize(to: rect.size)
                             }, settle: settle, completion: then)
        }
        private func awaitMove(_ rect: CGRect, _ work: SnapRetryController.Ticket, then: @escaping (Bool) -> Void) {
            FrameWrite.awaitMove(to: rect, read: { self.window.onScreen }, schedule: { self.clock.after($0, $1) },
                                 isCurrent: { self.retries.isCurrent(work) }, then: then)
        }
        private func setFrame(_ rect: CGRect, from current: CGRect) {
            let work = retries.begin(key: "w1")
            write(rect, from: current, settle: { size in
                self.awaitMove(rect, work) { if $0 { size() } }
            }, then: {
                var observed: CGRect?
                self.retries.watch(work, schedule: { self.clock.after($0, $1) }, matches: {
                    observed = self.window.onScreen
                    return Self.near(observed!, rect, 4)
                }, retryThen: { done in
                    self.write(rect, from: observed, settle: { size in
                        self.awaitMove(rect, work) { if $0 { size() } else { done() } }
                    }, then: done)
                })
            })
        }
    }

    private let visible = CGRect(x: 0, y: 78, width: 1470, height: 845)

    private func run(midMove: MidMoveSize, slowestMove: TimeInterval, gap: TimeInterval, presses: Int,
                     start: String, key: String) -> (final: CGRect, wanted: CGRect, selected: [String], snapper: Snapper) {
        let clock = Clock()
        let probe = Snapper(clock: clock, window: Window(clock: clock, visible: visible, frame: .zero, slowestMove: 0, midMove: .applied), visible: visible)
        let window = Window(clock: clock, visible: visible, frame: probe.frame(start), slowestMove: slowestMove, midMove: midMove)
        let snapper = Snapper(clock: clock, window: window, visible: visible)
        var selected: [String] = []
        for i in 0..<presses { clock.after(Double(i) * gap) { selected.append(snapper.press(key)) } }
        clock.run(until: Double(presses) * gap + 3)
        return (window.onScreen, snapper.frame(selected.last!), selected, snapper)
    }

    /// The window always ends where the last press asked, never one layout's position with another's size.
    func testFinalFrameMatchesTheLastPressAcrossAppTimingsAndPressRhythms() {
        var failures: [String] = []
        for midMove in MidMoveSize.allCases {
            for slowest in [0.0, 0.1, 0.25, 0.35, 0.5, 0.7, 0.9] {
                for gap in [0.1, 0.2, 0.3, 0.45, 0.6, 0.8, 1.2] {
                    for presses in 1...4 {
                        for (start, key) in [("centerThird", "top"), ("centerThird", "left"), ("maximize", "right"),
                                             ("leftThird", "top"), ("bottom", "top")] {
                            let r = run(midMove: midMove, slowestMove: slowest, gap: gap, presses: presses, start: start, key: key)
                            if !Snapper.near(r.final, r.wanted, 4) {
                                failures.append("\(midMove) move≤\(slowest)s gap \(gap)s ×\(presses) \(start)→\(key): got \(r.final), wanted \(r.wanted) \(r.selected)")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) wrong final frames, first: \(failures.prefix(5).joined(separator: "\n"))")
    }

    /// A size write that follows a move waits until the window stops at that move's corner.
    /// Tuck's retry would hide an early write, so this checks the landed test directly.
    func testSizeIsNeverWrittenWhileItsMoveAnimates() {
        var early: [String] = []
        for midMove in MidMoveSize.allCases {
            for slowest in [0.1, 0.35, 0.7, 0.9] {
                for gap in [0.1, 0.45, 1.2] {
                    for (start, key) in [("centerThird", "top"), ("maximize", "right"), ("bottom", "top"), ("leftThird", "top")] {
                        let r = run(midMove: midMove, slowestMove: slowest, gap: gap, presses: 2, start: start, key: key)
                        if r.snapper.earlySizeWrites > 0 { early.append("\(midMove) move≤\(slowest)s gap \(gap)s \(start)→\(key)") }
                    }
                }
            }
        }
        XCTAssertTrue(early.isEmpty, "\(early.count) runs wrote a size mid-move, first: \(early.prefix(5))")
    }

    /// A pair of presses selects the second preset at most once, and never twice in a row.
    func testRepeatPairingNeverSelectsTwoAlternatesInARow() {
        for slowest in [0.0, 0.35, 0.9] {
            for gap in [0.1, 0.3, 0.45, 0.6, 1.2] {
                let r = run(midMove: .dropped, slowestMove: slowest, gap: gap, presses: 4, start: "centerThird", key: "top")
                XCTAssertEqual(r.selected.first, "top")
                for (a, b) in zip(r.selected, r.selected.dropFirst()) {
                    XCTAssertFalse(a == "centerThird" && b == "centerThird", "move≤\(slowest)s gap \(gap)s: \(r.selected)")
                }
            }
        }
    }

    /// Every snap's work finishes: nothing stays pending once the presses stop.
    func testNoSnapWorkIsLeftPending() {
        for midMove in MidMoveSize.allCases {
            for gap in [0.1, 0.45, 1.2] {
                let r = run(midMove: midMove, slowestMove: 0.7, gap: gap, presses: 3, start: "centerThird", key: "top")
                XCTAssertEqual(r.snapper.retries.pendingCount, 0, "\(midMove) gap \(gap)s")
            }
        }
    }
}
