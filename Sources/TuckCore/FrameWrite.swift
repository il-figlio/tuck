import Foundation

/// AX position is the upper-left corner. Moving a still-large window can cause
/// the application to constrain that corner to the old window's reachable area.
public enum FrameWrite {
    public static func apply(from current: CGRect?, to wanted: CGRect, resizeFirstWhenUnknown: Bool = false,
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
        if shrinking { size() }
        if move { position() }
        if resize && !shrinking { size() }
    }
}
