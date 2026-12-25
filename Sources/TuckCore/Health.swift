import Foundation
import Darwin

public enum HealthTrust: String, Codable { case unknown, trusted, denied }
public enum HealthTapStatus: String, Codable {
    case unknown, active, disabled, unavailable, carbonFallback, stopped
}
public enum HealthAXOperation: String, Codable { case resolveWindow, readFrame, setFrame, restore, moveDisplay }
public enum HealthAXResult: String, Codable {
    case success, failed, untrusted, noWindow, unsupported, cancelled, timedOut
}
public enum HealthCounter: String, Codable {
    case matchedCommands, tapTimeouts, tapUserDisables, tapRecoveries, tapInstallFailures
    case axOperations, axFailures
}

public struct HealthCommandEvent: Codable, Equatable {
    public let commandID: UInt32
    public let timestamp: Date
}

public struct HealthAXEvent: Codable, Equatable {
    public let operation: HealthAXOperation
    public let result: HealthAXResult
    public let durationMilliseconds: Double
    public let timestamp: Date
}

public struct SpacemanHealth: Codable, Equatable {
    public let visible: Int
    public let tiled: Int
    public let floating: Int
    public let observers: Int

    public init(visible: Int, tiled: Int, floating: Int, observers: Int) {
        self.visible = visible
        self.tiled = tiled
        self.floating = floating
        self.observers = observers
    }
}

/// An allowlisted runtime record: never contains ordinary keys, modifiers, window
/// titles, target app identities, document data, frames, or arbitrary error text.
public struct HealthSnapshot: Codable, Equatable {
    public let schemaVersion: Int
    public let pid: Int32
    public private(set) var executablePath: String
    public let version: String
    public let build: String
    public let commit: String
    public let startedAt: Date
    public internal(set) var timestamp: Date
    public internal(set) var trust: HealthTrust = .unknown
    public internal(set) var tapStatus: HealthTapStatus = .unknown
    public internal(set) var counters: [HealthCounter: UInt64] = [:]
    /// Recognized shortcuts that became obsolete after the tap queued their delivery.
    public internal(set) var discardedShortcutDeliveries: UInt64?
    public internal(set) var scopedFrameWrites: UInt64?
    public internal(set) var unconfirmedFrameScopes: UInt64?
    public internal(set) var frameScopeRestoreFailures: UInt64?
    public internal(set) var lastMatchedCommand: HealthCommandEvent?
    public internal(set) var lastPlacement: HealthCommandEvent?
    public internal(set) var lastAXOperation: HealthAXEvent?
    public internal(set) var lastAXFailure: HealthAXEvent?
    public internal(set) var settingsRevision: String?
    public internal(set) var spaceman: SpacemanHealth?

    public init(pid: Int32, executablePath: String, version: String, build: String,
                commit: String, now: Date = Date()) {
        schemaVersion = 1
        self.pid = pid
        self.executablePath = executablePath
        self.version = version
        self.build = build
        self.commit = commit
        startedAt = now
        timestamp = now
    }

    /// For pasting into a public bug report: a home folder path names the account.
    public func redacted(home: String) -> HealthSnapshot {
        guard !home.isEmpty, executablePath.hasPrefix(home + "/") else { return self }
        var copy = self
        copy.executablePath = "~" + executablePath.dropFirst(home.count)
        return copy
    }
}

/// Call from any callback thread. Updates do no disk I/O and never call client
/// closures while holding the lock. Only matched, allowlisted command IDs enter it.
public final class HealthCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var state: HealthSnapshot
    private let now: () -> Date

    public init(snapshot: HealthSnapshot, now: @escaping () -> Date = Date.init) {
        state = snapshot
        self.now = now
    }

    public func snapshot() -> HealthSnapshot {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    public func updateRuntime(trust: HealthTrust, tapStatus: HealthTapStatus) {
        let date = now()
        lock.lock(); defer { lock.unlock() }
        state.trust = trust
        state.tapStatus = tapStatus
        state.timestamp = date
    }

    public func increment(_ counter: HealthCounter) {
        lock.lock(); defer { lock.unlock() }
        bump(counter)
    }

    public func recordSettingsRevision(_ revision: String?) {
        lock.lock(); defer { lock.unlock() }
        state.settingsRevision = revision
    }

    public func recordSpaceman(_ health: SpacemanHealth?) {
        lock.lock(); defer { lock.unlock() }
        state.spaceman = health
    }

    public func recordDiscardedShortcutDelivery() {
        lock.lock(); defer { lock.unlock() }
        let count = state.discardedShortcutDeliveries ?? 0
        state.discardedShortcutDeliveries = count == UInt64.max ? count : count + 1
    }

    public func recordFrameScope(_ result: EnhancedUIScope.Result) {
        let field: WritableKeyPath<HealthSnapshot, UInt64?>
        switch result {
        case .restored: field = \.scopedFrameWrites
        case .suppressionUnconfirmed: field = \.unconfirmedFrameScopes
        case .restoreFailed: field = \.frameScopeRestoreFailures
        case .targetExited, .unchanged: return
        }
        lock.lock(); defer { lock.unlock() }
        let count = state[keyPath: field] ?? 0
        state[keyPath: field] = count == UInt64.max ? count : count + 1
    }

    public func recordMatchedCommand(_ commandID: UInt32) {
        guard Catalog.command(hotkeyID: commandID) != nil || (201...204).contains(commandID) else { return }
        let date = now()
        lock.lock(); defer { lock.unlock() }
        bump(.matchedCommands)
        state.lastMatchedCommand = HealthCommandEvent(commandID: commandID, timestamp: date)
    }

    public func recordPlacement(_ commandID: UInt32) {
        guard Catalog.command(hotkeyID: commandID) != nil else { return }
        let date = now()
        lock.lock(); defer { lock.unlock() }
        state.lastPlacement = HealthCommandEvent(commandID: commandID, timestamp: date)
    }

    public func recordAX(_ operation: HealthAXOperation, result: HealthAXResult,
                         duration: TimeInterval) {
        let date = now()
        let milliseconds = duration.isFinite ? max(0, duration) * 1_000 : 0
        lock.lock(); defer { lock.unlock() }
        bump(.axOperations)
        let event = HealthAXEvent(operation: operation, result: result,
            durationMilliseconds: milliseconds.isFinite ? milliseconds : 0, timestamp: date)
        state.lastAXOperation = event
        if result != .success && result != .cancelled {
            bump(.axFailures)
            state.lastAXFailure = event
        }
    }

    private func bump(_ counter: HealthCounter) {
        let value = state.counters[counter, default: 0]
        state.counters[counter] = value == UInt64.max ? value : value + 1
    }
}

public enum HealthStoreError: Error { case invalidSnapshot }

public struct HealthStore {
    public let url: URL

    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tuck", isDirectory: true).appendingPathComponent("health.json")
    }

    public init(url: URL = HealthStore.defaultURL) { self.url = url }

    public func write(_ snapshot: HealthSnapshot) throws {
        try Self.validate(snapshot)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Atomic replacement prevents doctor from observing a partial heartbeat. No file
        // protection class: doctor must still read it while the screen is locked.
        try encoder.encode(snapshot).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func read() throws -> HealthSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let value = try decoder.decode(HealthSnapshot.self, from: Data(contentsOf: url))
        try Self.validate(value)
        return value
    }

    private static func validate(_ value: HealthSnapshot) throws {
        guard value.schemaVersion == 1, value.pid > 0, !value.executablePath.isEmpty,
              value.timestamp.timeIntervalSince1970.isFinite,
              value.startedAt.timeIntervalSince1970.isFinite,
              [value.lastAXOperation, value.lastAXFailure].compactMap({ $0 }).allSatisfy({
                  $0.durationMilliseconds.isFinite && $0.durationMilliseconds >= 0
              }),
              value.lastMatchedCommand.map({ Catalog.command(hotkeyID: $0.commandID) != nil || (201...204).contains($0.commandID) }) ?? true,
              value.lastPlacement.map({ Catalog.command(hotkeyID: $0.commandID) != nil }) ?? true
        else { throw HealthStoreError.invalidSnapshot }
    }
}

public enum HealthDoctorStatus: String, Codable { case healthy, degraded, missing, corrupt, offline, stale }
public struct HealthDoctorReport: Codable {
    public let status: HealthDoctorStatus
    public let snapshot: HealthSnapshot?
    public let ageSeconds: Double?
    public let issues: [String]
    public var exitCode: Int32 {
        switch status {
        case .healthy: return 0
        case .degraded: return 1
        default: return 2
        }
    }

    public var text: String {
        var lines = ["Tuck GUI: \(status.rawValue)"]
        if let s = snapshot {
            lines += ["PID: \(s.pid)", "Executable: \(s.executablePath)",
                      "Version: \(s.version) (\(s.build)), commit \(s.commit)",
                      "GUI Accessibility: \(s.trust.rawValue)", "Keyboard tap: \(s.tapStatus.rawValue)",
                      "Snapshot age: \(Int(min(max(0, ageSeconds ?? 0), Double(Int32.max))))s"]
            for counter in [HealthCounter.matchedCommands, .tapTimeouts, .tapUserDisables,
                            .tapRecoveries, .tapInstallFailures, .axOperations, .axFailures] {
                lines.append("\(counter.rawValue): \(s.counters[counter, default: 0])")
            }
            if let event = s.lastMatchedCommand {
                lines.append("Last matched command: \(event.commandID) at \(event.timestamp.ISO8601Format())")
            }
            if let event = s.lastPlacement, let command = Catalog.command(hotkeyID: event.commandID) {
                lines.append("Last requested layout: \(command.id) at \(event.timestamp.ISO8601Format())")
            }
            for (label, value) in [("Last AX", s.lastAXOperation), ("Last AX failure", s.lastAXFailure)] {
                guard let event = value else { continue }
                lines.append("\(label): \(event.operation.rawValue) → \(event.result.rawValue), \(String(format: "%.1f", event.durationMilliseconds))ms at \(event.timestamp.ISO8601Format())")
            }
        }
        lines += issues
        lines.append("Accessibility above is reported by Tuck GUI, not tuckctl. No ordinary keys or window/document content is recorded.")
        return lines.joined(separator: "\n")
    }
}

public enum HealthDoctor {
    /// A permission-denied kill probe still establishes that a process exists.
    /// PID reuse cannot be ruled out by kill alone; a fresh GUI heartbeat is also required.
    public static func processIsAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    public static func inspect(store: HealthStore = HealthStore(), now: Date = Date(),
                               staleAfter: TimeInterval = 15,
                               isAlive: (Int32) -> Bool = processIsAlive) -> HealthDoctorReport {
        let snapshot: HealthSnapshot
        do { snapshot = try store.read() }
        catch {
            let missing = (error as NSError).domain == NSCocoaErrorDomain &&
                (error as NSError).code == NSFileReadNoSuchFileError
            return HealthDoctorReport(status: missing ? .missing : .corrupt, snapshot: nil,
                ageSeconds: nil, issues: [missing
                    ? "No GUI snapshot. Launch Tuck.app and retry."
                    : "GUI snapshot is unreadable or incompatible. Relaunch Tuck.app to refresh it."])
        }
        let age = now.timeIntervalSince(snapshot.timestamp)
        guard isAlive(snapshot.pid) else {
            return HealthDoctorReport(status: .offline, snapshot: snapshot, ageSeconds: age,
                issues: ["Recorded GUI process is offline. Launch Tuck.app and retry."])
        }
        guard age >= -5 && age <= staleAfter else {
            return HealthDoctorReport(status: .stale, snapshot: snapshot, ageSeconds: age,
                issues: ["GUI heartbeat is stale or clock changed. Check whether Tuck is responsive; relaunch it and retry."])
        }
        var issues: [String] = []
        if snapshot.trust != .trusted {
            issues.append("Allow the running Tuck.app in System Settings → Privacy & Security → Accessibility, then recheck.")
        }
        if snapshot.tapStatus != .active {
            issues.append("Keyboard tap is not active (\(snapshot.tapStatus.rawValue)). Check GUI Accessibility permission; relaunch Tuck if needed. Carbon fallback may miss intercepted shortcuts.")
        }
        return HealthDoctorReport(status: issues.isEmpty ? .healthy : .degraded,
            snapshot: snapshot, ageSeconds: age, issues: issues)
    }
}
