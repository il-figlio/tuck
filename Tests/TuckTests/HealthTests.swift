import XCTest
@testable import TuckCore

final class HealthTests: XCTestCase {
    private var directory: URL!
    private var store: HealthStore!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("tuck-health-tests-\(UUID().uuidString)")
        store = HealthStore(url: directory.appendingPathComponent("Tuck/health.json"))
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testDiscardedShortcutDeliveryIsOptionalAndIndependentOfMatches() throws {
        let c = collector()
        let before = try JSONEncoder().encode(c.snapshot())
        XCTAssertNil(try JSONDecoder().decode(HealthSnapshot.self, from: before).discardedShortcutDeliveries)
        c.recordDiscardedShortcutDelivery()
        c.recordDiscardedShortcutDelivery()
        let after = try JSONDecoder().decode(HealthSnapshot.self, from: JSONEncoder().encode(c.snapshot()))
        XCTAssertEqual(after.discardedShortcutDeliveries, 2)
        XCTAssertNil(after.counters[.matchedCommands])
        XCTAssertNil(after.lastMatchedCommand)
    }

    func testFrameScopeCountsDifferentiateActualSuspensionAndUnconfirmedOrFailedRestoration() {
        let c = collector()
        c.recordFrameScope(.unchanged)
        XCTAssertNil(c.snapshot().scopedFrameWrites)
        for result in [EnhancedUIScope.Result.restored, .suppressionUnconfirmed, .restoreFailed, .targetExited] {
            c.recordFrameScope(result)
        }
        XCTAssertEqual(c.snapshot().scopedFrameWrites, 1)
        XCTAssertEqual(c.snapshot().unconfirmedFrameScopes, 1)
        XCTAssertEqual(c.snapshot().frameScopeRestoreFailures, 1)
    }

    private func collector(at date: Date? = nil) -> HealthCollector {
        HealthCollector(snapshot: HealthSnapshot(pid: 42, executablePath: "/Applications/Tuck.app/Contents/MacOS/Tuck",
            version: "1.0", build: "2", commit: "abc123", now: date ?? now), now: { self.now })
    }

    func testSharedDiagnosticsHideTheHomeFolder() {
        func path(_ executable: String, home: String = "/Users/someone") -> String {
            HealthSnapshot(pid: 1, executablePath: executable, version: "1", build: "1", commit: "a")
                .redacted(home: home).executablePath
        }
        XCTAssertEqual(path("/Users/someone/Applications/Tuck.app/Contents/MacOS/Tuck"), "~/Applications/Tuck.app/Contents/MacOS/Tuck")
        XCTAssertEqual(path("/Applications/Tuck.app/Contents/MacOS/Tuck"), "/Applications/Tuck.app/Contents/MacOS/Tuck")
        XCTAssertEqual(path("/Users/someone-else/Tuck"), "/Users/someone-else/Tuck")
        XCTAssertEqual(path("/Applications/Tuck", home: ""), "/Applications/Tuck")
    }

    func testMissingAndCorruptAreActionable() throws {
        let missing = HealthDoctor.inspect(store: store, now: now, isAlive: { _ in true })
        XCTAssertEqual(missing.status, .missing)
        XCTAssertEqual(missing.exitCode, 2)
        XCTAssertNil(missing.snapshot)
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{broken".utf8).write(to: store.url)
        XCTAssertEqual(HealthDoctor.inspect(store: store, now: now).status, .corrupt)
    }

    func testRoundTripLiveAndPrivacy() throws {
        let c = collector()
        c.updateRuntime(trust: .trusted, tapStatus: .active)
        c.recordMatchedCommand(1)
        c.recordMatchedCommand(999_999) // Not a Tuck command: never retained.
        c.recordAX(.setFrame, result: .success, duration: 0.025)
        try store.write(c.snapshot())
        XCTAssertEqual(try store.read(), c.snapshot())
        let report = HealthDoctor.inspect(store: store, now: now, isAlive: { $0 == 42 })
        XCTAssertEqual(report.status, .healthy)
        XCTAssertEqual(report.exitCode, 0)
        XCTAssertEqual(report.snapshot?.lastMatchedCommand?.commandID, 1)
        XCTAssertEqual(report.snapshot?.counters[.matchedCommands], 1)
        XCTAssertEqual(report.snapshot?.lastAXOperation?.durationMilliseconds, 25)
        let data = try Data(contentsOf: store.url)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set(["schemaVersion", "pid", "executablePath", "version", "build", "commit", "startedAt", "timestamp", "trust", "tapStatus", "counters", "lastMatchedCommand", "lastAXOperation"]))
        let event = try XCTUnwrap(object["lastMatchedCommand"] as? [String: Any])
        XCTAssertEqual(Set(event.keys), ["commandID", "timestamp"])
        let attributes = try FileManager.default.attributesOfItem(atPath: store.url.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertTrue(report.text.contains("not tuckctl"))
    }

    func testOfflineTakesPrecedenceOverFreshnessAndTrust() throws {
        try store.write(collector().snapshot())
        let report = HealthDoctor.inspect(store: store, now: now, isAlive: { _ in false })
        XCTAssertEqual(report.status, .offline)
        XCTAssertEqual(report.exitCode, 2)
    }

    func testStaleAndFutureHeartbeatAreNotHealthy() throws {
        let c = collector()
        c.updateRuntime(trust: .trusted, tapStatus: .active)
        try store.write(c.snapshot())
        XCTAssertEqual(HealthDoctor.inspect(store: store, now: now.addingTimeInterval(16), isAlive: { _ in true }).status, .stale)
        XCTAssertEqual(HealthDoctor.inspect(store: store, now: now.addingTimeInterval(-6), isAlive: { _ in true }).status, .stale)
        XCTAssertEqual(HealthDoctor.inspect(store: store, now: now.addingTimeInterval(15), isAlive: { _ in true }).status, .healthy)
    }

    func testGUITrustAndFallbackDegradeRegardlessOfHelperTrust() throws {
        let c = collector()
        c.updateRuntime(trust: .denied, tapStatus: .carbonFallback)
        try store.write(c.snapshot())
        let report = HealthDoctor.inspect(store: store, now: now, isAlive: { _ in true })
        XCTAssertEqual(report.status, .degraded)
        XCTAssertEqual(report.exitCode, 1)
        XCTAssertEqual(report.issues.count, 2)
        XCTAssertTrue(report.text.contains("GUI Accessibility: denied"))
    }

    func testHeartbeatIsNotRefreshedByCountersAndDurationsAreFinite() {
        let earlier = now.addingTimeInterval(-60)
        let c = collector(at: earlier)
        c.increment(.tapTimeouts)
        c.recordMatchedCommand(201)
        c.recordAX(.setFrame, result: .failed, duration: .infinity)
        XCTAssertEqual(c.snapshot().timestamp, earlier)
        XCTAssertEqual(c.snapshot().lastAXOperation?.durationMilliseconds, 0)
        XCTAssertEqual(c.snapshot().counters[.axFailures], 1)
        c.recordAX(.restore, result: .cancelled, duration: -1)
        XCTAssertEqual(c.snapshot().counters[.axFailures], 1)
    }

    func testDoctorRetainsLatestFailureAfterCancellationAndRecovery() throws {
        let c = collector()
        c.updateRuntime(trust: .trusted, tapStatus: .active)
        c.recordAX(.resolveWindow, result: .noWindow, duration: 0.001)
        c.recordAX(.setFrame, result: .timedOut, duration: 0.75)
        c.recordAX(.restore, result: .cancelled, duration: 0.01)
        c.recordAX(.readFrame, result: .success, duration: 0.025)
        try store.write(c.snapshot())

        let report = HealthDoctor.inspect(store: store, now: now, isAlive: { _ in true })
        XCTAssertEqual(report.status, .healthy)
        XCTAssertEqual(report.snapshot?.counters[.axFailures], 2)
        XCTAssertEqual(report.snapshot?.lastAXFailure?.durationMilliseconds, 750)
        XCTAssertTrue(report.text.contains("Last AX failure: setFrame → timedOut"))
        XCTAssertTrue(report.text.contains("Last AX: readFrame → success"))
    }

    func testConcurrentCollectorUpdatesHaveNoLostCounts() {
        let c = collector()
        DispatchQueue.concurrentPerform(iterations: 2_000) { _ in
            c.increment(.tapRecoveries)
            c.recordMatchedCommand(1)
            c.recordAX(.setFrame, result: .success, duration: 0.001)
            _ = c.snapshot()
        }
        XCTAssertEqual(c.snapshot().counters[.tapRecoveries], 2_000)
        XCTAssertEqual(c.snapshot().counters[.matchedCommands], 2_000)
        XCTAssertEqual(c.snapshot().counters[.axOperations], 2_000)
    }

    func testAtomicReplacementsAlwaysDecode() throws {
        let c = collector()
        try store.write(c.snapshot())
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "health-test-writer")
        let localStore = store!
        group.enter()
        queue.async {
            defer { group.leave() }
            for _ in 0..<100 {
                c.increment(.tapRecoveries)
                do { try localStore.write(c.snapshot()) }
                catch { XCTFail("Atomic write failed: \(error)") }
            }
        }
        for _ in 0..<100 { XCTAssertEqual(try localStore.read().pid, 42) }
        group.wait()
        XCTAssertEqual(try localStore.read().counters[.tapRecoveries], 100)
    }

    func testDefaultLocationAndInvalidPID() throws {
        XCTAssertTrue(HealthStore.defaultURL.path.hasSuffix("/Library/Application Support/Tuck/health.json"))
        XCTAssertFalse(HealthDoctor.processIsAlive(0))
        XCTAssertFalse(HealthDoctor.processIsAlive(-1))
        let invalid = HealthSnapshot(pid: 0, executablePath: "/Tuck", version: "1", build: "1", commit: "unknown")
        XCTAssertThrowsError(try store.write(invalid))
    }

    func testUnknownSchemaIsRejected() throws {
        try store.write(collector().snapshot())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as? [String: Any])
        object["schemaVersion"] = 999
        try JSONSerialization.data(withJSONObject: object).write(to: store.url)
        XCTAssertEqual(HealthDoctor.inspect(store: store, now: now, isAlive: { _ in true }).status, .corrupt)
    }
}
