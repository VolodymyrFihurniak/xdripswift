import CoreBluetooth
import UIKit
import XCTest
import UserNotifications
@testable import xdrip

final class MissedReadingSnoozeTests: XCTestCase {
    private var center: MissedReadingNotificationCenter!

    override func setUp() async throws {
        try await super.setUp()
        center = MissedReadingNotificationCenter()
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

    @MainActor private func makeManager(readingAge: TimeInterval) -> (CoreDataManager, AlertManager, BgReading) {
        // Keep these integration tests independent of the simulator app's saved alert settings.
        let keys = [UserDefaults.Key.isMaster.rawValue, UserDefaults.Key.snoozeAllAlertsUntilDate.rawValue]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        addTeardownBlock {
            for (key, value) in zip(keys, saved) {
                UserDefaults.standard.set(value, forKey: key)
            }
        }
        UserDefaults.standard.isMaster = true
        UserDefaults.standard.snoozeAllAlertsUntilDate = nil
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
        return (core, AlertManager(coreDataManager: core, soundPlayer: nil, notificationCenter: center), reading)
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
}

/// Records notification changes without requiring simulator notification permission.
private final class MissedReadingNotificationCenter: AlertNotificationScheduling {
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
    let center: MissedReadingNotificationCenter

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
        XCTAssertEqual(items.map(\.id), [.notifications, .alertStyle, .sound, .timeSensitive, .focus, .backgroundRefresh, .lowPowerMode])
        let summary = AlarmReliabilityEvaluator.summary(of: items)
        XCTAssertEqual(summary, AlarmReliabilitySummary(critical: 0, warning: 0, info: 1))
        XCTAssertEqual(summary.attention, 0)
        XCTAssertEqual(items.first { $0.id == .focus }?.status, .info)
    }

    func testDeniedNotificationsAreCriticalAndHideTheSettingsThatDependOnThem() {
        var inputs = AlarmReliabilityInputs()
        inputs.authorization = .denied
        inputs.timeSensitive = .disabled
        let items = AlarmReliabilityEvaluator.items(inputs)
        XCTAssertEqual(items.map(\.id), [.notifications, .focus, .backgroundRefresh, .lowPowerMode])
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
        XCTAssertEqual(sorted.map(\.id), [.timeSensitive, .sound, .lowPowerMode, .focus, .notifications, .alertStyle, .backgroundRefresh])
        let summary = AlarmReliabilityEvaluator.summary(of: sorted)
        XCTAssertEqual(summary, AlarmReliabilitySummary(critical: 1, warning: 2, info: 1))
        XCTAssertEqual(summary.attention, 3)
    }

    func testCacheKeepsTheLastSummary() {
        let cache = AlarmReliabilityCache()
        XCTAssertNil(cache.lastSummary)
        cache.lastSummary = AlarmReliabilitySummary(critical: 1, warning: 0, info: 2)
        XCTAssertEqual(cache.lastSummary?.attention, 1)
    }
}
