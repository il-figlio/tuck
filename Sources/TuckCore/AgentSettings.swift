import CryptoKit
import CoreFoundation
import Foundation

public enum AgentSettingsError: LocalizedError {
    case invalidPlan(String), unsupportedSchema, staleRevision, noUndo, staleUndo

    public var code: String {
        switch self {
        case .invalidPlan: return "invalid_plan"
        case .unsupportedSchema: return "unsupported_schema"
        case .staleRevision: return "stale_revision"
        case .noUndo: return "no_undo"
        case .staleUndo: return "stale_undo"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .invalidPlan(let message): return message
        case .unsupportedSchema: return "Use schemaVersion 1."
        case .staleRevision: return "Tuck's settings changed. Read them again and preview a new plan."
        case .noUndo: return "There is no agent settings change to undo."
        case .staleUndo: return "Tuck's settings changed since the last agent apply."
        }
    }
}

public enum AgentSettings {
    public static let schemaVersion = 1
    public static let maxPlanBytes = 65_536
    private static let maxOperations = 128

    private struct Setting: Encodable {
        let type: String
        let minimum: Double?
        let maximum: Double?
    }

    private struct Layout: Encodable {
        let id: String
        let title: String
        let repeatLayoutID: String?
    }

    private struct Capabilities: Encodable {
        let schemaVersion = AgentSettings.schemaVersion
        let settings: [String: Setting]
        let layouts: [Layout]
        let plan = [
            "schemaVersion": "integer 1",
            "baseRevision": "revision from tuckctl show --json",
            "operations": "ordered array of objects with an op field and the fields below"
        ]
        let operations = [
            "set": ["key": "setting name", "value": "number or boolean, as described in settings"],
            "bind": ["layout": "layout ID", "shortcut": "shortcut string such as ctrl+opt+left"],
            "unbind": ["layout": "layout ID"],
            "ignore": ["bundleID": "app bundle identifier"],
            "unignore": ["bundleID": "app bundle identifier"]
        ]
        let settingsCommands = ["show", "apply", "undo"]
        let maximumPlanBytes = AgentSettings.maxPlanBytes
        let maximumOperations = AgentSettings.maxOperations
    }

    private struct Values: Encodable {
        let margin: Double
        let edge: Double
        let corner: Double
        let drag: Bool
        let restore: Bool
        let highlight: Bool
        let tight: Bool
        let folds: Bool
        let codexsnap: Bool?

        init(_ settings: TuckSettings, includeDefault: Bool) {
            margin = settings.margin
            edge = settings.edgeWidth
            corner = settings.cornerLength
            drag = settings.snapByDragging
            restore = settings.restoreOnDragAway
            highlight = settings.highlightZones
            tight = settings.fitTightly
            folds = settings.foldWithShiftOptionArrows
            codexsnap = settings.reduceCodexSnapAnimation ? true : (includeDefault ? false : nil)
        }
    }

    private struct Configuration: Encodable {
        let settings: Values
        let shortcuts: [String: Shortcut]
        let ignoredBundleIDs: [String]

        init(_ source: TuckSettings, includeDefault: Bool = true) {
            settings = Values(source, includeDefault: includeDefault)
            shortcuts = source.shortcuts
            ignoredBundleIDs = source.ignoredBundleIDs
        }
    }

    private struct Snapshot: Encodable {
        let schemaVersion = AgentSettings.schemaVersion
        let revision: String
        let configuration: Configuration

        init(_ settings: TuckSettings) throws {
            configuration = Configuration(settings)
            revision = try AgentSettings.revision(of: settings)
        }
    }

    private struct Change: Encodable {
        let schemaVersion = AgentSettings.schemaVersion
        let status: String
        let before: Snapshot
        let after: Snapshot
        let operations: [String]
    }

    public static func capabilities() throws -> String {
        var settings = Adjust.numberRanges.mapValues { Setting(type: "number", minimum: $0.lowerBound, maximum: $0.upperBound) }
        for name in Adjust.switchNames { settings[name] = Setting(type: "boolean", minimum: nil, maximum: nil) }
        let layouts = Catalog.all.map {
            Layout(id: $0.id, title: $0.title, repeatLayoutID: Catalog.repeatedShortcut(for: $0)?.id)
        }
        return try json(Capabilities(settings: settings, layouts: layouts))
    }

    public static func revision(of settings: TuckSettings) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(Configuration(settings, includeDefault: false))
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    public static func show(defaults: UserDefaults, legacy: UserDefaults? = nil) throws -> String {
        let state = try SettingsDocument.read(from: defaults, legacyDefaults: legacy)
        return try json(Snapshot(state.settings))
    }

    public static func apply(_ data: Data, dryRun: Bool, defaults: UserDefaults,
                             legacy: UserDefaults? = nil) throws -> AdjustOutcome {
        let (base, operations) = try parse(data)
        var state = try SettingsDocument.read(from: defaults, legacyDefaults: legacy)
        let original = state.settings
        let before = try Snapshot(original)
        guard base == before.revision else { throw AgentSettingsError.staleRevision }
        let notes = try operations.map { try Adjust.mutate($0, settings: &state.settings) }
        let after = try Snapshot(state.settings)
        let changed = before.revision != after.revision
        let result = try json(Change(status: dryRun ? "preview" : changed ? "applied" : "unchanged",
                                     before: before, after: after, operations: notes))
        if changed && !dryRun {
            state.undo = SettingsDocument.Undo(settings: original, appliedRevision: after.revision)
            try state.write(to: defaults)
        }
        return AdjustOutcome(text: result, wrote: changed && !dryRun)
    }

    public static func undo(defaults: UserDefaults) throws -> AdjustOutcome {
        var state = try SettingsDocument.read(from: defaults)
        guard let undo = state.undo else { throw AgentSettingsError.noUndo }
        let before = try Snapshot(state.settings)
        guard before.revision == undo.appliedRevision else { throw AgentSettingsError.staleUndo }
        let onboarded = state.settings.didOnboard
        let showsDockIcon = state.settings.showsDockIcon
        state.settings = undo.settings
        state.settings.didOnboard = onboarded
        if state.settings.showsDockIcon != showsDockIcon { state.settings.showsDockIcon = showsDockIcon }
        state.undo = nil
        let result = try json(Change(status: "undone", before: before, after: Snapshot(state.settings), operations: []))
        try state.write(to: defaults)
        return AdjustOutcome(text: result, wrote: true)
    }

    private static func parse(_ data: Data) throws -> (String, [[String]]) {
        guard data.count <= maxPlanBytes,
              let plan = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              Set(plan.keys) == ["schemaVersion", "baseRevision", "operations"],
              let version = plan["schemaVersion"] as? NSNumber,
              CFGetTypeID(version) != CFBooleanGetTypeID(),
              let base = plan["baseRevision"] as? String, base.utf8.count == 64,
              let operations = plan["operations"] as? [[String: Any]], (1...maxOperations).contains(operations.count) else {
            throw AgentSettingsError.invalidPlan("Expected schemaVersion, baseRevision, and 1–\(maxOperations) operations.")
        }
        guard version.doubleValue == Double(schemaVersion) else { throw AgentSettingsError.unsupportedSchema }
        return (base, try operations.map(arguments))
    }

    private static func arguments(_ operation: [String: Any]) throws -> [String] {
        let keys = Set(operation.keys)
        let name = operation["op"] as? String
        switch name {
        case "set":
            if keys == ["op", "key", "value"], let key = operation["key"] as? String,
               let value = operation["value"] as? NSNumber {
                let isBoolean = CFGetTypeID(value) == CFBooleanGetTypeID()
                if (isBoolean && Adjust.switchNames.contains(key)) || (!isBoolean && Adjust.numberRanges[key] != nil) {
                    return ["set", key, isBoolean ? (value.boolValue ? "on" : "off") : value.stringValue]
                }
            }
        case "bind", "unbind":
            if let id = operation["layout"] as? String, Catalog.command(id: id) != nil {
                if name == "unbind" && keys == ["op", "layout"] { return ["unbind", id] }
                if name == "bind" && keys == ["op", "layout", "shortcut"],
                   let shortcut = operation["shortcut"] as? String { return ["bind", id, shortcut] }
            }
        case "ignore", "unignore":
            if keys == ["op", "bundleID"], let id = operation["bundleID"] as? String, let name {
                return [name, id]
            }
        default: break
        }
        throw AgentSettingsError.invalidPlan("Invalid operation or fields. See tuckctl capabilities --json.")
    }

    private static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
