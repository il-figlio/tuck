import Foundation

/// Serialized on the caller's event loop. Scheduling is injected so retries can
/// be tested without Accessibility, real windows, or wall-clock delays.
public final class SnapRetryController {
    public struct Ticket: Equatable {
        fileprivate let key: String
        fileprivate let generation: UInt64
    }

    private var generations: [String: UInt64] = [:]
    private var nextGeneration: UInt64 = 0
    public var pendingCount: Int { generations.count }
    public init() {}

    public func begin(key: String) -> Ticket {
        nextGeneration &+= 1
        generations[key] = nextGeneration
        return Ticket(key: key, generation: nextGeneration)
    }

    /// Follow-up work on the same window, once `ticket` has finished.
    public func begin(after ticket: Ticket) -> Ticket { begin(key: ticket.key) }

    public func isCurrent(_ ticket: Ticket) -> Bool {
        generations[ticket.key] == ticket.generation
    }

    public func cancel(key: String) { generations.removeValue(forKey: key) }

    public func finish(_ ticket: Ticket) {
        if isCurrent(ticket) { generations.removeValue(forKey: ticket.key) }
    }

    public enum Completion: Equatable { case matched, mismatched, unavailable, cancelled }

    /// Two successful, mismatching reads permit one retry. An unavailable read
    /// ends verification instead of guessing that another write is needed.
    /// When supplied, completion observes the post-retry read too and fires once;
    /// cancellation is reported when the next scheduled check runs.
    public func watch(
        _ ticket: Ticket,
        schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void,
        matches: @escaping () -> Bool?,
        retry: @escaping () -> Void,
        settled: @escaping () -> Void = {},
        completion: ((Completion) -> Void)? = nil
    ) {
        watch(ticket, schedule: schedule, matches: matches, retryThen: { done in retry(); done() },
              settled: settled, completion: completion)
    }

    /// Like `watch(_:schedule:matches:retry:settled:completion:)`, for a retry whose
    /// writes finish later; the post-retry read is scheduled once it calls `done`.
    public func watch(
        _ ticket: Ticket,
        schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void,
        matches: @escaping () -> Bool?,
        retryThen: @escaping (_ done: @escaping () -> Void) -> Void,
        settled: @escaping () -> Void = {},
        completion: ((Completion) -> Void)? = nil
    ) {
        func complete(_ result: Completion) {
            finish(ticket)
            completion?(result)
        }
        func read(_ remaining: Int) {
            schedule(0.15) { [self] in
                guard isCurrent(ticket) else { completion?(.cancelled); return }
                guard let matched = matches() else { complete(.unavailable); return }
                if matched { complete(.matched); return }
                if remaining > 1 { read(remaining - 1); return }
                retryThen { [self] in
                    schedule(0.15) { [self] in
                        guard isCurrent(ticket) else { completion?(.cancelled); return }
                        // Keep legacy callers' read count unchanged when no completion is requested.
                        let finalMatch = completion == nil ? nil : matches()
                        settled()
                        complete(finalMatch.map { $0 ? .matched : .mismatched } ?? .unavailable)
                    }
                }
            }
        }
        read(2)
    }
}

public enum DragRelease {
    public static func shouldArm(from start: CGPoint, to point: CGPoint, alreadyArmed: Bool) -> Bool {
        !alreadyArmed && hypot(point.x - start.x, point.y - start.y) > 4
    }

    public static func didMoveWindow(from start: CGRect, to end: CGRect) -> Bool {
        // A toolbar gesture can move the pointer without moving the window.
        hypot(end.minX - start.minX, end.maxY - start.maxY) > 1
    }

    /// Decide whether any AX work is necessary before resolving a window.
    @discardableResult
    public static func perform<Window>(
        target: CGRect?, originalSize: CGSize?, restore: Bool,
        resolve: () -> Window?, snap: (Window, CGRect) -> Void,
        unsnap: (Window, CGSize) -> Void
    ) -> Bool {
        guard target != nil || (restore && originalSize != nil) else { return false }
        guard let window = resolve() else { return false }
        if let target { snap(window, target) }
        else if let originalSize { unsnap(window, originalSize) }
        return true
    }
}
