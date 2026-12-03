import XCTest
@testable import TuckCore

final class SettingsMigrationTests: XCTestCase {
    private var suites: [String] = []
    private var destination: UserDefaults!
    private var legacy: UserDefaults!

    override func setUp() {
        destination = isolatedStore()
        legacy = isolatedStore()
    }

    override func tearDown() {
        for suite in suites {
            UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
        }
        suites = []
    }

    private func isolatedStore() -> UserDefaults {
        let suite = "tuck.migration.tests.\(UUID().uuidString)"
        suites.append(suite)
        let store = UserDefaults(suiteName: suite)!
        store.removePersistentDomain(forName: suite)
        return store
    }

    func testMigratesAllSettingsAndRequiresNewOnboarding() throws {
        let original = TuckSettings(
            snapByDragging: false, restoreOnDragAway: false, highlightZones: true,
            fitTightly: true, margin: 12, edgeWidth: 16, cornerLength: 200,
            shortcuts: ["left": Shortcut(keyCode: 2, carbonModifiers: CarbonMod.command)],
            ignoredBundleIDs: ["com.apple.finder"], didOnboard: true
        )
        let data = try JSONEncoder().encode(original)
        legacy.set(data, forKey: SettingsStore.legacyKey)
        var expected = original
        expected.didOnboard = false
        XCTAssertEqual(SettingsStore.load(defaults: destination, legacyDefaults: legacy), expected)
        XCTAssertEqual(SettingsStore.load(defaults: destination), expected)
        XCTAssertEqual(legacy.data(forKey: SettingsStore.legacyKey), data)
        XCTAssertNil(destination.object(forKey: SettingsStore.legacyKey))
    }

    func testExistingNewSettingsWinAndMigrationRunsOnlyOnce() throws {
        legacy.set(try JSONEncoder().encode(TuckSettings(margin: 8)), forKey: SettingsStore.legacyKey)
        _ = SettingsStore.load(defaults: destination, legacyDefaults: legacy)
        let current = TuckSettings(margin: 24, didOnboard: true)
        SettingsStore.save(current, defaults: destination)
        legacy.set(try JSONEncoder().encode(TuckSettings(margin: 48)), forKey: SettingsStore.legacyKey)
        XCTAssertEqual(SettingsStore.load(defaults: destination, legacyDefaults: legacy), current)
    }

    func testMalformedNewDataIsNeverOverwritten() throws {
        legacy.set(try JSONEncoder().encode(TuckSettings(margin: 8)), forKey: SettingsStore.legacyKey)
        for malformed: Any in [Data("not JSON".utf8), "wrong storage type", Data()] {
            destination.set(malformed, forKey: SettingsStore.defaultsKey)
            XCTAssertEqual(SettingsStore.load(defaults: destination, legacyDefaults: legacy), TuckSettings())
            XCTAssertEqual(destination.object(forKey: SettingsStore.defaultsKey) as? NSObject, malformed as? NSObject)
        }
    }

    func testMissingOrMalformedLegacyDataDoesNotCreateNewData() {
        XCTAssertEqual(SettingsStore.load(defaults: destination, legacyDefaults: legacy), TuckSettings())
        XCTAssertNil(destination.object(forKey: SettingsStore.defaultsKey))
        legacy.set(Data("invalid".utf8), forKey: SettingsStore.legacyKey)
        XCTAssertEqual(SettingsStore.load(defaults: destination, legacyDefaults: legacy), TuckSettings())
        XCTAssertNil(destination.object(forKey: SettingsStore.defaultsKey))
    }

    func testInjectedDestinationDoesNotImplicitlyReadLegacyDomain() throws {
        legacy.set(try JSONEncoder().encode(TuckSettings(margin: 8)), forKey: SettingsStore.legacyKey)
        XCTAssertEqual(SettingsStore.load(defaults: destination), TuckSettings())
        XCTAssertNil(destination.object(forKey: SettingsStore.defaultsKey))
    }

    func testCLIUsesMigratedSettingsAndNewIdentity() throws {
        legacy.set(try JSONEncoder().encode(TuckSettings(margin: 18, didOnboard: true)), forKey: SettingsStore.legacyKey)
        _ = SettingsStore.load(defaults: destination, legacyDefaults: legacy)
        XCTAssertEqual(try Adjust.perform(["get", "margin"], defaults: destination).text, "18")
        _ = try Adjust.perform(["set", "margin", "20"], defaults: destination)
        XCTAssertEqual(SettingsStore.load(defaults: destination).margin, 20)
        XCTAssertFalse(SettingsStore.load(defaults: destination).didOnboard)
        XCTAssertEqual(SettingsStore.domain, "xyz.roguelitelabs.tuck")
        XCTAssertEqual(SettingsStore.defaultsKey, "TuckSettings.v1")
        XCTAssertEqual(TuckNotify.reload.rawValue, "xyz.roguelitelabs.tuck.reload")
        XCTAssertTrue(Adjust.help.contains("tuckctl"))
        XCTAssertTrue(AdjustError.unknownCommand("missing").description.contains("tuckctl show"))
    }

    func testOlderSettingsKeepCustomShortcutsAndLeaveFoldsOff() throws {
        let shortcut = Shortcut(keyCode: 2, carbonModifiers: CarbonMod.command)
        let previous = TuckSettings(margin: 12, shortcuts: ["left": shortcut], didOnboard: true)
        destination.set(try JSONEncoder().encode(previous), forKey: SettingsStore.defaultsKey)

        var loaded = SettingsStore.load(defaults: destination)
        XCTAssertFalse(loaded.foldWithShiftOptionArrows)
        XCTAssertEqual(loaded.shortcut(for: Catalog.command(id: "left")!), shortcut)
        XCTAssertEqual(loaded.margin, 12)
        XCTAssertTrue(loaded.didOnboard)
        XCTAssertFalse(loaded.showsDockIcon)

        loaded.foldWithShiftOptionArrows = true
        SettingsStore.save(loaded, defaults: destination)
        XCTAssertEqual(SettingsStore.load(defaults: destination), loaded)
    }
}
