import CoreGraphics

public enum Axis: Equatable {
    case horizontal
    case vertical
}

public struct Tile: Equatable {
    public var columns: Int
    public var rows: Int
    public var column: Int
    public var row: Int
    public var columnSpan: Int
    public var rowSpan: Int

    public init(columns: Int, rows: Int, column: Int, row: Int, columnSpan: Int = 1, rowSpan: Int = 1) {
        self.columns = columns
        self.rows = rows
        self.column = column
        self.row = row
        self.columnSpan = columnSpan
        self.rowSpan = rowSpan
    }
}

public enum Placement: Equatable {
    case tile(Tile)
    case centeredBand(axis: Axis, fraction: CGFloat)
    case maximize
    case center
    case nextDisplay
    case previousDisplay
    case restore
}

public struct Display: Equatable {
    public var frame: CGRect
    public var visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

public enum DragZone: Equatable {
    case left
    case right
    case top
    case bottom
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case maximize
}

public enum SnapGeometry {
    public static func frame(
        for placement: Placement,
        visible: CGRect,
        margin: CGFloat,
        fitTightly: Bool
    ) -> CGRect? {
        switch placement {
        case .tile(let tile):
            return tileFrame(tile, visible: visible, margin: margin, fitTightly: fitTightly)
        case .centeredBand(let axis, let fraction):
            return bandFrame(axis: axis, fraction: fraction, visible: visible, margin: margin, fitTightly: fitTightly)
        case .maximize:
            let outer = outerInset(margin: margin, fitTightly: fitTightly, visible: visible)
            return visible.insetBy(dx: outer, dy: outer)
        case .center, .nextDisplay, .previousDisplay, .restore:
            return nil
        }
    }

    public static func centered(
        size: CGSize,
        visible: CGRect,
        margin: CGFloat,
        fitTightly: Bool
    ) -> CGRect {
        let outer = outerInset(margin: margin, fitTightly: fitTightly, visible: visible)
        let bounds = visible.insetBy(dx: outer, dy: outer)
        let fitted = CGSize(
            width: min(size.width, max(bounds.width, 1)),
            height: min(size.height, max(bounds.height, 1))
        )
        return CGRect(
            x: bounds.midX - fitted.width / 2,
            y: bounds.midY - fitted.height / 2,
            width: fitted.width,
            height: fitted.height
        )
    }

    public static func restored(_ frame: CGRect, displays: [Display]) -> CGRect? {
        let areas = displays.map(\.visibleFrame).filter { !$0.isEmpty }
        if areas.contains(where: { $0.contains(frame) }) { return frame }
        guard let nearest = areas.min(by: { distance(from: frame, to: $0) < distance(from: frame, to: $1) }) else { return nil }
        return fitted(frame, in: nearest)
    }

    /// The display a window belongs to: the one showing most of it, or the nearest
    /// when it is off every display.
    public static func displayIndex(for window: CGRect, among displays: [Display]) -> Int? {
        func overlap(_ index: Int) -> CGFloat {
            let shared = displays[index].frame.intersection(window)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return displays.indices.max { a, b in
            let (first, second) = (overlap(a), overlap(b))
            if first != second { return first < second }
            let (farther, nearer) = (distance(from: window, to: displays[a].frame), distance(from: window, to: displays[b].frame))
            return farther != nearer ? farther > nearer : a > b
        }
    }

    /// Squared distance from the window's center to the area, zero inside it.
    private static func distance(from window: CGRect, to area: CGRect) -> CGFloat {
        let dx = max(area.minX - window.midX, window.midX - area.maxX, 0)
        let dy = max(area.minY - window.midY, window.midY - area.maxY, 0)
        return dx * dx + dy * dy
    }

    /// Moves a window that kept a larger size than requested back inside `area`,
    /// without resizing it. One that is larger than the area keeps its top-left
    /// corner in view. Nil when it overhangs by no more than a placed window may.
    public static func movedInside(_ window: CGRect, area: CGRect, tolerance: CGFloat = 4) -> CGRect? {
        guard !area.insetBy(dx: -tolerance, dy: -tolerance).contains(window) else { return nil }
        var moved = window
        moved.origin.x = max(min(window.minX, area.maxX - window.width), area.minX)
        moved.origin.y = min(max(window.minY, area.minY), area.maxY - window.height)
        return moved.origin == window.origin ? nil : moved
    }

    public static func adjacent(window: CGRect, displays: [Display], forward: Bool) -> CGRect {
        guard let index = displayIndex(for: window, among: displays) else { return window }
        let step = forward ? 1 : displays.count - 1
        let next = displays[(index + step) % displays.count]
        let source = displays[index].visibleFrame
        let dest = next.visibleFrame
        return fitted(window.offsetBy(dx: dest.minX - source.minX, dy: dest.minY - source.minY), in: dest)
    }

    private static func fitted(_ window: CGRect, in dest: CGRect) -> CGRect {
        let size = CGSize(width: min(window.width, dest.width), height: min(window.height, dest.height))
        var origin = window.origin
        origin.x = min(max(origin.x, dest.minX), dest.maxX - size.width)
        origin.y = min(max(origin.y, dest.minY), dest.maxY - size.height)
        return CGRect(origin: origin, size: size)
    }

    /// Keeps the dragged top edge and applies the pre-snap size.
    public static func unsnapped(current: CGRect, originalSize: CGSize) -> CGRect {
        var frame = current
        let top = current.maxY
        frame.size = originalSize
        frame.origin.y = top - originalSize.height
        return frame
    }

    public static func dragZone(
        at point: CGPoint,
        on screen: CGRect,
        edge: CGFloat,
        corner: CGFloat
    ) -> DragZone? {
        let leftDist = point.x - screen.minX
        let rightDist = screen.maxX - point.x
        let bottomDist = point.y - screen.minY
        let topDist = screen.maxY - point.y
        func near(_ distance: CGFloat) -> Bool {
            distance <= edge && distance >= -edge
        }
        let touchesLeft = near(leftDist)
        let touchesRight = near(rightDist)
        let touchesTop = near(topDist)
        let touchesBottom = near(bottomDist)
        guard touchesLeft || touchesRight || touchesTop || touchesBottom else { return nil }

        let alongLeft = leftDist <= corner && leftDist >= -edge
        let alongRight = rightDist <= corner && rightDist >= -edge
        let alongTop = topDist <= corner && topDist >= -edge
        let alongBottom = bottomDist <= corner && bottomDist >= -edge

        if (touchesLeft && alongTop) || (touchesTop && alongLeft) { return .topLeft }
        if (touchesLeft && alongBottom) || (touchesBottom && alongLeft) { return .bottomLeft }
        if (touchesRight && alongTop) || (touchesTop && alongRight) { return .topRight }
        if (touchesRight && alongBottom) || (touchesBottom && alongRight) { return .bottomRight }

        if touchesTop {
            let band = screen.width / 3
            if point.x >= screen.minX + band && point.x <= screen.maxX - band {
                return .maximize
            }
            return .top
        }
        if touchesBottom { return .bottom }
        if touchesLeft { return .left }
        if touchesRight { return .right }
        return nil
    }

    /// Inside a display, only that display is considered. A point just outside
    /// every display can still hit the nearest edge strip.
    public static func dragTarget(
        at point: CGPoint,
        screens: [CGRect],
        edge: CGFloat,
        corner: CGFloat
    ) -> (screen: CGRect, zone: DragZone)? {
        if let screen = screens.first(where: { $0.contains(point) }) {
            guard let zone = dragZone(at: point, on: screen, edge: edge, corner: corner) else { return nil }
            return (screen, zone)
        }
        var best: (screen: CGRect, zone: DragZone, distance: CGFloat)?
        for screen in screens {
            guard let zone = dragZone(at: point, on: screen, edge: edge, corner: corner) else { continue }
            let dx = max(screen.minX - point.x, point.x - screen.maxX, 0)
            let dy = max(screen.minY - point.y, point.y - screen.maxY, 0)
            let distance = hypot(dx, dy)
            if best == nil || distance < best!.distance {
                best = (screen, zone, distance)
            }
        }
        guard let best else { return nil }
        return (best.screen, best.zone)
    }

    private static func outerInset(margin: CGFloat, fitTightly: Bool, visible: CGRect) -> CGFloat {
        guard !fitTightly else { return 0 }
        let cap = max(0, min(visible.width, visible.height) / 4)
        return min(max(0, margin), cap)
    }

    private static func tileFrame(_ tile: Tile, visible: CGRect, margin: CGFloat, fitTightly: Bool) -> CGRect? {
        guard tile.columns > 0, tile.rows > 0, tile.columnSpan > 0, tile.rowSpan > 0 else { return nil }
        let outer = outerInset(margin: margin, fitTightly: fitTightly, visible: visible)
        let inner = min(max(0, margin), max(visible.width, visible.height))
        let usableW = visible.width - outer * 2 - inner * CGFloat(tile.columns - 1)
        let usableH = visible.height - outer * 2 - inner * CGFloat(tile.rows - 1)
        guard usableW > 1, usableH > 1 else { return visible }
        let colW = usableW / CGFloat(tile.columns)
        let rowH = usableH / CGFloat(tile.rows)
        let x = visible.minX + outer + CGFloat(tile.column) * (colW + inner)
        let y = visible.minY + outer + CGFloat(tile.row) * (rowH + inner)
        let w = colW * CGFloat(tile.columnSpan) + inner * CGFloat(max(0, tile.columnSpan - 1))
        let h = rowH * CGFloat(tile.rowSpan) + inner * CGFloat(max(0, tile.rowSpan - 1))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private static func bandFrame(
        axis: Axis,
        fraction: CGFloat,
        visible: CGRect,
        margin: CGFloat,
        fitTightly: Bool
    ) -> CGRect? {
        let outer = outerInset(margin: margin, fitTightly: fitTightly, visible: visible)
        let fraction = min(max(fraction, 0.05), 1)
        switch axis {
        case .horizontal:
            let usable = visible.width - outer * 2
            guard usable > 1 else { return visible }
            let width = usable * fraction
            let x = visible.minX + outer + (usable - width) / 2
            return CGRect(x: x, y: visible.minY + outer, width: width, height: visible.height - outer * 2)
        case .vertical:
            let usable = visible.height - outer * 2
            guard usable > 1 else { return visible }
            let height = usable * fraction
            let y = visible.minY + outer + (usable - height) / 2
            return CGRect(x: visible.minX + outer, y: y, width: visible.width - outer * 2, height: height)
        }
    }
}
