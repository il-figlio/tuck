import AppKit

final class FrontAppTracker {
    private(set) var lastOther: NSRunningApplication?

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self,
            selector: #selector(activated(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        note(NSWorkspace.shared.frontmostApplication)
    }

    func target() -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, !isUs(front) {
            return front
        }
        return lastOther
    }

    private func isUs(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    @objc private func activated(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        self.note(app)
    }

    private func note(_ app: NSRunningApplication?) {
        guard let app, !isUs(app), app.activationPolicy == .regular else { return }
        lastOther = app
    }
}
