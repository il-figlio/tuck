import XCTest
@testable import TuckCore

final class AdjustTests: XCTestCase {
    private var suite = ""
    private var defaults = UserDefaults.standard

    override func setUp() {
        suite = "xyz.roguelitelabs.tuck.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testShowStartsFromDefaults() throws {
        let outcome = try Adjust.perform([], defaults: defaults)
        XCTAssertFalse(outcome.wrote)
        XCTAssertTrue(outcome.text.contains("margin     0"))
        XCTAssertTrue(outcome.text.contains("Left                 ⌃⌥←"))
    }

    func testSetMarginAndRejectOutOfRange() throws {
        let set = try Adjust.perform(["set", "margin", "6"], defaults: defaults)
        XCTAssertEqual(set.text, "margin 6")
        XCTAssertTrue(set.wrote)
        XCTAssertEqual(SettingsStore.load(defaults: defaults).margin, 6)
        XCTAssertThrowsError(try Adjust.perform(["set", "margin", "99"], defaults: defaults)) { error in
            XCTAssertEqual(error as? AdjustError, .outOfRange("margin", 0, 48))
        }
        XCTAssertEqual(SettingsStore.load(defaults: defaults).margin, 6)
    }

    func testSwitches() throws {
        _ = try Adjust.perform(["set", "tight", "on"], defaults: defaults)
        _ = try Adjust.perform(["set", "drag", "off"], defaults: defaults)
        let settings = SettingsStore.load(defaults: defaults)
        XCTAssertTrue(settings.fitTightly)
        XCTAssertFalse(settings.snapByDragging)
        XCTAssertThrowsError(try Adjust.perform(["set", "drag", "maybe"], defaults: defaults))
    }

    func testCodexSnapCompatibilityIsOptInAndSurvivesReload() throws {
        XCTAssertTrue(Adjust.help.contains("|codexsnap on|off"))
        let legacy = SettingsStore.load(defaults: defaults)
        let oldRevision = try AgentSettings.revision(of: legacy)
        XCTAssertFalse(legacy.reduceCodexSnapAnimation)
        _ = try Adjust.perform(["set", "codexsnap", "on"], defaults: defaults)
        let enabled = SettingsStore.load(defaults: defaults)
        XCTAssertTrue(enabled.reduceCodexSnapAnimation)
        XCTAssertNotEqual(try AgentSettings.revision(of: enabled), oldRevision)
        XCTAssertEqual(try Adjust.perform(["get", "codexsnap"], defaults: defaults).text, "on")
        _ = try Adjust.perform(["set", "codexsnap", "off"], defaults: defaults)
        XCTAssertEqual(try AgentSettings.revision(of: SettingsStore.load(defaults: defaults)), oldRevision)
    }

    func testBindCycleAndConflict() throws {
        let bound = try Adjust.perform(["bind", "Left Third", "ctrl+opt+d"], defaults: defaults)
        XCTAssertEqual(bound.text, "Left Third  ⌃⌥D")
        let symbol = try ShortcutSyntax.parse("⌃⌥←")
        XCTAssertEqual(symbol, Shortcut(keyCode: 123, carbonModifiers: CarbonMod.control | CarbonMod.option))
        XCTAssertThrowsError(try Adjust.perform(["bind", "right", "⌃⌥←"], defaults: defaults)) { error in
            XCTAssertEqual(error as? AdjustError, .conflict("Left"))
        }
        XCTAssertThrowsError(try Adjust.perform(["bind", "center", "c"], defaults: defaults)) { error in
            XCTAssertEqual(error as? AdjustError, .needsModifier)
        }
        _ = try Adjust.perform(["unbind", "left"], defaults: defaults)
        XCTAssertNil(SettingsStore.load(defaults: defaults).shortcuts["left"])
        _ = try Adjust.perform(["reset"], defaults: defaults)
        XCTAssertEqual(SettingsStore.load(defaults: defaults).shortcuts["left"]?.keyCode, 123)
    }

    func testIgnoreList() throws {
        _ = try Adjust.perform(["ignore", "com.apple.finder"], defaults: defaults)
        _ = try Adjust.perform(["ignore", "com.apple.finder"], defaults: defaults)
        XCTAssertEqual(SettingsStore.load(defaults: defaults).ignoredBundleIDs, ["com.apple.finder"])
        _ = try Adjust.perform(["unignore", "com.apple.finder"], defaults: defaults)
        XCTAssertTrue(SettingsStore.load(defaults: defaults).ignoredBundleIDs.isEmpty)
    }

    func testGetAndUnknownCommand() throws {
        let margin = try Adjust.perform(["get", "margin"], defaults: defaults)
        XCTAssertEqual(margin.text, "0")
        XCTAssertThrowsError(try Adjust.perform(["bind", "nope", "ctrl+opt+a"], defaults: defaults)) { error in
            XCTAssertEqual(error as? AdjustError, .unknownCommand("nope"))
        }
    }

    func testAgentPreviewApplyAndUndo() throws {
        let original = TuckSettings()
        let plan = try agentPlan(original, [
            ["op": "set", "key": "margin", "value": 6],
            ["op": "set", "key": "drag", "value": false],
            ["op": "ignore", "bundleID": "com.adobe.Photoshop"]
        ])
        let preview = try AgentSettings.apply(plan, dryRun: true, defaults: defaults)
        XCTAssertFalse(preview.wrote)
        XCTAssertNil(defaults.object(forKey: SettingsStore.defaultsKey))
        XCTAssertTrue(preview.text.contains("\"status\" : \"preview\""))

        let applied = try AgentSettings.apply(plan, dryRun: false, defaults: defaults)
        XCTAssertTrue(applied.wrote)
        let savedData = try XCTUnwrap(defaults.data(forKey: SettingsStore.defaultsKey))
        let settings = try JSONDecoder().decode(TuckSettings.self, from: savedData)
        XCTAssertEqual(settings.margin, 6)
        XCTAssertFalse(settings.snapByDragging)
        XCTAssertEqual(settings.ignoredBundleIDs, ["com.adobe.Photoshop"])

        XCTAssertThrowsError(try AgentSettings.apply(plan, dryRun: false, defaults: defaults))
        var onboarded = settings
        onboarded.didOnboard = true
        onboarded.showsDockIcon = true
        SettingsStore.save(onboarded, defaults: defaults)
        XCTAssertTrue(try AgentSettings.undo(defaults: defaults).wrote)
        var expected = original
        expected.didOnboard = true
        expected.showsDockIcon = true
        XCTAssertEqual(SettingsStore.load(defaults: defaults), expected)
        XCTAssertThrowsError(try AgentSettings.undo(defaults: defaults))
    }

    func testAgentRejectsInvalidBatchWithoutWritingAndProtectsLaterEdits() throws {
        let original = TuckSettings()
        let change = ["op": "set", "key": "margin", "value": 6] as [String: Any]
        let invalidOperations: [[String: Any]] = [
            ["op": "set", "key": "drag", "value": 1],
            ["op": "set", "key": "margin", "value": true],
            ["op": "set", "key": "unknown", "value": 1],
            ["op": "set", "key": "edge", "value": 100],
            ["op": "ignore", "bundleID": "com.example.app", "extra": true],
            ["op": "bind", "layout": "right", "shortcut": "ctrl+opt+left"]
        ]
        for operation in invalidOperations {
            let plan = try agentPlan(original, [change, operation])
            XCTAssertThrowsError(try AgentSettings.apply(plan, dryRun: false, defaults: defaults))
            XCTAssertNil(defaults.object(forKey: SettingsStore.defaultsKey))
        }

        _ = try AgentSettings.apply(agentPlan(original, [change]), dryRun: false, defaults: defaults)
        let applied = SettingsStore.load(defaults: defaults)
        let unchanged = try AgentSettings.apply(agentPlan(applied, [change]), dryRun: false, defaults: defaults)
        XCTAssertFalse(unchanged.wrote)
        _ = try Adjust.perform(["set", "edge", "12"], defaults: defaults)
        XCTAssertThrowsError(try AgentSettings.undo(defaults: defaults)) { error in
            XCTAssertEqual((error as? AgentSettingsError)?.code, "stale_undo")
        }
        XCTAssertEqual(SettingsStore.load(defaults: defaults).edgeWidth, 12)

        let data = try XCTUnwrap(defaults.data(forKey: SettingsStore.defaultsKey))
        var newer = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        newer["settingsStorageVersion"] = 2
        newer["futureOption"] = true
        let newerData = try JSONSerialization.data(withJSONObject: newer)
        defaults.set(newerData, forKey: SettingsStore.defaultsKey)
        XCTAssertThrowsError(try AgentSettings.undo(defaults: defaults))
        XCTAssertThrowsError(try Adjust.perform(["set", "edge", "13"], defaults: defaults))
        XCTAssertEqual(defaults.data(forKey: SettingsStore.defaultsKey), newerData)
    }

    private func agentPlan(_ settings: TuckSettings, _ operations: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1,
            "baseRevision": AgentSettings.revision(of: settings),
            "operations": operations
        ])
    }
}
