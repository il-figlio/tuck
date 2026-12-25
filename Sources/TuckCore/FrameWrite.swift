import Foundation

/// AX position is the upper-left corner. Moving a still-large window can cause
/// the application to constrain that corner to the old window's reachable area.
public enum FrameWrite {
    /// Some apps (TextEdit) apply an AX move over a short interval; a size write
    /// inside it is capped by the space below the old origin and cuts the move short.
    /// Measured on TextEdit: the move lands after about 0.23 s.
    public static let movePollInterval: TimeInterval = 0.02
    public static let moveSettleLimit: TimeInterval = 1.0

    /// The largest resize step a stepped window may land off its target by: one
    /// character cell of a large terminal font.
    public static let maxSizeStep: CGFloat = 40

    /// The window reads back at the wanted frame, within 4 pt on each edge.
    public static func matches(_ got: CGRect, _ wanted: CGRect) -> Bool {
        abs(got.minX - wanted.minX) < 4 && abs(got.minY - wanted.minY) < 4
            && abs(got.width - wanted.width) < 4 && abs(got.height - wanted.height) < 4
    }

    /// Apps that size in steps, such as Terminal in character cells, keep the
    /// top-left corner and land within one step of the wanted size. Accept that
    /// frame only when it read back unchanged after Tuck wrote the target again
    /// (`beforeRetry`), so a window that is still moving never counts as placed.
    public static func settledInSteps(_ got: CGRect, beforeRetry: CGRect?, wanted: CGRect) -> Bool {
        guard let before = beforeRetry,
              abs(got.minX - before.minX) < 1, abs(got.maxY - before.maxY) < 1,
              abs(got.width - before.width) < 1, abs(got.height - before.height) < 1 else { return false }
        return abs(got.minX - wanted.minX) < 4 && abs(got.maxY - wanted.maxY) < 4
            && abs(got.width - wanted.width) < maxSizeStep && abs(got.height - wanted.height) < maxSizeStep
    }

    /// Polls until the window's top-left corner reads back at `wanted` or `limit`
    /// passes, then calls `then(true)`. A failed read keeps waiting. Calls `then(false)`
    /// instead once `isCurrent` turns false. A window that cannot reach the
    /// corner is resized at the limit, as before.
    public static func awaitMove(to wanted: CGRect, read: @escaping () -> CGRect?,
                                 limit: TimeInterval = moveSettleLimit, interval: TimeInterval = movePollInterval,
                                 schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void,
                                 isCurrent: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
        var remaining = max(1, Int((limit / interval).rounded()))
        func poll() {
            schedule(interval) {
                guard isCurrent() else { then(false); return }
                remaining -= 1
                let frame = read()
                if remaining == 0 { then(true); return }
                if let frame, abs(frame.minX - wanted.minX) < 1, abs(frame.maxY - wanted.maxY) < 1 { then(true); return }
                poll()
            }
        }
        poll()
    }

    /// Polls after a window leaves full screen until `read` returns the same frame
    /// twice in a row, then calls `then` with it, or with nil at the limit. `read`
    /// returns nil while the window is still full screen. Never calls `then` once
    /// `isCurrent` turns false.
    public static func awaitWindowed(leaving fullScreen: CGRect, read: @escaping () -> CGRect?,
                                     limit: TimeInterval = 2, interval: TimeInterval = 0.1,
                                     schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void,
                                     isCurrent: @escaping () -> Bool, then: @escaping (CGRect?) -> Void) {
        var remaining = max(1, Int((limit / interval).rounded()))
        var previous: CGRect?
        func poll() {
            schedule(interval) {
                guard isCurrent() else { return }
                remaining -= 1
                // The flag can clear before the window starts to shrink.
                let frame = read().flatMap { matches($0, fullScreen) ? nil : $0 }
                if let frame, let previous, matches(frame, previous) { then(frame); return }
                if remaining == 0 { then(nil); return }
                previous = frame
                poll()
            }
        }
        poll()
    }

    /// `settle`, when given, delays the size write after a move whose target size
    /// would not fit at the window's current origin. `completion` runs after the
    /// last write, immediately or after `settle`.
    public static func apply(from current: CGRect?, to wanted: CGRect, within bounds: @autoclosure () -> CGRect? = nil,
                             resizeFirstWhenUnknown: Bool = false,
                             position: () -> Void, size: @escaping () -> Void,
                             settle: ((@escaping () -> Void) -> Void)? = nil,
                             completion: @escaping () -> Void = {}) {
        guard let current else {
            if resizeFirstWhenUnknown { size() }
            position()
            if !resizeFirstWhenUnknown { size() }
            completion()
            return
        }
        let move = current.minX != wanted.minX || current.maxY != wanted.maxY
        let resize = current.size != wanted.size
        let shrinking = resize && wanted.width <= current.width && wanted.height <= current.height
        let visible = move && resize ? bounds() : nil
        var sizeFirst = false
        if shrinking, let visible, visible.contains(wanted) {
            let beforeResize = CGRect(x: wanted.minX, y: wanted.maxY - current.height,
                                      width: current.width, height: current.height)
            sizeFirst = !visible.contains(beforeResize)
        }
        if sizeFirst { size() }
        if move { position() }
        // An app still animating an earlier move drops the size-first write too, so
        // write the size again once this move lands; resizing to the same size is a no-op.
        if sizeFirst, move, let settle {
            settle { size(); completion() }
            return
        }
        guard resize && !sizeFirst else { completion(); return }
        // Some apps (Chrome) drop a size write while a move is still animating, and
        // others cap it at the old corner, so resize only once the move has landed.
        if move, let settle {
            settle { size(); completion() }
        } else {
            size()
            completion()
        }
    }
}
