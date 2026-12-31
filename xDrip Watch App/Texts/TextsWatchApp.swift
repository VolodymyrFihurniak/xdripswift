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

}
