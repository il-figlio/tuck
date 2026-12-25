import AppKit
import ApplicationServices
import TuckCore

final class SpacemanController: NSObject {
    private struct AppObservation {
        let observer: AXObserver
        let element: AXUIElement
        var rootSubscriptions: Set<String> = []
    }

    private struct Window {
        let id: UInt32
        let pid: pid_t
        let element: AXUIElement
        var subscriptions: Set<String> = []
    }

    private struct DisplayLayout {
        var tree = SpacemanLayout()
        var members: Set<UInt32> = []

        mutating func remove(_ ids: Set<UInt32>) {
            tree.remove(ids)
            members.subtract(ids)
        }
    }

    private struct Placement {
        let window: Window
        let before: CGRect
        let target: CGRect
        let display: NSNumber
        let gap: CGFloat
    }

    private struct Admission {
        let window: Window
        let before: CGRect
        var previous: DisplayLayout
    }

    private enum Verification {
        case initial, settled, afterRetry
    }

    private let minimum = CGSize(width: 320, height: 220)
    private let probeDelays: [TimeInterval] = [0.08, 0.18, 0.35, 0.7, 1.2]
    private let model: AppModel
    private let memory: FrameMemory
    private let participates: (NSRunningApplication) -> Bool
    private var observers: [pid_t: AppObservation] = [:]
    private var probes: [pid_t: DispatchWorkItem] = [:]
    private var windows: [UInt32: Window] = [:]
    private var order: [UInt32] = []
    private var floating: [UInt32: pid_t] = [:]
    private var moved: Set<UInt32> = []
    private var tiles: [UInt32: CGRect] = [:]
    private var lastFrames: [UInt32: CGRect] = [:]
    private var layouts: [NSNumber: DisplayLayout] = [:]
    private var windowMinimums: [UInt32: CGSize] = [:]
    private var pending: [UInt32: Placement] = [:]
    private var admissions: [NSNumber: Admission] = [:]
    private var admissionsToReplan: Set<NSNumber> = []
    private var visibleCandidates: Set<UInt32> = []
    private var layoutWork: DispatchWorkItem?
    private var verifyWork: DispatchWorkItem?
    private var layoutRequested = false
    private var session = UUID()
    private(set) var isEnabled = false
    var onStateChange: ((Bool) -> Void)?

    init(model: AppModel, memory: FrameMemory,
         participates: @escaping (NSRunningApplication) -> Bool = { _ in true }) {
        self.model = model
        self.memory = memory
        self.participates = participates
    }

    func start() {
        guard !isEnabled, WindowAX.isTrusted(prompt: false) else { return }
        isEnabled = true
        onStateChange?(true)
        report()
        session = UUID()
        let workspace = NSWorkspace.shared
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            workspace.notificationCenter.addObserver(self, selector: #selector(workspaceChanged(_:)),
                                                     name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for app in workspace.runningApplications { queueProbe(app) }
    }

    func stop() {
        guard isEnabled else { return }
        isEnabled = false
        onStateChange?(false)
        session = UUID()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        for observer in observers.values {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer.observer), .commonModes)
        }
        probes.values.forEach { $0.cancel() }
        layoutWork?.cancel()
        verifyWork?.cancel()
        observers.removeAll()
        probes.removeAll()
        windows.removeAll()
        order.removeAll()
        floating.removeAll()
        moved.removeAll()
        tiles.removeAll()
        lastFrames.removeAll()
        layouts.removeAll()
        windowMinimums.removeAll()
        pending.removeAll()
        admissions.removeAll()
        admissionsToReplan.removeAll()
        visibleCandidates.removeAll()
        layoutWork = nil
        verifyWork = nil
        layoutRequested = false
        report()
    }

    func float(_ id: UInt32, pid: pid_t) {
        guard isEnabled, floating[id] != pid else { return }
        floating[id] = pid
        if windows[id]?.pid == pid { releaseLayout(id) }
        scheduleLayout()
    }

    func settingsChanged() {
        guard isEnabled else { return }
        for app in NSWorkspace.shared.runningApplications { queueProbe(app) }
        scheduleLayout()
    }

    private func eligible(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && app.processIdentifier != getpid()
            && !app.isTerminated && participates(app)
            && !(app.bundleIdentifier.map(model.settings.ignoredBundleIDs.contains) ?? false)
    }

    @objc private func workspaceChanged(_ note: Notification) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.workspaceChanged(note) }
            return
        }
        guard isEnabled else { return }
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            let pid = app.processIdentifier
            if note.name == NSWorkspace.didTerminateApplicationNotification {
                probes.removeValue(forKey: pid)?.cancel()
                if let old = observers.removeValue(forKey: pid) {
                    CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(old.observer), .commonModes)
                }
                for id in order where windows[id]?.pid == pid { forget(id) }
                floating = floating.filter { $0.value != pid }
            } else if note.name != NSWorkspace.didHideApplicationNotification {
                queueProbe(app)
            }
        } else if note.name == NSWorkspace.activeSpaceDidChangeNotification {
            moved.removeAll()
            for app in NSWorkspace.shared.runningApplications { queueProbe(app) }
        }
        scheduleLayout()
    }

    @objc private func screensChanged() {
        moved.removeAll()
        scheduleLayout()
    }

    private func queueProbe(_ app: NSRunningApplication, attempt: Int = 0, recheck: Bool = false) {
        guard isEnabled, eligible(app), probes[app.processIdentifier] == nil else { return }
        let pid = app.processIdentifier
        let expectedSession = session
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.session == expectedSession else { return }
            self.probes[pid] = nil
            guard self.eligible(app), WindowAX.isTrusted(prompt: false) else { return }
            let shouldRetry = self.probe(pid)
            if (shouldRetry || recheck) && attempt < self.probeDelays.count {
                self.queueProbe(app, attempt: attempt + 1)
            }
        }
        probes[pid] = task
        let delay = attempt == 0 ? 0 : probeDelays[attempt - 1]
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    /// True when launch-time AX data or a subscription may become ready later.
    private func probe(_ pid: pid_t) -> Bool {
        if observers[pid] == nil {
            var observer: AXObserver?
            guard AXObserverCreate(pid, { _, element, name, pointer in
                if let pointer {
                    Unmanaged<SpacemanController>.fromOpaque(pointer).takeUnretainedValue()
                        .received(name as String, for: element)
                }
            }, &observer) == .success, let observer else { return true }
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.12)
            observers[pid] = AppObservation(observer: observer, element: element)
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        guard var app = observers[pid] else { return true }
        var retry = subscribe([kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification],
                              element: app.element, observer: app.observer, completed: &app.rootSubscriptions)
        observers[pid] = app

        let (status, elements) = WindowAX.spacemanWindows(in: app.element)
        guard status == .success else { return status == .cannotComplete || status == .noValue || retry }
        var observed: Set<UInt32> = []
        for element in elements {
            guard let id = WindowAX.windowID(element) else { retry = true; continue }
            observed.insert(id)
            if let known = windows[id], known.pid != pid { forget(id) }
            if let previousPID = floating[id], previousPID != pid { floating[id] = nil }
            if windows[id] == nil {
                AXUIElementSetMessagingTimeout(element, 0.12)
                guard let valid = WindowAX.isSpacemanWindow(element) else { retry = true; continue }
                guard valid else { continue }
                windows[id] = Window(id: id, pid: pid, element: element)
                order.append(id)
                // AX can list a window before the Window Server reports it as visible.
                retry = true
            }
            guard var window = windows[id] else { continue }
            retry = subscribe([kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification,
                               kAXWindowDeminiaturizedNotification, kAXMovedNotification, kAXResizedNotification],
                              element: window.element, observer: app.observer, completed: &window.subscriptions) || retry
            windows[id] = window
        }
        // Some apps omit the destroy notification. A window omitted from AXWindows
        // may still be on another Space, so forget it only if AX confirms it's invalid.
        var closedWindow = false
        for id in order where !observed.contains(id) {
            guard let window = windows[id], window.pid == pid else { continue }
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(window.element, kAXRoleAttribute as CFString, &role) == .invalidUIElement {
                forget(id)
                closedWindow = true
            }
        }
        if closedWindow || !elements.isEmpty { scheduleLayout() }
        return retry || elements.isEmpty
    }

    private func subscribe(_ names: [String], element: AXUIElement, observer: AXObserver,
                           completed: inout Set<String>) -> Bool {
        var retry = false
        for name in names where !completed.contains(name) {
            let status = AXObserverAddNotification(observer, element, name as CFString, Unmanaged.passUnretained(self).toOpaque())
            switch status {
            case .success, .notificationAlreadyRegistered, .notificationUnsupported:
                completed.insert(name)
            default:
                retry = true
            }
        }
        return retry
    }

    private func received(_ name: String, for element: AXUIElement) {
        guard isEnabled else { return }
        switch name {
        case kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification:
            var pid: pid_t = 0
            if AXUIElementGetPid(element, &pid) == .success, let app = NSRunningApplication(processIdentifier: pid) {
                queueProbe(app, recheck: name == kAXWindowCreatedNotification)
            }
        case kAXUIElementDestroyedNotification:
            if let window = windows.values.first(where: { CFEqual($0.element, element) }) {
                forget(window.id)
            }
        case kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification:
            if let id = WindowAX.windowID(element) { moved.remove(id) }
        case kAXMovedNotification, kAXResizedNotification:
            guard let id = WindowAX.windowID(element), pending[id] == nil, floating[id] == nil else { return }
            if lastFrames[id] != nil { moved.insert(id) }
        default: break
        }
        scheduleLayout()
    }

    private func forget(_ id: UInt32) {
        releaseLayout(id)
        if floating[id] == windows[id]?.pid { floating[id] = nil }
        windows[id] = nil
        order.removeAll { $0 == id }
        moved.remove(id)
        tiles[id] = nil
        lastFrames[id] = nil
        pending[id] = nil
        windowMinimums[id] = nil
    }

    private func releaseLayout(_ id: UInt32) {
        for display in layouts.keys { layouts[display]?.remove([id]) }
        for display in admissions.keys { admissions[display]?.previous.remove([id]) }
    }

    private func scheduleLayout() {
        guard isEnabled else { return }
        layoutRequested = true
        guard layoutWork == nil, verifyWork == nil else { return }
        let expectedSession = session
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.session == expectedSession else { return }
            self.layoutWork = nil
            self.layoutRequested = false
            self.reflow()
        }
        layoutWork = task
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(75), execute: task)
    }

    private func reflow() {
        guard WindowAX.isTrusted(prompt: false) else { stop(); return }
        guard let onscreen = WindowAX.visibleWindows() else { return }
        let visible = Dictionary(onscreen.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let screens = NSScreen.screens.compactMap { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { ($0, screen) }
        }
        var groups: [NSNumber: [Window]] = [:]
        var retained: Set<UInt32> = []
        var activeDisplays: [UInt32: NSNumber] = [:]
        for id in order {
            guard let window = windows[id], floating[id] != window.pid,
                  let app = NSRunningApplication(processIdentifier: window.pid), eligible(app) else { continue }
            retained.insert(id)
            guard let entry = visible[id], entry.pid == window.pid, !app.isHidden,
                  WindowAX.availableForSpaceman(window.element),
                  let display = screens.first(where: { $0.1.frame.contains(CGPoint(x: entry.frame.midX, y: entry.frame.midY)) })
            else { continue }
            if moved.contains(id), let previous = lastFrames[id], !SpacemanLayout.matches(entry.frame, previous) {
                floating[id] = window.pid
                retained.remove(id)
                continue
            }
            activeDisplays[id] = display.0
            groups[display.0, default: []].append(window)
        }
        moved.removeAll()
        let connected = Set(screens.map(\.0))
        layouts = layouts.filter { connected.contains($0.key) }
        visibleCandidates = Set(visible.values.compactMap { windows[$0.id]?.pid == $0.pid ? $0.id : nil })
        let gap = CGFloat(model.settings.margin)
        var requested: [UInt32: (frame: CGRect, display: NSNumber)] = [:]
        for (id, screen) in screens {
            guard let bounds = SnapGeometry.frame(for: .maximize, visible: screen.visibleFrame, margin: gap,
                                                  fitTightly: model.settings.fitTightly) else { continue }
            updateDisplay(id, group: groups[id] ?? [], bounds: bounds, gap: gap, visible: visible,
                          retained: retained, activeDisplays: activeDisplays, requested: &requested)
        }
        tiles = tiles.filter { requested[$0.key] != nil }
        lastFrames = lastFrames.filter { requested[$0.key] != nil }
        for id in order {
            guard let request = requested[id], let window = windows[id], let entry = visible[id] else { continue }
            let target = request.frame
            if SpacemanLayout.fits(entry.frame, in: target, gap: gap),
               SpacemanLayout.matches(entry.frame, target) || tiles[id] == target {
                tiles[id] = target
                lastFrames[id] = entry.frame
                memory.settle(id: id, pid: entry.pid, frame: entry.frame, target: target)
                continue
            }
            pending[id] = Placement(window: window, before: entry.frame, target: target, display: request.display,
                                    gap: gap)
            WindowAX.cancelSnap(windowID: id)
            WindowAX.moveSpacemanWindow(window.element, to: target)
        }
        if !pending.isEmpty {
            scheduleVerification(.initial)
        } else {
            admissions.removeAll()
            report()
            if layoutRequested { scheduleLayout() }
        }
    }

    private func updateDisplay(_ id: NSNumber, group: [Window], bounds: CGRect, gap: CGFloat,
                               visible: [UInt32: WindowAX.VisibleWindow],
                               retained: Set<UInt32>, activeDisplays: [UInt32: NSNumber],
                               requested: inout [UInt32: (frame: CGRect, display: NSNumber)]) {
        var layout = layouts[id] ?? DisplayLayout()
        layout.remove(layout.members.filter { window in
            !retained.contains(window) || (activeDisplays[window].map { $0 != id } ?? false)
        })
        guard !group.isEmpty else {
            layouts[id] = layout.members.isEmpty ? nil : layout
            return
        }

        var inactive = layout.members.subtracting(group.map(\.id))
        func fits(excluding inactive: Set<UInt32>) -> Bool {
            layout.tree.canFit(in: bounds, gap: gap, minimum: minimum, windowMinimums: windowMinimums,
                               excluding: inactive)
        }
        if !fits(excluding: inactive) {
            // Keep windows that already occupy tiles ahead of returning windows
            // when their combined minimum sizes exceed the available space.
            let reserved = group.filter { layout.members.contains($0.id) }
            let priority = reserved.filter { lastFrames[$0.id] != nil } + reserved.filter { lastFrames[$0.id] == nil }
            inactive = layout.members
            for window in priority {
                inactive.remove(window.id)
                if !fits(excluding: inactive) { inactive.insert(window.id) }
            }
        }

        // Add at most one window per display before validating the new arrangement.
        // Keep the prior tree in case a newly discovered minimum requires a replan.
        let previous = layout
        for window in group where inactive.contains(window.id) || !layout.members.contains(window.id) {
            guard let before = visible[window.id]?.frame else { continue }
            // A returning window may fit in a different branch even if its
            // reserved slot became too small. Keep that slot if no plan fits.
            var proposal = layout.tree
            let remainingInactive = inactive.subtracting([window.id])
            if inactive.contains(window.id) { proposal.remove([window.id]) }
            guard proposal.insert(window.id, in: bounds, gap: gap, minimum: minimum,
                                  windowMinimums: windowMinimums, excluding: remainingInactive) else { continue }
            layout.tree = proposal
            layout.members.insert(window.id)
            inactive = remainingInactive
            admissions[id] = Admission(window: window, before: before, previous: previous)
            if group.contains(where: { inactive.contains($0.id) || !layout.members.contains($0.id) }) {
                layoutRequested = true
            }
            break
        }
        layouts[id] = layout
        for (window, frame) in layout.tree.frames(in: bounds, gap: gap, minimum: minimum,
                                                windowMinimums: windowMinimums, excluding: inactive) {
            requested[window] = (frame, id)
        }
    }

    private func scheduleVerification(_ phase: Verification) {
        let expectedSession = session
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.session == expectedSession else { return }
            self.verifyWork = nil
            self.verify(phase)
        }
        verifyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(phase == .initial ? 90 : 150),
                                      execute: work)
    }

    private func verify(_ phase: Verification) {
        guard WindowAX.isTrusted(prompt: false) else { stop(); return }
        if let onscreen = WindowAX.visibleWindows() {
            let visible = Dictionary(onscreen.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (id, placement) in pending {
                if floating[id] == placement.window.pid {
                    pending[id] = nil
                    continue
                }
                if let entry = visible[id], entry.pid == placement.window.pid,
                   SpacemanLayout.fits(entry.frame, in: placement.target, gap: placement.gap) {
                    memory.rememberFirst(id: id, pid: entry.pid, frame: placement.before)
                    memory.settle(id: id, pid: entry.pid, frame: entry.frame, target: placement.target)
                    tiles[id] = placement.target
                    lastFrames[id] = entry.frame
                    pending[id] = nil
                } else if phase != .initial {
                    if phase == .settled, visible[id]?.pid == placement.window.pid,
                       WindowAX.availableForSpaceman(placement.window.element) {
                        WindowAX.moveSpacemanWindow(placement.window.element, to: placement.target)
                        continue
                    }
                    pending[id] = nil
                    layoutRequested = true
                    // A hidden, closed, or minimized window may return later.
                    guard let entry = visible[id], entry.pid == placement.window.pid,
                          WindowAX.availableForSpaceman(placement.window.element) else { continue }
                    if learnMinimum(id, actual: entry.frame, target: placement.target, gap: placement.gap) {
                        if admissions[placement.display] != nil { admissionsToReplan.insert(placement.display) }
                    } else {
                        // Float the window that failed verification. Other windows
                        // can still take part in the next layout.
                        floating[id] = placement.window.pid
                        releaseLayout(id)
                        if !SpacemanLayout.matches(entry.frame, placement.before) {
                            WindowAX.moveSpacemanWindow(placement.window.element, to: placement.before)
                        }
                    }
                }
            }
        }
        if phase != .afterRetry, !pending.isEmpty {
            scheduleVerification(phase == .initial ? .settled : .afterRetry)
        } else {
            pending.removeAll()
            replanAdmissions()
            report()
            if layoutRequested { scheduleLayout() }
        }
    }

    private func replanAdmissions() {
        defer {
            admissions.removeAll()
            admissionsToReplan.removeAll()
        }
        guard !admissionsToReplan.isEmpty else { return }
        let onscreen = WindowAX.visibleWindows() ?? []
        for display in admissionsToReplan {
            guard let admission = admissions[display] else { continue }
            let window = admission.window
            layouts[display] = admission.previous
            tiles[window.id] = nil
            lastFrames[window.id] = nil
            if let current = windows[window.id], CFEqual(current.element, window.element),
               floating[window.id] != window.pid,
               let actual = onscreen.first(where: { $0.id == window.id && $0.pid == window.pid }),
               !SpacemanLayout.matches(actual.frame, admission.before) {
                WindowAX.moveSpacemanWindow(window.element, to: admission.before)
            }
        }
    }

    private func learnMinimum(_ id: UInt32, actual: CGRect, target: CGRect, gap: CGFloat) -> Bool {
        // Infer a minimum only after both writes settle at the requested top-left.
        guard let size = SpacemanLayout.learnedMinimum(actual: actual, target: target,
                                                       previous: windowMinimums[id] ?? minimum, gap: gap)
        else { return false }
        windowMinimums[id] = size
        return true
    }

    private func report() {
        let tiled = lastFrames.keys.filter { visibleCandidates.contains($0) && floating[$0] == nil }.count
        let health = SpacemanHealth(visible: visibleCandidates.count, tiled: tiled,
                                    floating: visibleCandidates.count - tiled, observers: observers.count)
        HealthRuntime.shared.collector.recordSpaceman(isEnabled ? health : nil)
    }
}
