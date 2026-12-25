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
        writer.async { [store] in
            try? store.write(snapshot) // tuckctl doctor reports a stale snapshot if this fails.
        }
    }
}

struct HealthPanel: View {
    private let runtime = HealthRuntime.shared
    @State private var copied = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { context in
            let snapshot = runtime.collector.snapshot()
            VStack(alignment: .leading, spacing: 10) {
                status("Moving windows", ok: snapshot.trust == .trusted, unknown: snapshot.trust == .unknown,
                       good: "Allowed",
                       bad: "Not allowed", fix: "Turn on Tuck in System Settings › Privacy & Security › Accessibility.")
                status("Keyboard shortcuts", ok: snapshot.tapStatus == .active || snapshot.tapStatus == .carbonFallback,
                       unknown: snapshot.tapStatus == .unknown,
                       good: "Listening",
                       bad: "Not listening", fix: "Quit and reopen Tuck.")
                if context.date.timeIntervalSince(snapshot.timestamp) > 15 {
                    Text("Tuck stopped updating this status. Quit and reopen Tuck.").foregroundStyle(.orange)
                }
                Divider()
                HStack {
                    Text("Tuck \(snapshot.version) (\(snapshot.build))").foregroundStyle(.secondary)
                    Spacer()
                    Button(copied ? "Copied" : "Copy Diagnostics") { copy(snapshot) }
                }
                Text("Paste diagnostics into a bug report. They include shortcut and window-move counts, not typed text, window titles, or document content.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func status(_ title: String, ok: Bool, unknown: Bool, good: String, bad: String, fix: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: unknown ? "circle.dashed" : ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(unknown ? Color.secondary : ok ? Color.green : Color.orange)
                    .accessibilityHidden(true)
                Text(title)
                Spacer()
                Text(unknown ? "Checking…" : ok ? good : bad)
                    .foregroundStyle(.secondary)
            }
            if !ok && !unknown {
                Text(fix)
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, 24)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func copy(_ snapshot: HealthSnapshot) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot.redacted(home: NSHomeDirectory())) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }
}
