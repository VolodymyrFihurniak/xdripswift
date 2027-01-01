#if canImport(AlarmKit)
import ActivityKit
import AlarmKit
#endif
import AudioToolbox
import Foundation
import CoreData
import os
import UserNotifications
import SwiftUI
import UIKit

/// Notification operations used by alerts and their tests.
protocol AlertNotificationScheduling: AnyObject {
    func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: (@Sendable (Error?) -> Void)?)
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: AlertNotificationScheduling {}

/// The system alarms behind the alarms that ring through Silent mode (see `SystemAlarmPolicy`) and their tests.
protocol SystemAlarmScheduling: AnyObject {
    /// Switched on by the person and allowed by iOS.
    func canRing(_ kind: AlertKind) -> Bool
    /// The system alarm of this kind is ringing now.
    func isRinging(_ kind: AlertKind) -> Bool
    /// Plans the system alarm of this kind, replacing the one planned before. `onFailure` runs when iOS refuses it.
    func schedule(_ kind: AlertKind, at date: Date, title: String, soundFileName: String?, onFailure: (() -> Void)?)
    /// Silences and removes the system alarm of this kind.
    func cancel(_ kind: AlertKind)
    /// An alarm a moment ahead that stands for no planned alarm, so that its Stop snoozes nothing.
    func scheduleTest(after seconds: TimeInterval, title: String, soundFileName: String?)
}

extension SystemAlarmScheduling {
    func scheduleTest(after seconds: TimeInterval, title: String, soundFileName: String?) {}
}

/// What happens to a requested test alarm.
enum AlarmTestOutcome: Equatable {
    case raised
    /// The quiet window holds back sound and vibration now, as it would for a real alarm.
    case quietWindow
    /// A real alarm is sounding, so nothing is tested.
    case alarmSounding
}

/// "Test alarm" on an alarm's schedule screen and on the reliability check.
struct AlarmTestRequest {
    let kind: AlertKind
    /// Nil for the alarm type this alarm has now.
    let alertType: AlertType?
    /// Seconds before the alarm is raised, so that the phone can be locked first.
    let delay: TimeInterval
    /// Called at once, on the main thread, with what happens.
    let completion: (AlarmTestOutcome) -> Void
}

extension Notification.Name {
    static let testAlarmRequested = Notification.Name("testAlarmRequested")
}

/// has a function to check if an alert needs to be raised, and also raised the alert notification if needed.
///
/// has all the logic but should be not or almost not aware of the kind of alerts that exists. The logic that is different per type of alert is defined in type AlertKind.
public class AlertManager: NSObject {
    // MARK: - private properties
  
    /// snoozeActionIdentifier for alert notification
    private let snoozeActionIdentifier = "snoozeActionIdentifier"
    
    /// snoozeCategoryIdentifier for alert notification
    private let snoozeCategoryIdentifier = "snoozeCategoryIdentifier"

    /// Keeps Snooze and dismissal handling without invoking the chart content extension.
    private let textOnlySnoozeCategoryIdentifier = "textOnlySnoozeCategoryIdentifier"

    /// Category used when an alert has no Snooze button but dismissal still needs to be observed.
    private let dismissCategoryIdentifier = "dismissCategoryIdentifier"
    
    /// for logging
    private var log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryAlertManager)
    
    /// BgReadings instance
    private let bgReadingsAccessor: BgReadingsAccessor
    
    /// Calibrations instance
    private let calibrationsAccessor: CalibrationsAccessor
    
    /// Sensors instance
    private let sensorsAccessor: SensorsAccessor

    /// Provides the active saved Dexcom device's hardware start date. Battery-alert settling must
    /// remain tied to that exact device rather than the global cached battery value alone.
    private let blePeripheralAccessor: BLEPeripheralAccessor
    
    /// for getting alertTypes from coredata
    private var alertTypesAccessor: AlertTypesAccessor
    
    /// for getting alertEntries from coredata
    private var alertEntriesAccessor: AlertEntriesAccessor
    
    /// playSound instance
    private var soundPlayer: SoundPlayer?

    static let playbackCycleKey = "alarmPlaybackCycle"
    /// `userInfo` key of the extra text the alarm screen shows under the title.
    static let alarmDetailKey = "alarmDetail"

    private struct AlarmPlayback {
        let kind: AlertKind
        let cycleID: String
        let alertType: AlertType
        let entry: AlertEntry?
        let repeats: Bool
        /// A test never protects itself from a real alarm.
        var isTest = false
    }

    private var activeAlarm: AlarmPlayback?
    private var alarmConfigurationObserver: NSObjectProtocol?

    var protectedAlarmNotificationIdentifier: String? {
        guard let activeAlarm, activeAlarm.repeats, !activeAlarm.isTest else { return nil }
        return activeAlarm.kind.notificationIdentifier()
    }

    /// snooze parameters
    private var snoozeParameters = [SnoozeParameters]()
    
    /// helper array with all alert notification identifiers
    private var alertNotificationIdentifers = [String]()
    
    /// permanent reference to notificationcenter
    private let uNUserNotificationCenter: AlertNotificationScheduling

    /// System alarms for the alarms that ring through Silent mode
    private let systemAlarms: SystemAlarmScheduling
    /// Reads fired alarms aloud
    private let alarmSpeaker: AlarmSpeaking
    private var systemAlarmStopObserver: NSObjectProtocol?
    private var testAlarmObserver: NSObjectProtocol?
    /// Keeps the app running while a delayed test waits.
    private var testAlarmTask = UIBackgroundTaskIdentifier.invalid

    /// Last immediate Not Looping notification created during this app run.
    /// This throttles repeats without marking the alert as user-snoozed.
    private var notLoopingLastNotificationDate: Date?
    
    // coredataManager instance
    private var coreDataManager: CoreDataManager
    
    /// constant for key in ApplicationManager.shared.addClosureToRunWhenAppWillEnterForeground - for closure that will stop playing sound
    private let applicationManagerKeyStopPlayingSound = "AlertManager-stopplayingsound"
    
    // MARK: - initializer
    
    init(coreDataManager: CoreDataManager, soundPlayer: SoundPlayer?, notificationCenter: AlertNotificationScheduling = UNUserNotificationCenter.current(), systemAlarms: SystemAlarmScheduling = AlarmKitCenter.shared,
         alarmSpeaker: AlarmSpeaking = AlarmSpeaker.shared) {
        // initialize properties
        self.bgReadingsAccessor = BgReadingsAccessor(coreDataManager: coreDataManager)
        self.alertTypesAccessor = AlertTypesAccessor(coreDataManager: coreDataManager)
        self.alertEntriesAccessor = AlertEntriesAccessor(coreDataManager: coreDataManager)
        self.calibrationsAccessor = CalibrationsAccessor(coreDataManager: coreDataManager)
        self.sensorsAccessor = SensorsAccessor(coreDataManager: coreDataManager)
        self.blePeripheralAccessor = BLEPeripheralAccessor(coreDataManager: coreDataManager)
        self.soundPlayer = soundPlayer
        self.uNUserNotificationCenter = notificationCenter
        self.systemAlarms = systemAlarms
        self.alarmSpeaker = alarmSpeaker
        self.coreDataManager = coreDataManager
        
        // call super.init
        super.init()
        
        // initialize snoozeparameters
        self.snoozeParameters = SnoozeParametersAccessor(coreDataManager: coreDataManager).getSnoozeParameters()
        
        //  initialize array of alertNotifications
        initAlertNotificationIdentiferArray()
        
        // need to set the alert notification categories, get the existing categories first, call setAlertNotificationCategories in competionhandler
        UNUserNotificationCenter.current().getNotificationCategories(completionHandler: setAlertNotificationCategories(_:))
        
        // Opening the app acknowledges any sound still playing.
        ApplicationManager.shared.addClosureToRunWhenAppWillEnterForeground(key: applicationManagerKeyStopPlayingSound, closure: { [weak self] in
            self?.stopAlarmSound()
            self?.applySystemAlarmStops()
            SystemAlarmPolicy.kinds.forEach { self?.answerRingingSystemAlarm($0) }
            // Alarm escalation: someone opened the app, so no alarm is waiting for an answer. The place of the phone
            // is looked up now, while the app is open, for a message that has to be sent later in the background.
            AlarmEscalationStore.shared.acknowledge(kinds: nil)
            let escalation = AlarmEscalationStore.shared.settings
            if escalation.enabled, escalation.includeLocation {
                Task { @MainActor in AlarmEscalationLocator.shared.refresh() }
            }
        })

        // Saved settings can disable a repeating alarm between reading checks.
        alarmConfigurationObserver = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextDidSave, object: coreDataManager.mainManagedObjectContext, queue: .main) { [weak self] notification in
            guard let self, let active = self.activeAlarm, active.repeats else { return }
            let changed = [NSUpdatedObjectsKey, NSDeletedObjectsKey].flatMap {
                (notification.userInfo?[$0] as? Set<NSManagedObject>) ?? []
            }
            if changed.contains(where: { $0 === active.alertType || $0 === active.entry }) {
                self.validateRepeatingAlarm()
            }
        }
        
        // add observer for changes in UserDefaults
        addObservers()

        // Stop was tapped on a system alarm, maybe while the app was not running.
        systemAlarmStopObserver = NotificationCenter.default.addObserver(forName: .systemAlarmStopped, object: nil, queue: .main) { [weak self] _ in
            self?.applySystemAlarmStops()
        }
        applySystemAlarmStops()

        // "Test alarm" was tapped on an alarm's schedule screen.
        testAlarmObserver = NotificationCenter.default.addObserver(forName: .testAlarmRequested, object: nil, queue: .main) { [weak self] notification in
            guard let self, let request = notification.object as? AlarmTestRequest else { return }
            request.completion(self.handle(request))
        }
    }
    
    // MARK: - public functions
    
    /// check all alerts and fire if needed
    /// - parameters:
    ///     - maxAgeOfLastBgReadingInSeconds : for master mode max 1 minute should be ok, but for follower mode it could be interesting to take a higher value
    /// - returns:
    ///     - if true then an immediate notification is created (immediate being not a future planned, like missed reading), which contains the bg reading in the text - so there's no need to create an additional notificationwith the text in it
    public func checkAlerts(maxAgeOfLastBgReadingInSeconds: Double) -> Bool {
        applySystemAlarmStops()
        // Keep the repeating alarm available for snoozing from its notification.
        validateRepeatingAlarm()
        let delayedSoundIdentifiers = AlertKind.allCases.map { AlarmVibrateFirstPolicy.delayedSoundIdentifier(for: $0) }
        let testIdentifiers = AlertKind.allCases.flatMap { [AlarmTestPolicy.identifier(for: $0), AlarmTestPolicy.delayedSoundIdentifier(for: $0)] }
        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: alertNotificationIdentifers.filter { $0 != protectedAlarmNotificationIdentifier } + delayedSoundIdentifiers + testIdentifiers)
        
        // Do not return early for Snooze All. Each enabled alert must still evaluate its condition so
        // the consumer log can explain that a real alarm condition was suppressed by the snooze.
        if let snoozeAllAlertsUntilDate = UserDefaults.standard.snoozeAllAlertsUntilDate, snoozeAllAlertsUntilDate > Date() {
            // Snooze All still cancels pending alerts, even when the latest reading is stale.
            removePendingAlertsPreservingPlayback()
            cancelSystemAlarms()
            trace("in checkAlerts, skipping as Snooze All is enabled for the next %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, snoozeAllAlertsUntilDate.daysAndHoursRemaining())
        }
        
        /// this is the return value
        var immediateNotificationCreated = false
        
        // get last bgreading, ignore sensor, because it must also work for follower mode
        let latestBgReadings = bgReadingsAccessor.get2LatestBgReadings(minimumTimeIntervalInMinutes: 4.0)
        
        // get latest calibration
        var lastCalibration: Calibration?
        if let latestSensor = sensorsAccessor.fetchActiveSensor() {
            lastCalibration = calibrationsAccessor.lastCalibrationForActiveSensor(withActivesensor: latestSensor)
        }
        
        // get transmitterBatteryInfo
        let transmitterBatteryInfo = UserDefaults.standard.transmitterBatteryInfo
        
        // all alerts will only be created if there's a reading, less than maxAgeOfLastBgReadingInSeconds seconds old
        if latestBgReadings.count > 0 {
            let lastBgReading = latestBgReadings[0]

            if abs(lastBgReading.timeStamp.timeIntervalSinceNow) < maxAgeOfLastBgReadingInSeconds {
                // Only clear pending alerts when we can rebuild them from a fresh reading.
                // Otherwise a stale reading would cancel the planned missed reading alert, including its snooze.
                removePendingAlertsPreservingPlayback()

                // reading is maxAgeOfLastBgReadingInSeconds seconds old, let's check the alerts
                // need to call checkAlert
                
                // if latestBgReadings[1] exists then assign it to lastButOneBgReading
                var lastButOneBgReading: BgReading?
                if latestBgReadings.count > 1 {
                    lastButOneBgReading = latestBgReadings[1]
                }

                notifySignalRestoredIfNeeded(newest: lastBgReading.timeStamp, previous: lastButOneBgReading?.timeStamp)

                // alerts are checked in order of importance - there should be only one alert raised, except missed reading alert which will always be checked.
                
                // create helper to check and fire alerts
                // The experimental forecast is only built when a predicted alert can use it.
                let forecasts = predictedAlertForecasts()
                let checkAlertAndFireHelper = { (_ alertKind: AlertKind) -> Bool in
                    self.checkAlertAndFire(alertKind: alertKind, lastBgReading: lastBgReading, lastButOneBgReading: lastButOneBgReading,
                                           lastCalibration: lastCalibration, transmitterBatteryInfo: transmitterBatteryInfo,
                                           forecast: alertKind == .predictedHigh ? forecasts.high : forecasts.low)
                }
                
                // Specify the order in which alerts should be checked and group those with related snoozes.
                // A current low or high wins over a predicted one; the prediction warns before that.
                // Persistent High is its own group with its own snooze: a snoozed High must not hold it back.
                var alertGroupsByPreference: [[AlertKind]] = [[.fastdrop], [.verylow, .low], [.predictedLow], [.fastrise], [.veryhigh, .high], [.persistentHigh], [.predictedHigh], [.calibration]]

                // Select exactly one persisted battery configuration from the received payload.
                // The firing path therefore reads the G7 value from the G7 AlertEntry, the G5 value
                // from the G5 AlertEntry, and a percentage only from the generic AlertEntry. Do not
                // use the configured transmitter type here: a device change can temporarily leave
                // that selection and the last received battery packet out of sync.
                if let batteryAlertKind = AlertKind.batteryAlertKind(for: transmitterBatteryInfo) {
                    alertGroupsByPreference.append([batteryAlertKind])
                }

                alertGroupsByPreference.append([.phonebatterylow])
                
                // only raise first alert group that's been tripped
                // check the result to see if it's an alert kind that creates an immediate notification that contains the reading value
                if let result = alertGroupsByPreference.first(where: { (alertGroup: [AlertKind]) -> Bool in
                    checkAlertGroupAndFire(alertGroup, checkAlertAndFireHelper)
                }) {
                    // in this check were assuming that if there's one alertKind in a group that creates an immediate notification, then also the other(s) do(es)
                    for alertKind in result {
                        if alertKind.createsImmediateNotificationWithBGReading() {
                            immediateNotificationCreated = true
                        }
                    }
                }
                    
                // the missed reading alert will be a future planned alert
                if !checkAlertAndFireHelper(.missedreading) {
                    systemAlarms.cancel(.missedreading)
                }

                // Alarm escalation: sends the message of an alarm that has gone unanswered for too long
                evaluateAlarmEscalation(latestValueMgDl: lastBgReading.finalValue)
                
            } else {
                trace("in checkAlerts, latestBgReadings is older than %{public}@ seconds", log: log, category: ConstantsLog.categoryAlertManager, type: .info, maxAgeOfLastBgReadingInSeconds.description)
            }
        } else {
            trace("in checkAlerts, latestBgReadings.count == 0", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
        }
        
        return immediateNotificationCreated
    }

    /// Alarm escalation (xDrip+ Emergency Assist): closes the alarms that glucose has clearly left or that are off,
    /// then lets `AlarmEscalationManager` send the message that is due. Nothing happens while the feature is off.
    private func evaluateAlarmEscalation(latestValueMgDl: Double) {
        let escalation = AlarmEscalationStore.shared
        guard escalation.settings.enabled else { return }
        var thresholds = [Int: Double]()
        for kind in AlarmEscalationGroup.kinds {
            let (entry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: kind, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
            // The limit that raised the alarm: vehicle mode lifts the low-side limits while driving, and an episode
            // that is judged against the unraised value would be closed at once (a 70 alarm that fires at 88).
            if !entry.isDisabled, entry.alertType.enabled {
                thresholds[kind.rawValue] = VehicleMode.lowAlarmValueMgDl(for: kind, entryValue: Double(entry.value))
            }
        }
        escalation.reconcile(valueMgDl: latestValueMgDl, thresholds: thresholds)
        Task { @MainActor in AlarmEscalationManager.shared.evaluate() }
    }

    /// Raises the only sensor-health event that belongs in the alarm system.
    ///
    /// A transmitter-reported terminal sensor or transmitter failure needs the user's normal Alerts
    /// screen controls and assigned Alert Type. Calculated noise, flatline and temporary transmitter
    /// issues do not enter this class. They remain sensor-health episodes presented by Home.
    ///
    /// This method creates one notification and applies the configured sound and vibration. It does
    /// not create an alarm cycle, repeat schedule, snooze action or Snooze All state.
    func raiseOneOffSensorFailureAlarm(_ issue: SensorHealthIssue) {
        let alertKind = AlertKind.sensorTransmitterFailure
        let (alertEntry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(
            forAlertKind: alertKind,
            forWhen: Date(),
            alertTypesAccessor: alertTypesAccessor
        )

        guard !alertEntry.isDisabled, alertEntry.alertType.enabled else {
            trace(
                "sensor/transmitter failure alarm is disabled",
                log: log,
                category: ConstantsLog.categoryAlertManager,
                type: .info,
                // The sensor-health episode is logged separately with its precise transmitter
                // reason. This second row explains why no configured alarm was delivered.
                troubleshooting: .standard(.alert(
                    kindRawValue: alertKind.rawValue,
                    activity: .disabled
                ))
            )
            return
        }

        let content = UNMutableNotificationContent()
        content.title = issue.title
        content.body = issue.guidance
        content.interruptionLevel = AlertKind.sensorTransmitterFailure.notificationInterruptionLevel()
        content.threadIdentifier = "sensorHealth"
        content.userInfo = [
            SensorHealthIssueManager.notificationIsTerminalUserInfoKey: true
        ]

        applyImmediatePresentation(from: alertEntry.alertType, to: content)

        let request = UNNotificationRequest(
            identifier: SensorHealthIssueManager.notificationIdentifierPrefix + issue.id,
            content: content,
            trigger: nil
        )

        uNUserNotificationCenter.add(request) { [weak self] error in
            guard let error else {
                if let self {
                    trace(
                        "raised one-off sensor failure alarm",
                        log: self.log,
                        category: ConstantsLog.categoryAlertManager,
                        type: .info,
                        troubleshooting: .standard(.alert(kindRawValue: AlertKind.sensorTransmitterFailure.rawValue, activity: .raised))
                    )
                }
                return
            }

            guard let self else { return }
            trace(
                "unable to raise one-off sensor failure alarm: %{public}@",
                log: self.log,
                category: ConstantsLog.categoryAlertManager,
                type: .error,
                error.localizedDescription
            )
        }

        if alertEntry.alertType.vibrate {
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
    }

    /// Stops and clears a one-off terminal failure alarm when its notification is opened.
    ///
    /// This performs the same immediate sound cleanup as a conventional alarm response without
    /// creating a snooze picker. Removing both notification states also prevents a delivered or
    /// not-yet-delivered copy from remaining after the app opens.
    func clearOneOffSensorFailureAlarm(notificationIdentifier: String) {
        stopAlarmSound(alertKind: .sensorTransmitterFailure)
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: [notificationIdentifier])
        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: [notificationIdentifier])
    }

    /// Applies sound behavior from an Alert Type without adding a snooze notification category.
    /// Terminal failures are episode-deduplicated and never repeat or join Snooze All.
    private func applyImmediatePresentation(from alertType: AlertType, to content: UNMutableNotificationContent) {
        presentImmediateSound(alertKind: .sensorTransmitterFailure, alertType: alertType, entry: nil, soundFileName: resolvedSoundFileName(for: alertType), content: content)
    }

    /// Resolves the user-facing Alarm Type sound name to its sound file: a built-in one or one imported from a file.
    /// Nil means the default iOS sound and an empty string means no sound.
    func resolvedSoundFileName(for alertType: AlertType) -> String? {
        guard let configuredName = alertType.soundname else { return nil }
        guard !configuredName.isEmpty else { return "" }
        return AlarmSoundFiles.fileName(forSoundName: configuredName)
    }

    /// Check the OS-AID loop-cycle alarm using the latest Nightscout device-status snapshot.
    /// The alarm is only allowed to fire when device-status data itself is fresh.
    func checkNotLoopingAlert(deviceStatus: NotLoopingDeviceStatus?) -> Bool {
        let deviceStatus = deviceStatus?.sanitizingFutureDates()

        guard UserDefaults.standard.dataFlowPolicy.showsAIDData,
              let deviceStatus
        else {
            trace("in checkNotLoopingAlert, skipping because OS-AID status import is disabled or device status is unavailable", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
            clearNotLoopingNotifications()
            resetNotLoopingNotificationThrottle()
            return false
        }

        if let snoozeAllAlertsUntilDate = UserDefaults.standard.snoozeAllAlertsUntilDate, snoozeAllAlertsUntilDate > Date() {
            trace("in checkNotLoopingAlert, skipping because Snooze All is enabled for the next %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, snoozeAllAlertsUntilDate.daysAndHoursRemaining())
            clearNotLoopingNotifications()
            return false
        }

        let (currentAlertEntry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: .notlooping, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
        let alertValue = Int(currentAlertEntry.value)
        let threshold = TimeInterval(Double(alertValue) * 60.0)

        trace("in checkNotLoopingAlert, threshold = %{public}@ minutes, last device status check = %{public}@, last loop date = %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertValue.description, deviceStatus.lastCheckedDate.description, deviceStatus.lastLoopDate.description)

        guard !currentAlertEntry.isDisabled,
              currentAlertEntry.alertType.enabled,
              deviceStatus.lastCheckedDate > Date().addingTimeInterval(-threshold),
              deviceStatus.createdAt > Date().addingTimeInterval(-threshold)
        else {
            trace("in checkNotLoopingAlert, skipping because alert is disabled, alert type is disabled, or the downloaded device status is stale", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
            clearNotLoopingNotifications()
            resetNotLoopingNotificationThrottle()
            return false
        }

        let loopIsStale = deviceStatus.lastLoopDate == .distantPast || Date().timeIntervalSince(deviceStatus.lastLoopDate) >= threshold
        guard loopIsStale else {
            trace("in checkNotLoopingAlert, skipping because the latest loop date is still inside the threshold", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
            clearNotLoopingNotifications()
            resetNotLoopingNotificationThrottle()
            return false
        }

        guard notLoopingNotificationThrottleHasExpired() else {
            trace("in checkNotLoopingAlert, skipping because the in-memory repeat throttle has not expired", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
            return false
        }

        clearNotLoopingNotifications()
        let notificationCreated = checkAlertAndFire(alertKind: .notlooping, lastBgReading: nil, lastButOneBgReading: nil, lastCalibration: nil, transmitterBatteryInfo: nil, deviceStatus: deviceStatus)
        if notificationCreated {
            notLoopingLastNotificationDate = Date()
        } else {
            trace("in checkNotLoopingAlert, shared alert path did not create a notification", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
        }

        return notificationCreated
    }
    
    /// Function to be called that receives the notification actions. Will handle the response. - called when user clicks a notification
    ///
    /// this function looks very similar to the function with the same name defined in  UNUserNotificationCenterDelegate, difference is that it returns an optional instance of PickerViewData. This will have the snooze data, ie title, actionHandler, cancelHandler, list of values, etc.  Goal is not to have UI related stuff in AlertManager class. it's the caller that needs to decide how to present the data
    /// - returns:
    ///     - PickerViewData : contains data that user needs to pick from, nil means nothing to pick from
    public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) -> PickerViewData? {
        // A test is silenced and, when tapped, shown; it snoozes nothing.
        if let kind = AlarmTestPolicy.kind(of: response.notification.request.identifier) {
            stopTestAlarm(kind: kind)
            guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return nil }
            return createPickerViewData(forAlertKind: kind, content: response.notification.request.content, actionHandler: nil, cancelHandler: nil, isTest: true)
        }

        // declare returnValue
        var returnValue: PickerViewData?
        
        // loop through alertKinds to find matching notificationIdentifier
        loop: for alertKind in AlertKind.allCases {
            if AlarmVibrateFirstPolicy.isNotification(response.notification.request.identifier, of: alertKind) {
                // user clicked an alert notification, time to stop playing if play
                stopAlarmSound(alertKind: alertKind, content: response.notification.request.content)
                answerRingingSystemAlarm(alertKind)
                
                switch response.actionIdentifier {
                case snoozeActionIdentifier:

                    // get the appicable alertEntry so we can find the alertType and default snooze value
                    let (currentAlertEntry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: alertKind, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
                    
                    trace("in userNotificationCenter, received actionIdentifier : snoozeActionIdentifier, snoozing alert %{public}@ for %{public}@ minutes (3)", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging(), Int(currentAlertEntry.alertType.snoozeperiod).description)
                    
                    snooze(alertKind: alertKind, snoozePeriodInMinutes: Int(currentAlertEntry.alertType.snoozeperiod), response: response)
                    
                    // save changes in coredata
                    coreDataManager.saveChanges()
                    
                case UNNotificationDefaultActionIdentifier:
                    
                    trace("in userNotificationCenter, received actionIdentifier : UNNotificationDefaultActionIdentifier (user clicked the notification which opens the app, but not the snooze action in this notification)", log: log, category: ConstantsLog.categoryAlertManager, type: .info)

                    // Alarm escalation: tapping the notification answers the alarm
                    AlarmEscalationStore.shared.acknowledge(alertKind: alertKind)

                    // create pickerViewData for the alertKind for which alert went off, and return it to the caller who in turn needs to allow the user to select a snoozeperiod
                    returnValue = createPickerViewData(forAlertKind: alertKind, content: response.notification.request.content, actionHandler: nil, cancelHandler: nil)

                case UNNotificationDismissActionIdentifier:
                    trace(
                        "in userNotificationCenter, received actionIdentifier : UNNotificationDismissActionIdentifier for alert %{public}@",
                        log: log,
                        category: ConstantsLog.categoryAlertManager,
                        type: .info,
                        troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: .notificationDismissed)),
                        alertKind.descriptionForLogging()
                    )
                    
                    // user is swiping away the notification without opening the app, and not choosing the snooze option even if there would be an option to snooze
                    // if it's a reading alert (low, high, ...) then it will go off again in 5 minutes
                    // if it's a missed reading alert, let's replan it in 5 minutes
                    if alertKind == .missedreading {
                        snooze(alertKind: .missedreading, snoozePeriodInMinutes: 5, response: response)
                        // save changes in coredata
                        coreDataManager.saveChanges()
                    }

                default:
                    
                    trace("in userNotificationCenter, received actionIdentifier %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, response.actionIdentifier)
                }
                
                break loop
            }
        }
        
        return returnValue
    }
    
    /// get the snoozeParameter for the alertKind
    public func getSnoozeParameters(alertKind: AlertKind) -> SnoozeParameters {
        return snoozeParameters[alertKind.rawValue]
    }
    
    /// The entry of the alarm's schedule that applies now.
    func currentAlertEntry(forAlertKind alertKind: AlertKind) -> AlertEntry {
        alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: alertKind, forWhen: Date(), alertTypesAccessor: alertTypesAccessor).currentAlertEntry
    }

    /// The glucose limit that an alarm uses now, nil while the alarm is off at this time of day.
    func currentLimitMgDl(of alertKind: AlertKind) -> Double? {
        let entry = currentAlertEntry(forAlertKind: alertKind)
        return entry.isDisabled || !entry.alertType.enabled ? nil : Double(entry.value)
    }

    /// The alarms that are on and snoozed one by one, the most important first, with the end of each snooze.
    /// "Snooze all" is not in it.
    func snoozedAlarms(now: Date = Date()) -> [(kind: AlertKind, until: Date)] {
        enabledAlertKinds().compactMap { alertKind in
            let snooze = getSnoozeParameters(alertKind: alertKind).getSnoozeValue()
            guard snooze.isSnoozed, let seconds = snooze.remainingSeconds else { return nil }
            return (alertKind, now.addingTimeInterval(TimeInterval(seconds)))
        }
    }

    /// The alarms of a low, a high or missing readings that are switched off in Settings, in the order of the snooze screen.
    func offAlertKinds() -> [AlertKind] {
        let named: Set<AlertKind> = [.verylow, .low, .high, .veryhigh, .missedreading]
        let enabled = enabledAlertKinds()
        return AlertKind.settingsAlertKinds(hasActiveSensor: sensorsAccessor.fetchActiveSensor() != nil)
            .filter { named.contains($0) && !enabled.contains($0) }
    }

    /// Whether a real urgent low could sound now. "Snooze all" and the quiet window hold every alarm and are not in it.
    func urgentLowState(now: Date = Date()) -> UrgentLowAlarmState {
        let entry = currentAlertEntry(forAlertKind: .verylow)
        if entry.isDisabled { return .off }
        if !entry.alertType.enabled { return .typeOff }
        let snooze = getSnoozeParameters(alertKind: .verylow).getSnoozeValue()
        guard snooze.isSnoozed, let seconds = snooze.remainingSeconds else { return .works }
        return .snoozed(until: now.addingTimeInterval(TimeInterval(seconds)))
    }

    /// Ends everything that keeps alarms silent for a time: "Snooze all", the snooze of each alarm and the quiet window.
    func turnAllAlarmsOn() {
        UserDefaults.standard.snoozeAllAlertsFromDate = nil
        UserDefaults.standard.snoozeAllAlertsUntilDate = nil
        for alertKind in AlertKind.allCases where getSnoozeParameters(alertKind: alertKind).getSnoozeValue().isSnoozed {
            unSnooze(alertKind: alertKind)
        }
        if ExperimentalQuietWindow.until() != nil {
            ExperimentalQuietWindow.end()
            QuietWindowNotice.ended()
        }
    }

    /// check if any alerts are currently snoozed and return the correct status
    public func snoozeStatus() -> AlertSnoozeStatus {
        // set the default value to inactive. We'll then only override it as necessary
        var snoozeStatus: AlertSnoozeStatus = .inactive
        
        if let snoozeAllAlertsUntilDate = UserDefaults.standard.snoozeAllAlertsUntilDate, snoozeAllAlertsUntilDate > Date() {
            return .allSnoozed
        }
        
        // loop through the alertKinds so that we can define if an urgent alert is snoozed, if just a non-urgent one, or none at all.
        // this is used to update the root view controller snooze icon
        for alertKind in AlertKind.allCases {
            switch alertKind.alertUrgencyType() {
            case .urgent:
                if snoozeParameters[alertKind.rawValue].getSnoozeValue().isSnoozed {
                    snoozeStatus = .urgent
                }
            default:
                // only overwrite with non-urgent if urgent hasn't already been assigned
                if snoozeStatus != .urgent && snoozeParameters[alertKind.rawValue].getSnoozeValue().isSnoozed {
                    snoozeStatus = .notUrgent
                }
            }
        }
        
        return snoozeStatus
    }

    /// Function to be called that receives the notification actions. Will handle the response. completionHandler will not necessarily be called. Only if the identifier (response.notification.request.identifier) is one of the alert notification identifers, then it will handle the response and also call completionhandler.
    /// called when notification created while app is in foreground
    ///
    /// this function looks very similar to the UNUserNotificationCenterDelegate function, difference is that it returns an optional instance of PickerViewData. This will have the snooze data, ie title, actionHandler, cancelHandler, list of values, etc.  Goal is not to have UI related stuff in AlertManager class. it's the caller that needs to decide how to present the data
    /// - returns:
    ///     - PickerViewData : contains data that user needs to pick from, nil means nothing to pick from
    public func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) -> PickerViewData? {
        let identifier = notification.request.identifier
        if let kind = AlarmTestPolicy.kind(of: identifier) {
            // The app is open: a test is still heard, so the sound of its notification plays.
            completionHandler(notification.request.content.sound == nil ? [] : [.sound])
            guard identifier == AlarmTestPolicy.identifier(for: kind) else { return nil }
            return createPickerViewData(forAlertKind: kind, content: notification.request.content, actionHandler: nil, cancelHandler: nil, isTest: true)
        }

        // declare returnValue
        var returnValue: PickerViewData?
        
        /// check if it's for one of the alert notification
        loop: for alertKind in AlertKind.allCases {
            if notification.request.identifier == AlarmVibrateFirstPolicy.delayedSoundIdentifier(for: alertKind) {
                // The alarm is already shown, and in the foreground notifications are silent.
                completionHandler([])
                break loop
            }
            if alertKind.notificationIdentifier() == notification.request.identifier {
                // it is possible to play the sound, show the content and/or set the badge counter as explained here https://developer.apple.com/documentation/usernotifications/unnotificationpresentationoptions
                // none of them seems useful here
                completionHandler([])
                
                // create pickerViewData for the alertKind for which alert went off, and return it to the caller who in turn needs to allow the user to select a snoozeperiod
                returnValue = createPickerViewData(forAlertKind: alertKind, content: notification.request.content, actionHandler: nil, cancelHandler: nil)
            }
        }
        return returnValue
    }
    
    /// to unSnooze an already snoozed alert
    public func unSnooze(alertKind: AlertKind) {
        // unsnooze
        getSnoozeParameters(alertKind: alertKind).unSnooze()
        
        // save changes in coredata
        coreDataManager.saveChanges()

        // Clearing the saved snooze must also bring the planned missed reading alert forward.
        if alertKind == .missedreading {
            rescheduleMissedReadingAlert()
        }
    }
    
    /// creates PickerViewData which allows user to snooze an alert.
    /// - parameters:
    ///     - alertKind : alertKind for which PickerViewData should be created
    ///     - content : possible this pickerViewData is requested after user clicked an alert notification, in that case content is the content of that notification. It allows to re-use the sound, delay, etc. If nil then this is used for presnooze
    ///     - actionHandler : optional closure to execute after user clicks the ok button, the snooze it'self will be done by the pickerViewData, can be used for example to change the contents of a cell
    ///     - cancelHandler : optional closure to execute after user clicks the cancel button.
    public func createPickerViewData(forAlertKind alertKind: AlertKind, content: UNNotificationContent?, actionHandler: (() -> Void)?, cancelHandler: (() -> Void)?, isTest: Bool = false) -> PickerViewData {
        // find the default snooze period, so we can set selectedRow in the pickerviewdata
        let defaultSnoozePeriodInMinutes = Int(alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: alertKind, forWhen: Date(), alertTypesAccessor: alertTypesAccessor).currentAlertEntry.alertType.snoozeperiod)
        
        // An older snooze picker must not stop a newer alarm of the same kind.
        let pickerCycleID = content?.userInfo[Self.playbackCycleKey] as? String
            ?? (activeAlarm?.kind == alertKind ? activeAlarm?.cycleID : nil)
            ?? UUID().uuidString
        var defaultRow = 0
        for (index, _) in ConstantsAlerts.snoozeValueMinutes.enumerated() {
            if ConstantsAlerts.snoozeValueMinutes[index] > defaultSnoozePeriodInMinutes {
                break
            } else {
                defaultRow = index
            }
        }
        
        let pickerViewData = PickerViewData(withMainTitle: alertKind.configurationTitle(), withSubTitle: isTest ? Texts_Alerts.testAlarmDetail : Texts_Alerts.selectSnoozeTime, withData: ConstantsAlerts.snoozeValueStrings, selectedRow: defaultRow, withPriority: .high, actionButtonText: Texts_Alerts.snooze, cancelButtonText: Texts_Common.Cancel, isFullScreen: true,
                              onActionClick: {
                                  (snoozeIndex: Int) in
            
                                  // a test snoozes nothing
                                  if isTest {
                                      self.stopTestAlarm(kind: alertKind)
                                      actionHandler?()
                                      return
                                  }
            
                                  // if sound is currently playing then stop it
                                  self.stopAlarmSound(alertKind: alertKind, cycleID: pickerCycleID)
            
                                  // get snooze period
                                  let snoozePeriod = ConstantsAlerts.snoozeValueMinutes[snoozeIndex]
            
                                  // snooze
                                  let troubleshootingActivity: TroubleshootingAlertActivity = content == nil
                                      ? .preSnoozed(minutes: snoozePeriod)
                                      : .snoozed(minutes: snoozePeriod)
                                  trace(
                                      "    snoozing alert '%{public}@' for %{public}@ minutes (1)",
                                      log: self.log,
                                      category: ConstantsLog.categoryAlertManager,
                                      type: .info,
                                      troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: troubleshootingActivity)),
                                      alertKind.descriptionForLogging(),
                                      snoozePeriod.description
                                  )
                                  self.getSnoozeParameters(alertKind: alertKind).snooze(snoozePeriodInMinutes: snoozePeriod)
                                  if alertKind == .verylow { self.systemAlarms.cancel(alertKind) }
            
                                  // Alarm escalation: the person answered the alarm
                                  AlarmEscalationStore.shared.acknowledge(alertKind: alertKind)
                                  if content != nil { self.noteAnswered(alertKind) }
            
                                  // save changes in coredata
                                  self.coreDataManager.saveChanges()
            
                                  // if it's a missed reading alert, then cancel any planned missed reading alerts and reschedule
                                  // if content is not nil, then it means a missed reading alert went off, the user clicked it, app opens, user clicks snooze, snoozing must be set
                                  // if content is nil, use the latest stored reading so the existing alert is replaced with the snoozed schedule.
                                  if alertKind == .missedreading {
                                      if let content = content {
                                          // schedule missed reading alert with same content
                                          self.scheduleMissedReadingAlert(snoozePeriodInMinutes: snoozePeriod, content: content)
                    
                                      } else {
                                          self.rescheduleMissedReadingAlert()
                                      }
                                  }
            
                                  // if actionHandler supplied by caller not nil, then execute it
                                  actionHandler?()
            
                              },
                              onCancelClick: {
                                  () in
            
                                  if isTest {
                                      self.stopTestAlarm(kind: alertKind)
                                      cancelHandler?()
                                      return
                                  }
            
                                  // if sound is currently playing then stop it
                                  self.stopAlarmSound(alertKind: alertKind, cycleID: pickerCycleID)
            
                                  self.answerRingingSystemAlarm(alertKind)
            
                                  // Alarm escalation: the person saw the alarm and closed the picker
                                  AlarmEscalationStore.shared.acknowledge(alertKind: alertKind)
                                  if content != nil { self.noteAnswered(alertKind) }
            
                                  // if cancelHandler supplied by caller not nil, then execute it
                                  cancelHandler?()
            
                              }, didSelectRowHandler: nil, largePresentationTitle: alertKind.largeSnoozeTitle())
        // A notification means this alarm fired; without one this is a pre-snooze from the Snooze screen.
        if let content {
            pickerViewData.alarmKind = alertKind
            pickerViewData.alarmDetail = content.userInfo[Self.alarmDetailKey] as? String
        }
        pickerViewData.isTest = isTest
        return pickerViewData
    }
    
    /// - if it's a missed reading alert, then reschedule with a delay of snoozePeriodInMinutes, also with a repeat every snoozePeriodInMinutes
    /// - other alerts are snoozed normal
    /// - parameters:
    ///     - alertKind
    ///     - snoozePeriodInMinutes
    ///     - response  the UNNotificationResponse received from iOS when user clicks the notification
    public func snooze(alertKind: AlertKind, snoozePeriodInMinutes: Int, response: UNNotificationResponse?, userChosen: Bool = false) {
        stopAlarmSound(alertKind: alertKind, content: response?.notification.request.content)
        // A response means the user snoozed a notification that had already fired. Calls without a
        // response prepare the alert ahead of a possible condition, such as the short automatic
        // rise/drop suppression after calibration, and must be described as a pre-snooze.
        let chosen = response != nil || userChosen
        let troubleshootingActivity: TroubleshootingAlertActivity = !chosen
            ? .preSnoozed(minutes: snoozePeriodInMinutes)
            : .snoozed(minutes: snoozePeriodInMinutes)
        trace(
            "Applying alert snooze state for '%{public}@' for %{public}@ minutes",
            log: log,
            category: ConstantsLog.categoryAlertManager,
            type: .info,
            troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: troubleshootingActivity)),
            alertKind.descriptionForLogging(),
            snoozePeriodInMinutes.description
        )

        // Store the snooze for every alert kind so notification actions and the snooze screen use the same expiry.
        // Missed reading alerts also need this state when a new reading rebuilds their notification.
        getSnoozeParameters(alertKind: alertKind).snooze(snoozePeriodInMinutes: snoozePeriodInMinutes)
        coreDataManager.saveChanges()
        if alertKind == .verylow { systemAlarms.cancel(alertKind) }

        // Alarm escalation: only a snooze the person chose answers an alarm, not an automatic pre-snooze
        if chosen {
            AlarmEscalationStore.shared.acknowledge(alertKind: alertKind)
            noteAnswered(alertKind)
        }

        // if it's a missedreading alert, then reschedule the alert with a delay of snoozePeriodInMinutes, repeating, with same content
        if alertKind == .missedreading {
            if let response = response {
                scheduleMissedReadingAlert(snoozePeriodInMinutes: snoozePeriodInMinutes, content: response.notification.request.content)
            } else {
                rescheduleMissedReadingAlert()
            }
            
        } else {
            trace("Snoozing alert '%{public}@' for %{public}@ minutes (2)", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging(), snoozePeriodInMinutes.description)
        }
    }
    
    /// - gets and returns an array of AlertKinds that are 'not Disabled' and returns them in the correct order for UI use
    /// - returns:
    ///     - array of AlertKind type
    public func enabledAlertKinds() -> [AlertKind] {
        let alertEntriesPerAlertKind: [[AlertEntry]] = alertEntriesAccessor.getAllEntriesPerAlertKind(alertTypesAccessor: alertTypesAccessor)
        var orderedEnabledKinds: [AlertKind] = []
        // Use the same list as Alarm Settings. Alarms that cannot fire for this source and hidden
        // battery family configurations must not reappear as rows in the Snooze screen.
        let hasActiveSensor = sensorsAccessor.fetchActiveSensor() != nil
        for alertKind in AlertKind.settingsAlertKinds(hasActiveSensor: hasActiveSensor) {
            if alertKind.supportsSnooze(),
               alertKind.rawValue < alertEntriesPerAlertKind.count,
               let firstEntry = alertEntriesPerAlertKind[alertKind.rawValue].first,
               !firstEntry.isDisabled {
                orderedEnabledKinds.append(alertKind)
            }
        }
        return orderedEnabledKinds
    }

    // MARK: - overriden functions
    
    override public func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if let keyPath = keyPath {
            if let keyPathEnum = UserDefaults.Key(rawValue: keyPath) {
                switch keyPathEnum {
                case UserDefaults.Key.snoozeAllAlertsUntilDate:
                    if let until = UserDefaults.standard.snoozeAllAlertsUntilDate, until > Date() {
                        stopAlarmSound()
                        cancelSystemAlarms()
                        // Alarm escalation: snoozing every alarm is an answer
                        AlarmEscalationStore.shared.acknowledge(kinds: nil)
                    }

                case UserDefaults.Key.missedReadingAlertChanged:
                    
                    // if missedReadingAlertChanged didn't change to true then no further processing
                    guard UserDefaults.standard.missedReadingAlertChanged else { return }
                    
                    // Apply the new settings to the pending notification too.
                    rescheduleMissedReadingAlert()

                    UserDefaults.standard.missedReadingAlertChanged = false

                case UserDefaults.Key.notLoopingAlertChanged:
                    guard UserDefaults.standard.notLoopingAlertChanged else { return }
                    stopAlarmSound(alertKind: .notlooping)

                    clearNotLoopingNotifications()
                    resetNotLoopingNotificationThrottle()

                    UserDefaults.standard.notLoopingAlertChanged = false

                case UserDefaults.Key.nightscoutEnabled, UserDefaults.Key.nightscoutFollowType:
                    stopAlarmSound(alertKind: .notlooping)
                    clearNotLoopingNotifications()
                    resetNotLoopingNotificationThrottle()
                    
                default:
                    break
                }
            }
        }
    }

    /// Keep independent reminders and the active repeating alarm when rebuilding pending alerts.
    private func removePendingAlertsPreservingPlayback() {
        let protected = protectedAlarmNotificationIdentifier
        let identifiers = alertNotificationIdentifers + [AlertKind.notlooping.notificationIdentifier()]
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers.filter { $0 != protected })
    }

    /// Keep a repeating alarm audible unless an equally urgent or more urgent sound replaces it.
    func presentImmediateSound(alertKind: AlertKind, alertType: AlertType, entry: AlertEntry?, soundFileName: String?, content: UNMutableNotificationContent,
                               soundDelay: TimeInterval = 0, isTest: Bool = false) {
        guard soundFileName != "" else { return }
        if let active = activeAlarm, active.repeats, !active.isTest {
            if active.kind == alertKind {
                soundPlayer?.retryInterruptedPlayback()
                return
            }
            guard alertKind.alertUrgencyType().rawValue <= active.kind.alertUrgencyType().rawValue else { return }
        }

        // A test must not cancel the sound a real alarm has still to make.
        if !isTest { stopAlarmSound() }
        guard alertType.overridemute else {
            let sound = soundFileName.map { UNNotificationSound(named: UNNotificationSoundName($0)) } ?? .default
            guard soundDelay > 0 else {
                content.sound = sound
                return
            }
            // Vibrate first: this notification only vibrates, a second one brings the sound.
            let identifier = isTest ? AlarmTestPolicy.delayedSoundIdentifier(for: alertKind) : AlarmVibrateFirstPolicy.delayedSoundIdentifier(for: alertKind)
            scheduleDelayedSound(identifier: identifier, sound: sound, content: content, after: soundDelay)
            content.sound = UNNotificationSound(named: UNNotificationSoundName(AlarmSoundFiles.silence))
            return
        }
        guard let soundPlayer else { return }
        let cycleID = UUID().uuidString
        let repeats = alertType.repeatSound && alertKind != .sensorTransmitterFailure
            && !alertKind.isSensorExpiryReminder && alertKind != .missedreading
        activeAlarm = AlarmPlayback(kind: alertKind, cycleID: cycleID, alertType: alertType, entry: entry, repeats: repeats, isTest: isTest)
        content.userInfo[Self.playbackCycleKey] = cycleID
        let repeatVibration: (() -> Void)? = alertType.vibrate ? { [weak alertType] in
            if alertType?.vibrate == true { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
        } : nil
        soundPlayer.playSound(soundFileName: soundFileName ?? "xdripalert.aif", repeatSound: repeats, repeatVibration: repeatVibration,
                              startDelay: soundDelay) { [weak self] in
            guard let self, self.activeAlarm?.cycleID == cycleID else { return }
            self.activeAlarm = nil
        }
    }

    /// The second notification of an alarm that vibrates first. It is not removed when pending alarms are rebuilt,
    /// only when the alarm is answered or another sound takes its place.
    private func scheduleDelayedSound(identifier: String, sound: UNNotificationSound, content: UNMutableNotificationContent, after delay: TimeInterval) {
        guard let delayed = content.mutableCopy() as? UNMutableNotificationContent else { return }
        delayed.sound = sound
        delayed.attachments = []
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: delayed, trigger: trigger)
        uNUserNotificationCenter.add(request) { error in
            if let error {
                trace("in scheduleDelayedSound, could not add the notification: %{public}@", log: self.log,
                      category: ConstantsLog.categoryAlertManager, type: .error, error.localizedDescription)
            }
        }
    }

    private func cancelDelayedSounds(_ alertKind: AlertKind?) {
        let kinds = alertKind.map { [$0] } ?? Array(AlertKind.allCases)
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: kinds.flatMap {
            [AlarmVibrateFirstPolicy.delayedSoundIdentifier(for: $0), AlarmTestPolicy.delayedSoundIdentifier(for: $0)]
        })
    }

    /// Ignore actions from notifications or pickers created for an older alarm.
    func stopAlarmSound(alertKind: AlertKind? = nil, cycleID: String? = nil, content: UNNotificationContent? = nil) {
        // An answered or replaced alarm is no longer read aloud, and its sound no longer waits.
        alarmSpeaker.cancel(kind: alertKind)
        cancelDelayedSounds(alertKind)
        if let alertKind {
            guard let active = activeAlarm, active.kind == alertKind else { return }
            let expectedCycleID = cycleID ?? (content?.userInfo[Self.playbackCycleKey] as? String)
            if let expectedCycleID, expectedCycleID != active.cycleID { return }
            if content != nil && expectedCycleID == nil && active.repeats { return }
        }
        activeAlarm = nil
        soundPlayer?.stopPlaying()
    }

    /// Check saved settings and retry interrupted playback without changing the snooze.
    func validateRepeatingAlarm() {
        guard let active = activeAlarm, active.repeats else { return }
        let type = active.alertType
        if type.isDeleted || !type.enabled || !type.overridemute || !type.repeatSound || type.soundname == ""
            || active.entry?.isDeleted == true || active.entry?.isDisabled == true
            || (active.entry != nil && active.entry?.alertType !== type) {
            stopAlarmSound(alertKind: active.kind, cycleID: active.cycleID)
        } else {
            soundPlayer?.retryInterruptedPlayback()
        }
    }

    // MARK: - system alarms

    /// Stop was tapped on a system alarm: it answers the alarm and snoozes it (`SystemAlarmPolicy`).
    func applySystemAlarmStops(now: Date = Date()) {
        for stop in SystemAlarmStopLedger.takeAll() {
            let kind = stop.kind
            stopAlarmSound(alertKind: kind)
            uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: [kind.notificationIdentifier()])
            AlarmEscalationStore.shared.acknowledge(alertKind: kind)

            let (entry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: kind, forWhen: now, alertTypesAccessor: alertTypesAccessor)
            let minutes = SystemAlarmPolicy.snoozeMinutesAfterStop(kind: kind, alarmTypeSnoozeMinutes: Int(entry.alertType.snoozeperiod))
                - Int(now.timeIntervalSince(stop.date) / 60)
            let parameters = getSnoozeParameters(alertKind: kind)
            // A longer snooze the person chose stays.
            guard minutes > 0, minutes * 60 > (parameters.getSnoozeValue().remainingSeconds ?? 0) else { continue }
            trace("in applySystemAlarmStops, snoozing alert %{public}@ for %{public}@ minutes", log: log, category: ConstantsLog.categoryAlertManager, type: .info,
                  troubleshooting: .standard(.alert(kindRawValue: kind.rawValue, activity: .snoozed(minutes: minutes))),
                  kind.descriptionForLogging(), minutes.description)
            parameters.snooze(snoozePeriodInMinutes: minutes)
            coreDataManager.saveChanges()
            if kind == .missedreading { rescheduleMissedReadingAlert() }
        }
    }

    /// The person answered an alarm in the app: its system alarm stops ringing. Missed readings are planned again one
    /// alarm delay from now, in case no reading comes back.
    private func answerRingingSystemAlarm(_ kind: AlertKind) {
        guard SystemAlarmPolicy.kinds.contains(kind), systemAlarms.isRinging(kind) else { return }
        guard kind == .missedreading else {
            systemAlarms.cancel(kind)
            return
        }
        let (entry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: kind, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
        planMissedReadingSystemAlarm(in: max(60, TimeInterval(Int(entry.value) * 60)), title: kind.alertTitle())
    }

    /// The system alarm for missed readings, at the same moment as the notification planned for it.
    private func planMissedReadingSystemAlarm(in seconds: TimeInterval, title: String) {
        let date = Date().addingTimeInterval(seconds)
        let (entry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: .missedreading, forWhen: date, alertTypesAccessor: alertTypesAccessor)
        let soundFileName = resolvedSoundFileName(for: entry.alertType)
        guard !entry.isDisabled, entry.alertType.enabled, soundFileName != "",
              ExperimentalQuietWindow.delivery(for: .missedreading, at: date).allowsSound, systemAlarms.canRing(.missedreading)
        else {
            systemAlarms.cancel(.missedreading)
            return
        }
        systemAlarms.schedule(.missedreading, at: date, title: title, soundFileName: SystemAlarmPolicy.soundFileName(soundFileName), onFailure: nil)
    }

    private func cancelSystemAlarms() {
        SystemAlarmPolicy.kinds.forEach { systemAlarms.cancel($0) }
    }

    /// iOS refused the system alarm: rings as the app always does, replacing the silent notification.
    private func ringWithoutSystemAlarm(alertKind: AlertKind, alertType: AlertType, entry: AlertEntry, soundFileName: String?, content: UNNotificationContent, spokenGlucose: String?) {
        guard let content = content.mutableCopy() as? UNMutableNotificationContent else { return }
        presentImmediateSound(alertKind: alertKind, alertType: alertType, entry: entry, soundFileName: soundFileName, content: content)
        if soundFileName != "" { speakAlarm(alertKind, glucose: spokenGlucose, after: ConstantsAlerts.spokenAlarmDelayInSeconds) }
        uNUserNotificationCenter.add(UNNotificationRequest(identifier: alertKind.notificationIdentifier(), content: content, trigger: nil), withCompletionHandler: nil)
    }

    // MARK: - repeat only after recovery

    /// Whether an answered alarm still waits for glucose to recover. Its episode ends here when it has.
    private func isWaitingForRecovery(_ kind: AlertKind, reading: BgReading?, entryValue: Double) -> Bool {
        let episodes = UserDefaults.standard.alarmAnsweredEpisodes
        guard UserDefaults.standard.alarmRearmAfterRecovery, episodes[String(kind.rawValue)] != nil, let reading else { return false }
        let result = AlarmRearmPolicy.evaluate(kind, valueMgDl: reading.finalValue,
                                               thresholdMgDl: VehicleMode.lowAlarmValueMgDl(for: kind, entryValue: entryValue),
                                               date: reading.timeStamp, in: episodes)
        UserDefaults.standard.alarmAnsweredEpisodes = result.episodes
        return result.quiet
    }

    /// A fired Low or High alarm was answered (snoozed or closed): with "Repeat only after recovery" it stays quiet
    /// from now on.
    private func noteAnswered(_ kind: AlertKind) {
        guard UserDefaults.standard.alarmRearmAfterRecovery, !AlarmRearmPolicy.quietedKinds(answering: kind).isEmpty,
              let reading = bgReadingsAccessor.getLatestBgReadings(limit: 1, howOld: nil, forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false).first
        else { return }
        UserDefaults.standard.alarmAnsweredEpisodes = AlarmRearmPolicy.answering(
            kind, valueMgDl: reading.finalValue, date: reading.timeStamp,
            thresholdMgDl: { quieted in
                let (entry, _) = self.alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: quieted, forWhen: Date(), alertTypesAccessor: self.alertTypesAccessor)
                return VehicleMode.lowAlarmValueMgDl(for: quieted, entryValue: Double(entry.value))
            }, in: UserDefaults.standard.alarmAnsweredEpisodes)
    }

    // MARK: - test alarm

    /// A request from an alarm's schedule screen or the reliability check: the test comes now, or after the phone had time to be locked.
    private func handle(_ request: AlarmTestRequest) -> AlarmTestOutcome {
        let alertType = request.alertType
            ?? alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: request.kind, forWhen: Date(), alertTypesAccessor: alertTypesAccessor).currentAlertEntry.alertType
        guard request.delay > 0 else { return raiseTestAlarm(alertKind: request.kind, alertType: alertType) }
        if let activeAlarm, !activeAlarm.isTest { return .alarmSounding }
        endTestAlarmTask()
        testAlarmTask = UIApplication.shared.beginBackgroundTask(withName: "testAlarm") { [weak self] in
            self?.endTestAlarmTask()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + request.delay) { [weak self] in
            self?.raiseTestAlarm(alertKind: request.kind, alertType: alertType)
            self?.endTestAlarmTask()
        }
        let delivery = ExperimentalQuietWindow.delivery(for: request.kind, at: Date().addingTimeInterval(request.delay))
        return delivery.allowsSound ? .raised : .quietWindow
    }

    private func endTestAlarmTask() {
        guard testAlarmTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(testAlarmTask)
        testAlarmTask = .invalid
    }

    /// Presents an alarm of this kind and type as a real one arrives: notification, sound, vibration, voice and system
    /// alarm. Nothing is snoozed, recorded or escalated, and a real alarm takes its place at once.
    @discardableResult
    func raiseTestAlarm(alertKind: AlertKind, alertType: AlertType) -> AlarmTestOutcome {
        validateRepeatingAlarm()
        if let activeAlarm {
            guard activeAlarm.isTest else { return .alarmSounding }
            stopTestAlarm(kind: activeAlarm.kind)
        }

        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let lastBgReading = bgReadingsAccessor.getLatestBgReadings(limit: 1, howOld: nil, forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false).first
        let content = makeAlarmContent(alertKind: alertKind, alertType: alertType, alertTitle: alertKind.alertTitle(),
                                       alertBody: alertKind.testAlarmBody(lastBgReading: lastBgReading), isMgDl: isMgDl)
        content.title = AlarmTestPolicy.title(content.title, marker: Texts_Alerts.testAlarmMarker)
        content.userInfo[AlarmTestPolicy.userInfoKey] = true
        content.userInfo[Self.alarmDetailKey] = Texts_Alerts.testAlarmDetail

        // The missed reading alarm is only ever a planned notification, the others are immediate.
        let isPlanned = alertKind == .missedreading
        var soundToSet = resolvedSoundFileName(for: alertType)
        if soundToSet == nil, alertType.overridemute, !isPlanned { soundToSet = "xdripalert.aif" }
        let quietDelivery = ExperimentalQuietWindow.delivery(for: alertKind, at: Date())
        let ringsSystemAlarm = SystemAlarmPolicy.kinds.contains(alertKind) && quietDelivery.allowsSound && soundToSet != ""
            && systemAlarms.canRing(alertKind)
        let soundDelay = isPlanned ? 0 : AlarmVibrateFirstPolicy.soundDelay(
            configured: UserDefaults.standard.alarmSoundDelaySeconds, kind: alertKind, vibrates: alertType.vibrate,
            soundFileName: soundToSet, allowsVibration: quietDelivery.allowsVibration, ringsSystemAlarm: ringsSystemAlarm)

        if ringsSystemAlarm {
            systemAlarms.scheduleTest(after: 1, title: content.title, soundFileName: SystemAlarmPolicy.soundFileName(soundToSet))
        }
        if !quietDelivery.allowsSound || (ringsSystemAlarm && !isPlanned) {
            content.sound = nil
        } else if isPlanned {
            if soundToSet != "" { content.sound = UNNotificationSound(named: UNNotificationSoundName(soundToSet ?? "")) }
        } else {
            presentImmediateSound(alertKind: alertKind, alertType: alertType, entry: nil, soundFileName: soundToSet, content: content,
                                  soundDelay: soundDelay, isTest: true)
        }
        if quietDelivery.allowsSound, soundToSet != "", !ringsSystemAlarm, !isPlanned {
            let spokenGlucose = alertKind.includesGlucose ? lastBgReading?.unitizedString(unitIsMgDl: isMgDl) : nil
            speakAlarm(alertKind, glucose: spokenGlucose, after: soundDelay + ConstantsAlerts.spokenAlarmDelayInSeconds, isTest: true)
        }

        // A sound that repeats until answered stops by itself in a test.
        if let cycleID = content.userInfo[Self.playbackCycleKey] as? String {
            DispatchQueue.main.asyncAfter(deadline: .now() + AlarmTestPolicy.maximumSoundSeconds) { [weak self] in
                guard self?.activeAlarm?.cycleID == cycleID else { return }
                self?.stopTestAlarm(kind: alertKind)
            }
        }

        let identifier = AlarmTestPolicy.identifier(for: alertKind)
        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: [identifier])
        uNUserNotificationCenter.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { [log] error in
            if let error {
                trace("in raiseTestAlarm, could not add the notification: %{public}@", log: log, category: ConstantsLog.categoryAlertManager,
                      type: .error, error.localizedDescription)
            }
        }
        if alertType.vibrate, quietDelivery.allowsVibration {
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
        trace("in raiseTestAlarm, tested alert '%{public}@'", log: log, category: ConstantsLog.categoryAlertManager, type: .info,
              alertKind.descriptionForLogging())
        return quietDelivery.allowsSound ? .raised : .quietWindow
    }

    /// Silences a test. A real alarm keeps its sound.
    private func stopTestAlarm(kind: AlertKind) {
        alarmSpeaker.cancel(kind: kind)
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: [AlarmTestPolicy.delayedSoundIdentifier(for: kind)])
        guard let active = activeAlarm, active.isTest, active.kind == kind else { return }
        activeAlarm = nil
        soundPlayer?.stopPlaying()
    }

    // MARK: - spoken alarms

    /// Reads a fired alarm aloud when the person switched that on, unless a more urgent alarm keeps sounding.
    private func speakAlarm(_ kind: AlertKind, glucose: String?, after delay: TimeInterval, isTest: Bool = false) {
        guard UserDefaults.standard.speakAlarms else { return }
        if let activeAlarm, activeAlarm.repeats, !activeAlarm.isTest, activeAlarm.kind != kind { return }
        Texts_SpeakReading.setLanguageCode(code: UserDefaults.standard.speakReadingLanguageCode)
        guard var text = BGReadingSpeaker.alarmText(kind: kind, glucose: glucose) else { return }
        if isTest { text = Texts_SpeakReading.testAlarm + ". " + text }
        alarmSpeaker.announce(text, kind: kind, after: delay) { [weak self] speaking in
            self?.soundPlayer?.setDucked(speaking)
        }
    }

    // MARK: - private helper functions
    
    /// Checks group of alerts - Not to be used for alerts with delay (ie missedreading)
    /// - parameters:
    ///     - alertGroup : array of AlertKind, function loops through alerts, as soon as one of them is snoozed, returns false. This is for example to allow that low alert goes off while very low is snoozed. In this case the array will be .verylow, .low  .verylow will be checked first
    ///     - checkAlertAndFireHelper : a function that will check the alert and if necessary fire (or plan it if for example missed reading alert)
    /// - returns:
    ///     - returns false early as soon as it finds a snoozed alert
    ///     - if no alert is snoozed, then returns true if as soon as one of the  alerts in the array is triggered
    private func checkAlertGroupAndFire(_ alertGroup: [AlertKind], _ checkAlertAndFireHelper: (_: AlertKind) -> Bool) -> Bool {
        for alertKind in alertGroup {
            // first check if the alert needs to fire, even if the alert would be snoozed, this will ensure logging.
            if checkAlertAndFireHelper(alertKind) { return true }
            
            if let remainingSeconds = getSnoozeParameters(alertKind: alertKind).getSnoozeValue().remainingSeconds {
                trace("in checkAlertGroupAndFire before calling getSnoozeValue for alert '%{public}@', remaining seconds = %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .debug, alertKind.descriptionForLogging(), remainingSeconds.description)
            }
            
            // if alertKind is snoozed then we don't want to check the next alert (example if verylow is snoozed then don't check low)
            if getSnoozeParameters(alertKind: alertKind).getSnoozeValue().isSnoozed { return false }
        }
        
        return false
    }
    
    /// Recalculates the missed reading notification after its settings or saved snooze have changed.
    private func rescheduleMissedReadingAlert() {
        // Remove the previous schedule even if the alert is now disabled or no reading is available.
        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: [AlertKind.missedreading.notificationIdentifier()])
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: [AlertKind.missedreading.notificationIdentifier()])

        // Ignore sensor and age so pre-snooze and unsnooze also work while readings are missing.
        let latestBgReadings = bgReadingsAccessor.getLatestBgReadings(limit: 1, howOld: nil, forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
        var planned = false
        if let lastBgReading = latestBgReadings.first {
            planned = checkAlertAndFire(alertKind: .missedreading, lastBgReading: lastBgReading, lastButOneBgReading: nil, lastCalibration: nil, transmitterBatteryInfo: nil)
        }
        if !planned { systemAlarms.cancel(.missedreading) }
    }

    /// will
    /// - remove any pending missed reading alert
    /// - create a new one repeating, repeat time will be equal to delay of first alert (that's what iOS allows us to do)
    private func scheduleMissedReadingAlert(snoozePeriodInMinutes: Int, content: UNNotificationContent) {
        // Missed-reading alerts report missing data, so they do not need a generated trend image.
        // Keep snoozed alerts text-only too, including notifications created by an older build.
        guard let content = content.mutableCopy() as? UNMutableNotificationContent else { return }
        content.attachments = []
        if content.categoryIdentifier == snoozeCategoryIdentifier {
            content.categoryIdentifier = textOnlySnoozeCategoryIdentifier
        }

        // remove any planned missed reading alerts
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: [AlertKind.missedreading.notificationIdentifier()])
        
        planMissedReadingSystemAlarm(in: TimeInterval(snoozePeriodInMinutes * 60), title: content.title)

        // replan missed reading alert, repeating with delay of snoozePeriodInMinutes
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(Double(snoozePeriodInMinutes) * 60.0), repeats: true)
        
        // create the notificationrequest
        let notificationRequest = UNNotificationRequest(identifier: AlertKind.missedreading.notificationIdentifier(), content: content, trigger: trigger)
        
        // Add Request to User Notification Center
        uNUserNotificationCenter.add(notificationRequest) { error in
            if let error = error {
                trace("Unable to Add Notification Request %{public}@", log: self.log, category: ConstantsLog.categoryAlertManager, type: .error, error.localizedDescription)
            } else {
                trace("Scheduled missed reading alert with delay (and repeat) %{public}@ minutes", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info, snoozePeriodInMinutes.description)
            }
        }
    }
    
    /// Experimental (JugglucoNG "Signal restored"): one quiet notification when a reading arrives
    /// after a loss at least as long as the Missed Reading alarm's delay (30 minutes when that
    /// alarm is off). A first reading, with nothing before it, is not a restoration.
    private func notifySignalRestoredIfNeeded(newest: Date, previous: Date?) {
        guard UserDefaults.standard.experimentalSignalRestoredNotification else { return }
        let (entry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: .missedreading, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
        let lossMinutes = !entry.isDisabled && entry.alertType.enabled && entry.value > 0 ? Double(entry.value) : 30
        let key = "experimentalSignalRestoredLastReading"
        guard AlertManager.signalWasRestored(newest: newest, previous: previous, lossMinutes: lossMinutes,
                                             lastNotified: UserDefaults.standard.object(forKey: key) as? Date) else { return }
        UserDefaults.standard.set(newest, forKey: key)
        let content = UNMutableNotificationContent()
        content.title = Texts_Alerts.signalRestoredTitle
        if let previous {
            content.body = String(format: Texts_Alerts.signalRestoredBody, Int((newest.timeIntervalSince(previous) / 60).rounded()))
        }
        // No sound: this is good news, and it may well arrive at night.
        uNUserNotificationCenter.add(UNNotificationRequest(identifier: "experimentalSignalRestored", content: content, trigger: nil), withCompletionHandler: nil)
    }

    /// The alert of the same direction whose acknowledged firing keeps `alertKind` quiet, if any.
    private func sameDirectionBlocker(for alertKind: AlertKind) -> AlertKind? {
        let window = UserDefaults.standard.experimentalSameDirectionSuppressionMinutes
        guard window > 0, let direction = SameDirectionAlertRule.direction(of: alertKind),
              let entry = UserDefaults.standard.experimentalSameDirectionLastFired[direction], entry.count == 2,
              let lastKind = AlertKind(rawValue: Int(entry[0])) else { return nil }
        let firedAt = Date(timeIntervalSince1970: entry[1])
        // Acknowledged: the user snoozed it after it fired (the automatic snooze is set as it fires).
        let snooze = getSnoozeParameters(alertKind: lastKind)
        let acknowledged = snooze.snoozeTimeStamp.map { $0.timeIntervalSince(firedAt) > 2 } ?? false
        return SameDirectionAlertRule.blocks(kind: alertKind, lastFired: (lastKind, firedAt), lastAcknowledged: acknowledged,
                                             now: Date(), windowMinutes: window) ? lastKind : nil
    }

    static func signalWasRestored(newest: Date, previous: Date?, lossMinutes: Double, lastNotified: Date?) -> Bool {
        guard let previous, lossMinutes > 0, newest.timeIntervalSince(previous) >= lossMinutes * 60 else { return false }
        return lastNotified.map { newest > $0 } ?? true
    }

    /// will check if the alert of type alertKind needs to be fired and also fires it, plays the sound, and if yes returns true, otherwise false
    /// Forecasts for the predicted low and high alerts, each nil when that alert is off or cannot fire.
    private func predictedAlertForecasts() -> (low: [GlucosePredictionPoint]?, high: [GlucosePredictionPoint]?) {
        let (lowEntry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: .predictedLow, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
        let (highEntry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: .predictedHigh, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
        let wantsLow = !lowEntry.isDisabled && lowEntry.alertType.enabled
        let wantsHigh = !highEntry.isDisabled && highEntry.alertType.enabled
        guard wantsLow || wantsHigh else { return (nil, nil) }
        let since = Date().addingTimeInterval(-2 * 60 * 60)
        let readings = bgReadingsAccessor.getLatestBgReadings(limit: nil, fromDate: since, forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
            .map { (date: $0.timeStamp, mgDl: $0.finalValue) }
        let treatments = PredictedLowAlert.treatments(in: coreDataManager.mainManagedObjectContext)
        let model = ExperimentalPredictionModel(defaults: .standard)
        let forecast = model.forecast(
            readings: readings, treatments: treatments, isMmol: !UserDefaults.standard.bloodGlucoseUnitIsMgDl,
            targetLowMgDl: UserDefaults.standard.lowMarkValue, targetHighMgDl: UserDefaults.standard.highMarkValue)
        var low: [GlucosePredictionPoint]? = wantsLow ? forecast : nil
        // JugglucoNG's optional evidence check: a forecast that is not confirmed yet does not alert.
        if wantsLow, UserDefaults.standard.experimentalPredictedLowEvidence {
            let decision = PredictedLowEvidence.decide(
                forecast: forecast, readings: readings, treatments: treatments,
                thresholdMgDl: VehicleMode.lowAlarmValueMgDl(for: .predictedLow, entryValue: Double(lowEntry.value)),
                leadMinutes: UserDefaults.standard.experimentalPredictedLowLeadMinutes, model: model)
            if !decision.allowsAlert { low = nil }
        }
        var high: [GlucosePredictionPoint]? = wantsHigh ? forecast : nil
        // JugglucoNG ForecastIobCoverage (PRE_HIGH only): quiet while the insulin still to act covers
        // the projected overshoot. Never for the predicted low, where insulin makes a low more likely.
        if wantsHigh, UserDefaults.standard.experimentalPredictedHighIobCoverage, let latest = readings.max(by: { $0.date < $1.date }),
           let crossing = PredictedHighAlert.crossing(forecast: forecast, currentMgDl: latest.mgDl, thresholdMgDl: Double(highEntry.value),
                                                      leadMinutes: UserDefaults.standard.experimentalPredictedHighLeadMinutes),
           PredictedHighAlert.insulinCovers(projectedMgDl: crossing.mgDl, thresholdMgDl: Double(highEntry.value),
                                            iobUnits: PredictedLowEvidence.insulin(treatments: treatments, model: model, at: Date()).classic,
                                            insulinSensitivityMgDl: model.parameters(at: Date()).insulinSensitivityMgDl) {
            high = nil
        }
        return (low, high)
    }

    private func checkAlertAndFire(alertKind: AlertKind, lastBgReading: BgReading?, lastButOneBgReading: BgReading?, lastCalibration: Calibration?, transmitterBatteryInfo: TransmitterBatteryInfo?, deviceStatus: NotLoopingDeviceStatus? = nil, forecast: [GlucosePredictionPoint]? = nil) -> Bool {
        /// This is only for missed reading alert. How many minutes between now and the moment the snooze expires (meaning when is it not snoozed anymore)
        ///
        /// will be initialized later
        var minimumDelayInSecondsToUse: Int?
        
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let snoozeValue = getSnoozeParameters(alertKind: alertKind).getSnoozeValue()
        let snoozeAllIsActive = UserDefaults.standard.snoozeAllAlertsUntilDate.map { $0 > Date() } ?? false
        var conditionIsSuppressedBySnooze = snoozeAllIsActive
        
        if let remainingSeconds = getSnoozeParameters(alertKind: alertKind).getSnoozeValue().remainingSeconds {
            // snoozed state is informational, not an actual alert. Moved to .debug
            trace("in checkAlertAndFire before calling getSnoozeValue for alert '%{public}@', remaining seconds = %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .debug, alertKind.descriptionForLogging(), remainingSeconds.description)
        }

        // check if snoozed
        if snoozeValue.isSnoozed {
            // depending on alertKind, check if the alert is snoozed. For missedreading, behaviour for snoozed alert is different than for the other alerts
            switch alertKind {
            case .missedreading: // any alert type that would be configured with a delay
                if getSnoozeParameters(alertKind: alertKind).snoozePeriodInMinutes > 0, let snoozeTimeStamp = getSnoozeParameters(alertKind: alertKind).snoozeTimeStamp {
                    // Round up so rebuilding the notification cannot make it fire before snooze expiry.
                    minimumDelayInSecondsToUse = Int(ceil(Date(timeInterval: TimeInterval(Double(getSnoozeParameters(alertKind: alertKind).snoozePeriodInMinutes) * 60.0), since: snoozeTimeStamp).timeIntervalSinceNow))
                    trace("in checkAlertAndFire, minimumDelayInSecondsToUse = %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info, minimumDelayInSecondsToUse!.description)
                } // if snoozePeriodInMinutes or snoozeTimeStamp is nil (which shouldn't be the case) continue without taking into account the snooze status
                
            default:
                trace("in checkAlertAndFire, alert '%{public}@' is currently snoozed", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging())
                conditionIsSuppressedBySnooze = true
            }
        }
        
        // get the applicable current and next alertType from core data
        let (currentAlertEntry, nextAlertEntry) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: alertKind, forWhen: Date(), alertTypesAccessor: alertTypesAccessor)
        
        validateRepeatingAlarm()
        if activeAlarm?.kind == alertKind, activeAlarm?.repeats == true, activeAlarm?.isTest == false { return false }

        // first we'll check if the user has intentionally disabled the alert kind. If so, then just return without doing any more
        if currentAlertEntry.isDisabled {
            trace("in checkAlertAndFire, alert '%{public}@' is disabled", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging())
            AlarmEscalationStore.shared.noteConditionEnded(kind: alertKind)
            if UserDefaults.standard.alarmAnsweredEpisodes[String(alertKind.rawValue)] != nil {
                UserDefaults.standard.alarmAnsweredEpisodes[String(alertKind.rawValue)] = nil
            }
            if SystemAlarmPolicy.kinds.contains(alertKind) { systemAlarms.cancel(alertKind) }
            return false
        }
        
        // check if alert is required
        // Experimental GDH fast change: Fast Drop / Fast Rise judge a run of 5-minute intervals.
        var recentReadings: [(date: Date, mgDl: Double)]?
        if (alertKind == .fastdrop || alertKind == .fastrise), UserDefaults.standard.experimentalDeltaRunCount > 0 {
            recentReadings = bgReadingsAccessor.getLatestBgReadings(limit: nil, fromDate: Date().addingTimeInterval(-GDHDeltaRun.history),
                                                                    forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
                .map { (date: $0.timeStamp, mgDl: $0.finalValue) }
                .sorted { $0.date < $1.date }
        }
        // Experimental Persistent High replays the last hours of readings (it keeps no timer of its own),
        // but only while the newest reading is above its value.
        if alertKind == .persistentHigh, currentAlertEntry.alertType.enabled,
           let lastBgReading, lastBgReading.finalValue > Double(currentAlertEntry.value) {
            recentReadings = bgReadingsAccessor.getLatestBgReadings(limit: nil, fromDate: Date().addingTimeInterval(-PersistentHighAlert.history),
                                                                    forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
                .map { (date: $0.timeStamp, mgDl: $0.finalValue) }
                .sorted { $0.date < $1.date }
        }
        let (alertNeeded, alertBody, alertTitle, delayInSeconds) = alertKind.alertNeeded(currentAlertEntry: currentAlertEntry, nextAlertEntry: nextAlertEntry, lastBgReading: lastBgReading, lastButOneBgReading, lastCalibration: lastCalibration, transmitterBatteryInfo: transmitterBatteryInfo, deviceStatus: deviceStatus, forecast: forecast, recentReadings: recentReadings)

        // Alarm escalation: a low or high alarm whose condition no longer holds is not waiting for an answer
        if !alertNeeded {
            AlarmEscalationStore.shared.noteConditionEnded(kind: alertKind)
        }

        // Experimental (after JugglucoNG's alert episodes): once glucose has clearly left a Low or
        // High alarm's zone, its snooze ends, so the next episode alarms at once. A snooze of all
        // alarms is left alone.
        if !alertNeeded, snoozeValue.isSnoozed, UserDefaults.standard.experimentalSnoozeEndsWhenResolved,
           let lastBgReading,
           AlertKind.episodeIsResolved(kind: alertKind, valueMgDl: lastBgReading.finalValue,
                                       thresholdMgDl: VehicleMode.lowAlarmValueMgDl(for: alertKind, entryValue: Double(currentAlertEntry.value))) == true {
            trace("alert '%{public}@' episode is over, ending its snooze", log: log, category: ConstantsLog.categoryAlertManager,
                  type: .info, alertKind.descriptionForLogging())
            unSnooze(alertKind: alertKind)
        }

        // "Repeat only after recovery": an answered alarm stays quiet until glucose is back past its value.
        let waitsForRecovery = isWaitingForRecovery(alertKind, reading: lastBgReading, entryValue: Double(currentAlertEntry.value))
        if waitsForRecovery, alertNeeded {
            trace("in checkAlertAndFire, alert '%{public}@' was answered and waits for glucose to recover", log: log,
                  category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging())
            return false
        }

        // Experimental: a Fast Drop / Fast Rise alarm fires once per episode and then stays quiet
        // until a reading no longer meets its condition. A snoozed alarm does not start an episode.
        if alertKind == .fastdrop || alertKind == .fastrise {
            var episodes = UserDefaults.standard.experimentalTrendAlertEpisodes
            if !UserDefaults.standard.experimentalTrendAlertOncePerEpisode || !alertNeeded {
                if episodes.remove(alertKind.rawValue) != nil { UserDefaults.standard.experimentalTrendAlertEpisodes = episodes }
            } else if !conditionIsSuppressedBySnooze {
                let decision = AlertKind.trendEpisode(conditionMet: true, episodeRunning: episodes.contains(alertKind.rawValue))
                if !decision.fire {
                    trace("alert '%{public}@' already fired for this episode", log: log, category: ConstantsLog.categoryAlertManager,
                          type: .info, alertKind.descriptionForLogging())
                    return false
                }
                episodes.insert(alertKind.rawValue)
                UserDefaults.standard.experimentalTrendAlertEpisodes = episodes
            }
        }

        // Experimental (JugglucoNG): Fast Drop and the predicted low state one observation twice.
        // Once one of them has been acknowledged, the other stays quiet for the window.
        if alertNeeded, !conditionIsSuppressedBySnooze, let blocker = sameDirectionBlocker(for: alertKind) {
            trace("alert '%{public}@' kept quiet: '%{public}@' of the same direction was acknowledged",
                  log: log, category: ConstantsLog.categoryAlertManager, type: .info,
                  alertKind.descriptionForLogging(), blocker.descriptionForLogging())
            return false
        }

        // Experimental (xDrip+ smart alerting): a Low or High alarm that would only announce a glucose that is
        // already moving back out of its zone is not raised. Nothing is snoozed, so the next reading decides
        // again and the alarm comes as usual if glucose stops recovering. Urgent Low and Urgent High never get here.
        if alertNeeded, !conditionIsSuppressedBySnooze, SmartAlerting.appliesTo(alertKind), UserDefaults.standard.experimentalSmartAlerting {
            let recent = bgReadingsAccessor.getLatestBgReadings(limit: nil, fromDate: Date().addingTimeInterval(-SmartAlerting.history),
                                                                forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
                .map { (date: $0.timeStamp, mgDl: $0.finalValue) }
            if SmartAlerting.isTrendingToEnd(recent, kind: alertKind) {
                trace("alert '%{public}@' kept quiet by smart alerting: glucose is already moving out of its zone",
                      log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging())
                return false
            }
        }

        // A low initial Voltage B is not trustworthy during the configured initial period of Dexcom
        // hardware life. G5/G6/ONE use the transmitter start date. G7/ONE+/Stelo use the sensor
        // start date. This gate affects only notification firing. The raw response remains available
        // to device details, Battery History, Loop metadata and Nightscout.
        if alertNeeded,
           let transmitterBatteryInfo = transmitterBatteryInfo,
           case .dexcom(let family, _, _, _, _, _) = transmitterBatteryInfo,
           DexcomBatteryAlertPolicy.shouldSuppress(
               alertKind: alertKind,
               hardwareStartDate: blePeripheralAccessor.activeDexcomBatteryStartDate(for: family)
            ) {
            trace(
                "alert '%{public}@' condition was met but the Dexcom battery is still within its initial %{public}@-hour settling period",
                log: log,
                category: ConstantsLog.categoryAlertManager,
                type: .info,
                alertKind.descriptionForLogging(),
                ConstantsAlerts.dexcomBatteryAlertSuppressionPeriodInHours.description
            )
            return false
        }

        if alertNeeded, conditionIsSuppressedBySnooze {
            trace(
                "alert '%{public}@' condition was met but the alert is snoozed",
                log: log,
                category: ConstantsLog.categoryAlertManager,
                type: .info,
                troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: .suppressedBySnooze)),
                alertKind.descriptionForLogging()
            )
            return false
        }
        
        // create a new property for delayInSeconds, if it's nil then set to 0 - because returnvalue might either be nil or 0, to be treated in the same way
        var delayInSecondsToUse = delayInSeconds == nil ? 0 : delayInSeconds!
        
        // if it's a delayed alert and if the alert is snoozed, then delay is either the momoment the alert expires, or the calculated delay, the maximu of the to values
        if let minimumDelayInSecondsToUse = minimumDelayInSecondsToUse {
            if minimumDelayInSecondsToUse > delayInSecondsToUse {
                // internal scheduling detail moved to debug
                trace("    increasing delayInSecondsToUse to %{public}@, because the alert is snoozed", log: log, category: ConstantsLog.categoryAlertManager, type: .debug, minimumDelayInSecondsToUse.description)
                delayInSecondsToUse = minimumDelayInSecondsToUse
            }
        }
        
        // A missed reading alert may already be overdue when it is unsnoozed or its settings change.
        // Keep it repeating, with the minimum 60-second interval allowed by iOS.
        if alertKind == .missedreading {
            delayInSecondsToUse = max(60, delayInSecondsToUse)
        }

        let alertMayFire = UserDefaults.standard.isMaster || (!UserDefaults.standard.isMaster && UserDefaults.standard.followerBackgroundKeepAliveType != .disabled)
        if alertNeeded && alertMayFire {
            // alert needs to be raised
            
            // the applicable alertentry
            var applicableAlertType = currentAlertEntry.alertType
            
            // if delayInSecondsToUse > 0, then possibly we need to use another alertType
            if delayInSecondsToUse > 0, let nextAlertEntry = nextAlertEntry {
                // if start of nextAlertEntry < start of currentAlertEntry, then ad 24 hours, because it means the nextAlertEntry is actually the one of the day after
                var nextAlertEntryStartValueToUse = nextAlertEntry.start
                if nextAlertEntry.start < currentAlertEntry.start {
                    nextAlertEntryStartValueToUse += nextAlertEntryStartValueToUse + 24 * 60
                }

                // check if current time + delayInSeconds falls within timezone of nextAlertEntry
                if Date().minutesSinceMidNightLocalTime() + delayInSecondsToUse / 60 > nextAlertEntryStartValueToUse {
                    applicableAlertType = nextAlertEntry.alertType
                }
            }

            let content = makeAlarmContent(alertKind: alertKind, alertType: applicableAlertType, alertTitle: alertTitle, alertBody: alertBody,
                                           isMgDl: isMgDl)
            let includesGlucose = alertKind.includesGlucose
            let interruptionLevel = content.interruptionLevel

            // The sound
            // depending on mute override off or on, the sound will either be added to the notification content, or will be played by code here respectively - except if delayInSecondsToUse > 0, in which case we must use the sound in the notification
            //
            // soundToSet is the sound that will be played,
            // if soundToSet is nil ==> then default sound must be used,
            // if soundToSet = "" , empty string ==> no sound needs to be played
            var soundToSet = resolvedSoundFileName(for: applicableAlertType)

            // if soundToSet == nil, it means user selected the default iOS sound in the alert type, however we don't have the mp3, so if override mute is on and delayInSeconds = nil, then we need to be able to play the sound here with the soundplayer, so we set soundToSet to xdrip sound
            if soundToSet == nil && applicableAlertType.overridemute && delayInSecondsToUse == 0 {
                soundToSet = "xdripalert.aif"
            }
            
            // Experimental quiet window: only sound (and vibration) go; the alert itself is raised.
            let quietDelivery = ExperimentalQuietWindow.delivery(for: alertKind, at: Date().addingTimeInterval(TimeInterval(delayInSecondsToUse)))
            // A system alarm rings through the silent switch and a Focus (iOS 26, switched on in Reliability check). An alarm
            // type without sound and the quiet window silence it like any other sound.
            let ringsSystemAlarm = SystemAlarmPolicy.kinds.contains(alertKind) && quietDelivery.allowsSound && soundToSet != ""
                && systemAlarms.canRing(alertKind)
            // Vibrate first: the sound of an immediate alarm waits, so does what is said about it.
            let soundDelay = delayInSecondsToUse > 0 ? 0 : AlarmVibrateFirstPolicy.soundDelay(
                configured: UserDefaults.standard.alarmSoundDelaySeconds, kind: alertKind, vibrates: currentAlertEntry.alertType.vibrate,
                soundFileName: soundToSet, allowsVibration: quietDelivery.allowsVibration, ringsSystemAlarm: ringsSystemAlarm)
            if !quietDelivery.allowsSound {
                content.sound = nil
                trace("alert '%{public}@' raised without sound: quiet window", log: log, category: ConstantsLog.categoryAlertManager,
                      type: .info, alertKind.descriptionForLogging())
            } else if ringsSystemAlarm, delayInSecondsToUse == 0 {
                // The system alarm is the sound: what the app itself was playing stops and the notification stays silent.
                stopAlarmSound()
                content.sound = nil
            } else if delayInSecondsToUse == 0 {
                presentImmediateSound(alertKind: alertKind, alertType: applicableAlertType, entry: currentAlertEntry, soundFileName: soundToSet, content: content,
                                      soundDelay: soundDelay)
            } else if let soundToSet {
                if !soundToSet.isEmpty {
                    content.sound = UNNotificationSound(named: UNNotificationSoundName(soundToSet))
                }
            } else {
                content.sound = UNNotificationSound(named: UNNotificationSoundName(""))
            }

            // Spoken alarms (Settings > Alerts and notifications > Alerting): the name and the value, a moment after
            // the sound began. A system alarm rings over the app's voice, so nothing is said then.
            let spokenGlucose = includesGlucose ? lastBgReading?.unitizedString(unitIsMgDl: isMgDl) : nil
            if delayInSecondsToUse == 0, quietDelivery.allowsSound, soundToSet != "", !ringsSystemAlarm {
                speakAlarm(alertKind, glucose: spokenGlucose, after: soundDelay + ConstantsAlerts.spokenAlarmDelayInSeconds)
            }

            // create the trigger, only for notifications with delay
            var trigger: UNTimeIntervalNotificationTrigger?
            if delayInSecondsToUse > 0 {
                // set repeats to true
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(Double(delayInSecondsToUse)), repeats: true)
            }
            
            // create the notificationrequest
            let notificationRequest = UNNotificationRequest(identifier: alertKind.notificationIdentifier(), content: content, trigger: trigger)
            
            // Add Request to User Notification Center
            uNUserNotificationCenter.add(notificationRequest) { error in
                if let error = error {
                    trace("Unable to Add Notification Request %{public}@", log: self.log, category: ConstantsLog.categoryAlertManager, type: .error, error.localizedDescription)
                    if !content.attachments.isEmpty {
                        content.attachments = []
                        let fallbackNotificationRequest = UNNotificationRequest(identifier: alertKind.notificationIdentifier(), content: content, trigger: notificationRequest.trigger)
                        self.uNUserNotificationCenter.add(fallbackNotificationRequest) { fallbackError in
                            if let fallbackError = fallbackError {
                                trace("Unable to Add Notification Request without attachment %{public}@", log: self.log, category: ConstantsLog.categoryAlertManager, type: .error, fallbackError.localizedDescription)
                            } else {
                                trace("in checkAlert, added notification request without attachment for alert '%{public}@'", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging())
                            }
                        }
                    }
                } else {
                    trace("in checkAlert, added notification request for alert '%{public}@'", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging())
                }
            }
            
            if ringsSystemAlarm {
                if delayInSecondsToUse > 0 {
                    // The notification keeps its sound, in case iOS does not ring the system alarm.
                    systemAlarms.schedule(alertKind, at: Date().addingTimeInterval(TimeInterval(delayInSecondsToUse)), title: content.title,
                                          soundFileName: SystemAlarmPolicy.soundFileName(soundToSet), onFailure: nil)
                } else if !systemAlarms.isRinging(alertKind) {
                    systemAlarms.schedule(alertKind, at: Date(), title: content.title, soundFileName: SystemAlarmPolicy.soundFileName(soundToSet)) { [weak self] in
                        self?.ringWithoutSystemAlarm(alertKind: alertKind, alertType: applicableAlertType, entry: currentAlertEntry, soundFileName: soundToSet, content: content, spokenGlucose: spokenGlucose)
                    }
                }
            } else if SystemAlarmPolicy.kinds.contains(alertKind) {
                systemAlarms.cancel(alertKind)
            }

            // snooze default period, to avoid that alert goes off every minute for Libre 2, except if it's a delayed alert (for delayed alerts it looks a bit risky to me)
            if delayInSecondsToUse == 0, alertKind != .notlooping {
                trace("in checkAlert, snoozing alert '%{public}@' for %{public}@ minutes", log: log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging(), ConstantsAlerts.defaultDelayBetweenAlertsOfSameKindInMinutes.description)
                
                getSnoozeParameters(alertKind: alertKind).snooze(snoozePeriodInMinutes: ConstantsAlerts.defaultDelayBetweenAlertsOfSameKindInMinutes)
            }
            
            // if vibrate required , and if delay is nil, then vibrate
            if delayInSecondsToUse == 0, currentAlertEntry.alertType.vibrate, quietDelivery.allowsVibration {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
            // Alarm escalation: this alarm now waits for an answer
            if delayInSecondsToUse == 0 {
                AlarmEscalationStore.shared.noteRaised(kind: alertKind)
            }
            if delayInSecondsToUse == 0, let direction = SameDirectionAlertRule.direction(of: alertKind) {
                var lastFired = UserDefaults.standard.experimentalSameDirectionLastFired
                lastFired[direction] = [Double(alertKind.rawValue), Date().timeIntervalSince1970]
                UserDefaults.standard.experimentalSameDirectionLastFired = lastFired
            }
            
            // log the result
            if delayInSecondsToUse == 0 {
                trace("in checkAlert, raising alert '%{public}@'", log: log, category: ConstantsLog.categoryAlertManager, type: .info, troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: .raised)), alertKind.descriptionForLogging())
            } else {
                let delayInMinutes = Int(round(Double(delayInSecondsToUse) / 60.0))
                trace("in checkAlert, scheduling future alert '%{public}@' with a delay of %{public}@ minutes", log: log, category: ConstantsLog.categoryAlertManager, type: .info, troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: .scheduled(minutes: delayInMinutes))), alertKind.descriptionForLogging(), (Int(round(Double(delayInSecondsToUse) / 60 * 10)) / 10).description)
            }

            // check if app is allowed to send local notification and if not write info to trace
            UNUserNotificationCenter.current().getNotificationSettings { notificationSettings in

                // a time-sensitive alarm only breaks through a Focus when the system setting of the app allows it
                if interruptionLevel == .timeSensitive, notificationSettings.timeSensitiveSetting != .enabled {
                    trace("   alarm '%{public}@' is time-sensitive but the system setting is %{public}@, scheduled summary is %{public}@", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info, alertKind.descriptionForLogging(), notificationSettings.timeSensitiveSetting.traceName, notificationSettings.scheduledDeliverySetting.traceName)
                }

                switch notificationSettings.authorizationStatus {
                case .denied:
                    trace("   notificationSettings.authorizationStatus = denied", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info, troubleshooting: .standard(.alert(kindRawValue: alertKind.rawValue, activity: .notificationsDenied)))
                case .notDetermined:
                    trace("   notificationSettings.authorizationStatus = notDetermined", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info)
                case .authorized, .ephemeral:
                    break
                case .provisional:
                    trace("   notificationSettings.authorizationStatus = provisional", log: self.log, category: ConstantsLog.categoryAlertManager, type: .info)
                @unknown default:
                    trace("   notificationSettings.authorizationStatus is not recognised by this app version", log: self.log, category: ConstantsLog.categoryAlertManager, type: .error)
                }
            }
            
            return true
            
        } else {
            if !UserDefaults.standard.isMaster && UserDefaults.standard.followerBackgroundKeepAliveType == .disabled {
                trace("in checkAlert, there's no need to raise alert '%{public}@' because we're in follower mode and keep-alive is disabled", log: log, category: ConstantsLog.categoryAlertManager, type: .debug, alertKind.descriptionForLogging())
            } else {
                trace("in checkAlert, there's no need to raise alert '%{public}@'", log: log, category: ConstantsLog.categoryAlertManager, type: .debug, alertKind.descriptionForLogging())
            }
            return false
        }
    }
    
    /// The notification of an alarm: title, what the alarm screen and the expanded chart need, thumbnail, category and level.
    private func makeAlarmContent(alertKind: AlertKind, alertType: AlertType, alertTitle: String?, alertBody: String?,
                                  isMgDl: Bool) -> UNMutableNotificationContent {
        // create the content for the alert notification, set body and text, category and also attachments and userInfo dict if available
        let content = UNMutableNotificationContent()
        
        // keep not looping minimal. Other alerts keep the shared prefix, title and value format
        if let alertTitle = alertTitle, let alertBody = alertBody {
            if alertKind == .notlooping {
                content.title = alertTitle
            } else {
                content.title = alertKind.alertUrgencyType().alertTitlePrefix + " " + alertTitle.uppercased() + " " + alertBody
            }
        }
        
        let includesGlucose = alertKind.includesGlucose

        // now let's start creating the custom content
        var alertNotificationDictionary = AlertNotificationDictionary()
        
        alertNotificationDictionary.alertTitle = alertKind.alertTitle().uppercased()
        alertNotificationDictionary.alertUrgencyTypeRawValue = alertKind.alertUrgencyType().rawValue
        
        // Supply glucose values and timestamps only to alerts that use the expanded chart.
        let hoursOfBgReadingsToSend: Double = ConstantsGlucoseChartSwiftUI.hoursToShowNotificationExpanded
        
        let bgReadings = includesGlucose ? bgReadingsAccessor.getLatestBgReadings(limit: nil, fromDate: Date().addingTimeInterval(-3600 * hoursOfBgReadingsToSend), forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false) : []
        
        if bgReadings.count > 0 {
            alertNotificationDictionary.isMgDl = isMgDl
            alertNotificationDictionary.slopeOrdinal = 0
            alertNotificationDictionary.deltaValueInUserUnit = 0
            alertNotificationDictionary.urgentLowLimitInMgDl = UserDefaults.standard.urgentLowMarkValue
            alertNotificationDictionary.lowLimitInMgDl = UserDefaults.standard.lowMarkValue
            alertNotificationDictionary.urgentHighLimitInMgDl = UserDefaults.standard.urgentHighMarkValue
            alertNotificationDictionary.highLimitInMgDl = UserDefaults.standard.highMarkValue
            alertNotificationDictionary.experimentalGlucoseLine = UserDefaults.standard.experimentalGlucoseChartStyle == .line
            
            // add delta and slope if available
            if bgReadings.count > 1 {
                var previousValueInUserUnit = 0.0
                var actualValueInUserUnit = 0.0
                
                previousValueInUserUnit = bgReadings[1].finalValue.mgDlToMmol(mgDl: isMgDl)
                actualValueInUserUnit = bgReadings[0].finalValue.mgDlToMmol(mgDl: isMgDl)
                
                // if the values are in mmol/L, then round them to the nearest decimal point in order to get the same precision out of the next operation
                if !isMgDl {
                    previousValueInUserUnit = (previousValueInUserUnit * 10).rounded() / 10
                    actualValueInUserUnit = (actualValueInUserUnit * 10).rounded() / 10
                }
                
                alertNotificationDictionary.deltaValueInUserUnit = actualValueInUserUnit - previousValueInUserUnit
                
                alertNotificationDictionary.slopeOrdinal = bgReadings[0].slopeOrdinal()
            }
            
            // create a new array, append all data and then assign that to the dictionary
            var bgReadingValues: [Double] = []
            var bgReadingDatesAsDouble: [Double] = []
            
            for bgReading in bgReadings {
                bgReadingValues.append(bgReading.finalValue)
                bgReadingDatesAsDouble.append(bgReading.timeStamp.timeIntervalSince1970)
            }
            
            alertNotificationDictionary.bgReadingValues = bgReadingValues
            alertNotificationDictionary.bgReadingDatesAsDouble = bgReadingDatesAsDouble
        }
        
        // check that we can correctly serialize the dictionary data and if so, add it to the notification content
        if let userInfo = alertNotificationDictionary.asDictionary {
            content.userInfo = userInfo
        }
        // The alarm screen repeats what a predicted or persistent alarm says beyond the value.
        if let alertBody, alertKind == .predictedLow || alertKind == .predictedHigh || alertKind == .persistentHigh {
            content.userInfo[Self.alarmDetailKey] = alertBody.trimmingCharacters(in: .whitespaces)
        }
        
        // Render only for a glucose alert that will actually be submitted. A failed render
        // must omit the thumbnail rather than attach an image from an earlier reading.
        // Rendering is optional: never block a background caller waiting for the UI thread.
        if includesGlucose, !bgReadings.isEmpty, Thread.isMainThread {
            // Reuse the expanded-chart fetch, but retain the thumbnail's shorter history window.
            let thumbnailStart = Date().addingTimeInterval(-3600 * ConstantsGlucoseChartSwiftUI.hoursToShowNotificationThumbnailImage)
            let thumbnailReadings = bgReadings.filter { $0.timeStamp >= thumbnailStart }
            let chart = GlucoseChartView(glucoseChartType: .notificationImageThumbnail,
                bgReadingValues: thumbnailReadings.map(\.finalValue), bgReadingDates: thumbnailReadings.map(\.timeStamp),
                isMgDl: isMgDl, urgentLowLimitInMgDl: UserDefaults.standard.urgentLowMarkValue,
                lowLimitInMgDl: UserDefaults.standard.lowMarkValue, highLimitInMgDl: UserDefaults.standard.highMarkValue,
                urgentHighLimitInMgDl: UserDefaults.standard.urgentHighMarkValue, liveActivityType: .normal,
                hoursToShowScalingHours: nil, glucoseCircleDiameterScalingHours: nil, overrideChartHeight: nil,
                overrideChartWidth: nil, highContrast: nil)
                .experimentalPlots(.styleOnly(UserDefaults.standard.experimentalGlucoseChartStyle))
                // Keeps the picture as it was before the light theme: ImageRenderer would render it light.
                .environment(\.colorScheme, .dark)
            let imageData = thumbnailReadings.isEmpty ? nil : MainActor.assumeIsolated { ImageRenderer(content: chart).uiImage?.pngData() }
            if let imageData {
                let thumbnailURL = URL.documentsDirectory.appendingPathComponent("\(ConstantsGlucoseChartSwiftUI.filenameNotificationThumbnailImage).png")
                do {
                    try imageData.write(to: thumbnailURL)
                    content.attachments = [try UNNotificationAttachment(identifier: "thumbnail", url: thumbnailURL, options: [UNNotificationAttachmentOptionsThumbnailHiddenKey: false])]
                } catch {
                    trace("in checkAlerts, failed to create notification thumbnail: %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .error, error.localizedDescription)
                }
            }
        }

        // Every alert category requests dismissal callbacks so an explicit swipe-away can enter
        // the Activity Log. Alerts configured for snooze additionally expose the Snooze action.
        content.categoryIdentifier = alertType.snooze
            ? (includesGlucose ? snoozeCategoryIdentifier : textOnlySnoozeCategoryIdentifier)
            : dismissCategoryIdentifier

        // Time-sensitive alarms break through a Focus and the notification summary (Settings > Alerts and notifications >
        // Reliability check). Without the capability in the build iOS treats the level as active.
        content.interruptionLevel = alertKind.notificationInterruptionLevel()
        return content
    }

    // helper method used during intialization of AlertManager
    private func initAlertNotificationIdentiferArray() {
        for alertKind in AlertKind.allCases {
            guard alertKind != .notlooping, !alertKind.isSensorExpiryReminder else { continue }
            alertNotificationIdentifers.append(alertKind.notificationIdentifier())
        }
    }
    
    /// adds the alert notification categories to the existing categories
    /// - parameters:
    ///     - existingCategories : notification categories that currently exist
    private func setAlertNotificationCategories(_ existingCategories: Set<UNNotificationCategory>) {
        // create var equal to existingCategories so we can add new categories
        var mutableExistingCategories = existingCategories
        
        // create the snooze action
        let action = UNNotificationAction(identifier: snoozeActionIdentifier, title: Texts_Alerts.snooze, options: [])
        
        // create the category - add option customDismissAction, this to make sure userNotificationCenter with didReceive will be called, which in turn will stop the soundPlayer, otherwise the user would dismiss the notification but in case off override mute, the sound keeps on playing
        let generalCategory = UNNotificationCategory(identifier: snoozeCategoryIdentifier, actions: [action], intentIdentifiers: [], options: [.customDismissAction])

        // A category is still required to receive dismiss callbacks when the alert's configured type
        // does not expose a Snooze action. This changes no visible notification controls.
        let dismissCategory = UNNotificationCategory(
            identifier: dismissCategoryIdentifier,
            actions: [],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        
        // add the category to the UNUserNotificationCenter
        mutableExistingCategories.insert(UNNotificationCategory(identifier: textOnlySnoozeCategoryIdentifier, actions: [action], intentIdentifiers: [], options: [.customDismissAction]))
        mutableExistingCategories.insert(generalCategory)
        mutableExistingCategories.insert(dismissCategory)
        
        // get UNUserNotificationCenter and set new list of categories
        UNUserNotificationCenter.current().setNotificationCategories(mutableExistingCategories)
    }

    /// when user changes M5Stack related settings, then the transmitter need to get that info, add observers
    private func addObservers() {
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.snoozeAllAlertsUntilDate.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.missedReadingAlertChanged.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.notLoopingAlertChanged.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.nightscoutEnabled.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.nightscoutFollowType.rawValue, options: .new, context: nil)
    }

    private func clearNotLoopingNotifications() {
        guard protectedAlarmNotificationIdentifier != AlertKind.notlooping.notificationIdentifier() else { return }
        uNUserNotificationCenter.removeDeliveredNotifications(withIdentifiers: [AlertKind.notlooping.notificationIdentifier()])
        uNUserNotificationCenter.removePendingNotificationRequests(withIdentifiers: [AlertKind.notlooping.notificationIdentifier()])
    }

    private func notLoopingNotificationThrottleHasExpired() -> Bool {
        guard let notLoopingLastNotificationDate else { return true }

        return Date().timeIntervalSince(notLoopingLastNotificationDate) >= TimeInterval(ConstantsAlerts.defaultDelayBetweenAlertsOfSameKindInMinutes * 60)
    }

    private func resetNotLoopingNotificationThrottle() {
        notLoopingLastNotificationDate = nil
    }

    deinit {
        if let alarmConfigurationObserver { NotificationCenter.default.removeObserver(alarmConfigurationObserver) }
        if let systemAlarmStopObserver { NotificationCenter.default.removeObserver(systemAlarmStopObserver) }
        if let testAlarmObserver { NotificationCenter.default.removeObserver(testAlarmObserver) }
        ApplicationManager.shared.removeClosureToRunWhenAppWillEnterForeground(key: applicationManagerKeyStopPlayingSound)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.snoozeAllAlertsUntilDate.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.missedReadingAlertChanged.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.notLoopingAlertChanged.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.nightscoutEnabled.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.nightscoutFollowType.rawValue)
    }
}

extension AlertManager: SensorHealthOneOffAlarmRaising {}

// MARK: - System alarms

/// The system alarms of iOS 26 (AlarmKit): at most one per alarm kind, replaced when it is planned again. Calls run one
/// after another, so a cancel never overtakes the schedule it cancels. Before iOS 26 nothing happens.
final class AlarmKitCenter: SystemAlarmScheduling {
    static let shared = AlarmKitCenter()

    /// What is planned for a kind, kept so that it can be replaced and cancelled after the app was relaunched.
    private struct PlannedAlarm: Codable {
        let id: UUID
        let date: Date
        let soundFileName: String?
    }

    static let defaultsKey = "systemAlarmIds"

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var tail: Task<Void, Never>?
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryAlertManager)

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static var authorization: SystemAlarmAuthorization {
#if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            switch AlarmManager.shared.authorizationState {
            case .authorized: return .authorized
            case .denied: return .denied
            case .notDetermined: return .notDetermined
            @unknown default: return .notDetermined
            }
        }
#endif
        return .unsupported
    }

    /// Shows the system question, the first time only.
    static func requestAuthorization() async {
#if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            _ = try? await AlarmManager.shared.requestAuthorization()
        }
#endif
    }

    func canRing(_ kind: AlertKind) -> Bool {
        SystemAlarmPolicy.isEnabled(kind, defaults: defaults) && Self.authorization == .authorized
    }

    func isRinging(_ kind: AlertKind) -> Bool {
#if canImport(AlarmKit)
        if #available(iOS 26.0, *), let planned = plannedAlarm(kind) {
            return (try? AlarmManager.shared.alarms)?.contains { $0.id == planned.id && $0.state == .alerting } ?? false
        }
#endif
        return false
    }

    func schedule(_ kind: AlertKind, at date: Date, title: String, soundFileName: String?, onFailure: (() -> Void)?) {
#if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            enqueue { [self] in
                let existing = plannedAlarm(kind)
                if let existing, existing.soundFileName == soundFileName,
                   SystemAlarmPolicy.keepsPlannedAlarm(at: existing.date, wanted: date),
                   (try? AlarmManager.shared.alarms)?.contains(where: { $0.id == existing.id && $0.state == .scheduled }) == true {
                    return
                }
                // A fixed schedule must lie ahead: an alarm that is due at once rings two seconds later.
                let alarm = PlannedAlarm(id: UUID(), date: max(date, Date().addingTimeInterval(2)), soundFileName: soundFileName)
                do {
                    _ = try await AlarmManager.shared.schedule(id: alarm.id, configuration: configuration(at: alarm.date, title: title, soundFileName: soundFileName, stopKind: kind))
                    // The new alarm is in place before the old one goes, so there is never a gap without one.
                    store(alarm, for: kind)
                    if let existing { remove(existing.id) }
                    trace("planned system alarm '%{public}@' for %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .info,
                          kind.descriptionForLogging(), alarm.date.description)
                } catch {
                    // The old one must not stay: it may be due although readings have come back since.
                    store(nil, for: kind)
                    if let existing { remove(existing.id) }
                    trace("unable to plan system alarm '%{public}@': %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .error,
                          kind.descriptionForLogging(), error.localizedDescription)
                    onFailure?()
                }
            }
            return
        }
#endif
        onFailure?()
    }

    func cancel(_ kind: AlertKind) {
#if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            enqueue { [self] in
                guard let existing = plannedAlarm(kind) else { return }
                store(nil, for: kind)
                remove(existing.id)
            }
        }
#endif
    }

    /// An alarm a few seconds ahead with no alarm behind it, to try the sound from the settings screen.
    func scheduleTest(after seconds: TimeInterval, title: String, soundFileName: String? = nil) {
#if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            enqueue { [self] in
                do {
                    _ = try await AlarmManager.shared.schedule(id: UUID(), configuration: configuration(at: Date().addingTimeInterval(seconds), title: title, soundFileName: soundFileName, stopKind: nil))
                } catch {
                    trace("unable to plan the test system alarm: %{public}@", log: log, category: ConstantsLog.categoryAlertManager, type: .error, error.localizedDescription)
                }
            }
        }
#endif
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let previous = tail
        tail = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    private func allPlanned() -> [String: PlannedAlarm] {
        defaults.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode([String: PlannedAlarm].self, from: $0) } ?? [:]
    }

    private func plannedAlarm(_ kind: AlertKind) -> PlannedAlarm? {
        allPlanned()[String(kind.rawValue)]
    }

    private func store(_ alarm: PlannedAlarm?, for kind: AlertKind) {
        var all = allPlanned()
        all[String(kind.rawValue)] = alarm
        defaults.set(try? JSONEncoder().encode(all), forKey: Self.defaultsKey)
    }

#if canImport(AlarmKit)
    @available(iOS 26.0, *)
    private func remove(_ id: UUID) {
        // Stop silences an alarm that is ringing, cancel removes one that is still planned.
        if (try? AlarmManager.shared.alarms)?.contains(where: { $0.id == id && $0.state == .alerting }) == true {
            try? AlarmManager.shared.stop(id: id)
        }
        try? AlarmManager.shared.cancel(id: id)
    }

    @available(iOS 26.0, *)
    private func configuration(at date: Date, title: String, soundFileName: String?, stopKind: AlertKind?) -> AlarmManager.AlarmConfiguration<XDripAlarmMetadata> {
        let titleResource = LocalizedStringResource("\(title)")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: titleResource)
        } else {
            alert = AlarmPresentation.Alert(title: titleResource, stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"))
        }
        let attributes = AlarmAttributes<XDripAlarmMetadata>(presentation: AlarmPresentation(alert: alert), metadata: nil, tintColor: .red)
        var sound = AlertConfiguration.AlertSound.default
        // iOS 26.0 is reported to play no custom alarm sound.
        if #available(iOS 26.1, *), let soundFileName {
            sound = .named(soundFileName)
        }
        return .alarm(schedule: .fixed(date), attributes: attributes, stopIntent: stopKind.map { StopSystemAlarmIntent(kind: $0) }, sound: sound)
    }
#endif
}

#if canImport(AlarmKit)
/// AlarmKit wants a metadata type; the app has nothing to add to an alarm.
@available(iOS 26.0, *)
struct XDripAlarmMetadata: AlarmMetadata {}
#endif

// MARK: - Watch app

extension AlertManager {
    /// The enabled alarms and their snoozes, for the watch app.
    func watchAlarms(now: Date = Date()) -> [WatchAlarm] {
        AlertKind.allCases.compactMap { kind in
            let (entry, _) = alertEntriesAccessor.getCurrentAndNextAlertEntry(forAlertKind: kind, forWhen: now, alertTypesAccessor: alertTypesAccessor)
            guard !entry.isDisabled, entry.alertType.enabled else { return nil }
            let snooze = getSnoozeParameters(alertKind: kind).getSnoozeValue()
            let until = snooze.isSnoozed ? snooze.remainingSeconds.map { now.timeIntervalSince1970 + Double($0) } : nil
            return WatchAlarm(id: kind.rawValue, title: kind.shortTitle, snoozedUntil: until)
        }
    }

    /// A snooze, or its end, chosen in the watch app.
    func apply(_ command: WatchSnoozeCommand) {
        guard let rawValue = command.kind else {
            // Setting the dates is all the snooze screen does; the observer silences a ringing alarm.
            let until = command.minutes > 0 ? Date().addingTimeInterval(Double(command.minutes) * 60) : nil
            UserDefaults.standard.snoozeAllAlertsFromDate = until == nil ? nil : Date()
            UserDefaults.standard.snoozeAllAlertsUntilDate = until
            return
        }
        guard let kind = AlertKind(rawValue: rawValue) else { return }
        guard command.minutes > 0 else {
            unSnooze(alertKind: kind)
            return
        }
        answerRingingSystemAlarm(kind)
        snooze(alertKind: kind, snoozePeriodInMinutes: command.minutes, response: nil, userChosen: true)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [kind.notificationIdentifier()])
    }
}
