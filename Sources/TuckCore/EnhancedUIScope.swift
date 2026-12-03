import Foundation

/// A synchronous scope: original true is the only state this operation ever changes.
/// Once a false write was attempted, a timeout is treated as possibly delivered.
public enum EnhancedUIScope {
    public enum Result: Equatable { case unchanged, restored, suppressionUnconfirmed, targetExited, restoreFailed }

    @discardableResult
    public static func perform(eligible: Bool, sameTarget: () -> Bool, current: () -> Bool?,
                               writable: () -> Bool, set: (Bool) -> Bool, writeFrame: () -> Void) -> Result {
        guard eligible else { writeFrame(); return .unchanged }
        guard sameTarget() else { return .targetExited }
        guard current() == true, writable() else {
            guard sameTarget() else { return .targetExited }
            writeFrame()
            return .unchanged
        }
        guard sameTarget() else { return .targetExited }
        _ = set(false)
        let disabled = sameTarget() && current() == false
        var result: Result = disabled ? .restored : .suppressionUnconfirmed
        func scopedWrite() {
            defer {
                if !sameTarget() {
                    result = .targetExited
                } else {
                    // Never depend on the eventual snap-verification timer for restoration.
                    // A synchronous setter may time out after being delivered.
                    _ = set(true)
                    if current() != true {
                        if sameTarget() {
                            _ = set(true)
                            if current() != true { result = .restoreFailed }
                        } else { result = .targetExited }
                    }
                }
            }
            if disabled && sameTarget() { writeFrame() }
        }
        scopedWrite()
        if result == .suppressionUnconfirmed {
            guard sameTarget() else { return .targetExited }
            writeFrame() // an ordinary write is safe only after verifying restoration
        }
        return result
    }
}
