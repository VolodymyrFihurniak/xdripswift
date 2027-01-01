import CoreBluetooth
import UIKit
import XCTest
import UserNotifications
@testable import xdrip

final class MissedReadingSnoozeTests: XCTestCase {
    private var center: TestAlertNotificationCenter!

    override func setUp() async throws {
        try await super.setUp()
        center = TestAlertNotificationCenter()
    }

    @MainActor func testPreSnoozeReplacesExistingNotificationWhileReadingsAreMissing() async throws {
        let (core, manager, _) = makeManager(readingAge: 35 * 60)
        defer { clearNotifications() }
        let content = UNMutableNotificationContent()
        content.title = "Previous missed reading alert"
        try await self.center!.add(UNNotificationRequest(
            identifier: AlertKind.missedreading.notificationIdentifier(),
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: true)
        ))

        let picker = manager.createPickerViewData(forAlertKind: .missedreading, content: nil, actionHandler: nil, cancelHandler: nil)
        picker.actionHandler(try XCTUnwrap(ConstantsAlerts.snoozeValueMinutes.firstIndex(of: 120)))

        let trigger = try await missedReadingTrigger()
        XCTAssertEqual(trigger.timeInterval, 7200, accuracy: 2)
        XCTAssertTrue(trigger.repeats)
        XCTAssertTrue(manager.getSnoozeParameters(alertKind: .missedreading).getSnoozeValue().isSnoozed)
        withExtendedLifetime(core) {}
    }

    @MainActor func testSnoozeStateSurvivesRebuildingAfterANewReading() async throws {
        let (_, manager, reading) = makeManager(readingAge: 35 * 60)
        defer { clearNotifications() }
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        let parameters = manager.getSnoozeParameters(alertKind: .missedreading)
        XCTAssertEqual(parameters.snoozePeriodInMinutes, 120)
        XCTAssertNotNil(parameters.snoozeTimeStamp)

        reading.timeStamp = Date()
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        let trigger = try await missedReadingTrigger()
        XCTAssertEqual(trigger.timeInterval, 7200, accuracy: 2)
        XCTAssertTrue(parameters.getSnoozeValue().isSnoozed)
    }

    @MainActor func testStaleReadingCheckPreservesSnoozedNotification() async throws {
        let (_, manager, _) = makeManager(readingAge: 35 * 60)
        defer { clearNotifications() }
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        let before = try await missedReadingTrigger()
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)
        let after = try await missedReadingTrigger()
        XCTAssertEqual(after.timeInterval, before.timeInterval)
        XCTAssertTrue(after.repeats)
    }

    @MainActor func testSnoozeAllStillCancelsPendingAlertWithAStaleReading() async throws {
        let (_, manager, _) = makeManager(readingAge: 35 * 60)
        defer { clearNotifications() }
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        _ = try await missedReadingTrigger()
        UserDefaults.standard.snoozeAllAlertsUntilDate = Date().addingTimeInterval(3600)
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)
        let requests = await self.center!.pendingNotificationRequests()
        XCTAssertFalse(requests.contains { $0.identifier == AlertKind.missedreading.notificationIdentifier() })
    }

    @MainActor func testUnsnoozeReplacesOverdueNotificationWithValidRepeatingTrigger() async throws {
        let (_, manager, _) = makeManager(readingAge: 35 * 60)
        defer { clearNotifications() }
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        _ = try await missedReadingTrigger()
        manager.unSnooze(alertKind: .missedreading)
        let trigger = try await missedReadingTrigger()
        XCTAssertEqual(trigger.timeInterval, 60)
        XCTAssertTrue(trigger.repeats)
        XCTAssertFalse(manager.getSnoozeParameters(alertKind: .missedreading).getSnoozeValue().isSnoozed)
    }

    @MainActor func testExpiredSnoozeUsesNormalScheduleAfterANewReading() async throws {
        let (_, manager, reading) = makeManager(readingAge: 35 * 60)
        defer { clearNotifications() }
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        _ = try await missedReadingTrigger()
        manager.getSnoozeParameters(alertKind: .missedreading).snoozeTimeStamp = Date().addingTimeInterval(-121 * 60)
        reading.timeStamp = Date()
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)
        let trigger = try await missedReadingTrigger()
        XCTAssertEqual(trigger.timeInterval, 30 * 60)
        XCTAssertFalse(manager.getSnoozeParameters(alertKind: .missedreading).getSnoozeValue().isSnoozed)
    }

    @MainActor func testDisablingMissedReadingAlertClearsItsSnoozedNotification() async throws {
        let (core, manager, _) = makeManager(readingAge: 35 * 60)
        defer { clearNotifications() }
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        _ = try await missedReadingTrigger()
        let entries = AlertEntriesAccessor(coreDataManager: core).getAllEntries(forAlertKind: .missedreading, alertTypesAccessor: AlertTypesAccessor(coreDataManager: core))
        entries.first?.isDisabled = true
        manager.unSnooze(alertKind: .missedreading)
        let requests = await self.center!.pendingNotificationRequests()
        XCTAssertFalse(requests.contains { $0.identifier == AlertKind.missedreading.notificationIdentifier() })
    }

    @MainActor func testFreshReadingKeepsScheduledSensorExpiryReminders() async throws {
        let (_, manager, _) = makeManager(readingAge: 0)
        defer { clearNotifications() }
        let reminderIDs = try await scheduleSensorExpiryReminders()

        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        let pending = await self.center!.pendingNotificationRequests()
        XCTAssertTrue(reminderIDs.isSubset(of: Set(pending.map(\.identifier))))
        XCTAssertTrue(pending.contains { $0.identifier == AlertKind.missedreading.notificationIdentifier() })
    }

    @MainActor func testSnoozeAllWithFreshReadingKeepsScheduledSensorExpiryReminders() async throws {
        try await checkSnoozeAllKeepsSensorExpiryReminders(readingAge: 0)
    }

    @MainActor func testSnoozeAllWithStaleReadingKeepsScheduledSensorExpiryReminders() async throws {
        try await checkSnoozeAllKeepsSensorExpiryReminders(readingAge: 35 * 60)
    }

    @MainActor private func checkSnoozeAllKeepsSensorExpiryReminders(readingAge: TimeInterval) async throws {
        let (_, manager, _) = makeManager(readingAge: readingAge)
        defer { clearNotifications() }
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)
        _ = try await missedReadingTrigger()
        let reminderIDs = try await scheduleSensorExpiryReminders()
        UserDefaults.standard.snoozeAllAlertsUntilDate = Date().addingTimeInterval(3600)

        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        let pending = await self.center!.pendingNotificationRequests()
        XCTAssertTrue(reminderIDs.isSubset(of: Set(pending.map(\.identifier))))
        XCTAssertFalse(pending.contains { $0.identifier == AlertKind.missedreading.notificationIdentifier() })
    }

    @MainActor private func scheduleSensorExpiryReminders() async throws -> Set<String> {
        let suite = "ExpiryCleanupTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let center = self.center!
        let existingIDs = Set(await center.pendingNotificationRequests().map(\.identifier))
        let reminders = SensorExpiryReminderManager(userDefaults: defaults, notificationScheduler: ExpiryCleanupScheduler(center: center))
        let sensor = SensorExpirySnapshot(source: "test", sessionID: UUID().uuidString, startDate: Date(), lifetimeDays: 2)
        reminders.reconcile(snapshot: sensor, configurations: [
            SensorExpiryReminderConfiguration(kind: .sensorEndingSoon, enabled: true, hoursBefore: 1, soundName: ""),
            SensorExpiryReminderConfiguration(kind: .sensorExpectedExpiry, enabled: true, hoursBefore: 0, soundName: "")
        ])
        await reminders.waitForReconciliation()
        let pending = await center.pendingNotificationRequests()
        let reminderIDs = Set(pending.map(\.identifier)).subtracting(existingIDs)
            .filter { $0.hasPrefix(SensorExpiryReminderManager.notificationPrefix) }
        addTeardownBlock {
            center.removePendingNotificationRequests(withIdentifiers: Array(reminderIDs))
            defaults.removePersistentDomain(forName: suite)
        }
        XCTAssertEqual(reminderIDs.count, 2)
        return reminderIDs
    }

    @MainActor private func makeManager(readingAge: TimeInterval, systemAlarms: TestSystemAlarms = TestSystemAlarms(allowed: [])) -> (CoreDataManager, AlertManager, BgReading) {
        // Keep these integration tests independent of the simulator app's saved alert settings.
        let keys = [UserDefaults.Key.isMaster.rawValue, UserDefaults.Key.snoozeAllAlertsUntilDate.rawValue, SystemAlarmStopLedger.defaultsKey]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        addTeardownBlock {
            for (key, value) in zip(keys, saved) {
                UserDefaults.standard.set(value, forKey: key)
            }
        }
        UserDefaults.standard.isMaster = true
        UserDefaults.standard.snoozeAllAlertsUntilDate = nil
        UserDefaults.standard.removeObject(forKey: SystemAlarmStopLedger.defaultsKey)
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let types = AlertTypesAccessor(coreDataManager: core)
        let entries = AlertEntriesAccessor(coreDataManager: core).getAllEntries(forAlertKind: nil, alertTypesAccessor: types)
        for entry in entries {
            entry.isDisabled = entry.alertkind != AlertKind.missedreading.rawValue
        }
        let missedReading = entries.first { $0.alertkind == AlertKind.missedreading.rawValue }!
        missedReading.value = 30
        missedReading.alertType.enabled = true
        missedReading.alertType.soundname = ""
        let reading = BgReading(timeStamp: Date().addingTimeInterval(-readingAge), sensor: nil, calibration: nil, rawData: 120, deviceName: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        reading.calculatedValue = 120
        return (core, AlertManager(coreDataManager: core, soundPlayer: nil, notificationCenter: center, systemAlarms: systemAlarms), reading)
    }

    private func missedReadingTrigger() async throws -> UNTimeIntervalNotificationTrigger {
        let requests = await self.center!.pendingNotificationRequests()
        let request = try XCTUnwrap(requests.first { $0.identifier == AlertKind.missedreading.notificationIdentifier() })
        return try XCTUnwrap(request.trigger as? UNTimeIntervalNotificationTrigger)
    }

    private func clearNotifications() {
        self.center!.removePendingNotificationRequests(withIdentifiers: [AlertKind.missedreading.notificationIdentifier()])
    }

    /// Sets the stored alarm priority for one test (nil = nothing stored) and puts back what was there.
    private func useInterruptionPolicy(_ policy: AlarmInterruptionPolicy?) {
        let saved = UserDefaults.standard.object(forKey: AlarmInterruptionPolicy.defaultsKey)
        addTeardownBlock {
            if let saved {
                UserDefaults.standard.set(saved, forKey: AlarmInterruptionPolicy.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AlarmInterruptionPolicy.defaultsKey)
            }
        }
        if let policy {
            AlarmInterruptionPolicy.current = policy
        } else {
            UserDefaults.standard.removeObject(forKey: AlarmInterruptionPolicy.defaultsKey)
        }
    }

    @MainActor func testMissedReadingAlarmBreaksThroughAFocusByDefault() async throws {
        useInterruptionPolicy(nil)
        let (_, manager, _) = makeManager(readingAge: 0)
        defer { clearNotifications() }

        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        let pending = await self.center!.pendingNotificationRequests()
        let request = try XCTUnwrap(pending.first { $0.identifier == AlertKind.missedreading.notificationIdentifier() })
        XCTAssertEqual(request.content.interruptionLevel, .timeSensitive)
    }

    @MainActor func testMissedReadingAlarmIsAnOrdinaryNotificationWhenThePriorityIsOff() async throws {
        useInterruptionPolicy(.off)
        let (_, manager, _) = makeManager(readingAge: 0)
        defer { clearNotifications() }

        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        let pending = await self.center!.pendingNotificationRequests()
        let request = try XCTUnwrap(pending.first { $0.identifier == AlertKind.missedreading.notificationIdentifier() })
        XCTAssertEqual(request.content.interruptionLevel, .active)
    }

    @MainActor func testSnoozedMissedReadingAlarmKeepsItsInterruptionLevel() async throws {
        useInterruptionPolicy(.important)
        let (_, manager, _) = makeManager(readingAge: 35 * 60)
        defer { clearNotifications() }
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)

        let pending = await self.center!.pendingNotificationRequests()
        let request = try XCTUnwrap(pending.first { $0.identifier == AlertKind.missedreading.notificationIdentifier() })
        XCTAssertEqual(request.content.interruptionLevel, .timeSensitive)
    }

    // MARK: - Alarms that ring through Silent mode

    /// A manager whose alarm types use the default sound, so that system alarms may ring.
    @MainActor private func makeRingingManager(readingAge: TimeInterval, systemAlarms: TestSystemAlarms) throws -> (CoreDataManager, AlertManager, BgReading) {
        let (core, manager, reading) = makeManager(readingAge: readingAge, systemAlarms: systemAlarms)
        let entry = try XCTUnwrap(alertEntry(.missedreading, core))
        entry.alertType.soundname = nil
        return (core, manager, reading)
    }

    private func alertEntry(_ kind: AlertKind, _ core: CoreDataManager) -> AlertEntry? {
        AlertEntriesAccessor(coreDataManager: core).getAllEntries(forAlertKind: kind, alertTypesAccessor: AlertTypesAccessor(coreDataManager: core)).first
    }

    /// Switches the urgent low alarm on (below 50 mg/dL) and makes the latest reading urgent low.
    private func makeUrgentLow(_ core: CoreDataManager, _ reading: BgReading) throws {
        let entry = try XCTUnwrap(alertEntry(.verylow, core))
        entry.isDisabled = false
        entry.value = 50
        entry.alertType.enabled = true
        entry.alertType.soundname = nil
        reading.calculatedValue = 40
    }

    private func urgentLowRequest() async throws -> UNNotificationRequest {
        let pending = await self.center!.pendingNotificationRequests()
        return try XCTUnwrap(pending.first { $0.identifier == AlertKind.verylow.notificationIdentifier() })
    }

    @MainActor func testMissedReadingPlansASystemAlarmForTheMomentOfItsNotification() async throws {
        let alarms = TestSystemAlarms()
        let (_, manager, _) = try makeRingingManager(readingAge: 0, systemAlarms: alarms)
        defer { clearNotifications() }

        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        let planned = try XCTUnwrap(alarms.planned[.missedreading])
        XCTAssertEqual(planned.date.timeIntervalSinceNow, 30 * 60, accuracy: 5)
        let trigger = try await missedReadingTrigger()
        XCTAssertEqual(trigger.timeInterval, 30 * 60)
    }

    @MainActor func testSnoozingMissedReadingsMovesTheirSystemAlarm() throws {
        let alarms = TestSystemAlarms()
        let (_, manager, _) = try makeRingingManager(readingAge: 35 * 60, systemAlarms: alarms)
        defer { clearNotifications() }

        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)

        let planned = try XCTUnwrap(alarms.planned[.missedreading])
        XCTAssertEqual(planned.date.timeIntervalSinceNow, 120 * 60, accuracy: 5)
    }

    @MainActor func testSnoozeAllAndADisabledAlarmCancelTheSystemAlarm() throws {
        let alarms = TestSystemAlarms()
        let (core, manager, _) = try makeRingingManager(readingAge: 0, systemAlarms: alarms)
        defer { clearNotifications() }
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)
        XCTAssertNotNil(alarms.planned[.missedreading])

        UserDefaults.standard.snoozeAllAlertsUntilDate = Date().addingTimeInterval(3600)
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)
        XCTAssertNil(alarms.planned[.missedreading])

        UserDefaults.standard.snoozeAllAlertsUntilDate = nil
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)
        XCTAssertNotNil(alarms.planned[.missedreading])
        let entry = try XCTUnwrap(alertEntry(.missedreading, core))
        entry.isDisabled = true
        manager.unSnooze(alertKind: .missedreading)
        XCTAssertNil(alarms.planned[.missedreading])
    }

    @MainActor func testAnAlarmTypeWithoutSoundNeverRingsAsASystemAlarm() {
        let alarms = TestSystemAlarms()
        // `makeManager` leaves the alarm type without a sound.
        let (_, manager, _) = makeManager(readingAge: 0, systemAlarms: alarms)
        defer { clearNotifications() }

        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        XCTAssertNil(alarms.planned[.missedreading])
    }

    @MainActor func testUrgentLowRingsAsASystemAlarmAndItsNotificationStaysSilent() async throws {
        let alarms = TestSystemAlarms()
        let (core, manager, reading) = try makeRingingManager(readingAge: 0, systemAlarms: alarms)
        defer { clearNotifications() }
        try makeUrgentLow(core, reading)

        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        XCTAssertEqual(alarms.planned[.verylow]?.date.timeIntervalSinceNow ?? -100, 0, accuracy: 5)
        let request = try await urgentLowRequest()
        XCTAssertNil(request.content.sound)
    }

    @MainActor func testUrgentLowSoundsAsAlwaysWhileSystemAlarmsAreOff() async throws {
        let alarms = TestSystemAlarms(allowed: [])
        let (core, manager, reading) = try makeRingingManager(readingAge: 0, systemAlarms: alarms)
        defer { clearNotifications() }
        try makeUrgentLow(core, reading)

        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        XCTAssertNil(alarms.planned[.verylow])
        let request = try await urgentLowRequest()
        XCTAssertNotNil(request.content.sound)
    }

    @MainActor func testUrgentLowSoundsAsAlwaysWhenIOSRefusesTheSystemAlarm() async throws {
        let alarms = TestSystemAlarms()
        alarms.refuses = true
        let (core, manager, reading) = try makeRingingManager(readingAge: 0, systemAlarms: alarms)
        defer { clearNotifications() }
        try makeUrgentLow(core, reading)

        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        let request = try await urgentLowRequest()
        XCTAssertNotNil(request.content.sound)
    }

    @MainActor func testARingingUrgentLowIsNotPlannedAgain() throws {
        let alarms = TestSystemAlarms()
        let (core, manager, reading) = try makeRingingManager(readingAge: 0, systemAlarms: alarms)
        defer { clearNotifications() }
        try makeUrgentLow(core, reading)
        alarms.ringing = [.verylow]

        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)

        XCTAssertFalse(alarms.schedules.contains(.verylow))
        XCTAssertFalse(alarms.cancels.contains(.verylow))
    }

    @MainActor func testClosingTheSnoozeScreenSilencesARingingSystemAlarm() throws {
        let alarms = TestSystemAlarms()
        let (_, manager, _) = try makeRingingManager(readingAge: 35 * 60, systemAlarms: alarms)
        defer { clearNotifications() }
        alarms.ringing = [.verylow, .missedreading]

        manager.createPickerViewData(forAlertKind: .verylow, content: nil, actionHandler: nil, cancelHandler: nil).cancelHandler?()
        XCTAssertTrue(alarms.cancels.contains(.verylow))

        // Missed readings are planned again one alarm delay ahead, in case none comes back.
        manager.createPickerViewData(forAlertKind: .missedreading, content: nil, actionHandler: nil, cancelHandler: nil).cancelHandler?()
        let planned = try XCTUnwrap(alarms.planned[.missedreading])
        XCTAssertEqual(planned.date.timeIntervalSinceNow, 30 * 60, accuracy: 5)
        XCTAssertFalse(alarms.isRinging(.missedreading))
    }

    @MainActor func testStopOnASystemAlarmSnoozesTheAlarm() async throws {
        let alarms = TestSystemAlarms()
        let (_, manager, _) = try makeRingingManager(readingAge: 35 * 60, systemAlarms: alarms)
        defer { clearNotifications() }

        // The default alarm type snoozes 60 minutes; values from tools/system_alarm_reference.py.
        SystemAlarmStopLedger.record(.verylow, at: Date())
        SystemAlarmStopLedger.record(.missedreading, at: Date())
        manager.applySystemAlarmStops()

        XCTAssertEqual(manager.getSnoozeParameters(alertKind: .verylow).snoozePeriodInMinutes, 15)
        XCTAssertEqual(manager.getSnoozeParameters(alertKind: .missedreading).snoozePeriodInMinutes, 60)
        let trigger = try await missedReadingTrigger()
        XCTAssertEqual(trigger.timeInterval, 60 * 60, accuracy: 5)
        XCTAssertEqual(try XCTUnwrap(alarms.planned[.missedreading]).date.timeIntervalSinceNow, 60 * 60, accuracy: 5)
    }

    @MainActor func testStopKeepsALongerSnoozeAndAnOldStopChangesNothing() throws {
        let alarms = TestSystemAlarms()
        let (_, manager, _) = try makeRingingManager(readingAge: 35 * 60, systemAlarms: alarms)
        defer { clearNotifications() }
        manager.snooze(alertKind: .missedreading, snoozePeriodInMinutes: 120, response: nil)

        SystemAlarmStopLedger.record(.missedreading, at: Date())
        SystemAlarmStopLedger.record(.verylow, at: Date().addingTimeInterval(-20 * 60))
        manager.applySystemAlarmStops()

        XCTAssertEqual(manager.getSnoozeParameters(alertKind: .missedreading).snoozePeriodInMinutes, 120)
        XCTAssertFalse(manager.getSnoozeParameters(alertKind: .verylow).getSnoozeValue().isSnoozed)
    }
}

/// Records what would ring as a system alarm.
final class TestSystemAlarms: SystemAlarmScheduling {
    var allowed: Set<AlertKind>
    var ringing = Set<AlertKind>()
    var refuses = false
    private(set) var planned = [AlertKind: (date: Date, soundFileName: String?)]()
    private(set) var schedules = [AlertKind]()
    private(set) var cancels = [AlertKind]()

    init(allowed: Set<AlertKind> = Set(SystemAlarmPolicy.kinds)) {
        self.allowed = allowed
    }

    func canRing(_ kind: AlertKind) -> Bool { allowed.contains(kind) }

    func isRinging(_ kind: AlertKind) -> Bool { ringing.contains(kind) }

    func schedule(_ kind: AlertKind, at date: Date, title: String, soundFileName: String?, onFailure: (() -> Void)?) {
        if refuses {
            onFailure?()
            return
        }
        ringing.remove(kind)
        schedules.append(kind)
        planned[kind] = (date: date, soundFileName: soundFileName)
    }

    func cancel(_ kind: AlertKind) {
        ringing.remove(kind)
        cancels.append(kind)
        planned[kind] = nil
    }
}

/// Records notification changes without requiring simulator notification permission.
final class TestAlertNotificationCenter: AlertNotificationScheduling {
    private var requests = [String: UNNotificationRequest]()

    func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: (@Sendable (Error?) -> Void)?) {
        requests[request.identifier] = request
        completionHandler?(nil)
    }

    func add(_ request: UNNotificationRequest) async throws {
        requests[request.identifier] = request
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        Array(requests.values)
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        for identifier in identifiers { requests.removeValue(forKey: identifier) }
    }
}

@MainActor
private struct ExpiryCleanupScheduler: SensorExpiryNotificationScheduling {
    let center: TestAlertNotificationCenter

    func pendingRequests() async -> [UNNotificationRequest] {
        await center.pendingNotificationRequests()
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await center.add(request)
    }

    func remove(identifiers: [String], delivered: Bool) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }
}

// MARK: - Time-sensitive alarms and the reliability check

final class AlarmReliabilityTests: XCTestCase {
    private let importantKinds: Set<AlertKind> = [.verylow, .low, .veryhigh, .fastdrop, .predictedLow, .missedreading, .sensorTransmitterFailure]

    private func saveAndClearPolicy() {
        let saved = UserDefaults.standard.object(forKey: AlarmInterruptionPolicy.defaultsKey)
        addTeardownBlock {
            if let saved {
                UserDefaults.standard.set(saved, forKey: AlarmInterruptionPolicy.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AlarmInterruptionPolicy.defaultsKey)
            }
        }
        UserDefaults.standard.removeObject(forKey: AlarmInterruptionPolicy.defaultsKey)
    }

    private func item(_ id: AlarmReliabilityItemID, _ inputs: AlarmReliabilityInputs) -> AlarmReliabilityItem? {
        AlarmReliabilityEvaluator.items(inputs).first { $0.id == id }
    }

    // MARK: Policy

    func testPolicyIsImportantUntilChosenAndIgnoresAnUnknownStoredValue() {
        saveAndClearPolicy()
        XCTAssertEqual(AlarmInterruptionPolicy.current, .important)
        UserDefaults.standard.set(7, forKey: AlarmInterruptionPolicy.defaultsKey)
        XCTAssertEqual(AlarmInterruptionPolicy.current, .important)
        AlarmInterruptionPolicy.current = .all
        XCTAssertEqual(AlarmInterruptionPolicy.current, .all)
        AlarmInterruptionPolicy.current = .off
        XCTAssertEqual(AlarmInterruptionPolicy.current, .off)
    }

    func testImportantPolicyLetsOnlyDangerAndLostMonitoringThrough() {
        for kind in AlertKind.allCases {
            let expected: UNNotificationInterruptionLevel = importantKinds.contains(kind) ? .timeSensitive : .active
            XCTAssertEqual(kind.notificationInterruptionLevel(policy: .important), expected, "kind \(kind.rawValue)")
        }
    }

    func testOffPolicyKeepsEveryAlarmActiveAndAllPolicyMakesEveryAlarmTimeSensitive() {
        for kind in AlertKind.allCases {
            XCTAssertEqual(kind.notificationInterruptionLevel(policy: .off), .active, "kind \(kind.rawValue)")
            XCTAssertEqual(kind.notificationInterruptionLevel(policy: .all), .timeSensitive, "kind \(kind.rawValue)")
        }
    }

    // MARK: Evaluator

    func testNothingNeedsAttentionWhenEverythingIsOn() {
        let items = AlarmReliabilityEvaluator.items(AlarmReliabilityInputs())
        XCTAssertEqual(items.map(\.id), [.notifications, .alertStyle, .sound, .timeSensitive, .silentMode, .focus, .backgroundRefresh, .lowPowerMode, .urgentLow])
        let summary = AlarmReliabilityEvaluator.summary(of: items)
        XCTAssertEqual(summary, AlarmReliabilitySummary(critical: 0, warning: 0, info: 2))
        XCTAssertEqual(summary.attention, 0)
        XCTAssertEqual(items.first { $0.id == .focus }?.status, .info)
    }

    func testDeniedNotificationsAreCriticalAndHideTheSettingsThatDependOnThem() {
        var inputs = AlarmReliabilityInputs()
        inputs.authorization = .denied
        inputs.timeSensitive = .disabled
        let items = AlarmReliabilityEvaluator.items(inputs)
        XCTAssertEqual(items.map(\.id), [.notifications, .silentMode, .focus, .backgroundRefresh, .lowPowerMode, .urgentLow])
        XCTAssertEqual(items.first?.status, .critical)
        XCTAssertEqual(items.first?.action, .openNotificationSettings)
    }

    func testUnansweredNotificationQuestionOffersToAsk() {
        var inputs = AlarmReliabilityInputs()
        inputs.authorization = .notDetermined
        let found = item(.notifications, inputs)
        XCTAssertEqual(found?.status, .critical)
        XCTAssertEqual(found?.action, .requestNotificationPermission)
    }

    func testProvisionalNotificationsAreAWarning() {
        var inputs = AlarmReliabilityInputs()
        inputs.authorization = .provisional
        XCTAssertEqual(item(.notifications, inputs)?.status, .warning)
        XCTAssertNotNil(item(.sound, inputs))
    }

    func testBannerLockScreenAndSoundSettings() {
        var inputs = AlarmReliabilityInputs()
        inputs.alert = .disabled
        XCTAssertEqual(item(.alertStyle, inputs)?.status, .warning)
        inputs.alert = .enabled
        inputs.lockScreen = .disabled
        XCTAssertEqual(item(.alertStyle, inputs)?.status, .warning)
        inputs.lockScreen = .enabled
        XCTAssertEqual(item(.alertStyle, inputs)?.status, .ready)
        inputs.sound = .disabled
        XCTAssertEqual(item(.sound, inputs)?.status, .warning)
        XCTAssertEqual(item(.sound, inputs)?.action, .openNotificationSettings)
    }

    func testTimeSensitiveSettingStates() {
        var inputs = AlarmReliabilityInputs()
        inputs.interruptionPolicy = .important
        inputs.timeSensitive = .enabled
        XCTAssertEqual(item(.timeSensitive, inputs)?.status, .ready)
        inputs.timeSensitive = .disabled
        XCTAssertEqual(item(.timeSensitive, inputs)?.status, .critical)
        XCTAssertEqual(item(.timeSensitive, inputs)?.action, .openNotificationSettings)
        inputs.timeSensitive = .notSupported
        XCTAssertEqual(item(.timeSensitive, inputs)?.status, .warning)
        XCTAssertNil(item(.timeSensitive, inputs)?.action)
    }

    func testTimeSensitiveIsOnlyATipWhenThePriorityIsOff() {
        var inputs = AlarmReliabilityInputs()
        inputs.interruptionPolicy = .off
        for setting in [UNNotificationSetting.enabled, .disabled, .notSupported] {
            inputs.timeSensitive = setting
            XCTAssertEqual(item(.timeSensitive, inputs)?.status, .info)
        }
    }

    func testScheduledSummaryHoldsBackAlarmsThatAreNotTimeSensitive() {
        var inputs = AlarmReliabilityInputs()
        XCTAssertNil(item(.scheduledSummary, inputs))
        inputs.scheduledDelivery = .enabled
        inputs.interruptionPolicy = .important
        XCTAssertEqual(item(.scheduledSummary, inputs)?.status, .warning)
        inputs.interruptionPolicy = .off
        XCTAssertEqual(item(.scheduledSummary, inputs)?.status, .warning)
        inputs.interruptionPolicy = .all
        XCTAssertEqual(item(.scheduledSummary, inputs)?.status, .ready)
        inputs.timeSensitive = .disabled
        XCTAssertEqual(item(.scheduledSummary, inputs)?.status, .warning)
    }

    func testBluetoothFindingsOnlyForAPhoneThatReadsTheSensor() {
        var inputs = AlarmReliabilityInputs()
        inputs.bluetoothAuthorization = .denied
        inputs.bluetoothPoweredOff = true
        XCTAssertNil(item(.bluetoothPermission, inputs))
        XCTAssertNil(item(.bluetoothPower, inputs))

        inputs.usesBluetoothSensor = true
        XCTAssertEqual(item(.bluetoothPermission, inputs)?.status, .critical)
        XCTAssertEqual(item(.bluetoothPermission, inputs)?.action, .openAppSettings)
        XCTAssertNil(item(.bluetoothPower, inputs), "no power finding while the permission is refused")

        inputs.bluetoothAuthorization = .restricted
        XCTAssertEqual(item(.bluetoothPermission, inputs)?.status, .critical)
        XCTAssertNil(item(.bluetoothPermission, inputs)?.action)

        inputs.bluetoothAuthorization = .notDetermined
        XCTAssertEqual(item(.bluetoothPermission, inputs)?.status, .warning)

        inputs.bluetoothAuthorization = .allowedAlways
        XCTAssertEqual(item(.bluetoothPermission, inputs)?.status, .ready)
        XCTAssertEqual(item(.bluetoothPower, inputs)?.status, .critical)
        inputs.bluetoothPoweredOff = false
        XCTAssertEqual(item(.bluetoothPower, inputs)?.status, .ready)
    }

    func testBackgroundRefreshIsATipAndLowPowerModeAWarning() {
        var inputs = AlarmReliabilityInputs()
        XCTAssertEqual(item(.backgroundRefresh, inputs)?.status, .ready)
        inputs.backgroundRefresh = .denied
        XCTAssertEqual(item(.backgroundRefresh, inputs)?.status, .info)
        XCTAssertEqual(item(.backgroundRefresh, inputs)?.action, .openAppSettings)
        inputs.backgroundRefresh = .restricted
        XCTAssertEqual(item(.backgroundRefresh, inputs)?.status, .info)
        XCTAssertNil(item(.backgroundRefresh, inputs)?.action)

        XCTAssertEqual(item(.lowPowerMode, inputs)?.status, .ready)
        inputs.lowPowerMode = true
        XCTAssertEqual(item(.lowPowerMode, inputs)?.status, .warning)
    }

    func testSnoozeAllIsReportedOnlyWhileItHolds() {
        var inputs = AlarmReliabilityInputs()
        inputs.now = Date(timeIntervalSince1970: 1_800_000_000)
        inputs.snoozeAllUntil = inputs.now.addingTimeInterval(3600)
        XCTAssertEqual(item(.snoozeAll, inputs)?.status, .warning)
        inputs.snoozeAllUntil = inputs.now.addingTimeInterval(-1)
        XCTAssertNil(item(.snoozeAll, inputs))
        inputs.snoozeAllUntil = nil
        XCTAssertNil(item(.snoozeAll, inputs))
    }

    func testSeverityOrderKeepsTheOriginalOrderWithinAStatus() {
        var inputs = AlarmReliabilityInputs()
        inputs.sound = .disabled
        inputs.lowPowerMode = true
        inputs.timeSensitive = .disabled
        let sorted = AlarmReliabilityEvaluator.sortedBySeverity(AlarmReliabilityEvaluator.items(inputs))
        XCTAssertEqual(sorted.map(\.id), [.timeSensitive, .sound, .lowPowerMode, .silentMode, .focus, .notifications, .alertStyle, .backgroundRefresh, .urgentLow])
        let summary = AlarmReliabilityEvaluator.summary(of: sorted)
        XCTAssertEqual(summary, AlarmReliabilitySummary(critical: 1, warning: 2, info: 2))
        XCTAssertEqual(summary.attention, 3)
    }

    func testBeforeIOS26ThePersonLooksAtSilentMode() {
        var inputs = AlarmReliabilityInputs()
        XCTAssertEqual(item(.silentMode, inputs)?.status, .info)
        inputs.wantsSystemAlarms = true
        XCTAssertEqual(item(.silentMode, inputs)?.status, .info)
    }

    func testAnUrgentLowThatCannotSoundNeedsAttention() {
        var inputs = AlarmReliabilityInputs()
        inputs.now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(item(.urgentLow, inputs)?.status, .ready)
        XCTAssertNil(AlarmReliabilityEvaluator.testNote(inputs))

        // Comes before an earlier warning in the headline, also when it only is snoozed.
        inputs.lowPowerMode = true
        for state in [UrgentLowAlarmState.off, .typeOff, .snoozed(until: inputs.now.addingTimeInterval(600))] {
            inputs.urgentLow = state
            XCTAssertEqual(item(.urgentLow, inputs)?.status, .warning)
            XCTAssertEqual(AlarmReliabilityEvaluator.leadingItem(of: AlarmReliabilityEvaluator.items(inputs))?.id, .urgentLow)
            XCTAssertNotNil(AlarmReliabilityEvaluator.testNote(inputs))
        }

        // Not known before the alarms are loaded: nothing is claimed.
        inputs.urgentLow = nil
        XCTAssertNil(item(.urgentLow, inputs))
        XCTAssertNil(AlarmReliabilityEvaluator.testNote(inputs))
    }

    func testTheQuietWindowAndSnoozeAllAreNamedWhileTheyRun() {
        var inputs = AlarmReliabilityInputs()
        inputs.now = Date(timeIntervalSince1970: 1_800_000_000)
        inputs.quietWindowUntil = inputs.now.addingTimeInterval(60)
        XCTAssertEqual(item(.quietWindow, inputs)?.status, .warning)
        XCTAssertNil(AlarmReliabilityEvaluator.testNote(inputs), "the test itself is silent then, with its own message")
        inputs.quietWindowUntil = inputs.now
        XCTAssertNil(item(.quietWindow, inputs))
        inputs.snoozeAllUntil = inputs.now.addingTimeInterval(60)
        XCTAssertNotNil(AlarmReliabilityEvaluator.testNote(inputs))
    }

    func testSilentModeFindingFollowsTheChoiceAndThePermission() {
        var inputs = AlarmReliabilityInputs()
        inputs.systemAlarmAuthorization = .notDetermined
        XCTAssertEqual(item(.silentMode, inputs)?.status, .info)
        XCTAssertNil(item(.silentMode, inputs)?.action)

        inputs.wantsSystemAlarms = true
        XCTAssertEqual(item(.silentMode, inputs)?.status, .warning)
        XCTAssertEqual(item(.silentMode, inputs)?.action, .requestSystemAlarmPermission)
        inputs.systemAlarmAuthorization = .denied
        XCTAssertEqual(item(.silentMode, inputs)?.status, .critical)
        XCTAssertEqual(item(.silentMode, inputs)?.action, .openAppSettings)
        inputs.systemAlarmAuthorization = .authorized
        XCTAssertEqual(item(.silentMode, inputs)?.status, .ready)
    }

    // MARK: The way of an alarm

    private func states(_ inputs: AlarmReliabilityInputs) -> [AlarmPathState] {
        AlarmReliabilityEvaluator.path(of: AlarmReliabilityEvaluator.items(inputs)).map { $0.state }
    }

    func testTheWayIsClearExceptForFocusAndSilentModeWhichIOSDoesNotTell() {
        var inputs = AlarmReliabilityInputs()
        inputs.usesBluetoothSensor = true
        let path = AlarmReliabilityEvaluator.path(of: AlarmReliabilityEvaluator.items(inputs))
        XCTAssertEqual(path.map { $0.stage }, AlarmPathStage.allCases)
        XCTAssertEqual(path.map { $0.state }, [.clear, .clear, .clear, .unknown, .unknown])
        // Alarms that ring like a Clock alarm do not depend on the silent switch.
        inputs.systemAlarmAuthorization = .authorized
        inputs.wantsSystemAlarms = true
        XCTAssertEqual(states(inputs), [.clear, .clear, .clear, .unknown, .clear])
        XCTAssertNil(AlarmReliabilityEvaluator.leadingItem(of: AlarmReliabilityEvaluator.items(inputs)))
    }

    func testNothingIsReachedBehindABlockedPart() {
        var inputs = AlarmReliabilityInputs()
        inputs.authorization = .denied
        XCTAssertEqual(states(inputs), [.clear, .blocked, .unreached, .unreached])
    }

    func testAWarningDoesNotCutTheWay() {
        var inputs = AlarmReliabilityInputs()
        inputs.lowPowerMode = true
        inputs.sound = .disabled
        XCTAssertEqual(states(inputs), [.warning, .clear, .unknown, .warning])
    }

    func testTheHeadlineSpeaksOfABlockBeforeAnEarlierWarning() {
        var inputs = AlarmReliabilityInputs()
        inputs.lowPowerMode = true
        XCTAssertEqual(AlarmReliabilityEvaluator.leadingItem(of: AlarmReliabilityEvaluator.items(inputs))?.id, .lowPowerMode)
        inputs.timeSensitive = .disabled
        XCTAssertEqual(AlarmReliabilityEvaluator.leadingItem(of: AlarmReliabilityEvaluator.items(inputs))?.id, .timeSensitive)
    }

    func testOnlyFindingsThatNeedAttentionGetAShortStep() {
        var inputs = AlarmReliabilityInputs()
        XCTAssertTrue(AlarmReliabilityEvaluator.items(inputs).allSatisfy { AlarmReliabilityEvaluator.fix(for: $0) == nil })
        inputs.sound = .disabled
        XCTAssertNotNil(item(.sound, inputs).flatMap { AlarmReliabilityEvaluator.fix(for: $0) })
        // A build without the capability cannot be put right on the phone: the full explanation stays.
        inputs.timeSensitive = .notSupported
        XCTAssertNil(item(.timeSensitive, inputs).flatMap { AlarmReliabilityEvaluator.fix(for: $0) })
    }

    func testCacheKeepsTheLastSummary() {
        let cache = AlarmReliabilityCache()
        XCTAssertNil(cache.lastSummary)
        cache.lastSummary = AlarmReliabilitySummary(critical: 1, warning: 0, info: 2)
        XCTAssertEqual(cache.lastSummary?.attention, 1)
    }
}

// MARK: - Alarms that ring through Silent mode: the rules

/// Numbers from tools/system_alarm_reference.py.
final class SystemAlarmPolicyTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "SystemAlarmPolicyTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testOnlyUrgentLowAndMissedReadingsCanBeSwitchedOnAndBothStartOff() {
        XCTAssertEqual(SystemAlarmPolicy.kinds, [.verylow, .missedreading])
        for kind in AlertKind.allCases {
            XCTAssertFalse(SystemAlarmPolicy.isEnabled(kind, defaults: defaults), "kind \(kind.rawValue)")
            SystemAlarmPolicy.setEnabled(true, for: kind, defaults: defaults)
            XCTAssertEqual(SystemAlarmPolicy.isEnabled(kind, defaults: defaults), SystemAlarmPolicy.kinds.contains(kind), "kind \(kind.rawValue)")
        }
    }

    func testOnlyCafFilesAreAskedFor() {
        XCTAssertNil(SystemAlarmPolicy.soundFileName(nil))
        XCTAssertNil(SystemAlarmPolicy.soundFileName(""))
        XCTAssertNil(SystemAlarmPolicy.soundFileName("xdripalert.aif"))
        XCTAssertEqual(SystemAlarmPolicy.soundFileName("Alarm_Buzzer.caf"), "Alarm_Buzzer.caf")
    }

    func testAPlannedAlarmStaysOnlyWhenItIsWantedLessThanAMinuteLater() {
        let planned = Date(timeIntervalSince1970: 1_800_000_000)
        let expected: [(TimeInterval, Bool)] = [(-1, false), (0, true), (59, true), (60, false), (61, false)]
        for (difference, keeps) in expected {
            XCTAssertEqual(SystemAlarmPolicy.keepsPlannedAlarm(at: planned, wanted: planned.addingTimeInterval(difference)), keeps, "\(difference)")
        }
    }

    func testSnoozeAfterStop() {
        let expected: [(AlertKind, Int, Int)] = [
            (.verylow, 0, 15), (.verylow, 3, 3), (.verylow, 10, 10), (.verylow, 60, 15),
            (.missedreading, 0, 5), (.missedreading, 3, 5), (.missedreading, 10, 10), (.missedreading, 60, 60)
        ]
        for (kind, typeSnooze, minutes) in expected {
            XCTAssertEqual(SystemAlarmPolicy.snoozeMinutesAfterStop(kind: kind, alarmTypeSnoozeMinutes: typeSnooze), minutes, "kind \(kind.rawValue), \(typeSnooze)")
        }
    }

    func testStopsAreTakenOnceAndTheLatestOneCounts() {
        XCTAssertTrue(SystemAlarmStopLedger.takeAll(defaults: defaults).isEmpty)
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        SystemAlarmStopLedger.record(.missedreading, at: first, defaults: defaults)
        SystemAlarmStopLedger.record(.verylow, at: first, defaults: defaults)
        SystemAlarmStopLedger.record(.verylow, at: first.addingTimeInterval(30), defaults: defaults)

        let stops = SystemAlarmStopLedger.takeAll(defaults: defaults)

        XCTAssertEqual(stops.map { $0.kind }, [.verylow, .missedreading])
        XCTAssertEqual(stops.map { $0.date }, [first.addingTimeInterval(30), first])
        XCTAssertTrue(SystemAlarmStopLedger.takeAll(defaults: defaults).isEmpty)
    }
}
