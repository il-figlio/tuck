import Foundation

/// Lifecycle policy shared by the platform adapter and deterministic tests.
/// All operations are serialized by the caller; a tap is enabled only after
/// Carbon has been removed, including during fallback recovery.
public struct KeyboardLifecycle {
    public enum Backend: String, Equatable { case stopped, tap, carbon }
    public private(set) var backend: Backend = .stopped
    public init() {}

    public mutating func maintain(
        registered: Bool, trusted: Bool,
        removeCarbon: () -> Void, stopTap: () -> Void,
        startOrRecoverTap: () -> Bool, startCarbon: () -> Void
    ) {
        guard registered else {
            stopTap(); removeCarbon(); backend = .stopped
            return
        }
        if trusted {
            removeCarbon()
            if startOrRecoverTap() { backend = .tap; return }
        }
        stopTap()
        startCarbon()
        backend = .carbon
    }
}

/// Routes key-down events. Each physical press of a shortcut is delivered once. Its
/// autorepeat is consumed, because the front app would read ⌃⌥C as Control-C.
public struct ShortcutRouter {
    public enum Action: Equatable { case pass, consume, deliver(UInt32) }

    private var heldKey: UInt32?
    public init() {}

    /// `command` is the shortcut this event matches, if any.
    public mutating func receive(keyCode: UInt32, isRepeat: Bool, command: UInt32?) -> Action {
        if isRepeat {
            // Lifting Option before C turns the remaining repeats into Control-C.
            return command != nil || keyCode == heldKey ? .consume : .pass
        }
        heldKey = command == nil ? nil : keyCode
        return command.map(Action.deliver) ?? .pass
    }

    public mutating func reset() { heldKey = nil }
}

public struct ShortcutRepeat {
    private var first: (command: UInt32, window: UInt32, timestamp: TimeInterval)?

    public init() {}

    /// Pair two distinct presses of the same command on the same window.
    public mutating func receive(command: UInt32, window: UInt32, at timestamp: TimeInterval,
                                 isAtFirstPlacement: Bool = false) -> Bool {
        if let first, first.command == command, first.window == window,
           timestamp >= first.timestamp, timestamp - first.timestamp <= 0.5 || isAtFirstPlacement {
            self.first = nil
            return true
        }
        first = (command, window, timestamp)
        return false
    }

    public mutating func reset() { first = nil }
}

/// Carbon may deliver multiple pressed notifications before release.
/// Suppress only that duplicate; a release immediately rearms the command.
public struct KeyboardPressState {
    private var held: Set<UInt32> = []
    public init() {}
    public mutating func receive(_ id: UInt32, pressed: Bool) -> Bool {
        if !pressed { held.remove(id); return false }
        return held.insert(id).inserted
    }
    public mutating func reset() { held.removeAll() }
}

/// No key codes, command IDs, application names, or typed content are reported.
public struct KeyboardDiagnostics: Equatable {
    public var backend: KeyboardLifecycle.Backend
    public var trusted: Bool
    public var tapEnabled: Bool
    public var recoveryCount: UInt64
    public var carbonRegistrationFailures: Int
    public init(backend: KeyboardLifecycle.Backend, trusted: Bool, tapEnabled: Bool,
                recoveryCount: UInt64, carbonRegistrationFailures: Int) {
        self.backend = backend
        self.trusted = trusted
        self.tapEnabled = tapEnabled
        self.recoveryCount = recoveryCount
        self.carbonRegistrationFailures = carbonRegistrationFailures
    }
}
