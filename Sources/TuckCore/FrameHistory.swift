import CoreGraphics
import Foundation

/// For each window Tuck has placed: the frame from before its first placement, and
/// where the latest one settled. A window the user has changed since then no longer
/// matches the settled frame.
public struct FrameHistory {
    private struct Entry {
        let pid: pid_t
        let original: CGRect
        var settled: (frame: CGRect, target: CGRect)?
    }

    private var entries: [UInt32: Entry] = [:]
    public init() {}
    public var isEmpty: Bool { entries.isEmpty }

    public func original(id: UInt32, pid: pid_t) -> CGRect? {
        entry(id, pid)?.original
    }

    /// Call before each placement. Keeps the first frame; nothing is settled until
    /// the new placement is.
    public mutating func begin(id: UInt32, pid: pid_t, frame: CGRect) {
        entries[id] = Entry(pid: pid, original: original(id: id, pid: pid) ?? frame)
    }

    /// `frame` is where the window came to rest, which can differ from `target` for
    /// apps that size in steps or enforce a minimum.
    public mutating func settle(id: UInt32, pid: pid_t, frame: CGRect, target: CGRect) {
        guard entry(id, pid) != nil else { return }
        entries[id]?.settled = (frame, target)
    }

    /// Nil while there is no settled frame to compare with.
    public func isUnchanged(id: UInt32, pid: pid_t, frame: CGRect) -> Bool? {
        entry(id, pid)?.settled.map { FrameWrite.matches(frame, $0.frame) }
    }

    /// The window still rests where a placement at `target` left it.
    public func isPlaced(id: UInt32, pid: pid_t, frame: CGRect, target: CGRect) -> Bool {
        guard let settled = entry(id, pid)?.settled else { return false }
        return FrameWrite.matches(frame, settled.frame) && FrameWrite.matches(target, settled.target)
    }

    public mutating func remove(id: UInt32) { entries[id] = nil }

    public mutating func prune(owners: [UInt32: pid_t]) {
        entries = entries.filter { owners[$0.key] == $0.value.pid }
    }

    private func entry(_ id: UInt32, _ pid: pid_t) -> Entry? {
        entries[id].flatMap { $0.pid == pid ? $0 : nil }
    }
}
