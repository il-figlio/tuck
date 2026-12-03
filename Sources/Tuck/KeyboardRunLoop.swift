import Foundation

/// Keep the keyboard tap responsive when AppKit or a target application's AX
/// implementation stalls the main thread. Window operations still run on main.
final class KeyboardRunLoop {
    static let shared = KeyboardRunLoop()
    let runLoop: CFRunLoop

    /// Lifecycle mutations and callbacks share one executor. Never synchronously
    /// dispatch from this executor to main: main may be waiting here.
    func sync<T>(_ body: @escaping () -> T) -> T {
        if CFRunLoopGetCurrent() === runLoop { return body() }
        let done = DispatchSemaphore(value: 0)
        var result: T!
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
            result = body()
            done.signal()
        }
        CFRunLoopWakeUp(runLoop)
        done.wait()
        return result
    }

    private init() {
        let ready = DispatchSemaphore(value: 0)
        var loop: CFRunLoop!
        let thread = Thread {
            let current = CFRunLoopGetCurrent()!
            // A source keeps the loop alive before the first keyboard tap arrives.
            var context = CFRunLoopSourceContext()
            let keepAlive = CFRunLoopSourceCreate(nil, 0, &context)!
            CFRunLoopAddSource(current, keepAlive, .commonModes)
            loop = current
            ready.signal()
            CFRunLoopRun()
            CFRunLoopRemoveSource(current, keepAlive, .commonModes)
        }
        thread.name = "Tuck keyboard input"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        runLoop = loop
    }
}
