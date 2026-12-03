import Foundation

public enum CarbonMod {
    public static let command: UInt32 = 1 << 8
    public static let shift: UInt32 = 1 << 9
    public static let option: UInt32 = 1 << 11
    public static let control: UInt32 = 1 << 12
}

public struct Shortcut: Codable, Equatable, Hashable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }
}

public enum ShortcutMatch {
    public static func carbonModifiers(control: Bool, option: Bool, shift: Bool, command: Bool) -> UInt32 {
        var bits: UInt32 = 0
        if control { bits |= CarbonMod.control }
        if option { bits |= CarbonMod.option }
        if shift { bits |= CarbonMod.shift }
        if command { bits |= CarbonMod.command }
        return bits
    }

    public static func same(_ shortcut: Shortcut, keyCode: UInt32, carbonModifiers: UInt32) -> Bool {
        shortcut.keyCode == keyCode && shortcut.carbonModifiers == carbonModifiers
    }
}

public enum Keys {
    public static func shortcutText(_ shortcut: Shortcut) -> String {
        var text = ""
        if shortcut.carbonModifiers & CarbonMod.control != 0 { text += "⌃" }
        if shortcut.carbonModifiers & CarbonMod.option != 0 { text += "⌥" }
        if shortcut.carbonModifiers & CarbonMod.shift != 0 { text += "⇧" }
        if shortcut.carbonModifiers & CarbonMod.command != 0 { text += "⌘" }
        text += keyText(shortcut.keyCode)
        return text
    }

    /// NSMenuItem.keyEquivalent, including the function-key scalars for arrows.
    public static func menuKeyEquivalent(_ keyCode: UInt32) -> String {
        switch keyCode {
        case 126: return String(UnicodeScalar(0xF700)!)
        case 125: return String(UnicodeScalar(0xF701)!)
        case 123: return String(UnicodeScalar(0xF702)!)
        case 124: return String(UnicodeScalar(0xF703)!)
        case 36: return "\r"
        case 51: return "\u{8}"
        case 48: return "\t"
        case 49: return " "
        case 53: return String(UnicodeScalar(0x1B)!)
        default: return keyText(keyCode).lowercased()
        }
    }

    public static func keyCode(named raw: String) -> UInt32? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name.lowercased() {
        case "left", "←": return 123
        case "right", "→": return 124
        case "down", "↓": return 125
        case "up", "↑": return 126
        case "return", "enter", "↩": return 36
        case "delete", "backspace", "⌫": return 51
        case "forwarddelete", "⌦": return 117
        case "tab", "⇥": return 48
        case "space", " ": return 49
        case "escape", "esc", "⎋": return 53
        case "minus", "hyphen", "dash", "-": return 0x1B
        default: break
        }
        return letters.first { $0.value.caseInsensitiveCompare(name) == .orderedSame }?.key
    }

    public static func keyText(_ keyCode: UInt32) -> String {
        switch keyCode {
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 36: return "↩"
        case 51: return "⌫"
        case 117: return "⌦"
        case 48: return "⇥"
        case 49: return "Space"
        case 53: return "⎋"
        default:
            return letters[keyCode] ?? "#\(keyCode)"
        }
    }

    private static let letters: [UInt32: String] = [
        0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G",
        0x06: "Z", 0x07: "X", 0x08: "C", 0x09: "V", 0x0B: "B", 0x0C: "Q",
        0x0D: "W", 0x0E: "E", 0x0F: "R", 0x10: "Y", 0x11: "T",
        0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5",
        0x18: "=", 0x19: "9", 0x1A: "7", 0x1B: "-", 0x1C: "8", 0x1D: "0",
        0x1E: "]", 0x1F: "O", 0x20: "U", 0x21: "[", 0x22: "I", 0x23: "P",
        0x25: "L", 0x26: "J", 0x27: "'", 0x28: "K", 0x29: ";", 0x2A: "\\",
        0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M", 0x2F: ".", 0x32: "`",
    ]
}
