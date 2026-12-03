import CoreGraphics

/// A split tree keeps windows in their existing branches. Relative subtree
/// weights give each window the same share of the work area before gaps.
public struct SpacemanLayout {
    private indirect enum Node {
        case window(UInt32)
        case split(Axis, Node, Node)

        var count: Int {
            switch self {
            case .window: return 1
            case .split(_, let first, let second): return first.count + second.count
            }
        }

        func contains(_ id: UInt32) -> Bool {
            switch self {
            case .window(let existing): return existing == id
            case .split(_, let first, let second): return first.contains(id) || second.contains(id)
            }
        }

        func fits(in bounds: CGRect, minimum: CGSize, windowMinimums: [UInt32: CGSize], gap: CGFloat) -> Bool {
            let size = requiredSize(minimum: minimum, windowMinimums: windowMinimums, gap: gap)
            return size.width <= bounds.width && size.height <= bounds.height
        }

        func requiredSize(minimum: CGSize, windowMinimums: [UInt32: CGSize], gap: CGFloat) -> CGSize {
            switch self {
            case .window(let id):
                let size = windowMinimums[id] ?? .zero
                return CGSize(width: max(minimum.width, size.width), height: max(minimum.height, size.height))
            case .split(let axis, let first, let second):
                let a = first.requiredSize(minimum: minimum, windowMinimums: windowMinimums, gap: gap)
                let b = second.requiredSize(minimum: minimum, windowMinimums: windowMinimums, gap: gap)
                switch axis {
                case .horizontal: return CGSize(width: a.width + b.width + gap, height: max(a.height, b.height))
                case .vertical: return CGSize(width: max(a.width, b.width), height: a.height + b.height + gap)
                }
            }
        }

        func leaves(in bounds: CGRect, minimum: CGSize, windowMinimums: [UInt32: CGSize],
                    gap: CGFloat, depth: Int = 0) -> [Leaf] {
            switch self {
            case .window(let id):
                return [Leaf(id: id, bounds: bounds, depth: depth)]
            case .split(let axis, let first, let second):
                let firstMin = first.requiredSize(minimum: minimum, windowMinimums: windowMinimums, gap: gap)
                let secondMin = second.requiredSize(minimum: minimum, windowMinimums: windowMinimums, gap: gap)
                let fraction = CGFloat(first.count) / CGFloat(count)
                let a: CGRect
                let b: CGRect
                switch axis {
                case .horizontal:
                    let width = min(bounds.width - gap - secondMin.width,
                                    max(firstMin.width, (bounds.width * fraction - gap / 2).rounded()))
                    a = CGRect(x: bounds.minX, y: bounds.minY, width: width, height: bounds.height)
                    b = CGRect(x: a.maxX + gap, y: bounds.minY, width: bounds.width - width - gap, height: bounds.height)
                case .vertical:
                    let height = min(bounds.height - gap - secondMin.height,
                                     max(firstMin.height, (bounds.height * fraction - gap / 2).rounded()))
                    a = CGRect(x: bounds.minX, y: bounds.maxY - height, width: bounds.width, height: height)
                    b = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.height - height - gap)
                }
                return first.leaves(in: a, minimum: minimum, windowMinimums: windowMinimums, gap: gap, depth: depth + 1)
                    + second.leaves(in: b, minimum: minimum, windowMinimums: windowMinimums, gap: gap, depth: depth + 1)
            }
        }

        func inserting(_ id: UInt32, beside anchor: UInt32, axis: Axis) -> Node {
            switch self {
            case .window(let existing):
                return existing == anchor ? .split(axis, self, .window(id)) : self
            case .split(let direction, let first, let second):
                return .split(direction, first.inserting(id, beside: anchor, axis: axis),
                              second.inserting(id, beside: anchor, axis: axis))
            }
        }

        func removing(_ ids: Set<UInt32>) -> Node? {
            switch self {
            case .window(let id):
                return ids.contains(id) ? nil : self
            case .split(let axis, let first, let second):
                let a = first.removing(ids)
                let b = second.removing(ids)
                if let a, let b { return .split(axis, a, b) }
                return a ?? b
            }
        }
    }

    private struct Leaf {
        let id: UInt32
        let bounds: CGRect
        let depth: Int
    }

    private var root: Node?
    public init() {}

    public mutating func insert(_ id: UInt32, in bounds: CGRect, gap: CGFloat, minimum: CGSize,
                                windowMinimums: [UInt32: CGSize] = [:], excluding inactive: Set<UInt32> = []) -> Bool {
        guard !inactive.contains(id), root?.contains(id) != true else { return false }
        let gap = max(0, gap).rounded()
        func fits(_ node: Node) -> Bool {
            let active = inactive.isEmpty ? node : node.removing(inactive)
            return active?.fits(in: bounds, minimum: minimum, windowMinimums: windowMinimums, gap: gap) ?? true
        }
        guard let root else {
            guard fits(.window(id)) else { return false }
            self.root = .window(id)
            return true
        }
        guard fits(root) else { return false }
        let leaves = projected(excluding: inactive)?.leaves(in: bounds, minimum: minimum,
                                                           windowMinimums: windowMinimums, gap: gap) ?? []
        // Leaf areas are equal. Split a shallow pane with room along its long edge.
        let anchors = leaves.enumerated().sorted { left, right in
            let a = left.element
            let b = right.element
            if a.depth != b.depth { return a.depth < b.depth }
            let aLength = max(a.bounds.width, a.bounds.height)
            let bLength = max(b.bounds.width, b.bounds.height)
            if aLength != bLength { return aLength > bLength }
            return left.offset < right.offset
        }
        for (_, anchor) in anchors {
            let wide = anchor.bounds.width >= anchor.bounds.height
            let axes: [Axis] = wide ? [.horizontal, .vertical] : [.vertical, .horizontal]
            for axis in axes {
                let proposal = root.inserting(id, beside: anchor.id, axis: axis)
                guard fits(proposal) else { continue }
                self.root = proposal
                return true
            }
        }
        // A wide or tall newcomer may need a full row or column. Try a split
        // around the existing tree before giving up on admission.
        let axes: [Axis] = bounds.width >= bounds.height ? [.horizontal, .vertical] : [.vertical, .horizontal]
        for axis in axes {
            let proposal = Node.split(axis, root, .window(id))
            guard fits(proposal) else { continue }
            self.root = proposal
            return true
        }
        return false
    }

    public mutating func remove(_ ids: Set<UInt32>) {
        guard !ids.isEmpty else { return }
        root = root?.removing(ids)
    }

    private func projected(excluding inactive: Set<UInt32>) -> Node? {
        inactive.isEmpty ? root : root?.removing(inactive)
    }

    public func canFit(in bounds: CGRect, gap: CGFloat, minimum: CGSize, windowMinimums: [UInt32: CGSize],
                       excluding inactive: Set<UInt32>) -> Bool {
        projected(excluding: inactive)?.fits(in: bounds, minimum: minimum, windowMinimums: windowMinimums,
                                             gap: max(0, gap).rounded()) ?? true
    }

    public func frames(in bounds: CGRect, gap: CGFloat, minimum: CGSize = .zero,
                       windowMinimums: [UInt32: CGSize] = [:],
                       excluding inactive: Set<UInt32> = []) -> [(id: UInt32, frame: CGRect)] {
        guard let root = projected(excluding: inactive) else { return [] }
        let gap = max(0, gap).rounded()
        guard root.fits(in: bounds, minimum: minimum, windowMinimums: windowMinimums, gap: gap) else { return [] }
        return root.leaves(in: bounds, minimum: minimum, windowMinimums: windowMinimums, gap: gap)
            .map { ($0.id, $0.bounds) }
    }

    /// How far a verified window may extend outside its tile. Neighbours are
    /// exactly the layout gap apart, so each may use at most half of it and two
    /// verified neighbours never overlap; abutting tiles (zero gap) get none.
    /// A nil gap (no neighbour information) keeps the plain `tolerance`.
    public static func overflowAllowance(gap: CGFloat?, tolerance: CGFloat = 5) -> CGFloat {
        guard let gap else { return tolerance }
        // Same normalisation as the layout gap in `insert` and `frames`
        // (negative and NaN become 0, fractions round to nearest).
        return min(tolerance, max(0, gap).rounded() / 2)
    }

    public static func fits(_ actual: CGRect, in tile: CGRect, gap: CGFloat? = nil, tolerance: CGFloat = 5) -> Bool {
        // Some apps round their size to an integral number of rows or columns.
        // Accept a smaller frame at the tile's top-left if it fits inside.
        // Inward offsets may use the full tolerance; outward ones would cover
        // a neighbour, so they are limited to the gap allowance.
        let outward = overflowAllowance(gap: gap, tolerance: tolerance)
        return !actual.isEmpty
            && actual.minX >= tile.minX - outward && actual.minX <= tile.minX + tolerance
            && actual.maxY <= tile.maxY + outward && actual.maxY >= tile.maxY - tolerance
            && actual.maxX <= tile.maxX + outward
            && actual.minY >= tile.minY - outward
            && actual.width >= tile.width - 32
            && actual.height >= tile.height - 32
    }

    /// The larger minimum implied by a window that settled at its tile's
    /// top-left but stayed bigger than the gap allowance, or nil.
    public static func learnedMinimum(actual: CGRect, target: CGRect, previous: CGSize,
                                      gap: CGFloat?, tolerance: CGFloat = 5) -> CGSize? {
        guard abs(actual.minX - target.minX) <= tolerance, abs(actual.maxY - target.maxY) <= tolerance else { return nil }
        let slack = overflowAllowance(gap: gap, tolerance: tolerance)
        var size = previous
        if actual.width > target.width + slack { size.width = max(previous.width, actual.width.rounded(.up)) }
        if actual.height > target.height + slack { size.height = max(previous.height, actual.height.rounded(.up)) }
        return size == previous ? nil : size
    }

    public static func matches(_ actual: CGRect, _ expected: CGRect, tolerance: CGFloat = 5) -> Bool {
        abs(actual.minX - expected.minX) <= tolerance
            && abs(actual.maxY - expected.maxY) <= tolerance
            && abs(actual.width - expected.width) <= tolerance
            && abs(actual.height - expected.height) <= tolerance
    }

}
