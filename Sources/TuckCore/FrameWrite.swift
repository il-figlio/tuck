import Foundation

/// AX position is the upper-left corner. Moving a still-large window can cause
/// the application to constrain that corner to the old window's reachable area.
public enum FrameWrite {
    public static func apply(from current: CGRect?, to wanted: CGRect, within bounds: @autoclosure () -> CGRect? = nil,
                             resizeFirstWhenUnknown: Bool = false,
                             position: () -> Void, size: () -> Void) {
        guard let current else {
            if resizeFirstWhenUnknown { size() }
            position()
            if !resizeFirstWhenUnknown { size() }
            return
        }
        let move = current.minX != wanted.minX || current.maxY != wanted.maxY
        let resize = current.size != wanted.size
        let shrinking = resize && wanted.width <= current.width && wanted.height <= current.height
        var sizeFirst = false
        if move && shrinking, let visible = bounds(), visible.contains(wanted) {
            let beforeResize = CGRect(x: wanted.minX, y: wanted.maxY - current.height,
                                      width: current.width, height: current.height)
            sizeFirst = !visible.contains(beforeResize)
        }
        if sizeFirst { size() }
        if move { position() }
        if resize && !sizeFirst { size() }
    }
}
