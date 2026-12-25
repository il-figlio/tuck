import AppKit
import TuckCore

final class FrameMemory {
    private var history = FrameHistory()
    private var nextCleanup: TimeInterval = 0

    func frame(id: UInt32, pid: pid_t) -> CGRect? {
        history.original(id: id, pid: pid)
    }

    func rememberFirst(id: UInt32, pid: pid_t, frame: CGRect) {
        history.begin(id: id, pid: pid, frame: frame)
    }

    func settle(id: UInt32, pid: pid_t, frame: CGRect, target: CGRect) {
        history.settle(id: id, pid: pid, frame: frame, target: target)
    }

    func isUnchanged(id: UInt32, pid: pid_t, frame: CGRect) -> Bool? {
        history.isUnchanged(id: id, pid: pid, frame: frame)
    }

    func isPlaced(id: UInt32, pid: pid_t, frame: CGRect, target: CGRect) -> Bool {
        history.isPlaced(id: id, pid: pid, frame: frame, target: target)
    }

    func forget(id: UInt32) { history.remove(id: id) }

    func pruneClosedWindows() {
        let now = ProcessInfo.processInfo.systemUptime
        guard !history.isEmpty, now >= nextCleanup else { return }
        nextCleanup = now + 30
        guard let owners = WindowAX.windowOwners() else { return }
        history.prune(owners: owners)
    }

    func restore(_ window: AXUIElement, from current: CGRect?, to frame: CGRect, id: UInt32, pid: pid_t) {
        guard let target = SnapGeometry.restored(frame, displays: WindowAX.displays()) else { return }
        // A second grab before this settles must not read as a change by the user.
        rememberFirst(id: id, pid: pid, frame: frame)
        WindowAX.setFrame(window, target, from: current, windowID: id) { [weak self] frame, placed in
            if placed { self?.forget(id: id) } else { self?.settle(id: id, pid: pid, frame: frame, target: target) }
        }
    }
}

private func tuckDragCallback(
    _ proxy: CGEventTapProxy,
    _ type: CGEventType,
    _ event: CGEvent,
    _ userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    DragMonitor.sharedReceiver?(type, event)
    return Unmanaged.passUnretained(event)
}

final class DragMonitor {
    fileprivate static var sharedReceiver: ((CGEventType, CGEvent) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var announced = false
    private var zonesShown = false
    private var lastPreview: CGRect?
    private var session: Session?
    private var eventGeneration: UInt64 = 0
    private let preview = PreviewPanel()
    private let zones = ZoneOverlay()
    private let memory: FrameMemory
    private let model: AppModel
    var onManualMove: ((UInt32, pid_t) -> Void)?

    init(model: AppModel, memory: FrameMemory) {
        self.model = model
        self.memory = memory
    }

    var isRunning: Bool { tap != nil }
    private var loggedUnavailable = false

    func start() {
        guard model.settings.snapByDragging else { stop(); return }
        guard tap == nil else { return }
        guard WindowAX.isTrusted(prompt: false) else { return }
        guard installTap() else {
            if !loggedUnavailable {
                loggedUnavailable = true
                TuckLog.write("drag monitor unavailable")
            }
            return
        }
        loggedUnavailable = false
        if !announced {
            announced = true
            TuckLog.write("drag monitor started")
        }
    }

    private func stop() {
        eventGeneration &+= 1
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        session = nil
        zonesShown = false
        lastPreview = nil
        preview.hide()
        zones.hide()
    }

    func maintain() {
        guard model.settings.snapByDragging else { stop(); return }
        guard WindowAX.isTrusted(prompt: false) else { stop(); return }
        guard let tap else {
            start()
            return
        }
        if !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func installTap() -> Bool {
        let mask = CGEventMask(
            (1 << CGEventType.leftMouseDown.rawValue)
                | (1 << CGEventType.leftMouseDragged.rawValue)
                | (1 << CGEventType.leftMouseUp.rawValue)
        )
        let locations: [CGEventTapLocation] = [.cghidEventTap, .cgSessionEventTap]
        DragMonitor.sharedReceiver = { [weak self] type, event in
            self?.receive(type: type, event: event)
        }
        for location in locations {
            guard let tap = CGEvent.tapCreate(
                tap: location,
                place: .headInsertEventTap,
                options: .listenOnly,
                eventsOfInterest: mask,
                callback: tuckDragCallback,
                userInfo: nil
            ) else { continue }
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            self.tap = tap
            self.source = source
            return true
        }
        return false
    }

    private func receive(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard model.settings.snapByDragging else { return }
        let raw = event.location
        let generation = eventGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.eventGeneration == generation,
                  self.model.settings.snapByDragging else { return }
            // Keep down/up ordering: session may not exist until a queued down runs.
            guard type == .leftMouseDown || self.session != nil else { return }
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            let cocoa = CGPoint(x: raw.x, y: top - raw.y)
            self.handle(type: type, at: cocoa)
        }
    }

    private struct Session {
        let grab: WindowAX.GrabbedWindow
        let mouseDown: CGPoint
        var armed: Bool
        /// Set only while the window is still where Tuck left it.
        let originalSize: CGSize?
        let changedByUser: Bool
    }

    private func handle(type: CGEventType, at mouse: CGPoint) {
        switch type {
        case .leftMouseDown: mouseDown(at: mouse)
        case .leftMouseDragged: mouseDragged(at: mouse)
        case .leftMouseUp: mouseUp(at: mouse)
        default: break
        }
    }

    private func mouseDown(at mouse: CGPoint) {
        session = nil
        zonesShown = false
        lastPreview = nil
        let settings = model.settings
        if NSApp.isActive, NSApp.keyWindow?.frame.contains(mouse) == true { return }
        guard settings.snapByDragging, WindowAX.isTrusted(prompt: false) else { return }
        guard let grab = WindowAX.grabbedWindow(at: mouse) else { return }
        if let bundle = grab.bundleID {
            if bundle == Bundle.main.bundleIdentifier { return }
            if settings.ignoredBundleIDs.contains(bundle) { return }
        }
        let unchanged = memory.isUnchanged(id: grab.windowID, pid: grab.pid, frame: grab.frame)
        session = Session(
            grab: grab,
            mouseDown: mouse,
            armed: false,
            originalSize: unchanged == true ? memory.frame(id: grab.windowID, pid: grab.pid)?.size : nil,
            changedByUser: unchanged == false
        )
    }

    private func mouseDragged(at mouse: CGPoint) {
        guard var session else { return }
        if DragRelease.shouldArm(from: session.mouseDown, to: mouse, alreadyArmed: session.armed) {
            WindowAX.cancelSnap(windowID: session.grab.windowID)
            session.armed = true
            self.session = session
        }
        guard session.armed else { return }
        let settings = model.settings
        if settings.highlightZones {
            if !zonesShown {
                zonesShown = true
                zones.show(
                    screens: WindowAX.displays().map(\.frame),
                    edge: CGFloat(settings.edgeWidth)
                )
            }
        } else if zonesShown {
            zonesShown = false
            zones.hide()
        }
        if let target = targetFrame(at: mouse) {
            guard lastPreview != target else { return }
            lastPreview = target
            preview.show(frame: target)
        } else if lastPreview != nil {
            lastPreview = nil
            preview.hide()
        }
    }

    private func mouseUp(at mouse: CGPoint) {
        defer {
            session = nil
            zonesShown = false
            lastPreview = nil
            preview.hide()
            zones.hide()
        }
        guard let session, session.armed else { return }
        let target = targetFrame(at: mouse)
        let restore = model.settings.restoreOnDragAway
        let forget = restore && session.changedByUser
        guard target != nil || (restore && session.originalSize != nil) || forget || onManualMove != nil,
              let releasedFrame = WindowAX.serverFrame(of: session.grab),
              DragRelease.didMoveWindow(from: session.grab.frame, to: releasedFrame) else { return }
        onManualMove?(session.grab.windowID, session.grab.pid)
        if forget { memory.forget(id: session.grab.windowID) }
        DragRelease.perform(
            target: target, originalSize: session.originalSize,
            restore: restore,
            resolve: { WindowAX.element(pid: session.grab.pid, windowID: session.grab.windowID) },
            snap: { window, target in
                memory.rememberFirst(id: session.grab.windowID, pid: session.grab.pid, frame: session.grab.frame)
                WindowAX.setFrame(window, target, from: releasedFrame, windowID: session.grab.windowID) { [memory] frame, _ in
                    memory.settle(id: session.grab.windowID, pid: session.grab.pid, frame: frame, target: target)
                }
                TuckLog.write("drag snap")
            }, unsnap: { window, originalSize in
                let current = WindowAX.frame(of: window) ?? releasedFrame
                memory.restore(window, from: current, to: SnapGeometry.unsnapped(current: current, originalSize: originalSize),
                               id: session.grab.windowID, pid: session.grab.pid)
            }
        )
    }

    private func targetFrame(at point: CGPoint) -> CGRect? {
        let settings = model.settings
        let displays = WindowAX.displays()
        let edge = CGFloat(settings.edgeWidth)
        let corner = CGFloat(settings.cornerLength)
        // Physical screen edges, then the work-area edges under the menu bar and above the Dock.
        let hit = SnapGeometry.dragTarget(at: point, screens: displays.map(\.frame), edge: edge, corner: corner)
            ?? SnapGeometry.dragTarget(at: point, screens: displays.map(\.visibleFrame), edge: edge, corner: corner)
        guard let hit, let command = Catalog.command(for: hit.zone) else { return nil }
        let visible = displays.first { $0.frame == hit.screen || $0.visibleFrame == hit.screen }?.visibleFrame ?? hit.screen
        return SnapGeometry.frame(
            for: command.placement,
            visible: visible,
            margin: CGFloat(settings.margin),
            fitTightly: settings.fitTightly
        )
    }
}
