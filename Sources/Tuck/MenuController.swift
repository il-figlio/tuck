import AppKit
import TuckCore

final class MenuController: NSObject, NSMenuDelegate, NSMenuItemValidation {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let model: AppModel
    private let tracker: FrontAppTracker
    private let spaceman: SpacemanController
    private let showSettings: () -> Void
    private let checkForUpdates: () -> Void
    private let runCommand: (UInt32) -> Void
    private let refreshInput: () -> Void

    init(
        model: AppModel,
        tracker: FrontAppTracker,
        spaceman: SpacemanController,
        showSettings: @escaping () -> Void,
        checkForUpdates: @escaping () -> Void,
        runCommand: @escaping (UInt32) -> Void,
        refreshInput: @escaping () -> Void
    ) {
        self.model = model
        self.tracker = tracker
        self.spaceman = spaceman
        self.showSettings = showSettings
        self.checkForUpdates = checkForUpdates
        self.runCommand = runCommand
        self.refreshInput = refreshInput
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        if let button = statusItem.button {
            let asset = Bundle.main.url(forResource: "TuckMenu", withExtension: "pdf")
            let image = asset.flatMap(NSImage.init(contentsOf:))
                ?? NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "Tuck")
            image?.isTemplate = true
            image?.accessibilityDescription = "Tuck"
            button.image = image
            button.toolTip = "Tuck"
        }
        statusItem.menu = menu
        installApplicationMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshInput()
        rebuild()
    }

    private func rebuild() {
        menu.removeAllItems()
        let quickCommands = [
            ("left", "Snap Left", "arrow.left.to.line"),
            ("right", "Snap Right", "arrow.right.to.line"),
            ("maximize", "Fill Screen", "arrow.up.left.and.arrow.down.right"),
            ("restore", "Restore Window", "arrow.uturn.backward"),
        ]
        let quickIDs = Set(quickCommands.map { $0.0 })
        let multipleDisplays = NSScreen.screens.count > 1
        for (id, title, symbol) in quickCommands {
            guard let command = Catalog.command(id: id) else { continue }
            let item = commandItem(command, title: title)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }

        let layouts = NSMenu()
        layouts.autoenablesItems = false
        for group in Catalog.groups {
            let commands = group.commands.filter { !quickIDs.contains($0.id) }
            guard !commands.isEmpty else { continue }
            if !layouts.items.isEmpty { layouts.addItem(.separator()) }
            for command in commands {
                let item = commandItem(command)
                if command.placement == .nextDisplay || command.placement == .previousDisplay {
                    item.isEnabled = multipleDisplays && model.accessibilityTrusted
                }
                layouts.addItem(item)
            }
        }
        let more = NSMenuItem(title: "More Layouts", action: nil, keyEquivalent: "")
        more.submenu = layouts
        menu.addItem(more)
        menu.addItem(.separator())

        menu.addItem(spacemanItem())

        let settingsTitle = model.accessibilityTrusted && !model.isTranslocated ? "Settings…" : "Set Up Tuck…"
        let settings = NSMenuItem(title: settingsTitle, action: #selector(openSettings(_:)), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(updatesItem())

        let front = tracker.target()
        let name = front?.localizedName ?? "Front App"
        let ignore = NSMenuItem(title: "Ignore \(name)", action: #selector(toggleIgnore(_:)), keyEquivalent: "")
        ignore.target = self
        if let bundle = front?.bundleIdentifier, model.settings.ignoredBundleIDs.contains(bundle) {
            ignore.state = .on
        }
        ignore.isEnabled = front?.bundleIdentifier != nil
        menu.addItem(ignore)

        let quit = NSMenuItem(title: "Quit Tuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        quit.keyEquivalentModifierMask = [.command]
        menu.addItem(quit)
    }

    private func commandItem(_ command: Command, title: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title ?? command.title, action: #selector(invoke(_:)), keyEquivalent: "")
        item.target = self
        item.tag = Int(command.hotkeyID)
        item.isEnabled = model.accessibilityTrusted
        if let shortcut = model.settings.shortcut(for: command) {
            item.keyEquivalent = Keys.menuKeyEquivalent(shortcut.keyCode)
            item.keyEquivalentModifierMask = modifierMask(shortcut)
        }
        return item
    }

    @objc private func invoke(_ sender: NSMenuItem) {
        runCommand(UInt32(sender.tag))
    }

    @objc private func toggleIgnore(_ sender: NSMenuItem) {
        guard let bundle = tracker.target()?.bundleIdentifier else { return }
        model.toggleIgnored(bundle)
    }

    @objc private func openSettings(_ sender: NSMenuItem) {
        showSettings()
    }

    private func updatesItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(openUpdates(_:)), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openUpdates(_ sender: NSMenuItem) { checkForUpdates() }

    private func installApplicationMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(title: "Tuck", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "Tuck")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let about = NSMenuItem(title: "About Tuck", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        about.target = NSApp
        appMenu.addItem(about)
        appMenu.addItem(updatesItem())
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(spacemanItem())
        appMenu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Tuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        appMenu.addItem(quit)

        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: "Window")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        windowMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    @objc private func toggleSpaceman(_ sender: NSMenuItem) {
        if spaceman.isEnabled { spaceman.stop() } else { spaceman.start() }
    }

    private func spacemanItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Spaceman Mode", action: #selector(toggleSpaceman(_:)), keyEquivalent: "")
        item.target = self
        item.toolTip = "Experimental. Tile open windows and rebalance as windows open or close."
        item.isEnabled = validateMenuItem(item)
        return item
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleSpaceman(_:)) {
            menuItem.state = spaceman.isEnabled ? .on : .off
            return model.accessibilityTrusted
        }
        return true
    }

    private func modifierMask(_ shortcut: Shortcut) -> NSEvent.ModifierFlags {
        var mask: NSEvent.ModifierFlags = []
        if shortcut.carbonModifiers & CarbonMod.control != 0 { mask.insert(.control) }
        if shortcut.carbonModifiers & CarbonMod.option != 0 { mask.insert(.option) }
        if shortcut.carbonModifiers & CarbonMod.shift != 0 { mask.insert(.shift) }
        if shortcut.carbonModifiers & CarbonMod.command != 0 { mask.insert(.command) }
        return mask
    }
}
