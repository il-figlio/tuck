import AppKit
import SwiftUI
import TuckCore

/// Owned by the GUI. AppMain must start the heartbeat with a real tap-state
/// provider; never derive tap health merely from a non-nil port reference.
final class HealthRuntime {
    static let shared = HealthRuntime()
    let collector: HealthCollector
    private let store: HealthStore
    private let writer = DispatchQueue(label: "tuck.health.writer", qos: .utility)
    private var timer: Timer?
    private(set) var persistenceFailed = false

    init(store: HealthStore = HealthStore()) {
        self.store = store
        let bundle = Bundle.main
        collector = HealthCollector(snapshot: HealthSnapshot(
            pid: ProcessInfo.processInfo.processIdentifier,
            executablePath: bundle.executableURL?.path ?? ProcessInfo.processInfo.arguments.first ?? "unknown",
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development",
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            commit: bundle.object(forInfoDictionaryKey: "TuckGitCommit") as? String ?? "unknown"))
    }

    /// Call on main after keyboard registration; call stop() during termination.
    /// The provider is sampled on main. Disk I/O is ordered on a utility queue.
    func start(tapStatus: @escaping () -> HealthTapStatus) {
        precondition(Thread.isMainThread)
        stop()
        func heartbeat() {
            collector.updateRuntime(trust: WindowAX.isTrusted(prompt: false) ? .trusted : .denied,
                                    tapStatus: tapStatus())
            publish()
        }
        heartbeat()
        let timer = Timer(timeInterval: 3, repeats: true) { _ in heartbeat() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        precondition(Thread.isMainThread)
        timer?.invalidate()
        timer = nil
    }

    private func publish() {
        let snapshot = collector.snapshot()
        writer.async { [weak self] in
            guard let self else { return }
            let failed: Bool
            do { try self.store.write(snapshot); failed = false }
            catch { failed = true } // No arbitrary error text or paths enter diagnostics.
            DispatchQueue.main.async { self.persistenceFailed = failed }
        }
    }
}

struct HealthPanel: View {
    private let runtime = HealthRuntime.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { context in
            let snapshot = runtime.collector.snapshot()
            VStack(alignment: .leading, spacing: 8) {
                Text("Runtime Health").font(.headline)
                LabeledContent("GUI Accessibility", value: snapshot.trust.rawValue)
                LabeledContent("Keyboard tap", value: snapshot.tapStatus.rawValue)
                if let tiling = snapshot.spaceman {
                    LabeledContent("Spaceman", value: "\(tiling.tiled) tiled · \(tiling.floating) floating · \(tiling.observers) apps watched")
                }
                LabeledContent("Build", value: "\(snapshot.version) (\(snapshot.build)) · \(snapshot.commit)")
                LabeledContent("GUI PID", value: "\(snapshot.pid)")
                LabeledContent("Matched commands", value: "\(snapshot.counters[.matchedCommands, default: 0])")
                LabeledContent("AX operations / failures", value: "\(snapshot.counters[.axOperations, default: 0]) / \(snapshot.counters[.axFailures, default: 0])")
                LabeledContent("Tap recoveries / timeouts", value: "\(snapshot.counters[.tapRecoveries, default: 0]) / \(snapshot.counters[.tapTimeouts, default: 0])")
                if let command = snapshot.lastMatchedCommand {
                    LabeledContent("Last command", value: "\(command.commandID) · \(command.timestamp.formatted(date: .omitted, time: .standard))")
                }
                if let placement = snapshot.lastPlacement, let command = Catalog.command(hotkeyID: placement.commandID) {
                    LabeledContent("Last requested layout", value: command.title)
                }
                if let ax = snapshot.lastAXOperation {
                    Text("Last AX: \(ax.operation.rawValue) → \(ax.result.rawValue) (\(ax.durationMilliseconds, specifier: "%.1f") ms)")
                }
                if context.date.timeIntervalSince(snapshot.timestamp) > 15 {
                    Text("Runtime heartbeat is not updating.").foregroundStyle(.orange)
                }
                if runtime.persistenceFailed {
                    Text("Could not save diagnostics. tuckctl doctor may show an old snapshot.").foregroundStyle(.orange)
                }
                Text("Diagnostics record shortcut outcomes and window operations. They exclude typed text, window titles, and document content.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .font(.callout)
            .textSelection(.enabled)
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}
