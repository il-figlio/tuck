import AppKit
import ApplicationServices
import TuckCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?

    let model = AppModel()
    let memory = FrameMemory()
    let tracker = FrontAppTracker()
    private lazy var spaceman = SpacemanController(model: model, memory: memory)
    private var drag: DragMonitor?
    private var menu: MenuController?
    private var preferences: PreferencesController?
    private var checkingForUpdates = false
    private var showingUpdateResult = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        WindowAX.configureMessagingTimeout()
        WindowAX.reduceCodexSnapAnimation = model.settings.reduceCodexSnapAnimation
        tracker.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(otherAppActivated),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        let preferences = PreferencesController(model: model)
        self.preferences = preferences
        preferences.onVisibilityChanged = { [weak self] in self?.updateActivationPolicy() }
        updateActivationPolicy()
        drag = DragMonitor(model: model, memory: memory)
        spaceman.onStateChange = { [weak self] enabled in
            guard let self else { return }
            self.drag?.onManualMove = enabled ? { [weak self] id, pid in self?.spaceman.float(id, pid: pid) } : nil
        }
        drag?.start()
        menu = MenuController(
            model: model,
            tracker: tracker,
            spaceman: spaceman,
            showSettings: { preferences.show() },
            checkForUpdates: { [weak self] in self?.checkForUpdates() },
            runCommand: { id in AppDelegate.shared?.perform(hotkeyID: id) },
            refreshInput: { AppDelegate.shared?.refreshInput() }
        )
        HotKeyCenter.shared.onCommand = { id, timestamp, target in
            HealthRuntime.shared.collector.recordMatchedCommand(id)
            AppDelegate.shared?.perform(hotkeyID: id, keyboard: (timestamp, target))
        }
        HotKeyCenter.shared.onArrow = { arrow in
            let id: UInt32
            switch arrow { case .left: id = 201; case .right: id = 202; case .down: id = 203; case .up: id = 204 }
            HealthRuntime.shared.collector.recordMatchedCommand(id)
            AppDelegate.shared?.perform(arrow: arrow)
        }
        model.onChange = { [weak self] in
            guard let self else { return }
            self.shortcutRepeat.reset()
            WindowAX.reduceCodexSnapAnimation = self.model.settings.reduceCodexSnapAnimation
            self.updateActivationPolicy()
            self.spaceman.settingsChanged()
            HotKeyCenter.shared.register(self.model.settings)
            HealthRuntime.shared.collector.recordSettingsRevision(try? AgentSettings.revision(of: self.model.settings))
            self.refreshInput()
        }
        settingsObserver = DistributedNotificationCenter.default().addObserver(
            forName: TuckNotify.reload,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.model.reload()
            TuckLog.write("settings reloaded")
        }
        HotKeyCenter.shared.onDiscardedShortcut = { HealthRuntime.shared.collector.recordDiscardedShortcutDelivery() }
        HotKeyCenter.shared.onHealthEvent = { HealthRuntime.shared.collector.increment($0) }
        HotKeyCenter.shared.register(model.settings)
        HealthRuntime.shared.collector.recordSettingsRevision(try? AgentSettings.revision(of: model.settings))
        refreshInput()
        HealthRuntime.shared.start {
            let status = HotKeyCenter.shared.diagnostics
            switch status.backend {
            case .tap: return HotKeyCenter.shared.tapIsRunning ? .active : .disabled
            case .carbon: return .carbonFallback
            case .stopped: return .stopped
            }
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(becameActive),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
        if !model.settings.didOnboard || !model.accessibilityTrusted || model.isTranslocated {
            preferences.show()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if hasVisibleWindows { return true }
        preferences?.show()
        return false
    }

    private func updateActivationPolicy() {
        let regular = model.settings.showsDockIcon || preferences?.isOpen == true || showingUpdateResult
        let policy: NSApplication.ActivationPolicy = regular ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    private func checkForUpdates() {
        guard !checkingForUpdates, !showingUpdateResult else { return }
        checkingForUpdates = true
        let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        Task { @MainActor [weak self] in
            var request = URLRequest(url: ReleaseFeed.endpoint, timeoutInterval: 12)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let result: Result<ReleaseFeed.Download?, Error>
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                result = .success(try ReleaseFeed.newerDownload(in: data, installed: installed))
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            self.checkingForUpdates = false
            self.presentUpdateResult(result, installed: installed)
        }
    }

    private func presentUpdateResult(_ result: Result<ReleaseFeed.Download?, Error>, installed: String) {
        let alert = NSAlert()
        var downloads: URL?
        switch result {
        case .success(let release?):
            alert.messageText = "Tuck \(release.version) is available"
            alert.informativeText = "You have Tuck \(installed)."
            downloads = release.page
        case .success(nil):
            alert.messageText = "No newer public release"
            alert.informativeText = "You have Tuck \(installed)."
        case .failure:
            alert.messageText = "Could not check for updates"
            alert.informativeText = "Try again later or open the public downloads page."
            downloads = ReleaseFeed.downloadsPage
        }
        if downloads != nil { alert.addButton(withTitle: "View Downloads") }
        alert.addButton(withTitle: downloads == nil ? "OK" : "Cancel")
        showingUpdateResult = true
        updateActivationPolicy()
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        showingUpdateResult = false
        updateActivationPolicy()
        if response == .alertFirstButtonReturn, let downloads { NSWorkspace.shared.open(downloads) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        inputRetry?.invalidate()
        spaceman.stop()
        HotKeyCenter.shared.unregister()
        HealthRuntime.shared.stop()
    }

    private var inputRetry: Timer?
    private var lastArrowFold: (ShiftOptionArrow, Date)?
    private var shortcutRepeat = ShortcutRepeat()
    private var lastTrusted: Bool?
    private var settingsObserver: NSObjectProtocol?

    func refreshInput() {
        let trusted = WindowAX.isTrusted(prompt: false)
        if !trusted { spaceman.stop() }
        model.updateAccessibilityTrust(trusted)
        if lastTrusted != trusted {
            TuckLog.write("refresh trusted=\(trusted)")
            lastTrusted = trusted
        }
        let front = NSWorkspace.shared.frontmostApplication
        let allowShortcuts = front.map {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && !(($0.bundleIdentifier).map(model.settings.ignoredBundleIDs.contains) ?? false)
        } ?? false
        HotKeyCenter.shared.updateForeground(target: allowShortcuts ? front?.processIdentifier : nil)
        HotKeyCenter.shared.maintain()
        drag?.maintain()
        guard inputRetry == nil else { return }
        inputRetry = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.refreshInput()
        }
        inputRetry?.tolerance = 1
    }

    @objc private func becameActive() {
        refreshInput()
    }

    @objc private func otherAppActivated() {
        shortcutRepeat.reset()
        refreshInput()
    }

    /// First press is the larger fold. A second press of the same arrow, or a
    /// press while the window is already on that fold, uses the other one.
    func perform(arrow: ShiftOptionArrow) {
        shortcutRepeat.reset()
        let now = Date()
        let repeatPress = lastArrowFold.map { $0.0 == arrow && now.timeIntervalSince($0.1) < 0.45 } ?? false
        lastArrowFold = (arrow, now)
        snap(Self.folds(for: arrow), preferSecond: repeatPress)
    }

    private static func folds(for arrow: ShiftOptionArrow) -> [Placement] {
        switch arrow {
        case .left:
            return [
                .tile(Tile(columns: 2, rows: 1, column: 0, row: 0)),
                .tile(Tile(columns: 3, rows: 1, column: 0, row: 0)),
            ]
        case .right:
            return [
                .tile(Tile(columns: 2, rows: 1, column: 1, row: 0)),
                .tile(Tile(columns: 3, rows: 1, column: 2, row: 0)),
            ]
        case .up:
            return [
                .maximize,
                .tile(Tile(columns: 1, rows: 2, column: 0, row: 1)),
            ]
        case .down:
            return [
                .tile(Tile(columns: 1, rows: 3, column: 0, row: 1)),
                .tile(Tile(columns: 1, rows: 2, column: 0, row: 0)),
            ]
        }
    }

    private func snap(_ placements: [Placement], preferSecond: Bool) {
        guard let app = tracker.target() else {
            TuckLog.write("fold no target app")
            return
        }
        if let bundle = app.bundleIdentifier, model.settings.ignoredBundleIDs.contains(bundle) { return }
        let pid = app.processIdentifier
        guard let window = WindowAX.targetWindow(pid: pid),
              let current = WindowAX.frame(of: window) else {
            TuckLog.write("fold no window")
            return
        }
        let displays = WindowAX.displays()
        guard let display = WindowAX.display(containing: current, among: displays) else { return }
        let margin = CGFloat(model.settings.margin)
        let tight = model.settings.fitTightly
        let frames = placements.compactMap {
            SnapGeometry.frame(for: $0, visible: display.visibleFrame, margin: margin, fitTightly: tight)
        }
        guard !frames.isEmpty else { return }
        let next: CGRect
        if let matched = frames.firstIndex(where: { near($0, current) }) {
            next = frames[(matched + 1) % frames.count]
        } else if preferSecond, frames.count > 1 {
            next = frames[1]
        } else {
            next = frames[0]
        }
        apply(window, id: WindowAX.windowID(window), pid: pid, from: current, to: next)
    }

    private func near(_ wanted: CGRect, _ got: CGRect) -> Bool {
        abs(got.minX - wanted.minX) < 8
            && abs(got.minY - wanted.minY) < 8
            && abs(got.width - wanted.width) < 8
            && abs(got.height - wanted.height) < 8
    }

    func perform(hotkeyID: UInt32, keyboard: (timestamp: TimeInterval, target: pid_t)? = nil) {
        guard let command = Catalog.command(hotkeyID: hotkeyID) else { return }
        let alternate = keyboard == nil ? nil : Catalog.repeatedShortcut(for: command)
        if alternate == nil { shortcutRepeat.reset() }
        if let keyboard, NSWorkspace.shared.frontmostApplication?.processIdentifier != keyboard.target {
            shortcutRepeat.reset()
            return
        }
        guard let app = tracker.target() else {
            TuckLog.write("perform \(command.id) no target app")
            return
        }
        if let bundle = app.bundleIdentifier, model.settings.ignoredBundleIDs.contains(bundle) { return }
        let pid = app.processIdentifier
        guard let window = WindowAX.targetWindow(pid: pid) else {
            TuckLog.write("perform \(command.id) no window")
            return
        }
        guard let current = WindowAX.frame(of: window) else {
            TuckLog.write("perform \(command.id) no frame")
            return
        }
        let displays = WindowAX.displays()
        guard let display = WindowAX.display(containing: current, among: displays) else { return }
        let id = WindowAX.windowID(window)
        let margin = CGFloat(model.settings.margin)
        let tight = model.settings.fitTightly
        var selected = command
        if let alternate, let keyboard {
            if let id {
                let first = SnapGeometry.frame(for: command.placement, visible: display.visibleFrame,
                                               margin: margin, fitTightly: tight)
                if shortcutRepeat.receive(command: hotkeyID, window: id, at: keyboard.timestamp,
                                          isAtFirstPlacement: first.map { near($0, current) } ?? false) {
                    selected = alternate
                }
            } else {
                shortcutRepeat.reset()
            }
        }

        switch selected.placement {
        case .restore:
            guard let id, let original = memory.original[id] else { return }
            spaceman.float(id, pid: pid)
            memory.restore(window, from: current, to: original, id: id)
        case .center:
            let frame = SnapGeometry.centered(size: current.size, visible: display.visibleFrame, margin: margin, fitTightly: tight)
            apply(window, id: id, pid: pid, from: current, to: frame)
        case .nextDisplay:
            apply(window, id: id, pid: pid, from: current, to: SnapGeometry.adjacent(window: current, displays: displays, forward: true))
        case .previousDisplay:
            apply(window, id: id, pid: pid, from: current, to: SnapGeometry.adjacent(window: current, displays: displays, forward: false))
        default:
            guard let frame = SnapGeometry.frame(for: selected.placement, visible: display.visibleFrame,
                                                 margin: margin, fitTightly: tight) else { return }
            HealthRuntime.shared.collector.recordPlacement(selected.hotkeyID)
            apply(window, id: id, pid: pid, from: current, to: frame)
        }
    }

    private func apply(_ window: AXUIElement, id: UInt32?, pid: pid_t, from: CGRect, to: CGRect) {
        if let id {
            spaceman.float(id, pid: pid)
            memory.rememberFirst(id: id, frame: from)
        }
        WindowAX.setFrame(window, to, from: from, windowID: id)
    }
}

@main
enum TuckMain {
    static func main() {
        if CommandLine.arguments.contains("--check") {
            fputs("tuck-check trusted=\(AXIsProcessTrusted())\n", stdout)
            exit(0)
        }
        if CommandLine.arguments.contains("--test-hotkeys") {
            let passed = HotKeyCenter.selfTest()
            print("hotkey routing \(passed ? "passed" : "failed")")
            exit(passed ? 0 : 1)
        }
        if CommandLine.arguments.contains("--smoke-check") {
            // Exercise the actual app/CLI defaults selection without loading or
            // migrating settings, presenting UI, prompting, or registering input.
            let defaults = SettingsStore.defaults
            _ = defaults.object(forKey: SettingsStore.defaultsKey)
            let passed = Bundle.main.bundleIdentifier == SettingsStore.domain && HotKeyCenter.selfTest()
            print("nonwindow startup smoke \(passed ? "passed" : "failed")")
            exit(passed ? 0 : 1)
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
