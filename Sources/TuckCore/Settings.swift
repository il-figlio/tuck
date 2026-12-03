import Foundation
import Darwin

public struct TuckSettings: Codable, Equatable {
    public var snapByDragging: Bool
    public var restoreOnDragAway: Bool
    public var highlightZones: Bool
    public var fitTightly: Bool
    public var margin: Double
    public var edgeWidth: Double
    public var cornerLength: Double
    public var shortcuts: [String: Shortcut]
    public var ignoredBundleIDs: [String]
    public var didOnboard: Bool
    // Missing in older settings files. Preserve their shortcuts and options.
    private var shiftOptionArrowFolds: Bool?
    private var dockIcon: Bool?
    private var codexUnanimated: Bool?

    /// Opt-in per application. Old profiles retain their existing window and accessibility behavior.
    public var reduceCodexSnapAnimation: Bool {
        get { codexUnanimated ?? false }
        set { codexUnanimated = newValue ? true : nil }
    }

    public var showsDockIcon: Bool {
        get { dockIcon ?? false }
        set { dockIcon = newValue }
    }

    public var foldWithShiftOptionArrows: Bool {
        get { shiftOptionArrowFolds ?? false }
        set { shiftOptionArrowFolds = newValue }
    }

    public init(
        snapByDragging: Bool = true,
        restoreOnDragAway: Bool = true,
        highlightZones: Bool = false,
        fitTightly: Bool = false,
        margin: Double = 0,
        edgeWidth: Double = 8,
        cornerLength: Double = 140,
        shortcuts: [String: Shortcut] = Catalog.defaultShortcuts,
        ignoredBundleIDs: [String] = [],
        didOnboard: Bool = false
    ) {
        self.snapByDragging = snapByDragging
        self.restoreOnDragAway = restoreOnDragAway
        self.highlightZones = highlightZones
        self.fitTightly = fitTightly
        self.margin = margin
        self.edgeWidth = edgeWidth
        self.cornerLength = cornerLength
        self.shortcuts = shortcuts
        self.ignoredBundleIDs = ignoredBundleIDs
        self.didOnboard = didOnboard
    }

    public func shortcut(for command: Command) -> Shortcut? {
        shortcuts[command.id]
    }
}

public enum SettingsStore {
    public static let defaultsKey = "TuckSettings.v1"
    public static let domain = "xyz.roguelitelabs.tuck"
    static let legacyDomain = "xyz.roguelitelabs.ledge"
    static let legacyKey = "LedgeSettings.v1"

    /// The app and CLI explicitly share a domain, regardless of their bundle identity.
    public static var defaults: UserDefaults {
        if Bundle.main.bundleIdentifier == domain { return .standard }
        return UserDefaults(suiteName: domain) ?? .standard
    }

    public static func load() -> TuckSettings {
        (try? withLiveAccess { defaults in
            load(defaults: defaults, legacyDefaults: legacyDefaults)
        }) ?? load(defaults: defaults)
    }

    public static var legacyDefaults: UserDefaults? { UserDefaults(suiteName: legacyDomain) }

    /// Coordinate all current app and CLI writers around the shared preferences blob.
    public static func withLiveAccess<T>(_ body: (UserDefaults) throws -> T) throws -> T {
        let directory = HealthStore.defaultURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let path = directory.appendingPathComponent("settings.lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            guard errno == EINTR else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        }
        let store = defaults
        guard store.synchronize() else { throw SettingsStorageError.unavailable }
        return try body(store)
    }

    public static func update(_ edit: (inout TuckSettings) throws -> Void) throws -> TuckSettings {
        try withLiveAccess { defaults in
            var state = try SettingsDocument.read(from: defaults, legacyDefaults: legacyDefaults)
            let before = state.settings
            try edit(&state.settings)
            if state.settings != before { try state.write(to: defaults) }
            return state.settings
        }
    }

    /// Inject both stores for migration tests; an injected destination never reads a real domain.
    public static func load(defaults: UserDefaults, legacyDefaults: UserDefaults? = nil) -> TuckSettings {
        // Presence, not successful decoding, protects existing Tuck data from replacement.
        if defaults.object(forKey: defaultsKey) == nil,
           let data = legacyDefaults?.data(forKey: legacyKey),
           var migrated = try? JSONDecoder().decode(TuckSettings.self, from: data) {
            // The new app identity needs its own Accessibility onboarding.
            migrated.didOnboard = false
            try? SettingsDocument(settings: migrated).write(to: defaults)
        }
        guard let data = defaults.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(TuckSettings.self, from: data) else {
            return TuckSettings()
        }
        return settings
    }

    public static func save(_ settings: TuckSettings, defaults: UserDefaults = SettingsStore.defaults) {
        guard var state = try? SettingsDocument.read(from: defaults) else { return }
        state.settings = settings
        try? state.write(to: defaults)
    }
}

enum SettingsStorageError: LocalizedError {
    case corrupt, unavailable, unsupportedVersion

    var errorDescription: String? {
        switch self {
        case .corrupt: return "Tuck's saved settings could not be decoded."
        case .unavailable: return "Tuck could not synchronize its settings."
        case .unsupportedVersion: return "These settings were saved by a newer version of Tuck."
        }
    }
}

/// Encode metadata beside the existing settings keys so older Tuck can still read them.
struct SettingsDocument: Codable {
    struct Undo: Codable {
        let settings: TuckSettings
        let appliedRevision: String
    }
    var settings: TuckSettings
    var undo: Undo?

    private enum CodingKeys: String, CodingKey { case agentUndo, settingsStorageVersion }

    init(settings: TuckSettings) { self.settings = settings }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .settingsStorageVersion) ?? 1
        guard version == 1 else { throw SettingsStorageError.unsupportedVersion }
        settings = try TuckSettings(from: decoder)
        undo = try container.decodeIfPresent(Undo.self, forKey: .agentUndo)
    }

    func encode(to encoder: Encoder) throws {
        try settings.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .settingsStorageVersion)
        try container.encodeIfPresent(undo, forKey: .agentUndo)
    }

    static func read(from defaults: UserDefaults, legacyDefaults: UserDefaults? = nil) throws -> Self {
        if let value = defaults.object(forKey: SettingsStore.defaultsKey) {
            guard let data = value as? Data else { throw SettingsStorageError.corrupt }
            do {
                return try JSONDecoder().decode(Self.self, from: data)
            } catch is DecodingError {
                throw SettingsStorageError.corrupt
            }
        }
        if let data = legacyDefaults?.data(forKey: SettingsStore.legacyKey),
           var settings = try? JSONDecoder().decode(TuckSettings.self, from: data) {
            settings.didOnboard = false
            return Self(settings: settings)
        }
        return Self(settings: TuckSettings())
    }

    func write(to defaults: UserDefaults) throws {
        defaults.set(try JSONEncoder().encode(self), forKey: SettingsStore.defaultsKey)
        guard defaults.synchronize() else { throw SettingsStorageError.unavailable }
    }
}
