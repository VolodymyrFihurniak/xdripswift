import Foundation

/// all texts for Alerts related texts (texts in notifications, etc.) and Alert Settings Views related texts
class Texts_Alerts {
    static private let filename = "Alerts"
    static let sensorEndingSoon = NSLocalizedString("sensorExpiry.endingSoon", tableName: filename, bundle: .main, value: "Sensor Ending Soon", comment: "Sensor expiry reminder")

    static let sensorExpectedExpiry = NSLocalizedString("sensorExpiry.expectedExpiry", tableName: filename, bundle: .main, value: "Expected Sensor Expiry", comment: "Sensor expiry reminder")

    static let hoursBeforeExpiry = NSLocalizedString("sensorExpiry.hoursBefore", tableName: filename, bundle: .main, value: "Hours before expiry", comment: "Sensor expiry reminder")

    static let sensorExpiryHoursHelp = NSLocalizedString("sensorExpiry.hoursHelp", tableName: filename, bundle: .main, value: "Enter a whole number from 1 to 48 hours.", comment: "Sensor expiry reminder")

    static let sensorEndingSoonBody = NSLocalizedString("sensorExpiry.endingSoonBody", tableName: filename, bundle: .main, value: "Your sensor is expected to reach the end of its lifetime on %@.", comment: "Sensor expiry reminder")

    static let sensorExpectedExpiryBody = NSLocalizedString("sensorExpiry.expectedExpiryBody", tableName: filename, bundle: .main, value: "Your sensor has reached its expected expiry time (%@).", comment: "Sensor expiry reminder")

    
    // MARK:- Body Text in the alerts
    static let highAlertTitle: String = {
        return NSLocalizedString("alerts_highalerttitle", tableName: filename, bundle: Bundle.main, value: "High Alarm", comment: "When high alarm rises, this is the start of the text shown in the title of the alert notification, also in alert settings list, for the name of the alarm")
    }()
    
    static let veryHighAlertTitle: String = {
        return NSLocalizedString("alerts_veryhighalerttitle", tableName: filename, bundle: Bundle.main, value: "Very High Alarm", comment: "When very high alert rises, this is the start of the text shown in the title of the alert notification, also in alert settings list, for the name of the alert")
    }()
    
    static let predictedLowAlertTitle = NSLocalizedString("alerts_predictedLowAlertTitle", tableName: filename, bundle: .main, value: "Predicted Low", comment: "Experimental alert raised when the glucose forecast falls below the alert value")
    static let signalRestoredTitle = NSLocalizedString("alerts_signalRestoredTitle", tableName: filename, bundle: .main, value: "Signal restored", comment: "Notification title: readings are arriving again after a loss")
    static let signalRestoredBody = NSLocalizedString("alerts_signalRestoredBody", tableName: filename, bundle: .main, value: "Readings are back after %ld min.", comment: "Notification body: minutes without readings")
    static let predictedHighAlertTitle = NSLocalizedString("alerts_predictedHighAlertTitle", tableName: filename, bundle: .main, value: "Predicted High", comment: "Experimental alert raised when the glucose forecast rises above the alert value")
    static let persistentHighAlertTitle = NSLocalizedString("alerts_persistentHighAlertTitle", tableName: filename, bundle: .main, value: "Persistent High", comment: "Experimental alert raised when glucose has stayed above the alert value for the whole set duration")
    static let persistentHighForMinutes = NSLocalizedString("alerts_persistentHighForMinutes", tableName: filename, bundle: .main, value: "for %ld min", comment: "Persistent high alert: how long glucose has been above the value, e.g. 'for 75 min'")
    static let predictedLowInMinutes = NSLocalizedString("alerts_predictedLowInMinutes", tableName: filename, bundle: .main, value: "in %ld min", comment: "Predicted low alert: when the forecast reaches the value, e.g. 'in 20 min'")

    static let lowAlertTitle: String = {
        return NSLocalizedString("alerts_lowalerttitle", tableName: filename, bundle: Bundle.main, value: "Low Alarm", comment: "When very low alert rises, this is the start of the text shown in the title of the alert notification, also in alert settings list, for the name of the alert")
    }()
    
    static let veryLowAlertTitle: String = {
        return NSLocalizedString("alerts_verylowalerttitle", tableName: filename, bundle: Bundle.main, value: "Very Low Alarm", comment: "When very low alert rises, this is the start of the text shown in the title of the alert notification, also in alert settings list, for the name of the alert")
    }()

    // Concise titles used only by the large snooze presentation.
    static let highSnoozeTitle: String = {
        return NSLocalizedString("alerts_snooze_high_title", tableName: filename, bundle: Bundle.main, value: "High", comment: "Concise high alarm title shown in the large snooze screen")
    }()

    static let veryHighSnoozeTitle: String = {
        return NSLocalizedString("alerts_snooze_very_high_title", tableName: filename, bundle: Bundle.main, value: "Very High", comment: "Concise very high alarm title shown in the large snooze screen")
    }()

    static let lowSnoozeTitle: String = {
        return NSLocalizedString("alerts_snooze_low_title", tableName: filename, bundle: Bundle.main, value: "Low", comment: "Concise low alarm title shown in the large snooze screen")
    }()

    static let veryLowSnoozeTitle: String = {
        return NSLocalizedString("alerts_snooze_very_low_title", tableName: filename, bundle: Bundle.main, value: "Very Low", comment: "Concise very low alarm title shown in the large snooze screen")
    }()

    static let fastDropSnoozeTitle: String = {
        return NSLocalizedString("alerts_snooze_fast_drop_title", tableName: filename, bundle: Bundle.main, value: "Fast Drop", comment: "Concise fast drop alarm title shown in the large snooze screen")
    }()

    static let fastRiseSnoozeTitle: String = {
        return NSLocalizedString("alerts_snooze_fast_rise_title", tableName: filename, bundle: Bundle.main, value: "Fast Rise", comment: "Concise fast rise alarm title shown in the large snooze screen")
    }()
    
    static let missedReadingAlertTitle: String = {
        return NSLocalizedString("alerts_missedreadingalerttitle", tableName: filename, bundle: Bundle.main, value: "Missed Readings", comment: "When Missed reading alert happens, this is the title of the alert notification, also in alert settings list, for the name of the alert")
    }()

    static let notLoopingAlertTitle: String = {
        return NSLocalizedString("alerts_notloopingalerttitle", tableName: filename, bundle: Bundle.main, value: "Not Looping", comment: "When the OS-AID loop has not completed a recent cycle, this is the title of the alert notification and the alert settings list title")
    }()

    static let sensorTransmitterFailureAlertTitle: String = {
        return NSLocalizedString(
            "alerts_sensortransmitterfailure",
            tableName: filename,
            bundle: Bundle.main,
            value: "Sensor/Transmitter Failure",
            comment: "Alarm settings title for a terminal failure reported by the active sensor or transmitter"
        )
    }()
    
    static let calibrationNeededAlertTitle: String = {
        return NSLocalizedString("alerts_calibrationneeded", tableName: filename, bundle: Bundle.main, value: "Calibration Reminder", comment: "when calibration is needed, this is the title of the alert notification, also in alert settings list, for the name of the alert")
    }()
    
    static let batteryLowAlertTitle: String = {
        return NSLocalizedString("alerts_batterylow", tableName: filename, bundle: Bundle.main, value: "Transmitter Battery Low", comment: "transmitter battery low, this is the title of the alert notification, also in alert settings list, for the name of the alert")
    }()
    
    static let phoneBatteryLowAlertTitle: String = {
        return NSLocalizedString("alerts_phonebatterylow", tableName: filename, bundle: Bundle.main, value: "Phone Battery Low", comment: "phone battery low, this is the title of the alert notification, also in alert settings list, for the name of the alert")
    }()
    
    static let fastDropTitle: String = {
        return NSLocalizedString("alerts_fastdrop", tableName: filename, bundle: Bundle.main, value: "Fast Drop Alarm", comment: "When fast drop alert rises, this is the start of the text shown in the title of the alert notification, also in alert settings list, for the name of the alert")
    }()

    static let fastRiseTitle: String = {
        return NSLocalizedString("alerts_fastrise", tableName: filename, bundle: Bundle.main, value: "Fast Rise Alarm", comment: "When fast drop alert rises, this is the start of the text shown in the title of the alert notification, also in alert settings list, for the name of the alert")
    }()
    
    static let snooze: String = {
        return NSLocalizedString("alerts_snooze", tableName: filename, bundle: Bundle.main, value: "Snooze", comment: "Action text for alerts. This is the button that allows to snooze the alert")
    }()
    
    static let selectSnoozeTime: String = {
        return NSLocalizedString("alerts_select_snooze_time", tableName: filename, bundle: Bundle.main, value: "Select Snooze Time", comment: "When pop up is shown to let user pick the snooze time, this is the title of this pop up")
    }()

    static let otherSnoozeTime = NSLocalizedString("alerts_other_snooze_time", tableName: filename, bundle: .main, value: "Other Time…", comment: "Alarm screen: button that opens the list of all snooze periods")
    static let closeWithoutSnoozing = NSLocalizedString("alerts_close_without_snoozing", tableName: filename, bundle: .main, value: "Close without snoozing", comment: "Alarm screen: button that closes the screen and leaves the alarm active")
    
    static let alertsScreenTitle: String = {
        return NSLocalizedString("alertssettingsview_screentitle", tableName: filename, bundle: Bundle.main, value: "Alarms", comment: "shown on top of the screen that allows user to view all the alerts in one table")
    }()
    
    static let editAlertScreenTitle: String = {
        return NSLocalizedString("alertsettingsview_screentitle", tableName: filename, bundle: Bundle.main, value: "Edit Alarm", comment: "shown on top of the screen that allows user to edit an alert")
    }()

    static let alertStart: String = {
        return NSLocalizedString("alertstart", tableName: filename, bundle: Bundle.main, value: "Apply from:", comment: "an alert is applicable as of a certain timestamp in the day, this is the text in the field in the settings screen that allows to modify this timestamp")
    }()
    
    static let alertValue: String = {
        return NSLocalizedString("alertvalue", tableName: filename, bundle: Bundle.main, value: "Value", comment: "an alert is applicable as of a certain value (eg low alert as of 70 mg/dl), this is the name of the field in the settings screen that allows to modify this valule")
    }()
    
    static let alertWhenBelowValue: String = {
        return NSLocalizedString("alertWhenBelowValue", tableName: filename, bundle: Bundle.main, value: "Only When Below", comment: "an alert is only triggered when below a certain value")
    }()
    
    static let alertWhenAboveValue: String = {
        return NSLocalizedString("alertWhenAboveValue", tableName: filename, bundle: Bundle.main, value: "Only When Above", comment: "an alert is only triggered when above a certain value")
    }()
    
    static let alerttype: String = {
        return NSLocalizedString("alerttype", tableName: filename, bundle: Bundle.main, value: "Alarm Type", comment: "an alert is applicable as of a certain value (eg low alert as of 70 mg/dl), this is the name of the field in the settings screen that allows to modify this valule")
    }()
    
    static let changeAlertValue: String = {
        return NSLocalizedString("changealertvalue", tableName: filename, bundle: Bundle.main, value: "Change Alarm Value", comment: "when editing an alert value, a pop is shown, this is the explanation message in the pop up")
    }()
    
    static let changeAlertTriggerValue: String = {
        return NSLocalizedString("changeAlertTriggerValue", tableName: filename, bundle: Bundle.main, value: "Change Alarm Trigger Value", comment: "when editing an alert trigger value, a pop is shown, this is the explanation message in the pop up")
    }()
    
    static let confirmDeletionAlert: String = {
        return NSLocalizedString("confirmdeletionalert", tableName: filename, bundle: Bundle.main, value: "Delete Alarm?", comment: "when trying to delete an alert, user needs to confirm first, this is the message")
    }()
    
    static let alertTypeUrgent: String = {
        return NSLocalizedString("alertTypeUrgent", tableName: filename, bundle: Bundle.main, value: "Urgent", comment: "text to show an urgent alarm type")
    }()
    
    static let alertTypeWarning: String = {
        return NSLocalizedString("alertTypeWarning", tableName: filename, bundle: Bundle.main, value: "Warning", comment: "text to show a warning alarm type")
    }()
    
    static let testAlarm: String = {
        return NSLocalizedString("alerts_testAlarm", tableName: filename, bundle: Bundle.main, value: "Test alarm", comment: "Button and dialog title of the test of an alarm")
    }()
    
    static let testAlarmNow: String = {
        return NSLocalizedString("alerts_testAlarmNow", tableName: filename, bundle: Bundle.main, value: "Now", comment: "Test the alarm right away")
    }()
    
    static let testAlarmDelayed: String = {
        return NSLocalizedString("alerts_testAlarmDelayed", tableName: filename, bundle: Bundle.main, value: "In 10 seconds (lock the phone)", comment: "Test the alarm after a moment")
    }()
    
    static let testAlarmMarker: String = {
        return NSLocalizedString("alerts_testAlarmMarker", tableName: filename, bundle: Bundle.main, value: "TEST", comment: "Marks the title of a test alarm")
    }()
    
    static let testAlarmDetail: String = {
        return NSLocalizedString("alerts_testAlarmDetail", tableName: filename, bundle: Bundle.main, value: "Test alarm: nothing is snoozed", comment: "Shown on the screen of a test alarm")
    }()
    
    static let testAlarmSounding: String = {
        return NSLocalizedString("alerts_testAlarmSounding", tableName: filename, bundle: Bundle.main, value: "An alarm is sounding. Test when it has stopped.", comment: "Why no test was made")
    }()
    
    static let testAlarmQuiet: String = {
        return NSLocalizedString("alerts_testAlarmQuiet", tableName: filename, bundle: Bundle.main, value: "Quiet window: no sound or vibration now, a real alarm would be the same.", comment: "The test is silent because of the quiet window")
    }()

    static let shortVeryLow = NSLocalizedString("alerts_short_veryLow", tableName: filename, bundle: .main, value: "Very low", comment: "short name of the very low alarm in lists")
    static let shortLow = NSLocalizedString("alerts_short_low", tableName: filename, bundle: .main, value: "Low", comment: "short name of the low alarm in lists")
    static let shortHigh = NSLocalizedString("alerts_short_high", tableName: filename, bundle: .main, value: "High", comment: "short name of the high alarm in lists")
    static let shortVeryHigh = NSLocalizedString("alerts_short_veryHigh", tableName: filename, bundle: .main, value: "Very high", comment: "short name of the very high alarm in lists")
    static let shortFastDrop = NSLocalizedString("alerts_short_fastDrop", tableName: filename, bundle: .main, value: "Fast drop", comment: "short name of the fast drop alarm in lists")
    static let shortFastRise = NSLocalizedString("alerts_short_fastRise", tableName: filename, bundle: .main, value: "Fast rise", comment: "short name of the fast rise alarm in lists")
    static let shortPredictedLow = NSLocalizedString("alerts_short_predictedLow", tableName: filename, bundle: .main, value: "Predicted low", comment: "short name of the predicted low alarm in lists")
    static let shortPredictedHigh = NSLocalizedString("alerts_short_predictedHigh", tableName: filename, bundle: .main, value: "Predicted high", comment: "short name of the predicted high alarm in lists")
    static let shortPersistentHigh = NSLocalizedString("alerts_short_persistentHigh", tableName: filename, bundle: .main, value: "Persistent high", comment: "short name of the persistent high alarm in lists")
    static let urgentAdjective = NSLocalizedString("alerts_urgentAdjective", tableName: filename, bundle: .main, value: "urgent", comment: "alarm list: added after the limit of an urgent alarm")
    static let conditionBelow = NSLocalizedString("alerts_condition_below", tableName: filename, bundle: .main, value: "below %@", comment: "when an alarm sounds: below this value")
    static let conditionAbove = NSLocalizedString("alerts_condition_above", tableName: filename, bundle: .main, value: "above %@", comment: "when an alarm sounds: above this value")
    static let conditionPredictedBelow = NSLocalizedString("alerts_condition_predictedBelow", tableName: filename, bundle: .main, value: "below %1$@ within %2$ld min", comment: "when the predicted low alarm sounds: limit and minutes ahead")
    static let conditionPredictedAbove = NSLocalizedString("alerts_condition_predictedAbove", tableName: filename, bundle: .main, value: "above %1$@ within %2$ld min", comment: "when the predicted high alarm sounds: limit and minutes ahead")
    static let conditionAboveForMinutes = NSLocalizedString("alerts_condition_aboveForMinutes", tableName: filename, bundle: .main, value: "above %1$@ for %2$ld min", comment: "when the persistent high alarm sounds: limit and duration")
    static let conditionFastDrop = NSLocalizedString("alerts_condition_fastDrop", tableName: filename, bundle: .main, value: "more than %1$@ in 5 min, below %2$@", comment: "when the fast drop alarm sounds: change and the value it must be below")
    static let conditionFastRise = NSLocalizedString("alerts_condition_fastRise", tableName: filename, bundle: .main, value: "more than %1$@ in 5 min, above %2$@", comment: "when the fast rise alarm sounds: change and the value it must be above")
    static let conditionNoReadings = NSLocalizedString("alerts_condition_noReadings", tableName: filename, bundle: .main, value: "no readings for %ld min", comment: "when the missed readings alarm sounds")
    static let conditionNotLooping = NSLocalizedString("alerts_condition_notLooping", tableName: filename, bundle: .main, value: "no loop for %ld min", comment: "when the not looping alarm sounds")
    static let conditionHoursAfterCalibration = NSLocalizedString("alerts_condition_hoursAfterCalibration", tableName: filename, bundle: .main, value: "%ld h after the last one", comment: "when the calibration reminder sounds")
    static let conditionHoursBeforeEnd = NSLocalizedString("alerts_condition_hoursBeforeEnd", tableName: filename, bundle: .main, value: "%ld h before the end", comment: "when the sensor reminder sounds")

    static let logCarbs = NSLocalizedString("alerts_logCarbs", tableName: filename, bundle: .main, value: "Log carbs", comment: "button of a low alarm that opens the carbs form, the alarm is not snoozed by it")

    static let allDay = NSLocalizedString("alerts_allDay", tableName: filename, bundle: .main, value: "all day", comment: "alarm list: the alarm has one limit for the whole day")
    static let valueFromTime = NSLocalizedString("alerts_valueFromTime", tableName: filename, bundle: .main, value: "%1$@ from %2$@", comment: "alarm list: limit and the time it applies from, like 10.0 from 07:00")
    static let groupLow = NSLocalizedString("alerts_group_low", tableName: filename, bundle: .main, value: "Low glucose", comment: "alarm list: group title")
    static let groupHigh = NSLocalizedString("alerts_group_high", tableName: filename, bundle: .main, value: "High glucose", comment: "alarm list: group title")
    static let groupSensor = NSLocalizedString("alerts_group_sensor", tableName: filename, bundle: .main, value: "Sensor and phone", comment: "alarm list: group title")
    static let disabledCount = NSLocalizedString("alerts_disabledCount", tableName: filename, bundle: .main, value: "Off: %ld", comment: "alarm list: row that unfolds the alarms that are off")
    static let periodCount = NSLocalizedString("alerts_periodCount", tableName: filename, bundle: .main, value: "Periods: %ld", comment: "alarm list: how many limits the alarm has over the day")
    static let diagramTitle = NSLocalizedString("alerts_diagramTitle", tableName: filename, bundle: .main, value: "When an alarm sounds", comment: "title of the diagram of a day with the alarm limits")
    static let withoutSound = NSLocalizedString("alerts_withoutSound", tableName: filename, bundle: .main, value: "no sound", comment: "diagram: the alarm shows here but makes no sound")
    static let quiet = NSLocalizedString("alerts_quiet", tableName: filename, bundle: .main, value: "quiet", comment: "diagram: no alarm between these limits")
    static let nowValue = NSLocalizedString("alerts_nowValue", tableName: filename, bundle: .main, value: "now %@", comment: "diagram: the last glucose value")
    static let timesPastFormat = NSLocalizedString("alerts_timesPastFormat", tableName: filename, bundle: .main, value: "Times it would have sounded in the last %1$ld days: %2$ld", comment: "alarm editor: days, then how many times the alarm would have sounded with this limit")
    static let addPeriod = NSLocalizedString("alerts_addPeriod", tableName: filename, bundle: .main, value: "Add a period", comment: "alarm editor: button and title, a part of the day with its own limit")
    static let deletePeriod = NSLocalizedString("alerts_deletePeriod", tableName: filename, bundle: .main, value: "Delete this one", comment: "alarm editor: deletes the period that is shown")
    static let sectionWhen = NSLocalizedString("alerts_section_when", tableName: filename, bundle: .main, value: "When", comment: "alarm editor: section with the periods of the day")
    static let sectionHow = NSLocalizedString("alerts_section_how", tableName: filename, bundle: .main, value: "How it sounds", comment: "alarm editor: section with the alarm type")
    static let periodFromTo = NSLocalizedString("alerts_periodFromTo", tableName: filename, bundle: .main, value: "Period from %1$@ to %2$@", comment: "alarm editor: section with the limit of one period")
    static let soundsWhenBelow = NSLocalizedString("alerts_soundsWhenBelow", tableName: filename, bundle: .main, value: "sounds when below", comment: "alarm editor: over the limit")
    static let soundsWhenAbove = NSLocalizedString("alerts_soundsWhenAbove", tableName: filename, bundle: .main, value: "sounds when above", comment: "alarm editor: over the limit")
    static let raiseLimit = NSLocalizedString("alerts_raiseLimit", tableName: filename, bundle: .main, value: "Raise the limit", comment: "alarm editor: plus button, for VoiceOver")
    static let lowerLimit = NSLocalizedString("alerts_lowerLimit", tableName: filename, bundle: .main, value: "Lower the limit", comment: "alarm editor: minus button, for VoiceOver")
    static let soundAndVibration = NSLocalizedString("alerts_soundAndVibration", tableName: filename, bundle: .main, value: "Sound and vibration", comment: "alarm editor: what the chosen alarm type does")
    static let soundRepeats = NSLocalizedString("alerts_soundRepeats", tableName: filename, bundle: .main, value: "repeats", comment: "alarm editor: the sound repeats until the alarm is answered")
    static let soundVibrates = NSLocalizedString("alerts_soundVibrates", tableName: filename, bundle: .main, value: "vibration", comment: "alarm editor: the alarm vibrates")
    static let inSilentMode = NSLocalizedString("alerts_inSilentMode", tableName: filename, bundle: .main, value: "In Silent mode", comment: "alarm editor: whether the alarm is heard in Silent mode")
    static let isHeard = NSLocalizedString("alerts_isHeard", tableName: filename, bundle: .main, value: "Sounds", comment: "alarm editor: the alarm is heard in Silent mode")
    static let isNotHeard = NSLocalizedString("alerts_isNotHeard", tableName: filename, bundle: .main, value: "Does not sound", comment: "alarm editor: the alarm is not heard in Silent mode")
    static let soundFooter = NSLocalizedString("alerts_soundFooter", tableName: filename, bundle: .main, value: "Sound, vibration and Silent mode are changed in the alarm type.", comment: "alarm editor: footer")
    static let typeIsOff = NSLocalizedString("alerts_typeIsOff", tableName: filename, bundle: .main, value: "This alarm type is off, so the alarm does not sound in this period.", comment: "alarm editor: warning")
    static let offShort = NSLocalizedString("alerts_offShort", tableName: filename, bundle: .main, value: "off", comment: "alarm editor: on the strip of periods, the alarm is off then")
}
