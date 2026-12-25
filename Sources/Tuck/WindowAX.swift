import AppKit
import ApplicationServices
import CoreGraphics
import TuckCore

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ wid: UnsafeMutablePointer<UInt32>) -> AXError

enum WindowAX {
    static var reduceCodexSnapAnimation = false // Main-thread setting, refreshed with the GUI and CLI preferences.
    private static var failedScopeOwner: NSRunningApplication?
    private static let blockedRoles: Set<String> = [
        "AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton",
        "AXTextField", "AXTextArea", "AXSlider", "AXComboBox", "AXMenuItem",
    ]

    static func isTrusted(prompt: Bool) -> Bool {
        guard prompt else { return AXIsProcessTrusted() }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func configureMessagingTimeout() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
    }

    /// Holds only allowlisted error categories, never AX values or target identities.
    private final class Observation {
        let started = ProcessInfo.processInfo.systemUptime
        var failure: HealthAXResult?
        var scopeBlocked = false

        func observe(_ error: AXError) {
            guard error != .success && error != .noValue else { return }
            let result: HealthAXResult
            switch error {
            case .apiDisabled: result = .untrusted
            case .cannotComplete: result = .timedOut
            case .attributeUnsupported, .actionUnsupported, .notImplemented: result = .unsupported
            default: result = .failed
            }
            // Prefer actionable failures over an unsupported optional attribute.
            if failure == nil || failure == .unsupported || result == .untrusted {
                failure = result
            }
        }

        func record(_ operation: HealthAXOperation, _ result: HealthAXResult) {
            precondition(Thread.isMainThread)
            HealthRuntime.shared.collector.recordAX(operation, result: result,
                duration: ProcessInfo.processInfo.systemUptime - started)
        }
    }

    /// Focused window, then the main window, then the first ordinary window.
    /// The full window list is only read when the first two are missing.
    static func targetWindow(pid: pid_t) -> AXUIElement? {
        precondition(Thread.isMainThread)
        let observation = Observation()
        var resolved: AXUIElement?
        defer { observation.record(.resolveWindow, resolved != nil ? .success : observation.failure ?? .noWindow) }
        guard isTrusted(prompt: false) else { observation.failure = .untrusted; return nil }
        let app = AXUIElementCreateApplication(pid)
        if let focused = copyElement(app, kAXFocusedWindowAttribute as String, observation), isSnapable(focused) {
            resolved = focused
        } else if let main = copyElement(app, kAXMainWindowAttribute as String, observation), isSnapable(main) {
            resolved = main
        } else {
            let windows = applicationWindows(app, observation)
            resolved = windows.first(where: { isSnapable($0) && subrole(of: $0) == "AXStandardWindow" })
                ?? windows.first(where: isSnapable)
        }
        return resolved
    }

    struct GrabbedWindow {
        let pid: pid_t
        let windowID: UInt32
        let frame: CGRect
        let bundleID: String?
    }

    /// Window under a title-bar point, from the window server. AX resolution
    /// stays deferred until release needs to snap or restore a window.
    static func grabbedWindow(at cocoa: CGPoint) -> GrabbedWindow? {
        let options = CGWindowListOption(arrayLiteral: .optionOnScreenOnly, .excludeDesktopElements)
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0,
                  let frame = serverFrame(info), frame.contains(cocoa) else { continue }
            // The frontmost window owns the point, even if its title bar
            // cannot be grabbed or a window behind it has a title bar here.
            guard frame.width > 80, frame.height > 80,
                  let pid = pidValue(info[kCGWindowOwnerPID as String]), pid > 0,
                  let windowID = windowNumber(info[kCGWindowNumber as String]) else { return nil }
            let band = CGRect(x: frame.minX + 70, y: frame.maxY - 52,
                              width: max(0, frame.width - 94), height: 52)
            guard band.contains(cocoa) else { return nil }
            let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            return GrabbedWindow(pid: pid, windowID: windowID, frame: frame, bundleID: bundle)
        }
        return nil
    }

    static func serverFrame(of window: GrabbedWindow) -> CGRect? {
        guard let entries = CGWindowListCopyWindowInfo(.optionIncludingWindow, window.windowID) as? [[String: Any]],
              let info = entries.first,
              windowNumber(info[kCGWindowNumber as String]) == window.windowID,
              pidValue(info[kCGWindowOwnerPID as String]) == window.pid,
              (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true else { return nil }
        return serverFrame(info)
    }

    private static func onScreenFrame(_ windowID: UInt32) -> CGRect? {
        guard let entries = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]],
              let info = entries.first, windowNumber(info[kCGWindowNumber as String]) == windowID else { return nil }
        return serverFrame(info)
    }

    private static func serverFrame(_ info: [String: Any]) -> CGRect? {
        guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        return cocoaFrame(axOrigin: frame.origin, size: frame.size)
    }

    static func element(pid: pid_t, windowID: UInt32) -> AXUIElement? {
        precondition(Thread.isMainThread)
        let observation = Observation()
        var resolved: AXUIElement?
        defer { observation.record(.resolveWindow, resolved != nil ? .success : observation.failure ?? .noWindow) }
        guard isTrusted(prompt: false) else { observation.failure = .untrusted; return nil }
        let app = AXUIElementCreateApplication(pid)
        func hasID(_ element: AXUIElement) -> Bool {
            var id: UInt32 = 0
            let error = _AXUIElementGetWindow(element, &id)
            observation.observe(error)
            return error == .success && id == windowID
        }
        if let focused = copyElement(app, kAXFocusedWindowAttribute as String, observation), hasID(focused) {
            resolved = focused
        } else if let main = copyElement(app, kAXMainWindowAttribute as String, observation), hasID(main) {
            resolved = main
        } else {
            resolved = applicationWindows(app, observation).first(where: hasID)
        }
        return resolved
    }

    private static func pidValue(_ value: Any?) -> pid_t? {
        if let pid = value as? pid_t { return pid }
        if let number = value as? NSNumber { return pid_t(number.int32Value) }
        return nil
    }

    private static func windowNumber(_ value: Any?) -> UInt32? {
        if let number = value as? UInt32 { return number }
        if let number = value as? Int, number > 0 { return UInt32(number) }
        if let number = value as? NSNumber { return number.uint32Value }
        return nil
    }

    static func draggableWindow(at cocoaPoint: CGPoint) -> AXUIElement? {
        guard let hit = elementAt(cocoaPoint) else { return nil }
        if blockedRoles.contains(role(of: hit)) { return nil }
        return windowAncestor(hit)
    }

    static func bundleID(of element: AXUIElement) -> String? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    static func windowID(_ element: AXUIElement) -> UInt32? {
        var id: UInt32 = 0
        guard _AXUIElementGetWindow(element, &id) == .success, id != 0 else { return nil }
        return id
    }

    struct VisibleWindow {
        let id: UInt32
        let pid: pid_t
        let frame: CGRect
    }

    // Minimized windows and windows on other Spaces still need their restore frames.
    static func windowOwners() -> [UInt32: pid_t]? {
        guard let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] else { return nil }
        var owners: [UInt32: pid_t] = [:]
        for info in list {
            if let id = windowNumber(info[kCGWindowNumber as String]),
               let pid = pidValue(info[kCGWindowOwnerPID as String]) { owners[id] = pid }
        }
        return owners
    }

    /// The onscreen list is scoped to visible Spaces and does not read titles.
    static func visibleWindows() -> [VisibleWindow]? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0,
                  let id = windowNumber(info[kCGWindowNumber as String]),
                  let pid = pidValue(info[kCGWindowOwnerPID as String]),
                  let frame = serverFrame(info), frame.width > 0, frame.height > 0 else { return nil }
            return VisibleWindow(id: id, pid: pid, frame: frame)
        }
    }

    static func spacemanWindows(in app: AXUIElement) -> (AXError, [AXUIElement]) {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        return (result, value.map(axElements) ?? [])
    }

    static func isSpacemanWindow(_ window: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &value)
        if result == .cannotComplete || result == .noValue { return nil }
        guard result == .success, value as? String == (kAXStandardWindowSubrole as String) else { return false }
        for attribute in [kAXPositionAttribute, kAXSizeAttribute] {
            var settable = DarwinBoolean(false)
            let status = AXUIElementIsAttributeSettable(window, attribute as CFString, &settable)
            if status == .cannotComplete { return nil }
            guard status == .success, settable.boolValue else { return false }
        }
        return true
    }

    static func availableForSpaceman(_ window: AXUIElement) -> Bool {
        boolAttribute(window, kAXMinimizedAttribute as String) != true
            && boolAttribute(window, "AXFullScreen") != true
    }

    /// Automatic tiling never unminimizes a window or leaves a Full Screen Space.
    static func moveSpacemanWindow(_ window: AXUIElement, to frame: CGRect) {
        guard isTrusted(prompt: false), availableForSpaceman(window) else { return }
        let observation = Observation()
        apply(window, frame, from: nil, observation, resizeFirstWhenUnknown: true)
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        precondition(Thread.isMainThread)
        let observation = Observation()
        let value = frame(of: element, observation)
        observation.record(.readFrame, value == nil ? (observation.failure ?? .failed) : .success)
        return value
    }

    private static func frame(of element: AXUIElement, _ observation: Observation?) -> CGRect? {
        let names = [kAXPositionAttribute as String, kAXSizeAttribute as String]
        if let values = pairedAttributes(element, names),
           let origin = pointValue(values[0]), let size = sizeValue(values[1]) {
            return cocoaFrame(axOrigin: origin, size: size)
        }
        // Some AX implementations only expose these attributes individually.
        guard let origin = pointValue(copyAttribute(element, names[0], observation)),
              let size = sizeValue(copyAttribute(element, names[1], observation)) else { return nil }
        return cocoaFrame(axOrigin: origin, size: size)
    }

    private static let retries = SnapRetryController()

    static func cancelSnap(windowID: UInt32) {
        retries.cancel(key: "w\(windowID)")
    }

    private static var fullScreenExits: [UInt32: (work: SnapRetryController.Ticket, fullScreen: CGRect)] = [:]

    /// True until a window leaving full screen has settled, so a second command
    /// never mistakes a frame from the exit animation for the window's own.
    static func isFullScreen(_ element: AXUIElement, windowID: UInt32?) -> Bool {
        if let exit = windowID.flatMap({ fullScreenExits[$0] }), isCurrent(exit.work) { return true }
        return boolAttribute(element, "AXFullScreen") == true
    }

    /// Calls `then` with the settled windowed frame, or nil if it never settled.
    static func leaveFullScreen(_ element: AXUIElement, from current: CGRect, windowID id: UInt32,
                                then: @escaping (CGRect?) -> Void) {
        precondition(Thread.isMainThread)
        // A second command during the exit reads a frame from its animation.
        let fullScreen = fullScreenExits[id].flatMap { isCurrent($0.work) ? $0.fullScreen : nil } ?? current
        let work = beginSnap(element, knownID: id)
        fullScreenExits[id] = (work, fullScreen)
        AXUIElementSetAttributeValue(element, "AXFullScreen" as CFString, kCFBooleanFalse)
        FrameWrite.awaitWindowed(leaving: fullScreen, read: {
            guard boolAttribute(element, "AXFullScreen") != true, let onScreen = onScreenFrame(id),
                  let frame = frame(of: element, nil), FrameWrite.matches(frame, onScreen) else { return nil }
            return frame
        }, schedule: { delay, action in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
        }, isCurrent: { isCurrent(work) }, then: { frame in
            retries.finish(work)
            fullScreenExits[id] = nil
            then(frame)
        })
    }

    /// `onSettled` receives the frame the window came to rest at and whether that is
    /// the requested placement. It is not called for cancelled or unreadable snaps.
    static func setFrame(_ element: AXUIElement, _ wanted: CGRect, from current: CGRect? = nil,
                         windowID knownID: UInt32? = nil, onSettled: ((CGRect, Bool) -> Void)? = nil) {
        precondition(Thread.isMainThread)
        let observation = Observation()
        guard isTrusted(prompt: false) else {
            observation.record(.setFrame, .untrusted)
            return
        }
        let rect = integral(wanted)
        let work = beginSnap(element, knownID: knownID)
        func resize(from frame: CGRect?) {
            guard isCurrent(work) else { observation.record(.setFrame, .cancelled); return }
            func written() {
                if observation.scopeBlocked {
                    retries.finish(work)
                    observation.record(.setFrame, observation.failure ?? .failed)
                    return
                }
                watch(element, rect, work, observation, onSettled: onSettled)
            }
            var wrote = false
            apply(element, rect, from: frame, observation, settle: { size in
                awaitMove(element, rect, work) { current in
                    guard current else { observation.record(.setFrame, .cancelled); return }
                    size()
                }
            }, then: { wrote = true; written() })
            // A blocked Codex scope skips the writes and never calls `then`.
            if !wrote && observation.scopeBlocked { written() }
        }
        let minimized = kAXMinimizedAttribute as String
        let fullScreen = "AXFullScreen"
        let state = pairedAttributes(element, [minimized, fullScreen])
        func enabled(_ index: Int, _ name: String) -> Bool {
            if let state, let flag = state[index] as? Bool { return flag }
            return boolAttribute(element, name) == true
        }
        if enabled(0, minimized) {
            observation.observe(AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { resize(from: nil) }
            return
        }
        if enabled(1, fullScreen) {
            observation.observe(AXUIElementSetAttributeValue(element, "AXFullScreen" as CFString, kCFBooleanFalse))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { resize(from: nil) }
            return
        }
        resize(from: current)
    }

    private static func beginSnap(_ element: AXUIElement, knownID: UInt32?) -> SnapRetryController.Ticket {
        let key = (knownID ?? windowID(element)).map { "w\($0)" } ?? "e\(CFHash(element))"
        return retries.begin(key: key)
    }

    private static func isCurrent(_ work: SnapRetryController.Ticket) -> Bool {
        retries.isCurrent(work)
    }

    private static func awaitMove(_ element: AXUIElement, _ wanted: CGRect, _ work: SnapRetryController.Ticket,
                                  then: @escaping (Bool) -> Void) {
        // TextEdit's AX position reports the target at once while the window animates for
        // about 0.27 s, so watch the window server's on-screen bounds instead.
        let id = windowID(element)
        FrameWrite.awaitMove(to: wanted, read: { id.flatMap(onScreenFrame) }, schedule: { delay, action in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
        }, isCurrent: { isCurrent(work) }, then: then)
    }

    private static func watch(_ element: AXUIElement, _ wanted: CGRect,
                              _ work: SnapRetryController.Ticket, _ observation: Observation,
                              onSettled: ((CGRect, Bool) -> Void)?) {
        var observed: CGRect?
        var beforeRetry: CGRect?
        retries.watch(work, schedule: { delay, action in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
        }, matches: {
            guard !observation.scopeBlocked else { return nil }
            guard isTrusted(prompt: false) else { observation.failure = .untrusted; return nil }
            observed = frame(of: element, observation)
            return observed.map {
                FrameWrite.matches($0, wanted) || FrameWrite.settledInSteps($0, beforeRetry: beforeRetry, wanted: wanted)
            }
        }, retryThen: { done in
            beforeRetry = observed
            // A dropped move leaves the window where it was, so the retry waits for it too.
            var finished = false
            apply(element, wanted, from: observed, observation, settle: { size in
                awaitMove(element, wanted, work) { current in
                    if current { size() } else { done() }
                }
            }, then: { finished = true; done() })
            if !finished && observation.scopeBlocked { done() }
        }, completion: { result in
            switch result {
            case .matched, .mismatched:
                guard let observed else { observation.record(.setFrame, observation.failure ?? .failed); return }
                keepOnDisplay(element, observed, wanted, retries.begin(after: work), observation,
                              placed: result == .matched, onSettled: onSettled)
            case .cancelled: observation.record(.setFrame, .cancelled)
            case .unavailable: observation.record(.setFrame, observation.failure ?? .failed)
            }
        })
    }

    /// An app may keep a size larger than the one requested. Leave that size alone,
    /// but bring the window back inside the display the snap was for.
    private static func keepOnDisplay(_ element: AXUIElement, _ observed: CGRect, _ wanted: CGRect,
                                      _ work: SnapRetryController.Ticket, _ observation: Observation,
                                      placed: Bool, onSettled: ((CGRect, Bool) -> Void)?) {
        func finish(_ frame: CGRect?) {
            retries.finish(work)
            observation.record(.setFrame, placed ? .success : observation.failure ?? .failed)
            if let frame { onSettled?(frame, placed) }
        }
        func bringInside() {
            guard let area = display(containing: wanted, among: displays())?.visibleFrame,
                  let inside = SnapGeometry.movedInside(observed, area: area) else { finish(observed); return }
            apply(element, inside, from: observed, observation)
            awaitMove(element, inside, work) { current in
                guard current else { observation.record(.setFrame, .cancelled); return }
                finish(frame(of: element, observation))
            }
        }
        if placed { bringInside(); return }
        // A mismatched window may still be moving. Act only on one that has stopped.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard isCurrent(work) else { observation.record(.setFrame, .cancelled); return }
            guard let now = frame(of: element, observation), FrameWrite.matches(now, observed) else { finish(nil); return }
            bringInside()
        }
    }

    private static func integral(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX.rounded(),
            y: rect.minY.rounded(),
            width: rect.width.rounded(),
            height: rect.height.rounded()
        )
    }

    private static func apply(_ element: AXUIElement, _ frame: CGRect, from current: CGRect?,
                              _ observation: Observation, resizeFirstWhenUnknown: Bool = false,
                              settle: ((@escaping () -> Void) -> Void)? = nil, then: @escaping () -> Void = {}) {
        var point = axOrigin(for: frame)
        var size = frame.size
        guard let pointValue = AXValueCreate(.cgPoint, &point),
              let sizeValue = AXValueCreate(.cgSize, &size) else { observation.failure = .failed; return }
        let sizeName = kAXSizeAttribute as CFString
        let positionName = kAXPositionAttribute as CFString
        let center = CGPoint(x: frame.midX, y: frame.midY)
        func writeFrame(settle: ((@escaping () -> Void) -> Void)?) {
            FrameWrite.apply(from: current, to: frame, within: NSScreen.screens.first { $0.frame.contains(center) }?.visibleFrame,
                             resizeFirstWhenUnknown: resizeFirstWhenUnknown, position: {
                observation.observe(AXUIElementSetAttributeValue(element, positionName, pointValue))
            }, size: {
                observation.observe(AXUIElementSetAttributeValue(element, sizeName, sizeValue))
            }, settle: settle, completion: then)
        }
        guard reduceCodexSnapAnimation, let current, current.size != frame.size,
              current.minX != frame.minX || current.maxY != frame.maxY else { writeFrame(settle: settle); return }
        // The Codex scope must surround every write synchronously, so only Codex windows skip the settle.
        withUnanimatedCodexFrame(element, observation) { codex in writeFrame(settle: codex ? nil : settle) }
    }

    private static func withUnanimatedCodexFrame(_ window: AXUIElement, _ observation: Observation, _ body: (_ codex: Bool) -> Void) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success, pid > 0,
              let owner = NSRunningApplication(processIdentifier: pid),
              owner.bundleIdentifier == "com.openai.codex",
              let launch = owner.launchDate,
              !NSWorkspace.shared.isVoiceOverEnabled, !NSWorkspace.shared.isSwitchControlEnabled
        else { body(false); return }
        let app = AXUIElementCreateApplication(pid)
        // Electron uses this flag for an explicit assistive-client request.
        // Never interrupt that mode, even briefly, to change a window's frame.
        let allowScope = boolAttribute(app, "AXManualAccessibility") != true
        let name = "AXEnhancedUserInterface"
        if let previous = failedScopeOwner {
            if !previous.isTerminated, previous == owner, boolAttribute(app, name) != true {
                observation.scopeBlocked = true
                observation.failure = .failed
                return
            }
            failedScopeOwner = nil
        }
        func sameTarget() -> Bool {
            guard !owner.isTerminated, let running = NSRunningApplication(processIdentifier: pid) else { return false }
            return running == owner && running.launchDate == launch
        }
        let outcome = EnhancedUIScope.perform(eligible: allowScope, sameTarget: sameTarget,
            current: { boolAttribute(app, name) },
            writable: {
                var writable = DarwinBoolean(false)
                return AXUIElementIsAttributeSettable(app, name as CFString, &writable) == .success && writable.boolValue
            }, set: { enabled in
                AXUIElementSetAttributeValue(app, name as CFString, enabled ? kCFBooleanTrue : kCFBooleanFalse) == .success
            }, writeFrame: { body(true) })
        HealthRuntime.shared.collector.recordFrameScope(outcome)
        switch outcome {
        case .restoreFailed:
            failedScopeOwner = owner
            observation.failure = .failed
            observation.scopeBlocked = true
        case .targetExited:
            observation.failure = .cancelled
            observation.scopeBlocked = true
        default: break
        }

    }

    static func displays() -> [Display] {
        NSScreen.screens.map {
            Display(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }.sorted { lhs, rhs in
            if lhs.frame.minX != rhs.frame.minX { return lhs.frame.minX < rhs.frame.minX }
            return lhs.frame.minY < rhs.frame.minY
        }
    }

    static func display(containing frame: CGRect, among displays: [Display]) -> Display? {
        SnapGeometry.displayIndex(for: frame, among: displays).map { displays[$0] }
    }

    private static func isSnapable(_ element: AXUIElement) -> Bool {
        let role = role(of: element)
        let subrole = subrole(of: element)
        if role == "AXSheet" || role == "AXDialog" || role == "AXSystemDialog" { return false }
        if subrole == "AXDialog" || subrole == "AXSystemDialog" || subrole == "AXSheet" { return false }
        return true
    }

    private static func applicationWindows(_ app: AXUIElement, _ observation: Observation? = nil) -> [AXUIElement] {
        guard let value = copyAttribute(app, kAXWindowsAttribute as String, observation) else { return [] }
        return axElements(value)
    }

    private static func copyElement(_ element: AXUIElement, _ name: String, _ observation: Observation? = nil) -> AXUIElement? {
        guard let value = copyAttribute(element, name, observation) else { return nil }
        return self.element(value)
    }

    private static func axElements(_ value: CFTypeRef) -> [AXUIElement] {
        guard CFGetTypeID(value) == CFArrayGetTypeID() else { return [] }
        let array = value as! CFArray
        var result: [AXUIElement] = []
        let count = CFArrayGetCount(array)
        for index in 0..<count {
            guard let pointer = CFArrayGetValueAtIndex(array, index) else { continue }
            result.append(Unmanaged<AXUIElement>.fromOpaque(pointer).takeUnretainedValue())
        }
        return result
    }

    private static func boolAttribute(_ element: AXUIElement, _ name: String) -> Bool? {
        guard let value = copyAttribute(element, name) else { return nil }
        if let bool = value as? Bool { return bool }
        if CFGetTypeID(value) == CFBooleanGetTypeID() {
            return CFBooleanGetValue((value as! CFBoolean))
        }
        return nil
    }

    private static func elementAt(_ cocoaPoint: CGPoint) -> AXUIElement? {
        let point = axPoint(from: cocoaPoint)
        var element: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element)
        guard err == .success else { return nil }
        return element
    }

    private static func windowAncestor(_ element: AXUIElement) -> AXUIElement? {
        var current: AXUIElement? = element
        for _ in 0..<10 {
            guard let node = current else { return nil }
            if role(of: node) == (kAXWindowRole as String) { return node }
            guard let parent = copyAttribute(node, kAXParentAttribute as String) else { return nil }
            current = self.element(parent)
        }
        return nil
    }

    private static func role(of element: AXUIElement) -> String {
        stringAttribute(element, kAXRoleAttribute as String)
    }

    private static func subrole(of element: AXUIElement) -> String {
        stringAttribute(element, kAXSubroleAttribute as String)
    }

    private static func stringAttribute(_ element: AXUIElement, _ name: String) -> String {
        guard let value = copyAttribute(element, name) else { return "" }
        return value as? String ?? ""
    }

    private static func pairedAttributes(_ element: AXUIElement, _ names: [String]) -> [AnyObject]? {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &values) == .success,
              let result = values as? [AnyObject], result.count == names.count else { return nil }
        return result
    }

    private static func copyAttribute(_ element: AXUIElement, _ name: String, _ observation: Observation? = nil) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        observation?.observe(error)
        guard error == .success else { return nil }
        return value
    }

    private static func element(_ value: CFTypeRef) -> AXUIElement? {
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func pointValue(_ value: CFTypeRef?) -> CGPoint? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    private static func sizeValue(_ value: CFTypeRef?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    /// Accessibility positions use the top-left of the primary display.
    private static var primaryTop: CGFloat {
        NSScreen.screens.first?.frame.maxY ?? 0
    }

    private static func axPoint(from cocoa: CGPoint) -> CGPoint {
        CGPoint(x: cocoa.x, y: primaryTop - cocoa.y)
    }

    private static func axOrigin(for cocoaFrame: CGRect) -> CGPoint {
        CGPoint(x: cocoaFrame.minX, y: primaryTop - cocoaFrame.maxY)
    }

    private static func cocoaFrame(axOrigin: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: axOrigin.x, y: primaryTop - axOrigin.y - size.height, width: size.width, height: size.height)
    }
}
