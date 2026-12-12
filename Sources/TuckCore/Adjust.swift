import Foundation

public enum TuckNotify {
    public static let reload = Notification.Name("xyz.roguelitelabs.tuck.reload")
}

public struct AdjustOutcome: Equatable {
    public var text: String
    public var wrote: Bool

    public init(text: String, wrote: Bool) {
        self.text = text
        self.wrote = wrote
    }
}

public enum AdjustError: Error, Equatable, CustomStringConvertible {
    case usage(String)
    case unknownSetting(String)
    case unknownCommand(String)
    case ambiguous(String, [String])
    case outOfRange(String, Double, Double)
    case needsNumber(String)
    case needsSwitch(String)
    case unknownKey(String)
    case needsModifier
    case conflict(String)

    public var description: String {
        switch self {
        case .usage(let text):
            return text
        case .unknownSetting(let name):
            return "Unknown setting \"\(name)\". \(Adjust.settingUsage)"
        case .unknownCommand(let name):
            return "No command \"\(name)\". Run tuckctl show for the names."
        case .ambiguous(let name, let matches):
            return "\"\(name)\" matches \(matches.joined(separator: ", "))."
        case .outOfRange(let name, let low, let high):
            return "\(name) must be from \(Adjust.number(low)) to \(Adjust.number(high))."
        case .needsNumber(let name):
            return "\(name) needs a number."
        case .needsSwitch(let name):
            return "\(name) is on or off."
        case .unknownKey(let name):
            return "Unknown key \"\(name)\"."
        case .needsModifier:
            return "Add Control, Option, or Command."
        case .conflict(let title):
            return "Already used by \(title)."
        }
    }
}

public enum Adjust {
    static let numberRanges: [String: ClosedRange<Double>] = ["margin": 0...48, "edge": 2...32, "corner": 48...280]
    static let switchNames = ["drag", "restore", "highlight", "tight", "folds", "codexsnap"]
    public static let settingUsage = "Settings: margin 0-48, edge 2-32, corner 48-280, drag, restore, highlight, tight, folds, codexsnap."

    public static let help = """
    tuckctl
      Show spacing, dragging, shortcuts, and ignored apps.

    tuckctl get <setting-or-command>
    tuckctl set margin <0-48>
    tuckctl set edge <2-32>
    tuckctl set corner <48-280>
    tuckctl set \(switchNames.joined(separator: "|")) on|off
    tuckctl bind <command> <shortcut>
    tuckctl unbind <command>
    tuckctl reset
    tuckctl ignore <bundle-id>
    tuckctl unignore <bundle-id>

    Shortcuts look like ctrl+opt+left, ctrl-opt-d, or ⌃⌥←.
    A shortcut needs Control, Option, or Command.
    tuckctl capabilities --json
    tuckctl show --json
    tuckctl apply --json [--dry-run] < plan.json
    tuckctl undo --json
    tuckctl doctor [--json]
    The running app reloads after a change.
    """

    public static func perform(_ args: [String], defaults: UserDefaults) throws -> AdjustOutcome {
        let head = args.first?.lowercased() ?? "show"
        switch head {
        case "show", "status":
            guard args.count <= 1 else { throw AdjustError.usage("tuckctl show") }
            return AdjustOutcome(text: render(SettingsStore.load(defaults: defaults)), wrote: false)
        case "help", "-h", "--help":
            return AdjustOutcome(text: help, wrote: false)
        case "get":
            guard args.count == 2 else { throw AdjustError.usage("tuckctl get <setting-or-command>") }
            return AdjustOutcome(text: try read(args[1], from: SettingsStore.load(defaults: defaults)), wrote: false)
        default:
            var state = try SettingsDocument.read(from: defaults)
            let text = try mutate(args, settings: &state.settings)
            try state.write(to: defaults)
            return AdjustOutcome(text: text, wrote: true)
        }
    }

    static func mutate(_ args: [String], settings: inout TuckSettings) throws -> String {
        let head = args.first?.lowercased() ?? ""
        switch head {
        case "set":
            guard args.count == 3 else { throw AdjustError.usage("tuckctl set <setting> <value>") }
            return try applySet(&settings, key: args[1], value: args[2])
        case "bind":
            guard args.count == 3 else { throw AdjustError.usage("tuckctl bind <command> <shortcut>") }
            return try applyBind(&settings, command: args[1], shortcut: args[2])
        case "unbind":
            guard args.count == 2 else { throw AdjustError.usage("tuckctl unbind <command>") }
            let command = try command(args[1])
            settings.shortcuts.removeValue(forKey: command.id)
            return "\(command.title) has no shortcut."
        case "reset":
            guard args.count == 1 || (args.count == 2 && args[1].lowercased() == "shortcuts") else {
                throw AdjustError.usage("tuckctl reset")
            }
            settings.shortcuts = Catalog.defaultShortcuts
            return "Shortcuts restored."
        case "ignore":
            guard args.count == 2 else { throw AdjustError.usage("tuckctl ignore <bundle-id>") }
            let bundle = try bundleID(args[1])
            if !settings.ignoredBundleIDs.contains(bundle) { settings.ignoredBundleIDs.append(bundle) }
            return "Ignoring \(bundle)."
        case "unignore":
            guard args.count == 2 else { throw AdjustError.usage("tuckctl unignore <bundle-id>") }
            let bundle = try bundleID(args[1])
            settings.ignoredBundleIDs.removeAll { $0 == bundle }
            return "No longer ignoring \(bundle)."
        default:
            throw AdjustError.usage("Unknown command \"\(head)\".\n\(help)")
        }
    }

    static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }

    private static func read(_ name: String, from settings: TuckSettings) throws -> String {
        if let key = canonicalSetting(name) {
            return valueText(key, settings)
        }
        let command = try command(name)
        guard let shortcut = settings.shortcut(for: command) else { return "\(command.title) has no shortcut." }
        return Keys.shortcutText(shortcut)
    }

    private static func applySet(_ settings: inout TuckSettings, key raw: String, value: String) throws -> String {
        guard let key = canonicalSetting(raw) else { throw AdjustError.unknownSetting(raw) }
        switch key {
        case "margin":
            settings.margin = try number(value, name: key, range: numberRanges[key]!)
        case "edge":
            settings.edgeWidth = try number(value, name: key, range: numberRanges[key]!)
        case "corner":
            settings.cornerLength = try number(value, name: key, range: numberRanges[key]!)
        case "drag":
            settings.snapByDragging = try toggle(value, name: "drag")
        case "restore":
            settings.restoreOnDragAway = try toggle(value, name: "restore")
        case "highlight":
            settings.highlightZones = try toggle(value, name: "highlight")
        case "tight":
            settings.fitTightly = try toggle(value, name: "tight")
        case "codexsnap":
            settings.reduceCodexSnapAnimation = try toggle(value, name: "codexsnap")
        case "folds":
            settings.foldWithShiftOptionArrows = try toggle(value, name: "folds")
        default:
            throw AdjustError.unknownSetting(raw)
        }
        return "\(key) \(valueText(key, settings))"
    }

    private static func applyBind(_ settings: inout TuckSettings, command raw: String, shortcut rawShortcut: String) throws -> String {
        let command = try command(raw)
        let shortcut = try ShortcutSyntax.parse(rawShortcut)
        if let conflict = settings.shortcuts.first(where: { $0.key != command.id && $0.value == shortcut }),
           let other = Catalog.command(id: conflict.key) {
            throw AdjustError.conflict(other.title)
        }
        settings.shortcuts[command.id] = shortcut
        return "\(command.title)  \(Keys.shortcutText(shortcut))"
    }

    private static func bundleID(_ raw: String) throws -> String {
        let bundle = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundle.isEmpty, !bundle.contains(where: \.isWhitespace) else {
            throw AdjustError.usage("tuckctl ignore <bundle-id>")
        }
        return bundle
    }

    private static func number(_ raw: String, name: String, range: ClosedRange<Double>) throws -> Double {
        guard let value = Double(raw.trimmingCharacters(in: .whitespaces)) else {
            throw AdjustError.needsNumber(name)
        }
        guard range.contains(value) else {
            throw AdjustError.outOfRange(name, range.lowerBound, range.upperBound)
        }
        return value
    }

    private static func toggle(_ raw: String, name: String) throws -> Bool {
        switch raw.lowercased() {
        case "on", "true", "yes", "1": return true
        case "off", "false", "no", "0": return false
        default: throw AdjustError.needsSwitch(name)
        }
    }

    private static func canonicalSetting(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "margin", "gap": return "margin"
        case "edge", "edgewidth", "thickness": return "edge"
        case "corner", "cornerlength": return "corner"
        case "drag", "dragging", "snap", "snapping": return "drag"
        case "restore": return "restore"
        case "codexsnap": return "codexsnap"
        case "highlight", "zones": return "highlight"
        case "tight", "fit", "tightly", "fittightly": return "tight"
        case "folds": return "folds"
        default: return nil
        }
    }

    private static func valueText(_ key: String, _ settings: TuckSettings) -> String {
        switch key {
        case "margin": return number(settings.margin)
        case "edge": return number(settings.edgeWidth)
        case "corner": return number(settings.cornerLength)
        case "drag": return settings.snapByDragging ? "on" : "off"
        case "restore": return settings.restoreOnDragAway ? "on" : "off"
        case "highlight": return settings.highlightZones ? "on" : "off"
        case "tight": return settings.fitTightly ? "on" : "off"
        case "codexsnap": return settings.reduceCodexSnapAnimation ? "on" : "off"
        case "folds": return settings.foldWithShiftOptionArrows ? "on" : "off"
        default: return ""
        }
    }

    static func command(_ raw: String) throws -> Command {
        let wanted = normalize(raw)
        guard !wanted.isEmpty else { throw AdjustError.unknownCommand(raw) }
        let matches = Catalog.all.filter {
            normalize($0.id) == wanted || normalize($0.title) == wanted
        }
        if matches.count == 1, let command = matches.first { return command }
        if matches.count > 1 { throw AdjustError.ambiguous(raw, matches.map(\.id)) }
        throw AdjustError.unknownCommand(raw)
    }

    private static func normalize(_ raw: String) -> String {
        raw.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func render(_ settings: TuckSettings) -> String {
        var lines = [
            "margin     \(number(settings.margin))",
            "edge       \(number(settings.edgeWidth))",
            "corner     \(number(settings.cornerLength))",
            "drag       \(settings.snapByDragging ? "on" : "off")",
            "restore    \(settings.restoreOnDragAway ? "on" : "off")",
            "highlight  \(settings.highlightZones ? "on" : "off")",
            "tight      \(settings.fitTightly ? "on" : "off")",
            "folds      \(settings.foldWithShiftOptionArrows ? "on" : "off")",
            "codexsnap  \(settings.reduceCodexSnapAnimation ? "on" : "off")",
            "",
            "Shortcuts",
        ]
        for group in Catalog.groups {
            for command in group.commands {
                let shortcut = settings.shortcut(for: command).map(Keys.shortcutText) ?? "—"
                lines.append("  \(command.title.padding(toLength: 20, withPad: " ", startingAt: 0)) \(shortcut)")
            }
        }
        lines.append("")
        lines.append("Ignored")
        if settings.ignoredBundleIDs.isEmpty {
            lines.append("  —")
        } else {
            for bundle in settings.ignoredBundleIDs {
                lines.append("  \(bundle)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

public enum ShortcutSyntax {
    public static func parse(_ raw: String) throws -> Shortcut {
        let parts = tokens(raw)
        guard let keyName = parts.last, !keyName.isEmpty else { throw AdjustError.unknownKey(raw) }
        guard let keyCode = Keys.keyCode(named: keyName) else { throw AdjustError.unknownKey(keyName) }
        var mods: UInt32 = 0
        for part in parts.dropLast() {
            switch part.lowercased() {
            case "control", "ctrl", "ctl", "⌃": mods |= CarbonMod.control
            case "option", "opt", "alt", "⌥": mods |= CarbonMod.option
            case "shift", "⇧": mods |= CarbonMod.shift
            case "command", "cmd", "⌘": mods |= CarbonMod.command
            default: throw AdjustError.unknownKey(part)
            }
        }
        let hasChord = mods & (CarbonMod.control | CarbonMod.option | CarbonMod.command) != 0
        guard hasChord else { throw AdjustError.needsModifier }
        return Shortcut(keyCode: keyCode, carbonModifiers: mods)
    }

    private static func tokens(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let symbols: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
        if trimmed.contains(where: { symbols.contains($0) }) {
            var mods: [String] = []
            var key = ""
            for character in trimmed {
                if symbols.contains(character) {
                    mods.append(String(character))
                } else if character.isWhitespace || character == "+" || character == "-" {
                    continue
                } else {
                    key.append(character)
                }
            }
            return mods + (key.isEmpty ? [] : [key])
        }
        if trimmed.contains("+") || trimmed.contains(",") || trimmed.contains(" ") {
            let separators = CharacterSet(charactersIn: "+,").union(.whitespaces)
            return trimmed.components(separatedBy: separators).filter { !$0.isEmpty }
        }
        if trimmed.contains("-") {
            return trimmed.split(separator: "-", omittingEmptySubsequences: true).map(String.init)
        }
        return [trimmed]
    }
}
