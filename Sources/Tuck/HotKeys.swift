import Carbon
import CoreGraphics
import Foundation
import TuckCore

private let tuckSignature: OSType = 0x5455434B

private func tuckHotKeyHandler(_ next: EventHandlerCallRef?, _ event: EventRef?,
                               _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event, let userData else { return noErr }
    var id = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                  EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard status == noErr, id.signature == tuckSignature else { return status }
    let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
    center.carbonEvent(id.id, pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
    return noErr
}

private func tuckTapCallback(_ proxy: CGEventTapProxy, _ type: CGEventType,
                             _ event: CGEvent, _ userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    return Unmanaged<HotKeyCenter>.fromOpaque(userInfo).takeUnretainedValue().receive(type: type, event: event)
}

/// Public entry points and delivery are main-thread-only. Tap state, routing,
/// and recovery are serialized on KeyboardRunLoop, never on AppKit's run loop.
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    // Only the process-lifetime singleton and isolated selfTest may own a tap.
    // selfTest never installs OS registrations and explicitly unregisters.
    private init() {}
    var onDiscardedShortcut: (() -> Void)?
    var onCommand: ((UInt32, TimeInterval, pid_t) -> Void)?
    /// Delivered on main, only when the privacy-safe status changes.
    var onDiagnostics: ((KeyboardDiagnostics) -> Void)?
    var onHealthEvent: ((HealthCounter) -> Void)?
    private(set) var diagnostics = KeyboardDiagnostics(backend: .stopped, trusted: false,
        tapEnabled: false, recoveryCount: 0, carbonRegistrationFailures: 0)

    // Keyboard executor only. userInfo is unretained: teardown synchronously
    // invalidates/removes the tap before this owner may be released.
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var commands: [Shortcut: UInt32] = [:]
    private var router = ShortcutRouter()
    private var keyboardTarget: pid_t?
    private var foldWithShiftOptionArrows = false
    private var tapTrusted = false
    private var recoveryCount: UInt64 = 0
    private var generation: UInt64 = 0

    // Main only.
    private var lifecycle = KeyboardLifecycle()
    private var registeredShortcuts: [Shortcut?]?
    private var registeredFolds = false
    private var carbonRefs: [EventHotKeyRef] = []
    private var carbonHandler: EventHandlerRef?
    private var carbonHeld = KeyboardPressState()
    private var carbonFailures = 0
    private var deliveryGeneration: UInt64 = 0
    private var trusted = false
    private var foregroundTarget: pid_t?

    var tapIsRunning: Bool {
        KeyboardRunLoop.shared.sync { self.tap.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false }
    }

    @discardableResult
    func register(_ settings: TuckSettings) -> Int {
        precondition(Thread.isMainThread)
        let shortcuts = Catalog.all.map { settings.shortcut(for: $0) }
        let folds = settings.foldWithShiftOptionArrows
        let shortcutsChanged = registeredShortcuts != shortcuts
        guard shortcutsChanged || registeredFolds != folds else {
            return carbonFailures
        }
        registeredShortcuts = shortcuts
        registeredFolds = folds
        advanceGeneration()
        let map = Dictionary(zip(Catalog.all, shortcuts).compactMap { command, shortcut in
            shortcut.map { ($0, command.hotkeyID) }
        }, uniquingKeysWith: { _, last in last })
        KeyboardRunLoop.shared.sync {
            self.commands = map
            self.foldWithShiftOptionArrows = folds
        }
        if shortcutsChanged { unregisterCarbon() }
        maintain()
        return carbonFailures
    }

    func updateForeground(target: pid_t?) {
        precondition(Thread.isMainThread)
        guard foregroundTarget != target else { return }
        foregroundTarget = target
        deliveryGeneration &+= 1
        let ticket = deliveryGeneration
        KeyboardRunLoop.shared.sync {
            self.generation = ticket
            self.keyboardTarget = target
        }
    }

    func maintain() {
        precondition(Thread.isMainThread)
        trusted = WindowAX.isTrusted(prompt: false)
        if !trusted && diagnostics.trusted { advanceGeneration() }
        KeyboardRunLoop.shared.sync { self.tapTrusted = self.trusted }
        if foregroundTarget == nil { unregisterCarbon() }
        lifecycle.maintain(registered: registeredShortcuts != nil && trusted, trusted: trusted,
            removeCarbon: { self.unregisterCarbon() },
            stopTap: { KeyboardRunLoop.shared.sync { self.tearDownTap() } },
            startOrRecoverTap: { KeyboardRunLoop.shared.sync { self.installOrRecoverTap() } },
            startCarbon: { self.installCarbon() })
        publishDiagnostics()
    }

    func unregister() {
        precondition(Thread.isMainThread)
        registeredShortcuts = nil
        advanceGeneration()
        KeyboardRunLoop.shared.sync {
            self.tapTrusted = false
            self.commands.removeAll()
            self.tearDownTap()
        }
        unregisterCarbon()
        lifecycle = KeyboardLifecycle()
        publishDiagnostics()
    }

    private func advanceGeneration() {
        deliveryGeneration &+= 1
        let value = deliveryGeneration
        KeyboardRunLoop.shared.sync { self.generation = value }
    }

    private func tearDownTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(KeyboardRunLoop.shared.runLoop, source, .commonModes) }
        tap = nil
        source = nil
        router.reset()
    }

    private func installOrRecoverTap() -> Bool {
        if let tap, CFMachPortIsValid(tap) {
            if !CGEvent.tapIsEnabled(tap: tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
                recoveryCount &+= 1
            }
            if CGEvent.tapIsEnabled(tap: tap) { return true }
        }
        tearDownTap()
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        for location: CGEventTapLocation in [.cghidEventTap, .cgSessionEventTap] {
            guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap,
                options: .defaultTap, eventsOfInterest: mask, callback: tuckTapCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()) else { continue }
            guard let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
                CFMachPortInvalidate(port); continue
            }
            // Publish ownership before adding the source; callbacks cannot see a
            // half-installed tap because installation runs on their executor.
            tap = port
            source = newSource
            CFRunLoopAddSource(KeyboardRunLoop.shared.runLoop, newSource, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            if CGEvent.tapIsEnabled(tap: port) { return true }
            tearDownTap()
        }
        // One failure means neither HID nor session location could be enabled.
        DispatchQueue.main.async { [weak self] in self?.onHealthEvent?(.tapInstallFailures) }
        return false
    }

    fileprivate func receive(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Recovery cannot wait for main. Recheck trust without prompting;
            // never blindly re-enable after permission has been revoked.
            router.reset()
            tapTrusted = WindowAX.isTrusted(prompt: false)
            if tapTrusted, let tap, CFMachPortIsValid(tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
                recoveryCount &+= 1
            } else { tearDownTap() }
            DispatchQueue.main.async { [weak self] in
                self?.onHealthEvent?(type == .tapDisabledByTimeout ? .tapTimeouts : .tapUserDisables)
                self?.maintain()
            }
            return Unmanaged.passUnretained(event)
        }
        guard tapTrusted, type == .keyDown else { return Unmanaged.passUnretained(event) }
        let keyCode = UInt32(clamping: event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let mods = ShortcutMatch.carbonModifiers(control: flags.contains(.maskControl),
            option: flags.contains(.maskAlternate), shift: flags.contains(.maskShift), command: flags.contains(.maskCommand))
        var match = keyboardTarget == nil ? nil : commands[Shortcut(keyCode: keyCode, carbonModifiers: mods)]
        if match == nil, keyboardTarget != nil, foldWithShiftOptionArrows, mods == CarbonMod.shift | CarbonMod.option {
            match = [123: 201, 124: 202, 125: 203, 126: 204][keyCode]
        }
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let action = router.receive(keyCode: keyCode, isRepeat: isRepeat, command: match)
        guard case .deliver(let id) = action, let target = keyboardTarget else {
            return action == .pass ? Unmanaged.passUnretained(event) : nil
        }
        let ticket = generation
        let timestamp = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.deliveryGeneration == ticket else {
                self.onDiscardedShortcut?()
                return
            }
            self.onCommand?(id, timestamp, target)
        }
        return nil
    }

    fileprivate func carbonEvent(_ id: UInt32, pressed: Bool) {
        precondition(Thread.isMainThread)
        guard trusted, let target = foregroundTarget, !carbonRefs.isEmpty else { return }
        guard carbonHeld.receive(id, pressed: pressed) else { return }
        onCommand?(id, ProcessInfo.processInfo.systemUptime, target)
    }

    private func unregisterCarbon() {
        for ref in carbonRefs { UnregisterEventHotKey(ref) }
        carbonRefs.removeAll()
        carbonHeld.reset()
        if let carbonHandler { RemoveEventHandler(carbonHandler) }
        carbonHandler = nil
        carbonFailures = 0
    }

    private func installCarbon() {
        guard foregroundTarget != nil, carbonHandler == nil, let shortcuts = registeredShortcuts else { return }
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let status = InstallEventHandler(GetApplicationEventTarget(), tuckHotKeyHandler, 2, &specs,
            Unmanaged.passUnretained(self).toOpaque(), &carbonHandler)
        guard status == noErr else { carbonFailures = shortcuts.compactMap { $0 }.count; return }
        for (command, shortcut) in zip(Catalog.all, shortcuts) {
            guard let shortcut else { continue }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers,
                EventHotKeyID(signature: tuckSignature, id: command.hotkeyID), GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { carbonRefs.append(ref) } else { carbonFailures += 1 }
        }
    }

    private func publishDiagnostics() {
        let snapshot = KeyboardRunLoop.shared.sync {
            KeyboardDiagnostics(backend: self.lifecycle.backend, trusted: self.trusted,
                tapEnabled: self.tap.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false,
                recoveryCount: self.recoveryCount, carbonRegistrationFailures: self.carbonFailures)
        }
        if snapshot.recoveryCount > diagnostics.recoveryCount {
            onHealthEvent?(.tapRecoveries)
        }
        guard snapshot != diagnostics else { return }
        diagnostics = snapshot
        onDiagnostics?(snapshot)
    }

    /// Isolated callback smoke check. Constructs but never posts CGEvents,
    /// installs no taps/Carbon bindings, and blocks main until callbacks finish.
    static func selfTest() -> Bool {
        precondition(Thread.isMainThread)
        let center = HotKeyCenter()
        var received: [UInt32] = []
        center.onCommand = { id, _, pid in
            if pid == 123 { received.append(id) }
        }
        let completed = DispatchSemaphore(value: 0)
        var routed = false
        CFRunLoopPerformBlock(KeyboardRunLoop.shared.runLoop, CFRunLoopMode.commonModes.rawValue) {
            center.tapTrusted = true
            center.keyboardTarget = 123
            center.commands = [Shortcut(keyCode: 123, carbonModifiers: CarbonMod.control | CarbonMod.option): 1]
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 123, keyDown: true) else {
                completed.signal(); return
            }
            event.flags = [.maskControl, .maskAlternate]
            let first = center.receive(type: .keyDown, event: event) == nil
            let second = center.receive(type: .keyDown, event: event) == nil
            event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
            let repeatConsumed = center.receive(type: .keyDown, event: event) == nil
            event.flags = [.maskControl]
            let liftedRepeatConsumed = center.receive(type: .keyDown, event: event) == nil
            event.setIntegerValueField(.keyboardEventKeycode, value: 124)
            let otherRepeatPassed = center.receive(type: .keyDown, event: event) != nil
            event.setIntegerValueField(.keyboardEventKeycode, value: 123)
            event.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
            event.flags = [.maskShift, .maskAlternate]
            let defaultFoldPassed = center.receive(type: .keyDown, event: event) != nil
            center.foldWithShiftOptionArrows = true
            let optedInFoldConsumed = center.receive(type: .keyDown, event: event) == nil
            center.commands[Shortcut(keyCode: 123, carbonModifiers: CarbonMod.shift | CarbonMod.option)] = 2
            let customBindingConsumed = center.receive(type: .keyDown, event: event) == nil
            center.keyboardTarget = nil
            let blockedBindingPassed = center.receive(type: .keyDown, event: event) != nil
            event.flags = [.maskControl, .maskAlternate]
            let blockedDefaultPassed = center.receive(type: .keyDown, event: event) != nil
            routed = first && second && repeatConsumed && liftedRepeatConsumed && otherRepeatPassed
                && defaultFoldPassed && optedInFoldConsumed
                && customBindingConsumed && blockedBindingPassed && blockedDefaultPassed
            completed.signal()
        }
        CFRunLoopWakeUp(KeyboardRunLoop.shared.runLoop)
        // A bounded wait proves callback routing does not depend on main making
        // progress. Queue ordering, not a timing benchmark, is the assertion.
        guard completed.wait(timeout: .now() + 2) == .success else { return false }
        let deadline = Date().addingTimeInterval(2)
        while received.count < 4, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        // A recognized shortcut can become stale while main is busy switching targets.
        var discarded = 0
        center.onDiscardedShortcut = { discarded += 1 }
        let staleConsumed = KeyboardRunLoop.shared.sync {
            center.keyboardTarget = 123
            center.commands = [Shortcut(keyCode: 123, carbonModifiers: CarbonMod.control | CarbonMod.option): 1]
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 123, keyDown: true) else { return false }
            event.flags = [.maskControl, .maskAlternate]
            return center.receive(type: .keyDown, event: event) == nil
        }
        center.updateForeground(target: 321)
        let staleDeadline = Date().addingTimeInterval(2)
        while discarded == 0, Date() < staleDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        center.unregister()
        return routed && received == [1, 1, 201, 2] && staleConsumed && discarded == 1
    }
}
