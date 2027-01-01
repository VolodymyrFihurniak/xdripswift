import Foundation

/// all texts related to calibration
enum Texts_HomeView {
    static private let filename = "HomeView"

    static let expandChart: String = {
        return NSLocalizedString("home_expandChart", tableName: filename, bundle: Bundle.main, value: "Expand chart", comment: "accessibility label for the iPad full screen chart button")
    }()
    
    static let snoozeButton:String = {
        return NSLocalizedString("presnooze", tableName: filename, bundle: Bundle.main, value: "Snooze", comment: "Text in button on home screen")
    }()

    static let snoozeAllTitle:String = {
        return NSLocalizedString("snoozeAllTitle", tableName: filename, bundle: Bundle.main, value: "Snooze All Alarms", comment: "snooze all text in snooze screen")
    }()

    static let snoozeAllDisabled:String = {
        return NSLocalizedString("snoozeAllDisabled", tableName: filename, bundle: Bundle.main, value: "No urgent alarms are snoozed", comment: "no urgent alarms are snoozed text in snooze screen")
    }()
    
    static let snoozeAllSnoozed:String = {
        return NSLocalizedString("snoozeAllSnoozed", tableName: filename, bundle: Bundle.main, value: "All alarms are snoozed!", comment: "snooze all text in snooze screen")
    }()
    
    static let snoozeAllSnoozedUntil:String = {
        return NSLocalizedString("snoozeAllSnoozedUntil", tableName: filename, bundle: Bundle.main, value: "All alarms are snoozed until", comment: "snooze all until text in snooze screen")
    }()
    
    static let snoozeUrgentAlarms:String = {
        return NSLocalizedString("snoozeUrgentAlarms", tableName: filename, bundle: Bundle.main, value: "Some urgent alarms are snoozed", comment: "text to inform that some of the urgent alarms are snoozed")
    }()
    
    static let sensor:String = {
        return NSLocalizedString("sensor", tableName: filename, bundle: Bundle.main, value: "Sensor", comment: "Literally 'Sensor', used as name in the button in the home screen, but also in text in pop ups")
    }()
    
    static let calibrationButton:String = {
        return NSLocalizedString("calibrate", tableName: filename, bundle: Bundle.main, value: "Calibrate", comment: "Text in button on home screen")
    }()

    static let sensorManagementTitle:String = {
        return NSLocalizedString("sensorManagementTitle", tableName: filename, bundle: Bundle.main, value: "Sensor", comment: "navigation title for the sensor management screen")
    }()

    static let sensorManagementSummaryTitle:String = {
        return NSLocalizedString("sensorManagementSummaryTitle", tableName: filename, bundle: Bundle.main, value: "Sensor Session", comment: "section title for sensor information")
    }()

    static let sensorManagementNoiseTitle:String = {
        return NSLocalizedString("sensorManagementNoiseTitle", tableName: filename, bundle: Bundle.main, value: "Sensor Noise", comment: "section title for sensor signal noise information")
    }()

    static let sensorManagementNoiseShortTerm:String = {
        return NSLocalizedString("sensorManagementNoiseShortTerm", tableName: filename, bundle: Bundle.main, value: "Last 30 Minutes", comment: "title for the short-term sensor noise measurement")
    }()

    static let sensorManagementNoiseLongTerm:String = {
        return NSLocalizedString("sensorManagementNoiseLongTerm", tableName: filename, bundle: Bundle.main, value: "Last 4 Hours", comment: "title for the long-term sensor noise measurement")
    }()

    static let sensorManagementNoiseCollecting:String = {
        return NSLocalizedString("sensorManagementNoiseCollecting", tableName: filename, bundle: Bundle.main, value: "Collecting data", comment: "sensor noise state while there are not enough readings")
    }()

    static let sensorManagementNoiseLow:String = {
        return NSLocalizedString("sensorManagementNoiseLow", tableName: filename, bundle: Bundle.main, value: "Low", comment: "low sensor noise state")
    }()

    static let sensorManagementNoiseElevated:String = {
        return NSLocalizedString("sensorManagementNoiseElevated", tableName: filename, bundle: Bundle.main, value: "Elevated", comment: "elevated sensor noise state")
    }()

    static let sensorManagementNoiseVeryHigh:String = {
        return NSLocalizedString("sensorManagementNoiseVeryHigh", tableName: filename, bundle: Bundle.main, value: "Very High", comment: "very high sensor noise state")
    }()

    static let sensorManagementNoiseExtreme:String = {
        return NSLocalizedString("sensorManagementNoiseExtreme", tableName: filename, bundle: Bundle.main, value: "Extreme", comment: "extreme sensor noise state")
    }()

    static let sensorManagementNoiseFlatline:String = {
        return NSLocalizedString("sensorManagementNoiseFlatline", tableName: filename, bundle: Bundle.main, value: "The sensor has likely failed.", comment: "warning that repeated identical sensor readings probably indicate sensor failure")
    }()

    static let sensorNoiseHistoryTitle:String = {
        return NSLocalizedString("sensorNoiseHistoryTitle", tableName: filename, bundle: Bundle.main, value: "Noise History", comment: "navigation title for sensor noise history")
    }()

    static let sensorNoiseHistoryCurrentTitle:String = {
        return NSLocalizedString("sensorNoiseHistoryCurrentTitle", tableName: filename, bundle: Bundle.main, value: "Current Measurements", comment: "section title for current sensor noise measurements")
    }()

    static let sensorNoiseHistoryChartTitle:String = {
        return NSLocalizedString("sensorNoiseHistoryChartTitle", tableName: filename, bundle: Bundle.main, value: "Noise Over Time", comment: "title for the sensor noise history chart")
    }()

    static let sensorNoiseHistoryRangeTitle:String = {
        return NSLocalizedString("sensorNoiseHistoryRangeTitle", tableName: filename, bundle: Bundle.main, value: "Time Range", comment: "accessibility title for the sensor noise chart range picker")
    }()

    static let sensorNoiseHistoryDayRange:String = {
        return NSLocalizedString("sensorNoiseHistoryDayRange", tableName: filename, bundle: Bundle.main, value: "1d", comment: "one day sensor noise chart range")
    }()

    static let sensorNoiseHistoryThreeDayRange:String = {
        return NSLocalizedString("sensorNoiseHistoryThreeDayRange", tableName: filename, bundle: Bundle.main, value: "3d", comment: "three day sensor noise chart range")
    }()

    static let sensorNoiseHistoryWeekRange:String = {
        return NSLocalizedString("sensorNoiseHistoryWeekRange", tableName: filename, bundle: Bundle.main, value: "7d", comment: "one week sensor noise chart range")
    }()

    static let sensorNoiseHistoryAllRange:String = {
        return NSLocalizedString("sensorNoiseHistoryAllRange", tableName: filename, bundle: Bundle.main, value: "All", comment: "complete sensor session noise chart range")
    }()

    static let sensorNoiseHistoryShortCompact:String = {
        return NSLocalizedString("sensorNoiseHistoryShortCompact", tableName: filename, bundle: Bundle.main, value: "30 min", comment: "compact label for short-term sensor noise")
    }()

    static let sensorNoiseHistoryLongCompact:String = {
        return NSLocalizedString("sensorNoiseHistoryLongCompact", tableName: filename, bundle: Bundle.main, value: "4 h", comment: "compact label for long-term sensor noise")
    }()

    static let sensorNoiseHistoryPersistentCompact: String = {
        return NSLocalizedString(
            "sensorNoiseHistoryPersistentCompact",
            tableName: filename,
            bundle: Bundle.main,
            value: "12 h",
            comment: "compact label for the rolling twelve-hour sensor noise median"
        )
    }()

    static let sensorManagementNoisePersistent: String = {
        return NSLocalizedString(
            "sensorManagementNoisePersistent",
            tableName: filename,
            bundle: Bundle.main,
            value: "Last 12 Hours",
            comment: "sensor noise history row title for the rolling twelve-hour median"
        )
    }()

    static let sensorNoiseHistoryLoading:String = {
        return NSLocalizedString("sensorNoiseHistoryLoading", tableName: filename, bundle: Bundle.main, value: "Building sensor history", comment: "message while historic sensor noise is calculated")
    }()

    static let sensorNoiseHistoryNoDataTitle:String = {
        return NSLocalizedString("sensorNoiseHistoryNoDataTitle", tableName: filename, bundle: Bundle.main, value: "Not enough noise data yet", comment: "title when the sensor noise chart has no measurements")
    }()

    static let sensorNoiseHistoryNoDataMessage:String = {
        return NSLocalizedString("sensorNoiseHistoryNoDataMessage", tableName: filename, bundle: Bundle.main, value: "The chart will appear after enough sensor readings have been collected.", comment: "explanation when the sensor noise chart has no measurements")
    }()

    static let sensorNoiseHistoryFooter:String = {
        return NSLocalizedString(
            "sensorNoiseHistoryFooter",
            tableName: filename,
            bundle: Bundle.main,
            value: "The chart shows 30-minute jitter, the rolling 4-hour value and the 12-hour median "
                + "used for persistent-noise warnings. Lower values are smoother. It does not measure glucose accuracy.",
            comment: "explanation below the sensor noise history chart"
        )
    }()

    static let sensorNoiseHistoryChartAccessibility:String = {
        return NSLocalizedString("sensorNoiseHistoryChartAccessibility", tableName: filename, bundle: Bundle.main, value: "Sensor noise history chart", comment: "accessibility label for the sensor noise history chart")
    }()

    static let sensorNoiseWarningExtremeTitle:String = {
        return NSLocalizedString("sensorNoiseWarningExtremeTitle", tableName: filename, bundle: Bundle.main, value: "Extreme Sensor Noise", comment: "home screen warning title for extreme short-term sensor noise")
    }()

    static let sensorNoiseWarningPersistentTitle:String = {
        return NSLocalizedString("sensorNoiseWarningPersistentTitle", tableName: filename, bundle: Bundle.main, value: "Persistent Sensor Noise", comment: "home screen warning title for high long-term sensor noise")
    }()

    static let sensorNoiseWarningFlatlineTitle:String = {
        return NSLocalizedString("sensorNoiseWarningFlatlineTitle", tableName: filename, bundle: Bundle.main, value: "Sensor Signal Is Flat", comment: "home screen warning title for repeated identical sensor values")
    }()

    static let sensorHealthPersistentNoiseTitle: String = {
        return NSLocalizedString(
            "sensorHealthPersistentNoiseTitle",
            tableName: filename,
            bundle: Bundle.main,
            value: "Very High Sensor Noise",
            comment: "sensor health banner title after twelve hours of sustained very high noise"
        )
    }()

    static let sensorHealthPersistentNoiseGuidance: String = {
        return NSLocalizedString(
            "sensorHealthPersistentNoiseGuidance",
            tableName: filename,
            bundle: Bundle.main,
            value: "Very high noise for 12 hours. Consider replacing the sensor if it continues.",
            comment: "compact sensor health guidance for sustained calculated sensor noise"
        )
    }()

    static let sensorHealthFlatlineTitle: String = {
        return NSLocalizedString(
            "sensorHealthFlatlineTitle",
            tableName: filename,
            bundle: Bundle.main,
            value: "Sensor Signal Is Flat",
            comment: "sensor health banner title for repeated identical sensor values"
        )
    }()

    static let sensorHealthFlatlineGuidance: String = {
        return NSLocalizedString(
            "sensorHealthFlatlineGuidance",
            tableName: filename,
            bundle: Bundle.main,
            value: "No change for 30 min. Sensor may have failed or expired.",
            comment: "compact sensor health guidance for suspected flatline readings"
        )
    }()

    static let sensorHealthTemporaryIssueTitle: String = {
        return NSLocalizedString(
            "sensorHealthTemporaryIssueTitle",
            tableName: filename,
            bundle: Bundle.main,
            value: "Temporary Sensor Issue",
            comment: "sensor health banner title for a transmitter temporary issue lasting three hours"
        )
    }()

    static let sensorHealthTemporaryIssueGuidance: String = {
        return NSLocalizedString(
            "sensorHealthTemporaryIssueGuidance",
            tableName: filename,
            bundle: Bundle.main,
            value: "Temporary sensor issue for 3 hours. Check with a meter and follow manufacturer guidance.",
            comment: "compact sensor health guidance for a temporary transmitter status"
        )
    }()

    static let sensorHealthSensorFailedTitle: String = {
        return NSLocalizedString(
            "sensorHealthSensorFailedTitle",
            tableName: filename,
            bundle: Bundle.main,
            value: "Sensor Failed",
            comment: "sensor health banner title for a transmitter-confirmed sensor failure"
        )
    }()

    static let sensorHealthSensorFailedGuidance: String = {
        return NSLocalizedString(
            "sensorHealthSensorFailedGuidance",
            tableName: filename,
            bundle: Bundle.main,
            value: "Sensor failure reported. Replace the sensor.",
            comment: "compact sensor health guidance for a transmitter-confirmed sensor failure"
        )
    }()

    static let sensorHealthTransmitterFailedTitle: String = {
        return NSLocalizedString(
            "sensorHealthTransmitterFailedTitle",
            tableName: filename,
            bundle: Bundle.main,
            value: "Transmitter Failure",
            comment: "sensor health banner title for a terminal transmitter failure"
        )
    }()

    static let sensorHealthTransmitterFailedGuidance: String = {
        return NSLocalizedString(
            "sensorHealthTransmitterFailedGuidance",
            tableName: filename,
            bundle: Bundle.main,
            value: "Transmitter failure reported. Check or replace it.",
            comment: "compact sensor health guidance for a terminal transmitter failure"
        )
    }()

    static let sensorHealthTestPersistentNoise: String = {
        return NSLocalizedString(
            "sensorHealthTestPersistentNoise",
            tableName: filename,
            bundle: Bundle.main,
            value: "Test Persistent Noise in 5 Seconds",
            comment: "hidden Home context-menu action that queues a persistent sensor noise test warning"
        )
    }()

    static let sensorHealthTestFlatline: String = {
        return NSLocalizedString(
            "sensorHealthTestFlatline",
            tableName: filename,
            bundle: Bundle.main,
            value: "Test Flat Signal in 5 Seconds",
            comment: "hidden Home context-menu action that queues a flat sensor signal test warning"
        )
    }()

    static let sensorHealthTestTemporaryIssue: String = {
        return NSLocalizedString(
            "sensorHealthTestTemporaryIssue",
            tableName: filename,
            bundle: Bundle.main,
            value: "Test Temporary Issue in 5 Seconds",
            comment: "hidden Home context-menu action that queues a temporary sensor issue warning"
        )
    }()

    static let sensorHealthTestSensorFailure: String = {
        return NSLocalizedString(
            "sensorHealthTestSensorFailure",
            tableName: filename,
            bundle: Bundle.main,
            value: "Test Sensor Failure in 5 Seconds",
            comment: "hidden Home context-menu action that queues a sensor failure alarm"
        )
    }()

    static let sensorHealthTestTransmitterFailure: String = {
        return NSLocalizedString(
            "sensorHealthTestTransmitterFailure",
            tableName: filename,
            bundle: Bundle.main,
            value: "Test Transmitter Failure in 5 Seconds",
            comment: "hidden Home context-menu action that queues a transmitter failure alarm"
        )
    }()

    static let sensorManagementActionsTitle:String = {
        return NSLocalizedString("sensorManagementActionsTitle", tableName: filename, bundle: Bundle.main, value: "Sensor Actions", comment: "section title for sensor management actions")
    }()

    static let sensorManagementCalibrationTitle:String = {
        return NSLocalizedString("sensorManagementCalibrationTitle", tableName: filename, bundle: Bundle.main, value: "Calibration", comment: "section title for sensor calibration information")
    }()

    static let sensorManagementHistoryTitle:String = {
        return NSLocalizedString("sensorManagementHistoryTitle", tableName: filename, bundle: Bundle.main, value: "Calibration History", comment: "section title for calibration history")
    }()

    static let sensorManagementNotAvailableInFollower:String = {
        return NSLocalizedString("sensorManagementNotAvailableInFollower", tableName: filename, bundle: Bundle.main, value: "Sensor management is unavailable in follower mode.", comment: "message shown when sensor management is not available in follower mode")
    }()

    static let sensorManagementAutomaticSessionNote:String = {
        return NSLocalizedString("sensorManagementAutomaticSessionNote", tableName: filename, bundle: Bundle.main, value: "This sensor manages its session automatically, so manual start and stop are unavailable.", comment: "message shown when a sensor manages its own session")
    }()

    static let sensorManagementNoTransmitterNote:String = {
        return NSLocalizedString("sensorManagementNoTransmitterNote", tableName: filename, bundle: Bundle.main, value: "Connect a CGM transmitter to manage the sensor session.", comment: "message shown when no transmitter is available for sensor management")
    }()

    static let sensorManagementCalibrationUnavailable:String = {
        return NSLocalizedString("sensorManagementCalibrationUnavailable", tableName: filename, bundle: Bundle.main, value: "Calibration is temporarily unavailable.", comment: "generic error shown when calibration cannot be performed")
    }()

    static let sensorManagementStatusActive:String = {
        return NSLocalizedString("sensorManagementStatusActive", tableName: filename, bundle: Bundle.main, value: "Sensor Active", comment: "sensor management status label")
    }()

    static let sensorManagementStatusWarmingUp:String = {
        return NSLocalizedString("sensorManagementStatusWarmingUp", tableName: filename, bundle: Bundle.main, value: "Warming Up", comment: "sensor management status label")
    }()

    static let sensorManagementWaitingForSensorStart:String = {
        return NSLocalizedString("sensorManagementWaitingForSensorStart", tableName: filename, bundle: Bundle.main, value: "Waiting for Sensor Start", comment: "sensor management status shown while an automatic G7-family sensor session has not started yet")
    }()

    static let sensorManagementStatusExpired:String = {
        return NSLocalizedString("sensorManagementStatusExpired", tableName: filename, bundle: Bundle.main, value: "Expired", comment: "sensor management status label")
    }()

    static let sensorManagementTransmitterExpiredTitle = NSLocalizedString("sensorManagementTransmitterExpiredTitle", tableName: filename, bundle: .main, value: "Transmitter Expired", comment: "alert title when a Dexcom G6 transmitter has expired")
    static let sensorManagementTransmitterExpiredMessage = NSLocalizedString("sensorManagementTransmitterExpiredMessage", tableName: filename, bundle: .main, value: "This transmitter has expired. A new sensor session cannot be started.", comment: "alert message when a Dexcom G6 transmitter has expired")
    static let sensorManagementAnubisRestartSuggestion = NSLocalizedString("sensorManagementAnubisRestartSuggestion", tableName: filename, bundle: .main, value: "Restart the Anubis transmitter before trying to start a new sensor session.", comment: "suggestion shown when an Anubis transmitter has expired")

    static let sensorManagementStatusNotStarted:String = {
        return NSLocalizedString("sensorManagementStatusNotStarted", tableName: filename, bundle: Bundle.main, value: "Not Started", comment: "sensor management status label")
    }()

    static let sensorManagementNoSensor:String = {
        return NSLocalizedString("sensorManagementNoSensor", tableName: filename, bundle: Bundle.main, value: "No Sensor", comment: "banner title when no sensor session is active")
    }()

    static let sensorManagementCGMType: String = {
        return NSLocalizedString("sensorManagementCGMType", tableName: filename, bundle: Bundle.main, value: "CGM Type", comment: "sensor management row title for CGM type")
    }()

    static let sensorManagementElapsed:String = {
        return NSLocalizedString("sensorManagementElapsed", tableName: filename, bundle: Bundle.main, value: "Elapsed", comment: "sensor management row title")
    }()

    static let sensorManagementRemaining:String = {
        return NSLocalizedString("sensorManagementRemaining", tableName: filename, bundle: Bundle.main, value: "Remaining", comment: "sensor management row title")
    }()

    static let sensorManagementSessionLifetime: String = {
        return NSLocalizedString("sensorManagementSessionLifetime", tableName: filename, bundle: Bundle.main, value: "Elapsed / Remaining", comment: "sensor management row title for compact elapsed and remaining lifetime")
    }()

    static let sensorManagementSessionDetails: String = {
        return NSLocalizedString("sensorManagementSessionDetails", tableName: filename, bundle: Bundle.main, value: "Session Details", comment: "sensor management button and alert title for full sensor session dates")
    }()

    static let sensorManagementStarted: String = {
        return NSLocalizedString("sensorManagementStarted", tableName: filename, bundle: Bundle.main, value: "Started", comment: "sensor management session details label for sensor start date")
    }()

    static let sensorManagementEnds: String = {
        return NSLocalizedString("sensorManagementEnds", tableName: filename, bundle: Bundle.main, value: "Ends", comment: "sensor management session details label for sensor end date")
    }()

    static let sensorManagementCalibrationOpenTitle: String = {
        return NSLocalizedString("sensorManagementCalibrationOpenTitle", tableName: filename, bundle: Bundle.main, value: "Calibration Details", comment: "sensor management row title that opens calibration details")
    }()

    static let sensorManagementLastCalibration: String = {
        return NSLocalizedString("sensorManagementLastCalibration", tableName: filename, bundle: Bundle.main, value: "Last", comment: "sensor management row title for the latest calibration date")
    }()

    static let sensorManagementExpiryFooterFormat:String = {
        return NSLocalizedString("sensorManagementExpiryFooterFormat", tableName: filename, bundle: Bundle.main, value: "Sensor expires on %@", comment: "footer text shown in sensor session when an expiry date is known")
    }()

    static let sensorManagementCurrentCalibrationTitle:String = {
        return NSLocalizedString("sensorManagementCurrentCalibrationTitle", tableName: filename, bundle: Bundle.main, value: "Current Calibration", comment: "title for the current calibration subsection")
    }()

    static let sensorManagementHistoricCalibration:String = {
        return NSLocalizedString("sensorManagementHistoricCalibration", tableName: filename, bundle: Bundle.main, value: "Historic", comment: "label for a historic or unused calibration")
    }()

    static let sensorManagementCalibrationNeedsReadings:String = {
        return NSLocalizedString("sensorManagementCalibrationNeedsReadings", tableName: filename, bundle: Bundle.main, value: "Calibration needs at least two readings from the sensor. Wait for the next reading and try again.", comment: "error shown when a calibration is submitted but the sensor has too few readings for the calibration to be created")
    }()

    static let sensorManagementCalibrationDeleteUnavailable:String = {
        return NSLocalizedString("sensorManagementCalibrationDeleteUnavailable", tableName: filename, bundle: Bundle.main, value: "This sensor handles calibration itself, so calibrations cannot be deleted here.", comment: "error shown when the user tries to delete calibrations of a sensor that calibrates in its own transmitter")
    }()

    static let sensorManagementDeleteCalibration:String = {
        return NSLocalizedString("sensorManagementDeleteCalibration", tableName: filename, bundle: Bundle.main, value: "Delete Calibration", comment: "swipe button and confirmation title to delete one calibration")
    }()

    static let sensorManagementDeleteAllCalibrations:String = {
        return NSLocalizedString("sensorManagementDeleteAllCalibrations", tableName: filename, bundle: Bundle.main, value: "Delete All Calibrations", comment: "button and confirmation to delete every calibration in the calibration history")
    }()

    static let sensorManagementDeleteCalibrationMessage:String = {
        return NSLocalizedString("sensorManagementDeleteCalibrationMessage", tableName: filename, bundle: Bundle.main, value: "Readings recorded since this calibration are recalculated without it.", comment: "confirmation message when deleting one calibration")
    }()

    static let sensorManagementDeleteAllCalibrationsMessage:String = {
        return NSLocalizedString("sensorManagementDeleteAllCalibrationsMessage", tableName: filename, bundle: Bundle.main, value: "Readings recorded since the first calibration are recalculated without any calibration.", comment: "confirmation message when deleting all calibrations")
    }()

    static let sensorManagementDeleteCalibrationsFooter:String = {
        return NSLocalizedString("sensorManagementDeleteCalibrationsFooter", tableName: filename, bundle: Bundle.main, value: "Swipe a calibration to delete it. Readings recorded after it are recalculated without it.", comment: "footer under the calibration history explaining how to delete a calibration")
    }()

    static let pumpBattery: String = {
        return NSLocalizedString("pumpBattery", tableName: filename, bundle: Bundle.main, value: "Battery", comment: "pump status view, insulin pump battery level label")
    }()

    static let pumpReservoir: String = {
        return NSLocalizedString("pumpReservoir", tableName: filename, bundle: Bundle.main, value: "Reservoir", comment: "pump status view, insulin pump reservoir amount label")
    }()

    static let sensorManagementCalibrationSafetyFooter:String = {
        return NSLocalizedString("sensorManagementCalibrationSafetyFooter", tableName: filename, bundle: Bundle.main, value: "Only calibrate if you understand how to do it safely.", comment: "safety text shown in the calibration entry screen")
    }()

    static let sensorManagementCalibrationValue: String = {
        return NSLocalizedString("sensorManagementCalibrationValue", tableName: filename, bundle: Bundle.main, value: "Calibration Value", comment: "calibration readiness row title for the entered fingerstick value")
    }()

    static let sensorManagementCalibrationInProgress: String = {
        NSLocalizedString("sensorManagementCalibrationInProgress", tableName: filename, bundle: Bundle.main, value: "Calibration In Progress...", comment: "disabled calibration button while the transmitter is processing a previous calibration")
    }()

    static let sensorManagementCalibrationQueued: String = {
        NSLocalizedString("sensorManagementCalibrationQueued", tableName: filename, bundle: Bundle.main, value: "Queued", comment: "G7 calibration is waiting to be sent")
    }()

    static let sensorManagementCalibrationSent: String = {
        NSLocalizedString("sensorManagementCalibrationSent", tableName: filename, bundle: Bundle.main, value: "Sent, awaiting response", comment: "G7 calibration command was written and is waiting for its response")
    }()

    static let sensorManagementCalibrationSentShort: String = {
        NSLocalizedString("sensorManagementCalibrationSentShort", tableName: filename, bundle: Bundle.main, value: "Sent", comment: "short G7 calibration status after the command was sent")
    }()

    static let sensorManagementCalibrationProcessing: String = {
        NSLocalizedString("sensorManagementCalibrationProcessing", tableName: filename, bundle: Bundle.main, value: "Processing", comment: "G7 transmitter is processing a calibration")
    }()

    static let sensorManagementCalibrationCompletedHigh: String = {
        NSLocalizedString("sensorManagementCalibrationCompletedHigh", tableName: filename, bundle: Bundle.main, value: "Completed, high confidence", comment: "G7 transmitter completed calibration with high confidence")
    }()

    static let sensorManagementCalibrationCompletedLow: String = {
        NSLocalizedString("sensorManagementCalibrationCompletedLow", tableName: filename, bundle: Bundle.main, value: "Completed, low confidence", comment: "G7 transmitter completed calibration with low confidence")
    }()

    static let sensorManagementCalibrationCompletedShort: String = {
        NSLocalizedString("sensorManagementCalibrationCompletedShort", tableName: filename, bundle: Bundle.main, value: "Completed", comment: "short G7 completed calibration status")
    }()

    static let sensorManagementCalibrationRejectedFormat: String = {
        NSLocalizedString("sensorManagementCalibrationRejectedFormat", tableName: filename, bundle: Bundle.main, value: "Rejected: %@", comment: "G7 transmitter calibration rejection with a readable reason")
    }()

    static let sensorManagementCalibrationRejectedShort: String = {
        NSLocalizedString("sensorManagementCalibrationRejectedShort", tableName: filename, bundle: Bundle.main, value: "Rejected", comment: "short G7 rejected calibration status")
    }()

    static let sensorManagementCalibrationErrorShort: String = {
        NSLocalizedString("sensorManagementCalibrationErrorShort", tableName: filename, bundle: Bundle.main, value: "Error", comment: "short G7 calibration error status")
    }()

    static let sensorManagementCalibrationNotPermitted: String = {
        NSLocalizedString("sensorManagementCalibrationNotPermitted", tableName: filename, bundle: Bundle.main, value: "Calibration not permitted", comment: "G7 transmitter does not currently permit calibration")
    }()

    static let sensorManagementCalibrationNotPermittedNote: String = {
        NSLocalizedString("sensorManagementCalibrationNotPermittedNote", tableName: filename, bundle: Bundle.main, value: "The transmitter does not currently permit calibration.", comment: "footer shown when G7 transmitter reports calibration is unavailable")
    }()

    static let sensorManagementCalibrationRejectedRange: String = {
        NSLocalizedString("sensorManagementCalibrationRejectedRange", tableName: filename, bundle: Bundle.main, value: "Value outside range", comment: "G7 calibration rejection reason")
    }()

    static let sensorManagementCalibrationRejectedTime: String = {
        NSLocalizedString("sensorManagementCalibrationRejectedTime", tableName: filename, bundle: Bundle.main, value: "Invalid calibration time", comment: "G7 calibration rejection reason")
    }()

    static let sensorManagementCalibrationRejectedDuplicate: String = {
        NSLocalizedString("sensorManagementCalibrationRejectedDuplicate", tableName: filename, bundle: Bundle.main, value: "Already entered", comment: "G7 calibration rejection reason")
    }()

    static let sensorManagementCalibrationRejectedBounds: String = {
        NSLocalizedString("sensorManagementCalibrationRejectedBounds", tableName: filename, bundle: Bundle.main, value: "Bounds check failed", comment: "G7 calibration rejection reason")
    }()

    static let sensorManagementCalibrationRejectedUnknown: String = {
        NSLocalizedString("sensorManagementCalibrationRejectedUnknown", tableName: filename, bundle: Bundle.main, value: "Unknown reason", comment: "G7 calibration rejection reason")
    }()

    static let sensorManagementCalibrationStableTrend: String = {
        return NSLocalizedString("sensorManagementCalibrationStableTrend", tableName: filename, bundle: Bundle.main, value: "Stable trend", comment: "calibration readiness row checking whether glucose has been stable")
    }()

    static let sensorManagementCalibrationSlightlyLow: String = {
        return NSLocalizedString("sensorManagementCalibrationSlightlyLow", tableName: filename, bundle: Bundle.main, value: "Slightly Low", comment: "calibration readiness detail when glucose is slightly below the preferred calibration range")
    }()

    static let sensorManagementCalibrationSlightlyHigh: String = {
        return NSLocalizedString("sensorManagementCalibrationSlightlyHigh", tableName: filename, bundle: Bundle.main, value: "Slightly High", comment: "calibration readiness detail when glucose is slightly above the preferred calibration range")
    }()

    static let sensorManagementCalibrationNoReading: String = {
        return NSLocalizedString("sensorManagementCalibrationNoReading", tableName: filename, bundle: Bundle.main, value: "No Reading", comment: "calibration readiness detail when no current glucose reading is available")
    }()

    static let sensorManagementCalibrationGood: String = {
        return NSLocalizedString("sensorManagementCalibrationGood", tableName: filename, bundle: Bundle.main, value: "Good", comment: "calibration readiness detail when the glucose level is suitable")
    }()

    static let sensorManagementCalibrationNoTrend: String = {
        return NSLocalizedString("sensorManagementCalibrationNoTrend", tableName: filename, bundle: Bundle.main, value: "No Trend", comment: "calibration readiness detail when no glucose trend is available")
    }()

    static let sensorManagementCalibrationStale: String = {
        return NSLocalizedString("sensorManagementCalibrationStale", tableName: filename, bundle: Bundle.main, value: "Stale", comment: "calibration readiness detail when the latest glucose reading is too old")
    }()

    static let sensorManagementCalibrationStable: String = {
        return NSLocalizedString("sensorManagementCalibrationStable", tableName: filename, bundle: Bundle.main, value: "Stable", comment: "calibration readiness detail when glucose has been stable")
    }()

    static let sensorManagementCalibrationFallingFast: String = {
        return NSLocalizedString("sensorManagementCalibrationFallingFast", tableName: filename, bundle: Bundle.main, value: "Falling Fast", comment: "calibration readiness detail when glucose is falling quickly")
    }()

    static let sensorManagementCalibrationFalling: String = {
        return NSLocalizedString("sensorManagementCalibrationFalling", tableName: filename, bundle: Bundle.main, value: "Falling", comment: "calibration readiness detail when glucose is falling")
    }()

    static let sensorManagementCalibrationRisingFast: String = {
        return NSLocalizedString("sensorManagementCalibrationRisingFast", tableName: filename, bundle: Bundle.main, value: "Rising Fast", comment: "calibration readiness detail when glucose is rising quickly")
    }()

    static let sensorManagementCalibrationRising: String = {
        return NSLocalizedString("sensorManagementCalibrationRising", tableName: filename, bundle: Bundle.main, value: "Rising", comment: "calibration readiness detail when glucose is rising")
    }()

    static let sensorManagementCalibrationFlatline: String = {
        return NSLocalizedString("sensorManagementCalibrationFlatline", tableName: filename, bundle: Bundle.main, value: "Flatline", comment: "calibration readiness detail when identical sensor readings suggest a flatline")
    }()

    static let sensorManagementCalibrationBG: String = {
        return NSLocalizedString("sensorManagementCalibrationBG", tableName: filename, bundle: Bundle.main, value: "BG", comment: "calibration history row title for the calibrated blood glucose value")
    }()

    static let sensorManagementCalibrationRaw: String = {
        return NSLocalizedString("sensorManagementCalibrationRaw", tableName: filename, bundle: Bundle.main, value: "Raw", comment: "calibration history row title for the raw sensor value")
    }()

    static let sensorManagementCalibrationSlope: String = {
        return NSLocalizedString("sensorManagementCalibrationSlope", tableName: filename, bundle: Bundle.main, value: "Slope", comment: "calibration history row title for the calibration slope")
    }()

    static let sensorManagementCalibrationIntercept: String = {
        return NSLocalizedString("sensorManagementCalibrationIntercept", tableName: filename, bundle: Bundle.main, value: "Intercept", comment: "calibration history row title for the calibration intercept")
    }()

    static let sensorManagementCalibrationReadinessBad: String = {
        return NSLocalizedString("sensorManagementCalibrationReadinessBad", tableName: filename, bundle: Bundle.main, value: "Calibration is unlikely to be accurate at this time. Please wait.", comment: "calibration readiness footer when conditions are unsuitable")
    }()

    static let sensorManagementCalibrationReadinessCaution: String = {
        return NSLocalizedString("sensorManagementCalibrationReadinessCaution", tableName: filename, bundle: Bundle.main, value: "Calibration may be less reliable. Waiting may be better.", comment: "calibration readiness footer when conditions are not ideal")
    }()

    static let sensorManagementCalibrationReadinessGood: String = {
        return NSLocalizedString("sensorManagementCalibrationReadinessGood", tableName: filename, bundle: Bundle.main, value: "Now is a good time to calibrate.", comment: "calibration readiness footer when conditions are suitable")
    }()

    static let sensorManagementCalibrationHelp:String = {
        return NSLocalizedString("sensorManagementCalibrationHelp", tableName: filename, bundle: Bundle.main, value: "Calibration Help", comment: "button title to open the calibration help documentation")
    }()

    static let sensorManagementLargeCalibrationDifferenceWarningFormat:String = {
        return NSLocalizedString(
            "sensorManagementLargeCalibrationDifferenceWarningFormat",
            tableName: filename,
            bundle: Bundle.main,
            value: "It is possible that this calibration will not work. Try to limit each calibration change to maximum %@ at a time.",
            comment: "warning shown when the entered calibration differs too much from the current glucose value. Placeholder is a localized glucose amount with unit"
        )
    }()
    
    static let lockButton:String = {
        return NSLocalizedString("lock", tableName: filename, bundle: Bundle.main, value: "Lock", comment: "Text in button on home screen")
    }()
    
    static let unlockButton:String = {
        return NSLocalizedString("unlock", tableName: filename, bundle: Bundle.main, value: "Unlock", comment: "Text in button on home screen")
    }()
    
    static let screenLockTitle:String = {
        return NSLocalizedString("screenlocktitle", tableName: filename, bundle: Bundle.main, value: "Screen Lock Enabled", comment: "Screen Lock Title")
    }()
    
    static let screenLockInfo:String = {
        return NSLocalizedString("screenlockinfo", tableName: filename, bundle: Bundle.main, value: "This will keep the screen awake until you move to another app or click Unlock.\r\n\nIt is recommended that you keep the phone plugged into a charger to prevent battery drain.", comment: "Info message to explain screen lock function")
    }()
    
    static let statusActionTitle:String = {
        return NSLocalizedString("statusactiontitle", tableName: filename, bundle: Bundle.main, value: "Status", comment: "when user clicks transmitterButton, this is the first action, to show the status")
    }()
    
    static let scanBluetoothDeviceActionTitle:String = {
        return NSLocalizedString("scanbluetoothdeviceactiontitle", tableName: filename, bundle: Bundle.main, value: "Scan for Transmitter", comment: "when user clicks transmitterButton, this is the action to start scanning")
    }()
    
    static let forgetBluetoothDeviceActionTitle:String = {
        return NSLocalizedString("forgetbluetoothdeviceactiontitle", tableName: filename, bundle: Bundle.main, value: "Forget Transmitter", comment: "when user clicks transmitterButton, this is the action to forget the device, so that user can scan for a new device, in case user switches device")
    }()
    
    static let startSensorActionTitle:String = {
        return NSLocalizedString("startsensor", tableName: filename, bundle: Bundle.main, value: "Start Sensor", comment: "when user clicks transmitterButton, this is the action to start the sensor")
    }()
    
    static let stopSensorActionTitle:String = {
        return NSLocalizedString("stopsensor", tableName: filename, bundle: Bundle.main, value: "Stop Sensor", comment: "when user clicks transmitterButton, this is the action to stop the sensor")
    }()
    
    static let startSensorTimeInfo:String = {
        return NSLocalizedString("startsensortimeinfo", tableName: filename, bundle: Bundle.main, value: "In the next dialogs, you will need to set the date and time the sensor was inserted. It is important that you set the date and time as accurately as possible.", comment: "when user manually starts sensor, this is the message that explains that time should be correct")
    }()
    
    static let scanBluetoothDeviceOngoing:String = {
        return NSLocalizedString("scanbluetoothdeviceongoing", tableName: filename, bundle: Bundle.main, value: "Scanning for Transmitter...", comment: "when user manually starts scanning, this is the message that scanning is ongoing")
    }()
    
    static let bluetoothIsNotOn:String = {
        return NSLocalizedString("bluetoothisnoton", tableName: filename, bundle: Bundle.main, value: "Bluetooth is not on. Switch on bluetooth first and then try again.", comment: "when user starts scanning but bluetooth is not on")
    }()
    
    static let bluetoothIsNotAuthorized: String = {
        return String(format: NSLocalizedString("bluetoothIsNotAuthorized", tableName: filename, bundle: Bundle.main, value: "You did not give bluetooth permission for %@. Go to the settings, find the %@ app, and enable Bluetooth.", comment: "when user starts scanning for bluetooth device, but bluetooth is not authorized"), ConstantsHomeView.applicationName, ConstantsHomeView.applicationName)
    }()
    
    static let startScanningInfo: String = {
        return String(format: NSLocalizedString("startScanningInfo", tableName: filename, bundle: Bundle.main, value: "Scanning Started.\n\nKeep %@ open in the foreground until a connection is made.\n\n(There's no need to turn off Auto-Lock. Just don't press the home button and don't lock your iPhone)", comment: "After clicking scan button, this message will appear"), ConstantsHomeView.applicationName)
    }()
   
    static let sensorStart:String = {
        return NSLocalizedString("sensorstart", tableName: filename, bundle: Bundle.main, value: "Sensor Started", comment: "status info : literally 'Sensor Start'")
    }()
    
    static let sensorDuration:String = {
        return NSLocalizedString("sensorDuration", tableName: filename, bundle: Bundle.main, value: "Sensor Duration", comment: "status info : literally 'Sensor Duration'")
    }()

    static let sensorEnd:String = {
        return NSLocalizedString("sensorend", tableName: filename, bundle: Bundle.main, value: "Sensor End", comment: "status info : literally 'Sensor End'")
    }()
    
    static let sensorRemaining:String = {
        return NSLocalizedString("sensorRemaining", tableName: filename, bundle: Bundle.main, value: "Sensor Remaining", comment: "status info : literally 'Sensor Remaining'")
    }()
    
    static let notStarted:String = {
        return NSLocalizedString("notstarted", tableName: filename, bundle: Bundle.main, value: "Not Started", comment: "status info : literally 'not started', used if sensor is not started")
    }()
    
    static let notKnown:String = {
        return NSLocalizedString("notknown", tableName: filename, bundle: Bundle.main, value: "Not Known", comment: "status info : literally 'not known', used if transmitter name is not known")
    }()

    static let lastConnection:String = {
        return NSLocalizedString("lastconnection", tableName: filename, bundle: Bundle.main, value: "Last Connection", comment: "status info : literally 'Last connection', shows when the last connection to a transmitter occured")
    }()
    
    static let sensorOutOfReach: String = {
        return NSLocalizedString("sensorOutOfReach", tableName: filename, bundle: Bundle.main, value: "no signal", comment: "Home, after the reading age when the sensor has not been heard for a while")
    }()

    static let bluetoothIsOff: String = {
        return NSLocalizedString("bluetoothIsOff", tableName: filename, bundle: Bundle.main, value: "Bluetooth is off", comment: "Home, shown instead of the reading age when the phone's Bluetooth is switched off and the CGM cannot be heard")
    }()

    static let bluetoothOffNotificationTitle: String = {
        return NSLocalizedString("bluetoothOffNotificationTitle", tableName: filename, bundle: Bundle.main, value: "Bluetooth is off", comment: "Title of the notification sent when the phone's Bluetooth is switched off while a CGM is the data source")
    }()

    static let bluetoothOffNotificationBody: String = {
        return NSLocalizedString("bluetoothOffNotificationBody", tableName: filename, bundle: Bundle.main, value: "Glucose readings are not coming in. Turn Bluetooth back on so the sensor can reconnect.", comment: "Body of the notification sent when the phone's Bluetooth is switched off while a CGM is the data source")
    }()

    static let ago:String = {
        return NSLocalizedString("ago", tableName: filename, bundle: Bundle.main, value: "ago", comment: "for home view, where it say how old the reading is, 'x minutes ago', literaly translation of 'ago'")
    }()
    
    static let remaining: String = {
        return NSLocalizedString("remaining", tableName: filename, bundle: Bundle.main, value: "remaining", comment: "for home view, where it say how old much time is left, literaly translation of 'remaining'")
    }()

    // make sure any translations are short enough to display nicely in the Home view
    static func sensorLifetimeRemaining(_ duration: String) -> String {
        return String(format: NSLocalizedString("sensorLifetimeRemainingFormat", tableName: filename, bundle: Bundle.main, value: "%@ remaining", comment: "for home view, where it says how much sensor lifetime is left, %@ will be replaced by the remaining days and hours"), duration)
    }

    static let licenseInfo:String = {
        return String(format: NSLocalizedString("licenseinfo", tableName: filename, bundle: Bundle.main, value: "This program is free software distributed under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or any later version.\r\n\nThis program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY.\r\n\nSee http://www.gnu.org/licenses/gpl.txt for more details.\r\n\r\nInfo: ", comment: "for home view, license info"), ConstantsHomeView.applicationName, ConstantsHomeView.applicationName)
    }()

    static let info:String = {
        return NSLocalizedString("info", tableName: filename, bundle: Bundle.main, value: "Please Read", comment: "for home view, title of pop up that gives info about how to select the transmitter. Simply the word Info")
    }()
    
    static let transmitterInfo:String = {
        return NSLocalizedString("transmitterinfo", tableName: filename, bundle: Bundle.main, value: "First go to the Bluetooth screen where you can add and scan for your transmitter.\r\n\nThen come back to the Home screen and start your sensor.", comment: "for home view, Info how to start : set transmitter and id, then go back to home screen, start scanning")
    }()
    
    static let startSensorBeforeCalibration:String = {
        return NSLocalizedString("startsensorbeforecalibration", tableName: filename, bundle: Bundle.main, value: "You cannot calibrate unless you have started a sensor.", comment: "for home view, user clicks calibrate but there's no sensor started yet")
    }()
    
    static let theresNoCGMTransmitterActive:String = {
        return NSLocalizedString("theresNoCGMTransmitterActive", tableName: filename, bundle: Bundle.main, value: "You cannot calibrate unless you have a transmitter connected.", comment: "When user has no CGM transmitter created with 'Always connect', and tries to calibrate, then this message is shown")
    }()
    
    static let thereMustBeAreadingBeforeCalibration:String = {
        return NSLocalizedString("theremustbeareadingbeforecalibration", tableName: filename, bundle: Bundle.main, value: "There must be at least two readings before you can calibrate. You will be requested to calibrate as soon as there is another reading.", comment: "for home view, user clicks calibrate but there's no reading yet")
    }()
    
    static let sensorNotDetected:String = {
        return NSLocalizedString("sensornotdetected", tableName: filename, bundle: Bundle.main, value: "The sensor was not detected. Check if the Transmitter is correctly placed on the sensor.", comment: "for home view, miaomiao doesn't detect a sensor")
    }()
    
    static let transmitterNotPaired:String = {
        return NSLocalizedString("transmitternotpaired", tableName: filename, bundle: Bundle.main, value: "The Transmitter is not paired with this iPhone. Open the application.", comment: "If transmitter needs pairing, user needs to click the notification")
    }()
    
    static let transmitterPairingTooLate:String = {
        return NSLocalizedString("transmitterpairingtoolate", tableName: filename, bundle: Bundle.main, value: "Too late! The Transmitter has already been disconnected. You should get a new pairing request in a few minutes.", comment: "If transmitter needs pairing, a notification was fired, user clicked it more than 60 seconds later, which is too late")
    }()

    static let transmitterPairingSuccessful:String = {
        return NSLocalizedString("transmitterpairingsuccessful", tableName: filename, bundle: Bundle.main, value: "The Transmitter was successfully paired.", comment: "To give info to user that the transmitter is successfully paired")
    }()
    
    static let transmitterPairingAttemptTimeout:String = {
        return NSLocalizedString("transmitterpairingattempttimeout", tableName: filename, bundle: Bundle.main, value: "Transmitter did not reply to pairing request.", comment: "To give info to user that the transmitter pairing requeset timed out")
    }()
    
    static let success:String = {
        return NSLocalizedString("success", tableName: filename, bundle: Bundle.main, value: "Success", comment: "To give result about transitter result in notification body, successful")
    }()
    
    static let failed:String = {
        return NSLocalizedString("failed", tableName: filename, bundle: Bundle.main, value: "Failed", comment: "To give result about transitter result in notification body, failed")
    }()
    
    static let calibrationNotNecessary:String = {
        return NSLocalizedString("calibrationNotNecessary", tableName: filename, bundle: Bundle.main, value: "When using the native transmitter algorithm, manual calibration is not available.\n\nIf you want to calibrate, you can switch to the xDrip algorithm in the transmitter screen (if available).", comment: "if web oop enabled, and also if transmitter supports this, user clicks calibrate button, but calibration is not possible")
    }()
 
    static let dexcomBatteryTooLow: String = {
        return NSLocalizedString("dexcomBatteryTooLow", tableName: filename, bundle: Bundle.main, value: "The Transmitter battery is too low!", comment: "Error message in case Dexcom G5 (and G6?) battery is too low. This is deteced by wrong G5 values 2096896")
    }()
    
    static let enterSensorCode: String = {
        return NSLocalizedString("enterSensorCode", tableName: filename, bundle: Bundle.main, value: "Scan the sensor label or choose a photo to read the sensor code.", comment: "Instructions on the G6 sensor-code selection screen")
    }()

    static let sensorCodeContinue = NSLocalizedString("sensorCodeContinue", tableName: filename, bundle: .main, value: "Continue", comment: "Common advance action after reviewing a G6 or G7 sensor-code selection")
    static let useWithoutSensorCode = NSLocalizedString("useWithoutSensorCode", tableName: filename, bundle: .main, value: "Use Without Code", comment: "Select the G6 no-code option without advancing")
    static let noSensorCode = NSLocalizedString("noSensorCode", tableName: filename, bundle: .main, value: "No code (0000)", comment: "Selected G6 no-code option before confirmation")
    static let dexcomG7SelectSensorCodeMessage = NSLocalizedString("dexcomG7SelectSensorCodeMessage", tableName: filename, bundle: .main, value: "Scan the current applicator or choose a photo to read the four-digit pairing code. Check the selected code, then tap Continue.", comment: "Instructions on the G7 pairing-code selection screen")
    static let manualSensorCodeEntryFooter = NSLocalizedString("manualSensorCodeEntryFooter", tableName: filename, bundle: .main, value: "If you can’t scan the label or use a photo, enter the four-digit code manually.", comment: "Footer explaining manual entry as a fallback for G6 and G7 codes")
    static let useWithoutSensorCodeFooter = NSLocalizedString("useWithoutSensorCodeFooter", tableName: filename, bundle: .main, value: "If you don't have the code, or want to use a sensor session already running on the transmitter, choose Use Without Code.", comment: "Footer explaining the G6 no-code option")

    static let scanWithCamera = NSLocalizedString("scanWithCamera", tableName: filename, bundle: .main, value: "Scan with Camera", comment: "button to scan a Dexcom G6 sensor label")
    static let manuallyEnterSensorCode = NSLocalizedString("manuallyEnterSensorCode", tableName: filename, bundle: .main, value: "Manually Enter Code", comment: "label for the manual Dexcom sensor-code entry field")
    static let dexcomG6ManualSensorCodeMessage = NSLocalizedString("dexcomG6ManualSensorCodeMessage", tableName: filename, bundle: .main, value: "Enter the four-digit calibration code from the sensor label.", comment: "instructions for manually entering a Dexcom G6 sensor calibration code")
    static let chooseSensorLabelPhoto = NSLocalizedString("chooseSensorLabelPhoto", tableName: filename, bundle: .main, value: "Choose Photo", comment: "button to decode a Dexcom G6 sensor label from a photo")
    static let readingSensorLabel = NSLocalizedString("readingSensorLabel", tableName: filename, bundle: .main, value: "Reading sensor label...", comment: "progress text while decoding a sensor label photo")
    static let scanSensorLabel = NSLocalizedString("scanSensorLabel", tableName: filename, bundle: .main, value: "Scan Sensor Label", comment: "camera scanner title")
    static let sensorCodeScannerGuidance = NSLocalizedString("sensorCodeScannerGuidance", tableName: filename, bundle: .main, value: "Place the Data Matrix inside the frame.", comment: "camera scanner guidance")
    static let sensorCodeScannerTorch = NSLocalizedString("sensorCodeScannerTorch", tableName: filename, bundle: .main, value: "Torch", comment: "camera scanner torch button")
    static let cameraAccessRequired = NSLocalizedString("cameraAccessRequired", tableName: filename, bundle: .main, value: "Camera Access Required", comment: "camera permission alert title")
    static let cameraAccessRequiredMessage = NSLocalizedString("cameraAccessRequiredMessage", tableName: filename, bundle: .main, value: "Allow camera access in Settings, or enter the code manually or choose a photo.", comment: "camera permission alert message")
    static let openSettings = NSLocalizedString("openSettings", tableName: filename, bundle: .main, value: "Open Settings", comment: "button opening iOS Settings")
    static let cameraUnavailable = NSLocalizedString("cameraUnavailable", tableName: filename, bundle: .main, value: "Camera Unavailable", comment: "camera unavailable alert title")
    static let cameraUnavailableMessage = NSLocalizedString("cameraUnavailableMessage", tableName: filename, bundle: .main, value: "Enter the sensor code manually or choose a photo.", comment: "camera unavailable alert message")
    static let sensorInformationTitle = NSLocalizedString("sensorInformationTitle", tableName: filename, bundle: .main, value: "Sensor Information", comment: "section title for stored sensor-label information")
    static let sensorLotNumber = NSLocalizedString("sensorLotNumber", tableName: filename, bundle: .main, value: "Lot Number", comment: "Dexcom sensor lot number label")
    static let sensorManufactureDate = NSLocalizedString("sensorManufactureDate", tableName: filename, bundle: .main, value: "Manufacture Date", comment: "Dexcom sensor manufacture date label")
    static let sensorExpirationDate = NSLocalizedString("sensorExpirationDate", tableName: filename, bundle: .main, value: "Expiry Date", comment: "Dexcom sensor expiry date label")
    static let sensorSerialNumber = NSLocalizedString("sensorSerialNumberMetadata", tableName: filename, bundle: .main, value: "Sensor Serial Number", comment: "Dexcom sensor serial number label")
    static let sensorLabelReviewFooter = NSLocalizedString("sensorLabelReviewFooter", tableName: filename, bundle: .main, value: "Check your selection and any label information, then tap Continue.", comment: "Review footer shared by manual, scanned and no-code selections")
    static let sensorLabelScanFailed = NSLocalizedString("sensorLabelScanFailed", tableName: filename, bundle: .main, value: "Sensor Label Not Read", comment: "sensor-label decoding alert title")
    static let multipleSensorLabelsFound = NSLocalizedString("multipleSensorLabelsFound", tableName: filename, bundle: .main, value: "The photo contains more than one sensor label. Choose a photo containing one label.", comment: "multiple sensor labels error")
    static let noSensorLabelFound = NSLocalizedString("noSensorLabelFound", tableName: filename, bundle: .main, value: "No valid Dexcom G6 sensor label was found in the photo.", comment: "no sensor label error")
    static let invalidSensorLabelFound = NSLocalizedString("invalidSensorLabelFound", tableName: filename, bundle: .main, value: "A Data Matrix was found, but it was not a valid Dexcom G6 sensor label.", comment: "invalid sensor label error")
    static let sensorLabelPhotoUnreadable = NSLocalizedString("sensorLabelPhotoUnreadable", tableName: filename, bundle: .main, value: "The selected photo could not be read.", comment: "unreadable sensor-label photo error")
    static let sensorCode = NSLocalizedString("sensorCodeMetadata", tableName: filename, bundle: .main, value: "Sensor Code", comment: "active Dexcom sensor code label")
    static let scannedSensorLabelCode = NSLocalizedString("scannedSensorLabelCode", tableName: filename, bundle: .main, value: "Scanned Label Code", comment: "sensor code decoded from a physical label")
    static let noCodeSensorSessionValue = NSLocalizedString("noCodeSensorSessionValue", tableName: filename, bundle: .main, value: "0000 (No-code session)", comment: "confirmed no-code Dexcom session value")
    static let sensorCodeUnknown = NSLocalizedString("sensorCodeUnknown", tableName: filename, bundle: .main, value: "Unknown", comment: "unknown active sensor code value")

    static let noSensorCodeSelectedTitle: String = {
        return NSLocalizedString("noSensorCodeSelectedTitle", tableName: filename, bundle: Bundle.main, value: "Continue Without a Sensor Code?", comment: "Confirmation title for starting or adopting a G6 session without a code")
    }()

    static let noSensorCodeSelectedMessage: String = {
        let message = "If a sensor session is already running on the transmitter, the app will use that session with its existing calibration requirements.\n\n"
            + "Starting a new session without a code requires calibrations after warm-up and periodically afterward. "
            + "Turning off the app's calibration reminder does not remove these requirements."
        return NSLocalizedString(
            "noSensorCodeSelectedMessage",
            tableName: filename,
            bundle: Bundle.main,
            value: message,
            comment: "Distinguishes adopting an existing G6 session from starting a new no-code session"
        )
    }()

    static let startSensorAnyway: String = {
        return NSLocalizedString("startSensorAnyway", tableName: filename, bundle: Bundle.main, value: "Start Anyway", comment: "Confirmation button to start a sensor after a no-code calibration warning")
    }()
    
    static let stopSensorConfirmation: String = {
        return NSLocalizedString("stopSensorConfirmation", tableName: filename, bundle: Bundle.main, value: "Are you sure you want to stop the sensor?", comment: "When user clicks stop sensor, ask confirmation")
    }()
    
    static let noSensorData: String = {
        return NSLocalizedString("noSensorData", tableName: filename, bundle: Bundle.main, value: "No sensor data", comment: "no sensor data is available")
    }()
    
    static let noDataSourceConnected: String = {
        return NSLocalizedString("noDataSourceConnected", tableName: filename, bundle: Bundle.main, value: "No CGM data source connected", comment: "no data source is enabled or connected")
    }()
    
    // the same as noDataSourceConnected but shorter to display nicely in the Watch app
    static let noDataSourceConnectedWatch: String = {
        return NSLocalizedString("noDataSourceConnectedWatch", tableName: filename, bundle: Bundle.main, value: "No data source", comment: "no data source is enabled or connected")
    }()
    
    static let reconnectLibreDataSource: String = {
        return NSLocalizedString("reconnectLibreDataSource", tableName: filename, bundle: Bundle.main, value: "Disconnect and reconnect Libre sensor", comment: "ask the user to disconnect and reconnect the sensor")
    }()

    // used when a CGM Transmitter is selected and waiting for its Bluetooth connection
    static let waitingForCGMConnection: String = {
        return NSLocalizedString("waitingForCGMConnection", tableName: filename, bundle: Bundle.main, value: "Waiting for CGM connection...", comment: "waiting for the selected CGM transmitter to connect")
    }()

    static let connectingToCGM: String = {
        return NSLocalizedString("connectingToCGM", tableName: filename, bundle: Bundle.main, value: "Connecting to CGM...", comment: "first Bluetooth connection to the selected CGM after the user activates it")
    }()

    static let reconnectingToCGM: String = {
        return NSLocalizedString("reconnectingToCGM", tableName: filename, bundle: Bundle.main, value: "Reconnecting to CGM...", comment: "an enabled continuously connected CGM unexpectedly lost its Bluetooth connection")
    }()
    
    // used when a CGM Transmitter is connected, but there is no active sensor data yet
    static let waitingForDataSource: String = {
        return NSLocalizedString("waitingForDataSource", tableName: filename, bundle: Bundle.main, value: "CGM connected. Waiting for data...", comment: "waiting for data to arrive")
    }()
    
    // make sure any translations are less than 20-22 characters long (including the "%@")
    static let hidingUrlForXSeconds:String = {
        return String(format: NSLocalizedString("hidingUrlForXSeconds", tableName: filename, bundle: Bundle.main, value: "Hiding URL for %@s...", comment: "After clicking scan button, this message will appear"), String(ConstantsHomeView.hideUrlDuringTimeInSeconds))
    }()
    
    static let nightscoutNotEnabled: String = {
        return NSLocalizedString("nightscoutNotEnabled", tableName: filename, bundle: Bundle.main, value: "Nightscout is disabled", comment: "nightscout is not enabled")
    }()
    
    static let nightscoutURLMissing: String = {
        return NSLocalizedString("nightscoutURLMissing", tableName: filename, bundle: Bundle.main, value: "URL missing", comment: "nightscout is not enabled")
    }()
    
    static let followerAccountCredentialsMissing: String = {
        return NSLocalizedString("followerAccountCredentialsMissing", tableName: filename, bundle: Bundle.main, value: "Username/password missing", comment: "username and/or password is missing")
    }()
    
    static let followerAccountCredentialsInvalid: String = {
        return NSLocalizedString("followerAccountCredentialsInvalid", tableName: filename, bundle: Bundle.main, value: "Invalid Account", comment: "username and/or password is invalid")
    }()
    
    static let showHideItemsTitle: String = {
        return NSLocalizedString("showHideItemsTitle", tableName: filename, bundle: Bundle.main, value: "Quick Show/Hide", comment: "show or hide various interface items")
    }()

    static let showHideHomeScreenTitle: String = {
        return NSLocalizedString("showHideHomeScreenTitle", tableName: filename, bundle: Bundle.main, value: "Home Screen", comment: "quick show hide section title for home screen items")
    }()

    static let showHideHomeScreenFooter: String = {
        return NSLocalizedString("showHideHomeScreenFooter", tableName: filename, bundle: Bundle.main, value: "Show or hide main home screen elements, useful when using smaller iPhone screen sizes", comment: "quick show hide footer for home screen items")
    }()

    static let showHideGlucoseChartTitle: String = {
        return NSLocalizedString("showHideGlucoseChartTitle", tableName: filename, bundle: Bundle.main, value: "Chart", comment: "quick show hide section title for chart items")
    }()

    static let showHideStandByModeTitle: String = {
        return NSLocalizedString("showHideStandByModeTitle", tableName: filename, bundle: Bundle.main, value: "StandBy Mode", comment: "quick show hide section title for standby settings")
    }()

    static let showHideStandByModeFooter: String = {
        return NSLocalizedString("showHideStandByModeFooter", tableName: filename, bundle: Bundle.main, value: "Changes how the StandBy mode will be displayed if activated in the iPhone settings", comment: "quick show hide footer for standby settings")
    }()

    static let postProcessingTitle: String = {
        return NSLocalizedString("postProcessingTitle", tableName: filename, bundle: Bundle.main, value: "Glucose Adjustments", comment: "title for the blood glucose post processing view")
    }()

    static let postProcessingPreviewHours: String = {
        return NSLocalizedString("postProcessingPreviewHours", tableName: filename, bundle: Bundle.main, value: "Preview Hours", comment: "post processing preview chart hours selector label")
    }()

    static let postProcessingAdjustment: String = {
        return NSLocalizedString("postProcessingAdjustment", tableName: filename, bundle: Bundle.main, value: "Glucose Adjustment", comment: "post processing section title for adjustment")
    }()

    static let postProcessingCurveAdjustment: String = {
        return NSLocalizedString("postProcessingCurveAdjustment", tableName: filename, bundle: Bundle.main, value: "Curve Adjustment", comment: "section title for curve adjustment settings")
    }()

    static let postProcessingEnableGlucoseAdjustment: String = {
        return NSLocalizedString("postProcessingEnableGlucoseAdjustment", tableName: filename, bundle: Bundle.main, value: "Enable Glucose Adjustment?", comment: "confirmation alert title before enabling the glucose offset")
    }()

    static let postProcessingEnableCurveAdjustment: String = {
        return NSLocalizedString("postProcessingEnableCurveAdjustment", tableName: filename, bundle: Bundle.main, value: "Enable Curve Adjustment?", comment: "confirmation alert title before enabling scale and emphasis adjustments")
    }()

    static let postProcessingGlucoseAdjustmentWarning: String = {
        return NSLocalizedString("postProcessingGlucoseAdjustmentWarning", tableName: filename, bundle: Bundle.main, value: "Glucose Adjustment adds or subtracts a fixed offset from your sensor readings. Only enable it after confirming a consistent difference against fingerstick readings when glucose is stable. Large or persistent differences may indicate an unreliable sensor.", comment: "warning shown before enabling a fixed glucose offset")
    }()

    static let postProcessingCurveAdjustmentWarning: String = {
        return NSLocalizedString("postProcessingCurveAdjustmentWarning", tableName: filename, bundle: Bundle.main, value: "Curve Adjustment is an advanced feature that changes how glucose values are scaled. Only enable it if you understand how Scale and Emphasis affect your readings.", comment: "warning shown before enabling glucose curve adjustments")
    }()

    static let postProcessingWarningAgreement: String = {
        return NSLocalizedString("postProcessingWarningAgreement", tableName: filename, bundle: Bundle.main, value: "Tap OK only if you understand and agree to enable this feature.", comment: "explicit agreement required to enable a glucose post-processing feature")
    }()

    static let postProcessingLargeOffsetWarning: String = {
        return NSLocalizedString("postProcessingLargeOffsetWarning", tableName: filename, bundle: Bundle.main, value: "Large glucose offset. Confirm against a fingerstick when glucose is stable. Persistent large differences may indicate an unreliable sensor.", comment: "inline warning shown when the absolute offset exceeds 30 mg/dL")
    }()

    static let postProcessingOffsetLimit: String = {
        return NSLocalizedString("postProcessingOffsetLimit", tableName: filename, bundle: Bundle.main, value: "Offset exceeds the maximum of ±%@. Reduce the offset to apply this adjustment.", comment: "validation message with the maximum allowed offset and glucose unit")
    }()

    static let postProcessingOffsetAccessibility: String = {
        return NSLocalizedString("postProcessingOffsetAccessibility", tableName: filename, bundle: Bundle.main, value: "Glucose offset: %@", comment: "accessibility label for the signed offset and its glucose unit")
    }()

    static let postProcessingInvalidAdjustment: String = {
        return NSLocalizedString("postProcessingInvalidAdjustment", tableName: filename, bundle: Bundle.main, value: "The adjustment could not be applied. Check the offset and scale values.", comment: "alert shown when post-processing values fail validation")
    }()

    static let postProcessingAdjustmentUnavailableNativeCalibration: String = {
        return NSLocalizedString("postProcessingAdjustmentUnavailableNativeCalibration", tableName: filename, bundle: Bundle.main, value: "Offset and shape adjustment are unavailable because this CGM uses native calibration.", comment: "explanation shown in place of adjustment controls when native CGM calibration disables them")
    }()

    static let postProcessingOffset: String = {
        return NSLocalizedString("postProcessingOffset", tableName: filename, bundle: Bundle.main, value: "Offset", comment: "post processing offset label")
    }()

    static let postProcessingScale: String = {
        return NSLocalizedString("postProcessingScale", tableName: filename, bundle: Bundle.main, value: "Scale", comment: "post processing scale label")
    }()

    static let postProcessingShape: String = {
        return NSLocalizedString("postProcessingShape", tableName: filename, bundle: Bundle.main, value: "Emphasis", comment: "post processing emphasis picker title")
    }()

    static let postProcessingShapeExplanation: String = {
        return NSLocalizedString("postProcessingShapeExplanation", tableName: filename, bundle: Bundle.main, value: "Emphasis changes where Scale has the most effect on the curve. This can help if a sensor seems to exaggerate higher or lower glucose values more than the rest of the range.", comment: "post processing explanation for emphasis selection")
    }()

    static let postProcessingSofterHighs: String = {
        return NSLocalizedString("postProcessingSofterHighs", tableName: filename, bundle: Bundle.main, value: "Highs", comment: "post processing emphasis option for highs")
    }()

    static let postProcessingSofterHighsDescription: String = {
        return NSLocalizedString("postProcessingSofterHighsDescription", tableName: filename, bundle: Bundle.main, value: "Applies more of the scale effect at higher glucose values and less at lower values.", comment: "post processing explanation for highs emphasis option")
    }()

    static let postProcessingNeutral: String = {
        return NSLocalizedString("postProcessingNeutral", tableName: filename, bundle: Bundle.main, value: "Normal", comment: "post processing shape option normal")
    }()

    static let postProcessingNeutralDescription: String = {
        return NSLocalizedString("postProcessingNeutralDescription", tableName: filename, bundle: Bundle.main, value: "Applies the scale effect evenly through the glucose range.", comment: "post processing explanation for neutral emphasis option")
    }()

    static let postProcessingSofterLows: String = {
        return NSLocalizedString("postProcessingSofterLows", tableName: filename, bundle: Bundle.main, value: "Lows", comment: "post processing emphasis option for lows")
    }()

    static let postProcessingSofterLowsDescription: String = {
        return NSLocalizedString("postProcessingSofterLowsDescription", tableName: filename, bundle: Bundle.main, value: "Applies more of the scale effect at lower glucose values and less at higher values.", comment: "post processing explanation for lows emphasis option")
    }()

    static let postProcessingPreviousReadings = NSLocalizedString("postProcessingPreviousReadings", tableName: filename, bundle: Bundle.main, value: "Smooth Previous Readings", comment: "Section title for historical glucose smoothing")
    static let postProcessingPreviousReadingsFooter = NSLocalizedString("postProcessingPreviousReadingsFooter", tableName: filename, bundle: Bundle.main, value: "Smooth previous readings on the chart as new readings arrive. This will not affect the latest reading.", comment: "Historical glucose smoothing footer")
    static let postProcessingLatestReading = NSLocalizedString("postProcessingLatestReading", tableName: filename, bundle: Bundle.main, value: "Smooth Latest Reading", comment: "Section title for smoothing the current glucose reading")
    static let postProcessingLatestReadingFooter = NSLocalizedString("postProcessingLatestReadingFooter", tableName: filename, bundle: Bundle.main, value: "Soften unexpected rises or drops in the latest glucose reading using the last 10–20 minutes of readings. This affects only the latest reading when enabled.", comment: "Current glucose smoothing footer")
    static let postProcessingLatestReadingOff = NSLocalizedString("postProcessingLatestReadingOff", tableName: filename, bundle: Bundle.main, value: "Off", comment: "Turns latest reading smoothing off")
    static let postProcessingCurve = NSLocalizedString("postProcessingCurve", tableName: filename, bundle: Bundle.main, value: "Curve", comment: "Curve-only adjustment mode")
    static let postProcessingBoth = NSLocalizedString("postProcessingBoth", tableName: filename, bundle: Bundle.main, value: "Both", comment: "Apply both offset and curve adjustments")
    static let postProcessingOffsetAndCurve = NSLocalizedString("postProcessingOffsetAndCurve", tableName: filename, bundle: Bundle.main, value: "Offset & Curve", comment: "Glucose adjustment section title")
    static let postProcessingMode = NSLocalizedString("postProcessingMode", tableName: filename, bundle: Bundle.main, value: "Mode", comment: "Label for the glucose adjustment mode picker")
    static let postProcessingUnavailable = NSLocalizedString("postProcessingUnavailable", tableName: filename, bundle: Bundle.main, value: "Unavailable", comment: "Glucose adjustment is unavailable for this source")
    static let postProcessingExpanded = NSLocalizedString("postProcessingExpanded", tableName: filename, bundle: Bundle.main, value: "Expanded", comment: "VoiceOver value for an expanded settings section")
    static let postProcessingCollapsed = NSLocalizedString("postProcessingCollapsed", tableName: filename, bundle: Bundle.main, value: "Collapsed", comment: "VoiceOver value for a collapsed settings section")
    static let postProcessingReferenceGlucose = NSLocalizedString("postProcessingReferenceGlucose", tableName: filename, bundle: Bundle.main, value: "Reference Glucose", comment: "Reference glucose field in the offset entry sheet")
    static let postProcessingEnterReferenceGlucose = NSLocalizedString("postProcessingEnterReferenceGlucose", tableName: filename, bundle: Bundle.main, value: "Enter Reference Glucose", comment: "Accessibility label for the reference glucose entry button")
    static let postProcessingDecrease = NSLocalizedString("postProcessingDecrease", tableName: filename, bundle: Bundle.main, value: "Decrease %@", comment: "VoiceOver label for a minus button. The placeholder is Offset or Scale")
    static let postProcessingIncrease = NSLocalizedString("postProcessingIncrease", tableName: filename, bundle: Bundle.main, value: "Increase %@", comment: "VoiceOver label for a plus button. The placeholder is Offset or Scale")
    static let postProcessingCurveShape = NSLocalizedString("postProcessingCurveShape", tableName: filename, bundle: Bundle.main, value: "Shape", comment: "Curve shape picker title")
    static let postProcessingLatestReadingDisabled = NSLocalizedString("postProcessingLatestReadingDisabled", tableName: filename, bundle: Bundle.main, value: "Live smoothing disabled", comment: "Preview status when latest reading smoothing is off")
    static let postProcessingLatestReadingWarning = NSLocalizedString("postProcessingLatestReadingWarning", tableName: filename, bundle: Bundle.main, value: "Smoothing the latest reading can soften or delay the display of real glucose changes and affect when glucose alerts trigger. The value shown here may differ from the value shown in other apps for the same reading.", comment: "Confirmation before enabling smoothing of the live glucose reading")

    static let postProcessingStrength: String = {
        return NSLocalizedString("postProcessingStrength", tableName: filename, bundle: Bundle.main, value: "Strength", comment: "post processing smoothing strength picker title")
    }()

    static let postProcessingAlgorithm: String = {
        return NSLocalizedString("postProcessingAlgorithm", tableName: filename, bundle: Bundle.main, value: "Algorithm", comment: "post processing smoothing algorithm picker title")
    }()

    static let postProcessingAlgorithmSavitzkyGolay: String = {
        return NSLocalizedString("postProcessingAlgorithmSavitzkyGolay", tableName: filename, bundle: Bundle.main, value: "Savitzky-Golay", comment: "post processing Savitzky-Golay smoothing algorithm")
    }()

    static let postProcessingAlgorithmSavitzkyGolayDescription: String = {
        return NSLocalizedString("postProcessingAlgorithmSavitzkyGolayDescription", tableName: filename, bundle: Bundle.main, value: "A Hampel filter first reduces isolated outliers. Savitzky-Golay then smooths the curve while preserving the general shape of peaks and troughs.", comment: "post processing footer text explaining the selected Savitzky-Golay smoothing algorithm")
    }()

    static let postProcessingAlgorithmExponential: String = {
        return NSLocalizedString("postProcessingAlgorithmExponential", tableName: filename, bundle: Bundle.main, value: "Exponential", comment: "post processing exponential smoothing algorithm")
    }()

    static let postProcessingAlgorithmExponentialDescription: String = {
        return NSLocalizedString("postProcessingAlgorithmExponentialDescription", tableName: filename, bundle: Bundle.main, value: "Exponential smoothing uses low-lag forward and backward weighted passes, making recent glucose moves look calmer without flattening them as aggressively.", comment: "post processing footer text explaining the selected exponential smoothing algorithm")
    }()

    static let postProcessingAlgorithmKalman: String = {
        return NSLocalizedString("postProcessingAlgorithmKalman", tableName: filename, bundle: Bundle.main, value: "Kalman", comment: "post processing Kalman smoothing algorithm")
    }()

    static let postProcessingAlgorithmKalmanDescription: String = {
        return NSLocalizedString("postProcessingAlgorithmKalmanDescription", tableName: filename, bundle: Bundle.main, value: "Kalman smoothing models glucose as a noisy live signal and updates a running estimate, usually producing a steadier curve with more obvious filtering than the default shape-preserving smoother.", comment: "post processing footer text explaining the selected Kalman smoothing algorithm")
    }()

    static let postProcessingAlgorithmLoess: String = {
        return NSLocalizedString("postProcessingAlgorithmLoess", tableName: filename, bundle: Bundle.main, value: "LOESS", comment: "post processing LOESS smoothing algorithm")
    }()

    static let postProcessingAlgorithmLoessDescription: String = {
        return NSLocalizedString("postProcessingAlgorithmLoessDescription", tableName: filename, bundle: Bundle.main, value: "LOESS fits a small weighted regression around each reading, usually preserving ramps and bends while looking smoother and less rigid than a simple filter pass.", comment: "post processing footer text explaining the selected LOESS smoothing algorithm")
    }()

    static let postProcessingLight: String = {
        return NSLocalizedString("postProcessingLight", tableName: filename, bundle: Bundle.main, value: "Light", comment: "post processing smoothing light option")
    }()

    static let postProcessingMedium: String = {
        return NSLocalizedString("postProcessingMedium", tableName: filename, bundle: Bundle.main, value: "Medium", comment: "post processing smoothing medium option")
    }()

    static let postProcessingStrong: String = {
        return NSLocalizedString("postProcessingStrong", tableName: filename, bundle: Bundle.main, value: "Strong", comment: "post processing smoothing strong option")
    }()

    static let postProcessingFiveMinuteReadings: String = {
        return NSLocalizedString("postProcessingFiveMinuteReadings", tableName: filename, bundle: Bundle.main, value: "5-minute readings", comment: "post processing option to reduce faster CGM streams to visible 5 minute readings")
    }()

    static let postProcessingReadingFrequency: String = {
        return NSLocalizedString("postProcessingReadingFrequency", tableName: filename, bundle: Bundle.main, value: "Reading Frequency", comment: "post processing section title for output cadence controls such as reducing faster streams to 5 minute readings")
    }()

    static let postProcessingApplyFrom: String = {
        return NSLocalizedString("postProcessingApplyFrom", tableName: filename, bundle: Bundle.main, value: "Apply From", comment: "post processing section title and picker title for apply from")
    }()

    static let postProcessingNow: String = {
        return NSLocalizedString("postProcessingNow", tableName: filename, bundle: Bundle.main, value: "Now", comment: "post processing apply from now option")
    }()

    static let postProcessingApply: String = {
        return NSLocalizedString("postProcessingApply", tableName: filename, bundle: Bundle.main, value: "Apply", comment: "post processing apply button")
    }()

    static let postProcessingDexcomShareDataNotUpdated: String = {
        return NSLocalizedString("postProcessingDexcomShareDataNotUpdated", tableName: filename, bundle: Bundle.main, value: "Dexcom Share data will not be updated", comment: "post processing helper text when following Dexcom Share and Dexcom Share writes are disabled")
    }()

    static let postProcessingOriginal: String = {
        return NSLocalizedString("postProcessingOriginal", tableName: filename, bundle: Bundle.main, value: "Original", comment: "post processing chart context original value title")
    }()

    static let postProcessingAdjusted: String = {
        return NSLocalizedString("postProcessingAdjusted", tableName: filename, bundle: Bundle.main, value: "Adjusted", comment: "post processing chart context adjusted value title")
    }()

    static let postProcessingSmoothed: String = {
        return NSLocalizedString("postProcessingSmoothed", tableName: filename, bundle: Bundle.main, value: "Smoothed", comment: "post processing chart context smoothed value title")
    }()

    static let postProcessingUpdateAllReadingsLastPeriod: String = {
        return NSLocalizedString("postProcessingUpdateAllReadingsLastPeriod", tableName: filename, bundle: Bundle.main, value: "Overwrite all values in the last %@", comment: "post processing helper text for historical apply window using a dynamic time period such as 1h36m")
    }()

    static let postProcessingNightscoutDataNotUpdated: String = {
        return NSLocalizedString("postProcessingNightscoutDataNotUpdated", tableName: filename, bundle: Bundle.main, value: "Nightscout data will not be updated", comment: "post processing helper text when following Nightscout and Nightscout writes are disabled")
    }()

    static let postProcessingMasterNightscoutUploadDisabled: String = {
        return NSLocalizedString("postProcessingMasterNightscoutUploadDisabled", tableName: filename, bundle: Bundle.main, value: "Upload to Nightscout is disabled", comment: "post processing helper text when master Nightscout BG upload is disabled")
    }()

    static let postProcessingOriginalGlucose: String = {
        return NSLocalizedString("postProcessingOriginalGlucose", tableName: filename, bundle: Bundle.main, value: "Original Glucose", comment: "post processing input row title for original glucose")
    }()

    static let postProcessingCurrentValue: String = {
        return NSLocalizedString("postProcessingCurrentValue", tableName: filename, bundle: Bundle.main, value: "Current Value", comment: "shared row title for the current glucose value")
    }()

    static let postProcessingAdjustedGlucose: String = {
        return NSLocalizedString("postProcessingAdjustedGlucose", tableName: filename, bundle: Bundle.main, value: "Adjusted glucose", comment: "post processing input row title for adjusted glucose")
    }()

    static let postProcessingEnterValue: String = {
        return NSLocalizedString("postProcessingEnterValue", tableName: filename, bundle: Bundle.main, value: "Enter value", comment: "post processing placeholder to enter a glucose value")
    }()

    static let postProcessingEnterGlucose: String = {
        return NSLocalizedString("postProcessingEnterGlucose", tableName: filename, bundle: Bundle.main, value: "Enter Glucose", comment: "post processing input screen title")
    }()

    static let postProcessingNoCurrentValues: String = {
        return NSLocalizedString("postProcessingNoCurrentValues", tableName: filename, bundle: Bundle.main, value: "No current values", comment: "post processing placeholder shown above the preview chart when there are no glucose values to display")
    }()
    
    static let postProcessingValidGlucoseRange: String = {
        return NSLocalizedString("postProcessingValidGlucoseRange", tableName: filename, bundle: Bundle.main, value: "Enter a value between %@ and %@", comment: "post processing helper text describing the valid glucose input range")
    }()
    
    static let postProcessingOffsetBgCheckHint: String = {
        return NSLocalizedString("postProcessingOffsetBgCheckHint", tableName: filename, bundle: Bundle.main, value: "One recent BG check recommended", comment: "post processing hint shown when no BG check is visible in the preview while adjusting offset")
    }()
    
    static let postProcessingScaleBgCheckHint: String = {
        return NSLocalizedString("postProcessingScaleBgCheckHint", tableName: filename, bundle: Bundle.main, value: "Two recent BG checks recommended", comment: "post processing hint shown when fewer than two BG checks are visible in the preview while adjusting scale or emphasis")
    }()
    
    static let postProcessingAdjustmentDisabledBecauseSensorIsCalibrated: String = {
        return NSLocalizedString("postProcessingAdjustmentDisabledBecauseSensorIsCalibrated", tableName: filename, bundle: Bundle.main, value: "Adjustment is disabled because this sensor already uses its own calibration.", comment: "post processing footer text when glucose adjustment is disabled because the active sensor already uses calibration")
    }()
    
    static let postProcessingAdjustmentDisabledUseNativeAlgorithm: String = {
        return NSLocalizedString("postProcessingAdjustmentDisabledUseNativeAlgorithm", tableName: filename, bundle: Bundle.main, value: "Adjustment is disabled because this sensor already uses its own calibration. Change to the native algorithm to allow glucose adjustments.", comment: "post processing footer text when glucose adjustment is disabled for a Libre sensor using xDrip calibration")
    }()
    
    static let showTreatments: String = {
        return NSLocalizedString("showTreatments", tableName: filename, bundle: Bundle.main, value: "Show Treatments", comment: "show the treatments on the chart")
    }()

    // MARK: Phone Home screen

    static let justNow: String = {
        return NSLocalizedString("home_justNow", tableName: filename, bundle: Bundle.main, value: "just now", comment: "Home, age of a reading under one minute old")
    }()

    static let minutesAgo: String = {
        return NSLocalizedString("home_minutesAgo", tableName: filename, bundle: Bundle.main, value: "%ld min ago", comment: "Home, age of the newest reading in minutes")
    }()

    static let rangeInRange: String = {
        return NSLocalizedString("home_rangeInRange", tableName: filename, bundle: Bundle.main, value: "In range", comment: "Home, beside the glucose value")
    }()

    static let rangeHigh: String = {
        return NSLocalizedString("home_rangeHigh", tableName: filename, bundle: Bundle.main, value: "High", comment: "Home, beside the glucose value above the high limit")
    }()

    static let rangeLow: String = {
        return NSLocalizedString("home_rangeLow", tableName: filename, bundle: Bundle.main, value: "Low", comment: "Home, beside the glucose value below the low limit")
    }()

    static let rangeVeryHigh: String = {
        return NSLocalizedString("home_rangeVeryHigh", tableName: filename, bundle: Bundle.main, value: "Very high", comment: "Home, beside the glucose value above the urgent high limit")
    }()

    static let rangeVeryLow: String = {
        return NSLocalizedString("home_rangeVeryLow", tableName: filename, bundle: Bundle.main, value: "Very low", comment: "Home, beside the glucose value below the urgent low limit")
    }()

    static let noReadings: String = {
        return NSLocalizedString("home_noReadings", tableName: filename, bundle: Bundle.main, value: "No readings", comment: "Home, beside --- while there is no reading")
    }()

    static let noFreshReadings: String = {
        return NSLocalizedString("home_noFreshReadings", tableName: filename, bundle: Bundle.main, value: "No new readings", comment: "Home, beside a value that is no longer current")
    }()

    static let forecastAt: String = {
        return NSLocalizedString("home_forecastAt", tableName: filename, bundle: Bundle.main, value: "forecast %1$@ at %2$@", comment: "Home, the glucose forecast and its time, e.g. forecast 4.8 at 22:05")
    }()

    static let timeLeft: String = {
        return NSLocalizedString("home_timeLeft", tableName: filename, bundle: Bundle.main, value: "%@ left", comment: "Home, how long the sensor still lasts, e.g. 22 days left")
    }()

    static let sensorTimeOver: String = {
        return NSLocalizedString("home_sensorTimeOver", tableName: filename, bundle: Bundle.main, value: "time is over", comment: "Home, the sensor is past its lifetime")
    }()

    static let alarms: String = {
        return NSLocalizedString("home_alarms", tableName: filename, bundle: Bundle.main, value: "Alarms", comment: "Home, title of the alarm button")
    }()

    static let alarmsNotSnoozed: String = {
        return NSLocalizedString("home_alarmsNotSnoozed", tableName: filename, bundle: Bundle.main, value: "none snoozed", comment: "Home, under Alarms while no alarm is snoozed")
    }()

    static let alarmsSomeSnoozed: String = {
        return NSLocalizedString("home_alarmsSomeSnoozed", tableName: filename, bundle: Bundle.main, value: "some snoozed", comment: "Home, under Alarms while some alarms are snoozed")
    }()

    static let alarmsAllSnoozed: String = {
        return NSLocalizedString("home_alarmsAllSnoozed", tableName: filename, bundle: Bundle.main, value: "all snoozed", comment: "Home, under Alarms while every alarm is snoozed")
    }()

    static let moreMenu: String = {
        return NSLocalizedString("home_moreMenu", tableName: filename, bundle: Bundle.main, value: "More", comment: "Home, accessibility label of the button with the remaining actions")
    }()

    static let showOriginalGlucose: String = {
        return NSLocalizedString("home_showOriginalGlucose", tableName: filename, bundle: Bundle.main, value: "Show original for 10 s", comment: "Home menu, shows the readings without adjustment and smoothing for ten seconds")
    }()

    static let nightScreen: String = {
        return NSLocalizedString("home_nightScreen", tableName: filename, bundle: Bundle.main, value: "Night screen", comment: "Home menu, turns on the large clock layout that keeps the screen on")
    }()

    static let keepScreenOn: String = {
        return NSLocalizedString("home_keepScreenOn", tableName: filename, bundle: Bundle.main, value: "Keep the screen on", comment: "Home menu, keeps the screen on without the night layout")
    }()

    static let littleData: String = {
        return NSLocalizedString("home_littleData", tableName: filename, bundle: Bundle.main, value: "little data: %@", comment: "Home statistics, how much data there is, e.g. little data: 1 hr")
    }()

    static let captionInRange: String = {
        return NSLocalizedString("home_captionInRange", tableName: filename, bundle: Bundle.main, value: "in range", comment: "Home statistics, caption under the share of time in range")
    }()

    static let captionHigh: String = {
        return NSLocalizedString("home_captionHigh", tableName: filename, bundle: Bundle.main, value: "high", comment: "Home statistics, caption under the share of time above range")
    }()

    static let captionLow: String = {
        return NSLocalizedString("home_captionLow", tableName: filename, bundle: Bundle.main, value: "low", comment: "Home statistics, caption under the share of time below range")
    }()

    static let captionAverage: String = {
        return NSLocalizedString("home_captionAverage", tableName: filename, bundle: Bundle.main, value: "average", comment: "Home statistics, caption under the average glucose")
    }()

    static let captionVariation: String = {
        return NSLocalizedString("home_captionVariation", tableName: filename, bundle: Bundle.main, value: "variation", comment: "Home statistics, caption under the coefficient of variation")
    }()

    static let sensorEndedFormat = NSLocalizedString("sensorEndedFormat", tableName: filename, bundle: .main, value: "ended %@", comment: "sensor card: when the sensor session ended, the argument is a date with its time")
    static let sensorUntilFormat = NSLocalizedString("sensorUntilFormat", tableName: filename, bundle: .main, value: "until %@", comment: "sensor card: when the sensor session ends, the argument is a date with its time")
    static let sensorHoursLeft = NSLocalizedString("sensorHoursLeft", tableName: filename, bundle: .main, value: "hours", comment: "sensor ring: unit under the number of hours that are left")
    static let sensorDaysLeft = NSLocalizedString("sensorDaysLeft", tableName: filename, bundle: .main, value: "days", comment: "sensor ring: unit under the number of days that are left")
    static let noReadingsForFormat = NSLocalizedString("noReadingsForFormat", tableName: filename, bundle: .main, value: "No readings for %@", comment: "sensor card: how long no reading came, the argument is a duration such as 12m")
    static let sensorReadingAgeFormat = NSLocalizedString("sensorReadingAgeFormat", tableName: filename, bundle: .main, value: "%1$@, reading %2$@", comment: "sensor card: the connection state and the age of the newest reading, such as Connected, reading just now")

    static let alarmsNowTitle = NSLocalizedString("alarmsNowTitle", tableName: filename, bundle: .main, value: "Alarms now", comment: "title of the snooze screen")
    static let alarmsSilent = NSLocalizedString("alarmsSilent", tableName: filename, bundle: .main, value: "Silent", comment: "snooze screen: header of the snoozed alarms")
    static let alarmsSilentWithAll = NSLocalizedString("alarmsSilentWithAll", tableName: filename, bundle: .main, value: "Silent with all the others", comment: "snooze screen: header of the alarms while everything is snoozed")
    static let alarmsWorking = NSLocalizedString("alarmsWorking", tableName: filename, bundle: .main, value: "Working", comment: "snooze screen: header of the alarms that would sound")
    static let alarmsOffBySchedule = NSLocalizedString("alarmsOffBySchedule", tableName: filename, bundle: .main, value: "Off at this hour", comment: "snooze screen: header of the alarms whose schedule switches them off now")
    static let silenceForAll = NSLocalizedString("silenceForAll", tableName: filename, bundle: .main, value: "Silence for all:", comment: "snooze screen: before the buttons that snooze every alarm")
    static let otherDuration = NSLocalizedString("otherDuration", tableName: filename, bundle: .main, value: "Other…", comment: "snooze screen: opens the list of all snooze periods")
    static let allAlarmsSilent = NSLocalizedString("allAlarmsSilent", tableName: filename, bundle: .main, value: "All alarms are silent", comment: "snooze screen: every alarm is snoozed")
    static let veryLowIsSilentToo = NSLocalizedString("veryLowIsSilentToo", tableName: filename, bundle: .main, value: "the very low one too", comment: "snooze screen: warning that the snooze of all includes the very low alarm")
    static let turnAllOn = NSLocalizedString("turnAllOn", tableName: filename, bundle: .main, value: "Turn all on", comment: "snooze screen: ends every snooze and the quiet window")
    static let turnAlarmOn = NSLocalizedString("turnAlarmOn", tableName: filename, bundle: .main, value: "Turn on", comment: "snooze screen: ends the snooze of one alarm")
    static let noAlarmIsOn = NSLocalizedString("noAlarmIsOn", tableName: filename, bundle: .main, value: "No alarm is on", comment: "snooze screen: all alarms are disabled in Settings")
    static let alarmsOnWithoutSound = NSLocalizedString("alarmsOnWithoutSound", tableName: filename, bundle: .main, value: "On, without sound", comment: "snooze screen: header of the alarms that are on while the quiet window takes their sound")
    static let alarmsWithoutSound = NSLocalizedString("alarmsWithoutSound", tableName: filename, bundle: .main, value: "Alarms have no sound now", comment: "snooze screen: the quiet window is running")
    static let alarmsOffFormat = NSLocalizedString("alarmsOffFormat", tableName: filename, bundle: .main, value: "Off: %@", comment: "snooze screen: names of the alarms that are switched off")
    static let quietWindowFormat = NSLocalizedString("quietWindowFormat", tableName: filename, bundle: .main, value: "Quiet window %@", comment: "snooze screen: the quiet window and its end, the argument reads until 22:30, 40 min left")
    static let quietWindowVibratesFormat = NSLocalizedString("quietWindowVibratesFormat", tableName: filename, bundle: .main, value: "Alarms only vibrate. A low sounds if it lasts %ld min.", comment: "snooze screen: what alarms do in the quiet window")
    static let quietWindowSilentFormat = NSLocalizedString("quietWindowSilentFormat", tableName: filename, bundle: .main, value: "Alarms come without sound or vibration. A low sounds if it lasts %ld min.", comment: "snooze screen: what alarms do in the quiet window")
    static let allAlarmsWork = NSLocalizedString("allAlarmsWork", tableName: filename, bundle: .main, value: "All alarms that are on work", comment: "snooze screen: nothing is snoozed")
    static let allAlarmsWorkButOne = NSLocalizedString("allAlarmsWorkButOne", tableName: filename, bundle: .main, value: "All but one work", comment: "snooze screen: one alarm is snoozed")
    static let alarmsSilentOfFormat = NSLocalizedString("alarmsSilentOfFormat", tableName: filename, bundle: .main, value: "%1$ld of %2$ld are silent", comment: "snooze screen: how many alarms are silent and how many there are")
    static let untilFormat = NSLocalizedString("untilFormat", tableName: filename, bundle: .main, value: "until %@", comment: "snooze screen: the end of a snooze, the argument is a time")
    static let untilWithRemainingFormat = NSLocalizedString("untilWithRemainingFormat", tableName: filename, bundle: .main, value: "until %1$@, %2$@ left", comment: "snooze screen: the end of a snooze and how long it lasts")

    static let prepareNextSensor = NSLocalizedString("sensorManagement_prepareNext", tableName: filename, bundle: .main, value: "Prepare the next sensor", comment: "sensor screen: button in the last day of the sensor")
    static let prepareNextSensorHint = NSLocalizedString("sensorManagement_prepareNextHint", tableName: filename, bundle: .main, value: "It warms up beside this one", comment: "sensor screen: under the button that prepares the next sensor")
    static let calibrationCardTitle = NSLocalizedString("sensorManagement_calibrationTitle", tableName: filename, bundle: .main, value: "Calibration", comment: "sensor screen: title of the calibration card")
    static let lastCalibrationFormat = NSLocalizedString("sensorManagement_lastCalibration", tableName: filename, bundle: .main, value: "Last: %@", comment: "sensor screen: date of the last calibration")
    static let noCalibrationYet = NSLocalizedString("sensorManagement_noCalibration", tableName: filename, bundle: .main, value: "None yet", comment: "sensor screen: the sensor has no calibration")
    static let calibrationTimeGood = NSLocalizedString("sensorManagement_timeGood", tableName: filename, bundle: .main, value: "Good time:", comment: "sensor screen: now is a good time to calibrate, the trend and the noise follow")
    static let calibrationTimeCaution = NSLocalizedString("sensorManagement_timeCaution", tableName: filename, bundle: .main, value: "Better wait:", comment: "sensor screen: a calibration now may be less reliable, the trend and the noise follow")
    static let calibrationTimeBad = NSLocalizedString("sensorManagement_timeBad", tableName: filename, bundle: .main, value: "Not now:", comment: "sensor screen: a calibration now is unlikely to be accurate, the trend and the noise follow")
    static let calibrationConditionsFormat = NSLocalizedString("sensorManagement_conditions", tableName: filename, bundle: .main, value: "trend %1$@, noise %2$@", comment: "sensor screen: words for the trend and for the sensor noise")
    static let sensorNoiseShort = NSLocalizedString("sensorManagement_noiseShort", tableName: filename, bundle: .main, value: "Noise", comment: "sensor screen: title of the noise card, the state follows")
    static let lastSixHours = NSLocalizedString("sensorManagement_lastSixHours", tableName: filename, bundle: .main, value: "last 6 h", comment: "sensor screen: period of the noise line")
    static let sensorSiteNotChosen = NSLocalizedString("sensorManagement_siteNotChosen", tableName: filename, bundle: .main, value: "Not chosen", comment: "sensor screen: no site is stored for the sensor")
    static let sensorHistorySummaryFormat = NSLocalizedString("sensorManagement_historySummary", tableName: filename, bundle: .main, value: "Sensors: %1$ld, average %2$@", comment: "sensor screen: number of past sensors and how long they worked on average")
    static let alarmsAllSilent = NSLocalizedString("home_alarmsAllSilent", tableName: filename, bundle: .main, value: "All silent", comment: "Home, title of the alarm button while every alarm is snoozed, a time follows")
    static let alarmsSilentCountFormat = NSLocalizedString("home_alarmsSilentCountFormat", tableName: filename, bundle: .main, value: "%ld silent", comment: "Home, title of the alarm button while several alarms are snoozed")
    static let silentUntilFormat = NSLocalizedString("home_silentUntilFormat", tableName: filename, bundle: .main, value: "silent until %@", comment: "Home, under the name of the one snoozed alarm, the argument is a time")
    static let untilTwoTimesFormat = NSLocalizedString("home_untilTwoTimesFormat", tableName: filename, bundle: .main, value: "until %1$@ and %2$@", comment: "Home, when two snoozed alarms work again, the arguments are times")
    static let untilLastFormat = NSLocalizedString("home_untilLastFormat", tableName: filename, bundle: .main, value: "the last until %@", comment: "Home, when the last of several snoozed alarms works again, the argument is a time")

    static let previousDay = NSLocalizedString("home_previousDay", tableName: filename, bundle: .main, value: "Previous day", comment: "landscape chart, accessibility label of the button that goes one day back")
    static let nextDay = NSLocalizedString("home_nextDay", tableName: filename, bundle: .main, value: "Next day", comment: "landscape chart, accessibility label of the button that goes one day forward")
    static let legendToday = NSLocalizedString("home_legendToday", tableName: filename, bundle: .main, value: "today", comment: "landscape chart, legend: the line of today's glucose")
    static let legendThisDay = NSLocalizedString("home_legendThisDay", tableName: filename, bundle: .main, value: "this day", comment: "landscape chart, legend: the glucose line of the chosen day")
    static let legendTypicalDay = NSLocalizedString("home_legendTypicalDay", tableName: filename, bundle: .main, value: "typical day", comment: "landscape chart, legend: the median of the days before")
    static let legendHalfOfDays = NSLocalizedString("home_legendHalfOfDays", tableName: filename, bundle: .main, value: "half of your days", comment: "landscape chart, legend: the band between the 25th and the 75th percentile")
    static let legendMostDays = NSLocalizedString("home_legendMostDays", tableName: filename, bundle: .main, value: "almost all days", comment: "landscape chart, legend: the band between the 5th and the 95th percentile")

    static let noiseAverages = NSLocalizedString("noise_averages", tableName: filename, bundle: .main, value: "Averages", comment: "Sensor noise: title over the noise of the last 30 minutes, 4 hours and 12 hours")
    static let noiseFooter = NSLocalizedString("noise_footer", tableName: filename, bundle: .main, value: "Smaller numbers mean a steadier signal. Noise does not measure how accurate the glucose is.", comment: "Sensor noise: what the numbers mean")
    static let noiseLastHalfHourFormat = NSLocalizedString("noise_lastHalfHourFormat", tableName: filename, bundle: .main, value: "%@ over the last 30 minutes", comment: "Sensor noise: noise with its unit")
    static let noiseLineCaption = NSLocalizedString("noise_lineCaption", tableName: filename, bundle: .main, value: "line: the 30 minutes before each moment", comment: "Sensor noise: what the line of the chart shows")
    static let noisePeakFormat = NSLocalizedString("noise_peakFormat", tableName: filename, bundle: .main, value: "%@, peak", comment: "Sensor noise: time of the noisiest moment on the chart")
    static let noiseMeaningCollecting = NSLocalizedString("noise_meaningCollecting", tableName: filename, bundle: .main, value: "Not enough readings to judge yet.", comment: "Sensor noise: meaning of the state")
    static let noiseMeaningLow = NSLocalizedString("noise_meaningLow", tableName: filename, bundle: .main, value: "The readings run evenly.", comment: "Sensor noise: meaning of the state")
    static let noiseMeaningElevated = NSLocalizedString("noise_meaningElevated", tableName: filename, bundle: .main, value: "The readings jump more than usual.", comment: "Sensor noise: meaning of the state")
    static let noiseMeaningHigh = NSLocalizedString("noise_meaningHigh", tableName: filename, bundle: .main, value: "The readings jump a lot. Check them with a meter.", comment: "Sensor noise: meaning of the state")
    static let noiseMeaningFlatline = NSLocalizedString("noise_meaningFlatline", tableName: filename, bundle: .main, value: "The readings have stopped changing. Check with a meter.", comment: "Sensor noise: meaning of the state")
}
