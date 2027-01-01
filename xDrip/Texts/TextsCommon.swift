import Foundation

// all common texts 
class Texts_Common {
    static private let filename = "Common"

    static let backfilled = NSLocalizedString("common_backfilled", tableName: filename, bundle: .main, value: "Backfilled", comment: "accessibility label for a glucose reading that was added from backfill")

    static let sensorWarmupComplete = NSLocalizedString("common_sensorWarmupComplete", tableName: filename, bundle: .main, value: "Warm-up complete", comment: "Estimated warm-up time has elapsed")
    static let sensorWaitingForReading = NSLocalizedString("common_sensorWaitingForReading", tableName: filename, bundle: .main, value: "Waiting for first reading…", comment: "Waiting for the next sensor report after estimated warm-up")
    static let sensorWarmingUp = NSLocalizedString("common_sensorWarmingUp", tableName: filename, bundle: .main, value: "Sensor warming up", comment: "Live Activity sensor warm-up title")
    static let sensorWarmupUntilFormat = NSLocalizedString("common_sensorWarmupUntilFormat", tableName: filename, bundle: .main, value: "Until %@", comment: "Warm-up completion time; %@ is a localized time")
    
    static let Ok = {
        return NSLocalizedString("common_Ok", tableName: filename, bundle: Bundle.main, value: "OK", comment: "literally 'OK'")
    }()
    
    //common_cancel
    static let Cancel = {
        return NSLocalizedString("common_cancel", tableName: filename, bundle: Bundle.main, value: "Cancel", comment: "literally 'Cancel'")
    }()

    // Actions used when leaving an editor with changes that have not been saved.
    static let unsavedChanges = NSLocalizedString("common_unsavedChanges", tableName: filename, bundle: .main, value: "Unsaved Changes", comment: "title when leaving an editor with unsaved changes")
    static let save = NSLocalizedString("common_save", tableName: filename, bundle: .main, value: "Save", comment: "save editor changes")
    static let discardChanges = NSLocalizedString("common_discardChanges", tableName: filename, bundle: .main, value: "Discard Changes", comment: "leave the editor without saving changes")
    static let back = NSLocalizedString("common_back", tableName: filename, bundle: .main, value: "Back", comment: "accessibility label for the navigation back button")

    static let close = NSLocalizedString("common_close", tableName: filename, bundle: .main, value: "Close", comment: "accessibility label for a button that closes a sheet without discarding changes")

    static let dismiss = {
        return NSLocalizedString(
            "common_dismiss",
            tableName: filename,
            bundle: Bundle.main,
            value: "Dismiss",
            comment: "accessibility label for a dismiss button"
        )
    }()
    
    static let mgdl: String = {
        return NSLocalizedString("common_mgdl", tableName: filename, bundle: Bundle.main, value: "mg/dL", comment: "mg/dL")
    }()

    static let mmol: String = {
        return NSLocalizedString("common_mmol", tableName: filename, bundle: Bundle.main, value: "mmol/L", comment: "mmol/L")
    }()

    static let bloodGlucoseUnit: String = {
        return NSLocalizedString("common_bloodglucoseunit", tableName: filename, bundle: Bundle.main, value: "Blood Glucose Unit", comment: "can be used in several screens, just the words Bloodglucose unit")
    }()
    
    static let bloodGlucoseUnitShort:String = {
        return NSLocalizedString("common_bloodglucoseunit_short", tableName: filename, bundle: Bundle.main, value: "BG Unit", comment: "blood glucose unit in short, for text field title")
    }()
    
    static let password = {
        return NSLocalizedString("common_password", tableName: filename, bundle: Bundle.main, value: "Password", comment: "literally password")
    }()
    
    static let username = {
        return NSLocalizedString("common_username", tableName: filename, bundle: Bundle.main, value: "Username", comment: "literally username")
    }()
    
    static let default0 = {
        return NSLocalizedString("common_default", tableName: filename, bundle: Bundle.main, value: "Default", comment: "literally default, will be the name of default alerttypes that will be created during initial app launch")
    }()

    static let HIGH = {
        return NSLocalizedString("common_high", tableName: filename, bundle: Bundle.main, value: "HIGH", comment: "the word HIGH, in capitals")
    }()
    
    static let LOW = {
        return NSLocalizedString("common_low", tableName: filename, bundle: Bundle.main, value: "LOW", comment: "the word LOW, in capitals")
    }()
    
    static let hourshort = {
        return NSLocalizedString("common_hourshort", tableName: filename, bundle: Bundle.main, value: "h", comment: "literal translation needed")
    }()
    
    static let hour = {
        return NSLocalizedString("common_hour", tableName: filename, bundle: Bundle.main, value: "hour", comment: "literal translation needed")
    }()
    
    static let hours = {
        return NSLocalizedString("common_hours", tableName: filename, bundle: Bundle.main, value: "hours", comment: "literal translation needed")
    }()
    
    static let minuteshort = {
        return NSLocalizedString("common_minuteshort", tableName: filename, bundle: Bundle.main, value: "m", comment: "literal translation needed")
    }()
    
    static let minutes = {
        return NSLocalizedString("common_minutes", tableName: filename, bundle: Bundle.main, value: "mins", comment: "literal translation needed")
    }()
    
    static let minute = {
        return NSLocalizedString("common_minute", tableName: filename, bundle: Bundle.main, value: "min", comment: "literal translation needed")
    }()
    
    static let dayshort = {
        return NSLocalizedString("common_dayshort", tableName: filename, bundle: Bundle.main, value: "d", comment: "literal translation needed")
    }()
    
    static let day = {
        return NSLocalizedString("common_day", tableName: filename, bundle: Bundle.main, value: "day", comment: "literal translation needed")
    }()
    
    static let days = {
        return NSLocalizedString("common_days", tableName: filename, bundle: Bundle.main, value: "days", comment: "literal translation needed")
    }()

    static let landscapeShowAGPChartData = {
        return NSLocalizedString("common_landscape_showAGPChartData", tableName: filename, bundle: Bundle.main, value: "Show AGP chart data:", comment: "Label before the history period picker, which controls only AGP chart data")
    }()

    static func landscapeComparisonDays(_ days: Int) -> String {
        return String(format: NSLocalizedString("common_landscape_comparisonDays", tableName: filename, bundle: Bundle.main, value: "%d days", comment: "number of days in the landscape AGP comparison picker"), days)
    }

    static let landscapeComparisonNone = {
        return NSLocalizedString("common_landscape_comparisonNone", tableName: filename, bundle: Bundle.main, value: "None", comment: "option that disables the AGP baseline in the landscape comparison picker")
    }()
    
    static let today = {
        return NSLocalizedString("common_today", tableName: filename, bundle: Bundle.main, value: "Today", comment: "the word today")
    }()
    
    static let todayshort = {
        return NSLocalizedString("common_todayshort", tableName: filename, bundle: Bundle.main, value: "Today", comment: "the word today")
    }()
    
    static let week = {
        return NSLocalizedString("common_week", tableName: filename, bundle: Bundle.main, value: "week", comment: "literal translation needed")
    }()
    
    static let warning = {
        return NSLocalizedString("warning", tableName: filename, bundle: Bundle.main, value: "Warning!", comment: "literally warning")
    }()
 
    static let update = {
        return NSLocalizedString("update", tableName: filename, bundle: Bundle.main, value: "Edit", comment: "literally update")
    }()

    static let add = {
        return NSLocalizedString("add", tableName: filename, bundle: Bundle.main, value: "Add", comment: "literally add")
    }()
    
    static let yes = {
        return NSLocalizedString("yes", tableName: filename, bundle: Bundle.main, value: "Yes", comment: "literally yes, without capital")
    }()
    
    static let no = {
        return NSLocalizedString("no", tableName: filename, bundle: Bundle.main, value: "No", comment: "literally no, without capital")
    }()
    
    static let red = {
        return NSLocalizedString("red", tableName: filename, bundle: Bundle.main, value: "red", comment: "red")
    }()
    
    static let green = {
        return NSLocalizedString("green", tableName: filename, bundle: Bundle.main, value: "green", comment: "green")
    }()
    
    static let white = {
        return NSLocalizedString("white", tableName: filename, bundle: Bundle.main, value: "white", comment: "white")
    }()
    
    static let yellow = {
        return NSLocalizedString("yellow", tableName: filename, bundle: Bundle.main, value: "yellow", comment: "yellow")
    }()
    
    static let black = {
        return NSLocalizedString("black", tableName: filename, bundle: Bundle.main, value: "black", comment: "black")
    }()
    
    static let name = {
        return NSLocalizedString("name", tableName: filename, bundle: Bundle.main, value: "Name:", comment: "name")
    }()

    static let value = {
        return NSLocalizedString("common_value", tableName: filename, bundle: Bundle.main, value: "Value", comment: "generic value label")
    }()

    static let enterValue = {
        return NSLocalizedString("common_enterValue", tableName: filename, bundle: Bundle.main, value: "Enter Value", comment: "generic label for a row where the user enters a value")
    }()
    
    static let on = {
        return NSLocalizedString("on", tableName: filename, bundle: Bundle.main, value: "On", comment: "on")
    }()

    static let off = {
        return NSLocalizedString("Off", tableName: filename, bundle: Bundle.main, value: "off", comment: "off")
    }()

    static let delete = {
        return NSLocalizedString("Delete", tableName: filename, bundle: Bundle.main, value: "Delete", comment: "Delete")
    }()
    
    static let invalidValue = {
        return NSLocalizedString("invalidValue", tableName: filename, bundle: Bundle.main, value: "Invalid Value", comment: "whenever invalid value is given by user somewhere in a field")
    }()
    
    static let firmware = {
        return NSLocalizedString("firmware", tableName: filename, bundle: Bundle.main, value: "Firmware", comment: "for settings row, literally firmware")
    }()
    
    static let hardware = {
        return NSLocalizedString("hardware", tableName: filename, bundle: Bundle.main, value: "Hardware", comment: "for settings row, literally hardware")
    }()
    
    static let unknown = {
        return NSLocalizedString("unknown", tableName: filename, bundle: Bundle.main, value: "Unknown", comment: "general usage")
    }()
    
    static let sensorStatus = {
        return NSLocalizedString("sensorStatus", tableName: filename, bundle: Bundle.main, value: "Sensor Status", comment: "to show the sensor status")
    }()
    
    static let invalidAccountOrPassword = {
        return NSLocalizedString("invalidAccountOrPassword", tableName: filename, bundle: Bundle.main, value: "Invalid account or password", comment: "Where credentials need to be given, if either account or password is invalid (for the moment only applicable to Dexcom Share")
    }()
    

    static let lowStatistics = {
        return NSLocalizedString("common_statistics_low", tableName: filename, bundle: Bundle.main, value: "Low", comment: "the word low")
    }()
    
    static let inRangeStatistics = {
        return NSLocalizedString("common_statistics_inRange", tableName: filename, bundle: Bundle.main, value: "In Range", comment: "the words in range")
    }()
    
    static let inTightRangeStatistics = {
        return NSLocalizedString("common_statistics_inTightRange", tableName: filename, bundle: Bundle.main, value: "Tight Range", comment: "the words in tight range")
    }()
    
    static let userRangeStatistics = {
        return NSLocalizedString("common_statistics_userRange", tableName: filename, bundle: Bundle.main, value: "User Range", comment: "the words in user range")
    }()
    
    static let highStatistics = {
        return NSLocalizedString("common_statistics_high", tableName: filename, bundle: Bundle.main, value: "High", comment: "the word high")
    }()
    
    static let averageStatistics = {
        return NSLocalizedString("common_statistics_average", tableName: filename, bundle: Bundle.main, value: "Average", comment: "the word average")
    }()
    
    static let cvStatistics = {
        return NSLocalizedString("common_statistics_cv", tableName: filename, bundle: Bundle.main, value: "CV", comment: "coefficient of variation")
    }()

    static let statisticsTitle = {
        return NSLocalizedString("common_statistics_title", tableName: filename, bundle: Bundle.main, value: "Statistics", comment: "statistics tab title")
    }()

    static let statisticsPeriod = {
        return NSLocalizedString("common_statistics_period", tableName: filename, bundle: Bundle.main, value: "Period", comment: "statistics period picker title")
    }()

    static let statisticsDates = {
        return NSLocalizedString("common_statistics_dates", tableName: filename, bundle: Bundle.main, value: "Dates", comment: "chip and title of the custom date range")
    }()

    static let statisticsDaysCount = {
        return NSLocalizedString("common_statistics_days_count", tableName: filename, bundle: Bundle.main, value: "Days: %ld", comment: "number of days in the chosen date range")
    }()

    static let statisticsTimePerDay = {
        return NSLocalizedString("common_statistics_time_per_day", tableName: filename, bundle: Bundle.main, value: "Average time per day", comment: "what the durations under the percentages are")
    }()

    static let statisticsTimeSoFar = {
        return NSLocalizedString("common_statistics_time_so_far", tableName: filename, bundle: Bundle.main, value: "Time so far today", comment: "what the durations are for the running day")
    }()

    static let statisticsReadingsCover = {
        return NSLocalizedString("common_statistics_readings_cover", tableName: filename, bundle: Bundle.main, value: "Readings cover %@ of the day", comment: "time with readings in one day")
    }()

    static let statisticsDurationHoursMinutes = {
        return NSLocalizedString("common_statistics_duration_hours_minutes", tableName: filename, bundle: Bundle.main, value: "%ld h %ld min", comment: "duration in hours and minutes")
    }()

    static let statisticsDurationHours = {
        return NSLocalizedString("common_statistics_duration_hours", tableName: filename, bundle: Bundle.main, value: "%ld h", comment: "duration in whole hours")
    }()

    static let statisticsDurationMinutes = {
        return NSLocalizedString("common_statistics_duration_minutes", tableName: filename, bundle: Bundle.main, value: "%ld min", comment: "duration under one hour")
    }()

    static let statisticsCalendar = {
        return NSLocalizedString("common_statistics_calendar", tableName: filename, bundle: Bundle.main, value: "Day by day", comment: "calendar of days shaded by time in range")
    }()

    static let statisticsCalendarFooter = {
        return NSLocalizedString("common_statistics_calendar_footer", tableName: filename, bundle: Bundle.main, value: "Colour shows time in range (%@). Tap a day for its chart.", comment: "footer of the day calendar")
    }()

    static let statisticsDayChart = {
        return NSLocalizedString("common_statistics_day_chart", tableName: filename, bundle: Bundle.main, value: "Day chart", comment: "glucose chart of one day")
    }()

    static let statisticsDaily = {
        return NSLocalizedString("common_statistics_daily", tableName: filename, bundle: Bundle.main, value: "Daily", comment: "statistics daily section tab")
    }()

    static let statisticsReport = {
        return NSLocalizedString("common_statistics_report", tableName: filename, bundle: Bundle.main, value: "Report", comment: "statistics report section tab")
    }()

    static let statisticsTimeInRange = {
        return NSLocalizedString("common_statistics_timeInRange", tableName: filename, bundle: Bundle.main, value: "Time in Range", comment: "statistics time in range title")
    }()

    static let statisticsTimeInTightRange = {
        return NSLocalizedString("common_statistics_timeInTightRange", tableName: filename, bundle: Bundle.main, value: "Time in Tight Range", comment: "statistics time in tight range title")
    }()

    static let statisticsAverageGlucose = {
        return NSLocalizedString("common_statistics_averageGlucose", tableName: filename, bundle: Bundle.main, value: "Average Glucose", comment: "statistics average glucose chart title")
    }()

    static let a1cStatistics = {
        return NSLocalizedString("common_statistics_a1c", tableName: filename, bundle: Bundle.main, value: "HbA1c", comment: "phrase HbA1c")
    }()

    static let statisticsEstimatedA1c = {
        NSLocalizedString("common_statistics_estimatedA1c", tableName: filename, bundle: Bundle.main, value: "Estimated HbA1c", comment: "estimated HbA1c option and summary detail")
    }()

    static let statisticsGMI = {
        return NSLocalizedString("common_statistics_gmi", tableName: filename, bundle: Bundle.main, value: "GMI", comment: "glucose management indicator abbreviation")
    }()

    static let statisticsCGMEstimate = {
        return NSLocalizedString("common_statistics_cgmEstimate", tableName: filename, bundle: Bundle.main, value: "CGM estimate", comment: "statistics GMI detail")
    }()

    static let statisticsTargetLessThanOrEqual = {
        return NSLocalizedString("common_statistics_targetLessThanOrEqual", tableName: filename, bundle: Bundle.main, value: "Target <=%@", comment: "statistics target less than or equal to value")
    }()

    static let statisticsTargetGreaterThanOrEqual = {
        return NSLocalizedString("common_statistics_targetGreaterThanOrEqual", tableName: filename, bundle: Bundle.main, value: "Target >=%@", comment: "statistics target greater than or equal to value")
    }()

    static let statisticsAmbulatoryGlucoseProfile = {
        return NSLocalizedString("common_statistics_ambulatoryGlucoseProfile", tableName: filename, bundle: Bundle.main, value: "Ambulatory Glucose Profile", comment: "statistics AGP chart title")
    }()

    static let statisticsInsufficientAGPData = {
        return NSLocalizedString("common_statistics_insufficientAGPData", tableName: filename, bundle: Bundle.main, value: "Insufficient data for AGP percentile chart", comment: "statistics AGP empty chart message")
    }()

    static let statisticsWaitingForGlucoseData = {
        return NSLocalizedString("common_statistics_waitingForGlucoseData", tableName: filename, bundle: Bundle.main, value: "Waiting for glucose data...", comment: "statistics AGP chart message while no glucose readings are available")
    }()

    static let statisticsInsufficientData = {
        return NSLocalizedString("common_statistics_insufficientData", tableName: filename, bundle: Bundle.main, value: "Insufficient data", comment: "statistics chart empty message")
    }()

    static let statisticsEstimatedA1cTrend = {
        return NSLocalizedString("common_statistics_estimatedA1cTrend", tableName: filename, bundle: Bundle.main, value: "Estimated HbA1c trend", comment: "statistics estimated HbA1c trend chart title")
    }()

    static let statisticsGMITrend = {
        return NSLocalizedString("common_statistics_gmiTrend", tableName: filename, bundle: Bundle.main, value: "GMI trend", comment: "statistics GMI trend chart title")
    }()

    static let statisticsThreeDay = {
        return NSLocalizedString("common_statistics_threeDay", tableName: filename, bundle: Bundle.main, value: "3-day", comment: "three-day GMI trend interval")
    }()

    static let statisticsWeekly = {
        return NSLocalizedString("common_statistics_weekly", tableName: filename, bundle: Bundle.main, value: "Weekly", comment: "weekly GMI trend interval")
    }()

    static let statisticsCVTrend = {
        return NSLocalizedString("common_statistics_cvTrend", tableName: filename, bundle: Bundle.main, value: "CV trend", comment: "statistics coefficient of variation trend chart title")
    }()

    static let statisticsDailyPattern = {
        return NSLocalizedString("common_statistics_dailyPattern", tableName: filename, bundle: Bundle.main, value: "Daily Pattern", comment: "statistics daily pattern chart title")
    }()

    static let statisticsDayParts = {
        return NSLocalizedString("common_statistics_dayParts", tableName: filename, bundle: Bundle.main, value: "Time of day, in range", comment: "statistics day parts card title")
    }()

    static let statisticsInsights = {
        return NSLocalizedString("common_statistics_insights", tableName: filename, bundle: Bundle.main, value: "What stands out", comment: "statistics card title: conclusions, recurring lows/highs and the rise after meals")
    }()

    static let statisticsInsightsFooter = {
        return NSLocalizedString("common_statistics_insightsFooter", tableName: filename, bundle: Bundle.main, value: "Counted from your readings and logged carbs in this period; something to look at, not a diagnosis.", comment: "statistics insights footer")
    }()

    static let statisticsRecurringLows = {
        return NSLocalizedString("common_statistics_recurringLows", tableName: filename, bundle: Bundle.main, value: "Lows starting between %@ and %@ on %ld days", comment: "statistics pattern: low episodes starting in the same two hours on several days")
    }()

    static let statisticsRecurringHighs = {
        return NSLocalizedString("common_statistics_recurringHighs", tableName: filename, bundle: Bundle.main, value: "Very highs starting between %@ and %@ on %ld days", comment: "statistics pattern: very high episodes starting in the same two hours on several days")
    }()

    static let statisticsRiseAfterBreakfast = {
        return NSLocalizedString("common_statistics_riseAfterBreakfast", tableName: filename, bundle: Bundle.main, value: "After breakfast glucose rose by %@ on average (%ld meals)", comment: "statistics pattern: average rise after breakfast")
    }()

    static let statisticsRiseAfterLunch = {
        return NSLocalizedString("common_statistics_riseAfterLunch", tableName: filename, bundle: Bundle.main, value: "After lunch glucose rose by %@ on average (%ld meals)", comment: "statistics pattern: average rise after lunch")
    }()

    static let statisticsRiseAfterDinner = {
        return NSLocalizedString("common_statistics_riseAfterDinner", tableName: filename, bundle: Bundle.main, value: "After dinner glucose rose by %@ on average (%ld meals)", comment: "statistics pattern: average rise after dinner")
    }()

    static let statisticsWeekdays = {
        return NSLocalizedString("common_statistics_weekdays", tableName: filename, bundle: Bundle.main, value: "Days of the week", comment: "statistics card title: figures per day of the week")
    }()

    static let statisticsWeekdaysFooter = {
        return NSLocalizedString("common_statistics_weekdaysFooter", tableName: filename, bundle: Bundle.main, value: "In bold: the day with the most time in range.", comment: "statistics weekdays footer")
    }()

    static let statisticsEpisodes = {
        return NSLocalizedString("common_statistics_episodes", tableName: filename, bundle: Bundle.main, value: "Low and high episodes", comment: "statistics card and list title: low and high glucose episodes")
    }()

    static let statisticsEpisodesLows = {
        return NSLocalizedString("common_statistics_episodesLows", tableName: filename, bundle: Bundle.main, value: "Lows", comment: "statistics episodes column title: low episodes")
    }()

    static let statisticsEpisodesHighs = {
        return NSLocalizedString("common_statistics_episodesHighs", tableName: filename, bundle: Bundle.main, value: "Highs", comment: "statistics episodes column title: high episodes")
    }()

    static let statisticsEpisodesFooter = {
        return NSLocalizedString("common_statistics_episodesFooter", tableName: filename, bundle: Bundle.main, value: "An episode is glucose below %@ or above %@ for 15 minutes or more.", comment: "statistics episodes footer: low limit and high limit with unit")
    }()

    static let statisticsEpisodesNone = {
        return NSLocalizedString("common_statistics_episodesNone", tableName: filename, bundle: Bundle.main, value: "None", comment: "statistics episodes: no episode of this kind")
    }()

    static let statisticsEpisodesBelow = {
        return NSLocalizedString("common_statistics_episodesBelow", tableName: filename, bundle: Bundle.main, value: "%ld below %@", comment: "statistics episodes: how many lows went past the very low limit")
    }()

    static let statisticsEpisodesAbove = {
        return NSLocalizedString("common_statistics_episodesAbove", tableName: filename, bundle: Bundle.main, value: "%ld above %@", comment: "statistics episodes: how many highs went past the very high limit")
    }()

    static let statisticsEpisodesPerDay = {
        return NSLocalizedString("common_statistics_episodesPerDay", tableName: filename, bundle: Bundle.main, value: "Per day", comment: "statistics episodes: average count per day")
    }()

    static let statisticsEpisodesLongest = {
        return NSLocalizedString("common_statistics_episodesLongest", tableName: filename, bundle: Bundle.main, value: "Longest", comment: "statistics episodes: longest length")
    }()

    static let statisticsEpisodesTotal = {
        return NSLocalizedString("common_statistics_episodesTotal", tableName: filename, bundle: Bundle.main, value: "In total", comment: "statistics episodes: summed length")
    }()

    static let statisticsEpisodesShowAll = {
        return NSLocalizedString("common_statistics_episodesShowAll", tableName: filename, bundle: Bundle.main, value: "Show all (%ld)", comment: "statistics episodes button")
    }()

    static let statisticsFindingGaps = {
        return NSLocalizedString("common_statistics_findingGaps", tableName: filename, bundle: Bundle.main, value: "The sensor data covers %@ of the period, so the figures may be off.", comment: "statistics insight: little data")
    }()

    static let statisticsFindingSevereLows = {
        return NSLocalizedString("common_statistics_findingSevereLows", tableName: filename, bundle: Bundle.main, value: "Lows below %1$@: %2$ld. All low episodes together took %3$@.", comment: "statistics insight: very low episodes, their count and the time in all low episodes")
    }()

    static let statisticsFindingLongHighs = {
        return NSLocalizedString("common_statistics_findingLongHighs", tableName: filename, bundle: Bundle.main, value: "The longest high lasted %1$@ (high episodes: %2$ld).", comment: "statistics insight: long high episodes")
    }()

    static let statisticsFindingDayPartHigh = {
        return NSLocalizedString("common_statistics_findingDayPartHigh", tableName: filename, bundle: Bundle.main, value: "%1$@: %2$@ on average, %3$@ above the period's average.", comment: "statistics insight: part of the day, its average glucose and the difference")
    }()

    static let statisticsFindingDayPartLow = {
        return NSLocalizedString("common_statistics_findingDayPartLow", tableName: filename, bundle: Bundle.main, value: "%1$@: %2$@ on average, %3$@ below the period's average.", comment: "statistics insight: part of the day, its average glucose and the difference")
    }()

    static let statisticsFindingNightDrift = {
        return NSLocalizedString("common_statistics_findingNightDrift", tableName: filename, bundle: Bundle.main, value: "Nights run higher than days: %1$@ from 00:00 to 06:00, %2$@ from 10:00 to 19:00.", comment: "statistics insight: night higher than day")
    }()

    static let statisticsFindingTrendUp = {
        return NSLocalizedString("common_statistics_findingTrendUp", tableName: filename, bundle: Bundle.main, value: "Time in range is %1$ld points up on the period before, which had %2$@.", comment: "statistics insight: time in range rose")
    }()

    static let statisticsFindingTrendDown = {
        return NSLocalizedString("common_statistics_findingTrendDown", tableName: filename, bundle: Bundle.main, value: "Time in range is %1$ld points down on the period before, which had %2$@.", comment: "statistics insight: time in range fell")
    }()

    static let statisticsFindingSteady = {
        return NSLocalizedString("common_statistics_findingSteady", tableName: filename, bundle: Bundle.main, value: "All %1$ld days had at least %2$@ time in range.", comment: "statistics insight: every day in range")
    }()

    static let statisticsFindingUneven = {
        return NSLocalizedString("common_statistics_findingUneven", tableName: filename, bundle: Bundle.main, value: "Days with less than %1$@ in range: %2$ld of %3$ld.", comment: "statistics insight: several rough days")
    }()

    static let statisticsFindingVariability = {
        return NSLocalizedString("common_statistics_findingVariability", tableName: filename, bundle: Bundle.main, value: "Glucose swings a lot: variability (CV) %1$@, above the %2$@ target.", comment: "statistics insight: high variability")
    }()

    static let statisticsFindingOnTarget = {
        return NSLocalizedString("common_statistics_findingOnTarget", tableName: filename, bundle: Bundle.main, value: "On target: %1$@ in range with variability (CV) of %2$@.", comment: "statistics insight: everything fine")
    }()

    static let statisticsArrangeCards = {
        return NSLocalizedString("common_statistics_arrangeCards", tableName: filename, bundle: Bundle.main, value: "Arrange cards", comment: "button and title: choose and order the statistics cards")
    }()

    static let statisticsCardsReset = {
        return NSLocalizedString("common_statistics_cardsReset", tableName: filename, bundle: Bundle.main, value: "Reset to default", comment: "button: default order of the statistics cards")
    }()

    static let statisticsCardsFooter = {
        return NSLocalizedString("common_statistics_cardsFooter", tableName: filename, bundle: Bundle.main, value: "Drag to reorder; turn a card off to hide it.", comment: "arrange cards footer")
    }()

    static let statisticsSummaryFigures = {
        return NSLocalizedString("common_statistics_summaryFigures", tableName: filename, bundle: Bundle.main, value: "Average, GMI, CV, data capture", comment: "name of the card with the main figures")
    }()

    static let statisticsAdvancedMetrics = {
        return NSLocalizedString("common_statistics_advancedMetrics", tableName: filename, bundle: Bundle.main, value: "Advanced metrics", comment: "name of the advanced metrics cards")
    }()

    static let statisticsTrendCharts = {
        return NSLocalizedString("common_statistics_trendCharts", tableName: filename, bundle: Bundle.main, value: "Trend charts", comment: "name of the trend chart cards")
    }()

    static let statisticsSkinTemperature = {
        return NSLocalizedString("common_statistics_skinTemperature", tableName: filename, bundle: Bundle.main, value: "Skin temperature", comment: "statistics card title: the temperature a Sibionics sensor measures")
    }()

    static let statisticsSkinTemperatureFooter = {
        return NSLocalizedString("common_statistics_skinTemperatureFooter", tableName: filename, bundle: Bundle.main, value: "Measured by the sensor over the last 48 hours. For information only: it does not change your readings.", comment: "statistics skin temperature footer")
    }()

    static let statisticsSensorAccuracy = {
        return NSLocalizedString("common_statistics_sensorAccuracy", tableName: filename, bundle: Bundle.main, value: "Sensor accuracy", comment: "statistics card title: how close the sensor is to blood glucose checks")
    }()

    static let statisticsSensorAccuracyFooter = {
        return NSLocalizedString("common_statistics_sensorAccuracyFooter", tableName: filename, bundle: Bundle.main, value: "Each blood glucose check is compared with the reading shown about 10 minutes later, because glucose in the tissue trails the blood. Checks you also entered as a calibration are left out. A few checks are only a rough guide.", comment: "statistics sensor accuracy footer")
    }()

    static let statisticsAccuracyMard = {
        return NSLocalizedString("common_statistics_accuracyMard", tableName: filename, bundle: Bundle.main, value: "MARD", comment: "statistics accuracy: mean absolute relative difference, the usual abbreviation")
    }()

    static let statisticsAccuracyMeanDifference = {
        return NSLocalizedString("common_statistics_accuracyMeanDifference", tableName: filename, bundle: Bundle.main, value: "Mean difference", comment: "statistics accuracy: mean absolute difference between sensor and blood glucose check")
    }()

    static let statisticsAccuracyBias = {
        return NSLocalizedString("common_statistics_accuracyBias", tableName: filename, bundle: Bundle.main, value: "Bias", comment: "statistics accuracy: average signed difference, negative when the sensor reads lower")
    }()

    static let statisticsAccuracyWithin1515 = {
        return NSLocalizedString("common_statistics_accuracyWithin1515", tableName: filename, bundle: Bundle.main, value: "Within 15/15", comment: "statistics accuracy: share of readings within 15 mg/dL or 15 percent of the check")
    }()

    static let statisticsAccuracyWithin2020 = {
        return NSLocalizedString("common_statistics_accuracyWithin2020", tableName: filename, bundle: Bundle.main, value: "Within 20/20", comment: "statistics accuracy: share of readings within 20 mg/dL or 20 percent of the check")
    }()

    static let statisticsAccuracyChecks = {
        return NSLocalizedString("common_statistics_accuracyChecks", tableName: filename, bundle: Bundle.main, value: "Checks", comment: "statistics accuracy: number of blood glucose checks compared")
    }()

    static let statisticsAccuracyCount = {
        return NSLocalizedString("common_statistics_accuracyCount", tableName: filename, bundle: Bundle.main, value: "%ld checks", comment: "statistics accuracy: number of checks of one sensor")
    }()

    static let statisticsAccuracyTendencyLow = {
        return NSLocalizedString("common_statistics_accuracyTendencyLow", tableName: filename, bundle: Bundle.main, value: "The sensor mostly reads lower than the meter.", comment: "statistics accuracy: errors mostly negative")
    }()

    static let statisticsAccuracyTendencyHigh = {
        return NSLocalizedString("common_statistics_accuracyTendencyHigh", tableName: filename, bundle: Bundle.main, value: "The sensor mostly reads higher than the meter.", comment: "statistics accuracy: errors mostly positive")
    }()

    static let statisticsAccuracyTendencyBalanced = {
        return NSLocalizedString("common_statistics_accuracyTendencyBalanced", tableName: filename, bundle: Bundle.main, value: "Errors go both ways: no consistent bias.", comment: "statistics accuracy: errors balanced")
    }()

    static let statisticsAccuracyUsedForCalibration = {
        return NSLocalizedString("common_statistics_accuracyUsedForCalibration", tableName: filename, bundle: Bundle.main, value: "%ld checks were also entered as calibrations and are left out.", comment: "statistics accuracy: checks left out because they were calibrations")
    }()

    static let statisticsAccuracyNoReading = {
        return NSLocalizedString("common_statistics_accuracyNoReading", tableName: filename, bundle: Bundle.main, value: "%ld checks have no sensor reading about 10 minutes later.", comment: "statistics accuracy: checks with no reading to compare with")
    }()

    static let statisticsAccuracyNoUsableChecks = {
        return NSLocalizedString("common_statistics_accuracyNoUsableChecks", tableName: filename, bundle: Bundle.main, value: "No blood glucose check could be compared with a reading yet.", comment: "statistics accuracy: nothing to show")
    }()

    static let statisticsAccuracySensorFallback = {
        return NSLocalizedString("common_statistics_accuracySensorFallback", tableName: filename, bundle: Bundle.main, value: "Sensor", comment: "statistics accuracy: name of a sensor with no remembered source")
    }()

    static let statisticsComparisonTitle = {
        return NSLocalizedString("common_statistics_comparisonTitle", tableName: filename, bundle: Bundle.main, value: "Compared with the previous %ld days", comment: "statistics card title: this period against the period of the same length before it")
    }()

    static let statisticsComparisonBefore = {
        return NSLocalizedString("common_statistics_comparisonBefore", tableName: filename, bundle: Bundle.main, value: "Before: %@", comment: "statistics comparison: the value of the period before")
    }()

    static let statisticsComparisonFooter = {
        return NSLocalizedString("common_statistics_comparisonFooter", tableName: filename, bundle: Bundle.main, value: "The period just before this one, counted the same way. A change of a few points can be ordinary day-to-day variation.", comment: "statistics comparison footer")
    }()

    static let statisticsRiskTitle = {
        return NSLocalizedString("common_statistics_riskTitle", tableName: filename, bundle: Bundle.main, value: "Glycemia Risk Index", comment: "statistics card title: GRI with LBGI and HBGI")
    }()

    static let statisticsGriZone = {
        return NSLocalizedString("common_statistics_griZone", tableName: filename, bundle: Bundle.main, value: "Zone %@", comment: "statistics GRI zone letter")
    }()

    static let statisticsGriZoneLowest = {
        return NSLocalizedString("common_statistics_griZoneLowest", tableName: filename, bundle: Bundle.main, value: "Zone %@ · lowest risk", comment: "statistics GRI zone A")
    }()

    static let statisticsGriZoneHighest = {
        return NSLocalizedString("common_statistics_griZoneHighest", tableName: filename, bundle: Bundle.main, value: "Zone %@ · highest risk", comment: "statistics GRI zone E")
    }()

    static let statisticsGriComponents = {
        return NSLocalizedString("common_statistics_griComponents", tableName: filename, bundle: Bundle.main, value: "Lows %@ · Highs %@", comment: "statistics GRI: how many points come from lows and from highs")
    }()

    static let statisticsRiskFooter = {
        return NSLocalizedString("common_statistics_riskFooter", tableName: filename, bundle: Bundle.main, value: "GRI is one score for the whole period, counted on the consensus limits of 54, 70, 180 and 250 mg/dL (3.0, 3.9, 10.0 and 13.9 mmol/L): lows weigh about three times as much as highs. Zones A to E run in steps of 20 points, lower is better. LBGI and HBGI weigh each reading by how far it is from the range, so depth counts for more than the number of lows or highs. The words beside the numbers are rough guides, not a diagnosis.", comment: "statistics risk index footer")
    }()

    static let statisticsRiskMinimal = {
        return NSLocalizedString("common_statistics_riskMinimal", tableName: filename, bundle: Bundle.main, value: "Minimal", comment: "statistics risk word")
    }()

    static let statisticsRiskLow = {
        return NSLocalizedString("common_statistics_riskLow", tableName: filename, bundle: Bundle.main, value: "Low", comment: "statistics risk word")
    }()

    static let statisticsRiskModerate = {
        return NSLocalizedString("common_statistics_riskModerate", tableName: filename, bundle: Bundle.main, value: "Moderate", comment: "statistics risk word")
    }()

    static let statisticsRiskHigh = {
        return NSLocalizedString("common_statistics_riskHigh", tableName: filename, bundle: Bundle.main, value: "High", comment: "statistics risk word")
    }()

    static let statisticsVariabilityTitle = {
        return NSLocalizedString("common_statistics_variabilityTitle", tableName: filename, bundle: Bundle.main, value: "Variability and spread", comment: "statistics card title: GVI, MAGE, day to day, dawn rise and the like")
    }()

    static let statisticsVariabilityFooter = {
        return NSLocalizedString("common_statistics_variabilityFooter", tableName: filename, bundle: Bundle.main, value: "GVI combines the spread of the readings with how fast they change. MAGE is the average size of swings larger than one standard deviation. Day to day compares each reading with the same time the day before; a low number means your days repeat. Dawn rise is the median climb from the overnight low to the morning peak. PGS (personal glycemic state) is your average with how sure it is. IQR is the spread of the middle half of the readings. The words beside the numbers are rough guides, not a diagnosis.", comment: "statistics variability footer")
    }()

    static let statisticsLevelVeryStable = {
        return NSLocalizedString("common_statistics_levelVeryStable", tableName: filename, bundle: Bundle.main, value: "Very stable", comment: "statistics variability word")
    }()

    static let statisticsLevelStable = {
        return NSLocalizedString("common_statistics_levelStable", tableName: filename, bundle: Bundle.main, value: "Stable", comment: "statistics variability word")
    }()

    static let statisticsLevelModerate = {
        return NSLocalizedString("common_statistics_levelModerate", tableName: filename, bundle: Bundle.main, value: "Moderate", comment: "statistics variability word")
    }()

    static let statisticsLevelUnstable = {
        return NSLocalizedString("common_statistics_levelUnstable", tableName: filename, bundle: Bundle.main, value: "Unstable", comment: "statistics variability word")
    }()

    static let statisticsStateElevated = {
        return NSLocalizedString("common_statistics_stateElevated", tableName: filename, bundle: Bundle.main, value: "Elevated", comment: "statistics personal glycemic state: average above range")
    }()

    static let statisticsStateLow = {
        return NSLocalizedString("common_statistics_stateLow", tableName: filename, bundle: Bundle.main, value: "Low", comment: "statistics personal glycemic state: average below range")
    }()

    static let statisticsNone = {
        return NSLocalizedString("common_statistics_none", tableName: filename, bundle: Bundle.main, value: "None", comment: "statistics: nothing to report")
    }()

    static let statisticsMedian = {
        return NSLocalizedString("common_statistics_median", tableName: filename, bundle: Bundle.main, value: "Median", comment: "statistics: median glucose")
    }()

    static let statisticsMedianDetail = {
        return NSLocalizedString("common_statistics_medianDetail", tableName: filename, bundle: Bundle.main, value: "Middle half %@ to %@", comment: "statistics median: range of the middle half of the readings")
    }()

    static let statisticsIqrDetail = {
        return NSLocalizedString("common_statistics_iqrDetail", tableName: filename, bundle: Bundle.main, value: "Spread of the middle half", comment: "statistics interquartile range detail")
    }()

    static let statisticsDayToDay = {
        return NSLocalizedString("common_statistics_dayToDay", tableName: filename, bundle: Bundle.main, value: "Day to day", comment: "statistics MODD title")
    }()

    static let statisticsDawnRise = {
        return NSLocalizedString("common_statistics_dawnRise", tableName: filename, bundle: Bundle.main, value: "Dawn rise", comment: "statistics dawn phenomenon title")
    }()

    static let statisticsDawnRiseDetail = {
        return NSLocalizedString("common_statistics_dawnRiseDetail", tableName: filename, bundle: Bundle.main, value: "Overnight low to morning peak", comment: "statistics dawn rise detail")
    }()

    static let statisticsBestStreak = {
        return NSLocalizedString("common_statistics_bestStreak", tableName: filename, bundle: Bundle.main, value: "Best streak", comment: "statistics longest run of days in range")
    }()

    static let statisticsBestStreakDetail = {
        return NSLocalizedString("common_statistics_bestStreakDetail", tableName: filename, bundle: Bundle.main, value: "days in a row with 70% or more in range", comment: "statistics best streak detail")
    }()

    static let statisticsPgsConfidence = {
        return NSLocalizedString("common_statistics_pgsConfidence", tableName: filename, bundle: Bundle.main, value: "Confidence %@", comment: "statistics personal glycemic state detail")
    }()

    static let statisticsMinimum = {
        return NSLocalizedString("common_statistics_minimum", tableName: filename, bundle: Bundle.main, value: "Min", comment: "statistics: lowest value, short")
    }()

    static let statisticsMaximum = {
        return NSLocalizedString("common_statistics_maximum", tableName: filename, bundle: Bundle.main, value: "Max", comment: "statistics: highest value, short")
    }()

    static let statisticsDayPartsNoData = {
        return NSLocalizedString("common_statistics_dayPartsNoData", tableName: filename, bundle: Bundle.main, value: "No readings at these hours.", comment: "statistics day parts without data")
    }()

    static let statisticsVeryHigh = {
        return NSLocalizedString("common_statistics_veryHigh", tableName: filename, bundle: Bundle.main, value: "Very high", comment: "statistics very high band")
    }()

    static let statisticsVeryLow = {
        return NSLocalizedString("common_statistics_veryLow", tableName: filename, bundle: Bundle.main, value: "Very low", comment: "statistics very low band")
    }()

    static let statisticsNight = {
        return NSLocalizedString("common_statistics_night", tableName: filename, bundle: Bundle.main, value: "Night", comment: "statistics block 00:00-06:00")
    }()

    static let statisticsMorning = {
        return NSLocalizedString("common_statistics_morning", tableName: filename, bundle: Bundle.main, value: "Morning", comment: "statistics block 06:00-12:00")
    }()

    static let statisticsAfternoon = {
        return NSLocalizedString("common_statistics_afternoon", tableName: filename, bundle: Bundle.main, value: "Afternoon", comment: "statistics block 12:00-18:00")
    }()

    static let statisticsEvening = {
        return NSLocalizedString("common_statistics_evening", tableName: filename, bundle: Bundle.main, value: "Evening", comment: "statistics block 18:00-24:00")
    }()

    static let statisticsAverageFormat = {
        return NSLocalizedString("common_statistics_averageFormat", tableName: filename, bundle: Bundle.main, value: "Average %@", comment: "statistics average value format")
    }()

    /// The caller supplies the clinical range in the report's selected units.
    static func statisticsDailyPatternFooter(range: String) -> String {
        let format = NSLocalizedString("common_statistics_dailyPatternFooter", tableName: filename, bundle: Bundle.main, value: "Bars show daily percentage in %@ range. The dashed line marks the 70%% clinical target.", comment: "statistics daily pattern chart footer; %@ is the glucose range with units")
        return String(format: format, range)
    }

    static let statisticsAverageTDD = {
        return NSLocalizedString("common_statistics_averageTDD", tableName: filename, bundle: Bundle.main, value: "Average TDD", comment: "statistics AID average total daily dose title")
    }()

    static let statisticsAverageCarbs = {
        return NSLocalizedString("common_statistics_averageCarbs", tableName: filename, bundle: Bundle.main, value: "Average Carbs", comment: "statistics AID average carbohydrates title")
    }()

    static let reportPeriodFooter = {
        return NSLocalizedString("common_report_periodFooter", tableName: filename, bundle: Bundle.main, value: "90 days is recommended for a clinical CGM report.", comment: "report settings period recommendation footer")
    }()

    static let statisticsTempBasalDelta = {
        return NSLocalizedString("common_statistics_tempBasalDelta", tableName: filename, bundle: Bundle.main, value: "Temp Basal Delta", comment: "statistics temp basal delta chart label")
    }()

    static let statisticsDailySummary = {
        return NSLocalizedString("common_statistics_dailySummary", tableName: filename, bundle: Bundle.main, value: "Daily Summary", comment: "statistics daily summary section title")
    }()

    static let statisticsBestDay = {
        return NSLocalizedString("common_statistics_bestDay", tableName: filename, bundle: Bundle.main, value: "Best Day", comment: "statistics best day tile title")
    }()

    static let statisticsMostLow = {
        return NSLocalizedString("common_statistics_mostLow", tableName: filename, bundle: Bundle.main, value: "Most Low", comment: "statistics most low day tile title")
    }()

    static let statisticsMostHigh = {
        return NSLocalizedString("common_statistics_mostHigh", tableName: filename, bundle: Bundle.main, value: "Most High", comment: "statistics most high day tile title")
    }()

    static let statisticsNoDataTitle = {
        return NSLocalizedString("common_statistics_noDataTitle", tableName: filename, bundle: Bundle.main, value: "No Statistics Available", comment: "statistics empty state title")
    }()

    static let statisticsNoDataMessage = {
        return NSLocalizedString("common_statistics_noDataMessage", tableName: filename, bundle: Bundle.main, value: "There is not enough stored CGM data for this period.", comment: "statistics empty state message")
    }()

    static let reportGenerateTitle = {
        return NSLocalizedString("common_report_generateTitle", tableName: filename, bundle: Bundle.main, value: "Generate Report", comment: "generate report screen title and button")
    }()

    static let reportGeneratingStatus = {
        return NSLocalizedString("common_report_generatingStatus", tableName: filename, bundle: Bundle.main, value: "Generating clinical report...", comment: "generate report progress message")
    }()

    static let reportGenerationFailedTitle = {
        return NSLocalizedString("common_report_generationFailedTitle", tableName: filename, bundle: Bundle.main, value: "Report generation failed", comment: "generate report failure alert title")
    }()

    static let reportPatientName = {
        return NSLocalizedString("common_report_patientName", tableName: filename, bundle: Bundle.main, value: "Patient Name", comment: "generate report patient name row")
    }()

    static let reportPatientNamePlaceholder = {
        return NSLocalizedString("common_report_patientNamePlaceholder", tableName: filename, bundle: Bundle.main, value: "Patient name", comment: "generate report patient name placeholder")
    }()

    static let reportPatientID = {
        return NSLocalizedString("common_report_patientID", tableName: filename, bundle: Bundle.main, value: "Patient ID", comment: "generate report patient id row")
    }()

    static let reportPatientIDPlaceholder = {
        return NSLocalizedString("common_report_patientIDPlaceholder", tableName: filename, bundle: Bundle.main, value: "Medical record / patient ID", comment: "generate report patient id placeholder")
    }()

    static let reportNotSet = {
        return NSLocalizedString("common_report_notSet", tableName: filename, bundle: Bundle.main, value: "Not Set", comment: "generate report unset row placeholder")
    }()

    static let reportPatientSection = {
        return NSLocalizedString("common_report_patientSection", tableName: filename, bundle: Bundle.main, value: "Patient", comment: "generate report patient section title")
    }()

    static let reportPatientFooter = {
        return NSLocalizedString("common_report_patientFooter", tableName: filename, bundle: Bundle.main, value: "Patient details are stored locally on this device and printed in the report header.", comment: "generate report patient section footer")
    }()

    static let reportPaperSize = {
        return NSLocalizedString("common_report_paperSize", tableName: filename, bundle: Bundle.main, value: "Paper Size", comment: "generate report paper size row and screen title")
    }()

    static let reportLanguage = {
        return NSLocalizedString("common_report_language", tableName: filename, bundle: Bundle.main, value: "Language", comment: "generate report language row and screen title")
    }()

    static let reportPasswordToOpen = {
        return NSLocalizedString("common_report_passwordToOpen", tableName: filename, bundle: Bundle.main, value: "Password to Open", comment: "generate report password row and screen title")
    }()

    static let reportNone = {
        return NSLocalizedString("common_report_none", tableName: filename, bundle: Bundle.main, value: "None", comment: "generate report none placeholder")
    }()

    static let reportSectionsFooter = {
        return NSLocalizedString("common_report_sectionsFooter", tableName: filename, bundle: Bundle.main, value: "The summary with the AGP chart is always included.", comment: "generate report: optional pages footer")
    }()

    static let reportSectionLastSevenDays = {
        return NSLocalizedString("common_report_sectionLastSevenDays", tableName: filename, bundle: Bundle.main, value: "Last 7 days", comment: "generate report page toggle: day-by-day glucose of the last week")
    }()

    static let reportSectionDailySummary = {
        return NSLocalizedString("common_report_sectionDailySummary", tableName: filename, bundle: Bundle.main, value: "Daily summary and trends", comment: "generate report page toggle: daily summary and trends")
    }()

    static let reportSectionPatterns = {
        return NSLocalizedString("common_report_sectionPatterns", tableName: filename, bundle: Bundle.main, value: "Patterns and episodes", comment: "generate report page toggle: episodes, days of the week and insights")
    }()

    static let reportSectionEveryDay = {
        return NSLocalizedString("common_report_sectionEveryDay", tableName: filename, bundle: Bundle.main, value: "Chart of every day (up to 90)", comment: "generate report page toggle: one small chart per day")
    }()

    static let reportSectionDataTables = {
        return NSLocalizedString("common_report_sectionDataTables", tableName: filename, bundle: Bundle.main, value: "Data tables", comment: "generate report page toggle: hourly table, limits and daily log")
    }()

    static let reportSectionInsulinDelivery = {
        return NSLocalizedString("common_report_sectionInsulinDelivery", tableName: filename, bundle: Bundle.main, value: "Looping data", comment: "generate report page toggle: automated insulin delivery page")
    }()

    static let reportWillBePasswordProtected = {
        return NSLocalizedString("common_report_willBePasswordProtected", tableName: filename, bundle: Bundle.main, value: "Report will be password protected", comment: "generate report password enabled status")
    }()

    static let reportWillNotBePasswordProtected = {
        return NSLocalizedString("common_report_willNotBePasswordProtected", tableName: filename, bundle: Bundle.main, value: "Report will not be password protected", comment: "generate report password disabled status")
    }()

    static let reportPasswordFieldPlaceholder = {
        return NSLocalizedString("common_report_passwordFieldPlaceholder", tableName: filename, bundle: Bundle.main, value: "Password to open PDF", comment: "generate report password field placeholder")
    }()

    static let reportPasswordConfirmationPlaceholder = {
        return NSLocalizedString("common_report_passwordConfirmationPlaceholder", tableName: filename, bundle: Bundle.main, value: "Enter password again", comment: "generate report confirm password field placeholder")
    }()

    static let reportPasswordFooter = {
        return NSLocalizedString("common_report_passwordFooter", tableName: filename, bundle: Bundle.main, value: "This password is only used for the next generated PDF and is not stored.", comment: "generate report password editor footer")
    }()

    static let reportUnableToPrepareTitle = {
        return NSLocalizedString("common_report_unableToPrepareTitle", tableName: filename, bundle: Bundle.main, value: "Unable to prepare report", comment: "report preview share preparation failure title")
    }()

    static let reportShareAccessibility = {
        return NSLocalizedString("common_report_shareAccessibility", tableName: filename, bundle: Bundle.main, value: "Share Report", comment: "report preview share button accessibility label")
    }()

    static let csvExport = {
        return NSLocalizedString("common_csv_export", tableName: filename, bundle: Bundle.main, value: "Export to CSV", comment: "CSV export row, screen title and button")
    }()

    static let csvFrom = {
        return NSLocalizedString("common_csv_from", tableName: filename, bundle: Bundle.main, value: "From", comment: "CSV export first day")
    }()

    static let csvTo = {
        return NSLocalizedString("common_csv_to", tableName: filename, bundle: Bundle.main, value: "To", comment: "CSV export last day")
    }()

    static let csvFooter = {
        return NSLocalizedString("common_csv_footer", tableName: filename, bundle: Bundle.main, value: "Glucose readings, treatments and calibrations as spreadsheet files.", comment: "CSV export footer")
    }()

    static let csvNoData = {
        return NSLocalizedString("common_csv_noData", tableName: filename, bundle: Bundle.main, value: "There is no data for these days.", comment: "CSV export found nothing")
    }()

    static let csvDate = {
        return NSLocalizedString("common_csv_date", tableName: filename, bundle: Bundle.main, value: "Date", comment: "CSV column")
    }()

    static let csvTime = {
        return NSLocalizedString("common_csv_time", tableName: filename, bundle: Bundle.main, value: "Time", comment: "CSV column")
    }()

    static let csvGlucoseColumnFormat = {
        return NSLocalizedString("common_csv_glucoseColumnFormat", tableName: filename, bundle: Bundle.main, value: "Glucose (%@)", comment: "CSV column, %@ is the unit")
    }()

    static let csvType = {
        return NSLocalizedString("common_csv_type", tableName: filename, bundle: Bundle.main, value: "Type", comment: "CSV column")
    }()

    static let csvValue = {
        return NSLocalizedString("common_csv_value", tableName: filename, bundle: Bundle.main, value: "Value", comment: "CSV column")
    }()

    static let csvUnit = {
        return NSLocalizedString("common_csv_unit", tableName: filename, bundle: Bundle.main, value: "Unit", comment: "CSV column")
    }()

    static let csvDuration = {
        return NSLocalizedString("common_csv_duration", tableName: filename, bundle: Bundle.main, value: "Duration (min)", comment: "CSV column")
    }()

    static let csvNotes = {
        return NSLocalizedString("common_csv_notes", tableName: filename, bundle: Bundle.main, value: "Notes", comment: "CSV column")
    }()

    static let csvSource = {
        return NSLocalizedString("common_csv_source", tableName: filename, bundle: Bundle.main, value: "Source", comment: "CSV column: what entered the treatment")
    }()

    static let csvUTCOffset = {
        return NSLocalizedString("common_csv_utcOffset", tableName: filename, bundle: Bundle.main, value: "UTC offset", comment: "CSV column")
    }()

    static let csvRawColumnFormat = {
        return NSLocalizedString("common_csv_rawColumnFormat", tableName: filename, bundle: Bundle.main, value: "Raw value (%@)", comment: "CSV export: column of the sensor value before calibration, with the unit")
    }()

    static let csvCalibratedColumnFormat = {
        return NSLocalizedString("common_csv_calibratedColumnFormat", tableName: filename, bundle: Bundle.main, value: "Calibrated (%@)", comment: "CSV export: column of the value after calibration, with the unit")
    }()

    static let csvMeterColumnFormat = {
        return NSLocalizedString("common_csv_meterColumnFormat", tableName: filename, bundle: Bundle.main, value: "Fingerstick (%@)", comment: "CSV export: column of the entered fingerstick value, with the unit")
    }()

    static let csvSensorColumnFormat = {
        return NSLocalizedString("common_csv_sensorColumnFormat", tableName: filename, bundle: Bundle.main, value: "Sensor value (%@)", comment: "CSV export: column of the sensor value at a calibration, with the unit")
    }()

    static let csvSlope = {
        return NSLocalizedString("common_csv_slope", tableName: filename, bundle: Bundle.main, value: "Slope", comment: "CSV export: column of the calibration slope")
    }()

    static let csvInterceptColumnFormat = {
        return NSLocalizedString("common_csv_interceptColumnFormat", tableName: filename, bundle: Bundle.main, value: "Intercept (%@)", comment: "CSV export: column of the calibration intercept, with the unit")
    }()

    static let reportPeriodTitleFormat = {
        return NSLocalizedString("common_report_periodTitleFormat", tableName: filename, bundle: Bundle.main, value: "%d day Report", comment: "report preview title without patient, parameter is report period days")
    }()

    static let reportPatientPeriodTitleFormat = {
        return NSLocalizedString("common_report_patientPeriodTitleFormat", tableName: filename, bundle: Bundle.main, value: "%@'s %@", comment: "report preview title with patient and period title")
    }()

    static let reportPasswordProtectionOpenError = {
        return NSLocalizedString("common_report_passwordProtectionOpenError", tableName: filename, bundle: Bundle.main, value: "The report PDF could not be opened for password protection.", comment: "report preview password protection source PDF open error")
    }()

    static let reportPasswordProtectionWriteError = {
        return NSLocalizedString("common_report_passwordProtectionWriteError", tableName: filename, bundle: Bundle.main, value: "The password-protected report PDF could not be created.", comment: "report preview password protection write error")
    }()
    
    static let dontShowAgain = {
        return NSLocalizedString("common_dontshowagain", tableName: filename, bundle: Bundle.main, value: "Don't Show Again", comment: "don't show again")
    }()
    
    // use the feature name from the surrounding screen or section for these switches
    static let enable = {
        return NSLocalizedString("common_enable", tableName: filename, bundle: Bundle.main, value: "Enable", comment: "switch title when the surrounding screen or section identifies the feature")
    }()

    static let enabled = {
        return NSLocalizedString("common_enabled", tableName: filename, bundle: Bundle.main, value: "Enabled", comment: "enabled")
    }()
    
    static let disabled = {
        return NSLocalizedString("common_disabled", tableName: filename, bundle: Bundle.main, value: "Disabled", comment: "disabled")
    }()
    
    static let notRequired = {
        return NSLocalizedString("common_notRequired", tableName: filename, bundle: Bundle.main, value: "Not required", comment: "not required")
    }()
    
    static let next = {
        return NSLocalizedString("common_next", tableName: filename, bundle: Bundle.main, value: "Next", comment: "next")
    }()
    
    static let checking = {
        return NSLocalizedString("common_checking", tableName: filename, bundle: Bundle.main, value: "Checking...", comment: "checking")
    }()
    
    static let notAvailable = {
        return NSLocalizedString("common_notAvailable", tableName: filename, bundle: Bundle.main, value: "Not Available", comment: "not available")
    }()

    /// Widgets and Live Activity; %@ is the time of the reading.
    static let lastReadingAtFormat = NSLocalizedString("common_lastReadingAtFormat", tableName: filename, bundle: .main, value: "Last reading at %@", comment: "Widget and Live Activity footer with the time of the last reading")

    /// Follower data source that reads a shared calendar.
    static let sharedCalendar = NSLocalizedString("common_sharedCalendar", tableName: filename, bundle: .main, value: "Shared Calendar", comment: "Follower data source name")

    static let calendar = NSLocalizedString("common_calendar", tableName: filename, bundle: .main, value: "Calendar", comment: "Short follower data source name")

    /// Follower data source that asks an address the person typed.
    static let jsonAddress = NSLocalizedString("common_jsonAddress", tableName: filename, bundle: .main, value: "JSON Address", comment: "Follower data source name")

    static let noDataAvailable = NSLocalizedString("common_noDataAvailable", tableName: filename, bundle: .main, value: "No Data Available", comment: "Widget family without content")

    static let more = NSLocalizedString("common_more", tableName: filename, bundle: .main, value: "More", comment: "accessibility label of a menu with further actions")
    static let previousDay = NSLocalizedString("common_previousDay", tableName: filename, bundle: .main, value: "Previous day", comment: "accessibility label of the button that goes a day back")
    static let nextDay = NSLocalizedString("common_nextDay", tableName: filename, bundle: .main, value: "Next day", comment: "accessibility label of the button that goes a day forward")

    static let statisticsShortDays = NSLocalizedString("common_statistics_shortDays", tableName: filename, bundle: .main, value: "%ldd", comment: "statistics period, as short as possible: 7 days")
    static let statisticsMore = NSLocalizedString("common_statistics_more", tableName: filename, bundle: .main, value: "More", comment: "statistics: menu with arranging the cards and help")
    static let statisticsCVTarget = NSLocalizedString("common_statistics_cvTarget", tableName: filename, bundle: .main, value: "CV, target up to %@", comment: "statistics tile: coefficient of variation and its target")
    static let statisticsChangeFromPreviousDays = NSLocalizedString("common_statistics_changeFromPreviousDays", tableName: filename, bundle: .main, value: "%@ pp vs the %ld days before", comment: "statistics: change of the time in range in percentage points, like +5, against the same number of days before")
    static let statisticsChangeFromPreviousPeriod = NSLocalizedString("common_statistics_changeFromPreviousPeriod", tableName: filename, bundle: .main, value: "%@ pp vs the period before", comment: "statistics: change of the time in range in percentage points, like +5, against the period before")

    static let landscapeComparisonWithout = NSLocalizedString("common_landscape_comparisonWithout", tableName: filename, bundle: .main, value: "off", comment: "landscape chart, the first of the comparison periods: no typical day")

    static let statisticsEpisodesTitle = NSLocalizedString("common_statistics_screen_episodes", tableName: filename, bundle: .main, value: "Episodes", comment: "statistics: title of the screen with every low and high episode")
    static let statisticsEpisodesMap = NSLocalizedString("common_statistics_screen_map", tableName: filename, bundle: .main, value: "When they happen", comment: "statistics episodes: title of the map, a row is a day, a bar an episode at its time of day")
    static let statisticsEpisodesLastDaysFormat = NSLocalizedString("common_statistics_screen_lastDaysFormat", tableName: filename, bundle: .main, value: "last %ld days", comment: "statistics episodes: the map shows only the last days of a longer period; %ld is the number of days")
    static let statisticsEpisodesMapNoteFormat = NSLocalizedString("common_statistics_screen_mapNoteFormat", tableName: filename, bundle: .main, value: "A row is a day, a bar is an episode. Outlined: below %@ or above %@.", comment: "statistics episodes: note under the map; %@ are the very low and very high limits with the unit")
    static let statisticsEpisodesAllFormat = NSLocalizedString("common_statistics_screen_allFormat", tableName: filename, bundle: .main, value: "All %ld", comment: "statistics episodes filter; %ld is the count")
    static let statisticsEpisodesLowsFormat = NSLocalizedString("common_statistics_screen_lowsFormat", tableName: filename, bundle: .main, value: "Lows %ld", comment: "statistics episodes filter; %ld is the count")
    static let statisticsEpisodesHighsFormat = NSLocalizedString("common_statistics_screen_highsFormat", tableName: filename, bundle: .main, value: "Highs %ld", comment: "statistics episodes filter; %ld is the count")
    static let statisticsEpisodesLongFormat = NSLocalizedString("common_statistics_screen_longFormat", tableName: filename, bundle: .main, value: "An hour or more %ld", comment: "statistics episodes filter: episodes of an hour or more; %ld is the count")
    static let statisticsEpisodesLowsMostlyFormat = NSLocalizedString("common_statistics_screen_lowsMostlyFormat", tableName: filename, bundle: .main, value: "Lows mostly %@", comment: "statistics episodes: most lows start in these hours; %@ is 04:00–08:00")
    static let statisticsEpisodesHighsMostlyFormat = NSLocalizedString("common_statistics_screen_highsMostlyFormat", tableName: filename, bundle: .main, value: "Highs mostly %@", comment: "statistics episodes: most highs start in these hours; %@ is 16:00–20:00")
    static let statisticsEpisodesCountFormat = NSLocalizedString("common_statistics_screen_countFormat", tableName: filename, bundle: .main, value: "%1$ld in %2$ld days, typically %3$@", comment: "statistics episodes: how many, in how many days, and the median length")
    static let statisticsYesterday = NSLocalizedString("common_statistics_screen_yesterday", tableName: filename, bundle: .main, value: "Yesterday", comment: "the word yesterday, as a heading over a day's episodes")
    static let statisticsEpisodeLowFormat = NSLocalizedString("common_statistics_screen_lowAtFormat", tableName: filename, bundle: .main, value: "%@, low", comment: "statistics: one low episode; %@ is its start time")
    static let statisticsEpisodeHighFormat = NSLocalizedString("common_statistics_screen_highAtFormat", tableName: filename, bundle: .main, value: "%@, high", comment: "statistics: one high episode; %@ is its start time")
    static let statisticsEpisodeAfterMealFormat = NSLocalizedString("common_statistics_screen_afterMealFormat", tableName: filename, bundle: .main, value: "after a meal of %@", comment: "statistics: a high episode that began within three hours after carbs; %@ is the amount with its unit")
    static let statisticsDayTitle = NSLocalizedString("common_statistics_screen_day", tableName: filename, bundle: .main, value: "Day", comment: "statistics: title of the sheet with one day")
    static let statisticsDayInRange = NSLocalizedString("common_statistics_screen_inRange", tableName: filename, bundle: .main, value: "in range", comment: "statistics day: under the big percentage of time in range")
    static let statisticsDayEpisodes = NSLocalizedString("common_statistics_screen_dayEpisodes", tableName: filename, bundle: .main, value: "Episodes of the day", comment: "statistics day: section title")
    static let statisticsDayTotals = NSLocalizedString("common_statistics_screen_dayTotals", tableName: filename, bundle: .main, value: "In the day", comment: "statistics day: section title over the totals of carbs, boluses and basal insulin")
    static let statisticsDayCarbs = NSLocalizedString("common_statistics_screen_carbs", tableName: filename, bundle: .main, value: "carbs", comment: "statistics day: under the day's total of carbs")
    static let statisticsDayBoluses = NSLocalizedString("common_statistics_screen_boluses", tableName: filename, bundle: .main, value: "boluses", comment: "statistics day: under the day's total of bolus insulin")
    static let statisticsDayBasal = NSLocalizedString("common_statistics_screen_basal", tableName: filename, bundle: .main, value: "basal", comment: "statistics day: under the day's total of basal insulin")
    static let statisticsDayEntries = NSLocalizedString("common_statistics_screen_entries", tableName: filename, bundle: .main, value: "Entries of this day", comment: "statistics day: button that opens the treatments of the day")
    static let statisticsDayEmpty = NSLocalizedString("common_statistics_screen_noReadings", tableName: filename, bundle: .main, value: "No readings on this day.", comment: "statistics day: shown in place of the figures")

    static let reportExplain = NSLocalizedString("common_report_screen_explain", tableName: filename, bundle: .main, value: "About the report", comment: "report setup: title of the explanation behind the question mark")
    static let reportFor = NSLocalizedString("common_report_screen_for", tableName: filename, bundle: .main, value: "Who the report is for", comment: "report setup: accessibility name of the choice between the doctor's report and the short one")
    static let reportForDoctor = NSLocalizedString("common_report_screen_forDoctor", tableName: filename, bundle: .main, value: "For the doctor", comment: "report setup: the full clinical report")
    static let reportForMe = NSLocalizedString("common_report_screen_forMe", tableName: filename, bundle: .main, value: "For me", comment: "report setup: the short one-page report for the user")
    static let reportDays = NSLocalizedString("common_report_screen_days", tableName: filename, bundle: .main, value: "How many days", comment: "report setup: title over the periods 7, 14, 30…")
    static let reportGrayPeriods = NSLocalizedString("common_report_screen_grayPeriods", tableName: filename, bundle: .main, value: "There are not enough readings for the gray periods.", comment: "report setup: some periods cannot be chosen")
    static let reportWhatToAdd = NSLocalizedString("common_report_screen_whatToAdd", tableName: filename, bundle: .main, value: "What to add", comment: "report setup: title over the optional sections")
    static let reportSummaryAlways = NSLocalizedString("common_report_screen_summaryAlways", tableName: filename, bundle: .main, value: "the summary is always there", comment: "report setup: beside the title of the optional sections")
    static let reportPagesFormat = NSLocalizedString("common_report_screen_pagesFormat", tableName: filename, bundle: .main, value: "%ld p.", comment: "report: number of pages, short; %ld is the count")
    static let reportUpToPagesFormat = NSLocalizedString("common_report_screen_upToPagesFormat", tableName: filename, bundle: .main, value: "up to %ld p.", comment: "report: at most this many pages, short; %ld is the count")
    static let reportDetails = NSLocalizedString("common_report_screen_details", tableName: filename, bundle: .main, value: "Name, paper, language, password", comment: "report setup: row that opens these options")
    static let reportNoName = NSLocalizedString("common_report_screen_noName", tableName: filename, bundle: .main, value: "no name", comment: "report setup: no patient name is set")
    static let reportWithPassword = NSLocalizedString("common_report_screen_withPassword", tableName: filename, bundle: .main, value: "with a password", comment: "report setup: the shared PDF will have a password")
    static let reportWithoutPassword = NSLocalizedString("common_report_screen_withoutPassword", tableName: filename, bundle: .main, value: "no password", comment: "report setup: the shared PDF will have no password")
    static let reportGeneratePagesFormat = NSLocalizedString("common_report_screen_generateFormat", tableName: filename, bundle: .main, value: "Create PDF, %@", comment: "report setup button; %@ is the number of pages")
    static let reportPageSummary = NSLocalizedString("common_report_screen_pageSummary", tableName: filename, bundle: .main, value: "Summary, AGP", comment: "report setup: caption of a small page")
    static let reportPageSevenDays = NSLocalizedString("common_report_screen_pageSevenDays", tableName: filename, bundle: .main, value: "7 days", comment: "report setup: caption of a small page")
    static let reportPageDays = NSLocalizedString("common_report_screen_pageDays", tableName: filename, bundle: .main, value: "Daily summary", comment: "report setup: caption of a small page")
    static let reportPagePatterns = NSLocalizedString("common_report_screen_pagePatterns", tableName: filename, bundle: .main, value: "Patterns", comment: "report setup: caption of a small page")
    static let reportPageEveryDay = NSLocalizedString("common_report_screen_pageEveryDay", tableName: filename, bundle: .main, value: "Every day", comment: "report setup: caption of a small page")
    static let reportPageTables = NSLocalizedString("common_report_screen_pageTables", tableName: filename, bundle: .main, value: "Tables", comment: "report setup: caption of a small page")
    static let reportPageLoop = NSLocalizedString("common_report_screen_pageLoop", tableName: filename, bundle: .main, value: "Loop", comment: "report setup: caption of a small page")
    static let reportPagePersonal = NSLocalizedString("common_report_screen_pagePersonal", tableName: filename, bundle: .main, value: "One page", comment: "report setup: caption of the short report for the user")
    static let reportWhereItGoes = NSLocalizedString("common_report_screen_whereItGoes", tableName: filename, bundle: .main, value: "The PDF is made on this phone and goes only where you send it.", comment: "report setup: explanation")
    static let reportReadyTitle = NSLocalizedString("common_report_screen_ready", tableName: filename, bundle: .main, value: "The report is ready", comment: "title of the screen with the finished report")
    static let reportPageOfFormat = NSLocalizedString("common_report_screen_pageOfFormat", tableName: filename, bundle: .main, value: "page %1$ld of %2$ld", comment: "finished report: the page that shows")
    static let reportFullScreen = NSLocalizedString("common_report_screen_fullScreen", tableName: filename, bundle: .main, value: "Full screen", comment: "finished report: opens all pages")
    static let reportAnyoneCanOpen = NSLocalizedString("common_report_screen_anyone", tableName: filename, bundle: .main, value: "No password: anyone who gets the file can open it", comment: "finished report")
    static let reportSharedWithPassword = NSLocalizedString("common_report_screen_sharedWithPassword", tableName: filename, bundle: .main, value: "The file you share opens with the password", comment: "finished report")
    static let reportShare = NSLocalizedString("common_report_screen_share", tableName: filename, bundle: .main, value: "Share", comment: "finished report button")
    static let reportPrint = NSLocalizedString("common_report_screen_print", tableName: filename, bundle: .main, value: "Print", comment: "finished report button")
    static let reportAddPassword = NSLocalizedString("common_report_screen_addPassword", tableName: filename, bundle: .main, value: "Add a password", comment: "finished report button")
    static let reportChangePassword = NSLocalizedString("common_report_screen_changePassword", tableName: filename, bundle: .main, value: "Change the password", comment: "finished report button")
    static let reportChangeSections = NSLocalizedString("common_report_screen_changeSections", tableName: filename, bundle: .main, value: "Change the sections", comment: "finished report: back to the setup")
}
