import CoreGraphics

/// The cell grid Magnet shows for a command: which part of the screen the
/// window fills, plus the fraction badges beside a partial edge.
public struct LayoutPicture: Equatable {
    public static let columns = 12
    public static let rows = 6

    public enum Kind: Equatable {
        case cells
        case center
        case nextDisplay
        case previousDisplay
        case restore
    }

    public var kind: Kind
    /// Row-major, row 0 at the top of the screen.
    public var active: [Bool]
    public var widthLabel: String?
    public var heightLabel: String?
    /// Unit rect of the active area. Origin is the top-left.
    public var activeRect: CGRect

    public init(
        kind: Kind,
        active: [Bool],
        widthLabel: String?,
        heightLabel: String?,
        activeRect: CGRect
    ) {
        self.kind = kind
        self.active = active
        self.widthLabel = widthLabel
        self.heightLabel = heightLabel
        self.activeRect = activeRect
    }

    public static func make(for placement: Placement) -> LayoutPicture {
        switch placement {
        case .tile(let tile):
            let fromTop = tile.rows - tile.row - tile.rowSpan
            return cells(
                tileColumns: tile.columns,
                tileRows: tile.rows,
                column: tile.column,
                rowFromTop: fromTop,
                columnSpan: tile.columnSpan,
                rowSpan: tile.rowSpan
            )
        case .centeredBand(let axis, let fraction):
            switch axis {
            case .horizontal:
                let span = max(1, Int((CGFloat(columns) * fraction).rounded()))
                let start = max(0, (columns - span) / 2)
                return band(column: start, rowFromTop: 0, columnSpan: span, rowSpan: rows, width: fraction, height: 1)
            case .vertical:
                let span = max(1, Int((CGFloat(rows) * fraction).rounded()))
                let start = max(0, (rows - span) / 2)
                return band(column: 0, rowFromTop: start, columnSpan: columns, rowSpan: span, width: 1, height: fraction)
            }
        case .maximize:
            return cells(tileColumns: 1, tileRows: 1, column: 0, rowFromTop: 0, columnSpan: 1, rowSpan: 1)
        case .center:
            return LayoutPicture(kind: .center, active: blank(), widthLabel: nil, heightLabel: nil, activeRect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        case .nextDisplay:
            return LayoutPicture(kind: .nextDisplay, active: blank(), widthLabel: nil, heightLabel: nil, activeRect: .zero)
        case .previousDisplay:
            return LayoutPicture(kind: .previousDisplay, active: blank(), widthLabel: nil, heightLabel: nil, activeRect: .zero)
        case .restore:
            return LayoutPicture(kind: .restore, active: blank(), widthLabel: nil, heightLabel: nil, activeRect: .zero)
        }
    }

    public func isActive(column: Int, row: Int) -> Bool {
        guard column >= 0, row >= 0, column < Self.columns, row < Self.rows else { return false }
        return active[row * Self.columns + column]
    }

    private static func cells(
        tileColumns: Int,
        tileRows: Int,
        column: Int,
        rowFromTop: Int,
        columnSpan: Int,
        rowSpan: Int
    ) -> LayoutPicture {
        let col0 = columns * column / tileColumns
        let col1 = columns * (column + columnSpan) / tileColumns
        let row0 = rows * rowFromTop / tileRows
        let row1 = rows * (rowFromTop + rowSpan) / tileRows
        return filled(
            col0: col0,
            col1: col1,
            row0: row0,
            row1: row1,
            widthLabel: fractionLabel(columnSpan, tileColumns),
            heightLabel: fractionLabel(rowSpan, tileRows)
        )
    }

    private static func band(
        column: Int,
        rowFromTop: Int,
        columnSpan: Int,
        rowSpan: Int,
        width: CGFloat,
        height: CGFloat
    ) -> LayoutPicture {
        filled(
            col0: column,
            col1: column + columnSpan,
            row0: rowFromTop,
            row1: rowFromTop + rowSpan,
            widthLabel: fractionLabel(width),
            heightLabel: fractionLabel(height)
        )
    }

    private static func filled(
        col0: Int,
        col1: Int,
        row0: Int,
        row1: Int,
        widthLabel: String?,
        heightLabel: String?
    ) -> LayoutPicture {
        var cells = blank()
        for row in row0..<row1 {
            for column in col0..<col1 {
                cells[row * columns + column] = true
            }
        }
        let rect = CGRect(
            x: CGFloat(col0) / CGFloat(columns),
            y: CGFloat(row0) / CGFloat(rows),
            width: CGFloat(col1 - col0) / CGFloat(columns),
            height: CGFloat(row1 - row0) / CGFloat(rows)
        )
        return LayoutPicture(kind: .cells, active: cells, widthLabel: widthLabel, heightLabel: heightLabel, activeRect: rect)
    }

    private static func blank() -> [Bool] {
        Array(repeating: false, count: columns * rows)
    }

    /// nil when the edge is the full screen. Those badges are the "½" marks.
    public static func fractionLabel(_ numer: Int, _ denom: Int) -> String? {
        guard numer > 0, denom > 0, numer < denom else { return nil }
        return fractionLabel(CGFloat(numer) / CGFloat(denom))
    }

    public static func fractionLabel(_ value: CGFloat) -> String? {
        let whole = (value * 12).rounded() / 12
        if abs(whole - 1) < 0.01 { return nil }
        if abs(whole - 0.5) < 0.01 { return "½" }
        if abs(whole - 1.0 / 3.0) < 0.02 { return "⅓" }
        if abs(whole - 2.0 / 3.0) < 0.02 { return "⅔" }
        if abs(whole - 0.25) < 0.01 { return "¼" }
        if abs(whole - 0.75) < 0.01 { return "¾" }
        return "\(Int((whole * 100).rounded()))%"
    }
}

/// Dot field for "Activation area for dragging". Dots sit on a screen-shaped
/// grid. Active dots are the points that hit this command's drag zone.
public struct ActivationDots: Equatable {
    public static let columns = 17
    public static let rows = 9

    public var active: [Bool]

    public init(active: [Bool]) {
        self.active = active
    }

    public func isActive(column: Int, row: Int) -> Bool {
        guard column >= 0, row >= 0, column < Self.columns, row < Self.rows else { return false }
        return active[row * Self.columns + column]
    }

    public static func make(zone: DragZone?, edge: CGFloat = 8, corner: CGFloat = 140) -> ActivationDots {
        let count = columns * rows
        guard let zone else { return ActivationDots(active: Array(repeating: false, count: count)) }
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var cells = Array(repeating: false, count: count)
        for row in 0..<rows {
            for column in 0..<columns {
                let onEdge = column == 0 || column == columns - 1 || row == 0 || row == rows - 1
                guard onEdge else { continue }
                let x = screen.minX + CGFloat(column) / CGFloat(columns - 1) * screen.width
                let y = screen.maxY - CGFloat(row) / CGFloat(rows - 1) * screen.height
                let hit = SnapGeometry.dragZone(at: CGPoint(x: x, y: y), on: screen, edge: edge, corner: corner)
                cells[row * columns + column] = hit == zone
            }
        }
        return ActivationDots(active: cells)
    }
}
