import Combine
import Foundation
import TuckCore

final class AppModel: ObservableObject {
    @Published private(set) var settings: TuckSettings
    @Published var shortcutMessage: String?
    @Published private(set) var accessibilityTrusted = false
    let bundleURL = Bundle.main.bundleURL
    var isTranslocated: Bool { bundleURL.pathComponents.contains("AppTranslocation") }
    var onChange: (() -> Void)?

    init(settings: TuckSettings = SettingsStore.load()) {
        self.settings = settings
    }

    func updateAccessibilityTrust(_ trusted: Bool) {
        if accessibilityTrusted != trusted { accessibilityTrusted = trusted }
    }

    func completeOnboarding() {
        guard accessibilityTrusted, !isTranslocated else { return }
        editSettings { $0.didOnboard = true }
    }

    func set<T>(_ keyPath: WritableKeyPath<TuckSettings, T>, _ value: T) {
        editSettings { $0[keyPath: keyPath] = value }
    }

    func assignShortcut(_ shortcut: Shortcut?, to commandID: String) {
        shortcutMessage = nil
        editSettings { settings in
            if let shortcut,
               let conflict = settings.shortcuts.first(where: { $0.key != commandID && $0.value == shortcut }),
               let other = Catalog.command(id: conflict.key) {
                throw AdjustError.conflict(other.title)
            }
            settings.shortcuts[commandID] = shortcut
        }
    }

    func reload() {
        settings = SettingsStore.load()
        shortcutMessage = nil
        onChange?()
    }

    func resetShortcuts() {
        shortcutMessage = nil
        editSettings { $0.shortcuts = Catalog.defaultShortcuts }
    }

    func toggleIgnored(_ bundleID: String) {
        editSettings { settings in
            if let index = settings.ignoredBundleIDs.firstIndex(of: bundleID) {
                settings.ignoredBundleIDs.remove(at: index)
            } else {
                settings.ignoredBundleIDs.append(bundleID)
            }
        }
    }

    private func editSettings(_ edit: (inout TuckSettings) throws -> Void) {
        do {
            let updated = try SettingsStore.update(edit)
            guard updated != settings else { return }
            settings = updated
            onChange?()
        } catch let error as AdjustError {
            shortcutMessage = error.description
        } catch {
            shortcutMessage = error.localizedDescription
            TuckLog.write("settings could not be saved")
        }
    }
}

