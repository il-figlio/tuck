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
        preferences.onVisibilityChanged = { [weak self] in
            self?.updateActivationPolicy()
            self?.refreshInput()
        }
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
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                try ReleaseFeed.validate(http)
                result = .success(try ReleaseFeed.newerDownload(in: data, installed: installed))
            } catch {
                result = .failure(error)
            }
            guard let self else { return }
            self.checkingForUpdates = false
            self.presentUpdateResult(result, installed: installed)
        }
    }

    static func updateAlert(_ result: Result<ReleaseFeed.Download?, Error>, installed: String) -> NSAlert {
        let alert = NSAlert()
        switch result {
        case .success(let release?):
            alert.messageText = "Tuck \(release.version) is available"
            alert.informativeText = "You have Tuck \(installed)."
            alert.addButton(withTitle: "View Downloads")
            alert.addButton(withTitle: "Cancel")
        case .success(nil):
            alert.messageText = "No newer public release"
            alert.informativeText = "You have Tuck \(installed)."
            alert.addButton(withTitle: "OK")
        case .failure(let error):
            alert.messageText = "Couldn’t check for updates"
            alert.informativeText = ReleaseFeed.failureMessage(error)
            alert.addButton(withTitle: "Try Again")
            alert.addButton(withTitle: "View Downloads")
            alert.addButton(withTitle: "Cancel")
        }
        return alert
    }

    private func presentUpdateResult(_ result: Result<ReleaseFeed.Download?, Error>, installed: String) {
        let alert = Self.updateAlert(result, installed: installed)
        showingUpdateResult = true
        updateActivationPolicy()
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        showingUpdateResult = false
        updateActivationPolicy()
        switch (result, response) {
        case (.success(let release?), .alertFirstButtonReturn): NSWorkspace.shared.open(release.page)
        case (.failure, .alertFirstButtonReturn): checkForUpdates()
        case (.failure, .alertSecondButtonReturn): NSWorkspace.shared.open(ReleaseFeed.downloadsPage)
        default: break
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        inputRetry?.invalidate()
        spaceman.stop()
        HotKeyCenter.shared.unregister()
        HealthRuntime.shared.stop()
    }

    private var inputRetry: Timer?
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
        let interval: TimeInterval = !trusted && preferences?.isOpen == true ? 1 : 5
        guard inputRetry?.timeInterval != interval else { return }
        inputRetry?.invalidate()
        inputRetry = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.refreshInput()
            self.memory.pruneClosedWindows()
        }
        inputRetry?.tolerance = interval / 5
    }

    @objc private func becameActive() {
        refreshInput()
    }

    @objc private func otherAppActivated() {
        shortcutRepeat.reset()
        refreshInput()
    }

    private func near(_ wanted: CGRect, _ got: CGRect) -> Bool {
        abs(got.minX - wanted.minX) < 8
            && abs(got.minY - wanted.minY) < 8
            && abs(got.width - wanted.width) < 8
            && abs(got.height - wanted.height) < 8
    }

    func perform(hotkeyID: UInt32, keyboard: (timestamp: TimeInterval, target: pid_t)? = nil) {
        let fold = Catalog.fold(hotkeyID: hotkeyID)
        guard let command = fold?.first ?? Catalog.command(hotkeyID: hotkeyID) else { return }
        let alternate = keyboard == nil ? nil : (fold?.second ?? Catalog.repeatedShortcut(for: command))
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
                                          isAtFirstPlacement: first.map {
                                              near($0, current) || memory.isPlaced(id: id, pid: pid, frame: current, target: $0)
                                          } ?? false) {
                    selected = alternate
                }
            } else {
                shortcutRepeat.reset()
            }
        }

        if selected.placement == .restore, id.flatMap({ memory.frame(id: $0, pid: pid) }) == nil { return }
        guard let id, WindowAX.isFullScreen(window, windowID: id) else {
            place(selected, window, id: id, pid: pid, from: current)
            return
        }
        // Leave full screen first: the frame to restore later is the window's own.
        WindowAX.leaveFullScreen(window, from: current, windowID: id) { [weak self] windowed in
            self?.place(selected, window, id: id, pid: pid, from: windowed ?? current, remember: windowed != nil)
        }
    }

    private func place(_ command: Command, _ window: AXUIElement, id: UInt32?, pid: pid_t, from current: CGRect,
                       remember: Bool = true) {
        let displays = WindowAX.displays()
        guard let display = WindowAX.display(containing: current, among: displays) else { return }
        let margin = CGFloat(model.settings.margin)
        let tight = model.settings.fitTightly
        func apply(to frame: CGRect) {
            self.apply(window, id: id, pid: pid, from: current, to: frame, remember: remember)
        }
        switch command.placement {
        case .restore:
            guard let id, let original = memory.frame(id: id, pid: pid) else { return }
            spaceman.float(id, pid: pid)
            memory.restore(window, from: current, to: original, id: id, pid: pid)
        case .center:
            apply(to: SnapGeometry.centered(size: current.size, visible: display.visibleFrame, margin: margin, fitTightly: tight))
        case .nextDisplay:
            apply(to: SnapGeometry.adjacent(window: current, displays: displays, forward: true))
        case .previousDisplay:
            apply(to: SnapGeometry.adjacent(window: current, displays: displays, forward: false))
        default:
            guard let frame = SnapGeometry.frame(for: command.placement, visible: display.visibleFrame,
                                                 margin: margin, fitTightly: tight) else { return }
            HealthRuntime.shared.collector.recordPlacement(command.hotkeyID)
            apply(to: frame)
        }
    }

    private func apply(_ window: AXUIElement, id: UInt32?, pid: pid_t, from: CGRect, to: CGRect, remember: Bool) {
        if let id {
            spaceman.float(id, pid: pid)
            if remember { memory.rememberFirst(id: id, pid: pid, frame: from) }
        }
        WindowAX.setFrame(window, to, from: from, windowID: id) { [memory] frame, _ in
            if let id { memory.settle(id: id, pid: pid, frame: frame, target: to) }
        }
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
