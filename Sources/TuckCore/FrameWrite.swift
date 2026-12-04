import Foundation

/// AX position is the upper-left corner. Moving a still-large window can cause
/// the application to constrain that corner to the old window's reachable area.
public enum FrameWrite {
    /// Some apps (TextEdit) apply an AX move over a short interval; a size write
    /// inside it is capped by the space below the old origin and cuts the move short.
    public static let moveSettleDelay: TimeInterval = 0.3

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
        guard resize && !sizeFirst else { completion(); return }
        // The new size at the old top-left corner would cross the work area, so the
        // app would cap it there unless the move has landed first.
        let sizedInPlace = CGRect(x: current.minX, y: current.maxY - wanted.height,
                                  width: wanted.width, height: wanted.height)
        if move, let settle, let visible, !visible.contains(sizedInPlace) {
            settle { size(); completion() }
        } else {
            size()
            completion()
        }
    }
}
