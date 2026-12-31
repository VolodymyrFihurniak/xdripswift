import UserNotifications
import XCTest
@testable import xdrip

/// Tests expiry dates, saved reminder state and cancellation.
@MainActor
final class SensorExpiryReminderManagerTests: XCTestCase {
    private var defaults: UserDefaults!
    private var scheduler: ExpirySchedulerSpy!
    private var referenceDate = Date(timeIntervalSince1970: 1_800_000_000)
    private var suiteName: String!

    override func setUp() async throws {
        suiteName = "SensorExpiryReminderTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        scheduler = ExpirySchedulerSpy()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeManager() -> SensorExpiryReminderManager {
        SensorExpiryReminderManager(userDefaults: defaults, notificationScheduler: scheduler, now: { self.referenceDate })
    }

    private func snapshot(id: String = "sensor-A", days: Double = 10.5, start: Date? = nil, source: String = "direct:G7") -> SensorExpirySnapshot {
        SensorExpirySnapshot(source: source, sessionID: id, startDate: start ?? referenceDate, lifetimeDays: days)
    }

    private func configurations(enabled: Bool = true, hours: Int = 24, sound: String? = nil) -> [SensorExpiryReminderConfiguration] {
        [SensorExpiryReminderConfiguration(kind: .sensorEndingSoon, enabled: enabled, hoursBefore: hours, soundName: sound),
         SensorExpiryReminderConfiguration(kind: .sensorExpectedExpiry, enabled: enabled, hoursBefore: 0, soundName: sound)]
    }

    private func apply(_ manager: SensorExpiryReminderManager, _ snapshot: SensorExpirySnapshot?, enabled: Bool = true, hours: Int = 24, sound: String? = nil) async {
        manager.reconcile(snapshot: snapshot, configurations: configurations(enabled: enabled, hours: hours, sound: sound), force: true)
        await manager.waitForReconciliation()
    }

    private var deadlines: [Date] {
        scheduler.requests.values.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }.sorted()
    }

    func testDefaultsAndWholeHourValidationPreserveRawValues() {
        XCTAssertEqual(AlertKind.dexcomG7BatteryLow.rawValue, 13)
        XCTAssertEqual(AlertKind.sensorEndingSoon.rawValue, 14)
        XCTAssertEqual(AlertKind.sensorExpectedExpiry.rawValue, 15)
        XCTAssertEqual(AlertKind.sensorEndingSoon.defaultAlertValue(), 24)
        for kind in [AlertKind.sensorEndingSoon, .sensorExpectedExpiry] {
            XCTAssertTrue(kind.defaultIsDisabled())
            XCTAssertFalse(kind.supportsAlertSchedules())
            XCTAssertFalse(kind.supportsSnooze())
        }
        XCTAssertTrue(AlertKind.sensorEndingSoon.needsAlertValue())
        XCTAssertFalse(AlertKind.sensorExpectedExpiry.needsAlertValue())
        for value in [0.0, -1, 1.5, 48.1, 49, Double.infinity, Double.nan] {
            XCTAssertNil(AlertKind.sensorEndingSoon.storedAlertValue(fromDisplayedValue: value))
        }
        XCTAssertEqual(AlertKind.sensorEndingSoon.storedAlertValue(fromDisplayedValue: 1), 1)
        XCTAssertEqual(AlertKind.sensorEndingSoon.storedAlertValue(fromDisplayedValue: 48), 48)
    }

    func testG7GracePeriodAndNonRepeatingUTCTriggers() async {
        let manager = makeManager()
        await apply(manager, snapshot())
        XCTAssertEqual(deadlines, [referenceDate.addingTimeInterval(9.5 * 86400), referenceDate.addingTimeInterval(10.5 * 86400)])
        XCTAssertTrue(scheduler.requests.values.allSatisfy { $0.trigger?.repeats == false })
        XCTAssertTrue(scheduler.requests.values.allSatisfy { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents.timeZone?.secondsFromGMT() == 0 })
        XCTAssertTrue(scheduler.requests.values.allSatisfy { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents.calendar?.identifier == .gregorian })
        XCTAssertTrue(scheduler.requests.keys.allSatisfy { !$0.contains("sensor-A") })
    }

    func testLifetimeOverridesLibreLinkUpAndLongerG7() async {
        for (source, days) in [("direct:Anubis", 30.0), ("libreLinkUp:account", 14.0), ("libreLinkUpRussia:account", 15.0), ("direct:G7", 15.5)] {
            let manager = makeManager()
            await apply(manager, snapshot(id: source, days: days, source: source), hours: 48)
            XCTAssertEqual(deadlines, [referenceDate.addingTimeInterval(days * 86400 - 48 * 3600), referenceDate.addingTimeInterval(days * 86400)])
        }
    }

    func testDisabledDefaultsAndUnknownLifetimeDoNotSchedule() async {
        let manager = makeManager()
        await apply(manager, snapshot(), enabled: false)
        XCTAssertTrue(scheduler.requests.isEmpty)
        for days in [0, -1, Double.nan, Double.infinity] {
            await apply(manager, snapshot(days: days))
            XCTAssertTrue(scheduler.requests.isEmpty)
        }
        XCTAssertNil(SensorExpirySnapshot.expiryDate(startDate: nil, lifetimeDays: 14))
    }

    func testLateEnableSchedulesOnlyFutureExpiryAndNothingAfterExpiry() async {
        let manager = makeManager()
        await apply(manager, snapshot(days: 0.5))
        XCTAssertEqual(deadlines, [referenceDate.addingTimeInterval(12 * 3600)])
        await apply(manager, snapshot(days: 1, start: referenceDate.addingTimeInterval(-2 * 86400)))
        XCTAssertTrue(scheduler.requests.isEmpty)
    }

    func testExactWarningBoundaryIsSkipped() async {
        let manager = makeManager()
        await apply(manager, snapshot(days: 1))
        XCTAssertEqual(scheduler.requests.count, 1)
        XCTAssertEqual(deadlines, [referenceDate.addingTimeInterval(86400)])
    }

    func testRepeatedUpdatesAndRestartKeepSameTwoRequests() async {
        let sensor = snapshot()
        var manager = makeManager()
        await apply(manager, sensor)
        let identifiers = Set(scheduler.requests.keys)
        await apply(manager, sensor)
        manager = makeManager()
        await apply(manager, sensor)
        XCTAssertEqual(Set(scheduler.requests.keys), identifiers)
        XCTAssertEqual(scheduler.addCount, 2)
        XCTAssertEqual(manager.snapshot, sensor)
    }

    func testFutureStartAndLifetimeCorrectionsReplaceRequests() async {
        let manager = makeManager()
        await apply(manager, snapshot())
        let identifiers = Set(scheduler.requests.keys)
        let correctedStart = referenceDate.addingTimeInterval(3600)
        await apply(manager, snapshot(days: 15.5, start: correctedStart))
        XCTAssertEqual(Set(scheduler.requests.keys), identifiers)
        XCTAssertEqual(deadlines, [correctedStart.addingTimeInterval(14.5 * 86400), correctedStart.addingTimeInterval(15.5 * 86400)])
    }

    func testPassedRemindersDoNotReplayAfterRestartOrReenable() async {
        let sensor = snapshot(days: 2)
        var manager = makeManager()
        await apply(manager, sensor)
        referenceDate = referenceDate.addingTimeInterval(3 * 86400)
        scheduler.requests.removeAll()
        manager = makeManager()
        await apply(manager, sensor)
        XCTAssertTrue(scheduler.requests.isEmpty)
        await apply(manager, sensor, enabled: false)
        await apply(manager, sensor)
        XCTAssertTrue(scheduler.requests.isEmpty)
    }

    func testLifetimeExtensionRearmsPassedRemindersWithoutDuplicatingOnRestart() async {
        let sensor = snapshot(days: 2)
        var manager = makeManager()
        await apply(manager, sensor)
        let identifiers = Set(scheduler.requests.keys)
        referenceDate = referenceDate.addingTimeInterval(3 * 86400)
        scheduler.requests.removeAll()
        manager = makeManager()
        let extended = snapshot(days: 4, start: sensor.startDate)
        await apply(manager, extended, hours: 23)
        XCTAssertEqual(Set(scheduler.requests.keys), identifiers)
        XCTAssertEqual(deadlines, [sensor.startDate.addingTimeInterval(73 * 3600), sensor.startDate.addingTimeInterval(4 * 86400)])
        let adds = scheduler.addCount
        manager = makeManager()
        await apply(manager, extended, hours: 23)
        XCTAssertEqual(scheduler.addCount, adds)
    }

    func testRepeatedWarningHourChangesRearmOnlyTheWarning() async {
        let sensor = snapshot(days: 4)
        var manager = makeManager()
        await apply(manager, sensor)
        let identifiers = Set(scheduler.requests.keys)
        for hours in [23, 22] {
            referenceDate = sensor.startDate.addingTimeInterval(Double(95 - hours) * 3600 + 600)
            scheduler.requests = scheduler.requests.filter { $0.value.content.title != AlertKind.sensorEndingSoon.alertTitle() }
            manager = makeManager()
            await apply(manager, sensor, hours: hours)
            XCTAssertEqual(Set(scheduler.requests.keys), identifiers)
            XCTAssertEqual(deadlines, [sensor.startDate.addingTimeInterval(Double(96 - hours) * 3600), sensor.startDate.addingTimeInterval(4 * 86400)])
        }
        XCTAssertEqual(scheduler.addCount, 4)
    }

    func testSavedConsumedWarningCanRecoverAfterLifetimeWasAlreadyEdited() async throws {
        let sensor = snapshot(days: 2)
        var manager = makeManager()
        await apply(manager, sensor)
        referenceDate = sensor.startDate.addingTimeInterval(3 * 86400)
        scheduler.requests.removeAll()
        await apply(manager, sensor)

        // Match the old saved state after a lifetime edit left the warning marked as used.
        let data = try XCTUnwrap(defaults.data(forKey: "sensorExpiryReminderState"))
        var state = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var savedSnapshot = try XCTUnwrap(state["snapshot"] as? [String: Any])
        savedSnapshot["lifetimeDays"] = 4
        state["snapshot"] = savedSnapshot
        defaults.set(try JSONSerialization.data(withJSONObject: state), forKey: "sensorExpiryReminderState")

        manager = makeManager()
        await apply(manager, snapshot(days: 4, start: sensor.startDate), hours: 23)
        XCTAssertEqual(scheduler.requests.count, 2)
        XCTAssertEqual(deadlines, [sensor.startDate.addingTimeInterval(73 * 3600), sensor.startDate.addingTimeInterval(4 * 86400)])
    }

    func testDisableReenableBeforeDeadlineAndSoundEdits() async {
        let manager = makeManager()
        let sensor = snapshot()
        await apply(manager, sensor)
        await apply(manager, sensor, enabled: false)
        XCTAssertTrue(scheduler.requests.isEmpty)
        await apply(manager, sensor, sound: "")
        XCTAssertEqual(scheduler.requests.count, 2)
        XCTAssertTrue(scheduler.requests.values.allSatisfy { $0.content.sound == nil })
        await apply(manager, sensor, sound: "xdripalert.aif")
        XCTAssertTrue(scheduler.requests.values.allSatisfy { $0.content.sound != nil && $0.content.categoryIdentifier.isEmpty })
        XCTAssertEqual(scheduler.addCount, 6)
    }

    func testStopReplacementAndSourceSwitchCancelOnlyOwnedRequests() async {
        let manager = makeManager()
        await apply(manager, snapshot())
        let oldIDs = Set(scheduler.requests.keys)
        await apply(manager, snapshot(id: "sensor-B"))
        XCTAssertEqual(scheduler.requests.count, 2)
        XCTAssertTrue(oldIDs.isDisjoint(with: scheduler.requests.keys))
        XCTAssertTrue(oldIDs.isSubset(of: scheduler.removedDelivered))
        await apply(manager, snapshot(id: "patient|serial", source: "libreLinkUp:account"))
        XCTAssertEqual(scheduler.requests.count, 2)
        await apply(manager, nil)
        XCTAssertTrue(scheduler.requests.isEmpty)
    }

    func testFutureWarningMovedIntoPastCancelsOldRequestWithoutCatchup() async {
        let manager = makeManager()
        let sensor = snapshot(days: 1.5)
        await apply(manager, sensor, hours: 1)
        await apply(manager, sensor, hours: 48)
        XCTAssertEqual(deadlines, [referenceDate.addingTimeInterval(1.5 * 86400)])
    }

    func testMissingOSRequestsAreRestoredAndSchedulingFailureIsRetryable() async {
        let manager = makeManager()
        let sensor = snapshot()
        scheduler.failAdds = true
        await apply(manager, sensor)
        XCTAssertTrue(scheduler.requests.isEmpty)
        scheduler.failAdds = false
        await apply(manager, sensor)
        XCTAssertEqual(scheduler.requests.count, 2)
        scheduler.requests.removeAll()
        await apply(manager, sensor)
        XCTAssertEqual(scheduler.requests.count, 2)
    }

    func testInterruptedAcceptanceReusesPersistedIdentifiersOnRestart() async {
        let sensor = snapshot()
        var manager = makeManager()
        scheduler.failAfterAccept = true
        await apply(manager, sensor)
        let identifiers = Set(scheduler.requests.keys)
        scheduler.failAfterAccept = false
        manager = makeManager()
        await apply(manager, sensor)
        XCTAssertEqual(Set(scheduler.requests.keys), identifiers)
        XCTAssertEqual(scheduler.addCount, 2)
    }

    func testSessionChangeDuringSchedulingRemovesStaleRequest() async {
        let manager = makeManager()
        let replacement = snapshot(id: "sensor-B")
        scheduler.onAdd = {
            self.scheduler.onAdd = nil
            manager.reconcile(snapshot: replacement, configurations: self.configurations())
        }
        await apply(manager, snapshot())
        XCTAssertEqual(manager.snapshot, replacement)
        XCTAssertEqual(scheduler.requests.count, 2)
        XCTAssertEqual(scheduler.addCount, 3)
    }

    func testStaleAcceptanceAfterDeadlineUsesTheNewFutureDeadline() async {
        let manager = makeManager()
        let sensor = snapshot(days: 2)
        scheduler.onAdd = {
            self.scheduler.onAdd = nil
            self.referenceDate = sensor.startDate.addingTimeInterval(86400 + 1)
            manager.reconcile(snapshot: self.snapshot(days: 10, start: sensor.startDate), configurations: self.configurations())
        }
        await apply(manager, sensor)
        XCTAssertEqual(scheduler.requests.count, 2)
        XCTAssertEqual(deadlines, [sensor.startDate.addingTimeInterval(9 * 86400), sensor.startDate.addingTimeInterval(10 * 86400)])
    }

    func testRestoredSnapshotSurvivesTransientDisplayCacheClearing() async {
        let manager = makeManager()
        let sensor = snapshot()
        await apply(manager, sensor)
        defaults.activeSensorStartDate = nil
        let restored = makeManager()
        XCTAssertEqual(restored.snapshot, sensor)
        await apply(restored, restored.snapshot)
        XCTAssertEqual(scheduler.addCount, 2)
    }

    func testSourceEligibilityAndLogoutCannotBorrowOldMetadata() {
        defaults.isMaster = false
        defaults.followerDataSourceType = .nightscout
        XCTAssertNil(SensorExpirySnapshot.currentSource(defaults: defaults))
        defaults.followerDataSourceType = .libreLinkUp
        defaults.libreLinkUpEmail = "first@example.com"
        let first = SensorExpirySnapshot.currentSource(defaults: defaults)
        XCTAssertNotNil(first)
        defaults.libreLinkUpEmail = "second@example.com"
        XCTAssertNotEqual(first, SensorExpirySnapshot.currentSource(defaults: defaults))
        defaults.libreLinkUpManuallyLoggedOut = true
        XCTAssertNil(SensorExpirySnapshot.currentSource(defaults: defaults))
    }

    func testAlertEntryDefaultsAndEditorRows() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let entries = AlertEntriesAccessor(coreDataManager: core)
        let types = AlertTypesAccessor(coreDataManager: core)
        for kind in [AlertKind.sensorEndingSoon, .sensorExpectedExpiry] {
            let entry = entries.getAllEntries(forAlertKind: kind, alertTypesAccessor: types)[0]
            XCTAssertTrue(entry.isDisabled)
            XCTAssertEqual(Int(entry.value), kind.defaultAlertValue())
            entry.isDisabled = false
            let editor = AlertEntryEditorViewModel(mode: .edit(alertEntry: entry, minimumStart: 0, maximumStart: 1439), coreDataManager: core, close: {})
            XCTAssertFalse(editor.rows.contains(.start))
            XCTAssertEqual(editor.rows.contains(.value), kind == .sensorEndingSoon)
            XCTAssertFalse(editor.canAdd)
            XCTAssertFalse(editor.canDelete)
        }
    }

    func testOrdinaryReconciliationDoesNotPollNotificationCenterForUnchangedInputs() async {
        let manager = makeManager()
        let sensor = snapshot()
        await apply(manager, sensor)
        let reads = scheduler.pendingReadCount
        manager.reconcile(snapshot: sensor, configurations: configurations())
        await manager.waitForReconciliation()
        XCTAssertEqual(scheduler.pendingReadCount, reads)
    }

    func testSnoozeAllDoesNotAffectScheduling() async {
        defaults.snoozeAllAlertsUntilDate = referenceDate.addingTimeInterval(30 * 86400)
        let manager = makeManager()
        await apply(manager, snapshot())
        XCTAssertEqual(scheduler.requests.count, 2)
    }
}

@MainActor
private final class ExpirySchedulerSpy: SensorExpiryNotificationScheduling {
    var requests = [String: UNNotificationRequest]()
    var removedDelivered = Set<String>()
    var addCount = 0
    var pendingReadCount = 0
    var failAdds = false
    var failAfterAccept = false
    var onAdd: (() -> Void)?

    func pendingRequests() async -> [UNNotificationRequest] {
        pendingReadCount += 1
        return Array(requests.values)
    }

    func add(_ request: UNNotificationRequest) async throws {
        if failAdds { throw NSError(domain: "ExpirySchedulerTests", code: 1) }
        addCount += 1
        requests[request.identifier] = request
        onAdd?()
        if failAfterAccept { throw NSError(domain: "ExpirySchedulerTests", code: 2) }
    }

    func remove(identifiers: [String], delivered: Bool) {
        for identifier in identifiers { requests.removeValue(forKey: identifier) }
        if delivered { removedDelivered.formUnion(identifiers) }
    }
}

// MARK: - Relay of the next sensor

/// What the next sensor's driver says before the takeover is kept aside; after it, the app gets it all.
final class NextSensorRelayTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var directory: URL!
    private var suite: String!
    private var defaults: UserDefaults!

    private final class App: CGMTransmitterDelegate {
        var calls: [String] = []
        func newSensorDetected(sensorStartDate: Date?) { calls.append("new sensor") }
        func libre2Gen2SensorDetected(serialNumber: String, sensorStartDate: Date, restoringReadings: Bool, from transmitter: CGMLibre2Transmitter) {}
        func sensorStopDetected() { calls.append("stop") }
        func sensorNotDetected() { calls.append("not detected") }
        func cgmTransmitterInfoReceived(glucoseData: inout [GlucoseData], transmitterBatteryInfo: TransmitterBatteryInfo?, sensorAge: TimeInterval?) {
            calls.append("readings \(glucoseData.count)")
        }
        func errorOccurred(xDripError: XdripError) { calls.append("error") }
        func sensorHealthEventOccurred(_ event: CGMSensorHealthEvent) {}
        func sensorSessionConfirmed(startDate: Date) {}
    }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("NextSensorRelayTests-\(UUID().uuidString)")
        suite = "NextSensorRelayTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    /// The store of a next sensor "NEXT" and a relay for `address`.
    private func makeRelay(app: App, address: String? = "NEXT") -> (NextSensorRelay, NextSensorStore) {
        let store = NextSensorStore(fileURL: directory.appendingPathComponent("next-sensor.json"), defaults: defaults)
        store.save(NextSensorState(address: "NEXT"))
        let relay = NextSensorRelay(app: app, store: store, now: { self.now })
        relay.address = address
        return (relay, store)
    }

    private func packet(_ secondsAgo: TimeInterval) -> [GlucoseData] {
        [GlucoseData(timeStamp: now.addingTimeInterval(-secondsAgo), glucoseLevelRaw: 110)]
    }

    func testTheNextSensorIsKeptAsideUntilTheTakeover() {
        let app = App()
        let (relay, store) = makeRelay(app: app)
        var updates = 0
        relay.didUpdate = { updates += 1 }

        var data = packet(60)
        relay.cgmTransmitterInfoReceived(glucoseData: &data, transmitterBatteryInfo: nil, sensorAge: 60 * 60)
        relay.sensorStopDetected()
        relay.sensorNotDetected()

        XCTAssertEqual(app.calls, [])
        XCTAssertEqual(store.state?.readings, [NextSensorReading(timeStamp: now.addingTimeInterval(-60), mgDl: 110)])
        XCTAssertEqual(store.state?.startDate, now.addingTimeInterval(-3_660))
        XCTAssertEqual(updates, 1)
    }

    func testAnAnnouncedStartWinsOverTheSensorAge() {
        let app = App()
        let (relay, store) = makeRelay(app: app)
        relay.newSensorDetected(sensorStartDate: now.addingTimeInterval(-7_200))

        var data = packet(0)
        relay.cgmTransmitterInfoReceived(glucoseData: &data, transmitterBatteryInfo: nil, sensorAge: 60)

        XCTAssertEqual(app.calls, [])
        XCTAssertEqual(store.state?.startDate, now.addingTimeInterval(-7_200))
    }

    func testAfterTheTakeoverTheAppGetsEverything() {
        let app = App()
        let (relay, store) = makeRelay(app: app)
        relay.promote()

        var data = packet(0)
        relay.newSensorDetected(sensorStartDate: now)
        relay.cgmTransmitterInfoReceived(glucoseData: &data, transmitterBatteryInfo: nil, sensorAge: nil)
        relay.sensorStopDetected()

        XCTAssertEqual(app.calls, ["new sensor", "readings 1", "stop"])
        XCTAssertEqual(store.state?.readings, [])
    }

    func testARelayOnlyKeepsWhatBelongsToItsSensor() {
        let app = App()
        let (relay, store) = makeRelay(app: app, address: "OTHER")
        var data = packet(0)
        relay.cgmTransmitterInfoReceived(glucoseData: &data, transmitterBatteryInfo: nil, sensorAge: nil)
        relay.address = nil
        relay.cgmTransmitterInfoReceived(glucoseData: &data, transmitterBatteryInfo: nil, sensorAge: nil)

        XCTAssertEqual(store.state?.readings, [])
        XCTAssertEqual(app.calls, [])
    }
}

// MARK: - Next sensor

/// The rules of the next sensor: what is kept of it while the current one is the source, when the takeover
/// happens by itself (JugglucoNG SensorHandoverState) and what it carries over.
final class NextSensorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    private func reading(_ secondsAgo: TimeInterval, _ mgDl: Double = 110) -> NextSensorReading {
        NextSensorReading(timeStamp: now.addingTimeInterval(-secondsAgo), mgDl: mgDl)
    }

    /// The next sensor, started `ageDays` ago, with its readings `secondsAgo` old.
    private func next(ageDays: Double = 1, readings secondsAgo: [TimeInterval] = [60]) -> NextSensorState {
        var state = NextSensorState(address: "NEXT")
        state.noteSessionStart(now.addingTimeInterval(-ageDays * day))
        state.add(secondsAgo.map { reading($0) }, now: now)
        return state
    }

    /// The current sensor, `ageDays` into a life of `lifetimeDays`.
    private func current(ageDays: Double, lifetimeDays: Double = 14, readsPastEnd: Bool = false,
                         lastReading secondsAgo: TimeInterval? = 60) -> NextSensorPolicy.CurrentSensor {
        NextSensorPolicy.CurrentSensor(
            startDate: now.addingTimeInterval(-ageDays * day),
            lifetimeDays: lifetimeDays,
            readsPastEnd: readsPastEnd,
            lastReadingDate: secondsAgo.map { now.addingTimeInterval(-$0) }
        )
    }

    private func switches(_ current: NextSensorPolicy.CurrentSensor?, _ next: NextSensorState, nextLifetimeDays: Double? = 14) -> Bool {
        NextSensorPolicy.shouldSwitch(current: current, next: next, nextLifetimeDays: nextLifetimeDays, now: now)
    }

    func testReadingsAreKeptNewestFirstOncePerMoment() {
        var state = NextSensorState(address: "NEXT")
        state.add([reading(120, 100), reading(60, 101)], now: now)
        state.add([reading(120, 102), reading(0, 103)], now: now)

        XCTAssertEqual(state.readings, [reading(0, 103), reading(60, 101), reading(120, 102)])
        XCTAssertEqual(state.latest, reading(0, 103))
    }

    func testOldFutureAndImpossibleReadingsAreNotKept() {
        var state = NextSensorState(address: "NEXT")
        state.add([reading(25 * 60 * 60), reading(-20 * 60), reading(60, 0), reading(120, .nan), reading(180, -5), reading(240, 90)], now: now)

        XCTAssertEqual(state.readings, [reading(240, 90)])
    }

    func testReadingsBeyondTheLimitAreDroppedOldestFirst() {
        var state = NextSensorState(address: "NEXT")
        state.add((0..<1_600).map { reading(TimeInterval($0) * 30) }, now: now)

        XCTAssertEqual(state.readings.count, NextSensorState.maximumReadings)
        XCTAssertEqual(state.latest, reading(0))
    }

    func testAnotherSessionDropsTheReadingsKeptBeforeItStarted() {
        var state = NextSensorState(address: "NEXT")
        state.noteSessionStart(now.addingTimeInterval(-3 * day))
        state.add([reading(2 * 60 * 60), reading(60)], now: now)

        // the same session reported with a small drift keeps everything
        state.noteSessionStart(now.addingTimeInterval(-3 * day + 120))
        XCTAssertEqual(state.readings.count, 2)

        state.noteSessionStart(now.addingTimeInterval(-60 * 60))
        XCTAssertEqual(state.readings, [reading(60)])
        XCTAssertEqual(state.startDate, now.addingTimeInterval(-60 * 60))
    }

    func testNoSwitchBeforeTheCurrentSensorEnds() {
        XCTAssertFalse(switches(current(ageDays: 13.9), next()))
    }

    func testSwitchAtTheEndOnceTheNextSensorDelivers() {
        XCTAssertTrue(switches(current(ageDays: 14), next()))
        XCTAssertTrue(switches(current(ageDays: 14.5, lastReading: nil), next(readings: [14 * 60])))
    }

    func testNoSwitchWhileTheNextSensorIsSilent() {
        XCTAssertFalse(switches(current(ageDays: 15), next(readings: [])))
        XCTAssertFalse(switches(current(ageDays: 15), next(readings: [16 * 60])))
    }

    func testNoSwitchWhenTheCurrentEndIsUnknown() {
        XCTAssertFalse(switches(nil, next()))
        XCTAssertFalse(switches(current(ageDays: 30, lifetimeDays: 0), next()))
    }

    func testNoSwitchToANextSensorThatIsPastItsOwnLife() {
        XCTAssertFalse(switches(current(ageDays: 15), next(ageDays: 14), nextLifetimeDays: 14))
        XCTAssertTrue(switches(current(ageDays: 15), next(ageDays: 14), nextLifetimeDays: nil))
    }

    func testDexcomAndLibreStayWhileTheyStillReadPastTheirEnd() {
        let expiredAnHourAgo = 14 + 1.0 / 24
        XCTAssertFalse(switches(current(ageDays: expiredAnHourAgo, readsPastEnd: true), next()))
        // readings stopped: the grace period is over for this sensor
        XCTAssertTrue(switches(current(ageDays: expiredAnHourAgo, readsPastEnd: true, lastReading: 20 * 60), next()))
        // twelve hours after the end it is over whatever it says
        XCTAssertTrue(switches(current(ageDays: 14.5, readsPastEnd: true), next()))
    }

    func testTakeoverCarriesOnlyWhatFollowsTheLastStoredReading() {
        let state = next(readings: [60, 120, 180, 240])
        let lastStored = now.addingTimeInterval(-185)

        XCTAssertEqual(NextSensorPolicy.readingsToCarryOver(state, after: lastStored), [reading(60), reading(120)])
        XCTAssertEqual(NextSensorPolicy.readingsToCarryOver(state, after: nil).count, 4)
        // a reading within ten seconds of the stored one is that moment again
        XCTAssertEqual(NextSensorPolicy.readingsToCarryOver(state, after: now.addingTimeInterval(-65)), [])
    }

    func testSessionStartFallsBackToTheOldestReading() {
        let reported = NextSensorPolicy.sessionStart(of: next(ageDays: 2), now: now)
        XCTAssertEqual(reported.date, now.addingTimeInterval(-2 * day))
        XCTAssertTrue(reported.isReported)

        var silent = NextSensorState(address: "NEXT")
        silent.add([reading(60), reading(600)], now: now)
        let oldest = NextSensorPolicy.sessionStart(of: silent, now: now)
        XCTAssertEqual(oldest.date, now.addingTimeInterval(-600))
        XCTAssertFalse(oldest.isReported)

        let empty = NextSensorPolicy.sessionStart(of: NextSensorState(address: "NEXT"), now: now)
        XCTAssertEqual(empty.date, now)
    }

    func testAStoppedSensorIsReplacedAsSoonAsTheNextOneDelivers() {
        var delivering = next()
        delivering.currentSensorStopped = true
        XCTAssertTrue(switches(nil, delivering))
        XCTAssertTrue(switches(current(ageDays: 1), delivering))

        var silent = next(readings: [20 * 60])
        silent.currentSensorStopped = true
        XCTAssertFalse(switches(nil, silent))
    }

    func testTheSensorAgeGivesTheSessionStartWhenTheDriverReportsNone() {
        var state = NextSensorState(address: "NEXT")
        state.noteSensorAge(2 * 60 * 60, newestReading: now.addingTimeInterval(-60))
        XCTAssertEqual(state.startDate, now.addingTimeInterval(-7_260))

        // a history page has older readings, the start it suggests is earlier and is not taken
        state.noteSensorAge(2 * 60 * 60, newestReading: now.addingTimeInterval(-60 * 60))
        XCTAssertEqual(state.startDate, now.addingTimeInterval(-7_260))

        // a session that started later is a new one
        state.noteSensorAge(10 * 60, newestReading: now)
        XCTAssertEqual(state.startDate, now.addingTimeInterval(-600))

        state.noteSensorAge(-5, newestReading: now)
        state.noteSensorAge(.nan, newestReading: now)
        XCTAssertEqual(state.startDate, now.addingTimeInterval(-600))
    }

    func testTheTakenOverSessionIsNotStartedAgain() {
        let start = now.addingTimeInterval(-day)
        let reported = NextSensorTakeover(startDate: start, startWasReported: true)

        XCTAssertEqual(reported.announcement(of: start.addingTimeInterval(120), activeSensorStart: start), .sameSession)
        XCTAssertEqual(reported.announcement(of: start.addingTimeInterval(60 * 60), activeSensorStart: start), .newSession)
        XCTAssertEqual(reported.announcement(of: start, activeSensorStart: now), .newSession)
        XCTAssertEqual(reported.announcement(of: start, activeSensorStart: nil), .newSession)

        let guessed = NextSensorTakeover(startDate: start, startWasReported: false)
        let real = start.addingTimeInterval(-60 * 60)
        XCTAssertEqual(guessed.announcement(of: real, activeSensorStart: start), .correctStart(real))
        XCTAssertEqual(guessed.announcement(of: start.addingTimeInterval(60 * 60), activeSensorStart: start), .newSession)
    }

    func testTheStoreKeepsTheNextSensorAcrossLaunches() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NextSensorTests-\(UUID().uuidString)")
        let file = directory.appendingPathComponent("next-sensor.json")
        let suite = "NextSensorTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        let store = NextSensorStore(fileURL: file, defaults: defaults)
        XCTAssertNil(store.state)
        XCTAssertFalse(store.switchesAutomatically, "the automatic switch is something the person turns on")

        store.save(NextSensorState(address: "NEXT"))
        store.update { $0.add([self.reading(60)], now: self.now) }
        store.switchesAutomatically = true
        store.takeover = NextSensorTakeover(startDate: now, startWasReported: true)

        let reloaded = NextSensorStore(fileURL: file, defaults: defaults)
        XCTAssertEqual(reloaded.state?.address, "NEXT")
        XCTAssertEqual(reloaded.state?.readings, [reading(60)])
        XCTAssertTrue(reloaded.switchesAutomatically)
        XCTAssertEqual(reloaded.takeover, NextSensorTakeover(startDate: now, startWasReported: true))

        reloaded.clear()
        XCTAssertNil(NextSensorStore(fileURL: file, defaults: defaults).state)

        // an update without a next sensor does nothing
        reloaded.update { $0.add([self.reading(1)], now: self.now) }
        XCTAssertNil(reloaded.state)
    }
}
