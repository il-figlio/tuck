import AppKit

final class PreviewPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        level = .statusBar
        ignoresMouseEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.28).cgColor
        view.layer?.cornerRadius = 10
        view.layer?.borderWidth = 2
        view.layer?.borderColor = NSColor.systemBlue.withAlphaComponent(0.95).cgColor
        contentView = view
    }

    func show(frame: CGRect) {
        let inset = frame.insetBy(dx: 4, dy: 4)
        guard inset.width > 2, inset.height > 2 else {
            hide()
            return
        }
        let alreadyVisible = isVisible
        setFrame(inset, display: false)
        if !alreadyVisible { orderFrontRegardless() }
    }

    func hide() {
        guard isVisible else { return }
        orderOut(nil)
    }
}

final class ZoneOverlay: NSPanel {
    private let zoneView = ZoneBandView()

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        ignoresMouseEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = zoneView
    }

    func show(screens: [CGRect], edge: CGFloat) {
        let union = screens.reduce(CGRect.null) { $0.union($1) }
        guard !union.isNull, !union.isInfinite else {
            hide()
            return
        }
        let alreadyVisible = isVisible
        let sameFrame = frame.equalTo(union)
        if !sameFrame { setFrame(union, display: false) }
        zoneView.screens = screens
        zoneView.edge = edge
        zoneView.panelOrigin = union.origin
        zoneView.needsDisplay = true
        if !alreadyVisible { orderFrontRegardless() }
    }

    func hide() {
        guard isVisible else { return }
        orderOut(nil)
    }
}

private final class ZoneBandView: NSView {
    var screens: [CGRect] = []
    var edge: CGFloat = 8
    var panelOrigin: CGPoint = .zero

    override func draw(_ dirtyRect: NSRect) {
        for screen in screens {
            let outer = screen.offsetBy(dx: -panelOrigin.x, dy: -panelOrigin.y)
            let inner = outer.insetBy(dx: edge, dy: edge)
            guard inner.width > 0, inner.height > 0 else { continue }
            let path = NSBezierPath(rect: outer)
            path.append(NSBezierPath(rect: inner))
            path.windingRule = .evenOdd
            NSColor.systemBlue.withAlphaComponent(0.22).setFill()
            path.fill()
        }
    }
}
