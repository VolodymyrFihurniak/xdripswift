import CoreBluetooth
import Foundation
import UIKit
import UserNotifications

// MARK: - AlertKind

struct NotLoopingDeviceStatus: Sendable {
    let createdAt: Date
    let lastCheckedDate: Date
    let lastLoopDate: Date

    init(createdAt: Date, lastCheckedDate: Date, lastLoopDate: Date) {
        self.createdAt = createdAt
        self.lastCheckedDate = lastCheckedDate
        self.lastLoopDate = lastLoopDate
    }

    init(deviceStatus: NightscoutDeviceStatus) {
        self.init(createdAt: deviceStatus.createdAt, lastCheckedDate: deviceStatus.lastCheckedDate, lastLoopDate: deviceStatus.lastLoopDate)
    }

    init(snapshot: NightscoutDeviceStatusSnapshot) {
        self.init(createdAt: snapshot.createdAt, lastCheckedDate: snapshot.lastCheckedDate, lastLoopDate: snapshot.lastLoopDate)
    }

    /// Rejects server dates that are too far ahead to be valid for an alert decision.
    func sanitizingFutureDates(referenceDate: Date = Date(), futureTolerance: TimeInterval = 20) -> NotLoopingDeviceStatus {
        let maximumAllowedDate = referenceDate.addingTimeInterval(futureTolerance)
        return NotLoopingDeviceStatus(
            createdAt: createdAt > maximumAllowedDate ? .distantPast : createdAt,
            lastCheckedDate: lastCheckedDate > maximumAllowedDate ? .distantPast : lastCheckedDate,
            lastLoopDate: lastLoopDate > maximumAllowedDate ? .distantPast : lastLoopDate
        )
    }
}

/// Defines the short settling period during which an initially low Dexcom battery value is not a
/// reliable indication of the battery's usable state.
struct DexcomBatteryAlertPolicy {
    /// A missing start date is treated as still inside the settling period. In particular, a G6
    /// battery response can arrive before its transmitter-time response during the first message
    /// flow. Allowing the alarm at that point would recreate the false warning this policy prevents.
    static func shouldSuppress(alertKind: AlertKind, hardwareStartDate: Date?, now: Date = Date()) -> Bool {
        // Only suppress Dexcom battery alerts. Cached battery data can remain after switching to
        // follower mode, and a missing hardware start date must not suppress unrelated alarms.
        guard alertKind == .dexcomG5BatteryLow || alertKind == .dexcomG7BatteryLow else { return false }
        guard let hardwareStartDate else { return true }
        let suppressionInterval = TimeInterval(
            ConstantsAlerts.dexcomBatteryAlertSuppressionPeriodInHours * 60 * 60
        )
        return now < hardwareStartDate.addingTimeInterval(suppressionInterval)
    }
}

/// low, high, very low, very high, ...
public enum AlertKind: Int, CaseIterable {
    // when adding alertkinds, add new cases at the end (ie 9, ...)
    // if this is done in the middle ((eg rapid rise alert might seem better positioned after veryhigh), then a database migration would be required, because the rawvalue is stored as Int16 in the coredata, namely the alertkind - and also in SnoozeParameters
    // the order of the alerts will in the uiview is determined by the initializer init(forRowAt row: Int)

    case verylow = 0
    case low = 1
    case high = 2
    case veryhigh = 3
    case missedreading = 4
    case calibration = 5
    case batterylow = 6
    case fastdrop = 7
    case fastrise = 8
    case phonebatterylow = 9
    case notlooping = 10
    /// Configuration for a transmitter-reported terminal sensor or transmitter failure.
    /// The event arrives from the active BLE peripheral and fires once through AlertManager.
    /// Recoverable sensor-health episodes never use this AlertKind.
    case sensorTransmitterFailure = 11
    /// G5, G6 and ONE retain the established long-life transmitter Voltage B alarm.
    case dexcomG5BatteryLow = 12
    /// G7, ONE+ and Stelo use the disposable-sensor Voltage B alarm.
    case dexcomG7BatteryLow = 13
    case sensorEndingSoon = 14
    case sensorExpectedExpiry = 15
    /// Experimental: the forecast reaches the alert value within the lead time set in
    /// Settings > Experimental features > Glucose prediction, while glucose is still above it.
    case predictedLow = 16
    /// Experimental (JugglucoNG PRE_HIGH): the forecast rises above the alert value within the lead
    /// time while glucose is still below it; optionally quiet while insulin on board covers the rise.
    case predictedHigh = 17
    /// Experimental (JugglucoNG PERSISTENT_HIGH): glucose has stayed above the alert value for the whole
    /// duration set in Settings > Experimental features, "the correction was not enough". Quiet while
    /// glucose falls at least 1.0 mg/dL a minute, and not held back by a snoozed High alarm.
    case persistentHigh = 18

    var isSensorExpiryReminder: Bool {
        self == .sensorEndingSoon || self == .sensorExpectedExpiry
    }

    /// Returns the single battery configuration that belongs to a configured CGM type.
    ///
    /// The three persisted battery alert kinds remain independent so their schedules, sounds and
    /// thresholds survive when the user changes CGM family. Presentation code must use this
    /// resolver instead of showing all three configurations at once.
    static func batteryAlertKind(for transmitterType: CGMTransmitterType?) -> AlertKind? {
        switch transmitterType {
        case .dexcom:
            return .dexcomG5BatteryLow
        case .dexcomG7:
            return .dexcomG7BatteryLow
        case .miaomiao, .Bubble, .Libre2, .some(.sibionics2), .some(.sibionicsGs1Pro):
            // Sibionics (and the GS1 Pro) report the standard BLE Battery Service level as a percentage.
            return .batterylow
        case .Libre2Gen2, .Libre3, .medtrumTouchCareNano, .iCan, .aiDex, .anytime, .mq, .ottai, .careSensAir, .smartGuide, .sibionicsGs3China, nil:
            // Medtrum, iCan, AiDex, Anytime, MQ, Ottai, CareSens Air, SmartGuide (a "battery low" flag only, shown on its device screen) and Sibionics GS3 China do not currently provide a battery value through TransmitterBatteryInfo.
            // With no configured CGM there is likewise no meaningful battery alarm to edit.
            return nil
        }
    }

    /// Returns the exact persisted alert kind which owns an incoming battery payload.
    ///
    /// Runtime alert evaluation deliberately uses the payload rather than the selected CGM type.
    /// This prevents a stale selection or an in-progress device change from applying a G5 threshold
    /// to G7 data, or a voltage threshold to a percentage value.
    static func batteryAlertKind(for transmitterBatteryInfo: TransmitterBatteryInfo?) -> AlertKind? {
        switch transmitterBatteryInfo {
        case .percentage:
            return .batterylow
        case .dexcom(let family, _, _, _, _, _):
            switch family {
            case .g5:
                return .dexcomG5BatteryLow
            case .g7:
                return .dexcomG7BatteryLow
            }
        case nil:
            return nil
        }
    }

    /// Defines the alarm order shown in Settings and Snooze for the configured CGM.
    /// Only the applicable battery configuration is inserted, immediately beside the other device
    /// alarms, while the inactive family configurations remain safely persisted but hidden.
    static func visibleAlertKinds(for transmitterType: CGMTransmitterType?) -> [AlertKind] {
        var kinds: [AlertKind] = [
            .verylow,
            .low,
            .predictedLow,
            .fastdrop,
            .high,
            .predictedHigh,
            .persistentHigh,
            .veryhigh,
            .fastrise,
            .missedreading,
            .notlooping,
            .calibration,
            .sensorTransmitterFailure
        ]

        if let batteryAlertKind = batteryAlertKind(for: transmitterType) {
            kinds.append(batteryAlertKind)
        }

        if SensorExpirySnapshot.supportsCurrentSource {
            let index = kinds.firstIndex(of: .sensorTransmitterFailure) ?? kinds.endIndex
            kinds.insert(contentsOf: [.sensorEndingSoon, .sensorExpectedExpiry], at: index)
        }
        kinds.append(.phonebatterylow)
        return kinds
    }

    /// The alarms Settings and Snooze list: `visibleAlertKinds` without those that cannot fire for the current source.
    static func settingsAlertKinds(hasActiveSensor: Bool, defaults: UserDefaults = .standard) -> [AlertKind] {
        let relevance = defaults.settingsRelevance
        let importsAIDStatus = defaults.dataFlowPolicy.importsStatusFromNightscout
        let receivedBattery = batteryAlertKind(for: defaults.transmitterBatteryInfo)
        return visibleAlertKinds(for: relevance.cgmTransmitterType).filter {
            relevance.showsAlarm($0, importsAIDStatus: importsAIDStatus, hasActiveSensor: hasActiveSensor, receivedBattery: receivedBattery)
        }
    }

    /// if true, then this type of alert will (if raised) create an immediate notification which will have the current reading as text - simply means there's no need to create an additional notification with the current reading
    func createsImmediateNotificationWithBGReading() -> Bool {
        switch self {
        case .low, .high, .verylow, .veryhigh, .fastdrop, .fastrise, .predictedLow, .predictedHigh, .persistentHigh:
            return true
        default:
            return false
        }
    }

    /// example, low alert needs a value = value below which alert needs to fire - there's actually no alert right now that doesn't need a value, in iosxdrip there was the iphonemuted alert, but I removed this here. Function remains, never now it might come back
    ///
    /// probably only useful in UI - named AlertKind and not AlertType because there's already an AlertType which has a different goal
    func needsAlertValue() -> Bool {
        return self != .sensorTransmitterFailure && self != .sensorExpectedExpiry
    }

    /// Failure and expiry alerts use a single entry with no daily schedule.
    func supportsAlertSchedules() -> Bool {
        return self != .sensorTransmitterFailure && !isSensorExpiryReminder
    }

    /// Failure and expiry alerts cannot be snoozed.
    func supportsSnooze() -> Bool {
        return self != .sensorTransmitterFailure && !isSensorExpiryReminder
    }
    
    /// a trigger value used for some alert types that:
    ///  - fast drop: triggerValue specifies the BG value below which the alert will trigger
    ///  - fast rise: triggerValue specifies the BG value above which the alert will trigger
    func needsAlertTriggerValue() -> Bool {
        switch self {
        case .fastdrop, .fastrise:
            return true
        default:
            return false
        }
    }
    
    /// if value is a bg value, return true
    /// will only be useful in UI
    func valueIsABgValue() -> Bool {
        switch self {
        case .low, .high, .verylow, .veryhigh, .fastdrop, .fastrise, .predictedLow, .predictedHigh, .persistentHigh:
            return true
        default:
            return false
        }
    }
    
    /// if the trigger value is a bg value, return true
    /// will only be useful in UI
    func triggervalueIsABgValue() -> Bool {
        switch self {
        case .fastdrop, .fastrise:
            return true
        default:
            return false
        }
    }
    
    /// at initial startup, a default alertentry will be created for every kind of alert. This function defines the default value to be used
    func defaultAlertValue() -> Int {
        switch self {
        case .low, .predictedLow:
            return ConstantsDefaultAlertLevels.low
        case .high, .predictedHigh, .persistentHigh:
            return ConstantsDefaultAlertLevels.high
        case .verylow:
            return ConstantsDefaultAlertLevels.veryLow
        case .veryhigh:
            return ConstantsDefaultAlertLevels.veryHigh
        case .missedreading:
            return ConstantsDefaultAlertLevels.missedReading
        case .calibration:
            return ConstantsDefaultAlertLevels.calibration
        case .batterylow:
            if let transmitterType = UserDefaults.standard.cgmTransmitterType {
                return transmitterType.defaultBatteryAlertLevel()
            } else {
                return ConstantsDefaultAlertLevels.defaultBatteryAlertLevelMiaoMiao
            }
        case .dexcomG5BatteryLow:
            return ConstantsDefaultAlertLevels.defaultBatteryAlertLevelDexcomG5
        case .dexcomG7BatteryLow:
            return ConstantsDefaultAlertLevels.defaultBatteryAlertLevelDexcomG7
        case .fastdrop:
            return ConstantsDefaultAlertLevels.fastdrop
        case .fastrise:
            return ConstantsDefaultAlertLevels.fastrise
        case .phonebatterylow:
            return ConstantsDefaultAlertLevels.defaultBatteryAlertLevelPhone
        case .notlooping:
            return ConstantsDefaultAlertLevels.notLooping
        case .sensorEndingSoon:
            return 24
        case .sensorTransmitterFailure, .sensorExpectedExpiry:
            return 0
        }
    }

    /// default enabled state for newly introduced alert kinds.
    func defaultIsDisabled() -> Bool {
        switch self {
        case .notlooping, .sensorEndingSoon, .sensorExpectedExpiry, .predictedLow, .predictedHigh, .persistentHigh:
            return true
        default:
            return false
        }
    }
    
    /// at initial startup, a default alertentry will be created for every kind of alert. This function defines the default trigger value to be used if needed
    func defaultAlertTriggerValue() -> Int {
        switch self {
        case .fastdrop:
            return ConstantsDefaultAlertLevels.fastdropTriggerValue
        case .fastrise:
            return ConstantsDefaultAlertLevels.fastriseTriggerValue
        default:
            return 0
        }
    }
    
    /// description of the alert to be used for logging
    func descriptionForLogging() -> String {
        switch self {
        case .low:
            return "low"
        case .high:
            return "high"
        case .verylow:
            return "verylow"
        case .veryhigh:
            return "veryhigh"
        case .missedreading:
            return "missedreading"
        case .calibration:
            return "calibration"
        case .batterylow:
            return "batterylow"
        case .dexcomG5BatteryLow:
            return "dexcomG5BatteryLow"
        case .dexcomG7BatteryLow:
            return "dexcomG7BatteryLow"
        case .fastdrop:
            return "fastdrop"
        case .fastrise:
            return "fastrise"
        case .phonebatterylow:
            return "phonebatterylow"
        case .notlooping:
            return "notlooping"
        case .sensorTransmitterFailure:
            return "sensorTransmitterFailure"
        case .sensorEndingSoon:
            return "sensorEndingSoon"
        case .sensorExpectedExpiry:
            return "sensorExpectedExpiry"
        case .predictedLow:
            return "predictedlow"
        case .predictedHigh:
            return "predictedhigh"
        case .persistentHigh:
            return "persistenthigh"
        }
    }
    
    /// How far past its alarm value glucose must be before a Low or High episode counts as over.
    /// Without the margin a value hovering on the limit would end the snooze again and again.
    static let episodeResolvedMarginMgDl = 9.0

    /// Whether a level alarm's episode is over: glucose is back on the safe side of the alarm
    /// value by the margin. nil for alarms that are not about a glucose level.
    static func episodeIsResolved(kind: AlertKind, valueMgDl: Double, thresholdMgDl: Double) -> Bool? {
        guard valueMgDl > 0 else { return nil }
        switch kind {
        case .low, .verylow: return valueMgDl >= thresholdMgDl + episodeResolvedMarginMgDl
        case .high, .veryhigh: return valueMgDl <= thresholdMgDl - episodeResolvedMarginMgDl
        default: return nil
        }
    }

    /// A trend alarm fires on entering its condition and not again while the condition holds.
    /// - returns: whether to fire now, and whether the episode is running afterwards
    static func trendEpisode(conditionMet: Bool, episodeRunning: Bool) -> (fire: Bool, episodeRunning: Bool) {
        guard conditionMet else { return (false, false) }
        return (!episodeRunning, true)
    }

    /// Falling by at least 0.5 mg/dL a minute (JugglucoNG's flat-arrow limit) between two readings
    /// at most 5 minutes (+10 s) apart.
    static func isFalling(newest: (date: Date, mgDl: Double), previous: (date: Date, mgDl: Double)) -> Bool {
        let minutes = newest.date.timeIntervalSince(previous.date) / 60
        guard minutes > 0, minutes <= 5 + 10.0 / 60, newest.mgDl > 0, previous.mgDl > 0 else { return false }
        return (previous.mgDl - newest.mgDl) / minutes >= 0.5
    }

    /// verify if alert needs to be fired or not.
    ///
    /// The caller of this function must have checked already checked that lastBgReading is recent and that it has a running sensor - and that calibration is also for the last sensor
    ///
    /// Not every input parameter will be used, depending on the alertKind. For example, alertKind .calibration will not use the lastBgReading, it will use the lastCalibration
    ///
    /// - parameters:
    ///     - currentAlertEntry : the currently applicable AlertEntry, meaning for the actual time of the day
    ///     - nextAlertEntry : the next applicable AlertEntry, ie the one that comes after currentAlertEntry
    ///     - lastBgReading : should be reading for the currently active sensor with calculated value != 0
    ///     - lastButOneBgReading : should als be for the currently active sensor with calculated value != 0, it is only there to be able to calculate the unitizedDeltaString for the alertBody
    ///     - lastCalibration : is to allow to raise a calibration alert
    ///     - transmitterBatteryInfo : is to allow to raise a battery level alert
    /// - returns:
    ///     - bool : If the bool is false, then there's no need to raise an alert.
    ///     - alertbody : AlertBody, AlertTitle and delay are used if an alert needs to be raised for the notification.
    ///     - alerttitle : AlertBody, AlertTitle and delay are used if an alert needs to be raised for the notification.
    ///     - delayInSeconds : If delayInSeconds not nil and > 0 or if delayInSeconds is nil, then the alert will be a future planned Alert. This will only be applicable to missed reading alerts.
    /// - parameter recentReadings: oldest first, for the experimental GDH fast-change rule; nil keeps
    ///   xDrip's two-reading rule for Fast Drop and Fast Rise. Persistent High needs the last
    ///   `PersistentHighAlert.history` of readings and never fires without them.
    func alertNeeded(currentAlertEntry: AlertEntry, nextAlertEntry: AlertEntry?, lastBgReading: BgReading?, _ lastButOneBgReading: BgReading?, lastCalibration: Calibration?, transmitterBatteryInfo: TransmitterBatteryInfo?, deviceStatus: NotLoopingDeviceStatus? = nil, forecast: [GlucosePredictionPoint]? = nil, recentReadings: [(date: Date, mgDl: Double)]? = nil) -> (alertNeeded: Bool, alertBody: String?, alertTitle: String?, delayInSeconds: Int?) {
        if (self == .fastdrop || self == .fastrise), let recentReadings, let lastBgReading {
            guard currentAlertEntry.alertType.enabled, lastBgReading.finalValue > 0 else { return (false, nil, nil, nil) }
            let falling = self == .fastdrop
            let run = GDHDeltaRun.runLength(recentReadings, thresholdMgDl: Double(currentAlertEntry.value), falling: falling)
            let border = Double(currentAlertEntry.triggerValue)
            let pastBorder = falling ? lastBgReading.finalValue < border : lastBgReading.finalValue > border
            guard run >= UserDefaults.standard.experimentalDeltaRunCount, pastBorder else { return (false, nil, nil, nil) }
            return (true, createAlertBodyForBgReadingAlerts(bgReading: lastBgReading, alertKind: self), createAlertTitleForBgReadingAlerts(alertKind: self), nil)
        }
        // Not all input parameters in the closure are needed for every type of alert. - this is to make it generic
        
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        
        switch self {
        case .predictedLow:
            if !currentAlertEntry.alertType.enabled { return (false, nil, nil, nil) }
            guard let lastBgReading = lastBgReading, lastBgReading.finalValue > 0, let forecast = forecast,
                  let crossing = PredictedLowAlert.crossing(forecast: forecast, currentMgDl: lastBgReading.finalValue,
                                                            thresholdMgDl: VehicleMode.lowAlarmValueMgDl(for: self, entryValue: Double(currentAlertEntry.value)),
                                                            leadMinutes: UserDefaults.standard.experimentalPredictedLowLeadMinutes)
            else { return (false, nil, nil, nil) }
            let body = createAlertBodyForBgReadingAlerts(bgReading: lastBgReading, alertKind: self) + " → "
                + crossing.mgDl.mgDlToMmolAndToString(mgDl: isMgDl)
                + " " + String(format: Texts_Alerts.predictedLowInMinutes, crossing.minutes)
            return (true, body, createAlertTitleForBgReadingAlerts(alertKind: self), nil)

        case .predictedHigh:
            if !currentAlertEntry.alertType.enabled { return (false, nil, nil, nil) }
            guard let lastBgReading = lastBgReading, lastBgReading.finalValue > 0, let forecast = forecast,
                  let crossing = PredictedHighAlert.crossing(forecast: forecast, currentMgDl: lastBgReading.finalValue,
                                                             thresholdMgDl: Double(currentAlertEntry.value),
                                                             leadMinutes: UserDefaults.standard.experimentalPredictedHighLeadMinutes)
            else { return (false, nil, nil, nil) }
            let body = createAlertBodyForBgReadingAlerts(bgReading: lastBgReading, alertKind: self) + " → "
                + crossing.mgDl.mgDlToMmolAndToString(mgDl: isMgDl)
                + " " + String(format: Texts_Alerts.predictedLowInMinutes, crossing.minutes)
            return (true, body, createAlertTitleForBgReadingAlerts(alertKind: self), nil)

        case .persistentHigh:
            if !currentAlertEntry.alertType.enabled { return (false, nil, nil, nil) }
            guard let lastBgReading = lastBgReading, lastBgReading.finalValue > 0, let recentReadings = recentReadings,
                  let minutes = PersistentHighAlert.minutesAbove(recentReadings, thresholdMgDl: Double(currentAlertEntry.value),
                                                                 durationMinutes: UserDefaults.standard.experimentalPersistentHighMinutes)
            else { return (false, nil, nil, nil) }
            let body = createAlertBodyForBgReadingAlerts(bgReading: lastBgReading, alertKind: self)
                + " " + String(format: Texts_Alerts.persistentHighForMinutes, minutes)
            return (true, body, createAlertTitleForBgReadingAlerts(alertKind: self), nil)

        case .low, .verylow:
            // if alertEntry not enabled, return false
            if !currentAlertEntry.alertType.enabled { return (false, nil, nil, nil) }
                
            if let lastBgReading = lastBgReading {
                // first check if lastBgReading not nil and calculatedValue > 0.0, never know that it's not been checked by caller
                if lastBgReading.finalValue == 0.0 { return (false, nil, nil, nil) }
                // now do the actual check if alert is applicable or not
                // Vehicle mode (after xDrip+): while driving, with the option on, the limit is 18 mg/dL higher.
                let limit = VehicleMode.lowAlarmValueMgDl(for: self, entryValue: Double(currentAlertEntry.value))
                if lastBgReading.finalValue.bgValueRounded(mgDl: isMgDl) < limit.bgValueRounded(mgDl: isMgDl) {
                    return (true, createAlertBodyForBgReadingAlerts(bgReading: lastBgReading, alertKind: self), createAlertTitleForBgReadingAlerts(alertKind: self), nil)
                } else { return (false, nil, nil, nil) }
            } else { return (false, nil, nil, nil) }
            
        case .high, .veryhigh:
            // if alertEntry not enabled, return false
            if !currentAlertEntry.alertType.enabled { return (false, nil, nil, nil) }
            // Experimental (JugglucoNG): the high alarm stays quiet while glucose is already falling
            // by at least 0.5 mg/dL a minute between readings at most 5 minutes apart. Very high
            // always alarms.
            if self == .high, UserDefaults.standard.experimentalMuteHighWhileFalling,
               let lastBgReading = lastBgReading, let lastButOneBgReading = lastButOneBgReading,
               AlertKind.isFalling(newest: (lastBgReading.timeStamp, lastBgReading.finalValue),
                                   previous: (lastButOneBgReading.timeStamp, lastButOneBgReading.finalValue)) {
                return (false, nil, nil, nil)
            }
                
            if let lastBgReading = lastBgReading {
                // first check if calculatedValue > 0.0, never know that it's not been checked by caller
                if lastBgReading.finalValue == 0.0 { return (false, nil, nil, nil) }
                // now do the actual check if alert is applicable or not
                if lastBgReading.finalValue.bgValueRounded(mgDl: isMgDl) > Double(currentAlertEntry.value).bgValueRounded(mgDl: isMgDl) {
                    return (true, createAlertBodyForBgReadingAlerts(bgReading: lastBgReading, alertKind: self), createAlertTitleForBgReadingAlerts(alertKind: self), nil)
                } else { return (false, nil, nil, nil) }
            } else { return (false, nil, nil, nil) }
            
        case .fastdrop:
            // if alertEntry not enabled, return false
            if !currentAlertEntry.alertType.enabled { return (false, nil, nil, nil) }

            if let lastBgReading = lastBgReading, let lastButOneBgReading = lastButOneBgReading {
                // lastbut one reading and last reading shoud be maximum 5 minutes apart (+10 seconds to give some margin!)
                if (lastBgReading.timeStamp.timeIntervalSince(lastButOneBgReading.timeStamp)) < (5 * 60 + 10) {
                    // first check if calculatedValue > 0.0, never know that it's not been checked by caller
                    if lastBgReading.finalValue == 0.0 || lastButOneBgReading.finalValue == 0.0 { return (false, nil, nil, nil) }
                    // now do the actual check if alert is applicable or not. As this is fast drop, we'll only fire when *under* the trigger value
                    if (lastButOneBgReading.finalValue.bgValueRounded(mgDl: isMgDl) - lastBgReading.finalValue.bgValueRounded(mgDl: isMgDl) > Double(currentAlertEntry.value).bgValueRounded(mgDl: isMgDl)) && (lastBgReading.finalValue.bgValueRounded(mgDl: isMgDl) < Double(currentAlertEntry.triggerValue).bgValueRounded(mgDl: isMgDl)) {
                            return (true, createAlertBodyForBgReadingAlerts(bgReading: lastBgReading, alertKind: self), createAlertTitleForBgReadingAlerts(alertKind: self), nil)
                    } else { return (false, nil, nil, nil) }
                } else { return (false, nil, nil, nil) }
            } else { return (false, nil, nil, nil) }

        case .fastrise:
            // if alertEntry not enabled, return false
            if !currentAlertEntry.alertType.enabled { return (false, nil, nil, nil) }

            if let lastBgReading = lastBgReading, let lastButOneBgReading = lastButOneBgReading {
                // lastbut one reading and last reading shoud be maximum 5 minutes apart (+10 seconds to give some margin!)
                if (lastBgReading.timeStamp.timeIntervalSince(lastButOneBgReading.timeStamp)) < (5 * 60 + 10) {
                    // first check if calculatedValue > 0.0, never know that it's not been checked by caller
                    if lastBgReading.finalValue == 0.0 || lastButOneBgReading.finalValue == 0.0 { return (false, nil, nil, nil) }
                    // now do the actual check if alert is applicable or not. As this is fast rise, we'll only fire when *over* the trigger value
                    if lastBgReading.finalValue.bgValueRounded(mgDl: isMgDl) - lastButOneBgReading.finalValue.bgValueRounded(mgDl: isMgDl) > Double(currentAlertEntry.value).bgValueRounded(mgDl: isMgDl) && (lastBgReading.finalValue.bgValueRounded(mgDl: isMgDl) > Double(currentAlertEntry.triggerValue).bgValueRounded(mgDl: isMgDl)) {
                            return (true, createAlertBodyForBgReadingAlerts(bgReading: lastBgReading, alertKind: self), createAlertTitleForBgReadingAlerts(alertKind: self), nil)
                        } else { return (false, nil, nil, nil) }
                } else { return (false, nil, nil, nil) }
            } else { return (false, nil, nil, nil) }

        case .missedreading:
            // if no valid lastbgreading then there's definitely no need to plan an alert
            guard let lastBgReading = lastBgReading else { return (false, nil, nil, nil) }
            
            // this will be the delay of the planned notification, in seconds
            var delayToUseInSeconds: Int?
            
            // calculate time since last reading in minutes
            let timeSinceLastReadingInMinutes = Int((Date().toMillisecondsAsDouble() - lastBgReading.timeStamp.toMillisecondsAsDouble())/1000/60)
            
            // first check if currentalertEntry has an enabled alerttype
            if currentAlertEntry.alertType.enabled {
                // delay to use in the alert is value in the alertEntry - time since last reading in minutes
                delayToUseInSeconds = (Int(currentAlertEntry.value) - timeSinceLastReadingInMinutes) * 60
                
                // check now if there's a next alert entry , and if so, check if the alert time would be in the time period of that next alert, and if it's not enabled,  if so then no alert will not be scheduled
                if let nextAlertEntry = nextAlertEntry {
                    // if start of nextAlertEntry < start of currentAlertEntry, then ad 24 hours, because it means the nextAlertEntry is actually the one of the day after
                    var nextAlertEntryStartValueToUse = nextAlertEntry.start
                    if nextAlertEntry.start < currentAlertEntry.start {
                        nextAlertEntryStartValueToUse += 24 * 60
                    }
                    
                    if !nextAlertEntry.alertType.enabled {
                        // calculate when alert would fire and check if >= nextAlertEntry.start , if so don't plan an alert
                        if Date().minutesSinceMidNightLocalTime() + delayToUseInSeconds!/60 >= nextAlertEntryStartValueToUse {
                            // no need to plan a missed reading alert
                            return (false, nil, nil, nil)
                        }
                        
                    } else {
                        // next alertentry is enabled, maybe the missed reading alert value is higher
                        if nextAlertEntry.value > currentAlertEntry.value && Date().minutesSinceMidNightLocalTime() + delayToUseInSeconds!/60 > nextAlertEntryStartValueToUse {
                            delayToUseInSeconds = (Int(nextAlertEntry.value) - timeSinceLastReadingInMinutes) * 60
                        }
                    }
                }
                    
                // there's no nextAlertEntry, use the already calculated value for delayToUseInSeconds based on currentAlertEntry
                return (true, "", Texts_Alerts.missedReadingAlertTitle, delayToUseInSeconds)
                
            } else {
                // current alertEntry is not enabled but maybe the next one is and it's enabled
                if let nextAlertEntry = nextAlertEntry, nextAlertEntry.alertType.enabled {
                    // earliest expiry of alert should be time that nextAlertEntry is valid
                    // if the diff between that time and time of latestreading is less than nextAlertEntry.value, then we set actual delay to nextAlertEntry.value
                    
                    // start with maximum value
                    delayToUseInSeconds = (Int(nextAlertEntry.value) - timeSinceLastReadingInMinutes) * 60 // usually timeSinceLastReadingInMinutes will be 0 because this code is executed immediately after having received a reading
                    
                    // if start of nextAlertEntry < start of currentAlertEntry, then ad 24 hours, because it means the nextAlertEntry is actually the one of the day after
                    var nextAlertEntryStartValueToUse = nextAlertEntry.start
                    if nextAlertEntry.start < currentAlertEntry.start {
                        nextAlertEntryStartValueToUse += 24 * 60
                    }
                    
                    // if this would be before start of nextAlertEntry then increase the delay
                    var minutesSinceMidnightOfExpirtyTime = Date(timeInterval: TimeInterval(Double(delayToUseInSeconds!)), since: lastBgReading.timeStamp).minutesSinceMidNightLocalTime()
                    if minutesSinceMidnightOfExpirtyTime < Date().minutesSinceMidNightLocalTime() {
                        minutesSinceMidnightOfExpirtyTime += 24 * 60
                    }
                    let diffInMinutes = Int(nextAlertEntryStartValueToUse) - minutesSinceMidnightOfExpirtyTime
                    if diffInMinutes > 0 {
                        delayToUseInSeconds = delayToUseInSeconds! + diffInMinutes * 60
                    }
                    
                    return (true, "", Texts_Alerts.missedReadingAlertTitle, delayToUseInSeconds)
                    
                } else {
                    // none of alertentries enables missed reading, nothing to plan
                    return (false, nil, nil, nil)
                }
            }

        case .calibration:
            // if alertEntry not enabled, return false
            // if lastCalibration == nil then also no need to create an alert, could be an oop web enabled transmitter
            if !currentAlertEntry.alertType.enabled || lastCalibration == nil { return (false, nil, nil, nil) }
                                
            // if lastCalibration not nil, check the timestamp and check if delay > value (in hours)
            if abs(lastCalibration!.timeStamp.timeIntervalSinceNow) > TimeInterval(Double(currentAlertEntry.value) * 3600.0) {
                return (true, "", Texts_Alerts.calibrationNeededAlertTitle, nil)
            }
            return (false, nil, nil, nil)
            
        case .batterylow, .dexcomG5BatteryLow, .dexcomG7BatteryLow:
            // if alertEntry not enabled, return false
            if !currentAlertEntry.alertType.enabled { return (false, nil, nil, nil) }
                
            // if transmitterBatteryInfo is nil, return false
            guard let transmitterBatteryInfo = transmitterBatteryInfo else { return (false, nil, nil, nil) }
                
            // Each persisted alert kind owns exactly one unit and battery family. Reject a battery
            // from every other family so the percentage, G5 and G7 alarms cannot all fire for the
            // same packet.
            let batteryLevelToCheck = matchingBatteryLevel(from: transmitterBatteryInfo)

            if let batteryLevelToCheck = batteryLevelToCheck, currentAlertEntry.value > batteryLevelToCheck {
                return (true, "", alertTitle(), nil)
            }
                
            return (false, nil, nil, nil)

        case .phonebatterylow:
            // if alertEntry not enabled, return false
            if !currentAlertEntry.alertType.enabled { return (false, nil, nil, nil) }
            
            // Create battery info similar to transmitter battery info
            let device = UIDevice.current
            device.isBatteryMonitoringEnabled = true

            // The user has already taken the required action when the phone is connected to power,
            // so don't raise a low phone battery alert while it is charging or fully charged.
            // https://developer.apple.com/documentation/uikit/uidevice/batterystate-swift.enum
            if device.batteryState == .charging || device.batteryState == .full {
                return (false, nil, nil, nil)
            }

            // Apple returns a negative battery level when the value is unavailable. Ignore it to
            // avoid incorrectly treating an unknown level as an extremely low battery.
            let batteryLevel = device.batteryLevel
            guard batteryLevel >= 0 else { return (false, nil, nil, nil) }

            let phoneBatteryLevel = Int(batteryLevel * 100)
            
            // Check if battery level is below threshold, similar to transmitter check
            if currentAlertEntry.value > phoneBatteryLevel {
                return (true, "", Texts_Alerts.phoneBatteryLowAlertTitle, nil)
            }
            
            return (false, nil, nil, nil)

        case .notlooping:
            guard currentAlertEntry.alertType.enabled, let deviceStatus else { return (false, nil, nil, nil) }

            let alertValue = Int(currentAlertEntry.value)
            let threshold = TimeInterval(Double(alertValue) * 60.0)
            let now = Date()
            let freshnessBoundary = now.addingTimeInterval(-threshold)
            guard deviceStatus.lastCheckedDate > freshnessBoundary,
                  deviceStatus.createdAt > freshnessBoundary else {
                return (false, nil, nil, nil)
            }

            if deviceStatus.lastLoopDate == .distantPast {
                return (true, "", Texts_Alerts.notLoopingAlertTitle, nil)
            } else {
                let secondsSinceLastLoop = now.timeIntervalSince(deviceStatus.lastLoopDate)
                guard secondsSinceLastLoop >= threshold else { return (false, nil, nil, nil) }
            }

            return (true, "", Texts_Alerts.notLoopingAlertTitle, nil)

        case .sensorTransmitterFailure, .sensorEndingSoon, .sensorExpectedExpiry:
            // Expiry reminders are scheduled independently of glucose checks.
            // Terminal failures are pushed by the active CGM peripheral. They are not found by the
            // normal value and schedule checks. AlertManager reads this kind's enabled state and
            // assigned Alert Type only when SensorHealthIssueManager passes the event across.
            return (false, nil, nil, nil)
        }
    }

    /// Returns a level only when this alert kind owns the supplied battery representation.
    /// Keeping this routing independent from Core Data makes it directly testable and prevents a
    /// later alert refactor from reintroducing duplicate G5/G7/percentage notifications.
    func matchingBatteryLevel(from transmitterBatteryInfo: TransmitterBatteryInfo) -> Int? {
        switch transmitterBatteryInfo {
        case .percentage(let percentage):
            return self == .batterylow ? percentage : nil

        case .dexcom(let family, _, let voltageB, _, _, _):
            switch (self, family) {
            case (.dexcomG5BatteryLow, .g5), (.dexcomG7BatteryLow, .g7):
                // Dexcom uses zero while a real Voltage B value is unavailable. The battery UI
                // already presents this as unknown, so the alert must not interpret it as an
                // exceptionally low battery. Negative protocol values are likewise invalid.
                return voltageB > 0 ? voltageB : nil
            default:
                return nil
            }
        }
    }
    
    /// returns notification identifier for local notifications, for specific alertKind.
    func notificationIdentifier() -> String {
        switch self {
        case .low:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.lowAlert
        case .high:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.highAlert
        case .verylow:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.veryLowAlert
        case .veryhigh:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.veryHighAlert
        case .missedreading:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.missedReadingAlert
        case .calibration:
            return ConstantsNotifications.NotificationIdentifiersForCalibration.subsequentCalibrationRequest
        case .batterylow:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.batteryLow
        case .dexcomG5BatteryLow:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.dexcomG5BatteryLow
        case .dexcomG7BatteryLow:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.dexcomG7BatteryLow
        case .fastdrop:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.fastDropAlert
        case .fastrise:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.fastRiseAlert
        case .phonebatterylow:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.phoneBatteryLow
        case .notlooping:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.notLoopingAlert
        case .sensorTransmitterFailure:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.sensorTransmitterFailure
        case .sensorEndingSoon:
            return "sensorExpiry.endingSoon"
        case .sensorExpectedExpiry:
            return "sensorExpiry.expectedExpiry"
        case .predictedLow:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.predictedLowAlert
        case .predictedHigh:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.predictedHighAlert
        case .persistentHigh:
            return ConstantsNotifications.NotificationIdentifiersForAlerts.persistentHighAlert
        }
    }
    
    /// to be used in when name of alert needs be shown, eg pickerview, or in list of alert setings
    func alertTitle() -> String {
        switch self {
        case .low:
            return Texts_Alerts.lowAlertTitle
        case .high:
            return Texts_Alerts.highAlertTitle
        case .verylow:
            return Texts_Alerts.veryLowAlertTitle
        case .veryhigh:
            return Texts_Alerts.veryHighAlertTitle
        case .missedreading:
            return Texts_Alerts.missedReadingAlertTitle
        case .calibration:
            return Texts_Alerts.calibrationNeededAlertTitle
        case .batterylow, .dexcomG5BatteryLow, .dexcomG7BatteryLow:
            // Settings exposes one active-family battery alarm. Keep its visible name short and
            // stable while logging and notification identifiers retain the internal family.
            return Texts_Alerts.batteryLowAlertTitle
        case .fastdrop:
            return Texts_Alerts.fastDropTitle
        case .fastrise:
            return Texts_Alerts.fastRiseTitle
        case .phonebatterylow:
            return Texts_Alerts.phoneBatteryLowAlertTitle
        case .notlooping:
            return Texts_Alerts.notLoopingAlertTitle
        case .sensorTransmitterFailure:
            return Texts_Alerts.sensorTransmitterFailureAlertTitle
        case .sensorEndingSoon:
            return Texts_Alerts.sensorEndingSoon
        case .sensorExpectedExpiry:
            return Texts_Alerts.sensorExpectedExpiry
        case .predictedLow:
            return Texts_Alerts.predictedLowAlertTitle
        case .predictedHigh:
            return Texts_Alerts.predictedHighAlertTitle
        case .persistentHigh:
            return Texts_Alerts.persistentHighAlertTitle
        }
    }

    /// Returns the alert title used while configuring or snoozing an alert.
    ///
    /// Only one transmitter battery alarm is visible at a time, but the family suffix makes it
    /// immediately clear which independently persisted threshold is being edited. Percentage-based
    /// transmitters keep the normal title because they do not share the Dexcom voltage settings.
    func configurationTitle() -> String {
        alertTitle() + configurationFamilySuffix()
    }

    /// Identifies the independently persisted Dexcom threshold wherever a short settings label is
    /// otherwise ambiguous. Other alerts do not need a family suffix.
    func configurationFamilySuffix() -> String {
        switch self {
        case .dexcomG5BatteryLow:
            return " (G6)"
        case .dexcomG7BatteryLow:
            return " (G7)"
        default:
            return ""
        }
    }

    /// A concise, independently localized title for the large snooze presentation.
    /// Other alert kinds already have compact titles and can keep their normal name.
    func largeSnoozeTitle() -> String {
        switch self {
        case .low:
            return Texts_Alerts.lowSnoozeTitle
        case .high:
            return Texts_Alerts.highSnoozeTitle
        case .verylow:
            return Texts_Alerts.veryLowSnoozeTitle
        case .veryhigh:
            return Texts_Alerts.veryHighSnoozeTitle
        case .fastdrop:
            return Texts_Alerts.fastDropSnoozeTitle
        case .fastrise:
            return Texts_Alerts.fastRiseSnoozeTitle
        default:
            return alertTitle()
        }
    }
    
    /// for UI, when value is requested, text should show also the unit (eg mgdl, mmol, minutes, days ...)
    /// What is this text ?
    func valueUnitText(transmitterType: CGMTransmitterType?) -> String {
        switch self {
        case .verylow, .low, .high, .veryhigh, .fastdrop, .fastrise, .predictedLow, .predictedHigh, .persistentHigh:
            return UserDefaults.standard.bloodGlucoseUnitIsMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        case .missedreading, .notlooping:
            return Texts_Common.minutes
        case .calibration, .sensorEndingSoon:
            return Texts_Common.hours
        case .batterylow:
            if let transmitterType = transmitterType {
                return transmitterType.batteryUnit()
            } else {
                return "" // even though 20 is used as default alert level (assuming 20%) give as default value empty string
            }
        case .dexcomG5BatteryLow, .dexcomG7BatteryLow:
            // Dexcom packets store Voltage B in 10 mV units, but Settings presents real mV.
            return "mV"
        case .phonebatterylow:
            return "%"
        case .sensorTransmitterFailure, .sensorExpectedExpiry:
            return ""
        }
    }

    /// Converts a persisted alert value into the unit shown to the user.
    /// Dexcom values remain stored in their native 10 mV unit so alert comparisons can use the
    /// packet value directly without conversion or rounding at the safety-critical firing point.
    func displayedAlertValue(fromStoredValue value: Int) -> Int {
        switch self {
        case .dexcomG5BatteryLow, .dexcomG7BatteryLow:
            return DexcomBatteryStatus.millivolts(fromRawVoltage: value)
        default:
            return value
        }
    }

    /// True for each persisted transmitter/sensor battery configuration, but not the phone battery.
    var isTransmitterBatteryAlert: Bool {
        switch self {
        case .batterylow, .dexcomG5BatteryLow, .dexcomG7BatteryLow:
            return true
        default:
            return false
        }
    }

    /// Converts a value entered in Settings back to the persisted comparison unit.
    /// Dexcom thresholds must be a whole 10 mV step because that is the packet resolution.
    func storedAlertValue(fromDisplayedValue value: Double) -> Int? {
        guard value.isFinite else { return nil }

        switch self {
        case .sensorEndingSoon:
            guard value.rounded() == value, (1...48).contains(value) else { return nil }
            return Int(value)
        case .dexcomG5BatteryLow, .dexcomG7BatteryLow:
            guard value.rounded() == value else { return nil }
            let integerValue = Int(value)
            guard integerValue > 0, integerValue % 10 == 0 else { return nil }
            return integerValue / 10
        default:
            // Preserve the existing behaviour for glucose and percentage inputs: conversion to the
            // Int16 persistence unit truncates any fractional remainder after validation.
            return Int(value)
        }
    }
    
    /// this categorizes the different alert types into an AlertUrgencyType. Used for deciding how to display the UI and notification content
    /// - Returns: the type of alert (i.e. if urgent, notUrgent etc)
    func alertUrgencyType() -> AlertUrgencyType {
        switch self {
        case .verylow, .veryhigh, .fastdrop:
            return .urgent
        case .low, .high, .fastrise, .notlooping, .predictedLow, .predictedHigh, .persistentHigh:
            return .warning
        default:
            return .normal
        }
    }
}

// MARK: - Plain words for the alarm lists

extension AlertKind {
    /// The name without the word "alarm", for lists where every row is one.
    var shortTitle: String {
        switch self {
        case .verylow: return Texts_Alerts.shortVeryLow
        case .low: return Texts_Alerts.shortLow
        case .high: return Texts_Alerts.shortHigh
        case .veryhigh: return Texts_Alerts.shortVeryHigh
        case .fastdrop: return Texts_Alerts.shortFastDrop
        case .fastrise: return Texts_Alerts.shortFastRise
        case .predictedLow: return Texts_Alerts.shortPredictedLow
        case .predictedHigh: return Texts_Alerts.shortPredictedHigh
        case .persistentHigh: return Texts_Alerts.shortPersistentHigh
        default: return configurationTitle()
        }
    }

    /// When the alarm sounds, in words: "below 3.9", "no readings for 30 min". The values are as stored.
    /// - parameters:
    ///     - limitMgDl : the glucose limit in force, when it is not the stored one (vehicle mode raises it)
    func conditionText(value: Int, triggerValue: Int, limitMgDl: Double? = nil, defaults: UserDefaults = .standard) -> String? {
        func glucose(_ mgDl: Double) -> String { mgDl.mgDlToMmolAndToString(mgDl: defaults.bloodGlucoseUnitIsMgDl) }
        let limit = glucose(limitMgDl ?? Double(value))

        switch self {
        case .verylow, .low:
            return String(format: Texts_Alerts.conditionBelow, limit)
        case .high, .veryhigh:
            return String(format: Texts_Alerts.conditionAbove, limit)
        case .predictedLow:
            return String(format: Texts_Alerts.conditionPredictedBelow, limit, defaults.experimentalPredictedLowLeadMinutes)
        case .predictedHigh:
            return String(format: Texts_Alerts.conditionPredictedAbove, limit, defaults.experimentalPredictedHighLeadMinutes)
        case .persistentHigh:
            return String(format: Texts_Alerts.conditionAboveForMinutes, limit, defaults.experimentalPersistentHighMinutes)
        case .fastdrop:
            return String(format: Texts_Alerts.conditionFastDrop, glucose(Double(value)), glucose(Double(triggerValue)))
        case .fastrise:
            return String(format: Texts_Alerts.conditionFastRise, glucose(Double(value)), glucose(Double(triggerValue)))
        case .missedreading:
            return String(format: Texts_Alerts.conditionNoReadings, value)
        case .notlooping:
            return String(format: Texts_Alerts.conditionNotLooping, value)
        case .calibration:
            return String(format: Texts_Alerts.conditionHoursAfterCalibration, value)
        case .batterylow, .dexcomG5BatteryLow, .dexcomG7BatteryLow, .phonebatterylow:
            let unit = valueUnitText(transmitterType: defaults.cgmTransmitterType)
            return String(format: Texts_Alerts.conditionBelow, [displayedAlertValue(fromStoredValue: value).description, unit]
                .filter { !$0.isEmpty }.joined(separator: " "))
        case .sensorEndingSoon:
            return String(format: Texts_Alerts.conditionHoursBeforeEnd, value)
        case .sensorTransmitterFailure, .sensorExpectedExpiry:
            return nil
        }
    }
}


// specifically for high, low, very high, very low because these need the same kind of alertTitle
private func createAlertTitleForBgReadingAlerts(alertKind: AlertKind) -> String {
    // the start of the body, which says like "High Alert"
    switch alertKind {
    case .low:
        return Texts_Alerts.lowAlertTitle
    case .high:
        return Texts_Alerts.highAlertTitle
    case .verylow:
        return Texts_Alerts.veryLowAlertTitle
    case .veryhigh:
        return Texts_Alerts.veryHighAlertTitle
    case .fastdrop:
        return Texts_Alerts.fastDropTitle
    case .fastrise:
        return Texts_Alerts.fastRiseTitle
    case .predictedLow:
        return Texts_Alerts.predictedLowAlertTitle
    case .predictedHigh:
        return Texts_Alerts.predictedHighAlertTitle
    case .persistentHigh:
        return Texts_Alerts.persistentHighAlertTitle
    case .missedreading, .calibration, .batterylow, .dexcomG5BatteryLow, .dexcomG7BatteryLow,
         .phonebatterylow, .notlooping, .sensorTransmitterFailure, .sensorEndingSoon, .sensorExpectedExpiry:
        return ""
    }
}

// specifically for high, low, very high, very low because these need to show an alert body with the BG value etc
private func createAlertBodyForBgReadingAlerts(bgReading: BgReading, alertKind: AlertKind) -> String {
    var returnValue = ""
    
    // add unit
    returnValue = returnValue + " " + bgReading.finalValue.mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
    
    // add slopeArrow
    if !bgReading.hideSlope {
        returnValue = returnValue + " " + bgReading.slopeArrow()
    }
    
    return returnValue
}

/// JugglucoNG's GDH-style fast change (`DeltaAlarmState`), replayed over recent readings instead
/// of kept as state, so a restart cannot lose or inflate it. The 5-minute delta is measured
/// against the newest reading at least 4.5 minutes older and scaled to 5 minutes, so "10 mg/dL
/// per 5 min" means the same on a 1-minute sensor and a 5-minute one. A run counts consecutive
/// non-overlapping 5-minute intervals past the threshold; a change in the other direction or a
/// gap breaks it at once.
enum GDHDeltaRun {
    static let window: TimeInterval = 5 * 60
    static let minimumGap: TimeInterval = 4.5 * 60
    static let maximumGap: TimeInterval = 20 * 60
    /// Readings kept for the replay: enough for six intervals plus the walk back.
    static let history: TimeInterval = 45 * 60

    /// Change per 5 minutes between two readings; nil when they are under half a window or more
    /// than 20 minutes apart.
    static func delta(newDate: Date, newValue: Double, previousDate: Date, previousValue: Double) -> Double? {
        let gap = newDate.timeIntervalSince(previousDate)
        guard gap >= window / 2, gap <= maximumGap else { return nil }
        return (newValue - previousValue) * window / gap
    }

    /// The length of the run that is still standing at the newest reading. `readings` oldest first.
    static func runLength(_ readings: [(date: Date, mgDl: Double)], thresholdMgDl: Double, falling: Bool) -> Int {
        guard thresholdMgDl > 0 else { return 0 }
        var history: [(date: Date, mgDl: Double)] = []
        var count = 0
        var lastCheckpoint: Date?
        for reading in readings where reading.mgDl > 0 {
            let previous = history.last { reading.date.timeIntervalSince($0.date) >= minimumGap }
            let change = previous.flatMap { delta(newDate: reading.date, newValue: reading.mgDl, previousDate: $0.date, previousValue: $0.mgDl) }
            history.append(reading)
            guard let change else {
                count = 0
                lastCheckpoint = nil
                continue
            }
            let steep = falling ? change <= -thresholdMgDl : change >= thresholdMgDl
            if count == 0 {
                if steep {
                    count = 1
                    lastCheckpoint = reading.date
                }
                continue
            }
            let reversed = falling ? change > 0 : change < 0
            if reversed {
                count = 0
                lastCheckpoint = nil
            } else if let checkpoint = lastCheckpoint, reading.date.timeIntervalSince(checkpoint) >= window {
                if steep {
                    count += 1
                    lastCheckpoint = reading.date
                } else {
                    count = 0
                    lastCheckpoint = nil
                }
            }
        }
        return count
    }
}

/// JugglucoNG's same-direction suppression: Fast Drop and the predicted low state one observation
/// twice. Once one has fired and been acknowledged (snoozed), the other stays quiet for the window.
enum SameDirectionAlertRule {
    static func direction(of kind: AlertKind) -> String? {
        switch kind {
        case .fastdrop, .predictedLow: return "falling"
        case .fastrise, .predictedHigh: return "rising"
        default: return nil
        }
    }

    /// Whether `kind` is kept quiet by the last firing of its direction.
    static func blocks(kind: AlertKind, lastFired: (kind: AlertKind, at: Date)?, lastAcknowledged: Bool,
                       now: Date, windowMinutes: Int) -> Bool {
        guard windowMinutes > 0, let lastFired, direction(of: kind) != nil,
              direction(of: lastFired.kind) == direction(of: kind), lastFired.kind != kind, lastAcknowledged else { return false }
        return now.timeIntervalSince(lastFired.at) < TimeInterval(windowMinutes * 60)
    }
}

/// xDrip+ "smart alerting" (`BgReading.trendingToAlertEnd` and its use in `Notifications` / `AlertPlayer`,
/// NightscoutFoundation/xDrip, GPL-3.0): a Low or High alarm is not raised while glucose is already
/// moving back out of the alarm zone, because the alarm would only announce something that is
/// resolving. xDrip+ takes the last three readings, which are 5 minutes apart: a Low is skipped when the
/// newest is more than 4 mg/dL above the previous one or more than 10 above the one before that, a High
/// when it is more than 1 below the previous one or more than 2 below the one before that.
///
/// Differences from xDrip+: only Low and High are covered (Urgent Low and Urgent High always alarm,
/// like the existing "No High alarm while falling" leaves Very High alone), and the readings are picked
/// by age instead of by position so that a sensor that reads every minute and one that reads every five
/// minutes mean the same. The change is measured against the newest reading at least 4 minutes older
/// (5 minutes in xDrip+) and against the newest at least 9 minutes older (10 minutes in xDrip+), then
/// scaled to exactly 5 and 10 minutes, so a lost packet (a reference 10 minutes old instead of 5) does
/// not double the change. Without both references nothing is skipped, as xDrip+ needs three readings.
enum SmartAlerting {
    /// Readings fetched for the decision: the long reference can be 20 minutes older than the newest
    /// reading, which can itself be a few minutes old.
    static let history: TimeInterval = 30 * 60

    static let shortWindow: TimeInterval = 5 * 60
    static let longWindow: TimeInterval = 10 * 60
    /// A reference reading must be at least this much older than the newest one ...
    static let shortMinimumGap: TimeInterval = 4 * 60
    static let longMinimumGap: TimeInterval = 9 * 60
    /// ... and at most this much (one lost packet on a five-minute sensor).
    static let shortMaximumGap: TimeInterval = 10 * 60
    static let longMaximumGap: TimeInterval = 20 * 60

    /// xDrip+ thresholds in mg/dL: a rise above them for a Low, a fall beyond them for a High.
    static let lowShortRise = 4.0
    static let lowLongRise = 10.0
    static let highShortFall = 1.0
    static let highLongFall = 2.0

    /// Only the Low and High alarms; the urgent ones always alarm.
    static func appliesTo(_ kind: AlertKind) -> Bool {
        kind == .low || kind == .high
    }

    /// Change of glucose, scaled to `window`, between the newest reading and the newest reading at least
    /// `minimumGap` older; nil when there is none or it is more than `maximumGap` older.
    /// `readings` need not be sorted.
    static func change(_ readings: [(date: Date, mgDl: Double)], window: TimeInterval, minimumGap: TimeInterval,
                       maximumGap: TimeInterval) -> Double? {
        let ordered = readings.filter { $0.mgDl > 0 }.sorted { $0.date < $1.date }
        guard let newest = ordered.last,
              let reference = ordered.last(where: { newest.date.timeIntervalSince($0.date) >= minimumGap }) else { return nil }
        let gap = newest.date.timeIntervalSince(reference.date)
        guard gap <= maximumGap else { return nil }
        return (newest.mgDl - reference.mgDl) * (window / gap)
    }

    /// Whether the alarm of `kind` would only announce a glucose that is already leaving its zone.
    /// `readings` are the recent readings of the active sensor, in any order.
    static func isTrendingToEnd(_ readings: [(date: Date, mgDl: Double)], kind: AlertKind) -> Bool {
        guard appliesTo(kind),
              let fiveMinutes = change(readings, window: shortWindow, minimumGap: shortMinimumGap, maximumGap: shortMaximumGap),
              let tenMinutes = change(readings, window: longWindow, minimumGap: longMinimumGap, maximumGap: longMaximumGap)
        else { return false }
        if kind == .low {
            return fiveMinutes > lowShortRise || tenMinutes > lowLongRise
        }
        return -fiveMinutes > highShortFall || -tenMinutes > highLongFall
    }
}

// MARK: - Alarm escalation (xDrip+ Emergency Assist)

extension Notification.Name {
    /// Posted when the person answers the location permission prompt of the alarm escalation.
    static let alarmEscalationLocationAuthorizationChanged = Notification.Name("alarmEscalationLocationAuthorizationChanged")
}

/// The limit an alarm uses now, for the screens that say what will happen. `RootApplicationCoordinator` connects it.
enum AlarmLimitLookup {
    static var currentMgDl: (AlertKind) -> Double? = { _ in nil }
}

/// Localised texts of the alarm escalation (SettingsViews table, `escalation.` keys).
enum AlarmEscalationTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("escalation." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

/// Which alarms escalate. xDrip+ `EmergencyAssist.Reason`; `inactivity` and `missed readings` are
/// declared there but nothing ever raises them, so they are not ported.
enum AlarmEscalationReason: String, Codable, CaseIterable {
    case lowestNotAcknowledged = "did_not_acknowledge_lowest_alert"
    case lowNotAcknowledged = "did_not_acknowledge_low_alert"
    case highNotAcknowledged = "did_not_acknowledge_high_alert"
    case requestedAssistance = "requested_assistance"
    case testing = "testing_feature"

    /// The rate-limit group of the reasons that come from an alarm.
    var group: AlarmEscalationGroup? {
        switch self {
        case .lowestNotAcknowledged, .lowNotAcknowledged: return .low
        case .highNotAcknowledged: return .high
        case .requestedAssistance, .testing: return nil
        }
    }
}

/// A low and a very low alarm share one rate limit, and so do a high and a very high one: a high
/// escalation must not hold back a low one (xDrip+ has a single limit for everything).
enum AlarmEscalationGroup: String, Codable {
    case low
    case high

    static let kinds: [AlertKind] = [.verylow, .low, .high, .veryhigh]

    /// The alarms that answer to each other: an answer to one of them answers the others.
    var alertKinds: [AlertKind] {
        switch self {
        case .low: return [.verylow, .low]
        case .high: return [.high, .veryhigh]
        }
    }

    static func group(of kind: AlertKind) -> AlarmEscalationGroup? {
        switch kind {
        case .verylow, .low: return .low
        case .high, .veryhigh: return .high
        default: return nil
        }
    }
}

/// What the person set up. Off until they switch it on. Ranges are those of the xDrip+ sliders.
struct AlarmEscalationSettings: Codable, Equatable {
    var enabled = false
    var userName = ""
    var lowestEnabled = true
    var lowEnabled = true
    var highEnabled = false
    var lowestMinutes = 60
    var lowMinutes = 60
    var highMinutes = 240
    var includeLocation = false

    static let lowRange = 5...360
    static let highRange = 5...720

    init() {}

    // Every field is optional when reading, so a later version can add fields.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? container.decode(Bool.self, forKey: .enabled)) ?? false
        userName = (try? container.decode(String.self, forKey: .userName)) ?? ""
        lowestEnabled = (try? container.decode(Bool.self, forKey: .lowestEnabled)) ?? true
        lowEnabled = (try? container.decode(Bool.self, forKey: .lowEnabled)) ?? true
        highEnabled = (try? container.decode(Bool.self, forKey: .highEnabled)) ?? false
        lowestMinutes = Self.clamp((try? container.decode(Int.self, forKey: .lowestMinutes)) ?? 60, Self.lowRange)
        lowMinutes = Self.clamp((try? container.decode(Int.self, forKey: .lowMinutes)) ?? 60, Self.lowRange)
        highMinutes = Self.clamp((try? container.decode(Int.self, forKey: .highMinutes)) ?? 240, Self.highRange)
        includeLocation = (try? container.decode(Bool.self, forKey: .includeLocation)) ?? false
    }

    private static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    func isEnabled(_ reason: AlarmEscalationReason) -> Bool {
        switch reason {
        case .lowestNotAcknowledged: return lowestEnabled
        case .lowNotAcknowledged: return lowEnabled
        case .highNotAcknowledged: return highEnabled
        case .requestedAssistance, .testing: return false
        }
    }

    /// How long the alarm may stay unacknowledged before a message goes out; nil for reasons that
    /// are not about an alarm.
    func minutes(for reason: AlarmEscalationReason) -> Int? {
        switch reason {
        case .lowestNotAcknowledged: return Self.clamp(lowestMinutes, Self.lowRange)
        case .lowNotAcknowledged: return Self.clamp(lowMinutes, Self.lowRange)
        case .highNotAcknowledged: return Self.clamp(highMinutes, Self.highRange)
        case .requestedAssistance, .testing: return nil
        }
    }

    /// xDrip+ writes "Name not set" when the person gave no name.
    var resolvedName: String {
        let trimmed = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AlarmEscalationTexts.text("nameNotSet", "Name not set") : trimmed
    }
}

/// The course of an unanswered alarm with example times, for the settings screen: what the chosen alarms and waiting
/// times lead to.
struct AlarmEscalationExample: Equatable {
    let reason: AlarmEscalationReason
    let waitingMinutes: Int
    /// The alarm goes off at 03:12 in the example.
    static let alarmMinute = 3 * 60 + 12

    var messageMinute: Int { (Self.alarmMinute + waitingMinutes) % (24 * 60) }

    /// The first alarm that is switched on, in the order the policy looks at them; nil when none is.
    init?(settings: AlarmEscalationSettings) {
        let reasons: [AlarmEscalationReason] = [.lowestNotAcknowledged, .lowNotAcknowledged, .highNotAcknowledged]
        guard let first = reasons.first(where: { settings.isEnabled($0) }), let minutes = settings.minutes(for: first) else { return nil }
        reason = first
        waitingMinutes = minutes
    }
}

/// An alarm that went off and has not been answered yet. The person answers by snoozing it, opening
/// the app, or by their glucose leaving the alarm's zone.
struct AlarmEscalationEpisode: Codable, Equatable {
    /// The first time the alarm went off in this run.
    var startedAt: Date
    var lastRaisedAt: Date
}

/// What the last escalation did, shown on its settings screen.
struct AlarmEscalationOutcome: Codable, Equatable {
    var reason: AlarmEscalationReason
    var at: Date
    var delivered: Int
    var total: Int
    var error: String?
}

struct AlarmEscalationState: Codable, Equatable {
    /// By `AlertKind` raw value, only `AlarmEscalationGroup.kinds`.
    var episodes: [String: AlarmEscalationEpisode] = [:]
    var lastAcknowledgedAt: Date?
    /// A message reached at least one destination, by `AlarmEscalationGroup` raw value.
    var lastSentAt: [String: Date] = [:]
    /// A send was started (also when it failed), by group; paces the retries.
    var lastAttemptAt: [String: Date] = [:]
    var lastOutcome: AlarmEscalationOutcome?

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        episodes = (try? container.decode([String: AlarmEscalationEpisode].self, forKey: .episodes)) ?? [:]
        lastAcknowledgedAt = try? container.decode(Date.self, forKey: .lastAcknowledgedAt)
        lastSentAt = (try? container.decode([String: Date].self, forKey: .lastSentAt)) ?? [:]
        lastAttemptAt = (try? container.decode([String: Date].self, forKey: .lastAttemptAt)) ?? [:]
        lastOutcome = try? container.decode(AlarmEscalationOutcome.self, forKey: .lastOutcome)
    }
}

struct AlarmEscalationDue: Equatable {
    var reason: AlarmEscalationReason
    /// When the alarm first went unanswered.
    var startedAt: Date
}

/// xDrip+ `AlertTracker` + `EmergencyAssist.checkAndActivate` as plain functions over a state value.
/// There is no timer on iOS: the answer is worked out whenever a reading has been checked for alarms.
enum AlarmEscalationPolicy {
    /// xDrip+ `MIN_MESSAGE_FREQUENCY`: three hours between two messages.
    static let minimumInterval: TimeInterval = 3 * 60 * 60
    /// A send that reached nobody is tried again at the next reading, but not sooner than this
    /// (xDrip+ sends SMS and never retries; a network request fails far more often).
    static let retryInterval: TimeInterval = 5 * 60

    /// The alarm of `kind` went off (a notification was raised).
    static func noteRaised(_ state: inout AlarmEscalationState, kind: AlertKind, at date: Date) {
        guard AlarmEscalationGroup.group(of: kind) != nil else { return }
        let key = String(kind.rawValue)
        if var episode = state.episodes[key] {
            episode.lastRaisedAt = max(episode.lastRaisedAt, date)
            state.episodes[key] = episode
        } else {
            state.episodes[key] = AlarmEscalationEpisode(startedAt: date, lastRaisedAt: date)
        }
    }

    /// The condition of the alarm no longer holds (or the alarm is off): nothing is waiting for an answer.
    static func noteConditionEnded(_ state: inout AlarmEscalationState, kind: AlertKind) {
        state.episodes[String(kind.rawValue)] = nil
    }

    /// The person answered: they snoozed the alarm (`kinds`), or opened the app or cancelled the
    /// picker (`kinds` nil, which answers everything).
    static func acknowledge(_ state: inout AlarmEscalationState, kinds: [AlertKind]?, at date: Date) {
        state.lastAcknowledgedAt = date
        guard let kinds = kinds else {
            state.episodes = [:]
            return
        }
        for kind in kinds { state.episodes[String(kind.rawValue)] = nil }
    }

    /// Closes the episodes whose alarm is off (no threshold) or that glucose has clearly left
    /// (`AlertKind.episodeIsResolved`). `thresholds` are the alarm values in mg/dL by `AlertKind` raw value.
    static func reconcile(_ state: inout AlarmEscalationState, valueMgDl: Double, thresholds: [Int: Double]) {
        for key in Array(state.episodes.keys) {
            guard let raw = Int(key), let kind = AlertKind(rawValue: raw) else {
                state.episodes[key] = nil
                continue
            }
            guard let threshold = thresholds[raw] else {
                state.episodes[key] = nil
                continue
            }
            if AlertKind.episodeIsResolved(kind: kind, valueMgDl: valueMgDl, thresholdMgDl: threshold) == true {
                state.episodes[key] = nil
            }
        }
    }

    /// The message to send now, if any. The lowest alarm is looked at first, then the low one (which
    /// also covers a very low alarm that has run longer), then the high one.
    static func due(state: AlarmEscalationState, settings: AlarmEscalationSettings, now: Date) -> AlarmEscalationDue? {
        guard settings.enabled else { return nil }
        let candidates: [(reason: AlarmEscalationReason, kinds: [AlertKind])] = [
            (.lowestNotAcknowledged, [.verylow]),
            (.lowNotAcknowledged, [.verylow, .low]),
            (.highNotAcknowledged, [.high, .veryhigh])
        ]
        for candidate in candidates {
            guard settings.isEnabled(candidate.reason), let minutes = settings.minutes(for: candidate.reason),
                  let group = candidate.reason.group,
                  let started = candidate.kinds.compactMap({ state.episodes[String($0.rawValue)]?.startedAt }).min(),
                  now.timeIntervalSince(started) >= TimeInterval(minutes * 60) else { continue }
            if let sent = state.lastSentAt[group.rawValue], now.timeIntervalSince(sent) < minimumInterval { continue }
            if let attempt = state.lastAttemptAt[group.rawValue], now.timeIntervalSince(attempt) < retryInterval { continue }
            return AlarmEscalationDue(reason: candidate.reason, startedAt: started)
        }
        return nil
    }

    static func markAttempt(_ state: inout AlarmEscalationState, group: AlarmEscalationGroup, at date: Date) {
        state.lastAttemptAt[group.rawValue] = date
    }

    /// Keeps what a send did. The three-hour limit starts only when a destination got the message.
    static func record(_ state: inout AlarmEscalationState, reason: AlarmEscalationReason, delivered: Int, total: Int,
                       error: String?, at date: Date) {
        state.lastOutcome = AlarmEscalationOutcome(reason: reason, at: date, delivered: delivered, total: total, error: error)
        if delivered > 0, let group = reason.group { state.lastSentAt[group.rawValue] = date }
    }
}

/// Where the phone was, for the message.
struct AlarmEscalationLocation: Codable, Equatable {
    var latitude: Double
    var longitude: Double
    /// Horizontal accuracy in metres, nil when unknown.
    var accuracy: Double?
    var date: Date
    /// The street address when the geocoder answered.
    var address: String?

    /// xDrip+ `GetLocation.getMapUrl`.
    var mapURL: String {
        "https://maps.google.com/?q=" + String(format: "%.6f,%.6f", latitude, longitude)
    }

    /// xDrip+ `GPS: lat,lon (+/- Nm)`, the text used when there is no address.
    var gpsText: String {
        var text = "GPS: " + String(format: "%.6f,%.6f", latitude, longitude)
        if let accuracy = accuracy, accuracy >= 0, accuracy.isFinite { text += " (+/- " + String(Int(accuracy.rounded())) + "m)" }
        return text
    }

    /// The address when there is one, else the coordinates.
    var placeText: String {
        let trimmed = address?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? gpsText : trimmed
    }

    /// "5 Main Street, Springfield" from the parts of a placemark; nil when all are empty.
    static func addressLine(subThoroughfare: String?, thoroughfare: String?, locality: String?) -> String? {
        func clean(_ text: String?) -> String? {
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        let street = [clean(subThoroughfare), clean(thoroughfare)].compactMap { $0 }.joined(separator: " ")
        let parts = [street.isEmpty ? nil : street, clean(locality)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// The text of a message (xDrip+ `EmergencyAssist.getExtendedReasonText`).
enum AlarmEscalationMessage {
    /// A location older than this is dated in the message.
    static let freshLocationAge: TimeInterval = 10 * 60
    /// A reading older than this is dated in the message.
    static let freshReadingAge: TimeInterval = 10 * 60

    static func reasonText(_ reason: AlarmEscalationReason, userName: String, durationText: String) -> String {
        switch reason {
        case .lowestNotAcknowledged:
            return String(format: AlarmEscalationTexts.text("reasonLowest", "%1$@ did not acknowledge an urgent low glucose alert for %2$@"), userName, durationText)
        case .lowNotAcknowledged:
            return String(format: AlarmEscalationTexts.text("reasonLow", "%1$@ did not acknowledge a low glucose alert for %2$@"), userName, durationText)
        case .highNotAcknowledged:
            return String(format: AlarmEscalationTexts.text("reasonHigh", "%1$@ did not acknowledge a high glucose alert for %2$@"), userName, durationText)
        case .requestedAssistance:
            return String(format: AlarmEscalationTexts.text("reasonRequested", "%@ is requesting assistance"), userName)
        case .testing:
            return String(format: AlarmEscalationTexts.text("reasonTesting", "%@ is testing the assistance request feature"), userName)
        }
    }

    /// "(glucose 54 mg/dL ↓)", dated when the reading is old; empty without a reading.
    static func glucoseSummary(reading: OutboundApiReading?, now: Date, clock: (Date) -> String) -> String {
        guard let reading = reading, reading.mgdl.isFinite, reading.mgdl > 0 else { return "" }
        let value = reading.isMmol ? OutboundApiTemplate.number(reading.mmol, decimals: 1) : String(reading.roundedMgdl)
        var inner = value + " " + (reading.isMmol ? "mmol/L" : "mg/dL")
        if !reading.trendArrow.isEmpty { inner += " " + reading.trendArrow }
        if now.timeIntervalSince(reading.timestamp) > freshReadingAge {
            inner += " " + String(format: AlarmEscalationTexts.text("readingAt", "at %@"), clock(reading.timestamp))
        }
        return "(" + String(format: AlarmEscalationTexts.text("glucose", "glucose %@"), inner) + ")"
    }

    /// Reason, then "near <place> <map link>" when the location is known, then the glucose, then the
    /// signature. Blank parts leave no double space.
    static func compose(reason: AlarmEscalationReason, userName: String, durationText: String, location: AlarmEscalationLocation?,
                        glucoseSummary: String, appName: String, now: Date, clock: (Date) -> String) -> String {
        var parts = [reasonText(reason, userName: userName, durationText: durationText)]
        if let location = location {
            var near = String(format: AlarmEscalationTexts.text("near", "near %@"), location.placeText)
            if now.timeIntervalSince(location.date) > freshLocationAge {
                near += " " + String(format: AlarmEscalationTexts.text("locationOf", "(location of %@)"), clock(location.date))
            }
            parts.append(near)
            parts.append(location.mapURL)
        }
        if !glucoseSummary.isEmpty { parts.append(glucoseSummary) }
        parts.append(String(format: AlarmEscalationTexts.text("signature", "automatic message from %@"), appName))
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "1 hour, 5 minutes" in the person's language.
    static func durationText(seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.hour, .minute]
        formatter.zeroFormattingBehavior = .dropAll
        formatter.maximumUnitCount = 2
        let minutes = max(0, (seconds / 60).rounded(.down))
        return formatter.string(from: minutes * 60) ?? String(Int(minutes))
    }
}

/// The settings and the state of the alarm escalation, in UserDefaults. Safe to use from any
/// thread: the alert pass may run off the main thread.
final class AlarmEscalationStore {
    static let shared = AlarmEscalationStore()
    static let settingsKey = "alarmEscalationSettings"
    static let stateKey = "alarmEscalationState"
    static let locationKey = "alarmEscalationLastLocation"

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var cachedSettings: AlarmEscalationSettings?
    private var cachedState: AlarmEscalationState?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var settings: AlarmEscalationSettings {
        lock.lock()
        defer { lock.unlock() }
        return loadSettings()
    }

    var state: AlarmEscalationState {
        lock.lock()
        defer { lock.unlock() }
        return loadState()
    }

    /// Switching the feature off forgets what was waiting for an answer, so that switching it on
    /// later cannot send a message about an alarm of hours ago.
    func updateSettings(_ change: (inout AlarmEscalationSettings) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let before = loadSettings()
        var settings = before
        change(&settings)
        guard settings != before else { return }
        cachedSettings = settings
        defaults.set(try? JSONEncoder().encode(settings), forKey: Self.settingsKey)
        if !settings.enabled {
            var state = loadState()
            if !state.episodes.isEmpty {
                state.episodes = [:]
                saveState(state)
            }
        }
    }

    func updateState(_ change: (inout AlarmEscalationState) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let before = loadState()
        var state = before
        change(&state)
        guard state != before else { return }
        saveState(state)
    }

    /// The last place the phone was seen while the app was open, kept for a send in the background.
    var lastLocation: AlarmEscalationLocation? {
        get {
            lock.lock()
            defer { lock.unlock() }
            guard let data = defaults.data(forKey: Self.locationKey) else { return nil }
            return try? JSONDecoder().decode(AlarmEscalationLocation.self, from: data)
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.locationKey)
        }
    }

    // MARK: Called by the alert pass

    /// An alarm of `kind` went off.
    func noteRaised(kind: AlertKind, at date: Date = Date()) {
        guard AlarmEscalationGroup.group(of: kind) != nil, settings.enabled else { return }
        updateState { AlarmEscalationPolicy.noteRaised(&$0, kind: kind, at: date) }
    }

    /// The condition of the alarm of `kind` does not hold, or the alarm is off.
    func noteConditionEnded(kind: AlertKind) {
        guard AlarmEscalationGroup.group(of: kind) != nil, settings.enabled else { return }
        updateState { AlarmEscalationPolicy.noteConditionEnded(&$0, kind: kind) }
    }

    /// The person snoozed the alarm of `kind`, or `kinds` is nil and they opened the app or cancelled a picker.
    func acknowledge(kinds: [AlertKind]?, at date: Date = Date()) {
        guard settings.enabled else { return }
        updateState { AlarmEscalationPolicy.acknowledge(&$0, kinds: kinds, at: date) }
    }

    /// The person answered an alarm of `alertKind`: that answers every alarm of its direction.
    func acknowledge(alertKind: AlertKind, at date: Date = Date()) {
        guard let group = AlarmEscalationGroup.group(of: alertKind) else { return }
        acknowledge(kinds: group.alertKinds, at: date)
    }

    func reconcile(valueMgDl: Double, thresholds: [Int: Double]) {
        guard settings.enabled else { return }
        updateState { AlarmEscalationPolicy.reconcile(&$0, valueMgDl: valueMgDl, thresholds: thresholds) }
    }

    // The helpers below expect the lock to be held.

    private func loadSettings() -> AlarmEscalationSettings {
        if let cached = cachedSettings { return cached }
        var settings = AlarmEscalationSettings()
        if let data = defaults.data(forKey: Self.settingsKey),
           let decoded = try? JSONDecoder().decode(AlarmEscalationSettings.self, from: data) {
            settings = decoded
        }
        cachedSettings = settings
        return settings
    }

    private func loadState() -> AlarmEscalationState {
        if let cached = cachedState { return cached }
        var state = AlarmEscalationState()
        if let data = defaults.data(forKey: Self.stateKey),
           let decoded = try? JSONDecoder().decode(AlarmEscalationState.self, from: data) {
            state = decoded
        }
        cachedState = state
        return state
    }

    private func saveState(_ state: AlarmEscalationState) {
        cachedState = state
        defaults.set(try? JSONEncoder().encode(state), forKey: Self.stateKey)
    }
}

// MARK: - Time-sensitive alarms

/// Which alarms may break through a Focus and the notification summary (iOS interruption level `timeSensitive`).
/// Set in Settings > Alerts and notifications > Reliability check. The level does not make the sound louder and
/// is not a Critical Alert (that needs Apple's approval): the person can still switch Time Sensitive Notifications
/// off for the app in the system settings, which the reliability check shows.
enum AlarmInterruptionPolicy: Int, CaseIterable {
    /// Every alarm is an ordinary (active) notification, as before the policy existed.
    case off = 0

    /// Low-side alarms, urgent high, fast drop, missed readings and a failed sensor. The default.
    case important = 1

    /// Every alarm raised by the alarm system.
    case all = 2

    static let defaultsKey = "alarmInterruptionPolicy"

    /// The stored choice, `important` until the person changes it.
    static var current: AlarmInterruptionPolicy {
        get {
            guard let stored = UserDefaults.standard.object(forKey: defaultsKey) as? Int,
                  let policy = AlarmInterruptionPolicy(rawValue: stored) else { return .important }
            return policy
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }
}

extension AlertKind {
    /// An alarm about a glucose that is dangerous or about monitoring that has stopped: a low or very low,
    /// a very high, a fast drop, a predicted low, a missed reading (no signal means no low alarm can come) and a failed sensor.
    /// A kind added later is not important until it is listed here.
    var isImportantForFocus: Bool {
        switch self {
        case .verylow, .low, .veryhigh, .fastdrop, .predictedLow, .missedreading, .sensorTransmitterFailure:
            return true
        default:
            return false
        }
    }

    /// The interruption level of this alarm's notification under `policy`.
    func notificationInterruptionLevel(policy: AlarmInterruptionPolicy = .current) -> UNNotificationInterruptionLevel {
        switch policy {
        case .off:
            return .active
        case .important:
            return isImportantForFocus ? .timeSensitive : .active
        case .all:
            return .timeSensitive
        }
    }
}

extension UNNotificationSetting {
    /// Short name for the trace file.
    var traceName: String {
        switch self {
        case .notSupported: return "notSupported"
        case .disabled: return "disabled"
        case .enabled: return "enabled"
        @unknown default: return "unknown"
        }
    }
}

// MARK: - Glucose context

extension AlertKind {
    /// Glucose alarms show the value and its chart; device, calibration and missing data warnings stay text only.
    var includesGlucose: Bool {
        switch self {
        case .verylow, .low, .high, .veryhigh, .fastdrop, .fastrise, .predictedLow, .predictedHigh, .persistentHigh:
            return true
        case .missedreading, .calibration, .batterylow, .phonebatterylow, .notlooping,
             .sensorTransmitterFailure, .dexcomG5BatteryLow, .dexcomG7BatteryLow, .sensorEndingSoon, .sensorExpectedExpiry:
            return false
        }
    }

    /// What a test of this alarm says after its title: the latest value, as a real glucose alarm does.
    func testAlarmBody(lastBgReading: BgReading?) -> String {
        guard includesGlucose, let lastBgReading else { return "" }
        return createAlertBodyForBgReadingAlerts(bgReading: lastBgReading, alertKind: self)
    }
}

// MARK: - Vibrate first

/// Vibrate first (Settings > Alerts and notifications > Alerting): an immediate alarm only vibrates for a few seconds
/// before its sound, so that it can be answered without waking anyone. Urgent Low always sounds at once.
enum AlarmVibrateFirstPolicy {
    static let choices = [0, 5, 10, 20]

    /// Seconds the sound waits, 0 for none. `soundFileName` is nil for the default iOS sound and "" for no sound.
    static func soundDelay(configured: Int, kind: AlertKind, vibrates: Bool, soundFileName: String?,
                           allowsVibration: Bool, ringsSystemAlarm: Bool) -> TimeInterval {
        guard configured > 0, kind != .verylow, vibrates, soundFileName != "", allowsVibration, !ringsSystemAlarm else { return 0 }
        return TimeInterval(configured)
    }

    /// The second notification of an alarm that is not played by the app: it brings the sound.
    static func delayedSoundIdentifier(for kind: AlertKind) -> String {
        kind.notificationIdentifier() + ".delayedSound"
    }

    static func isNotification(_ identifier: String, of kind: AlertKind) -> Bool {
        identifier == kind.notificationIdentifier() || identifier == delayedSoundIdentifier(for: kind)
    }
}

// MARK: - Alarm again only after recovery

/// Once a Low or High alarm is answered, it stays quiet until glucose is back past its value by the margin of
/// `AlertKind.episodeIsResolved`. Urgent Low always repeats after its snooze.
///
/// `episodes` holds, per answered alarm (raw value), the time of the last reading of its episode.
enum AlarmRearmPolicy {
    /// Readings further apart than this end an episode: nobody knows what happened in between.
    static let maximumGap: TimeInterval = 30 * 60

    /// The alarms an answer to `kind` quietens: itself and the weaker alarm of the same direction.
    static func quietedKinds(answering kind: AlertKind) -> [AlertKind] {
        switch kind {
        case .low, .verylow: return [.low]
        case .high: return [.high]
        case .veryhigh: return [.veryhigh, .high]
        case .persistentHigh: return [.persistentHigh]
        default: return []
        }
    }

    /// Whether glucose has left the zone of `kind` far enough to end its episode.
    static func isOver(kind: AlertKind, valueMgDl: Double, thresholdMgDl: Double) -> Bool {
        let level: AlertKind = kind == .persistentHigh ? .high : kind
        return AlertKind.episodeIsResolved(kind: level, valueMgDl: valueMgDl, thresholdMgDl: thresholdMgDl) ?? true
    }

    /// The answered episodes after `kind` was answered, with `valueMgDl` at `date` the latest reading. An alarm whose
    /// zone glucose has already left gets no episode.
    static func answering(_ kind: AlertKind, valueMgDl: Double, date: Date, thresholdMgDl: (AlertKind) -> Double,
                          in episodes: [String: Double]) -> [String: Double] {
        var episodes = episodes
        for quieted in quietedKinds(answering: kind) where !isOver(kind: quieted, valueMgDl: valueMgDl, thresholdMgDl: thresholdMgDl(quieted)) {
            episodes[String(quieted.rawValue)] = date.timeIntervalSince1970
        }
        return episodes
    }

    /// Whether the alarm of `kind` stays quiet for this reading, and the episodes after it.
    static func evaluate(_ kind: AlertKind, valueMgDl: Double, thresholdMgDl: Double, date: Date,
                         in episodes: [String: Double]) -> (quiet: Bool, episodes: [String: Double]) {
        var episodes = episodes
        let key = String(kind.rawValue)
        guard let last = episodes[key] else { return (false, episodes) }
        if date.timeIntervalSince1970 - last > maximumGap || isOver(kind: kind, valueMgDl: valueMgDl, thresholdMgDl: thresholdMgDl) {
            episodes[key] = nil
            return (false, episodes)
        }
        episodes[key] = max(last, date.timeIntervalSince1970)
        return (true, episodes)
    }
}

// MARK: - Test alarm

/// "Test alarm" in an alarm's schedule: the alarm arrives as a real one does, and nothing is snoozed or recorded.
enum AlarmTestPolicy {
    /// Marks the content of a test notification.
    static let userInfoKey = "testAlarm"
    static let identifierPrefix = "testAlarm."
    /// The "lock the phone" test waits this long.
    static let delaySeconds: TimeInterval = 10
    /// The test on the reliability check, which also leaves time to lock the phone.
    static let reliabilityDelaySeconds: TimeInterval = 15
    /// The sound of a test stops by itself, even for an alarm type that repeats until answered.
    static let maximumSoundSeconds: TimeInterval = 30

    static func identifier(for kind: AlertKind) -> String {
        identifierPrefix + String(kind.rawValue)
    }

    /// The second notification of a test that vibrates first.
    static func delayedSoundIdentifier(for kind: AlertKind) -> String {
        identifier(for: kind) + ".delayedSound"
    }

    /// The alarm a test notification stands for, nil for every other notification.
    static func kind(of identifier: String) -> AlertKind? {
        AlertKind.allCases.first { identifier == self.identifier(for: $0) || identifier == delayedSoundIdentifier(for: $0) }
    }

    /// What the test says: the alarm's own title, marked as a test.
    static func title(_ alarmTitle: String, marker: String) -> String {
        marker + ": " + alarmTitle.trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Alarms that ring through Silent mode

/// Which alarms may also ring as an iOS system alarm (AlarmKit, iOS 26 and later), which the silent switch and a Focus
/// do not mute: the urgent low, and the missed readings alarm, which is planned ahead and so still rings when the app is
/// no longer running. Switched on in Settings > Alerts and notifications > Reliability check, off until the person does.
/// `AlertManager` decides when to ring and `AlarmKitCenter` talks to iOS.
enum SystemAlarmPolicy {
    /// The alarms that can ring this way, in the order of the screen.
    static let kinds: [AlertKind] = [.verylow, .missedreading]

    static func defaultsKey(_ kind: AlertKind) -> String? {
        switch kind {
        case .verylow: return "systemAlarmUrgentLow"
        case .missedreading: return "systemAlarmMissedReading"
        default: return nil
        }
    }

    static func isEnabled(_ kind: AlertKind, defaults: UserDefaults = .standard) -> Bool {
        defaultsKey(kind).map { defaults.bool(forKey: $0) } ?? false
    }

    static func setEnabled(_ enabled: Bool, for kind: AlertKind, defaults: UserDefaults = .standard) {
        guard let key = defaultsKey(kind) else { return }
        defaults.set(enabled, forKey: key)
    }

    /// The sound iOS is asked to play for an alarm type's sound file: one of the app's .caf files, else nil for the
    /// system's alarm sound (AlarmKit is reported not to play .aif files, nor sounds imported into Library/Sounds).
    static func soundFileName(_ fileName: String?) -> String? {
        guard let fileName, fileName.hasSuffix(".caf"), !CustomAlarmSounds.isCustom(fileName: fileName) else { return nil }
        return fileName
    }

    /// A planned alarm stays when it is now wanted only a little later (under a minute), which spares iOS a new alarm at
    /// every check of the same reading. An earlier time always replaces it.
    static func keepsPlannedAlarm(at planned: Date, wanted: Date) -> Bool {
        let difference = wanted.timeIntervalSince(planned)
        return difference >= 0 && difference < 60
    }

    /// Minutes an alarm stays quiet after Stop was tapped on the system alarm. An urgent low rings again soon if glucose
    /// is still very low (15 minutes at most, the time a treated low needs); missed readings follow the alarm type's snooze.
    static func snoozeMinutesAfterStop(kind: AlertKind, alarmTypeSnoozeMinutes: Int) -> Int {
        if kind == .verylow {
            return alarmTypeSnoozeMinutes > 0 ? min(alarmTypeSnoozeMinutes, 15) : 15
        }
        return max(alarmTypeSnoozeMinutes, 5)
    }
}

/// What iOS lets the app do with system alarms.
enum SystemAlarmAuthorization {
    /// Before iOS 26 there are none.
    case unsupported
    case notDetermined
    case denied
    case authorized
}

/// Stop taps on system alarms. The App Intent behind the button can run before the app has set itself up, so it only
/// writes them down; `AlertManager` applies them at once when it is running, else at its next check.
enum SystemAlarmStopLedger {
    static let defaultsKey = "systemAlarmStops"

    static func record(_ kind: AlertKind, at date: Date, defaults: UserDefaults = .standard) {
        var stops = defaults.dictionary(forKey: defaultsKey) as? [String: Double] ?? [:]
        stops[String(kind.rawValue)] = date.timeIntervalSince1970
        defaults.set(stops, forKey: defaultsKey)
    }

    /// The stops not yet applied, in the order of the alarms, and forgets them.
    static func takeAll(defaults: UserDefaults = .standard) -> [(kind: AlertKind, date: Date)] {
        guard let stops = defaults.dictionary(forKey: defaultsKey) as? [String: Double], !stops.isEmpty else { return [] }
        defaults.removeObject(forKey: defaultsKey)
        return SystemAlarmPolicy.kinds.compactMap { kind in
            stops[String(kind.rawValue)].map { (kind: kind, date: Date(timeIntervalSince1970: $0)) }
        }
    }
}

extension Notification.Name {
    /// Stop was tapped on a system alarm (see `SystemAlarmStopLedger`).
    static let systemAlarmStopped = Notification.Name("systemAlarmStopped")
}

// MARK: - Reliability check

/// Wording of the reliability check. Table SettingsViews, keys `reliability.*`.
enum AlarmReliabilityTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("reliability." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }

    static func priorityName(_ policy: AlarmInterruptionPolicy) -> String {
        switch policy {
        case .off: return text("priority.off", "Off")
        case .important: return text("priority.important", "Lows and urgent alarms")
        case .all: return text("priority.all", "All alarms")
        }
    }
}

/// How serious a finding is. `info` is a tip that never counts as a problem.
enum AlarmReliabilityStatus: Int, Comparable {
    case ready = 0
    case info = 1
    case warning = 2
    case critical = 3

    static func < (lhs: AlarmReliabilityStatus, rhs: AlarmReliabilityStatus) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// What the reliability check looks at, in the order it lists them.
enum AlarmReliabilityItemID: String, CaseIterable {
    case notifications
    case alertStyle
    case sound
    case timeSensitive
    case scheduledSummary
    case silentMode
    case focus
    case bluetoothPermission
    case bluetoothPower
    case backgroundRefresh
    case lowPowerMode
    case urgentLow
    case quietWindow
    case snoozeAll
}

/// Whether a real urgent low could sound now.
enum UrgentLowAlarmState: Equatable {
    case works
    /// Switched off in Settings.
    case off
    /// On, but the alarm type of this time of day is switched off.
    case typeOff
    case snoozed(until: Date)
}

/// What the button of a finding does.
enum AlarmReliabilityAction: Equatable {
    case requestNotificationPermission
    case requestSystemAlarmPermission
    case openNotificationSettings
    case openAppSettings
}

struct AlarmReliabilityItem: Identifiable, Equatable {
    let id: AlarmReliabilityItemID
    let status: AlarmReliabilityStatus
    let title: String
    let detail: String
    var action: AlarmReliabilityAction?

    /// Warnings and critical findings count; tips and the items in order do not.
    var needsAttention: Bool { status == .warning || status == .critical }
}

struct AlarmReliabilitySummary: Equatable {
    let critical: Int
    let warning: Int
    let info: Int

    var attention: Int { critical + warning }
}

/// Everything the check judges, read once. Plain values, so the rules below are tested without a phone.
struct AlarmReliabilityInputs: Equatable {
    var authorization: UNAuthorizationStatus = .authorized
    var alert: UNNotificationSetting = .enabled
    var lockScreen: UNNotificationSetting = .enabled
    var sound: UNNotificationSetting = .enabled
    var timeSensitive: UNNotificationSetting = .enabled
    var scheduledDelivery: UNNotificationSetting = .disabled
    var backgroundRefresh: UIBackgroundRefreshStatus = .available
    var lowPowerMode = false
    var bluetoothAuthorization: CBManagerAuthorization = .allowedAlways
    /// True when this phone reads a Bluetooth sensor itself (master mode with a Bluetooth CGM).
    var usesBluetoothSensor = false
    /// The phone's Bluetooth is switched off. False while Core Bluetooth has not reported yet.
    var bluetoothPoweredOff = false
    var interruptionPolicy: AlarmInterruptionPolicy = .important
    var systemAlarmAuthorization: SystemAlarmAuthorization = .unsupported
    /// The person switched on at least one alarm that rings through Silent mode.
    var wantsSystemAlarms = false
    /// Nil while it is not known, before the alarms are loaded.
    var urgentLow: UrgentLowAlarmState? = .works
    /// Until when the quiet window takes the sound from every alarm, when it does, and how long a low stays silent in it.
    var quietWindowUntil: Date?
    var quietWindowLowMinutes = ExperimentalQuietWindow.defaultBreakthroughMinutes
    /// Until when "Snooze all" holds every alarm, when it does.
    var snoozeAllUntil: Date?
    var now = Date()
}

/// The reliability check, after JugglucoNG `CgmReadiness` (the settings that decide whether an alarm reaches the person)
/// with the iOS counterparts: notification permission, banners and sound, Time Sensitive Notifications, the notification
/// summary, Focus (iOS does not tell an app which Focus is on, so that is a note), Bluetooth, Background App Refresh and
/// Low Power Mode. No Critical Alerts: they need Apple's approval.
enum AlarmReliabilityEvaluator {
    static func title(for id: AlarmReliabilityItemID) -> String {
        switch id {
        case .notifications: return AlarmReliabilityTexts.text("notifications.title", "Notifications")
        case .alertStyle: return AlarmReliabilityTexts.text("alertStyle.title", "Banners and lock screen")
        case .sound: return AlarmReliabilityTexts.text("sound.title", "Notification sound")
        case .timeSensitive: return AlarmReliabilityTexts.text("timeSensitive.title", "Time-sensitive alarms")
        case .scheduledSummary: return AlarmReliabilityTexts.text("scheduledSummary.title", "Notification summary")
        case .silentMode: return AlarmReliabilityTexts.text("silentMode.title", "Silent mode")
        case .focus: return AlarmReliabilityTexts.text("focus.title", "Focus and Do Not Disturb")
        case .bluetoothPermission: return AlarmReliabilityTexts.text("bluetoothPermission.title", "Bluetooth permission")
        case .bluetoothPower: return AlarmReliabilityTexts.text("bluetoothPower.title", "Bluetooth")
        case .backgroundRefresh: return AlarmReliabilityTexts.text("backgroundRefresh.title", "Background App Refresh")
        case .lowPowerMode: return AlarmReliabilityTexts.text("lowPowerMode.title", "Low Power Mode")
        case .urgentLow: return AlarmReliabilityTexts.text("urgentLow.title", "Urgent low alarm")
        case .quietWindow: return AlarmReliabilityTexts.text("quietWindow.title", "Quiet window")
        case .snoozeAll: return AlarmReliabilityTexts.text("snoozeAll.title", "Snooze all")
        }
    }

    /// The findings, in the fixed order of `AlarmReliabilityItemID`; items that do not apply are left out.
    static func items(_ inputs: AlarmReliabilityInputs) -> [AlarmReliabilityItem] {
        var result = [AlarmReliabilityItem]()

        func add(_ id: AlarmReliabilityItemID, _ status: AlarmReliabilityStatus, _ key: String, _ english: String, action: AlarmReliabilityAction? = nil) {
            result.append(AlarmReliabilityItem(id: id, status: status, title: AlarmReliabilityEvaluator.title(for: id), detail: AlarmReliabilityTexts.text(id.rawValue + "." + key, english), action: action))
        }

        // Notification permission: every alarm is a notification
        let canShowNotifications: Bool
        switch inputs.authorization {
        case .authorized, .ephemeral:
            add(.notifications, .ready, "ready", "Allowed.")
            canShowNotifications = true
        case .provisional:
            add(.notifications, .warning, "provisional", "iOS delivers them quietly, without a sound or a banner. Allow alerts and sounds for the app in Settings so that alarms are heard.", action: .openNotificationSettings)
            canShowNotifications = true
        case .denied:
            add(.notifications, .critical, "denied", "Alarms are notifications, so none of them can reach you. Allow notifications for the app in Settings.", action: .openNotificationSettings)
            canShowNotifications = false
        case .notDetermined:
            add(.notifications, .critical, "notDetermined", "iOS has not asked yet, or the question was dismissed. Tap Allow to be asked again.", action: .requestNotificationPermission)
            canShowNotifications = false
        @unknown default:
            add(.notifications, .warning, "unknown", "This version of the app does not know the state of the notification permission. Check it in Settings.", action: .openNotificationSettings)
            canShowNotifications = true
        }

        if canShowNotifications {
            if inputs.alert == .disabled || inputs.lockScreen == .disabled {
                add(.alertStyle, .warning, "off", "Banners or the lock screen are off for the app, so an alarm may not show on a locked phone. Switch them on in Settings.", action: .openNotificationSettings)
            } else {
                add(.alertStyle, .ready, "ready", "Banners and the lock screen are on.")
            }

            if inputs.sound == .disabled {
                add(.sound, .warning, "off", "Sounds are off for the app's notifications, so an alarm arrives silently unless its alarm type plays a sound itself. Switch Sounds on in Settings.", action: .openNotificationSettings)
            } else {
                add(.sound, .ready, "ready", "Notification sounds are on.")
            }

            if inputs.interruptionPolicy == .off {
                add(.timeSensitive, .info, "policyOff", "Alarms are ordinary notifications, so a Focus can silence them. Choose Lows and urgent alarms or All alarms under Alarm priority to let them through.")
            } else {
                switch inputs.timeSensitive {
                case .enabled:
                    add(.timeSensitive, .ready, "ready", "Alarms marked time-sensitive reach you through a Focus and the notification summary.")
                case .disabled:
                    add(.timeSensitive, .critical, "disabled", "Time Sensitive Notifications is switched off for the app, so a Focus can silence its alarms. Switch it on in Settings.", action: .openNotificationSettings)
                case .notSupported:
                    add(.timeSensitive, .warning, "notSupported", "This build of the app was signed without the Time Sensitive Notifications capability, so iOS treats every alarm as an ordinary notification. It is added by the Add Identifiers and Create Certificates workflows, then a new build.")
                @unknown default:
                    add(.timeSensitive, .warning, "notSupported", "This build of the app was signed without the Time Sensitive Notifications capability, so iOS treats every alarm as an ordinary notification. It is added by the Add Identifiers and Create Certificates workflows, then a new build.")
                }
            }

            if inputs.scheduledDelivery == .enabled {
                if inputs.interruptionPolicy == .all && inputs.timeSensitive == .enabled {
                    add(.scheduledSummary, .ready, "bypassed", "The app is in your notification summary, but time-sensitive alarms are not held back by it.")
                } else {
                    add(.scheduledSummary, .warning, "holdsBack", "The app's notifications are delivered in your scheduled summary, so an alarm that is not time-sensitive can arrive hours late. Turn Scheduled Summary off for the app in Settings, or choose All alarms under Alarm priority.", action: .openNotificationSettings)
                }
            }
        }

        // System alarms do not depend on the notification permission, so they are judged on their own.
        switch inputs.systemAlarmAuthorization {
        case .unsupported:
            add(.silentMode, .info, "unsupported", "The silent switch can mute an alarm, unless its alarm type overrides mute. iOS does not tell the app whether Silent mode is on.")
        case _ where !inputs.wantsSystemAlarms:
            add(.silentMode, .info, "off", "The silent switch can mute an alarm. Under Ring through Silent mode below, urgent low and missed readings can ring like a Clock alarm instead.")
        case .authorized:
            add(.silentMode, .ready, "ready", "The alarms chosen below ring like a Clock alarm, even in Silent mode.")
        case .denied:
            add(.silentMode, .critical, "denied", "Alarms are not allowed for the app, so nothing rings through Silent mode. Switch Alarms on for the app in Settings.", action: .openAppSettings)
        case .notDetermined:
            add(.silentMode, .warning, "notDetermined", "iOS has not asked whether the app may set alarms. Tap Allow to be asked.", action: .requestSystemAlarmPermission)
        }

        // iOS has no way to read the Focus that is on
        add(.focus, .info, "note", "iOS does not tell the app which Focus is on. In Settings > Focus, open each Focus you use, allow the app under Apps and keep Time Sensitive Notifications on there.")

        if inputs.usesBluetoothSensor {
            switch inputs.bluetoothAuthorization {
            case .allowedAlways:
                add(.bluetoothPermission, .ready, "ready", "Allowed.")
                if inputs.bluetoothPoweredOff {
                    add(.bluetoothPower, .critical, "off", "Bluetooth is off, so the sensor cannot reach the phone and no alarm can come. Switch Bluetooth on in Control Center or Settings.")
                } else {
                    add(.bluetoothPower, .ready, "ready", "Bluetooth is on.")
                }
            case .denied:
                add(.bluetoothPermission, .critical, "denied", "The app may not use Bluetooth, so it cannot read the sensor. Allow Bluetooth for the app in Settings.", action: .openAppSettings)
            case .restricted:
                add(.bluetoothPermission, .critical, "restricted", "Bluetooth is restricted on this phone (Screen Time or a profile), so the app cannot read the sensor.")
            case .notDetermined:
                add(.bluetoothPermission, .warning, "notDetermined", "The app has not asked for Bluetooth yet. It asks when a sensor is added.")
            @unknown default:
                add(.bluetoothPermission, .warning, "notDetermined", "The app has not asked for Bluetooth yet. It asks when a sensor is added.")
            }
        }

        switch inputs.backgroundRefresh {
        case .available:
            add(.backgroundRefresh, .ready, "ready", "On.")
        case .denied:
            add(.backgroundRefresh, .info, "denied", "iOS may hold back background work of the app. A Bluetooth sensor keeps sending readings without it, but switching it on is the safer setting: Settings > General > Background App Refresh.", action: .openAppSettings)
        case .restricted:
            add(.backgroundRefresh, .info, "restricted", "Background App Refresh is restricted on this phone (Screen Time or a profile) and the app cannot change it.")
        @unknown default:
            add(.backgroundRefresh, .info, "restricted", "Background App Refresh is restricted on this phone (Screen Time or a profile) and the app cannot change it.")
        }

        if inputs.lowPowerMode {
            add(.lowPowerMode, .warning, "on", "iOS reduces background activity while Low Power Mode is on, which can delay readings and alarms. Switch it off in Settings > Battery.")
        } else {
            add(.lowPowerMode, .ready, "ready", "Off.")
        }

        func addHeld(_ id: AlarmReliabilityItemID, _ detail: String) {
            result.append(AlarmReliabilityItem(id: id, status: .warning, title: title(for: id), detail: detail, action: nil))
        }

        switch inputs.urgentLow {
        case nil: break
        case .works: add(.urgentLow, .ready, "ready", "On.")
        case .off: add(.urgentLow, .warning, "off", "This alarm is switched off in the alarm settings, so nothing sounds when glucose is very low.")
        case .typeOff: add(.urgentLow, .warning, "typeOff", "The alarm type it has at this hour is switched off, so nothing sounds when glucose is very low.")
        case let .snoozed(until):
            addHeld(.urgentLow, String(format: AlarmReliabilityTexts.text("urgentLow.snoozed", "Snoozed until %@. A very low glucose raises no alarm before then."),
                                       CustomReminderFormat.timeText(until, now: inputs.now)))
        }

        if let until = inputs.quietWindowUntil, until > inputs.now {
            addHeld(.quietWindow, String(format: AlarmReliabilityTexts.text("quietWindow.active", "Alarms have no sound until %1$@. A low sounds only if it lasts %2$d min."),
                                         CustomReminderFormat.timeText(until, now: inputs.now), inputs.quietWindowLowMinutes))
        }

        if let until = inputs.snoozeAllUntil, until > inputs.now {
            let format = AlarmReliabilityTexts.text("snoozeAll.active", "All alarms are snoozed until %@. Nothing will sound before then.")
            result.append(AlarmReliabilityItem(id: .snoozeAll, status: .warning, title: title(for: .snoozeAll), detail: String(format: format, CustomReminderFormat.timeText(until, now: inputs.now)), action: nil))
        }

        return result
    }

    /// Why a real urgent low would not sound now although the test alarm arrives, nil when it would.
    static func testNote(_ inputs: AlarmReliabilityInputs) -> String? {
        if let until = inputs.snoozeAllUntil, until > inputs.now {
            return String(format: AlarmReliabilityTexts.text("test.snoozeAll", "A real alarm would not sound now: all alarms are snoozed until %@."),
                          CustomReminderFormat.timeText(until, now: inputs.now))
        }
        switch inputs.urgentLow {
        case .off: return AlarmReliabilityTexts.text("test.off", "A real alarm would not sound now: the urgent low alarm is off.")
        case .typeOff: return AlarmReliabilityTexts.text("test.typeOff", "A real alarm would not sound now: the alarm type of the urgent low is off at this hour.")
        case let .snoozed(until):
            return String(format: AlarmReliabilityTexts.text("test.snoozed", "A real alarm would not sound now: the urgent low alarm is snoozed until %@."),
                          CustomReminderFormat.timeText(until, now: inputs.now))
        case .works, nil: return nil
        }
    }

    static func summary(of items: [AlarmReliabilityItem]) -> AlarmReliabilitySummary {
        AlarmReliabilitySummary(critical: items.filter { $0.status == .critical }.count,
                                warning: items.filter { $0.status == .warning }.count,
                                info: items.filter { $0.status == .info }.count)
    }

    /// Most serious first; items of the same status keep their order.
    static func sortedBySeverity(_ items: [AlarmReliabilityItem]) -> [AlarmReliabilityItem] {
        items.enumerated().sorted { lhs, rhs in
            lhs.element.status == rhs.element.status ? lhs.offset < rhs.offset : lhs.element.status > rhs.element.status
        }.map { $0.element }
    }
}

/// The way of an alarm from the sensor to the person, as the reliability check draws it.
enum AlarmPathStage: String, CaseIterable {
    case bluetooth
    case phone
    case notifications
    case focus
    case sound

    /// The findings that belong to this part of the way.
    var itemIDs: Set<AlarmReliabilityItemID> {
        switch self {
        case .bluetooth: return [.bluetoothPermission, .bluetoothPower]
        case .phone: return [.backgroundRefresh, .lowPowerMode]
        case .notifications: return [.notifications, .alertStyle]
        case .focus: return [.timeSensitive, .scheduledSummary, .focus]
        case .sound: return [.sound, .silentMode, .urgentLow, .quietWindow, .snoozeAll]
        }
    }
}

enum AlarmPathState: Equatable {
    case clear
    /// iOS does not tell the app, so the person looks there.
    case unknown
    case warning
    case blocked
    /// Lies behind a part that is blocked.
    case unreached
}

struct AlarmPathNode: Identifiable, Equatable {
    let stage: AlarmPathStage
    let state: AlarmPathState
    var id: AlarmPathStage { stage }
}

extension AlarmReliabilityEvaluator {
    /// The parts of the way in order. Parts without a finding (Bluetooth when the phone reads no sensor itself) are left out.
    static func path(of items: [AlarmReliabilityItem]) -> [AlarmPathNode] {
        var isCut = false
        return AlarmPathStage.allCases.compactMap { stage in
            guard !isCut else { return AlarmPathNode(stage: stage, state: .unreached) }
            let found = items.filter { stage.itemIDs.contains($0.id) }
            guard let worst = found.map({ $0.status }).max() else { return nil }
            switch worst {
            case .critical:
                isCut = true
                return AlarmPathNode(stage: stage, state: .blocked)
            case .warning:
                return AlarmPathNode(stage: stage, state: .warning)
            case .info, .ready:
                // iOS tells neither the Focus nor the silent switch.
                let personLooks = found.contains { [.focus, .silentMode].contains($0.id) && $0.status == .info }
                return AlarmPathNode(stage: stage, state: personLooks ? .unknown : .clear)
            }
        }
    }

    /// The finding the headline speaks of: the first problem on the way, else an urgent low that cannot sound, else the first warning.
    static func leadingItem(of items: [AlarmReliabilityItem]) -> AlarmReliabilityItem? {
        let onTheWay = AlarmPathStage.allCases.flatMap { stage in items.filter { stage.itemIDs.contains($0.id) } }
        return onTheWay.first { $0.status == .critical } ?? onTheWay.first { $0.status == .warning && $0.id == .urgentLow }
            ?? onTheWay.first { $0.status == .warning }
    }

    static func headline(for item: AlarmReliabilityItem) -> String {
        switch item.id {
        case .notifications:
            return item.status == .critical
                ? AlarmReliabilityTexts.text("headline.notifications", "Alarms cannot reach you")
                : AlarmReliabilityTexts.text("headline.quiet", "Alarms arrive quietly")
        case .alertStyle: return AlarmReliabilityTexts.text("headline.alertStyle", "An alarm may not show on a locked phone")
        case .sound: return AlarmReliabilityTexts.text("headline.sound", "An alarm may come without a sound")
        case .timeSensitive, .focus: return AlarmReliabilityTexts.text("headline.focus", "A Focus may silence an alarm")
        case .scheduledSummary, .backgroundRefresh, .lowPowerMode: return AlarmReliabilityTexts.text("headline.late", "An alarm may come late")
        case .silentMode: return AlarmReliabilityTexts.text("headline.silentMode", "Nothing rings through Silent mode")
        case .bluetoothPermission, .bluetoothPower: return AlarmReliabilityTexts.text("headline.bluetooth", "The sensor cannot reach the phone")
        case .urgentLow: return AlarmReliabilityTexts.text("headline.urgentLow", "An urgent low would not sound now")
        case .quietWindow: return AlarmReliabilityTexts.text("headline.quietWindow", "Alarms have no sound now")
        case .snoozeAll: return AlarmReliabilityTexts.text("headline.snoozeAll", "All alarms are snoozed now")
        }
    }

    /// What to do about a finding, in a few words, and what it changes. Nil where only the full explanation helps.
    static func fix(for item: AlarmReliabilityItem) -> (title: String, reason: String)? {
        guard item.needsAttention else { return nil }
        switch item.id {
        case .notifications:
            return (AlarmReliabilityTexts.text("fix.notifications", "Allow notifications"),
                    item.status == .critical
                        ? AlarmReliabilityTexts.text("fix.notifications.reason", "Without them no alarm reaches you")
                        : AlarmReliabilityTexts.text("fix.notifications.quiet", "Now they come without a sound or a banner"))
        case .alertStyle:
            return (AlarmReliabilityTexts.text("fix.alertStyle", "Switch on banners and the lock screen"),
                    AlarmReliabilityTexts.text("fix.alertStyle.reason", "Then an alarm shows on a locked phone"))
        case .sound:
            return (AlarmReliabilityTexts.text("fix.sound", "Switch on sounds"),
                    AlarmReliabilityTexts.text("fix.sound.reason", "Otherwise an alarm can arrive silently"))
        case .timeSensitive where item.action != nil:
            return (AlarmReliabilityTexts.text("fix.timeSensitive", "Switch on Time Sensitive Notifications"),
                    AlarmReliabilityTexts.text("fix.timeSensitive.reason", "Then an alarm comes through a Focus"))
        case .scheduledSummary:
            return (AlarmReliabilityTexts.text("fix.scheduledSummary", "Take the app out of the summary"),
                    AlarmReliabilityTexts.text("fix.scheduledSummary.reason", "Now an alarm that is not time-sensitive can wait for hours"))
        case .silentMode:
            return (AlarmReliabilityTexts.text("fix.silentMode", "Allow alarms"),
                    AlarmReliabilityTexts.text("fix.silentMode.reason", "Then the ones you chose ring in Silent mode"))
        case .bluetoothPermission where item.action != nil:
            return (AlarmReliabilityTexts.text("fix.bluetoothPermission", "Allow Bluetooth"),
                    AlarmReliabilityTexts.text("fix.bluetoothPermission.reason", "Without it the app cannot read the sensor"))
        case .bluetoothPower:
            return (AlarmReliabilityTexts.text("fix.bluetoothPower", "Switch Bluetooth on"),
                    AlarmReliabilityTexts.text("fix.bluetoothPower.reason", "In Control Center or Settings. Without it no alarm can come"))
        case .urgentLow:
            return (AlarmReliabilityTexts.text("fix.urgentLow", "Switch the urgent low alarm on"), item.detail)
        case .lowPowerMode:
            return (AlarmReliabilityTexts.text("fix.lowPowerMode", "Switch off Low Power Mode"),
                    AlarmReliabilityTexts.text("fix.lowPowerMode.reason", "In Settings > Battery. It can delay readings and alarms"))
        case .timeSensitive, .bluetoothPermission, .focus, .backgroundRefresh, .quietWindow, .snoozeAll:
            return nil
        }
    }
}

/// The result of the last check, for the row in Alerts and notifications (read from any thread).
final class AlarmReliabilityCache {
    static let shared = AlarmReliabilityCache()

    private let lock = NSLock()
    private var stored: AlarmReliabilitySummary?

    var lastSummary: AlarmReliabilitySummary? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }
}
