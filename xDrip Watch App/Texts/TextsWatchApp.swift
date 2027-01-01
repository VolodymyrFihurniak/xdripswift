//
//  TextsWatchApp.swift
//  xDrip Watch App
//
//  Created by Paul Plant on 27/4/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import Foundation

/// all Nightscout related texts
class Texts_WatchApp {
    static private let filename = "WatchApp"
    
    static let requestingData: String = {
        return NSLocalizedString("requestingData", tableName: filename, bundle: Bundle.main, value: "Requesting data...", comment: "watch app - text for requesting data")
    }()
    
    static let lastReading: String = {
        return NSLocalizedString("lastReading", tableName: filename, bundle: Bundle.main, value: "Last reading", comment: "watch app - text for last reading")
    }()
    
    static let noSensorData: String = {
        return NSLocalizedString("noSensorData", tableName: filename, bundle: Bundle.main, value: "No sensor data", comment: "watch app - text for no sensor data")
    }()

    static let watchLogCarbs: String = {
        return NSLocalizedString("watchLogCarbs", tableName: filename, bundle: Bundle.main, value: "Carbs", comment: "watch app - button to log carbs")
    }()

    static let watchLogInsulin: String = {
        return NSLocalizedString("watchLogInsulin", tableName: filename, bundle: Bundle.main, value: "Insulin", comment: "watch app - button to log insulin")
    }()

    static let watchLogSave: String = {
        return NSLocalizedString("watchLogSave", tableName: filename, bundle: Bundle.main, value: "Save", comment: "watch app - save a logged treatment")
    }()

    static let watchLogDelete: String = {
        return NSLocalizedString("watchLogDelete", tableName: filename, bundle: Bundle.main, value: "Delete", comment: "watch app - delete a logged treatment")
    }()

    static let watchLogDeleteEntry: String = {
        return NSLocalizedString("watchLogDeleteEntry", tableName: filename, bundle: Bundle.main, value: "Delete this entry?", comment: "watch app - confirm deleting a treatment")
    }()

    static let watchLogWaiting: String = {
        return NSLocalizedString("watchLogWaiting", tableName: filename, bundle: Bundle.main, value: "Waiting for iPhone", comment: "watch app - treatment not yet saved by the phone")
    }()

    static let watchLogEmpty: String = {
        return NSLocalizedString("watchLogEmpty", tableName: filename, bundle: Bundle.main, value: "No entries in 12 hours", comment: "watch app - empty treatment list")
    }()

    static let watchLogGrams: String = {
        return NSLocalizedString("watchLogGrams", tableName: filename, bundle: Bundle.main, value: "g", comment: "watch app - grams unit")
    }()

    static let watchLogUnits: String = {
        return NSLocalizedString("watchLogUnits", tableName: filename, bundle: Bundle.main, value: "U", comment: "watch app - insulin unit")
    }()

    static let watchLogBasal: String = {
        return NSLocalizedString("watchLogBasal", tableName: filename, bundle: Bundle.main, value: "Basal", comment: "watch app - basal injection row")
    }()

    static let watchLogBgCheck: String = {
        return NSLocalizedString("watchLogBgCheck", tableName: filename, bundle: Bundle.main, value: "BG check", comment: "watch app - blood glucose check row")
    }()

    static let watchLogNote: String = {
        return NSLocalizedString("watchLogNote", tableName: filename, bundle: Bundle.main, value: "Note", comment: "watch app - note row")
    }()

    static let watchAlarms: String = {
        return NSLocalizedString("watchAlarms", tableName: filename, bundle: Bundle.main, value: "Alarms", comment: "watch app - alarm snooze list")
    }()

    static let watchAllAlarms: String = {
        return NSLocalizedString("watchAllAlarms", tableName: filename, bundle: Bundle.main, value: "All alarms", comment: "watch app - snooze all alarms")
    }()

    static let watchSnoozedUntil: String = {
        return NSLocalizedString("watchSnoozedUntil", tableName: filename, bundle: Bundle.main, value: "Snoozed until", comment: "watch app - alarm snoozed until a time")
    }()

    static let watchEndSnooze: String = {
        return NSLocalizedString("watchEndSnooze", tableName: filename, bundle: Bundle.main, value: "End snooze", comment: "watch app - end an alarm snooze")
    }()

    static let watchPhoneUnreachable: String = {
        return NSLocalizedString("watchPhoneUnreachable", tableName: filename, bundle: Bundle.main, value: "iPhone is not reachable", comment: "watch app - a live request could not be sent")
    }()

    static let watchMinutes: String = {
        return NSLocalizedString("watchMinutes", tableName: filename, bundle: Bundle.main, value: "min", comment: "watch app - minutes unit")
    }()

    static let watchHours: String = {
        return NSLocalizedString("watchHours", tableName: filename, bundle: Bundle.main, value: "h", comment: "watch app - hours unit")
    }()

    static let watchSensor: String = {
        return NSLocalizedString("watchSensor", tableName: filename, bundle: Bundle.main, value: "Sensor", comment: "watch app - sensor section")
    }()

    static let watchSensorAge: String = {
        return NSLocalizedString("watchSensorAge", tableName: filename, bundle: Bundle.main, value: "Age", comment: "watch app - sensor age")
    }()

    static let watchSensorRemaining: String = {
        return NSLocalizedString("watchSensorRemaining", tableName: filename, bundle: Bundle.main, value: "Left", comment: "watch app - sensor life left")
    }()

    static let watchNoisySignal: String = {
        return NSLocalizedString("watchNoisySignal", tableName: filename, bundle: Bundle.main, value: "Noisy signal", comment: "watch app - noisy sensor warning")
    }()

    static let watchReadings: String = {
        return NSLocalizedString("watchReadings", tableName: filename, bundle: Bundle.main, value: "Readings", comment: "watch app - recent readings section")
    }()

    static let watchCalibrate: String = {
        return NSLocalizedString("watchCalibrate", tableName: filename, bundle: Bundle.main, value: "Calibrate", comment: "watch app - fingerstick calibration")
    }()

    static let watchCalibrationSaved: String = {
        return NSLocalizedString("watchCalibrationSaved", tableName: filename, bundle: Bundle.main, value: "Calibration saved", comment: "watch app - calibration accepted by the phone")
    }()

    static let watchDays: String = {
        return NSLocalizedString("watchDays", tableName: filename, bundle: Bundle.main, value: "d", comment: "watch app - days unit")
    }()

    static let watchLogTitle = NSLocalizedString("watchLogTitle", tableName: filename, bundle: .main, value: "Log", comment: "watch app - title of the log page and the plus button: log carbs or insulin")
    static let watchLastCarbsFormat = NSLocalizedString("watchLastCarbsFormat", tableName: filename, bundle: .main, value: "last %1$@, %2$@", comment: "watch app - the last logged carbs: amount with unit, then the time")
    static let watchLastInsulinFormat = NSLocalizedString("watchLastInsulinFormat", tableName: filename, bundle: .main, value: "last %1$@, %2$@", comment: "watch app - the last logged insulin: amount with unit, then the time")
    static let watchLastNone = NSLocalizedString("watchLastNone", tableName: filename, bundle: .main, value: "none in 12 hours", comment: "watch app - nothing of this kind was logged in the last 12 hours")
    static let watchAlarmsOnFormat = NSLocalizedString("watchAlarmsOnFormat", tableName: filename, bundle: .main, value: "on: %ld", comment: "watch app - number of alarms that are on, none snoozed")
    static let watchAlarmsSilentFormat = NSLocalizedString("watchAlarmsSilentFormat", tableName: filename, bundle: .main, value: "snoozed: %@", comment: "watch app - names of the snoozed alarms")
    static let watchNoReading = NSLocalizedString("watchNoReading", tableName: filename, bundle: .main, value: "no reading", comment: "watch app - stands under a time such as 12 min")
    static let watchLastValueFormat = NSLocalizedString("watchLastValueFormat", tableName: filename, bundle: .main, value: "%1$@ at %2$@", comment: "watch app - the last glucose value with its unit, then its time")
    static let watchCrownStepFormat = NSLocalizedString("watchCrownStepFormat", tableName: filename, bundle: .main, value: "crown: by %@", comment: "watch app - what one step of the Digital Crown adds, such as 1 g")
    static let watchNow = NSLocalizedString("watchNow", tableName: filename, bundle: .main, value: "now", comment: "watch app - stands before the current glucose value")
    static let watchActiveFormat = NSLocalizedString("watchActiveFormat", tableName: filename, bundle: .main, value: "%@ active", comment: "watch app - insulin on board with its unit")

    static let watchChangeFormat = NSLocalizedString("watchChangeFormat", tableName: filename, bundle: .main, value: "%1$@ in %2$ld min", comment: "watch app - big number page: the change of glucose with its unit and over how many minutes it happened")
    static let watchLastHour = NSLocalizedString("watchLastHour", tableName: filename, bundle: .main, value: "last hour", comment: "watch app - under the small line of the last hour")
    static let watchSensorUntilFormat = NSLocalizedString("watchSensorUntilFormat", tableName: filename, bundle: .main, value: "until %@", comment: "watch app - sensor page: the day the sensor ends")
    static let watchSensorEnded = NSLocalizedString("watchSensorEnded", tableName: filename, bundle: .main, value: "term is over", comment: "watch app - sensor page: the sensor is past its term")
    static let watchDataComing = NSLocalizedString("watchDataComing", tableName: filename, bundle: .main, value: "data is coming", comment: "watch app - sensor page: the newest reading is current")
    static let watchNoReadings = NSLocalizedString("watchNoReadings", tableName: filename, bundle: .main, value: "no readings", comment: "watch app - sensor page: there is no reading at all")
    static let watchDirectMeaning = NSLocalizedString("watchDirectMeaning", tableName: filename, bundle: .main, value: "The sensor talks to the watch itself. The iPhone can be far away.", comment: "watch app - what collecting directly from the sensor means")
    static let watchDirectCollectedFormat = NSLocalizedString("watchDirectCollectedFormat", tableName: filename, bundle: .main, value: "Collected readings: %ld", comment: "watch app - number of readings kept from the sensor")
    static let watchAlertsHere = NSLocalizedString("watchAlertsHere", tableName: filename, bundle: .main, value: "Sound here when the iPhone is away", comment: "watch app - alerts on the watch are on and the watch collects")
    static let watchAlertsWaiting = NSLocalizedString("watchAlertsWaiting", tableName: filename, bundle: .main, value: "Sound only while the watch collects", comment: "watch app - alerts on the watch are on, but it does not collect now")
    static let watchAlertsOff = NSLocalizedString("watchAlertsOff", tableName: filename, bundle: .main, value: "Off on the watch", comment: "watch app - every alert of the watch is off")
}
