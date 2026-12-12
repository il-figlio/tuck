import Foundation

public struct Command: Equatable, Identifiable {
    public var id: String
    public var hotkeyID: UInt32
    public var title: String
    public var placement: Placement
    public var defaultShortcut: Shortcut

    public init(id: String, hotkeyID: UInt32, title: String, placement: Placement, defaultShortcut: Shortcut) {
        self.id = id
        self.hotkeyID = hotkeyID
        self.title = title
        self.placement = placement
        self.defaultShortcut = defaultShortcut
    }
}

public struct CommandGroup: Equatable {
    public var name: String
    public var commands: [Command]

    public init(name: String, commands: [Command]) {
        self.name = name
        self.commands = commands
    }
}

public enum Catalog {
    public static let groups: [CommandGroup] = [
        CommandGroup(name: "Halves", commands: [
            cmd("left", 1, "Left", .tile(Tile(columns: 2, rows: 1, column: 0, row: 0)), 123, ctrlOpt),
            cmd("right", 2, "Right", .tile(Tile(columns: 2, rows: 1, column: 1, row: 0)), 124, ctrlOpt),
            cmd("top", 3, "Top", .tile(Tile(columns: 1, rows: 2, column: 0, row: 1)), 126, ctrlOpt),
            cmd("bottom", 4, "Bottom", .tile(Tile(columns: 1, rows: 2, column: 0, row: 0)), 125, ctrlOpt),
        ]),
        CommandGroup(name: "Quarters", commands: [
            cmd("topLeft", 5, "Top Left", .tile(Tile(columns: 2, rows: 2, column: 0, row: 1)), 0x20, ctrlOpt),
            cmd("topRight", 6, "Top Right", .tile(Tile(columns: 2, rows: 2, column: 1, row: 1)), 0x22, ctrlOpt),
            cmd("bottomLeft", 7, "Bottom Left", .tile(Tile(columns: 2, rows: 2, column: 0, row: 0)), 0x26, ctrlOpt),
            cmd("bottomRight", 8, "Bottom Right", .tile(Tile(columns: 2, rows: 2, column: 1, row: 0)), 0x28, ctrlOpt),
        ]),
        CommandGroup(name: "Thirds", commands: [
            cmd("leftThird", 9, "Left Third", .tile(Tile(columns: 3, rows: 1, column: 0, row: 0)), 0x02, ctrlOpt),
            cmd("centerThird", 10, "Center Third", .tile(Tile(columns: 3, rows: 1, column: 1, row: 0)), 0x03, ctrlOpt),
            cmd("rightThird", 11, "Right Third", .tile(Tile(columns: 3, rows: 1, column: 2, row: 0)), 0x05, ctrlOpt),
        ]),
        CommandGroup(name: "Two Thirds", commands: [
            cmd("leftTwoThirds", 12, "Left Two Thirds", .tile(Tile(columns: 3, rows: 1, column: 0, row: 0, columnSpan: 2)), 0x0E, ctrlOpt),
            cmd("centerTwoThirds", 13, "Center Two Thirds", .centeredBand(axis: .horizontal, fraction: 2.0 / 3.0), 0x0F, ctrlOpt),
            cmd("rightTwoThirds", 14, "Right Two Thirds", .tile(Tile(columns: 3, rows: 1, column: 1, row: 0, columnSpan: 2)), 0x11, ctrlOpt),
        ]),
        CommandGroup(name: "Vertical Thirds", commands: [
            cmd("topThird", 15, "Top Third", .tile(Tile(columns: 1, rows: 3, column: 0, row: 2)), 126, ctrlOptShift),
            cmd("middleThird", 16, "Middle Third", .tile(Tile(columns: 1, rows: 3, column: 0, row: 1)), 0x03, ctrlOptShift),
            cmd("bottomThird", 17, "Bottom Third", .tile(Tile(columns: 1, rows: 3, column: 0, row: 0)), 125, ctrlOptShift),
        ]),
        CommandGroup(name: "Vertical Two Thirds", commands: [
            cmd("topTwoThirds", 18, "Top Two Thirds", .tile(Tile(columns: 1, rows: 3, column: 0, row: 1, rowSpan: 2)), 0x0E, ctrlOptShift),
            cmd("middleTwoThirds", 19, "Middle Two Thirds", .centeredBand(axis: .vertical, fraction: 2.0 / 3.0), 0x0F, ctrlOptShift),
            cmd("bottomTwoThirds", 20, "Bottom Two Thirds", .tile(Tile(columns: 1, rows: 3, column: 0, row: 0, rowSpan: 2)), 0x11, ctrlOptShift),
        ]),
        CommandGroup(name: "Arrange", commands: [
            cmd("maximize", 21, "Maximize", .maximize, 36, ctrlOpt),
            cmd("center", 22, "Center", .center, 0x08, ctrlOpt),
            cmd("restore", 23, "Restore", .restore, 51, ctrlOpt),
            cmd("nextDisplay", 24, "Next Display", .nextDisplay, 124, ctrlOptCmd),
            cmd("previousDisplay", 25, "Previous Display", .previousDisplay, 123, ctrlOptCmd),
        ]),
    ]

    public static let all: [Command] = groups.flatMap(\.commands)

    public static func command(id: String) -> Command? {
        all.first { $0.id == id }
    }

    public static func command(hotkeyID: UInt32) -> Command? {
        all.first { $0.hotkeyID == hotkeyID }
    }

    public static func fold(hotkeyID: UInt32) -> (first: Command, second: Command)? {
        let pair: (String, String)
        switch hotkeyID {
        case 201: pair = ("left", "leftThird")
        case 202: pair = ("right", "rightThird")
        case 203: pair = ("middleThird", "bottom")
        case 204: pair = ("maximize", "top")
        default: return nil
        }
        guard let first = command(id: pair.0), let second = command(id: pair.1) else { return nil }
        return (first, second)
    }

    public static func repeatedShortcut(for command: Command) -> Command? {
        let id: String
        switch command.id {
        case "left": id = "leftThird"
        case "right": id = "rightThird"
        case "top": id = "centerThird"
        case "bottom": id = "maximize"
        default: return nil
        }
        return self.command(id: id)
    }

    public static func dragZone(for command: Command) -> DragZone? {
        switch command.id {
        case "left": return .left
        case "right": return .right
        case "top": return .top
        case "bottom": return .bottom
        case "topLeft": return .topLeft
        case "topRight": return .topRight
        case "bottomLeft": return .bottomLeft
        case "bottomRight": return .bottomRight
        case "maximize": return .maximize
        default: return nil
        }
    }

    public static func command(for zone: DragZone) -> Command? {
        let id: String
        switch zone {
        case .left: id = "left"
        case .right: id = "right"
        case .top: id = "top"
        case .bottom: id = "bottom"
        case .topLeft: id = "topLeft"
        case .topRight: id = "topRight"
        case .bottomLeft: id = "bottomLeft"
        case .bottomRight: id = "bottomRight"
        case .maximize: id = "maximize"
        }
        return command(id: id)
    }

    public static var defaultShortcuts: [String: Shortcut] {
        Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.defaultShortcut) })
    }

    private static let ctrlOpt = CarbonMod.control | CarbonMod.option
    private static let ctrlOptShift = CarbonMod.control | CarbonMod.option | CarbonMod.shift
    private static let ctrlOptCmd = CarbonMod.control | CarbonMod.option | CarbonMod.command

    private static func cmd(
        _ id: String,
        _ hotkeyID: UInt32,
        _ title: String,
        _ placement: Placement,
        _ keyCode: UInt32,
        _ modifiers: UInt32
    ) -> Command {
        Command(
            id: id,
            hotkeyID: hotkeyID,
            title: title,
            placement: placement,
            defaultShortcut: Shortcut(keyCode: keyCode, carbonModifiers: modifiers)
        )
    }
}
