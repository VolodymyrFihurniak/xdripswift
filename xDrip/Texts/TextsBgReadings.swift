//
//  TextsBgReadings.swift
//  xdrip
//
//  Created by Paul Plant on 24/7/23.
//  Copyright © 2023 Johan Degraeve. All rights reserved.
//

import Foundation

/// all texts related to bg reading views
enum Texts_BgReadings {
    static private let filename = "BgReadings"
    
    static let glucoseReadingsTitle:String = {
        return NSLocalizedString("glucoseReadingsTitle", tableName: filename, bundle: Bundle.main, value: "Glucose Readings", comment: "glucose reading")
    }()

    static let glucoseReadingTitle: String = {
        return NSLocalizedString("glucoseReadingTitle", tableName: filename, bundle: Bundle.main, value: "Glucose Reading", comment: "glucose reading")
    }()

    static let date: String = {
        return NSLocalizedString("date", tableName: filename, bundle: Bundle.main, value: "Date", comment: "which date should be selected")
    }()
    
    static let noReadingsToShow: String = {
        return NSLocalizedString("noReadingsToShow", tableName: filename, bundle: Bundle.main, value: "No readings to show", comment: "no readings are found for the selected date")
    }()

    static let generalSectionHeader: String = {
        return NSLocalizedString("generalSectionHeader", tableName: filename, bundle: Bundle.main, value: "General", comment: "general glucose reading section header")
    }()
    
    static let slopeSectionHeader: String = {
        return NSLocalizedString("slopeSectionHeader", tableName: filename, bundle: Bundle.main, value: "Slope", comment: "glucose reading slope header")
    }()
    
    static let internalDataSectionHeader: String = {
        return NSLocalizedString("internalDataSectionHeader", tableName: filename, bundle: Bundle.main, value: "Internal Data", comment: "internal glucose reading data")
    }()

    static let glucoseValueSectionHeader: String = {
        return NSLocalizedString("glucoseValueSectionHeader", tableName: filename, bundle: Bundle.main, value: "Glucose Value", comment: "glucose value processing section header")
    }()
    
    static let timestamp: String = {
        return NSLocalizedString("timestamp", tableName: filename, bundle: Bundle.main, value: "Timestamp", comment: "timestamp of glucose reading")
    }()

    static let receivedViaWatch: String = {
        NSLocalizedString("receivedViaWatch", tableName: filename, bundle: Bundle.main, value: "Received via Watch", comment: "accessibility label for a glucose reading collected by Apple Watch")
    }()

    static let alsoCollectedByWatch: String = {
        NSLocalizedString("alsoCollectedByWatch", tableName: filename, bundle: Bundle.main, value: "Also collected by Watch", comment: "Watch independently confirmed a reading supplied by the iPhone")
    }()

    static let receivedViaWatchAtFooterFormat: String = {
        NSLocalizedString("receivedViaWatchAtFooterFormat", tableName: filename, bundle: Bundle.main, value: "Received via Watch at %@", comment: "footer text explaining when a Watch reading arrived on iPhone")
    }()

    static let backfilledViaWatchAtFooterFormat: String = {
        NSLocalizedString("backfilledViaWatchAtFooterFormat", tableName: filename, bundle: Bundle.main, value: "Backfilled via Watch at %@", comment: "footer text explaining when the Watch collected a delayed glucose reading")
    }()

    static let backfilledAtFooterFormat: String = {
        return NSLocalizedString("backfilledAtFooterFormat", tableName: filename, bundle: Bundle.main, value: "Backfilled %@", comment: "footer text explaining when a glucose reading was backfilled")
    }()
    
    static let calculatedValue: String = {
        return NSLocalizedString("calculatedValue", tableName: filename, bundle: Bundle.main, value: "Calculated Value", comment: "calculated value of the glucose readings")
    }()

    static let calibratedValue: String = {
        return NSLocalizedString("calibratedValue", tableName: filename, bundle: Bundle.main, value: "Calibrated Value", comment: "calibrated value of the glucose reading")
    }()

    static let finalGlucose: String = {
        return NSLocalizedString("finalGlucose", tableName: filename, bundle: Bundle.main, value: "Glucose Value", comment: "final glucose value after post processing")
    }()

    static let glucoseRange: String = {
        return NSLocalizedString("glucoseRange", tableName: filename, bundle: Bundle.main, value: "Glucose Range", comment: "glucose range row title")
    }()

    static let bgRangeUrgent: String = {
        return NSLocalizedString("bgRangeUrgent", tableName: filename, bundle: Bundle.main, value: "Urgent", comment: "urgent glucose range description")
    }()

    static let bgRangeNotUrgent: String = {
        return NSLocalizedString("bgRangeNotUrgent", tableName: filename, bundle: Bundle.main, value: "Not Urgent", comment: "not urgent glucose range description")
    }()

    static let bgRangeInRange: String = {
        return NSLocalizedString("bgRangeInRange", tableName: filename, bundle: Bundle.main, value: "In Range", comment: "in range glucose range description")
    }()
    
    static let slopeArrow: String = {
        return NSLocalizedString("slopeArrow", tableName: filename, bundle: Bundle.main, value: "Slope Arrow", comment: "the slope arrow of the glucose reading")
    }()
    
    static let slopePerMinute: String = {
        return NSLocalizedString("slopePerMinute", tableName: filename, bundle: Bundle.main, value: "Slope/minute", comment: "the slope value of the glucose reading per minute")
    }()
    
    static let slopePer5Minutes: String = {
        return NSLocalizedString("slopePer5Minutes", tableName: filename, bundle: Bundle.main, value: "Slope/5 minutes", comment: "the slope value of the glucose reading per 5 minutes")
    }()
    
    static let id:String = {
        return NSLocalizedString("id", tableName: filename, bundle: Bundle.main, value: "ID", comment: "id of the glucose reading")
    }()
    
    static let deviceName: String = {
        return NSLocalizedString("deviceName", tableName: filename, bundle: Bundle.main, value: "Device", comment: "device name of the transmitter used to send the glucose reading")
    }()
    
    static let rawData: String = {
        return NSLocalizedString("rawData", tableName: filename, bundle: Bundle.main, value: "Raw Data", comment: "the raw data value of the glucose reading")
    }()

    static let rawValue: String = {
        return NSLocalizedString("rawValue", tableName: filename, bundle: Bundle.main, value: "Raw Value", comment: "raw glucose value of the glucose reading")
    }()

    static let adjustedValue: String = {
        return NSLocalizedString("adjustedValue", tableName: filename, bundle: Bundle.main, value: "Adjusted Value", comment: "adjusted glucose value of the glucose reading")
    }()

    static let smoothedValue: String = {
        return NSLocalizedString("smoothedValue", tableName: filename, bundle: Bundle.main, value: "Smoothed Value", comment: "smoothed glucose value of the glucose reading")
    }()

    static let finalValue: String = {
        return NSLocalizedString("finalValue", tableName: filename, bundle: Bundle.main, value: "Final Value", comment: "final stored glucose value of the glucose reading")
    }()
    
    static let calibrationTitle: String = {
        return NSLocalizedString("calibrationTitle", tableName: filename, bundle: Bundle.main, value: "Calibration Applied", comment: "the calibration applied to the glucose reading")
    }()
    
    static let slope: String = {
        return NSLocalizedString("slope", tableName: filename, bundle: Bundle.main, value: "Slope", comment: "the slope applied to the calibration")
    }()
    
    static let intercept: String = {
        return NSLocalizedString("intercept", tableName: filename, bundle: Bundle.main, value: "Intercept", comment: "the intercept applied to the calibration")
    }()
    
    static let calibrationValue: String = {
        return NSLocalizedString("calibrationValue", tableName: filename, bundle: Bundle.main, value: "Calibration Value", comment: "the calibration value applied to the calibration")
    }()
    
    static let sensorRawValue: String = {
        return NSLocalizedString("sensorRawValue", tableName: filename, bundle: Bundle.main, value: "Sensor Raw Value", comment: "the raw value to which the calibration was applied")
    }()

    static let select = NSLocalizedString("bgReadings_select", tableName: filename, bundle: .main, value: "Select", comment: "glucose readings: starts the selection of several readings")
    static let filterAll = NSLocalizedString("bgReadings_filterAll", tableName: filename, bundle: .main, value: "All", comment: "glucose readings filter, the number of readings follows")
    static let filterOutOfRange = NSLocalizedString("bgReadings_filterOutOfRange", tableName: filename, bundle: .main, value: "Out of range", comment: "glucose readings filter, the number of readings follows")
    static let filterBackfilled = NSLocalizedString("bgReadings_filterBackfilled", tableName: filename, bundle: .main, value: "Backfilled", comment: "glucose readings filter, the number of readings follows")
    static let backfilledReading = NSLocalizedString("bgReadings_backfilledReading", tableName: filename, bundle: .main, value: "backfilled", comment: "glucose readings: small mark of a reading that came later than measured")
    static let episodeLow = NSLocalizedString("bgReadings_episodeLow", tableName: filename, bundle: .main, value: "Low", comment: "glucose readings: title of an episode below range, its times follow")
    static let episodeHigh = NSLocalizedString("bgReadings_episodeHigh", tableName: filename, bundle: .main, value: "High", comment: "glucose readings: title of an episode above range, its times follow")
    static let lowest = NSLocalizedString("bgReadings_lowest", tableName: filename, bundle: .main, value: "lowest", comment: "glucose readings: mark of an episode's lowest reading")
    static let highest = NSLocalizedString("bgReadings_highest", tableName: filename, bundle: .main, value: "highest", comment: "glucose readings: mark of an episode's highest reading")
    static let showMoreFormat = NSLocalizedString("bgReadings_showMoreFormat", tableName: filename, bundle: .main, value: "%ld more", comment: "glucose readings: opens the other readings of an episode")
    static let showLess = NSLocalizedString("bgReadings_showLess", tableName: filename, bundle: .main, value: "Show less", comment: "glucose readings: closes the readings of an episode")
    static let selectedFormat = NSLocalizedString("bgReadings_selectedFormat", tableName: filename, bundle: .main, value: "%ld selected", comment: "glucose readings: how many readings are selected")
    static let deleteSelectedFormat = NSLocalizedString("bgReadings_deleteSelectedFormat", tableName: filename, bundle: .main, value: "Delete %ld readings? They are removed from Nightscout too.", comment: "glucose readings: question before deleting the selected readings")

    static let previousReading = NSLocalizedString("readingDetail_previous", tableName: filename, bundle: .main, value: "Previous reading", comment: "reading details: arrow to the reading before this one")
    static let nextReading = NSLocalizedString("readingDetail_next", tableName: filename, bundle: .main, value: "Next reading", comment: "reading details: arrow to the reading after this one")
    static let changeFormat = NSLocalizedString("readingDetail_changeFormat", tableName: filename, bundle: .main, value: "%@ in 5 min", comment: "reading details: change of glucose over five minutes, such as +0.2")
    static let stepsTitleFormat = NSLocalizedString("readingDetail_stepsTitleFormat", tableName: filename, bundle: .main, value: "How %@ came about", comment: "reading details: title over the steps from the sensor's value to the shown one")
    static let stepRaw = NSLocalizedString("readingDetail_stepRaw", tableName: filename, bundle: .main, value: "Sensor gave", comment: "reading details: first step, the sensor's own value")
    static let stepRawDetail = NSLocalizedString("readingDetail_stepRawDetail", tableName: filename, bundle: .main, value: "unprocessed", comment: "reading details: under the sensor's own value")
    static let stepCalibration = NSLocalizedString("readingDetail_stepCalibration", tableName: filename, bundle: .main, value: "Calibration", comment: "reading details: step")
    static let stepCalibrationDetailFormat = NSLocalizedString("readingDetail_stepCalibrationDetailFormat", tableName: filename, bundle: .main, value: "from %@", comment: "reading details: date and time of the calibration that was used")
    static let stepAdjustment = NSLocalizedString("readingDetail_stepAdjustment", tableName: filename, bundle: .main, value: "Adjustment", comment: "reading details: step, the person's own correction of the sensor")
    static let stepSmoothing = NSLocalizedString("readingDetail_stepSmoothing", tableName: filename, bundle: .main, value: "Smoothing", comment: "reading details: step")
    static let stepApplied = NSLocalizedString("readingDetail_stepApplied", tableName: filename, bundle: .main, value: "applied", comment: "reading details: under a step that was used for this reading")
    static let stepNotApplied = NSLocalizedString("readingDetail_stepNotApplied", tableName: filename, bundle: .main, value: "not applied", comment: "reading details: under a step that was not used for this reading")
    static let serviceData = NSLocalizedString("readingDetail_serviceData", tableName: filename, bundle: .main, value: "Service data", comment: "reading details: row that opens every stored field")
    static let serviceDataHint = NSLocalizedString("readingDetail_serviceDataHint", tableName: filename, bundle: .main, value: "ID, slope, intercept", comment: "reading details: what the service data holds")
    static let deleteReading = NSLocalizedString("readingDetail_delete", tableName: filename, bundle: .main, value: "Delete reading", comment: "reading details: button")
    static let deleteReadingQuestion = NSLocalizedString("readingDetail_deleteQuestion", tableName: filename, bundle: .main, value: "Delete this reading? It is removed from Nightscout too.", comment: "reading details: question before the reading is deleted")
}
