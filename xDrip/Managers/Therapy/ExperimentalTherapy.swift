//
//  ExperimentalTherapy.swift
//  xdrip
//
//  Experimental features ported from JugglucoNG (GPL-3.0, see THIRD_PARTY_NOTICES.md):
//  - glucose prediction: `data/prediction/GlucosePredictionKernel.kt` and the treatment model in
//    `data/prediction/GlucosePrediction.kt`;
//  - insulin action curves: `data/journal/JournalInsulinCurveCatalogue.kt` and the generated
//    curves in `data/journal/JournalModels.kt`;
//  - insulin activity on the chart: `ui/InsulinActivityStack.kt`.
//
//  Everything here is plain arithmetic over value types, so it can be tested without Core Data.
//

import Foundation
import CoreBluetooth
import CoreData
import SwiftUI

// MARK: - Settings

/// How the main chart draws glucose readings.
enum ExperimentalGlucoseChartStyle: Int, CaseIterable {
    /// One dot per reading (xDrip's own style).
    case points = 0
    /// A connected line, broken at gaps, as in JugglucoNG.
    case line = 1
}

extension GlucoseChartExperimentalPlots {
    /// The chosen chart style alone, for app charts with no forecast or insulin layers: the Home
    /// mini chart, the Statistics day chart, the alarm screen, the alarm thumbnail and Siri's chart.
    static func styleOnly(_ style: ExperimentalGlucoseChartStyle) -> GlucoseChartExperimentalPlots {
        styleOnly(drawsGlucoseAsLine: style == .line)
    }
}

/// When power saving applies: never, always (except while charging), or automatically while iOS Low
/// Power Mode is on or the battery is low.
enum ExperimentalPowerSavingMode: Int, CaseIterable {
    case off = 0
    case on = 1
    case automatic = 2
}

/// Power saving: spends less battery on what can wait, never on readings or alarms. While it
/// applies, uploads take one reading per five minutes, the Live Activity and widgets refresh at
/// most every five minutes (at once when glucose leaves the target range), the Home chart redraws
/// its forecast and insulin every five minutes, and the adaptive prediction relearns only while
/// charging. Nothing is saved while the phone charges.
enum ExperimentalPowerSaving {
    static let interval: TimeInterval = 5 * 60
    /// Automatic mode saves at or below this battery level.
    static let automaticBatteryLevel: Float = 0.25

    private static let lock = NSLock()
    private static var cachedBattery: (level: Float, charging: Bool)?

    /// The battery level (0...1, nil when unknown) and whether it charges. UIDevice is read on the
    /// main thread; other threads get the last value read there.
    static func battery() -> (level: Float?, charging: Bool) {
        if Thread.isMainThread {
            let device = UIDevice.current
            if !device.isBatteryMonitoringEnabled { device.isBatteryMonitoringEnabled = true }
            let snapshot = (level: device.batteryLevel, charging: device.batteryState == .charging || device.batteryState == .full)
            lock.lock()
            cachedBattery = snapshot
            lock.unlock()
        }
        lock.lock()
        defer { lock.unlock() }
        guard let cached = cachedBattery else { return (nil, false) }
        return (cached.level >= 0 ? cached.level : nil, cached.charging)
    }

    static func isActive(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.experimentalPowerSavingMode != .off else { return false }
        let battery = battery()
        return isActive(mode: defaults.experimentalPowerSavingMode, lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                        batteryLevel: battery.level, charging: battery.charging)
    }

    static func isActive(mode: ExperimentalPowerSavingMode, lowPowerMode: Bool, batteryLevel: Float?, charging: Bool) -> Bool {
        guard !charging else { return false }
        switch mode {
        case .off: return false
        case .on: return true
        case .automatic: return lowPowerMode || (batteryLevel.map { $0 <= automaticBatteryLevel } ?? false)
        }
    }

    /// Whether `surface` may refresh now: always outside power saving; while saving, at once when
    /// `urgent`, else once per `interval`. A refresh that is allowed is remembered.
    static func allowsRefresh(_ surface: String, urgent: Bool, now: Date = Date(), defaults: UserDefaults = .standard) -> Bool {
        let key = "experimentalPowerSavingLastRefresh." + surface
        guard isActive(defaults: defaults) else {
            defaults.removeObject(forKey: key)
            return true
        }
        if !urgent, let last = defaults.object(forKey: key) as? Date, now.timeIntervalSince(last) < interval - 10 { return false }
        defaults.set(now, forKey: key)
        return true
    }

    /// Glucose outside the target range always refreshes at once.
    static func isUrgent(mgDl: Double?, defaults: UserDefaults = .standard) -> Bool {
        guard let mgDl, mgDl > 0 else { return false }
        return mgDl <= defaults.lowMarkValue || mgDl >= defaults.highMarkValue
    }
}

/// The experimental features that only show more or check more, turned on together from
/// Settings → Experimental features → Recommended set. Alarms, dose hints, uploads, the chart
/// style and anything that locks or silences are left alone.
enum ExperimentalRecommendedSet {
    static func apply(defaults: UserDefaults = .standard) {
        defaults.experimentalPredictionEnabled = true
        defaults.experimentalPredictionAdaptive = true
        defaults.experimentalPredictionAccuracyEnabled = true
        defaults.experimentalPredictionBlend = true
        defaults.experimentalPredictionRange = true
        defaults.experimentalPredictedLowEvidence = true
        defaults.experimentalInsulinsEnabled = true
        defaults.experimentalChartCursorEnabled = true
        defaults.experimentalUncertaintyRibbonEnabled = true
        defaults.experimentalPowerSavingMode = .automatic
    }

    static func isApplied(defaults: UserDefaults = .standard) -> Bool {
        defaults.experimentalPredictionEnabled && defaults.experimentalPredictionAdaptive && defaults.experimentalPredictionAccuracyEnabled
            && defaults.experimentalPredictionBlend && defaults.experimentalPredictionRange && defaults.experimentalPredictedLowEvidence
            && defaults.experimentalInsulinsEnabled && defaults.experimentalChartCursorEnabled && defaults.experimentalUncertaintyRibbonEnabled
            && defaults.experimentalPowerSavingMode == .automatic
    }
}

/// JugglucoNG `ManagedSensorStatusPolicy.resolveLifecycleSummary`: the sensor card's "day N / T".
/// The lifetime is rounded to the nearest whole day (a Libre 2 Plus's 15 days + 12 hours reads
/// 16, 14 days + 12 hours reads 15); the day counts whole days used, where the time used is the
/// lifetime minus the remaining whole hours, so the day turns over up to an hour early, as there.
enum SensorDayCounter {
    static func days(ageMinutes: Double, lifetimeDays: Double) -> (day: Int, total: Int)? {
        guard ageMinutes.isFinite, lifetimeDays.isFinite, lifetimeDays > 0 else { return nil }
        let totalMinutes = max(lifetimeDays * 1440, 1)
        let total = max(Int(((totalMinutes + 720) / 1440).rounded(.down)), 1)
        let remainingHours = (max(totalMinutes - ageMinutes, 0) / 60).rounded(.down)
        let used = min(max(totalMinutes - remainingHours * 60, 0), totalMinutes)
        let day = min(max(Int((used / 1440).rounded(.down)) + 1, 1), total)
        return (day, total)
    }
}

extension UserDefaults {
    /// Home shows the sensor's age as JugglucoNG's "day N / T" instead of days and hours. Off by default.
    var experimentalSensorDayCounter: Bool {
        get { bool(forKey: "experimentalSensorDayCounter") }
        set { set(newValue, forKey: "experimentalSensorDayCounter") }
    }
}

/// Prediction horizons offered in Settings. JugglucoNG clamps the horizon to 30...360 minutes.
enum ExperimentalPredictionHorizon {
    static let choices = [60, 90, 120, 180, 240]
    static let defaultMinutes = 120
}

extension UserDefaults {
    private enum ExperimentalKey {
        static let chartStyle = "experimentalGlucoseChartStyle"
        static let chartCursor = "experimentalChartCursorEnabled"
        static let chartExtremes = "experimentalChartExtremesEnabled"
        static let chartEventMarks = "experimentalChartEventMarksEnabled"
        static let glucoseDotScale = "experimentalGlucoseDotScale"
        static let chartDateJump = "experimentalChartDateJumpEnabled"
        static let homeQuickLog = "experimentalHomeQuickLogEnabled"
        static let uncertaintyRibbon = "experimentalUncertaintyRibbonEnabled"
        static let predictionEnabled = "experimentalPredictionEnabled"
        static let predictionHorizon = "experimentalPredictionHorizonMinutes"
        static let predictionMomentum = "experimentalPredictionTrendMomentum"
        static let predictionAdaptive = "experimentalPredictionAdaptive"
        static let powerSavingMode = "experimentalPowerSavingMode"
        static let predictedLowEvidence = "experimentalPredictedLowEvidence"
        static let doseHintsEnabled = "experimentalDoseHintsEnabled"
        static let doseTarget = "experimentalDoseTargetMgDl"
        static let doseHintInRange = "experimentalDoseHintCorrectInRange"
        static let doseCalculator = "experimentalDoseCalculatorEnabled"
        static let uncoveredInsulinWarning = "experimentalUncoveredInsulinWarningEnabled"
        static let uncoveredInsulinNoCarbs = "experimentalUncoveredInsulinWarningWithoutCarbs"
        static let muteHighWhileFalling = "experimentalMuteHighWhileFalling"
        static let smartAlerting = "experimentalSmartAlerting"
        static let signalRestored = "experimentalSignalRestoredNotification"
        static let snoozeEndsWhenResolved = "experimentalSnoozeEndsWhenResolved"
        static let trendAlertOncePerEpisode = "experimentalTrendAlertOncePerEpisode"
        static let trendAlertEpisodes = "experimentalTrendAlertEpisodes"
        static let deltaRunCount = "experimentalDeltaRunCount"
        static let sameDirectionMinutes = "experimentalSameDirectionSuppressionMinutes"
        static let sameDirectionLastFired = "experimentalSameDirectionLastFired"
        static let predictionCarbRatio = "experimentalPredictionCarbRatio"
        static let predictionSensitivity = "experimentalPredictionInsulinSensitivityMgDl"
        static let predictionAbsorption = "experimentalPredictionCarbAbsorption"
        static let insulinsEnabled = "experimentalInsulinsEnabled"
        static let bolusInsulin = "experimentalBolusInsulin"
        static let basalInsulin = "experimentalBasalInsulin"
    }

    var experimentalGlucoseChartStyle: ExperimentalGlucoseChartStyle {
        get { ExperimentalGlucoseChartStyle(rawValue: integer(forKey: ExperimentalKey.chartStyle)) ?? .points }
        set { set(newValue.rawValue, forKey: ExperimentalKey.chartStyle) }
    }

    /// JugglucoNG's chart cursor: touch the glucose line, or hold anywhere, to read a moment. On by
    /// default because it only adds a way to look at the chart.
    var experimentalChartCursorEnabled: Bool {
        get { object(forKey: ExperimentalKey.chartCursor) as? Bool ?? true }
        set { set(newValue, forKey: ExperimentalKey.chartCursor) }
    }

    /// Glucy's lowest and highest value of the chart's window. On by default, as in Glucy: it only reads the chart.
    var experimentalChartExtremesEnabled: Bool {
        get { object(forKey: ExperimentalKey.chartExtremes) as? Bool ?? true }
        set { set(newValue, forKey: ExperimentalKey.chartExtremes) }
    }

    /// Glucy's marks of workouts, sensor starts and site changes on the chart. On by default, as in Glucy: they only
    /// draw what is already logged. `GlucoseChartView` reads the same key.
    var experimentalChartEventMarksEnabled: Bool {
        get { object(forKey: ExperimentalKey.chartEventMarks) as? Bool ?? true }
        set { set(newValue, forKey: ExperimentalKey.chartEventMarks) }
    }

    /// Glucy's button on the chart that jumps to a day. `RootHomeView` reads the same key.
    var experimentalChartDateJumpEnabled: Bool {
        get { object(forKey: ExperimentalKey.chartDateJump) as? Bool ?? true }
        set { set(newValue, forKey: ExperimentalKey.chartDateJump) }
    }

    /// Glucy's quick log button over the chart. `RootHomeView` reads the same key.
    var experimentalHomeQuickLogEnabled: Bool {
        get { object(forKey: ExperimentalKey.homeQuickLog) as? Bool ?? true }
        set { set(newValue, forKey: ExperimentalKey.homeQuickLog) }
    }

    /// Glucy's size of the glucose dots on the main chart, a factor of their diameter. `GlucoseChartView` reads the
    /// same key.
    var experimentalGlucoseDotScale: Double {
        get { GlucoseDotScale.clamped(object(forKey: ExperimentalKey.glucoseDotScale) as? Double) }
        set { set(GlucoseDotScale.clamped(newValue), forKey: ExperimentalKey.glucoseDotScale) }
    }

    /// JugglucoNG's uncertainty ribbon (`glucose_uncertainty_ribbon`, on by default there too): only
    /// readings of an estimator with an interval (Sibionics Adaptive V2) have one.
    var experimentalUncertaintyRibbonEnabled: Bool {
        get { object(forKey: ExperimentalKey.uncertaintyRibbon) as? Bool ?? true }
        set { set(newValue, forKey: ExperimentalKey.uncertaintyRibbon) }
    }

    /// Off by default here: JugglucoNG enables it, but in xDrip it is an experimental feature.
    var experimentalPredictionEnabled: Bool {
        get { bool(forKey: ExperimentalKey.predictionEnabled) }
        set { set(newValue, forKey: ExperimentalKey.predictionEnabled) }
    }

    var experimentalPredictionHorizonMinutes: Int {
        get {
            let stored = integer(forKey: ExperimentalKey.predictionHorizon)
            return ExperimentalPredictionHorizon.choices.contains(stored) ? stored : ExperimentalPredictionHorizon.defaultMinutes
        }
        set { set(newValue, forKey: ExperimentalKey.predictionHorizon) }
    }

    /// JugglucoNG `DEFAULT_PREDICTION_TREND_MOMENTUM = true`.
    var experimentalPredictionTrendMomentum: Bool {
        get { object(forKey: ExperimentalKey.predictionMomentum) == nil || bool(forKey: ExperimentalKey.predictionMomentum) }
        set { set(newValue, forKey: ExperimentalKey.predictionMomentum) }
    }

    /// JugglucoNG "Consider IOB and recent glucose" for the predicted low alert. Off by default.
    var experimentalPredictedLowEvidence: Bool {
        get { bool(forKey: ExperimentalKey.predictedLowEvidence) }
        set { set(newValue, forKey: ExperimentalKey.predictedLowEvidence) }
    }

    /// JugglucoNG dose hints beside IOB. Off by default: they are arithmetic, not advice.
    var experimentalDoseHintsEnabled: Bool {
        get { bool(forKey: ExperimentalKey.doseHintsEnabled) }
        set { set(newValue, forKey: ExperimentalKey.doseHintsEnabled) }
    }

    /// What a hinted correction aims at, mg/dL (JugglucoNG `DoseTarget`: 90, range 70...180).
    var experimentalDoseTargetMgDl: Double {
        get { Self.experimentalValue(object(forKey: ExperimentalKey.doseTarget), fallback: DoseHintCalculator.defaultTargetMgDl, range: DoseHintCalculator.targetRange) }
        set { set(newValue, forKey: ExperimentalKey.doseTarget) }
    }

    /// Also hint a correction for a value inside the range but well above the dose target.
    var experimentalDoseHintCorrectInRange: Bool {
        get { bool(forKey: ExperimentalKey.doseHintInRange) }
        set { set(newValue, forKey: ExperimentalKey.doseHintInRange) }
    }

    /// Glucy's dose calculator under a new carb entry. Off by default.
    var experimentalDoseCalculatorEnabled: Bool {
        get { bool(forKey: ExperimentalKey.doseCalculator) }
        set { set(newValue, forKey: ExperimentalKey.doseCalculator) }
    }

    /// Warns when the insulin acting soon is not covered by the carbs absorbing soon. Off by default.
    var experimentalUncoveredInsulinWarning: Bool {
        get { bool(forKey: ExperimentalKey.uncoveredInsulinWarning) }
        set { set(newValue, forKey: ExperimentalKey.uncoveredInsulinWarning) }
    }

    /// Glucy "warn without carbs on board": only for someone who logs all their food. Off by default.
    var experimentalUncoveredInsulinWithoutCarbs: Bool {
        get { bool(forKey: ExperimentalKey.uncoveredInsulinNoCarbs) }
        set { set(newValue, forKey: ExperimentalKey.uncoveredInsulinNoCarbs) }
    }

    /// The low and urgent low marks behind the dose calculator and the uncovered insulin warning, with
    /// xDrip's defaults while unset.
    var experimentalDoseMarksMgDl: (low: Double, urgentLow: Double) {
        (low: lowMarkValue > 0 ? lowMarkValue : ConstantsBGGraphBuilder.defaultLowMarkInMgdl,
         urgentLow: urgentLowMarkValue > 0 ? urgentLowMarkValue : ConstantsBGGraphBuilder.defaultUrgentLowMarkInMgdl)
    }

    /// The person has set the carb ratio and the sensitivity (typed or applied from a suggestion). The
    /// dose calculator suggests nothing from the preset values.
    var experimentalHasOwnDoseValues: Bool {
        object(forKey: ExperimentalKey.predictionCarbRatio) != nil && object(forKey: ExperimentalKey.predictionSensitivity) != nil
    }

    /// JugglucoNG: the high alarm stays quiet while glucose is already falling. Off by default.
    var experimentalMuteHighWhileFalling: Bool {
        get { bool(forKey: ExperimentalKey.muteHighWhileFalling) }
        set { set(newValue, forKey: ExperimentalKey.muteHighWhileFalling) }
    }

    /// xDrip+ smart alerting: a Low or High alarm is not raised while glucose is already moving back out
    /// of its zone (`SmartAlerting`). Urgent Low and Urgent High always alarm. Off by default.
    var experimentalSmartAlerting: Bool {
        get { bool(forKey: ExperimentalKey.smartAlerting) }
        set { set(newValue, forKey: ExperimentalKey.smartAlerting) }
    }

    /// JugglucoNG "Signal restored": a notification when readings come back after a loss. Off by default.
    var experimentalSignalRestoredNotification: Bool {
        get { bool(forKey: ExperimentalKey.signalRestored) }
        set { set(newValue, forKey: ExperimentalKey.signalRestored) }
    }

    /// After JugglucoNG's alert episodes: a snoozed Low/High alarm is unsnoozed once glucose has
    /// clearly left the alarm zone, so the next episode alarms at once. Off by default.
    var experimentalSnoozeEndsWhenResolved: Bool {
        get { bool(forKey: ExperimentalKey.snoozeEndsWhenResolved) }
        set { set(newValue, forKey: ExperimentalKey.snoozeEndsWhenResolved) }
    }

    /// After JugglucoNG's alert episodes: a Fast Drop / Fast Rise alarm fires once and then stays
    /// quiet until the fast change has stopped. Off by default.
    var experimentalTrendAlertOncePerEpisode: Bool {
        get { bool(forKey: ExperimentalKey.trendAlertOncePerEpisode) }
        set { set(newValue, forKey: ExperimentalKey.trendAlertOncePerEpisode) }
    }

    /// Raw values of the trend alarm kinds whose episode is running.
    /// JugglucoNG / GDH fast change: Fast Drop and Fast Rise need this many 5-minute intervals in a
    /// row past their threshold. 0 keeps xDrip's own two-reading rule. Off by default.
    var experimentalDeltaRunCount: Int {
        get { min(max(integer(forKey: ExperimentalKey.deltaRunCount), 0), 6) }
        set { set(min(max(newValue, 0), 6), forKey: ExperimentalKey.deltaRunCount) }
    }

    /// JugglucoNG same-direction suppression window in minutes (0 off): after Fast Drop or the
    /// predicted low has been acknowledged, the other one stays quiet this long.
    var experimentalSameDirectionSuppressionMinutes: Int {
        get { min(max(integer(forKey: ExperimentalKey.sameDirectionMinutes), 0), 30) }
        set { set(min(max(newValue, 0), 30), forKey: ExperimentalKey.sameDirectionMinutes) }
    }

    /// Last firing per direction: ["falling": [kind raw value, epoch seconds]].
    var experimentalSameDirectionLastFired: [String: [Double]] {
        get { (dictionary(forKey: ExperimentalKey.sameDirectionLastFired) as? [String: [Double]]) ?? [:] }
        set { set(newValue, forKey: ExperimentalKey.sameDirectionLastFired) }
    }

    var experimentalTrendAlertEpisodes: Set<Int> {
        get { Set((array(forKey: ExperimentalKey.trendAlertEpisodes) as? [Int]) ?? []) }
        set { set(Array(newValue).sorted(), forKey: ExperimentalKey.trendAlertEpisodes) }
    }

    /// Power saving (Settings > Experimental > Power saving). Off by default.
    var experimentalPowerSavingMode: ExperimentalPowerSavingMode {
        get { ExperimentalPowerSavingMode(rawValue: integer(forKey: ExperimentalKey.powerSavingMode)) ?? .off }
        set { set(newValue.rawValue, forKey: ExperimentalKey.powerSavingMode) }
    }

    /// JugglucoNG's adaptive forecast is drawn instead of the standard one. Off by default, as there.
    var experimentalPredictionAdaptive: Bool {
        get { bool(forKey: ExperimentalKey.predictionAdaptive) }
        set { set(newValue, forKey: ExperimentalKey.predictionAdaptive) }
    }

    /// The adaptive and the standard forecast are combined, each weighted by its recorded accuracy
    /// (`ForecastBlend`). Needs the adaptive forecast and Record accuracy. Off by default.
    var experimentalPredictionBlend: Bool {
        get { bool(forKey: "experimentalPredictionBlend") }
        set { set(newValue, forKey: "experimentalPredictionBlend") }
    }

    /// A band of where glucose usually ends up around the forecast, from the recorded errors
    /// (`PredictionRange`). Needs Record accuracy. Off by default.
    var experimentalPredictionRange: Bool {
        get { bool(forKey: "experimentalPredictionRange") }
        set { set(newValue, forKey: "experimentalPredictionRange") }
    }

    /// Grams of carbohydrate covered by one unit. JugglucoNG default 10, range 3...30.
    var experimentalPredictionCarbRatio: Double {
        get { Self.experimentalValue(object(forKey: ExperimentalKey.predictionCarbRatio), fallback: ExperimentalPredictionModel.defaultCarbRatio, range: ExperimentalPredictionModel.carbRatioRange) }
        set { set(newValue, forKey: ExperimentalKey.predictionCarbRatio) }
    }

    /// Glucose drop per unit in mg/dL. JugglucoNG default 54, range 10...180.
    var experimentalPredictionInsulinSensitivityMgDl: Double {
        get { Self.experimentalValue(object(forKey: ExperimentalKey.predictionSensitivity), fallback: ExperimentalPredictionModel.defaultInsulinSensitivityMgDl, range: ExperimentalPredictionModel.insulinSensitivityRange) }
        set { set(newValue, forKey: ExperimentalKey.predictionSensitivity) }
    }

    /// Grams absorbed per hour. JugglucoNG default 35, range 10...90.
    var experimentalPredictionCarbAbsorption: Double {
        get { Self.experimentalValue(object(forKey: ExperimentalKey.predictionAbsorption), fallback: ExperimentalPredictionModel.defaultCarbAbsorption, range: ExperimentalPredictionModel.carbAbsorptionRange) }
        set { set(newValue, forKey: ExperimentalKey.predictionAbsorption) }
    }

    /// Body weight in kg for insulin curves measured per kilogram (Fiasp, Levemir, regular).
    /// JugglucoNG `JournalHumanProfile` accepts 10...400 kg; nil uses the study's reference dose.
    var experimentalBodyWeightKg: Double? {
        get {
            guard let value = (object(forKey: "experimentalBodyWeightKg") as? NSNumber)?.doubleValue, value.isFinite,
                  ExperimentalPredictionModel.bodyWeightRange.contains(value) else { return nil }
            return value
        }
        set {
            if let newValue, newValue.isFinite { set(min(max(newValue, ExperimentalPredictionModel.bodyWeightRange.lowerBound), ExperimentalPredictionModel.bodyWeightRange.upperBound), forKey: "experimentalBodyWeightKg") }
            else { removeObject(forKey: "experimentalBodyWeightKg") }
        }
    }

    /// Time-of-day periods after midnight, encoded as JugglucoNG's `PredictionModelProfile`
    /// ("start,carbRatio,sensitivity,absorption;..."). Midnight uses the single values above.
    var experimentalPredictionPeriods: [ExperimentalPredictionPeriod] {
        get { ExperimentalPredictionPeriod.decode(string(forKey: "experimentalPredictionPeriods")) }
        set { set(ExperimentalPredictionPeriod.encode(newValue), forKey: "experimentalPredictionPeriods") }
    }

    /// Adds the late rise of protein and fat to the forecast (JugglucoNG "food macros").
    var experimentalPredictionMacrosEnabled: Bool {
        get { bool(forKey: "experimentalPredictionMacrosEnabled") }
        set { set(newValue, forKey: "experimentalPredictionMacrosEnabled") }
    }

    /// Keep each forecast to score it against the readings that followed.
    var experimentalPredictionAccuracyEnabled: Bool {
        get { bool(forKey: "experimentalPredictionAccuracyEnabled") }
        set { set(newValue, forKey: "experimentalPredictionAccuracyEnabled") }
    }

    /// Uploads the forecast to Nightscout as an OpenAPS-style devicestatus.
    var experimentalNightscoutPredictionEnabled: Bool {
        get { bool(forKey: "experimentalNightscoutPredictionEnabled") }
        set { set(newValue, forKey: "experimentalNightscoutPredictionEnabled") }
    }

    /// Uploads this phone's IOB, eIOB and COB as a devicestatus in JugglucoNG's layout
    /// (`ExperimentalNightscoutIob`). Off by default.
    var experimentalNightscoutIobUpload: Bool {
        get { bool(forKey: "experimentalNightscoutIobUpload") }
        set { set(newValue, forKey: "experimentalNightscoutIobUpload") }
    }

    /// A phone that follows Nightscout and has no treatments of its own shows the IOB and COB the
    /// main phone uploaded (`ExperimentalRemoteIob`). Off by default.
    var experimentalNightscoutIobFollow: Bool {
        get { bool(forKey: "experimentalNightscoutIobFollow") }
        set { set(newValue, forKey: "experimentalNightscoutIobFollow") }
    }

    /// How far ahead the predicted low alert looks, in minutes.
    var experimentalPredictedLowLeadMinutes: Int {
        get {
            let stored = integer(forKey: "experimentalPredictedLowLeadMinutes")
            return PredictedLowAlert.leadChoices.contains(stored) ? stored : PredictedLowAlert.defaultLeadMinutes
        }
        set { set(newValue, forKey: "experimentalPredictedLowLeadMinutes") }
    }

    /// How far ahead the predicted high alert looks, in minutes.
    var experimentalPredictedHighLeadMinutes: Int {
        get {
            let stored = integer(forKey: "experimentalPredictedHighLeadMinutes")
            return PredictedLowAlert.leadChoices.contains(stored) ? stored : PredictedHighAlert.defaultLeadMinutes
        }
        set { set(newValue, forKey: "experimentalPredictedHighLeadMinutes") }
    }

    /// JugglucoNG `iobCoverageFactor` 1 (on) or 0 (off): the predicted high alert stays quiet while
    /// the insulin still to act covers the projected overshoot. Off by default, as in JugglucoNG.
    var experimentalPredictedHighIobCoverage: Bool {
        get { bool(forKey: "experimentalPredictedHighIobCoverage") }
        set { set(newValue, forKey: "experimentalPredictedHighIobCoverage") }
    }

    /// How long glucose must stay above the Persistent High alert's value before it fires, in minutes
    /// (JugglucoNG PERSISTENT_HIGH `durationMinutes`, default 60).
    var experimentalPersistentHighMinutes: Int {
        get {
            let stored = integer(forKey: "experimentalPersistentHighMinutes")
            return PersistentHighAlert.durationChoices.contains(stored) ? stored : PersistentHighAlert.defaultDurationMinutes
        }
        set { set(newValue, forKey: "experimentalPersistentHighMinutes") }
    }

    /// Draws each insulin's activity along the bottom of the main chart.
    var experimentalInsulinsEnabled: Bool {
        get { bool(forKey: ExperimentalKey.insulinsEnabled) }
        set { set(newValue, forKey: ExperimentalKey.insulinsEnabled) }
    }

    /// Insulin used for a bolus whose notes do not name one. Until chosen, it follows the insulin
    /// type of the Treatments settings (NovoRapid, Fiasp or Lyumjev).
    var experimentalBolusInsulin: InsulinProfile {
        get {
            if let stored = experimentalInsulin(forKey: ExperimentalKey.bolusInsulin) { return stored }
            switch TherapyInsulinPreset.nearest(to: object(forKey: "localInsulinPeak") as? Double ?? 75) {
            case .novoRapid: return .aspart
            case .fiasp: return .fiasp
            case .lyumjev: return .urli
            }
        }
        set { set(newValue.rawValue, forKey: ExperimentalKey.bolusInsulin) }
    }

    /// Insulin used for a basal injection whose description does not name one.
    var experimentalBasalInsulin: InsulinProfile {
        get { experimentalInsulin(forKey: ExperimentalKey.basalInsulin) ?? .glargineU100 }
        set { set(newValue.rawValue, forKey: ExperimentalKey.basalInsulin) }
    }

    /// A chosen default insulin, unless it is a custom one that has since been deleted.
    private func experimentalInsulin(forKey key: String) -> InsulinProfile? {
        guard let rawValue = string(forKey: key), let insulin = InsulinProfile(rawValue: rawValue, defaults: self),
              !insulin.isArchived else { return nil }
        return insulin
    }

    private static func experimentalValue(_ stored: Any?, fallback: Double, range: ClosedRange<Double>) -> Double {
        guard let value = (stored as? NSNumber)?.doubleValue, value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

// MARK: - Insulin catalogue

/// One point of an insulin action curve: glucose-lowering activity, peak normalised to 1.
struct InsulinCurvePoint: Hashable, Sendable {
    let minute: Int
    let activity: Double
}

/// What a JugglucoNG curve is based on (`JournalCurveEvidence`).
enum InsulinCurveEvidence: Sendable {
    case sourceSingleDose
    case sourceSteadyState
    case sourceReference
    case unverified
}

// MARK: Custom insulins

/// An insulin of the person's own: its name and when its action starts, peaks and ends.
struct CustomInsulin: Codable, Hashable, Identifiable, Sendable {
    var id: String = UUID().uuidString
    var name: String
    /// A basal insulin is offered for basal injections, any other for boluses.
    var isBasal = false
    /// Counted in insulin on board and the forecast, as JugglucoNG counts its rapid, regular and NPH presets.
    var countsTowardPrediction = true
    var onsetMinutes: Int
    var peakMinutes: Int
    var durationMinutes: Int
    var colorHex: UInt32 = CustomInsulinStore.colors[0]
    /// Names it had before, so that the doses logged under them still resolve.
    var formerNames: [String] = []
    /// Deleted from the pickers, and kept so that the doses logged with it keep their curve.
    var isArchived = false

    static let nameLength = 2...30
    static let onsetRange = 0...(12 * 60)
    static let minimumDurationMinutes = 2 * 60
    /// Insulin on board and the forecast look a day back.
    static let maximumCountedDurationMinutes = 24 * 60
    static let maximumDurationMinutes = 14 * 24 * 60
    /// The peak comes at least this long after the onset, and this long before the end.
    static let minimumRiseMinutes = 5
    static let minimumTailMinutes = 30

    enum Problem: Equatable {
        case name, nameTaken, onset, duration, peak
    }

    var maximumDuration: Int {
        countsTowardPrediction ? Self.maximumCountedDurationMinutes : Self.maximumDurationMinutes
    }

    /// What keeps this insulin from being saved, given the other stored ones.
    func problem(others: [CustomInsulin]) -> Problem? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.nameLength.contains(trimmed.count), trimmed.contains(where: \.isLetter) else { return .name }
        let lowered = trimmed.lowercased()
        let builtInNames = InsulinProfile.builtInCases.flatMap { [$0.displayName, $0.shortName] + $0.displayName.components(separatedBy: " / ") }
            + InsulinProfile.notesAliases.map(\.alias)
        if builtInNames.contains(where: { $0.lowercased() == lowered }) { return .nameTaken }
        if others.contains(where: { $0.id != id && !$0.isArchived && $0.answers(to: trimmed) }) { return .nameTaken }
        return curveProblem
    }

    /// What keeps the onset, peak and end from making a curve.
    var curveProblem: Problem? {
        guard Self.onsetRange.contains(onsetMinutes) else { return .onset }
        guard (Self.minimumDurationMinutes...maximumDuration).contains(durationMinutes) else { return .duration }
        guard peakMinutes >= onsetMinutes + Self.minimumRiseMinutes, peakMinutes <= durationMinutes - Self.minimumTailMinutes else { return .peak }
        return nil
    }

    /// Whether `other` is this insulin's name now or before.
    func answers(to other: String) -> Bool {
        ([name] + formerNames).contains { $0.lowercased() == other.lowercased() }
    }
}

/// The person's own insulins, kept in the defaults and so in backups.
enum CustomInsulinStore {
    static let key = "experimentalCustomInsulins"
    static let maximumCount = 20
    static let colors: [UInt32] = [0xAD1457, 0x7B1FA2, 0x283593, 0x0097A7, 0x558B2F, 0xF9A825, 0x455A64, 0xD84315]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (data: Data, insulins: [CustomInsulin])?

    static func all(defaults: UserDefaults = .standard) -> [CustomInsulin] {
        guard let data = defaults.data(forKey: key) else { return [] }
        lock.lock()
        defer { lock.unlock() }
        if let cached, cached.data == data { return cached.insulins }
        let insulins = (try? JSONDecoder().decode([CustomInsulin].self, from: data)) ?? []
        cached = (data, insulins)
        return insulins
    }

    static func active(defaults: UserDefaults = .standard) -> [CustomInsulin] {
        all(defaults: defaults).filter { !$0.isArchived }
    }

    static func insulin(id: String, defaults: UserDefaults = .standard) -> CustomInsulin? {
        all(defaults: defaults).first { $0.id == id }
    }

    /// A rapid insulin to start the editor with.
    static func draft(defaults: UserDefaults = .standard) -> CustomInsulin {
        CustomInsulin(name: "", onsetMinutes: 15, peakMinutes: 75, durationMinutes: 300,
                      colorHex: colors[all(defaults: defaults).count % colors.count])
    }

    /// Adds or changes an insulin. A renamed one keeps answering to its old name, and a new one with a
    /// deleted insulin's name takes its place, so that the doses logged before still find it.
    static func save(_ insulin: CustomInsulin, defaults: UserDefaults = .standard) {
        var insulins = all(defaults: defaults)
        var saved = insulin
        saved.name = insulin.name.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.isArchived = false
        var previous: CustomInsulin?
        if let index = insulins.firstIndex(where: { $0.id == saved.id }) {
            previous = insulins.remove(at: index)
        } else if let index = insulins.firstIndex(where: { $0.isArchived && $0.answers(to: saved.name) }) {
            previous = insulins.remove(at: index)
            saved.id = previous?.id ?? saved.id
        }
        if let previous {
            var names = previous.formerNames + [previous.name]
            names.removeAll { $0.lowercased() == saved.name.lowercased() }
            saved.formerNames = names.reduce(into: []) { unique, name in if !unique.contains(name) { unique.append(name) } }
        }
        insulins.append(saved)
        write(insulins, defaults: defaults)
    }

    static func delete(id: String, defaults: UserDefaults = .standard) {
        var insulins = all(defaults: defaults)
        guard let index = insulins.firstIndex(where: { $0.id == id }) else { return }
        insulins[index].isArchived = true
        write(insulins, defaults: defaults)
    }

    private static func write(_ insulins: [CustomInsulin], defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(insulins) { defaults.set(data, forKey: key) }
    }

    /// The insulin whose name `notes` hold as whole words: the longest such name, a current insulin before a
    /// deleted one. `length` is that name's length, to weigh it against a built-in name.
    static func match(_ notes: String, defaults: UserDefaults = .standard) -> (insulin: CustomInsulin, length: Int)? {
        var best: (insulin: CustomInsulin, length: Int)?
        for insulin in all(defaults: defaults) {
            for name in [insulin.name] + insulin.formerNames where contains(notes, words: name.lowercased()) {
                let better = best.map { name.count > $0.length || (name.count == $0.length && $0.insulin.isArchived && !insulin.isArchived) } ?? true
                if better { best = (insulin, name.count) }
            }
        }
        return best
    }

    /// Whether `text` holds `words` with no letter or digit right before or after them.
    static func contains(_ text: String, words: String) -> Bool {
        guard !words.isEmpty else { return false }
        func joins(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber } ?? false }
        var start = text.startIndex
        while let range = text.range(of: words, range: start..<text.endIndex) {
            if !joins(text[..<range.lowerBound].last), !joins(text[range.upperBound...].first) { return true }
            start = text.index(after: range.lowerBound)
        }
        return false
    }

    /// Changes with any edit, for caches that depend on the curves.
    static func signature(defaults: UserDefaults = .standard) -> String {
        defaults.data(forKey: key)?.base64EncodedString() ?? ""
    }
}

// MARK: Built-in insulins

/// Built-in insulins, as JugglucoNG's `JournalBuiltInCurveProfile` and its default presets, and the person's own.
enum InsulinProfile: RawRepresentable, CaseIterable, Hashable, Sendable {
    case rapidGeneric
    case longBasalGeneric
    case humanRegular
    case aspart
    case lispro
    case glulisine
    case fiasp
    case urli
    case afrezza
    case nph
    case ultraLongBasal
    case glargineU100
    case glargineU300
    case detemir
    case degludec
    case icodec
    case humanRegularU500
    case ryzodeg7030
    case aspartMix7030
    case lisproMix5050
    case lisproMix7525
    case humanMix7030
    /// The person's own insulin (Settings > Experimental features > Insulins > Custom insulins).
    case custom(CustomInsulin)

    static let builtInCases: [InsulinProfile] = [
        .rapidGeneric, .longBasalGeneric, .humanRegular, .aspart, .lispro, .glulisine, .fiasp, .urli, .afrezza, .nph,
        .ultraLongBasal, .glargineU100, .glargineU300, .detemir, .degludec, .icodec, .humanRegularU500, .ryzodeg7030,
        .aspartMix7030, .lisproMix5050, .lisproMix7525, .humanMix7030
    ]

    static var allCases: [InsulinProfile] { builtInCases + CustomInsulinStore.all().map(InsulinProfile.custom) }

    private static let customPrefix = "custom:"

    var rawValue: String {
        switch self {
        case .rapidGeneric: return "rapid_generic"
        case .longBasalGeneric: return "long_basal_generic"
        case .humanRegular: return "human_regular"
        case .aspart: return "aspart"
        case .lispro: return "lispro"
        case .glulisine: return "glulisine"
        case .fiasp: return "fiasp"
        case .urli: return "urli"
        case .afrezza: return "afrezza"
        case .nph: return "nph"
        case .ultraLongBasal: return "ultra_long_basal"
        case .glargineU100: return "glargine_u100"
        case .glargineU300: return "glargine_u300"
        case .detemir: return "detemir"
        case .degludec: return "degludec"
        case .icodec: return "icodec"
        case .humanRegularU500: return "human_regular_u500"
        case .ryzodeg7030: return "ryzodeg_70_30"
        case .aspartMix7030: return "aspart_mix_70_30"
        case .lisproMix5050: return "lispro_mix_50_50"
        case .lisproMix7525: return "lispro_mix_75_25"
        case .humanMix7030: return "human_mix_70_30"
        case .custom(let insulin): return Self.customPrefix + insulin.id
        }
    }

    init?(rawValue: String) {
        self.init(rawValue: rawValue, defaults: .standard)
    }

    init?(rawValue: String, defaults: UserDefaults) {
        if rawValue.hasPrefix(Self.customPrefix) {
            let id = String(rawValue.dropFirst(Self.customPrefix.count))
            guard let insulin = CustomInsulinStore.insulin(id: id, defaults: defaults) else { return nil }
            self = .custom(insulin)
        } else if let builtIn = Self.builtInCases.first(where: { $0.rawValue == rawValue }) {
            self = builtIn
        } else {
            return nil
        }
    }

    /// By identity: two copies of an edited custom insulin are the same insulin.
    static func == (lhs: InsulinProfile, rhs: InsulinProfile) -> Bool { lhs.rawValue == rhs.rawValue }
    func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }

    /// A custom insulin deleted from the pickers: the doses logged with it still resolve to it.
    var isArchived: Bool {
        if case .custom(let insulin) = self { return insulin.isArchived }
        return false
    }

    /// Whether it is taken as a basal (or premixed) injection rather than a bolus.
    var isBasal: Bool {
        if case .custom(let insulin) = self { return insulin.isBasal }
        return Self.builtInBasalChoices.contains(self)
    }

    /// Rapid and mealtime insulins first, then basal and premixed, as JugglucoNG lists its presets.
    private static let builtInBolusChoices: [InsulinProfile] = [.aspart, .lispro, .glulisine, .fiasp, .urli, .humanRegular, .afrezza, .rapidGeneric]
    private static let builtInBasalChoices: [InsulinProfile] = [.glargineU100, .glargineU300, .detemir, .degludec, .icodec, .nph,
                                                                .longBasalGeneric, .ultraLongBasal, .humanRegularU500, .ryzodeg7030,
                                                                .aspartMix7030, .lisproMix5050, .lisproMix7525, .humanMix7030]

    /// The built-in insulins, then the person's own.
    static var bolusChoices: [InsulinProfile] { builtInBolusChoices + customChoices(basal: false) }
    static var basalChoices: [InsulinProfile] { builtInBasalChoices + customChoices(basal: true) }

    /// Insulins a single dose can name in its notes. The generic curves have no brand to write down.
    static var perDoseBolusChoices: [InsulinProfile] { bolusChoices.filter { $0 != .rapidGeneric } }
    static var perDoseBasalChoices: [InsulinProfile] { basalChoices.filter { $0 != .longBasalGeneric && $0 != .ultraLongBasal } }

    private static func customChoices(basal: Bool) -> [InsulinProfile] {
        CustomInsulinStore.active().filter { $0.isBasal == basal }.map(InsulinProfile.custom)
    }

    /// JugglucoNG preset names (`journal_preset_*`), or the custom insulin's own.
    var displayName: String {
        switch self {
        case .custom(let insulin): return insulin.name
        case .rapidGeneric: return ExperimentalTexts.text("insulin.rapidGeneric", "Rapid acting (generic)")
        case .longBasalGeneric: return ExperimentalTexts.text("insulin.longGeneric", "Long acting (generic)")
        case .ultraLongBasal: return ExperimentalTexts.text("insulin.ultraLongGeneric", "Ultra-long basal (generic)")
        case .humanRegular: return "Humulin R / Novolin R"
        case .aspart: return "NovoRapid / NovoLog"
        case .lispro: return "Humalog"
        case .glulisine: return "Apidra"
        case .fiasp: return "Fiasp"
        case .urli: return "Lyumjev"
        case .afrezza: return "Afrezza"
        case .nph: return "Humulin N / Novolin N"
        case .glargineU100: return "Lantus / Basaglar / Semglee"
        case .glargineU300: return "Toujeo"
        case .detemir: return "Levemir"
        case .degludec: return "Tresiba"
        case .icodec: return "Awiqli"
        case .humanRegularU500: return "Humulin R U-500"
        case .ryzodeg7030: return "Ryzodeg"
        case .aspartMix7030: return "NovoLog Mix 70/30 / NovoMix 30"
        case .lisproMix5050: return "Humalog Mix 50/50"
        case .lisproMix7525: return "Humalog Mix 75/25"
        case .humanMix7030: return "Humulin 70/30 / Novolin 70/30"
        }
    }

    /// Short name for chart legends, and what a dose writes in its notes.
    var shortName: String {
        if case .custom(let insulin) = self { return insulin.name }
        return displayName.components(separatedBy: " / ").first ?? displayName
    }

    /// JugglucoNG default preset colours (ARGB without alpha).
    var colorHex: UInt32 {
        switch self {
        case .custom(let insulin): return insulin.colorHex
        case .rapidGeneric: return 0x1565C0
        case .longBasalGeneric: return 0x6B7C3B
        case .humanRegular: return 0x6A1B9A
        case .aspart: return 0x1976D2
        case .lispro: return 0x00897B
        case .glulisine: return 0x00838F
        case .fiasp: return 0x2E7D32
        case .urli: return 0x00695C
        case .afrezza: return 0xEF6C00
        case .nph: return 0xE67E22
        case .ultraLongBasal: return 0x3949AB
        case .glargineU100: return 0x5E6C3B
        case .glargineU300: return 0x4E6041
        case .detemir: return 0x7B6A3C
        case .degludec: return 0x3949AB
        case .icodec: return 0x512DA8
        case .humanRegularU500: return 0x8E244D
        case .ryzodeg7030: return 0x6D4C41
        case .aspartMix7030: return 0x795548
        case .lisproMix5050: return 0x8D6E63
        case .lisproMix7525: return 0xA1887F
        case .humanMix7030: return 0x5D4037
        }
    }

    /// JugglucoNG presets: rapid, regular and NPH insulins count toward the forecast; basal and
    /// premixed ones do not, because basal insulin only covers the body's own needs.
    var countsTowardPrediction: Bool {
        switch self {
        case .rapidGeneric, .humanRegular, .aspart, .lispro, .glulisine, .fiasp, .urli, .afrezza, .nph:
            return true
        case .custom(let insulin):
            return insulin.countsTowardPrediction
        default:
            return false
        }
    }

    var evidence: InsulinCurveEvidence { InsulinCurveCatalogue.definition(self).evidence }

    /// Names and brands that identify an insulin in a treatment's notes. Specific names come
    /// before the generic ones they contain ("Humalog Mix 25" before "Humalog").
    static let notesAliases: [(alias: String, profile: InsulinProfile)] = [
        ("humalog mix 50", .lisproMix5050), ("humalog mix50", .lisproMix5050), ("mix 50", .lisproMix5050),
        ("humalog mix 25", .lisproMix7525), ("humalog mix25", .lisproMix7525), ("humalog mix 75", .lisproMix7525),
        ("novomix", .aspartMix7030), ("novolog mix", .aspartMix7030),
        ("humulin 70/30", .humanMix7030), ("novolin 70/30", .humanMix7030), ("mixtard", .humanMix7030), ("humulin m3", .humanMix7030),
        ("ryzodeg", .ryzodeg7030),
        ("u-500", .humanRegularU500), ("u500", .humanRegularU500),
        ("toujeo", .glargineU300), ("туджео", .glargineU300), ("тужео", .glargineU300),
        ("lantus", .glargineU100), ("basaglar", .glargineU100), ("abasaglar", .glargineU100), ("semglee", .glargineU100),
        ("glargine", .glargineU100), ("лантус", .glargineU100), ("гларгін", .glargineU100), ("гларгин", .glargineU100),
        ("levemir", .detemir), ("detemir", .detemir), ("левемір", .detemir), ("левемир", .detemir),
        ("tresiba", .degludec), ("degludec", .degludec), ("тресіба", .degludec), ("тресиба", .degludec),
        ("awiqli", .icodec), ("icodec", .icodec),
        ("fiasp", .fiasp), ("фіасп", .fiasp), ("фиасп", .fiasp),
        ("lyumjev", .urli), ("liumjev", .urli), ("люмджев", .urli), ("люмжев", .urli),
        ("novorapid", .aspart), ("novo rapid", .aspart), ("novolog", .aspart), ("aspart", .aspart),
        ("новорапід", .aspart), ("новорапид", .aspart),
        ("humalog", .lispro), ("lispro", .lispro), ("admelog", .lispro), ("хумалог", .lispro),
        ("apidra", .glulisine), ("glulisine", .glulisine), ("апідра", .glulisine), ("апидра", .glulisine),
        ("afrezza", .afrezza),
        ("protaphane", .nph), ("insulatard", .nph), ("humulin n", .nph), ("novolin n", .nph), ("nph", .nph), ("протафан", .nph),
        ("actrapid", .humanRegular), ("humulin r", .humanRegular), ("novolin r", .humanRegular), ("актрапід", .humanRegular), ("актрапид", .humanRegular)
    ]

    /// The insulin a treatment's notes name, if any. A custom insulin is found by its whole name, and wins over
    /// a built-in name that covers only part of it ("Fiasp pen" over "fiasp").
    static func matching(notes: String?) -> InsulinProfile? {
        guard let notes = notes?.lowercased(), !notes.isEmpty else { return nil }
        let builtIn = notesAliases.first { notes.contains($0.alias) }
        if let custom = CustomInsulinStore.match(notes), custom.length >= (builtIn?.alias.count ?? 0) {
            return .custom(custom.insulin)
        }
        return builtIn?.profile
    }
}

/// JugglucoNG `JournalInsulinCurveCatalogue` (model version 3): source-backed glucose-lowering
/// activity curves, each normalised so its peak is 1. xDrip has no body weight, so curves given
/// per kilogram use the source's reference dose, as JugglucoNG does without a weight.
enum InsulinCurveCatalogue {
    enum DoseAxis: Sendable { case fixed, units, unitsPerKg }

    struct Variant: Sendable {
        let dose: Double
        let points: [InsulinCurvePoint]
    }

    struct Definition: Sendable {
        let evidence: InsulinCurveEvidence
        let doseAxis: DoseAxis
        let variants: [Variant]
        let referenceDose: Double
    }

    /// Built-in insulins only: a custom one can be edited at any time.
    private static let cache: [InsulinProfile: Definition] = Dictionary(uniqueKeysWithValues: InsulinProfile.builtInCases.map { ($0, makeDefinition($0)) })

    static func definition(_ profile: InsulinProfile) -> Definition {
        if case .custom = profile { return makeDefinition(profile) }
        return cache[profile] ?? makeDefinition(profile)
    }

    static func referenceCurve(_ profile: InsulinProfile) -> [InsulinCurvePoint] {
        let definition = definition(profile)
        return definition.variants.min { abs($0.dose - definition.referenceDose) < abs($1.dose - definition.referenceDose) }?.points ?? []
    }

    /// The curve for one dose: interpolated between the source's doses when the curve is given in
    /// units (Lyumjev, Afrezza), the reference curve otherwise.
    static func curve(for profile: InsulinProfile, units: Double, bodyWeightKg: Double? = nil) -> [InsulinCurvePoint] {
        let definition = definition(profile)
        switch definition.doseAxis {
        case .fixed: return interpolateVariants(definition.variants, requestedDose: definition.referenceDose)
        case .units: return interpolateVariants(definition.variants, requestedDose: units)
        case .unitsPerKg:
            // As JugglucoNG `resolve`: units per kilogram with a valid weight, else the reference curve.
            guard let weight = bodyWeightKg, weight.isFinite, ExperimentalPredictionModel.bodyWeightRange.contains(weight) else {
                return referenceCurve(profile)
            }
            return interpolateVariants(definition.variants, requestedDose: units / weight)
        }
    }

    private static func makeDefinition(_ profile: InsulinProfile) -> Definition {
        func fixed(_ evidence: InsulinCurveEvidence, _ dose: Double, _ points: [InsulinCurvePoint]) -> Definition {
            Definition(evidence: evidence, doseAxis: .fixed, variants: [Variant(dose: dose, points: points)], referenceDose: dose)
        }
        func single(_ axis: DoseAxis, _ dose: Double, _ points: [InsulinCurvePoint]) -> Definition {
            Definition(evidence: .sourceSingleDose, doseAxis: axis, variants: [Variant(dose: dose, points: points)], referenceDose: dose)
        }
        switch profile {
        case .fiasp:
            return Definition(evidence: .sourceSingleDose, doseAxis: .unitsPerKg, variants: fiaspVariants(), referenceDose: 0.1)
        case .urli:
            return Definition(evidence: .sourceSingleDose, doseAxis: .units, variants: lyumjevVariants(), referenceDose: 7)
        case .afrezza:
            return Definition(evidence: .sourceSingleDose, doseAxis: .units, variants: afrezzaVariants(), referenceDose: 12)
        case .humanRegular: return single(.unitsPerKg, 0.3, regularU100Curve())
        case .humanRegularU500: return single(.units, 100, regularU500Curve())
        case .aspartMix7030: return single(.unitsPerKg, 0.3, aspartMix7030Curve())
        case .glargineU100: return fixed(.sourceReference, 0.3, glargineU100Curve())
        case .glargineU300: return fixed(.sourceSteadyState, 0.4, glargineU300Curve())
        case .detemir:
            return Definition(evidence: .sourceReference, doseAxis: .unitsPerKg, variants: detemirVariants(), referenceDose: 0.4)
        case .degludec: return fixed(.sourceSteadyState, 0.4, degludecSteadyStateCurve())
        case .icodec: return fixed(.sourceSteadyState, 1, icodecSteadyStateCurve())
        case .ryzodeg7030: return fixed(.sourceReference, 0.8, ryzodegCurve())
        case .nph: return fixed(.sourceReference, 0.4, nphCurve())
        case .lisproMix5050: return fixed(.sourceReference, 0.3, lisproMix5050Reference())
        case .lisproMix7525: return fixed(.sourceReference, 0.3, lisproMix7525Reference())
        case .humanMix7030: return fixed(.sourceReference, 0.3, humanMix7030Reference())
        case .rapidGeneric, .aspart:
            return fixed(.unverified, 1, polynomialCurve(span: 360, peak: 40, [0.0, 34.05, -185.9, 439.8, -536.6, 327.1, -78.44]))
        case .lispro:
            return fixed(.unverified, 1, polynomialCurve(span: 330, peak: 60, [0.0, 31.6, -144.7, 259.5, -211.3, 64.93, 0.0]))
        case .glulisine:
            return fixed(.unverified, 1, polynomialCurve(span: 480, peak: 65, [0.0, 51.75, -325.2, 831.0, -1053.0, 655.7, -159.9]))
        case .longBasalGeneric:
            return fixed(.unverified, 1, timingCurve(duration: 1440, onset: 90, peak: 600, shoulder: 0.7, lateTail: 0.42))
        case .ultraLongBasal:
            return fixed(.unverified, 1, timingCurve(duration: 2160, onset: 180, peak: 960, shoulder: 0.66, lateTail: 0.3))
        case .custom(let insulin):
            return fixed(.unverified, 1, customCurve(insulin))
        }
    }

    /// JugglucoNG `buildTimingCurve` over a custom insulin's onset, peak and end. A basal one has the shoulder and
    /// tail of the generic long-acting insulin, any other those of a fast one.
    static func customCurve(_ insulin: CustomInsulin) -> [InsulinCurvePoint] {
        timingCurve(duration: insulin.durationMinutes, onset: insulin.onsetMinutes, peak: insulin.peakMinutes,
                    shoulder: insulin.isBasal ? 0.7 : 0.65, lateTail: insulin.isBasal ? 0.42 : 0.2)
    }

    // MARK: Curve helpers (JournalModels.kt)

    /// `normalizeJournalCurvePoints`: sorted, one point per minute, starting at minute 0, and with
    /// `forceZeroEndpoints` starting and ending at zero activity.
    static func normalize(_ points: [InsulinCurvePoint], fallbackDuration: Int? = nil, forceZeroEndpoints: Bool = true) -> [InsulinCurvePoint] {
        let fallback = fallbackDuration ?? points.map(\.minute).max() ?? 0
        var seen = Set<Int>()
        var cleaned = points
            .map { InsulinCurvePoint(minute: max(0, $0.minute), activity: min(max($0.activity, 0), 1)) }
            .enumerated().sorted { $0.element.minute == $1.element.minute ? $0.offset < $1.offset : $0.element.minute < $1.element.minute }
            .map { $0.element }
            .filter { seen.insert($0.minute).inserted }
        guard let first = cleaned.first else {
            let duration = max(fallback, 240)
            return [InsulinCurvePoint(minute: 0, activity: 0),
                    InsulinCurvePoint(minute: Int((Double(duration) * 0.2).rounded()), activity: 0.2),
                    InsulinCurvePoint(minute: Int((Double(duration) * 0.35).rounded()), activity: 1),
                    InsulinCurvePoint(minute: Int((Double(duration) * 0.7).rounded()), activity: 0.35),
                    InsulinCurvePoint(minute: duration, activity: 0)]
        }
        if first.minute != 0 {
            cleaned.insert(InsulinCurvePoint(minute: 0, activity: 0), at: 0)
        } else if forceZeroEndpoints {
            cleaned[0] = InsulinCurvePoint(minute: 0, activity: 0)
        }
        let last = cleaned[cleaned.count - 1]
        let lastMinute = max(last.minute, fallback)
        if forceZeroEndpoints && last.activity > 0 {
            cleaned.append(InsulinCurvePoint(minute: max(lastMinute, last.minute), activity: 0))
        } else if last.minute < lastMinute {
            cleaned.append(InsulinCurvePoint(minute: lastMinute, activity: 0))
        }
        return cleaned
    }

    /// JugglucoNG `curve(...)`: normalised, then scaled so the peak is exactly 1.
    private static func curve(_ points: [(Int, Double)], forceZeroEndpoints: Bool = true) -> [InsulinCurvePoint] {
        let normalized = normalize(points.map { InsulinCurvePoint(minute: $0.0, activity: $0.1) }, forceZeroEndpoints: forceZeroEndpoints)
        let peak = max(normalized.map(\.activity).max() ?? 1, 0.0001)
        return normalized.map { InsulinCurvePoint(minute: $0.minute, activity: min(max($0.activity / peak, 0), 1)) }
    }

    /// Linear interpolation of the activity at a minute, holding the end values outside the curve.
    static func interpolate(_ points: [InsulinCurvePoint], minute: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if minute <= Double(first.minute) { return first.activity }
        if minute >= Double(last.minute) { return last.activity }
        guard let upperIndex = points.firstIndex(where: { Double($0.minute) >= minute }) else { return 0 }
        let upper = points[upperIndex]
        guard upperIndex > 0 else { return upper.activity }
        let lower = points[upperIndex - 1]
        let span = max(Double(upper.minute - lower.minute), 1)
        let progress = min(max((minute - Double(lower.minute)) / span, 0), 1)
        return lower.activity + (upper.activity - lower.activity) * progress
    }

    private static func interpolateVariants(_ variants: [Variant], requestedDose: Double) -> [InsulinCurvePoint] {
        let sorted = variants.sorted { $0.dose < $1.dose }
        guard let first = sorted.first, let last = sorted.last else { return [] }
        if requestedDose <= first.dose { return first.points }
        if requestedDose >= last.dose { return last.points }
        let upperIndex = max(sorted.firstIndex { $0.dose >= requestedDose } ?? 1, 1)
        let lower = sorted[upperIndex - 1], upper = sorted[upperIndex]
        let fraction = min(max((requestedDose - lower.dose) / (upper.dose - lower.dose), 0), 1)
        let minutes = Array(Set(lower.points.map(\.minute) + upper.points.map(\.minute))).sorted()
        let interpolated = minutes.map { minute -> InsulinCurvePoint in
            let low = interpolate(lower.points, minute: Double(minute))
            let high = interpolate(upper.points, minute: Double(minute))
            return InsulinCurvePoint(minute: minute, activity: low + (high - low) * fraction)
        }
        let peak = max(interpolated.map(\.activity).max() ?? 1, 0.0001)
        return normalize(interpolated.map { InsulinCurvePoint(minute: $0.minute, activity: min(max($0.activity / peak, 0), 1)) })
    }

    private static func polynomialCurve(span: Int, peak: Int, _ coefficients: [Double]) -> [InsulinCurvePoint] {
        func evaluate(_ t: Double) -> Double {
            let x = min(max(t, 0), 1)
            var total = 0.0
            for (power, coefficient) in coefficients.enumerated() { total += coefficient * pow(x, Double(power)) }
            return max(total, 0)
        }
        let tail = max(span - peak, 1)
        let anchors = Array(Set([0,
                                 Int((Double(peak) * 0.35).rounded()),
                                 Int((Double(peak) * 0.7).rounded()),
                                 peak,
                                 Int((Double(peak) + Double(tail) * 0.18).rounded()),
                                 Int((Double(peak) + Double(tail) * 0.42).rounded()),
                                 Int((Double(peak) + Double(tail) * 0.7).rounded()),
                                 span].map { min(max($0, 0), span) })).sorted()
        let sampledMax = max(stride(from: 0, through: span, by: 5).map { evaluate(Double($0) / Double(span)) }.max() ?? 1, 0.001)
        return normalize(anchors.map { minute in
            let activity = minute == 0 || minute == span ? 0 : min(max(evaluate(Double(minute) / Double(span)) / sampledMax, 0), 1)
            return InsulinCurvePoint(minute: minute, activity: activity)
        }, fallbackDuration: span)
    }

    private static func timingCurve(duration: Int, onset: Int, peak: Int, shoulder: Double, lateTail: Double) -> [InsulinCurvePoint] {
        let safeDuration = max(duration, max(peak + 30, 120))
        let rise = min(max(Int((Double(onset) + Double(peak - onset) * 0.45).rounded()), onset), peak)
        let shoulderMinute = min(max(Int((Double(peak) + Double(safeDuration - peak) * 0.28).rounded()), peak), safeDuration)
        let tailMinute = min(max(Int((Double(peak) + Double(safeDuration - peak) * 0.68).rounded()), shoulderMinute), safeDuration)
        return normalize([
            InsulinCurvePoint(minute: 0, activity: 0),
            InsulinCurvePoint(minute: max(onset, 0), activity: 0.16),
            InsulinCurvePoint(minute: rise, activity: 0.62),
            InsulinCurvePoint(minute: max(peak, onset + 1), activity: 1),
            InsulinCurvePoint(minute: shoulderMinute, activity: min(max(shoulder, 0.2), 0.95)),
            InsulinCurvePoint(minute: tailMinute, activity: min(max(lateTail, 0.05), 0.6)),
            InsulinCurvePoint(minute: safeDuration, activity: 0)
        ], fallbackDuration: safeDuration)
    }

    // MARK: Source curves (JournalInsulinCurveCatalogue.kt)

    private static func fiaspVariants() -> [Variant] {
        [Variant(dose: 0.1, points: curve([(0, 0), (5, 0.02), (10, 0.12), (15, 0.36), (20, 0.46), (30, 0.55), (40, 0.77), (45, 0.84), (60, 0.83), (90, 0.99),
                                           (91, 1), (120, 0.93), (150, 0.78), (180, 0.55), (210, 0.28), (240, 0.18), (270, 0.09), (300, 0.02), (360, 0)])),
         Variant(dose: 0.2, points: curve([(0, 0), (5, 0.02), (10, 0.08), (15, 0.25), (20, 0.45), (30, 0.59), (45, 0.65), (60, 0.83), (90, 0.94),
                                           (122, 1), (150, 0.93), (180, 0.74), (210, 0.54), (240, 0.36), (270, 0.22), (300, 0.14), (330, 0.08), (360, 0.04), (420, 0)])),
         Variant(dose: 0.4, points: curve([(0, 0), (5, 0.01), (10, 0.06), (15, 0.20), (20, 0.43), (30, 0.58), (45, 0.74), (60, 0.85), (90, 0.94),
                                           (133, 1), (180, 0.91), (210, 0.82), (240, 0.64), (270, 0.51), (300, 0.35), (330, 0.25), (360, 0.16), (390, 0.08), (420, 0)]))]
    }

    private static func lyumjevVariants() -> [Variant] {
        [Variant(dose: 7, points: curve([(0, 0), (17, 0), (30, 0.32), (60, 0.70), (90, 0.91), (120, 1), (150, 0.89), (180, 0.66), (210, 0.42), (240, 0.20), (276, 0)])),
         Variant(dose: 15, points: curve([(0, 0), (17, 0), (30, 0.30), (60, 0.64), (90, 0.84), (120, 0.97), (138, 1), (180, 0.88), (240, 0.59), (300, 0.31), (360, 0.08), (372, 0)])),
         Variant(dose: 30, points: curve([(0, 0), (15, 0), (30, 0.28), (60, 0.57), (90, 0.75), (120, 0.88), (150, 0.96), (174, 1), (240, 0.85), (300, 0.61), (360, 0.36), (420, 0.08), (438, 0)]))]
    }

    private static func afrezzaVariants() -> [Variant] {
        [Variant(dose: 4, points: curve([(0, 0), (12, 0), (20, 0.55), (35, 1), (55, 0.55), (75, 0.18), (90, 0)])),
         Variant(dose: 12, points: curve([(0, 0), (12, 0), (25, 0.55), (45, 1), (75, 0.62), (120, 0.27), (165, 0.06), (180, 0)])),
         Variant(dose: 48, points: curve([(0, 0), (12, 0), (30, 0.53), (55, 1), (90, 0.78), (150, 0.48), (210, 0.20), (255, 0.05), (270, 0)]))]
    }

    private static func regularU100Curve() -> [InsulinCurvePoint] {
        curve([(0, 0), (15, 0.02), (30, 0.14), (60, 0.49), (120, 0.86), (180, 1), (240, 0.94), (300, 0.76), (360, 0.50),
               (420, 0.31), (480, 0.18), (540, 0.09), (600, 0.04), (720, 0.02), (840, 0)])
    }

    private static func regularU500Curve() -> [InsulinCurvePoint] {
        curve([(0, 0), (30, 0.18), (60, 0.38), (120, 0.56), (240, 0.83), (360, 1), (480, 0.88), (600, 0.78), (720, 0.66),
               (840, 0.48), (960, 0.34), (1080, 0.24), (1200, 0.12), (1320, 0.04), (1440, 0)])
    }

    private static func nphCurve() -> [InsulinCurvePoint] {
        curve([(0, 0), (60, 0.05), (120, 0.28), (180, 0.64), (240, 0.75), (300, 0.95), (360, 0.98), (390, 1), (420, 0.92),
               (480, 0.96), (600, 0.94), (720, 0.82), (840, 0.68), (960, 0.55), (1080, 0.43), (1200, 0.35), (1320, 0.29)], forceZeroEndpoints: false)
    }

    private static func glargineU100Curve() -> [InsulinCurvePoint] {
        curve([(0, 0), (120, 0.27), (240, 0.55), (360, 0.82), (480, 1), (600, 0.78), (720, 0.74), (960, 0.79), (1200, 0.80), (1440, 0.72)], forceZeroEndpoints: false)
    }

    private static func glargineU300Curve() -> [InsulinCurvePoint] {
        curve([(0, 0.92), (240, 1), (480, 0.91), (720, 0.94), (960, 0.86), (1200, 0.72), (1440, 0.64), (1680, 0.49), (1920, 0.20), (2160, 0.10)], forceZeroEndpoints: false)
    }

    private static func detemirVariants() -> [Variant] {
        [Variant(dose: 0.2, points: curve([(0, 0), (60, 0.45), (180, 0.75), (360, 0.93), (540, 1), (720, 0.83), (900, 0.55), (1080, 0.25), (1260, 0.05), (1440, 0)])),
         Variant(dose: 0.4, points: curve([(0, 0), (60, 0.42), (180, 0.58), (360, 0.77), (540, 1), (720, 0.91), (900, 0.70), (1080, 0.44), (1260, 0.18), (1440, 0)]))]
    }

    private static func degludecSteadyStateCurve() -> [InsulinCurvePoint] {
        curve([(0, 0.70), (360, 0.96), (720, 1), (1080, 0.83), (1440, 0.67), (1800, 0.38), (2160, 0.14), (2520, 0.05)], forceZeroEndpoints: false)
    }

    private static func icodecSteadyStateCurve() -> [InsulinCurvePoint] {
        curve([(0, 0.80), (1440, 0.88), (2880, 0.96), (4320, 0.90), (5760, 1), (7200, 0.86), (8640, 0.90), (10080, 0.82)], forceZeroEndpoints: false)
    }

    private static func aspartMix7030Curve() -> [InsulinCurvePoint] {
        curve([(0, 0), (10, 0.10), (20, 0.42), (60, 0.86), (120, 0.98), (162, 1), (180, 0.96), (240, 0.82), (360, 0.58), (480, 0.43),
               (600, 0.27), (720, 0.21), (900, 0.13), (1080, 0.08), (1260, 0.10), (1380, 0.06), (1440, 0)])
    }

    private static func ryzodegCurve() -> [InsulinCurvePoint] {
        curve([(0, 0), (20, 0.12), (60, 0.62), (120, 0.94), (180, 1), (240, 0.87), (300, 0.62), (360, 0.42), (480, 0.25), (720, 0.18),
               (1080, 0.16), (1440, 0.14)], forceZeroEndpoints: false)
    }

    private static func lisproMix5050Reference() -> [InsulinCurvePoint] {
        curve([(0, 0), (60, 0.50), (120, 1), (180, 0.94), (240, 0.76), (300, 0.50), (360, 0.42), (480, 0.34), (600, 0.28), (720, 0.22),
               (900, 0.15), (1080, 0.10), (1320, 0.09)], forceZeroEndpoints: false)
    }

    private static func lisproMix7525Reference() -> [InsulinCurvePoint] {
        curve([(0, 0), (60, 0.45), (120, 1), (180, 0.94), (240, 0.70), (300, 0.52), (360, 0.48), (480, 0.43), (600, 0.38), (720, 0.31),
               (900, 0.23), (1080, 0.17), (1320, 0.13)], forceZeroEndpoints: false)
    }

    private static func humanMix7030Reference() -> [InsulinCurvePoint] {
        curve([(0, 0), (50, 0), (60, 0.18), (120, 0.72), (150, 0.90), (180, 0.98), (210, 1), (240, 0.96), (360, 0.65), (480, 0.47),
               (600, 0.28), (720, 0.23)], forceZeroEndpoints: false)
    }
}

// MARK: - Curve arithmetic (GlucoseTreatmentCurves / JournalIobMath)

enum InsulinCurveMath {
    /// Area under a piecewise-linear curve from its first point up to `minute`, in activity-minutes.
    static func integrate(_ points: [InsulinCurvePoint], upTo minute: Double) -> Double {
        guard points.count >= 2, minute > Double(points[0].minute) else { return 0 }
        var area = 0.0
        for index in 0..<(points.count - 1) {
            let start = points[index], end = points[index + 1]
            if minute <= Double(start.minute) { break }
            let segmentEnd = min(minute, Double(end.minute))
            let width = segmentEnd - Double(start.minute)
            if width <= 0 { continue }
            let fullWidth = Double(max(end.minute - start.minute, 1))
            let endFraction = min(max((segmentEnd - Double(start.minute)) / fullWidth, 0), 1)
            let endActivity = start.activity + (end.activity - start.activity) * endFraction
            area += (start.activity + endActivity) * 0.5 * width
            if minute <= Double(end.minute) { break }
        }
        return area
    }

    /// Fraction of a dose's total action delivered `elapsedMinutes` after it was given.
    static func cumulativeFraction(_ points: [InsulinCurvePoint], elapsedMinutes: Double) -> Double {
        guard points.count >= 2, elapsedMinutes > 0, let last = points.last else { return 0 }
        let total = integrate(points, upTo: Double(last.minute))
        guard total > 0.0001 else { return 0 }
        return min(max(integrate(points, upTo: elapsedMinutes) / total, 0), 1)
    }

    static func linearProgress(elapsedMinutes: Double, durationMinutes: Double) -> Double {
        guard elapsedMinutes > 0 else { return 0 }
        return min(max(elapsedMinutes / max(durationMinutes, 1), 0), 1)
    }

    /// Smoothstep over the absorption window: slow start, slow finish.
    static func mealProgress(elapsedMinutes: Double, durationMinutes: Double) -> Double {
        let x = linearProgress(elapsedMinutes: elapsedMinutes, durationMinutes: durationMinutes)
        return x * x * (3 - 2 * x)
    }
}

// MARK: - Treatments

/// A treatment detached from Core Data, as far as prediction and the insulin chart need it.
struct ExperimentalTreatment: Sendable, Hashable {
    enum Kind: Sendable, Hashable { case bolus, basalInjection, carbs, exercise }

    let date: Date
    let amount: Double
    let kind: Kind
    let notes: String?

    /// Protein and fat grams of a carb entry, written by the treatment editor as "P:20 F:15".
    var macros: (protein: Double, fat: Double)? {
        guard kind == .carbs, let notes else { return nil }
        let protein = Self.number(after: "P:", in: notes) ?? 0
        let fat = Self.number(after: "F:", in: notes) ?? 0
        return protein > 0 || fat > 0 ? (protein, fat) : nil
    }

    /// Exercise intensity, written by the treatment editor as "intensity:light|moderate|intense".
    var intensity: ExperimentalExerciseIntensity? {
        guard kind == .exercise, let notes = notes?.lowercased() else { return nil }
        return ExperimentalExerciseIntensity.allCases.first { notes.contains("intensity:" + $0.rawValue) }
    }

    static func number(after token: String, in notes: String) -> Double? {
        guard let range = notes.range(of: token, options: .caseInsensitive) else { return nil }
        let digits = notes[range.upperBound...].prefix { $0.isNumber || $0 == "." || $0 == "," }
        return Double(digits.replacingOccurrences(of: ",", with: "."))
    }

    /// The notes token the editor writes for protein and fat, nil when both are empty.
    static func macrosNotes(protein: Double?, fat: Double?) -> String? {
        let parts = [protein.flatMap { $0 > 0 ? "P:\(ExperimentalPredictionModel.compact($0))" : nil },
                     fat.flatMap { $0 > 0 ? "F:\(ExperimentalPredictionModel.compact($0))" : nil }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The insulin of a bolus or basal injection: named in the notes, else the configured default.
    func insulin(bolusDefault: InsulinProfile, basalDefault: InsulinProfile) -> InsulinProfile? {
        switch kind {
        case .bolus: return InsulinProfile.matching(notes: notes) ?? bolusDefault
        case .basalInjection: return InsulinProfile.matching(notes: notes) ?? basalDefault
        case .carbs, .exercise: return nil
        }
    }
}

extension ExperimentalTreatment {
    /// Fetches the treatments in a window on `context`'s queue (the caller must be on it).
    static func fetch(from start: Date, to end: Date, in context: NSManagedObjectContext, policy: DataFlowPolicy) -> [ExperimentalTreatment]? {
        let request = TreatmentEntry.fetchRequest()
        request.predicate = NSPredicate(
            format: "date >= %@ AND date <= %@ AND (treatmentdeleted == NO OR treatmentdeleted == nil) AND treatmentType IN %@",
            start as NSDate, end as NSDate,
            [TreatmentType.Insulin.rawValue, TreatmentType.BasalInjection.rawValue, TreatmentType.Carbs.rawValue, TreatmentType.Exercise.rawValue])
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
        // A basal injection is stored with Nightscout's Note event type, so once uploaded the source
        // filter took it for an imported note and dropped it: Tresiba then had no activity layer and
        // no basal on board. Basal injections are only ever logged in xDrip or synced back as the
        // same record, so they always count (CareLink never sends them).
        return (try? context.fetch(request))?.filter {
            $0.treatmentType == .BasalInjection || TherapyMetricsManager.includesTherapyTreatment($0, policy: policy)
        }.compactMap { entry -> ExperimentalTreatment? in
            let kind: ExperimentalTreatment.Kind
            switch entry.treatmentType {
            case .Insulin: kind = .bolus
            case .BasalInjection: kind = .basalInjection
            case .Carbs: kind = .carbs
            case .Exercise: kind = .exercise
            default: return nil
            }
            return ExperimentalTreatment(date: entry.date, amount: entry.value, kind: kind, notes: entry.notes)
        }
    }
}

extension TherapyMetricsManager {
    /// Boluses, basal injections, carbs and exercise in a window, from the sources the IOB/COB
    /// estimate also uses. Returns nil when Core Data is not available.
    func experimentalTreatments(from start: Date, to end: Date) async -> [ExperimentalTreatment]? {
        guard let coreDataManager = configuredCoreDataManager else { return nil }
        let policy = UserDefaults.standard.dataFlowPolicy
        let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator
        return await withCheckedContinuation { continuation in
            let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            context.persistentStoreCoordinator = coordinator
            context.perform {
                continuation.resume(returning: ExperimentalTreatment.fetch(from: start, to: end, in: context, policy: policy))
            }
        }
    }
}

// MARK: - Adaptive Status widget

extension AdaptiveActiveInsulin {
    /// Insulin on board from each insulin's own curve, the number the chart's active insulin card shows
    /// (rapid insulins only). Nil hides the tile: nothing is on board and no such dose was logged in the
    /// last day.
    init?(curveTreatments treatments: [ExperimentalTreatment], model: ExperimentalPredictionModel, at date: Date) {
        let onBoard = ExperimentalDoseCalculator.insulinOnBoard(treatments: treatments, model: model, at: date)
        let hasRecentDose = treatments.contains {
            $0.date <= date && date.timeIntervalSince($0.date) <= TherapyModelSettings.visibilityInterval && $0.amount > 0
                && $0.insulin(bolusDefault: model.bolusInsulin, basalDefault: model.basalInsulin)?.countsTowardPrediction == true
        }
        guard onBoard > 0 || hasRecentDose else { return nil }
        units = Self.shown(onBoard)
    }
}

// MARK: - Predicted low alert

/// The experimental alert that warns before the forecast reaches the low value.
enum PredictedLowAlert {
    static let leadChoices = [15, 20, 25, 30, 45]
    static let defaultLeadMinutes = 20

    /// The first forecast point within `leadMinutes` below the threshold, while the current
    /// reading is still at or above it (a current low is the low alert's job).
    static func crossing(forecast: [GlucosePredictionPoint], currentMgDl: Double, thresholdMgDl: Double,
                         leadMinutes: Int) -> (minutes: Int, mgDl: Double)? {
        guard currentMgDl >= thresholdMgDl, let baseline = forecast.first?.date else { return nil }
        let limit = baseline.addingTimeInterval(TimeInterval(leadMinutes * 60))
        guard let point = forecast.dropFirst().first(where: { $0.date <= limit && $0.value < thresholdMgDl }) else { return nil }
        return (Int((point.date.timeIntervalSince(baseline) / 60).rounded()), point.value)
    }

    /// Treatments the forecast needs, fetched on the main context for the alert check.
    static func treatments(in context: NSManagedObjectContext, now: Date = Date()) -> [ExperimentalTreatment] {
        var result: [ExperimentalTreatment] = []
        context.performAndWait {
            result = ExperimentalTreatment.fetch(from: now.addingTimeInterval(-ExperimentalPredictionModel.lookBack),
                                                 to: now.addingTimeInterval(6 * 60 * 60), in: context,
                                                 policy: UserDefaults.standard.dataFlowPolicy) ?? []
        }
        return result
    }
}

/// The experimental alert that warns before the forecast reaches the high value (JugglucoNG PRE_HIGH).
enum PredictedHighAlert {
    static let defaultLeadMinutes = 30

    /// The first forecast point within `leadMinutes` above the threshold, while the current reading
    /// is still at or below it (a current high is the high alert's job).
    static func crossing(forecast: [GlucosePredictionPoint], currentMgDl: Double, thresholdMgDl: Double,
                         leadMinutes: Int) -> (minutes: Int, mgDl: Double)? {
        guard currentMgDl <= thresholdMgDl, let baseline = forecast.first?.date else { return nil }
        let limit = baseline.addingTimeInterval(TimeInterval(leadMinutes * 60))
        guard let point = forecast.dropFirst().first(where: { $0.date <= limit && $0.value > thresholdMgDl }) else { return nil }
        return (Int((point.date.timeIntervalSince(baseline) / 60).rounded()), point.value)
    }

    /// JugglucoNG `ForecastIobCoverage.covered` with factor 1: the remaining effect of the insulin
    /// on board (classic IOB × sensitivity, not eIOB, so a bolus that has not started acting
    /// counts in full) is at least the projected overshoot. Missing or zero inputs never cover.
    static func insulinCovers(projectedMgDl: Double, thresholdMgDl: Double, iobUnits: Double, insulinSensitivityMgDl: Double,
                              coverageFactor: Double = 1) -> Bool {
        guard coverageFactor.isFinite, coverageFactor > 0, iobUnits.isFinite, iobUnits > 0,
              insulinSensitivityMgDl.isFinite, insulinSensitivityMgDl > 0, projectedMgDl.isFinite, thresholdMgDl.isFinite else { return false }
        let overshoot = projectedMgDl - thresholdMgDl
        guard overshoot > 0 else { return false }
        return iobUnits * insulinSensitivityMgDl >= overshoot * coverageFactor
    }
}

/// The experimental alert for a high that does not come down (JugglucoNG PERSISTENT_HIGH): glucose has
/// stayed above the alert value for the whole duration set in Settings > Experimental features, "the
/// correction was not enough".
///
/// JugglucoNG keeps a timer in the alert runtime; here the run is replayed from the recent readings
/// (like `GDHDeltaRun`), so a restart of the app can neither lose nor invent it. Only a value at or
/// below the alert value, or a gap in the readings over 30 minutes, ends the run. While glucose falls at
/// least 1.0 mg/dL a minute (`FallSuppressionPolicy.fallingSuppresses`) the alert stays quiet, but the
/// fall does not end the run: when glucose stagnates above the value again the high phase was
/// continuous, so the alert does not wait out a fresh duration. It is a separate alert with its own
/// snooze, so a snoozed High alarm does not hold it back.
enum PersistentHighAlert {
    static let durationChoices = [30, 45, 60, 90, 120, 180]
    static let defaultDurationMinutes = 60
    /// JugglucoNG `AlertDefaults.FALL_RATE_SUPPRESS_MGDL_PER_MIN`.
    static let fallRateLimitMgDlPerMinute = 1.0
    /// Two consecutive readings further apart than this end the run: nothing is known about the time between.
    static let maximumGap: TimeInterval = 30 * 60
    /// The rate is the slope against the nearest reading at least 4 minutes older, at most 15 minutes back.
    static let rateMinimumSpan: TimeInterval = 4 * 60
    static let rateMaximumSpan: TimeInterval = 15 * 60
    /// Readings fetched for the replay: the longest duration plus an hour.
    static let history: TimeInterval = 4 * 60 * 60

    private static func valid(_ readings: [(date: Date, mgDl: Double)]) -> [(date: Date, mgDl: Double)] {
        readings.filter { $0.mgDl > 0 }.sorted { $0.date < $1.date }
    }

    /// When the run of readings above the value that ends at the newest reading began; nil when the
    /// newest reading is not above the value. `readings` oldest first.
    static func runStart(_ readings: [(date: Date, mgDl: Double)], thresholdMgDl: Double) -> Date? {
        let ordered = valid(readings)
        guard thresholdMgDl > 0, let newest = ordered.last, newest.mgDl > thresholdMgDl else { return nil }
        var start = newest.date
        for reading in ordered.dropLast().reversed() {
            guard reading.mgDl > thresholdMgDl, start.timeIntervalSince(reading.date) <= maximumGap else { break }
            start = reading.date
        }
        return start
    }

    /// Change per minute between the newest reading and the nearest one at least 4 minutes older; nil
    /// when that reading is more than 15 minutes back or there is none. `readings` oldest first.
    static func ratePerMinute(_ readings: [(date: Date, mgDl: Double)]) -> Double? {
        let ordered = valid(readings)
        guard let newest = ordered.last,
              let reference = ordered.dropLast().last(where: { newest.date.timeIntervalSince($0.date) >= rateMinimumSpan })
        else { return nil }
        let span = newest.date.timeIntervalSince(reference.date)
        guard span <= rateMaximumSpan else { return nil }
        return (newest.mgDl - reference.mgDl) / (span / 60)
    }

    /// JugglucoNG `FallSuppressionPolicy.fallingSuppresses`: quiet while glucose falls at least `limit`
    /// mg/dL a minute; an unknown rate never suppresses, a limit of 0 or less switches it off.
    static func fallingSuppresses(ratePerMinute rate: Double?, limit: Double = PersistentHighAlert.fallRateLimitMgDlPerMinute) -> Bool {
        guard let rate, rate.isFinite, limit.isFinite, limit > 0 else { return false }
        return rate <= -limit
    }

    /// The minutes glucose has been above the value when the alert is to fire now: the run that ends at
    /// the newest reading has lasted the duration and glucose is not falling fast. nil otherwise.
    static func minutesAbove(_ readings: [(date: Date, mgDl: Double)], thresholdMgDl: Double, durationMinutes: Int) -> Int? {
        guard durationMinutes > 0, let start = runStart(readings, thresholdMgDl: thresholdMgDl),
              let newest = valid(readings).last else { return nil }
        let elapsed = newest.date.timeIntervalSince(start)
        guard elapsed >= TimeInterval(durationMinutes * 60),
              !fallingSuppresses(ratePerMinute: ratePerMinute(readings)) else { return nil }
        return Int(elapsed / 60)
    }
}

// MARK: - Sensitivity and carb ratio from history (fork extension)

/// Estimates insulin sensitivity and carb ratio from the person's own logged history, per period
/// of the prediction model, for the person to review: nothing is ever changed without a tap.
///
/// - Sensitivity, from **corrections**: one bolus of at least 0.5 U of an insulin that counts
///   toward the forecast, glucose at least 120 mg/dL, no carbs, exercise or other bolus from three
///   hours before to four hours after, readings throughout (no gap over 20 minutes) and none below
///   70 mg/dL (a low may have been treated with carbs nobody logged). Sensitivity = drop over four
///   hours ÷ (units × the share of the dose's action delivered by then).
/// - Carb ratio, from **meals**: carbs of at least 10 g within 30 minutes, bolused within 30 minutes
///   of the first, nothing else from three hours before to five hours after, readings throughout and
///   none below 70 mg/dL. With the model's sensitivity, the change over five hours is carbs × absorbed
///   share × sensitivity ÷ ratio − units × delivered share × sensitivity, solved for the ratio.
///
/// A period's suggestion is the median of at least `minimumEvents` events, and only within the
/// settings' ranges. Unlogged food, exercise, illness, stress and sensor error all bend it.
enum TherapyParameterEstimator {
    enum Parameter: String, Sendable { case sensitivity, carbRatio }

    struct Suggestion: Hashable, Sendable {
        /// Start of the model period, minutes after midnight; nil for the single values (before the first period).
        let periodStartMinute: Int?
        let parameter: Parameter
        /// mg/dL per unit, or grams per unit.
        let suggested: Double
        let current: Double
        let events: Int
    }

    static let minimumEvents = 3
    static let minimumCorrectionUnits = 0.5
    static let minimumCorrectionStartMgDl = 120.0
    static let minimumMealGrams = 10.0
    static let lowLimitMgDl = 70.0
    static let maximumGap: TimeInterval = 20 * 60
    static let quietBefore: TimeInterval = 3 * 60 * 60
    static let correctionWindow: TimeInterval = 4 * 60 * 60
    static let mealWindow: TimeInterval = 5 * 60 * 60
    static let mealCluster: TimeInterval = 30 * 60
    static let historyDays = 28

    /// One estimate per usable event, with the period it belongs to.
    struct Event: Hashable, Sendable {
        let date: Date
        let parameter: Parameter
        let value: Double
    }

    /// Glucose at `date` from ascending readings, interpolated across at most `maximumGap`.
    static func glucose(at date: Date, readings: [(date: Date, mgDl: Double)]) -> Double? {
        PredictionAccuracy.actual(at: date, readings: readings, maximumGap: maximumGap)
    }

    /// Readings cover `from...to` without a gap over `maximumGap` and none is below the low limit.
    static func isClean(from: Date, to: Date, readings: [(date: Date, mgDl: Double)]) -> Bool {
        let inside = readings.filter { $0.date >= from.addingTimeInterval(-maximumGap) && $0.date <= to.addingTimeInterval(maximumGap) }
        guard let first = inside.first, let last = inside.last, first.date <= from, last.date >= to else { return false }
        for (previous, next) in zip(inside, inside.dropFirst()) where next.date.timeIntervalSince(previous.date) > maximumGap { return false }
        return !inside.contains { $0.date >= from && $0.date <= to && $0.mgDl < lowLimitMgDl }
    }

    private static func countsAsInsulin(_ treatment: ExperimentalTreatment, model: ExperimentalPredictionModel) -> Bool {
        guard treatment.kind == .bolus || treatment.kind == .basalInjection, treatment.amount.isFinite, treatment.amount > 0 else { return false }
        return treatment.insulin(bolusDefault: model.bolusInsulin, basalDefault: model.basalInsulin)?.countsTowardPrediction == true
    }

    /// Share of a dose's action delivered `minutes` after it.
    private static func deliveredShare(_ treatment: ExperimentalTreatment, model: ExperimentalPredictionModel, minutes: Double) -> Double {
        guard let insulin = treatment.insulin(bolusDefault: model.bolusInsulin, basalDefault: model.basalInsulin) else { return 0 }
        let points = InsulinCurveCatalogue.curve(for: insulin, units: treatment.amount, bodyWeightKg: model.bodyWeightKg)
        return InsulinCurveMath.cumulativeFraction(points, elapsedMinutes: minutes)
    }

    static func events(readings unsorted: [(date: Date, mgDl: Double)], treatments unsortedTreatments: [ExperimentalTreatment],
                       model: ExperimentalPredictionModel) -> [Event] {
        let readings = unsorted.filter { $0.mgDl > 0 && $0.mgDl.isFinite }.sorted { $0.date < $1.date }
        let treatments = unsortedTreatments.sorted { $0.date < $1.date }
        let insulin = treatments.filter { countsAsInsulin($0, model: model) }
        let carbs = treatments.filter { $0.kind == .carbs && $0.amount.isFinite && $0.amount > 0 }
        let exercise = treatments.filter { $0.kind == .exercise }
        func any(_ list: [ExperimentalTreatment], from: Date, to: Date) -> Bool {
            list.contains { $0.date >= from && $0.date <= to }
        }
        var events: [Event] = []

        // Corrections.
        for bolus in insulin where bolus.kind == .bolus && bolus.amount >= minimumCorrectionUnits {
            let start = bolus.date, end = start.addingTimeInterval(correctionWindow)
            let quietStart = start.addingTimeInterval(-quietBefore)
            guard !any(carbs, from: quietStart, to: end), !any(exercise, from: quietStart, to: end),
                  !insulin.contains(where: { $0.date >= quietStart && $0.date <= end && $0 != bolus }),
                  isClean(from: start, to: end, readings: readings),
                  let before = glucose(at: start, readings: readings), before >= minimumCorrectionStartMgDl,
                  let after = glucose(at: end, readings: readings) else { continue }
            let share = deliveredShare(bolus, model: model, minutes: correctionWindow / 60)
            guard share > 0.05 else { continue }
            let sensitivity = (before - after) / (bolus.amount * share)
            guard ExperimentalPredictionModel.insulinSensitivityRange.contains(sensitivity) else { continue }
            events.append(Event(date: start, parameter: .sensitivity, value: sensitivity))
        }

        // Meals: a cluster starts at a carb entry with no carbs in the three hours before.
        for first in carbs {
            let start = first.date, clusterEnd = start.addingTimeInterval(mealCluster), end = start.addingTimeInterval(mealWindow)
            let quietStart = start.addingTimeInterval(-quietBefore)
            guard !carbs.contains(where: { $0.date >= quietStart && $0.date < start }) else { continue }
            let meal = carbs.filter { $0.date >= start && $0.date <= clusterEnd }
            let grams = meal.reduce(0) { $0 + $1.amount }
            let boluses = insulin.filter { $0.kind == .bolus && abs($0.date.timeIntervalSince(start)) <= mealCluster }
            guard grams >= minimumMealGrams, !boluses.isEmpty,
                  !carbs.contains(where: { $0.date > clusterEnd && $0.date <= end }),
                  !insulin.contains(where: { $0.date >= quietStart && $0.date <= end && abs($0.date.timeIntervalSince(start)) > mealCluster }),
                  !any(exercise, from: quietStart, to: end),
                  isClean(from: start, to: end, readings: readings),
                  let before = glucose(at: start, readings: readings), let after = glucose(at: end, readings: readings) else { continue }
            let parameters = model.parameters(at: start)
            let sensitivity = parameters.insulinSensitivityMgDl
            let insulinEffect = boluses.reduce(0) {
                $0 + $1.amount * deliveredShare($1, model: model, minutes: end.timeIntervalSince($1.date) / 60) * sensitivity
            }
            let carbRise = meal.reduce(0) { total, entry in
                let rate = min(max(parameters.carbAbsorption, ExperimentalPredictionModel.carbAbsorptionRange.lowerBound),
                               ExperimentalPredictionModel.carbAbsorptionRange.upperBound)
                let duration = min(max(entry.amount / rate * 60, 30), 360)
                return total + entry.amount * InsulinCurveMath.mealProgress(elapsedMinutes: end.timeIntervalSince(entry.date) / 60,
                                                                           durationMinutes: duration) * sensitivity
            }
            let denominator = after - before + insulinEffect
            guard denominator > 0 else { continue }
            let ratio = carbRise / denominator
            guard ExperimentalPredictionModel.carbRatioRange.contains(ratio) else { continue }
            events.append(Event(date: start, parameter: .carbRatio, value: ratio))
        }
        return events
    }

    /// Start minute of the model period `date` falls in, nil before the first period.
    static func periodStart(of date: Date, model: ExperimentalPredictionModel) -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = model.timeZone
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        return ExperimentalPredictionPeriod.sanitized(model.periods).last { $0.startMinute <= minute }?.startMinute
    }

    static func median(_ values: [Double]) -> Double? {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// Suggestions per period and parameter with at least `minimumEvents` events, in period order.
    static func suggestions(events: [Event], model: ExperimentalPredictionModel) -> [Suggestion] {
        let periods = ExperimentalPredictionPeriod.sanitized(model.periods)
        let starts: [Int?] = [nil] + periods.map { Optional($0.startMinute) }
        var result: [Suggestion] = []
        for start in starts {
            let current = periods.first { $0.startMinute == start }
            for parameter in [Parameter.sensitivity, .carbRatio] {
                let values = events.filter { $0.parameter == parameter && periodStart(of: $0.date, model: model) == start }.map(\.value)
                guard values.count >= minimumEvents, let suggested = median(values) else { continue }
                let currentValue: Double
                switch parameter {
                case .sensitivity: currentValue = current?.insulinSensitivityMgDl ?? model.insulinSensitivityMgDl
                case .carbRatio: currentValue = current?.carbRatio ?? model.carbRatio
                }
                result.append(Suggestion(periodStartMinute: start, parameter: parameter, suggested: suggested,
                                         current: currentValue, events: values.count))
            }
        }
        return result
    }

    /// Writes a suggestion into the settings: the single value, or that period's value.
    static func apply(_ suggestion: Suggestion, defaults: UserDefaults = .standard) {
        guard let start = suggestion.periodStartMinute else {
            switch suggestion.parameter {
            case .sensitivity: defaults.experimentalPredictionInsulinSensitivityMgDl = suggestion.suggested
            case .carbRatio: defaults.experimentalPredictionCarbRatio = suggestion.suggested
            }
            return
        }
        var periods = defaults.experimentalPredictionPeriods
        guard let index = periods.firstIndex(where: { $0.startMinute == start }) else { return }
        switch suggestion.parameter {
        case .sensitivity: periods[index].insulinSensitivityMgDl = suggestion.suggested
        case .carbRatio: periods[index].carbRatio = suggestion.suggested
        }
        defaults.experimentalPredictionPeriods = periods
    }

    /// Readings and treatments of the last four weeks, on a background context.
    static func load(coreDataManager: CoreDataManager, now: Date = Date()) async -> (readings: [(date: Date, mgDl: Double)], treatments: [ExperimentalTreatment])? {
        let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator
        let policy = UserDefaults.standard.dataFlowPolicy
        let from = now.addingTimeInterval(-TimeInterval(historyDays) * 24 * 60 * 60)
        return await withCheckedContinuation { continuation in
            let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            context.persistentStoreCoordinator = coordinator
            context.perform {
                guard let readings = AdaptiveForecastStore.fetchReadings(in: context, from: from, to: now),
                      let treatments = ExperimentalTreatment.fetch(from: from.addingTimeInterval(-quietBefore), to: now, in: context, policy: policy)
                else { continuation.resume(returning: nil); return }
                let pairs = zip(readings.times, readings.mgDl).map { (date: Date(timeIntervalSince1970: $0.0), mgDl: $0.1) }
                continuation.resume(returning: (pairs, treatments))
            }
        }
    }
}

// MARK: - Dose hints (JugglucoNG data/prediction/StateDoseHint.kt)

/// JugglucoNG's `StateDoseHintCalculator`: a hint read off the current state, not off the far end
/// of the forecast.
///
/// - Falling with insulin on board, and on the current rate below the dose target within the
///   horizon: the carbs that raise the projection back to the target, rounded up.
/// - High and not coming down (or, when enabled, in range but well above the target): the insulin
///   the gap needs after subtracting ALL insulin on board, on the current value, rounded down to
///   half a unit.
///
/// The two errors are not symmetric: too many carbs show within the hour, too much insulin only
/// hours later. Within 20 mg/dL of the target nothing is hinted. It is arithmetic on the logged
/// treatments and the model's sensitivity and carb ratio, never medical advice.
enum DoseHintCalculator {
    struct Hint: Equatable, Sendable {
        let isCarbs: Bool
        /// Grams for carbs, units for insulin.
        let amount: Double
        let targetMgDl: Double
        /// When the state is still ahead (carbs); nil for insulin, which is about now.
        let minutesAhead: Int?
    }

    static let defaultTargetMgDl = 90.0
    static let targetRange = 70.0...180.0
    static let horizonMinutes = 45.0
    static let trendWindowMinutes = 30.0
    static let trendMinimumSamples = 3
    static let trendMinimumSpanMinutes = 10.0
    static let fallFloor = 0.3
    static let stagnantSlope = -0.2
    static let riseMinimumSpanMinutes = 20.0
    static let hysteresisMgDl = 20.0
    static let inRangeMarginMgDl = 25.0
    static let minimumCarbsGrams = 5.0
    static let penStepUnits = 0.5
    static let maximumReadingAge: TimeInterval = 15 * 60

    /// `TrendEngine.recencyWeightedSlope`: least squares with weights decaying over five reading
    /// intervals, mg/dL per minute. `readings` ascending.
    static func recencyWeightedSlope(_ readings: [(date: Date, mgDl: Double)]) -> Double? {
        guard readings.count >= 2, let newest = readings.last?.date else { return nil }
        let gaps = zip(readings, readings.dropFirst()).map { $1.date.timeIntervalSince($0.date) / 60 }.filter { $0 > 0 }.sorted()
        guard !gaps.isEmpty else { return nil }
        let tau = 5 * gaps[gaps.count / 2]
        guard tau.isFinite, tau > 0 else { return nil }
        var sw = 0.0, sx = 0.0, sy = 0.0, sxy = 0.0, sxx = 0.0
        for reading in readings {
            let x = reading.date.timeIntervalSince(newest) / 60
            let weight = exp(x / tau)
            sw += weight; sx += weight * x; sy += weight * reading.mgDl
            sxy += weight * x * reading.mgDl; sxx += weight * x * x
        }
        let denominator = sw * sxx - sx * sx
        guard denominator > 1e-6 else { return nil }
        let slope = (sw * sxy - sx * sy) / denominator
        return slope.isFinite ? slope : nil
    }

    /// - Parameters:
    ///   - readings: date and mg/dL, any order.
    ///   - highMgDl: upper bound of the target range, which tells "high" from "in range".
    ///   - iobUnits: all insulin on board, including doses that have not started acting.
    static func hint(readings: [(date: Date, mgDl: Double)], highMgDl: Double, targetMgDl: Double, iobUnits: Double,
                     insulinSensitivityMgDl: Double, carbRatio: Double, correctInRange: Bool, now: Date) -> Hint? {
        let valid = readings.filter { $0.mgDl.isFinite && $0.mgDl > 0 && $0.date <= now }.sorted { $0.date < $1.date }
        guard let latest = valid.last, now.timeIntervalSince(latest.date) <= maximumReadingAge,
              targetMgDl.isFinite, targetMgDl > 0, insulinSensitivityMgDl.isFinite, insulinSensitivityMgDl > 0,
              abs(latest.mgDl - targetMgDl) > hysteresisMgDl, iobUnits.isFinite, iobUnits >= 0 else { return nil }
        let window = valid.filter { latest.date.timeIntervalSince($0.date) <= trendWindowMinutes * 60 }
        guard window.count >= trendMinimumSamples, let first = window.first else { return nil }
        let span = latest.date.timeIntervalSince(first.date) / 60
        guard span >= trendMinimumSpanMinutes, let slope = recencyWeightedSlope(window) else { return nil }

        if slope <= -fallFloor {
            // A measured five-minute rise overrules the smoothed fall: no carbs against it.
            if let previous = valid.last(where: { latest.date.timeIntervalSince($0.date) >= 4 * 60 }),
               latest.date.timeIntervalSince(previous.date) <= 10 * 60, latest.mgDl > previous.mgDl { return nil }
            // A fall with nothing on board is not being driven by insulin.
            guard iobUnits > 0, carbRatio.isFinite, carbRatio > 0 else { return nil }
            let minutesAhead = latest.mgDl <= targetMgDl ? 0 : (targetMgDl - latest.mgDl) / slope
            guard minutesAhead.isFinite, minutesAhead >= 0, minutesAhead <= horizonMinutes else { return nil }
            let riseNeeded = targetMgDl - (latest.mgDl + slope * horizonMinutes)
            guard riseNeeded > 0 else { return nil }
            let grams = (riseNeeded / insulinSensitivityMgDl * carbRatio).rounded(.up)
            guard grams.isFinite, grams >= minimumCarbsGrams else { return nil }
            return Hint(isCarbs: true, amount: grams, targetMgDl: targetMgDl, minutesAhead: Int(minutesAhead.rounded()))
        }

        guard highMgDl.isFinite, span >= riseMinimumSpanMinutes, slope >= stagnantSlope else { return nil }
        if latest.mgDl <= highMgDl {
            guard correctInRange, latest.mgDl > targetMgDl + inRangeMarginMgDl else { return nil }
        }
        let needed = (latest.mgDl - targetMgDl) / insulinSensitivityMgDl - iobUnits
        guard needed.isFinite, needed > 0 else { return nil }
        // Down to the step, never up: rounding up hands out insulin the arithmetic did not ask for.
        let units = (needed / penStepUnits + 1e-4).rounded(.down) * penStepUnits
        guard units >= penStepUnits else { return nil }
        return Hint(isCarbs: false, amount: units, targetMgDl: targetMgDl, minutesAhead: nil)
    }
}

// MARK: - Dose calculator (Glucy data/journal/JournalDoseCalculator.kt)

/// The dose suggested under a new carb entry: Glucy's arithmetic (food by the carb ratio, a correction
/// down to the dose target, the insulin on board counted against the correction only) with stricter
/// rules here. It never uses the preset carb ratio or sensitivity, suggests nothing below the low value,
/// and rounds down to the pen step (Glucy rounds to the nearest half unit and gives at least half a
/// unit). Arithmetic on the logged treatments, never medical advice.
enum ExperimentalDoseCalculator {
    struct Reading: Equatable, Sendable {
        let date: Date
        let mgDl: Double
    }

    struct Request: Sendable {
        var carbs: Double?
        var protein: Double?
        var fat: Double?
        var macrosEnabled = false
        var mealDate: Date
        /// The newest glucose reading; ignored when older than `DoseHintCalculator.maximumReadingAge`.
        var reading: Reading?
        /// Units of the forecast's insulins still to act; nil when the treatments could not be read.
        var insulinOnBoard: Double?
        var carbRatio: Double
        var sensitivityMgDl: Double
        var targetMgDl: Double
        var lowMgDl: Double
        var stepUnits: Double
        /// The person set the carb ratio and the sensitivity; the presets are never used for a dose.
        var hasOwnValues: Bool
        /// A pump or an AID system owns insulin on board.
        var externalInsulin: Bool
    }

    struct Suggestion: Equatable, Sendable {
        let foodUnits: Double
        let correctionUnits: Double
        /// Insulin on board counted against the correction, never against the food.
        let creditUnits: Double
        /// Food plus correction, rounded down to the pen step.
        let totalUnits: Double
        /// The reading the correction used; nil without one from the last 15 minutes (food only).
        let glucoseMgDl: Double?
        let insulinOnBoard: Double
    }

    enum Advice: Equatable, Sendable {
        case externalInsulin, needsOwnValues, notNow, noTreatments, noCarbs, tooMuch
        case low(mgDl: Double)
        case suggestion(Suggestion)
    }

    static let maximumUnits = 50.0
    /// A meal logged further from now than this gets no suggestion: the glucose and insulin on board of
    /// now say nothing about it.
    static let mealTimeTolerance: TimeInterval = 15 * 60

    /// Glucy `insulinForCarbs` before rounding. A nil glucose adds no correction.
    static func units(doseCarbs: Double, glucoseMgDl: Double?, carbRatio: Double, sensitivityMgDl: Double,
                      targetMgDl: Double, insulinOnBoard: Double) -> (food: Double, correction: Double, credit: Double)? {
        guard doseCarbs.isFinite, doseCarbs > 0, carbRatio.isFinite, carbRatio > 0 else { return nil }
        var needed = 0.0
        if let glucose = glucoseMgDl {
            guard glucose.isFinite, glucose > 0, sensitivityMgDl.isFinite, sensitivityMgDl > 0,
                  targetMgDl.isFinite, targetMgDl > 0 else { return nil }
            needed = max((glucose - targetMgDl) / sensitivityMgDl, 0)
        }
        let onBoard = insulinOnBoard.isFinite && insulinOnBoard > 0 ? insulinOnBoard : 0
        let credit = min(needed, onBoard)
        return (food: doseCarbs / carbRatio, correction: max(needed - credit, 0), credit: credit)
    }

    /// Down to the step, never up.
    static func roundedDown(_ units: Double, step: Double) -> Double {
        let step = step.isFinite && step > 0 ? step : DoseHintCalculator.penStepUnits
        return (units / step + 1e-4).rounded(.down) * step
    }

    /// Insulin of the forecast's insulins still to act at `date`, as the dose hints count it.
    static func insulinOnBoard(treatments: [ExperimentalTreatment], model: ExperimentalPredictionModel, at date: Date) -> Double {
        InsulinActivityStack.onBoard(treatments: treatments, at: date, bolusDefault: model.bolusInsulin,
                                     basalDefault: model.basalInsulin, bodyWeightKg: model.bodyWeightKg)
            .filter { $0.insulin.countsTowardPrediction }.reduce(0) { $0 + $1.units }
    }

    static func advice(_ request: Request, now: Date) -> Advice {
        if request.externalInsulin { return .externalInsulin }
        guard request.hasOwnValues else { return .needsOwnValues }
        guard abs(now.timeIntervalSince(request.mealDate)) <= mealTimeTolerance else { return .notNow }
        guard let onBoard = request.insulinOnBoard else { return .noTreatments }
        let reading = request.reading.flatMap { reading -> Reading? in
            let age = now.timeIntervalSince(reading.date)
            let fresh = age >= 0 && age <= DoseHintCalculator.maximumReadingAge
            return fresh && reading.mgDl.isFinite && reading.mgDl > 0 ? reading : nil
        }
        if let reading, reading.mgDl < request.lowMgDl { return .low(mgDl: reading.mgDl) }
        guard let carbs = request.carbs, carbs.isFinite, carbs > 0 else { return .noCarbs }
        let tail = request.macrosEnabled
            ? ExperimentalFoodMath.tailEquivalentCarbs(protein: request.protein ?? 0, fat: request.fat ?? 0) : 0
        guard let units = units(doseCarbs: carbs + tail, glucoseMgDl: reading?.mgDl, carbRatio: request.carbRatio,
                                sensitivityMgDl: request.sensitivityMgDl, targetMgDl: request.targetMgDl,
                                insulinOnBoard: onBoard) else { return .needsOwnValues }
        let total = roundedDown(units.food + units.correction, step: request.stepUnits)
        guard total.isFinite, total <= maximumUnits else { return .tooMuch }
        return .suggestion(Suggestion(foodUnits: units.food, correctionUnits: units.correction, creditUnits: units.credit,
                                      totalUnits: total, glucoseMgDl: reading?.mgDl, insulinOnBoard: onBoard))
    }
}

/// A suggestion written out as a sum that can be followed line by line. It only words what `advice` worked out. The
/// insulin on board is already taken off `Suggestion.correctionUnits`, so the correction is shown before and after it,
/// and never as one more part of the total.
struct DoseCalculation: Equatable {
    let food: Double
    /// The correction before the insulin on board is taken off.
    let fullCorrection: Double
    /// What the insulin on board takes off the correction.
    let credit: Double
    /// What is left of the correction.
    let correction: Double
    let total: Double
    let step: Double
    /// Carbs the protein and fat count as; zero when they are not logged.
    let tailCarbs: Double

    init(_ suggestion: ExperimentalDoseCalculator.Suggestion, request: ExperimentalDoseCalculator.Request) {
        // Rounded first, so that the numbers shown add up.
        food = Self.hundredths(suggestion.foodUnits)
        credit = Self.hundredths(suggestion.creditUnits)
        correction = Self.hundredths(suggestion.correctionUnits)
        fullCorrection = Self.hundredths(credit + correction)
        total = suggestion.totalUnits
        step = request.stepUnits
        tailCarbs = request.macrosEnabled
            ? ExperimentalFoodMath.tailEquivalentCarbs(protein: request.protein ?? 0, fat: request.fat ?? 0) : 0
    }

    private static func hundredths(_ value: Double) -> Double { (value * 100).rounded() / 100 }
}

// MARK: - Uncovered insulin (Glucy IobCobRisk.java)

/// Insulin acting soon that the carbs absorbing soon do not cover, projected with the sensitivity onto
/// the current glucose. A correction while high lands in range and warns about nothing.
enum ExperimentalIobCobRisk {
    enum Level: Equatable, Sendable { case none, borderline, veryLow }

    struct Warning: Equatable, Sendable {
        let level: Level
        /// Units acting in the next 30 minutes that no carbs absorbing then cover.
        let uncoveredUnits: Double
    }

    static let windowMinutes = 30.0

    /// Glucy `IobCobRisk.classify`; invalid settings fall back to its defaults.
    static func classify(iobUnits: Double, cobGrams: Double, carbRatio: Double, sensitivityMgDl: Double,
                         glucoseMgDl: Double, lowMgDl: Double, veryLowMgDl: Double) -> Level {
        guard iobUnits.isFinite, iobUnits > 0, glucoseMgDl.isFinite, glucoseMgDl > 0 else { return .none }
        let carbs = cobGrams.isFinite && cobGrams > 0 ? cobGrams : 0
        let ratio = carbRatio.isFinite && carbRatio > 0 ? carbRatio : ExperimentalPredictionModel.defaultCarbRatio
        let sensitivity = sensitivityMgDl.isFinite && sensitivityMgDl > 0 ? sensitivityMgDl
            : ExperimentalPredictionModel.defaultInsulinSensitivityMgDl
        let low = lowMgDl.isFinite && lowMgDl > 0 ? lowMgDl : 70
        let veryLow = min(veryLowMgDl.isFinite && veryLowMgDl > 0 ? veryLowMgDl : 54, low)
        let uncovered = max(0, iobUnits - carbs / ratio)
        guard uncovered > 0 else { return .none }
        let projected = glucoseMgDl - uncovered * sensitivity
        if projected < veryLow { return .veryLow }
        return projected < low ? .borderline : .none
    }

    /// Glucy's notification check (`JournalIobAccess`): the next 30 minutes of insulin against the next
    /// 30 minutes of carbs. Without carbs on board it warns only when asked to, because it cannot tell
    /// unlogged food from none.
    static func warning(treatments: [ExperimentalTreatment], model: ExperimentalPredictionModel, glucoseMgDl: Double,
                        lowMgDl: Double, veryLowMgDl: Double, includesNoCarbs: Bool, at now: Date) -> Warning? {
        let logged = treatments.filter { $0.date <= now }
        let onBoard = PredictedLowEvidence.carbsOnBoard(treatments: logged, model: model, at: now)
        guard onBoard > 0 || includesNoCarbs else { return nil }
        let later = now.addingTimeInterval(windowMinutes * 60)
        let carbs = max(onBoard - PredictedLowEvidence.carbsOnBoard(treatments: logged, model: model, at: later), 0)
        let insulin = PredictedLowEvidence.insulin(treatments: logged, model: model, at: now).next30
        let parameters = model.parameters(at: now)
        let level = classify(iobUnits: insulin, cobGrams: carbs, carbRatio: parameters.carbRatio,
                             sensitivityMgDl: parameters.insulinSensitivityMgDl, glucoseMgDl: glucoseMgDl,
                             lowMgDl: lowMgDl, veryLowMgDl: veryLowMgDl)
        guard level != .none else { return nil }
        return Warning(level: level, uncoveredUnits: insulin - carbs / max(parameters.carbRatio, 1))
    }
}

// MARK: - Predicted low evidence (JugglucoNG alerts/ForecastLow*.kt)

/// JugglucoNG's optional confirmation for the forecast-low alert ("Consider IOB and recent
/// glucose"): evidence rules, not probabilities, that decide whether a predicted low may alert
/// now. They never change the forecast, and the measured low alarms do not use them.
///
/// A candidate (glucose at or above the threshold, forecast below it, falling arrow, carbs on
/// board not covering the shortfall) alerts at once when glucose is within 15 mg/dL of the
/// threshold, when the current rate reaches it within ten minutes, or when the insulin acting in
/// the next 30 minutes explains at least half the distance (and 10 mg/dL). With no insulin on
/// board at all, a fall that only retraces a recent rise waits while glucose stays at its earlier
/// baseline. Anything else needs two readings at least a minute apart.
struct PredictedLowEvidence {
    enum Decision: Equatable {
        case noCandidate, coveredByCarbs, confirming, returningToBaseline
        case nearThreshold, imminent, insulinSupported, belowBaseline, confirmed

        var allowsAlert: Bool {
            switch self {
            case .nearThreshold, .imminent, .insulinSupported, .belowBaseline, .confirmed: return true
            case .noCandidate, .coveredByCarbs, .confirming, .returningToBaseline: return false
            }
        }
    }

    static let minimumConfirmation: TimeInterval = 60
    /// Accepts five-minute sensors; a longer gap starts a new run.
    static let maximumReadingGap: TimeInterval = 6 * 60
    static let nearThresholdMgDl = 15.0
    static let urgentMinutes = 10.0
    static let minimumInsulinEffectMgDl = 10.0
    /// JugglucoNG `TrendArrowAngle.FLAT_BELOW_RATE`: under 0.5 mg/dL per minute the arrow is flat.
    static let flatBelowRate = 0.5

    private var lastReadingDate: Date?
    private var previousValue: Double?
    private var firstCandidateDate: Date?
    private var candidates = 0
    private var thresholdMgDl: Double?

    mutating func reset() {
        previousValue = nil
        firstCandidateDate = nil
        candidates = 0
    }

    /// - Parameters:
    ///   - rate: mg/dL per minute, negative when falling.
    ///   - iobNext30: units of insulin that act in the next 30 minutes; nil when unknown.
    ///   - classicIOB: units still to act; nil when unknown.
    ///   - cobGrams: carbs still absorbing.
    ///   - recentRiseBaseline: `PredictedLowEvidence.recentRiseBaseline`.
    mutating func evaluate(currentMgDl: Double, thresholdMgDl threshold: Double, projectedMgDl: Double, rate: Double,
                           readingDate: Date, now: Date, iobNext30: Double?, classicIOB: Double?, cobGrams: Double,
                           carbRatio: Double, insulinSensitivityMgDl: Double, recentRiseBaseline: Double?) -> Decision {
        if thresholdMgDl != threshold {
            reset()
            thresholdMgDl = threshold
        }
        guard currentMgDl.isFinite, threshold.isFinite, threshold > 0, projectedMgDl.isFinite,
              currentMgDl >= threshold, projectedMgDl < threshold, rate < -Self.flatBelowRate,
              now >= readingDate, now.timeIntervalSince(readingDate) <= Self.maximumReadingGap else {
            reset()
            return .noCandidate
        }
        if Self.cobCoversLow(projectedMgDl: projectedMgDl, thresholdMgDl: threshold, cobGrams: cobGrams,
                             carbRatio: carbRatio, insulinSensitivityMgDl: insulinSensitivityMgDl) {
            reset()
            return .coveredByCarbs
        }
        if let last = lastReadingDate, readingDate < last {
            reset()
            return .noCandidate
        }
        if lastReadingDate.map({ readingDate > $0 }) ?? true {
            if let last = lastReadingDate, readingDate.timeIntervalSince(last) > Self.maximumReadingGap { reset() }
            if let previous = previousValue, currentMgDl > previous { reset() }
            lastReadingDate = readingDate
            previousValue = currentMgDl
            if candidates == 0 { firstCandidateDate = readingDate }
            candidates += 1
        }

        let distance = currentMgDl - threshold
        if distance <= Self.nearThresholdMgDl { return .nearThreshold }
        if distance / -rate <= Self.urgentMinutes { return .imminent }
        // Insulin only speeds eligibility up; missing values never switch the glucose-only path off.
        if let iobNext30, iobNext30 > 0, insulinSensitivityMgDl > 0,
           iobNext30 * insulinSensitivityMgDl >= max(Self.minimumInsulinEffectMgDl, distance * 0.5) {
            return .insulinSupported
        }
        // Only insulin that is explicitly absent supports reading a fall as the return from a rise.
        let noInsulin = (classicIOB.map { (0...0.0001).contains($0) } ?? false) && (iobNext30.map { (0...0.0001).contains($0) } ?? false)
        if noInsulin, let baseline = recentRiseBaseline, baseline.isFinite, baseline > threshold + Self.nearThresholdMgDl {
            return currentMgDl >= baseline - 3 ? .returningToBaseline : .belowBaseline
        }
        if candidates >= 2, let first = firstCandidateDate, readingDate.timeIntervalSince(first) >= Self.minimumConfirmation {
            return .confirmed
        }
        return .confirming
    }

    /// Remaining carbs can fill the forecast's shortfall (`ForecastLowSuppression.cobCoversLow`),
    /// with the prediction's carb ratio and sensitivity. Total remaining effect, not a promise that
    /// it is absorbed in time.
    static func cobCoversLow(projectedMgDl: Double, thresholdMgDl: Double, cobGrams: Double, carbRatio: Double,
                             insulinSensitivityMgDl: Double) -> Bool {
        guard cobGrams.isFinite, cobGrams > 0, carbRatio.isFinite, carbRatio > 0, insulinSensitivityMgDl.isFinite,
              insulinSensitivityMgDl > 0, projectedMgDl.isFinite, thresholdMgDl.isFinite, thresholdMgDl > 0 else { return false }
        return cobGrams / carbRatio * insulinSensitivityMgDl >= max(thresholdMgDl - projectedMgDl, 0)
    }

    /// `ForecastLowReturnToBaselineState.recentRiseBaselineMgdl`, over the last 45 minutes of
    /// readings (ascending): a quiet five-minute baseline (within 6 mg/dL) followed by a rise of at
    /// least 15 mg/dL over 3 to 15 minutes whose peak is at most 15 minutes old. Returns the baseline.
    static func recentRiseBaseline(readings: [(date: Date, mgDl: Double)], now: Date) -> Double? {
        // The trailing run without a gap longer than six minutes, at most 45 minutes long.
        var points: [(date: Date, mgDl: Double)] = []
        for reading in readings.sorted(by: { $0.date < $1.date }) where reading.mgDl.isFinite && reading.mgDl > 0 && reading.date <= now {
            if let last = points.last, reading.date.timeIntervalSince(last.date) > maximumReadingGap { points.removeAll() }
            points.append(reading)
        }
        guard let latest = points.last else { return nil }
        points = points.filter { latest.date.timeIntervalSince($0.date) <= 45 * 60 }
        guard points.count >= 5 else { return nil }
        let minute: TimeInterval = 60
        for endIndex in stride(from: points.count - 2, through: 0, by: -1) {
            let end = points[endIndex]
            let baseline = points[0...endIndex].filter { end.date.timeIntervalSince($0.date) <= 6 * minute }
            guard baseline.count >= 2, let first = baseline.first, end.date.timeIntervalSince(first.date) >= 5 * minute - 30,
                  let low = baseline.map({ $0.mgDl }).min(), let high = baseline.map({ $0.mgDl }).max(), high - low <= 6 else { continue }
            let level = baseline.map { $0.mgDl }.sorted()[baseline.count / 2]
            // The earliest highest value after the baseline, so a falling edge cannot move the peak.
            var peakIndex = endIndex + 1
            for index in (endIndex + 1)..<points.count where points[index].mgDl > points[peakIndex].mgDl { peakIndex = index }
            let peak = points[peakIndex]
            let rise = peak.date.timeIntervalSince(end.date)
            guard rise >= 3 * minute, rise <= 15 * minute, peakIndex != points.count - 1,
                  now.timeIntervalSince(peak.date) <= 15 * minute, latest.mgDl <= peak.mgDl - 3,
                  peak.mgDl - level >= 15 else { continue }
            // A decline already under way with a later bounce is not a return from a rise.
            if points[endIndex..<peakIndex].contains(where: { $0.mgDl < level - 3 }) { continue }
            return level
        }
        return nil
    }

    /// mg/dL per minute over the last ten minutes of readings (least squares), nil with fewer than two.
    static func rate(readings: [(date: Date, mgDl: Double)], now: Date) -> Double? {
        let recent = readings.filter { $0.mgDl > 0 && $0.date <= now && now.timeIntervalSince($0.date) <= 10.5 * 60 }
        guard recent.count >= 2, let origin = recent.map({ $0.date }).min() else { return nil }
        let xs = recent.map { $0.date.timeIntervalSince(origin) / 60 }
        let ys = recent.map { $0.mgDl }
        let meanX = xs.reduce(0, +) / Double(xs.count), meanY = ys.reduce(0, +) / Double(ys.count)
        let denominator = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
        guard denominator > 0 else { return nil }
        return zip(xs, ys).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) } / denominator
    }

    /// Insulin of the forecast's insulins at `date`: units still to act, and units acting in the
    /// next 30 minutes.
    static func insulin(treatments: [ExperimentalTreatment], model: ExperimentalPredictionModel, at date: Date) -> (classic: Double, next30: Double) {
        var classic = 0.0, next30 = 0.0
        for treatment in treatments where (treatment.kind == .bolus || treatment.kind == .basalInjection) && treatment.date <= date {
            guard treatment.amount.isFinite, treatment.amount > 0,
                  let profile = treatment.insulin(bolusDefault: model.bolusInsulin, basalDefault: model.basalInsulin),
                  profile.countsTowardPrediction else { continue }
            let points = InsulinCurveCatalogue.curve(for: profile, units: treatment.amount, bodyWeightKg: model.bodyWeightKg)
            let elapsed = date.timeIntervalSince(treatment.date) / 60
            let done = InsulinCurveMath.cumulativeFraction(points, elapsedMinutes: elapsed)
            classic += treatment.amount * (1 - done)
            next30 += treatment.amount * (InsulinCurveMath.cumulativeFraction(points, elapsedMinutes: elapsed + 30) - done)
        }
        return (classic, next30)
    }

    /// Carbs still absorbing at `date` (JugglucoNG `JournalIobMath.activeCarbsGrams`): linear over
    /// grams ÷ absorption rate, clamped to 30...360 minutes.
    static func carbsOnBoard(treatments: [ExperimentalTreatment], model: ExperimentalPredictionModel, at date: Date) -> Double {
        treatments.reduce(0) { total, treatment in
            guard treatment.kind == .carbs, treatment.amount.isFinite, treatment.amount > 0, treatment.date <= date else { return total }
            let rate = max(model.parameters(at: treatment.date).carbAbsorption, 1)
            let duration = min(max(treatment.amount / rate * 60, 30), 360)
            let progress = InsulinCurveMath.linearProgress(elapsedMinutes: date.timeIntervalSince(treatment.date) / 60, durationMinutes: duration)
            return total + max(treatment.amount * (1 - progress), 0)
        }
    }

    private static let lock = NSLock()
    private static var shared = PredictedLowEvidence()

    /// The decision for the alert check, with the shared confirmation state.
    static func decide(forecast: [GlucosePredictionPoint], readings: [(date: Date, mgDl: Double)], treatments: [ExperimentalTreatment],
                       thresholdMgDl: Double, leadMinutes: Int, model: ExperimentalPredictionModel, now: Date = Date()) -> Decision {
        lock.lock()
        defer { lock.unlock() }
        guard let latest = readings.max(by: { $0.date < $1.date }), let fallRate = Self.rate(readings: readings, now: now),
              let crossing = PredictedLowAlert.crossing(forecast: forecast, currentMgDl: latest.mgDl, thresholdMgDl: thresholdMgDl,
                                                        leadMinutes: leadMinutes) else {
            shared.reset()
            return .noCandidate
        }
        let onBoard = Self.insulin(treatments: treatments, model: model, at: now)
        let parameters = model.parameters(at: now)
        return shared.evaluate(currentMgDl: latest.mgDl, thresholdMgDl: thresholdMgDl, projectedMgDl: crossing.mgDl, rate: fallRate,
                               readingDate: latest.date, now: now, iobNext30: onBoard.next30, classicIOB: onBoard.classic,
                               cobGrams: Self.carbsOnBoard(treatments: treatments, model: model, at: now), carbRatio: parameters.carbRatio,
                               insulinSensitivityMgDl: parameters.insulinSensitivityMgDl,
                               recentRiseBaseline: Self.recentRiseBaseline(readings: readings, now: now))
    }
}

/// JugglucoNG `JournalIntensity`; nil (not logged) uses the 0.5 factor.
enum ExperimentalExerciseIntensity: String, CaseIterable, Sendable {
    case light, moderate, intense

    var factor: Double {
        switch self {
        case .light: return 0.35
        case .moderate: return 0.65
        case .intense: return 1
        }
    }

    var title: String {
        switch self {
        case .light: return ExperimentalTexts.text("intensityLight", "Light")
        case .moderate: return ExperimentalTexts.text("intensityModerate", "Moderate")
        case .intense: return ExperimentalTexts.text("intensityIntense", "Intense")
        }
    }
}

/// One time-of-day period of the prediction model (JugglucoNG `PredictionModelBlock`).
struct ExperimentalPredictionPeriod: Hashable, Sendable {
    /// Minutes after midnight, 1...1439 (midnight itself uses the single settings).
    var startMinute: Int
    var carbRatio: Double
    var insulinSensitivityMgDl: Double
    var carbAbsorption: Double

    /// JugglucoNG `MAX_BLOCKS` is 8 including midnight.
    static let maximumCount = 7

    func normalized() -> ExperimentalPredictionPeriod {
        func clamp(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
        }
        return ExperimentalPredictionPeriod(
            startMinute: min(max(startMinute, 1), 1439),
            carbRatio: clamp(carbRatio, ExperimentalPredictionModel.carbRatioRange, ExperimentalPredictionModel.defaultCarbRatio),
            insulinSensitivityMgDl: clamp(insulinSensitivityMgDl, ExperimentalPredictionModel.insulinSensitivityRange, ExperimentalPredictionModel.defaultInsulinSensitivityMgDl),
            carbAbsorption: clamp(carbAbsorption, ExperimentalPredictionModel.carbAbsorptionRange, ExperimentalPredictionModel.defaultCarbAbsorption))
    }

    static func encode(_ periods: [ExperimentalPredictionPeriod]) -> String {
        sanitized(periods).map { "\($0.startMinute),\($0.carbRatio),\($0.insulinSensitivityMgDl),\($0.carbAbsorption)" }.joined(separator: ";")
    }

    static func decode(_ encoded: String?) -> [ExperimentalPredictionPeriod] {
        guard let encoded, !encoded.isEmpty else { return [] }
        return sanitized(encoded.split(separator: ";").compactMap { block in
            let fields = block.split(separator: ",").map { Double($0) }
            guard fields.count == 4, let start = fields[0], let ratio = fields[1], let sensitivity = fields[2], let absorption = fields[3] else { return nil }
            return ExperimentalPredictionPeriod(startMinute: Int(start), carbRatio: ratio, insulinSensitivityMgDl: sensitivity, carbAbsorption: absorption)
        })
    }

    /// Sorted, one per start minute, at most `maximumCount`, each value within its range.
    static func sanitized(_ periods: [ExperimentalPredictionPeriod]) -> [ExperimentalPredictionPeriod] {
        // Keep the first period for a start minute, then sort (Swift's sort is not guaranteed stable).
        var seen = Set<Int>()
        return periods.map { $0.normalized() }
            .filter { seen.insert($0.startMinute).inserted }
            .sorted { $0.startMinute < $1.startMinute }
            .prefix(maximumCount).map { $0 }
    }
}

/// JugglucoNG `JournalFoodMath`: protein and fat as a delayed, carb-equivalent rise.
enum ExperimentalFoodMath {
    static func fatProteinUnits(protein: Double, fat: Double) -> Double {
        (max(protein, 0) * 4 + max(fat, 0) * 9) / 100
    }

    static func tailEquivalentCarbs(protein: Double, fat: Double) -> Double {
        let units = fatProteinUnits(protein: protein, fat: fat)
        guard units > 0 else { return 0 }
        let delayedFraction = units < 1 ? 0.30 : units < 2 ? 0.42 : units < 4 ? 0.55 : 0.65
        return min(max(units * 10 * delayedFraction, 0), 80)
    }

    static func tailDelayMinutes(protein: Double, fat: Double) -> Double {
        let units = fatProteinUnits(protein: protein, fat: fat)
        if fat >= 30 || units >= 4 { return 110 }
        if fat >= 15 || protein >= 25 || units >= 2 { return 80 }
        return 50
    }

    static func tailDurationMinutes(protein: Double, fat: Double) -> Double {
        min(max(110 + fatProteinUnits(protein: protein, fat: fat) * 55 + max(fat, 0) * 3.5, 90), 480)
    }
}

// MARK: - Glucose prediction (GlucosePredictionKernel.kt)

struct GlucosePredictionPoint: Sendable, Hashable {
    let date: Date
    /// Value in the simulation's unit, clamped to the chart range.
    let value: Double
    let confidence: Double
    /// The same value before the clamp.
    let unclampedValue: Double
}

/// The forward simulation, as JugglucoNG's `GlucosePredictionKernel.simulate`: the newest reading,
/// plus the recent trend the treatments do not explain (fading over about an hour), plus a slow
/// pull toward the middle of the target range, plus the modelled effect of logged treatments.
enum GlucosePredictionKernel {
    struct Sample: Sendable, Hashable {
        let date: Date
        let value: Double
    }

    /// Below this a value is a hole rather than a reading.
    static let minimumValidValue = 0.1
    /// How far back the momentum regression looks.
    static let slopeWindow: TimeInterval = 45 * 60
    static let slopeMaximumSamples = 10

    /// - Parameters:
    ///   - history: readings in ascending time order, in the display unit.
    ///   - treatmentDeltaAt: modelled glucose change, in the display unit, from the newest
    ///     reading to the given date (zero at the reading itself).
    static func simulate(history: [Sample], isMmol: Bool, trendMomentum: Bool, horizonMinutes: Int, stepMinutes: Int,
                         targetLow: Double, targetHigh: Double, treatmentDeltaAt: (Date) -> Double) -> [GlucosePredictionPoint] {
        guard history.count >= 2,
              let baseline = history.reversed().first(where: { $0.value.isFinite && $0.value > minimumValidValue }) else { return [] }
        let baselineDate = baseline.date
        let step = min(max(stepMinutes, 3), 15)
        let horizon = min(max(horizonMinutes, 30), 360)
        let center = (targetLow + targetHigh) * 0.5
        let targetCenter = center.isFinite && center > 0 ? center : baseline.value

        let slope: Double
        if trendMomentum {
            // Regress over treatment-residualised samples so momentum carries only the slope the
            // treatment model does not already explain; that part is re-added below.
            let maxSlope = isMmol ? 0.16 : 3
            slope = min(max(residualSlopePerMinute(history, baselineDate: baselineDate, treatmentDeltaAt: treatmentDeltaAt), -maxSlope), maxSlope)
        } else {
            slope = 0
        }

        func projectedDelta(at date: Date) -> Double {
            let minutes = max(date.timeIntervalSince(baselineDate) / 60, 0)
            let trend = slope * minutes * exp(-minutes / 70)
            let settling = (targetCenter - baseline.value) * (1 - exp(-minutes / 240)) * 0.18
            return trend + settling + treatmentDeltaAt(date)
        }

        let lowClamp = isMmol ? 1.0 : 18
        let highClamp = isMmol ? 30.0 : 540
        var points = [GlucosePredictionPoint(date: baselineDate, value: baseline.value, confidence: 1, unclampedValue: baseline.value)]
        var minute = step
        while minute <= horizon {
            let date = baselineDate.addingTimeInterval(TimeInterval(minute * 60))
            let progress = Double(minute) / Double(horizon)
            let confidence = min(max(0.88 - 0.62 * sqrt(progress), 0.18), 0.88)
            let projected = baseline.value + projectedDelta(at: date)
            points.append(GlucosePredictionPoint(date: date, value: min(max(projected, lowClamp), highClamp),
                                                 confidence: confidence, unclampedValue: projected))
            minute += step
        }
        return points
    }

    static func residualSlopePerMinute(_ history: [Sample], baselineDate: Date, treatmentDeltaAt: (Date) -> Double) -> Double {
        let recent = Array(history.reversed()
            .filter { $0.date <= baselineDate && baselineDate.timeIntervalSince($0.date) <= slopeWindow }
            .filter { $0.value.isFinite && $0.value > minimumValidValue }
            .prefix(slopeMaximumSamples)
            .reversed())
        guard recent.count >= 2, let firstDate = recent.first?.date else { return 0 }
        let xs = recent.map { $0.date.timeIntervalSince(firstDate) / 60 }
        let ys = recent.map { $0.value - treatmentDeltaAt($0.date) }
        let xMean = xs.reduce(0, +) / Double(xs.count)
        let yMean = ys.reduce(0, +) / Double(ys.count)
        var numerator = 0.0, denominator = 0.0
        for index in recent.indices {
            let dx = xs[index] - xMean
            numerator += dx * (ys[index] - yMean)
            denominator += dx * dx
        }
        return denominator > 0.001 ? numerator / denominator : 0
    }
}

/// JugglucoNG's prediction settings and treatment model (`PredictiveSimulationSettings`,
/// `JournalEntry.projectedDisplayDelta`).
struct ExperimentalPredictionModel: Sendable {
    static let defaultCarbRatio = 10.0
    static let defaultInsulinSensitivityMgDl = 54.0
    static let defaultCarbAbsorption = 35.0
    static let carbRatioRange = 3.0...30.0
    static let insulinSensitivityRange = 10.0...180.0
    static let carbAbsorptionRange = 10.0...90.0
    static let bodyWeightRange = 10.0...400.0
    /// Treatments older than this cannot move the forecast.
    static let lookBack: TimeInterval = 36 * 60 * 60
    static let stepMinutes = 5
    /// A forecast starts only from a reading this recent.
    static let maximumBaselineAge: TimeInterval = 15 * 60

    var horizonMinutes = ExperimentalPredictionHorizon.defaultMinutes
    var trendMomentum = true
    var carbRatio = defaultCarbRatio
    var insulinSensitivityMgDl = defaultInsulinSensitivityMgDl
    var carbAbsorption = defaultCarbAbsorption
    var bolusInsulin: InsulinProfile = .aspart
    var basalInsulin: InsulinProfile = .glargineU100
    var bodyWeightKg: Double?
    /// Periods after midnight; before the first one the single values apply.
    var periods: [ExperimentalPredictionPeriod] = []
    var macrosEnabled = false
    var timeZone = TimeZone.current

    init() {}

    init(defaults: UserDefaults) {
        horizonMinutes = defaults.experimentalPredictionHorizonMinutes
        trendMomentum = defaults.experimentalPredictionTrendMomentum
        carbRatio = defaults.experimentalPredictionCarbRatio
        insulinSensitivityMgDl = defaults.experimentalPredictionInsulinSensitivityMgDl
        carbAbsorption = defaults.experimentalPredictionCarbAbsorption
        bolusInsulin = defaults.experimentalBolusInsulin
        basalInsulin = defaults.experimentalBasalInsulin
        bodyWeightKg = defaults.experimentalBodyWeightKg
        periods = defaults.experimentalPredictionPeriods
        macrosEnabled = defaults.experimentalPredictionMacrosEnabled
    }

    static func compact(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    /// Carb ratio, sensitivity (mg/dL) and absorption in force at `date`, as JugglucoNG
    /// `PredictionModelProfile.parametersAt`: the last period starting at or before that minute.
    func parameters(at date: Date) -> (carbRatio: Double, insulinSensitivityMgDl: Double, carbAbsorption: Double) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        if let period = ExperimentalPredictionPeriod.sanitized(periods).last(where: { $0.startMinute <= minute }) {
            return (period.carbRatio, period.insulinSensitivityMgDl, period.carbAbsorption)
        }
        return (carbRatio, insulinSensitivityMgDl, carbAbsorption)
    }

    /// Modelled change from `baseline` to `date`. The model parameters are those in force when the
    /// treatment was logged, as in JugglucoNG; `toDisplay` converts mg/dL to the simulation unit.
    func treatmentDelta(_ treatment: ExperimentalTreatment, at date: Date, baseline: Date, toDisplay: (Double) -> Double = { $0 }) -> Double {
        let elapsed = date.timeIntervalSince(treatment.date) / 60
        let elapsedAtBaseline = baseline.timeIntervalSince(treatment.date) / 60
        let parameters = parameters(at: treatment.date)
        let sensitivity = toDisplay(parameters.insulinSensitivityMgDl)
        switch treatment.kind {
        case .carbs:
            let grams = treatment.amount
            guard grams.isFinite, grams > 0 else { return 0 }
            let absorptionRate = min(max(parameters.carbAbsorption, Self.carbAbsorptionRange.lowerBound), Self.carbAbsorptionRange.upperBound)
            let absorption = min(max(grams / absorptionRate * 60, 30), 360)
            let ratio = max(parameters.carbRatio, 1)
            let carbRise = grams / ratio * sensitivity * (InsulinCurveMath.mealProgress(elapsedMinutes: elapsed, durationMinutes: absorption)
                - InsulinCurveMath.mealProgress(elapsedMinutes: elapsedAtBaseline, durationMinutes: absorption))
            guard macrosEnabled, let macros = treatment.macros else { return carbRise }
            let tailGrams = ExperimentalFoodMath.tailEquivalentCarbs(protein: macros.protein, fat: macros.fat)
            guard tailGrams > 0 else { return carbRise }
            let delay = ExperimentalFoodMath.tailDelayMinutes(protein: macros.protein, fat: macros.fat)
            let duration = ExperimentalFoodMath.tailDurationMinutes(protein: macros.protein, fat: macros.fat)
            return carbRise + tailGrams / ratio * sensitivity * (InsulinCurveMath.mealProgress(elapsedMinutes: elapsed - delay, durationMinutes: duration)
                - InsulinCurveMath.mealProgress(elapsedMinutes: elapsedAtBaseline - delay, durationMinutes: duration))
        case .bolus, .basalInjection:
            let units = treatment.amount
            guard units.isFinite, units > 0,
                  let insulin = treatment.insulin(bolusDefault: bolusInsulin, basalDefault: basalInsulin),
                  insulin.countsTowardPrediction else { return 0 }
            let points = InsulinCurveCatalogue.curve(for: insulin, units: units, bodyWeightKg: bodyWeightKg)
            return -(units * sensitivity * (InsulinCurveMath.cumulativeFraction(points, elapsedMinutes: elapsed)
                - InsulinCurveMath.cumulativeFraction(points, elapsedMinutes: elapsedAtBaseline)))
        case .exercise:
            // Intensity from the editor's notes token; without one JugglucoNG's 0.5 applies.
            let duration = min(max(treatment.amount.isFinite ? treatment.amount : 30, 5), 240)
            let oneHourDrop = sensitivity * 0.22 * (treatment.intensity?.factor ?? 0.5)
            return -oneHourDrop * (duration / 60) * (InsulinCurveMath.linearProgress(elapsedMinutes: elapsed, durationMinutes: duration)
                - InsulinCurveMath.linearProgress(elapsedMinutes: elapsedAtBaseline, durationMinutes: duration))
        }
    }

    /// The forecast in mg/dL, simulated in the user's unit as JugglucoNG does.
    /// - Parameter readings: date and mg/dL value of recent readings, any order.
    func forecast(readings: [(date: Date, mgDl: Double)], treatments: [ExperimentalTreatment], isMmol: Bool,
                  targetLowMgDl: Double, targetHighMgDl: Double, now: Date = Date()) -> [GlucosePredictionPoint] {
        let toDisplay: (Double) -> Double = { isMmol ? $0 * ConstantsBloodGlucose.mgDlToMmoll : $0 }
        let history = readings.sorted { $0.date < $1.date }
            .map { GlucosePredictionKernel.Sample(date: $0.date, value: toDisplay($0.mgDl)) }
        guard let newest = history.last(where: { $0.value.isFinite && $0.value > GlucosePredictionKernel.minimumValidValue }),
              now.timeIntervalSince(newest.date) <= Self.maximumBaselineAge else { return [] }
        let baseline = newest.date
        let horizon = TimeInterval(min(max(horizonMinutes, 30), 360) * 60)
        let relevant = treatments.filter { $0.date >= baseline.addingTimeInterval(-Self.lookBack) && $0.date <= baseline.addingTimeInterval(horizon) }
        let points = GlucosePredictionKernel.simulate(
            history: history, isMmol: isMmol, trendMomentum: trendMomentum, horizonMinutes: horizonMinutes, stepMinutes: Self.stepMinutes,
            targetLow: toDisplay(targetLowMgDl), targetHigh: toDisplay(targetHighMgDl),
            treatmentDeltaAt: { date in relevant.reduce(0) { $0 + treatmentDelta($1, at: date, baseline: baseline, toDisplay: toDisplay) } })
        guard isMmol else { return points }
        return points.map { GlucosePredictionPoint(date: $0.date, value: $0.value / ConstantsBloodGlucose.mgDlToMmoll,
                                                   confidence: $0.confidence, unclampedValue: $0.unclampedValue / ConstantsBloodGlucose.mgDlToMmoll) }
    }
}

// MARK: - Prediction accuracy (JugglucoNG data/prediction/analysis)

/// One recorded forecast: where it started and what it predicted at each scored horizon (mg/dL).
struct RecordedForecast: Codable, Hashable, Sendable {
    let origin: Date
    let originMgDl: Double
    /// Horizon in minutes → predicted mg/dL.
    let predicted: [Int: Double]
    /// `adaptive` for JugglucoNG's adaptive forecast; nil for the standard one (and older records).
    var model: String? = nil

    static let adaptiveModel = "adaptive"
    /// The adaptive and the standard forecast combined by accuracy (`ForecastBlend`).
    static let blendModel = "blend"
    /// The key of the standard forecast in `PredictionAccuracySummary`.
    static let standardModel = "standard"
    var isAdaptive: Bool { model == Self.adaptiveModel }
    var isBlend: Bool { model == Self.blendModel }
    var isStandard: Bool { model == nil }
    var modelKey: String { model ?? Self.standardModel }
}

/// How the forecast fared at one horizon (JugglucoNG `HorizonAccuracy`).
struct HorizonAccuracy: Hashable, Sendable {
    let horizonMinutes: Int
    let count: Int
    /// Mean absolute error, mg/dL.
    let meanAbsoluteError: Double
    /// Mean of forecast − actual, mg/dL: positive means the forecast ran high.
    let bias: Double
    let rootMeanSquareError: Double
    /// The same for assuming glucose stays where it was.
    let noChangeMeanAbsoluteError: Double
    let pending: Int
    let missing: Int
}

/// Scores recorded forecasts against the readings that followed (JugglucoNG `PredictionAccuracy`).
enum PredictionAccuracy {
    static let horizons = [15, 30, 60, 120]
    /// Below this many scored forecasts a horizon says nothing yet.
    static let minimumReliableCount = 36
    /// How long after its time a reading may still arrive before the outcome counts as missing.
    static let arrivalAllowance: TimeInterval = 30 * 60

    /// Glucose at `date` from readings sorted ascending: exact, or interpolated across a gap of at
    /// most 2.5 typical intervals (6–20 minutes), as JugglucoNG `ActualGlucose.valueAt`.
    static func actual(at date: Date, readings: [(date: Date, mgDl: Double)], maximumGap: TimeInterval) -> Double? {
        guard let upperIndex = readings.firstIndex(where: { $0.date >= date }) else { return nil }
        let upper = readings[upperIndex]
        if upper.date == date { return upper.mgDl > 0 ? upper.mgDl : nil }
        guard upperIndex > 0 else { return nil }
        let lower = readings[upperIndex - 1]
        let span = upper.date.timeIntervalSince(lower.date)
        guard span <= maximumGap, lower.mgDl > 0, upper.mgDl > 0 else { return nil }
        return lower.mgDl + (upper.mgDl - lower.mgDl) * date.timeIntervalSince(lower.date) / span
    }

    static func maximumGap(readings: [(date: Date, mgDl: Double)]) -> TimeInterval {
        let gaps = zip(readings, readings.dropFirst()).map { $1.date.timeIntervalSince($0.date) }.filter { $0 > 0 }.sorted()
        let cadence = gaps.isEmpty ? 5 * 60 : gaps[gaps.count / 2]
        return min(max(cadence * 2.5, 6 * 60), 20 * 60)
    }

    /// Forecast − actual of every forecast scored at `horizon`, mg/dL. `readings` sorted ascending.
    static func errors(forecasts: [RecordedForecast], sortedReadings: [(date: Date, mgDl: Double)], horizon: Int) -> [Double] {
        let gap = maximumGap(readings: sortedReadings)
        return forecasts.compactMap { forecast in
            guard let predicted = forecast.predicted[horizon],
                  let actual = actual(at: forecast.origin.addingTimeInterval(TimeInterval(horizon * 60)), readings: sortedReadings, maximumGap: gap)
            else { return nil }
            return predicted - actual
        }
    }

    static func report(forecasts: [RecordedForecast], readings: [(date: Date, mgDl: Double)], now: Date = Date()) -> [HorizonAccuracy] {
        let sorted = readings.filter { $0.mgDl > 0 }.sorted { $0.date < $1.date }
        let gap = maximumGap(readings: sorted)
        let latest = sorted.last?.date ?? .distantPast
        return horizons.map { horizon in
            var errors: [Double] = [], noChange: [Double] = []
            var pending = 0, missing = 0
            for forecast in forecasts {
                guard let predicted = forecast.predicted[horizon] else { continue }
                let target = forecast.origin.addingTimeInterval(TimeInterval(horizon * 60))
                if let actual = actual(at: target, readings: sorted, maximumGap: gap) {
                    errors.append(predicted - actual)
                    noChange.append(abs(forecast.originMgDl - actual))
                } else if target > latest && target > now.addingTimeInterval(-arrivalAllowance) {
                    pending += 1
                } else {
                    missing += 1
                }
            }
            let count = errors.count
            func mean(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
            return HorizonAccuracy(horizonMinutes: horizon, count: count,
                                   meanAbsoluteError: mean(errors.map(abs)), bias: mean(errors),
                                   rootMeanSquareError: sqrt(mean(errors.map { $0 * $0 })),
                                   noChangeMeanAbsoluteError: mean(noChange), pending: pending, missing: missing)
        }
    }
}

/// JugglucoNG `PredictionInspectorScreen`: one recorded forecast at a time over the readings that
/// followed it — what it said, and what happened.
enum PredictionInspector {
    struct Moment: Hashable {
        let origin: Date
        let originMgDl: Double
        var standard: [Int: Double]?
        var adaptive: [Int: Double]?
    }

    enum Outcome: Equatable {
        case pending
        case missing
        case actual(Double)
    }

    /// The standard and adaptive forecast of one reading together, newest first.
    static func moments(_ records: [RecordedForecast]) -> [Moment] {
        var byOrigin: [Int: Moment] = [:]
        for record in records where !record.isBlend {
            let key = Int(record.origin.timeIntervalSince1970.rounded())
            var moment = byOrigin[key] ?? Moment(origin: record.origin, originMgDl: record.originMgDl)
            if record.isAdaptive { moment.adaptive = record.predicted } else { moment.standard = record.predicted }
            byOrigin[key] = moment
        }
        return byOrigin.values.sorted { $0.origin > $1.origin }
    }

    /// What happened `horizon` minutes after `origin`, scored as `PredictionAccuracy.report` does.
    static func outcome(origin: Date, horizon: Int, readings: [(date: Date, mgDl: Double)], maximumGap: TimeInterval,
                        now: Date = Date()) -> Outcome {
        let target = origin.addingTimeInterval(TimeInterval(horizon * 60))
        if let actual = PredictionAccuracy.actual(at: target, readings: readings, maximumGap: maximumGap) { return .actual(actual) }
        let latest = readings.last?.date ?? .distantPast
        return target > latest && target > now.addingTimeInterval(-PredictionAccuracy.arrivalAllowance) ? .pending : .missing
    }
}

/// Records one forecast every five minutes while "Record accuracy" is on, keeping 14 days in a
/// file in Application Support.
enum PredictionAccuracyRecorder {
    static let interval: TimeInterval = 5 * 60
    static let retention: TimeInterval = 14 * 24 * 60 * 60
    private static let queue = DispatchQueue(label: "prediction.accuracy", qos: .utility)

    static var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("experimental-prediction-accuracy.json")
    }

    static func load() -> [RecordedForecast] {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([RecordedForecast].self, from: data)) ?? []
    }

    static func clear() {
        queue.sync { if let url = fileURL { try? FileManager.default.removeItem(at: url) } }
    }

    /// The forecast's value at each scored horizon.
    static func record(from forecast: [GlucosePredictionPoint]) -> RecordedForecast? {
        guard let first = forecast.first else { return nil }
        var predicted: [Int: Double] = [:]
        for horizon in PredictionAccuracy.horizons {
            let target = first.date.addingTimeInterval(TimeInterval(horizon * 60))
            if let point = forecast.first(where: { abs($0.date.timeIntervalSince(target)) < 1 }) { predicted[horizon] = point.unclampedValue }
        }
        return predicted.isEmpty ? nil : RecordedForecast(origin: first.date, originMgDl: first.value, predicted: predicted)
    }

    /// Called after each new reading on the main queue; at most one record per five minutes.
    static func recordIfDue(coreDataManager: CoreDataManager, defaults: UserDefaults = .standard, now: Date = Date()) {
        guard defaults.experimentalPredictionAccuracyEnabled else { return }
        if let last = defaults.object(forKey: "experimentalPredictionAccuracyLastRecord") as? Date,
           now.timeIntervalSince(last) < interval - 30 { return }
        let readings = BgReadingsAccessor(coreDataManager: coreDataManager)
            .getLatestBgReadings(limit: nil, fromDate: now.addingTimeInterval(-2 * 60 * 60), forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
            .map { (date: $0.timeStamp, mgDl: $0.finalValue) }
        let predictionModel = ExperimentalPredictionModel(defaults: defaults)
        let treatments = PredictedLowAlert.treatments(in: coreDataManager.mainManagedObjectContext, now: now)
        let forecast = predictionModel.forecast(
            readings: readings, treatments: treatments,
            isMmol: false, targetLowMgDl: defaults.lowMarkValue, targetHighMgDl: defaults.highMarkValue, now: now)
        guard let record = record(from: forecast) else { return }
        // The adaptive forecast from the same reading, when its model can answer, to compare the two.
        var adaptiveRecord: RecordedForecast?
        var recent: AdaptiveReadings?
        if AdaptiveForecastStore.model(defaults: defaults)?.isReliable == true {
            recent = AdaptiveForecastStore.recentReadingsOnMainContext(coreDataManager: coreDataManager, now: now)
            recent?.appendNewer(dates: readings.map { $0.date }, values: readings.map { $0.mgDl }, until: now)
        }
        if let recent, let adaptive = AdaptiveForecastStore.forecast(history: recent.history, horizonMinutes: PredictionAccuracy.horizons.max() ?? 120,
                                                                     treatments: AdaptiveTreatmentFeatures(model: predictionModel, treatments: treatments),
                                                                     defaults: defaults, now: now),
           var adaptiveForecastRecord = self.record(from: adaptive), adaptiveForecastRecord.origin == record.origin {
            adaptiveForecastRecord.model = RecordedForecast.adaptiveModel
            adaptiveRecord = adaptiveForecastRecord
        }
        // The two combined by their accuracy so far, scored like the others.
        var blendRecord: RecordedForecast?
        if let adaptiveRecord, let summary = PredictionAccuracySummary.stored(defaults: defaults),
           let blended = ForecastBlend.blend(standard: record.predicted, adaptive: adaptiveRecord.predicted, summary: summary) {
            blendRecord = RecordedForecast(origin: record.origin, originMgDl: record.originMgDl, predicted: blended, model: RecordedForecast.blendModel)
        }
        AdaptiveForecastStore.refreshIfDue(coreDataManager: coreDataManager, defaults: defaults, now: now)
        defaults.set(now, forKey: "experimentalPredictionAccuracyLastRecord")
        let summaryDue = PredictionAccuracySummary.isDue(defaults: defaults, now: now)
        let coordinator = coreDataManager.privateManagedObjectContext.persistentStoreCoordinator
        queue.async {
            var records = load().filter { now.timeIntervalSince($0.origin) < retention }
            records.append(record)
            if let adaptiveRecord { records.append(adaptiveRecord) }
            if let blendRecord { records.append(blendRecord) }
            if let url = fileURL, let data = try? JSONEncoder().encode(records) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
            guard summaryDue, let earliest = records.map(\.origin).min() else { return }
            let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            context.persistentStoreCoordinator = coordinator
            var readings: AdaptiveReadings?
            context.performAndWait { readings = AdaptiveForecastStore.fetchReadings(in: context, from: earliest.addingTimeInterval(-60), to: now) }
            guard let readings else { return }
            let sorted = zip(readings.times, readings.mgDl).map { (date: Date(timeIntervalSince1970: $0.0), mgDl: $0.1) }.filter { $0.mgDl > 0 }
            PredictionAccuracySummary.compute(forecasts: records, sortedReadings: sorted, now: now).store(defaults: defaults)
        }
    }
}

// MARK: - Accuracy summary, blend and range (fork extension)

/// Each forecast's recorded accuracy per scored horizon, computed at most once an hour on the
/// recorder's queue and kept in the app's settings, so the chart can weigh and widen the forecast
/// without reading 14 days of records on every redraw.
struct PredictionAccuracySummary: Codable, Hashable, Sendable {
    struct Horizon: Codable, Hashable, Sendable {
        let minutes: Int
        let count: Int
        let rootMeanSquareError: Double
        /// 10th and 90th percentile of actual − forecast, mg/dL: glucose ended up between
        /// forecast + lowerResidual and forecast + upperResidual eight times in ten.
        let lowerResidual: Double
        let upperResidual: Double
        /// Mean absolute error, mg/dL. Nil in a summary stored before this was kept.
        var meanAbsoluteError: Double? = nil
    }

    static let key = "experimentalPredictionAccuracySummary"
    static let refreshAfter: TimeInterval = 60 * 60
    static let lowerQuantile = 0.1
    static let upperQuantile = 0.9

    let computedAt: Date
    /// `RecordedForecast.modelKey` → one entry per `PredictionAccuracy.horizons` with any score.
    let models: [String: [Horizon]]

    static func compute(forecasts: [RecordedForecast], sortedReadings: [(date: Date, mgDl: Double)], now: Date) -> PredictionAccuracySummary {
        var models: [String: [Horizon]] = [:]
        for (key, group) in Dictionary(grouping: forecasts, by: \.modelKey) {
            models[key] = PredictionAccuracy.horizons.compactMap { horizon in
                let errors = PredictionAccuracy.errors(forecasts: group, sortedReadings: sortedReadings, horizon: horizon)
                guard !errors.isEmpty else { return nil }
                let residuals = errors.map { -$0 }.sorted()
                let meanSquare = errors.reduce(0) { $0 + $1 * $1 } / Double(errors.count)
                return Horizon(minutes: horizon, count: errors.count, rootMeanSquareError: sqrt(meanSquare),
                               lowerResidual: quantile(residuals, lowerQuantile), upperResidual: quantile(residuals, upperQuantile),
                               meanAbsoluteError: errors.reduce(0) { $0 + abs($1) } / Double(errors.count))
            }
        }
        return PredictionAccuracySummary(computedAt: now, models: models)
    }

    /// Linear interpolation between order statistics (the usual "type 7" quantile).
    static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        guard let first = sorted.first else { return 0 }
        guard sorted.count > 1 else { return first }
        let position = min(max(q, 0), 1) * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }

    /// The model's horizons, only when every scored horizon has `minimumReliableCount` forecasts.
    func reliableHorizons(_ model: String) -> [Horizon]? {
        guard let horizons = models[model], horizons.count == PredictionAccuracy.horizons.count,
              horizons.allSatisfy({ $0.count >= PredictionAccuracy.minimumReliableCount }) else { return nil }
        return horizons.sorted { $0.minutes < $1.minutes }
    }

    /// Linear interpolation between points ascending by minutes, held flat outside them.
    static func interpolate(_ points: [(minutes: Int, value: Double)], at minutes: Double) -> Double? {
        guard let first = points.first, let last = points.last else { return nil }
        if minutes <= Double(first.minutes) { return first.value }
        if minutes >= Double(last.minutes) { return last.value }
        for (lower, upper) in zip(points, points.dropFirst()) where minutes <= Double(upper.minutes) {
            let fraction = (minutes - Double(lower.minutes)) / Double(upper.minutes - lower.minutes)
            return lower.value + (upper.value - lower.value) * fraction
        }
        return last.value
    }

    static func isDue(defaults: UserDefaults, now: Date) -> Bool {
        // Recording alone is enough: Settings say how far off the forecast is.
        guard defaults.experimentalPredictionAccuracyEnabled || defaults.experimentalPredictionBlend || defaults.experimentalPredictionRange else { return false }
        guard let summary = stored(defaults: defaults) else { return true }
        return now.timeIntervalSince(summary.computedAt) >= refreshAfter || summary.computedAt > now
    }

    static func stored(defaults: UserDefaults = .standard) -> PredictionAccuracySummary? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PredictionAccuracySummary.self, from: data)
    }

    func store(defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}

/// The adaptive and the standard forecast combined, each weighted by the inverse of its recorded
/// mean square error at that horizon (inverse-variance weighting), so the forecast that has been
/// closer for this person counts more, horizon by horizon. Weights between the scored horizons
/// are interpolated; both forecasts need `minimumReliableCount` scored forecasts at every horizon.
enum ForecastBlend {
    /// The adaptive forecast's share at `minutes` ahead, 0...1, or nil without enough records.
    static func adaptiveShare(minutes: Double, summary: PredictionAccuracySummary) -> Double? {
        guard let standard = summary.reliableHorizons(RecordedForecast.standardModel),
              let adaptive = summary.reliableHorizons(RecordedForecast.adaptiveModel),
              standard.map(\.minutes) == adaptive.map(\.minutes) else { return nil }
        let shares = zip(standard, adaptive).map { standardHorizon, adaptiveHorizon -> (minutes: Int, value: Double) in
            let standardSquare = max(standardHorizon.rootMeanSquareError * standardHorizon.rootMeanSquareError, 0.01)
            let adaptiveSquare = max(adaptiveHorizon.rootMeanSquareError * adaptiveHorizon.rootMeanSquareError, 0.01)
            return (standardHorizon.minutes, standardSquare / (standardSquare + adaptiveSquare))
        }
        return PredictionAccuracySummary.interpolate(shares, at: minutes)
    }

    /// The combined forecast from the same reading, at most as far as the adaptive one reaches;
    /// nil when the two do not start at the same reading or there are too few records.
    static func blend(standard: [GlucosePredictionPoint], adaptive: [GlucosePredictionPoint],
                      summary: PredictionAccuracySummary) -> [GlucosePredictionPoint]? {
        guard let origin = adaptive.first, let standardOrigin = standard.first,
              abs(origin.date.timeIntervalSince(standardOrigin.date)) < 1 else { return nil }
        var points = [origin]
        for point in adaptive.dropFirst() {
            guard let other = standard.first(where: { abs($0.date.timeIntervalSince(point.date)) < 1 }),
                  let share = adaptiveShare(minutes: point.date.timeIntervalSince(origin.date) / 60, summary: summary) else { continue }
            let value = share * point.unclampedValue + (1 - share) * other.unclampedValue
            points.append(GlucosePredictionPoint(date: point.date, value: min(max(value, 18), 540), confidence: point.confidence, unclampedValue: value))
        }
        return points.count >= 2 ? points : nil
    }

    /// The same for recorded horizons (minutes → mg/dL).
    static func blend(standard: [Int: Double], adaptive: [Int: Double], summary: PredictionAccuracySummary) -> [Int: Double]? {
        var result: [Int: Double] = [:]
        for (minutes, adaptiveValue) in adaptive {
            guard let standardValue = standard[minutes], let share = adaptiveShare(minutes: Double(minutes), summary: summary) else { continue }
            result[minutes] = share * adaptiveValue + (1 - share) * standardValue
        }
        return result.isEmpty ? nil : result
    }
}

/// Where glucose usually ended up around this kind of forecast: the forecast plus the 10th and
/// 90th percentile of its recorded error at each horizon, interpolated between the scored
/// horizons and from zero at the reading. Past the last scored horizon (two hours) the band keeps
/// widening with the square root of time, an assumption rather than a measurement.
enum PredictionRange {
    static func band(forecast: [GlucosePredictionPoint], model: String,
                     summary: PredictionAccuracySummary) -> [GlucoseChartExperimentalPlots.UncertaintyPoint]? {
        guard let origin = forecast.first, forecast.count >= 2, let horizons = summary.reliableHorizons(model),
              let first = horizons.first, let last = horizons.last else { return nil }
        let lowers = horizons.map { (minutes: $0.minutes, value: $0.lowerResidual) }
        let uppers = horizons.map { (minutes: $0.minutes, value: $0.upperResidual) }
        func residuals(_ minutes: Double) -> (lower: Double, upper: Double) {
            if minutes <= 0 { return (0, 0) }
            if minutes < Double(first.minutes) {
                let fraction = minutes / Double(first.minutes)
                return (first.lowerResidual * fraction, first.upperResidual * fraction)
            }
            if minutes > Double(last.minutes) {
                let growth = sqrt(minutes / Double(last.minutes))
                return (last.lowerResidual * growth, last.upperResidual * growth)
            }
            return (PredictionAccuracySummary.interpolate(lowers, at: minutes) ?? 0, PredictionAccuracySummary.interpolate(uppers, at: minutes) ?? 0)
        }
        return forecast.map { point in
            let (lower, upper) = residuals(point.date.timeIntervalSince(origin.date) / 60)
            let low = min(max(point.unclampedValue + min(lower, 0), 18), 540)
            let high = min(max(point.unclampedValue + max(upper, 0), 18), 540)
            return GlucoseChartExperimentalPlots.UncertaintyPoint(date: point.date, lower: low, upper: max(high, low))
        }
    }
}

// MARK: - Nightscout

/// The forecast in the shape AAPS uploads, which Nightscout's OpenAPS plugin draws as forecast lines.
enum ExperimentalNightscoutPrediction {
    static let device = "xDrip4iOS"

    /// - Parameters:
    ///   - iob: units still to act of the forecast's insulins, as JugglucoNG uploads; nil to leave out.
    ///   - cob: grams still absorbing; nil to leave out.
    static func deviceStatus(forecast: [GlucosePredictionPoint], now: Date, iob: Double? = nil, cob: Double? = nil) -> [String: Any]? {
        guard let first = forecast.first, forecast.count > 1 else { return nil }
        var suggested: [String: Any] = [
            "timestamp": first.date.ISOStringFromDate(),
            "bg": Int(first.value.rounded()),
            // Five-minute steps from the newest reading, as OpenAPS predBGs.
            "predBGs": ["IOB": forecast.map { Int($0.value.rounded()) }],
            "reason": "xDrip4iOS experimental forecast, not a dosing recommendation"
        ]
        var openaps: [String: Any] = [:]
        if let cob, cob.isFinite { suggested["COB"] = (cob * 10).rounded() / 10 }
        if let iob, iob.isFinite {
            suggested["IOB"] = (iob * 100).rounded() / 100
            openaps["iob"] = ["iob": (iob * 100).rounded() / 100, "time": now.ISOStringFromDate()] as [String: Any]
        }
        openaps["suggested"] = suggested
        return ["device": device, "created_at": now.ISOStringFromDate(), "openaps": openaps]
    }
}

/// IOB, eIOB and COB as a Nightscout devicestatus, in the layout of JugglucoNG
/// `NightscoutIobDeviceStatus`, so that JugglucoNG and xDrip can read each other's numbers.
///
/// Classic IOB goes into the standard `openaps.iob` container, which Nightscout's IOB plugin and
/// loop followers read as the insulin still on board. eIOB (what is acting now, never more than
/// IOB) and COB travel in a separate `jugglucong` object that Nightscout stores and serves back
/// unchanged. `openaps.iob.activity` is left out: OpenAPS defines it as insulin activity per
/// minute, which the model does not compute.
///
/// Differences from JugglucoNG: the document is a single object (the fork's other devicestatus
/// uploads are too); the idle cadence is 10 minutes instead of 15, so that an idle upload never
/// outlasts the 15-minute window `ExperimentalRemoteIob` accepts; and a clock that ran backwards
/// makes an upload due again instead of waiting for it to catch up.
enum ExperimentalNightscoutIob {
    static let device = ExperimentalNightscoutPrediction.device
    /// The object eIOB and COB travel in, named as JugglucoNG names it.
    static let namespace = "jugglucong"
    /// Values are moving or insulin is on board: at most one upload every five minutes.
    static let fastInterval: TimeInterval = 5 * 60
    /// Idle at zero: one upload every ten minutes keeps the last document fresh for followers.
    static let slowInterval: TimeInterval = 10 * 60
    /// Below half of this, IOB counts as zero; two values this close count as unchanged.
    static let valueQuantum = 0.01
    /// Doses and meals older than this no longer make the model available (JugglucoNG's active window).
    static let activeWindow: TimeInterval = 24 * 60 * 60

    struct Values: Equatable, Sendable {
        /// Classic IOB of the rapid insulins, in units.
        let iob: Double
        /// What of it is acting now, in units; nil when unknown.
        let eiob: Double?
        /// Grams of carbohydrate still absorbing; nil when no meal was logged.
        let cob: Double?
    }

    /// A cheap gate before the treatments are read: false until enough time has passed.
    static func fastIntervalElapsed(now: Date, lastUpload: Date?) -> Bool {
        guard let lastUpload else { return true }
        let elapsed = now.timeIntervalSince(lastUpload)
        return elapsed < 0 || elapsed >= fastInterval
    }

    /// Fast cadence while insulin is on board or a value moved since the last upload; the slow one
    /// once everything has settled at zero, so an idle night does not fill Nightscout.
    static func shouldUpload(now: Date, lastUpload: Date?, values: Values, lastValues: Values?) -> Bool {
        guard let lastUpload else { return true }
        let elapsed = now.timeIntervalSince(lastUpload)
        if elapsed < 0 { return true }
        if elapsed < fastInterval { return false }
        let changed = differs(values.iob, lastValues?.iob) || differs(values.eiob, lastValues?.eiob) || differs(values.cob, lastValues?.cob)
        if abs(values.iob) >= valueQuantum / 2 || changed { return true }
        return elapsed >= slowInterval
    }

    private static func differs(_ value: Double?, _ last: Double?) -> Bool {
        guard let value, let last else { return (value == nil) != (last == nil) }
        return (value / valueQuantum).rounded() != (last / valueQuantum).rounded()
    }

    /// The devicestatus, or nil when there is no classic IOB to report: without `openaps.iob.iob`
    /// the document would carry nothing Nightscout's IOB plugin can use. Insulin units and grams
    /// pass through unchanged; glucose units play no role. Values have two decimals.
    static func deviceStatus(now: Date, values: Values) -> [String: Any]? {
        guard values.iob.isFinite else { return nil }
        let stamp = now.ISOStringFromDate()
        var own: [String: Any] = ["iob": rounded(values.iob)]
        if let eiob = values.eiob, eiob.isFinite { own["eiob"] = rounded(eiob) }
        if let cob = values.cob, cob.isFinite { own["cob"] = rounded(cob) }
        return ["device": device, "created_at": stamp,
                "openaps": ["iob": ["iob": rounded(values.iob), "timestamp": stamp] as [String: Any]],
                namespace: own]
    }

    private static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// The treatments this phone logged itself, over the active window. A treatment imported from
    /// Nightscout or CareLink is not eligible: uploading it again with a fresh timestamp would keep
    /// another source's numbers alive as an echo (JugglucoNG `nightscoutUploadIobSnapshot`).
    static func localTreatments(in context: NSManagedObjectContext, now: Date = Date(),
                                policy: DataFlowPolicy = UserDefaults.standard.dataFlowPolicy) -> [ExperimentalTreatment] {
        var result: [ExperimentalTreatment] = []
        context.performAndWait {
            result = ExperimentalTreatment.fetch(from: now.addingTimeInterval(-activeWindow), to: now, in: context,
                                                 policy: policy.localTreatmentsOnly) ?? []
        }
        return result
    }

    /// The model's IOB, eIOB and COB at `now`, nil while the model has nothing to report: no dose
    /// of a rapid insulin in the active window (a finished one still reports zero, as in
    /// JugglucoNG). IOB is the rapid insulins only, as the Home card shows it; basal injections are
    /// not part of it. COB is nil until a meal was logged in the window.
    static func snapshot(treatments: [ExperimentalTreatment], model: ExperimentalPredictionModel, now: Date) -> Values? {
        let windowStart = now.addingTimeInterval(-activeWindow)
        let recent = treatments.filter { $0.date <= now && $0.date >= windowStart && $0.amount.isFinite && $0.amount > 0 }
        let hasInsulin = recent.contains {
            ($0.kind == .bolus || $0.kind == .basalInjection)
                && $0.insulin(bolusDefault: model.bolusInsulin, basalDefault: model.basalInsulin)?.countsTowardPrediction == true
        }
        guard hasInsulin else { return nil }
        let onBoard = InsulinActivityStack.onBoard(treatments: recent, at: now, bolusDefault: model.bolusInsulin,
                                                   basalDefault: model.basalInsulin, bodyWeightKg: model.bodyWeightKg)
            .filter { $0.insulin.countsTowardPrediction }
        let iob = onBoard.reduce(0) { $0 + $1.units }
        let eiob = min(onBoard.reduce(0) { $0 + $1.effectiveUnits }, iob)
        let cob = recent.contains { $0.kind == .carbs } ? PredictedLowEvidence.carbsOnBoard(treatments: recent, model: model, at: now) : nil
        return Values(iob: iob, eiob: eiob, cob: cob)
    }
}

/// IOB, eIOB and COB another phone uploaded as a devicestatus (`ExperimentalNightscoutIob`), read
/// back by a phone that follows Nightscout. JugglucoNG `NightscoutFollowerDeviceStatus`, with one
/// difference: the 15-minute window of the main phone's own cadence replaces JugglucoNG's 30
/// minutes, and a document stamped more than a minute ahead of this clock is not trusted.
struct ExperimentalRemoteIob: Equatable, Sendable {
    let iob: Double
    /// nil when the document carries no eIOB.
    let eiob: Double?
    /// nil when the document carries no COB.
    let cob: Double?
    /// When the main phone computed the numbers.
    let date: Date

    /// How old a document may be and still be shown.
    static let freshnessWindow: TimeInterval = 15 * 60
    /// How far ahead of this phone's clock a document may be stamped.
    static let clockSkewTolerance: TimeInterval = 60
    /// Values outside these ranges are garbage, not insulin or carbs on board.
    private static let unitsRange = 0.0...500.0
    private static let gramsRange = 0.0...2000.0

    func isFresh(at now: Date) -> Bool {
        let age = now.timeIntervalSince(date)
        return age >= -Self.clockSkewTolerance && age < Self.freshnessWindow
    }

    /// The Home states for IOB and COB. Both come from one document: a COB the document lacks is
    /// hidden rather than filled from anything else.
    func metricStates() -> (iob: TherapyMetricState, cob: TherapyMetricState) {
        let expires = date.addingTimeInterval(Self.freshnessWindow)
        let iobState = TherapyMetricState(amount: iob, source: .remote, referenceDate: date, expiresAt: expires, effectiveAmount: eiob)
        let cobState = cob.map { TherapyMetricState(amount: $0, source: .remote, referenceDate: date, expiresAt: expires) }
            ?? TherapyMetricState(amount: nil, source: .remote, referenceDate: date, reason: .disabled)
        return (iobState, cobState)
    }

    /// The newest document of a devicestatus response that carries the `jugglucong` object with a
    /// plausible IOB, or nil. Documents of other uploaders (loops, battery, forecast) have no such
    /// object and are ignored.
    static func parseNewest(_ data: Data) -> ExperimentalRemoteIob? {
        guard let documents = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return nil }
        var newest: ExperimentalRemoteIob?
        for case let document as [String: Any] in documents {
            guard let parsed = parse(document), newest.map({ parsed.date > $0.date }) ?? true else { continue }
            newest = parsed
        }
        return newest
    }

    static func parse(_ document: [String: Any]) -> ExperimentalRemoteIob? {
        guard let block = document[ExperimentalNightscoutIob.namespace] as? [String: Any],
              let iob = number(block["iob"]), unitsRange.contains(iob),
              let date = timestamp(of: document) else { return nil }
        return ExperimentalRemoteIob(iob: iob,
                                     eiob: number(block["eiob"]).flatMap { unitsRange.contains($0) ? $0 : nil },
                                     cob: number(block["cob"]).flatMap { gramsRange.contains($0) ? $0 : nil },
                                     date: date)
    }

    /// `openaps.iob.timestamp`, else `created_at`, else `mills`.
    private static func timestamp(of document: [String: Any]) -> Date? {
        if let stamp = ((document["openaps"] as? [String: Any])?["iob"] as? [String: Any])?["timestamp"] as? String,
           let date = isoDate(stamp) { return date }
        if let stamp = document["created_at"] as? String, let date = isoDate(stamp) { return date }
        if let mills = number(document["mills"]), mills > 0 { return Date(timeIntervalSince1970: mills / 1000) }
        return nil
    }

    private static func isoDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return ISO8601DateFormatter.withFractionalSeconds.date(from: trimmed) ?? ISO8601DateFormatter.withoutFractionalSeconds.date(from: trimmed)
    }

    private static func number(_ value: Any?) -> Double? {
        let result: Double?
        if let number = value as? NSNumber {
            result = CFGetTypeID(number) == CFBooleanGetTypeID() ? nil : number.doubleValue
        } else if let text = value as? String {
            result = Double(text.trimmingCharacters(in: .whitespaces))
        } else {
            result = nil
        }
        return result.flatMap { $0.isFinite ? $0 : nil }
    }
}

/// The newest `ExperimentalRemoteIob` a poll has found. Held in memory only: a restart starts with
/// none and the next poll fills it.
final class ExperimentalRemoteIobStore: @unchecked Sendable {
    /// What the Nightscout follower's devicestatus poll found.
    static let shared = ExperimentalRemoteIobStore()
    /// What the JSON address follower's last answer carried. Kept apart, so that neither clears the other.
    static let jsonFollower = ExperimentalRemoteIobStore()

    private let lock = NSLock()
    private var latest: ExperimentalRemoteIob?

    init() {}

    /// Keeps the previous document when a poll found none: its window retires it by itself, and
    /// one failed or empty fetch must not flip what Home shows.
    func update(_ remote: ExperimentalRemoteIob?) {
        guard let remote else { return }
        lock.lock()
        let changed = latest != remote
        latest = remote
        lock.unlock()
        if changed { Self.announce() }
    }

    func clear() {
        lock.lock()
        let hadValue = latest != nil
        latest = nil
        lock.unlock()
        if hadValue { Self.announce() }
    }

    /// The stored document while it is inside its window, else nil.
    func fresh(at now: Date) -> ExperimentalRemoteIob? {
        lock.lock()
        defer { lock.unlock() }
        return latest.flatMap { $0.isFresh(at: now) ? $0 : nil }
    }

    /// Home recalculates its IOB and COB row when the therapy metrics change.
    private static func announce() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: TherapyMetricsManager.changed, object: TherapyMetricsManager.shared)
        }
    }
}

extension ExperimentalRemoteIob {
    /// The insulin and carbs an answer of the JSON address follower carried; without IOB there is nothing to show.
    init?(jsonFollower: JsonFollowerIob) {
        guard let iob = jsonFollower.iob, Self.unitsRange.contains(iob) else { return nil }
        self.init(iob: iob,
                  eiob: jsonFollower.eiob.flatMap { Self.unitsRange.contains($0) ? $0 : nil },
                  cob: jsonFollower.cob.flatMap { Self.gramsRange.contains($0) ? $0 : nil },
                  date: jsonFollower.date)
    }
}

extension DataFlowPolicy {
    /// This phone reads its glucose from Nightscout and neither follows an AID's status (which owns
    /// IOB and COB) nor takes pump data from CareLink, and the user turned the follow switch on.
    func showsRemoteIob(enabled: Bool) -> Bool {
        enabled && importsGlucoseFromNightscout && !importsStatusFromNightscout && !importsTherapyFromCareLink
    }

    /// The same for the sender's numbers in the answer of a JSON address, which need no switch of their own.
    var showsJSONAddressIob: Bool {
        importsGlucoseFromJSONAddress && !importsStatusFromNightscout && !importsTherapyFromCareLink
    }

    /// The same settings with no remote therapy source: only treatments logged on this phone count.
    var localTreatmentsOnly: DataFlowPolicy {
        DataFlowPolicy(isMaster: isMaster, followerDataSource: followerDataSource, therapyDataSourceSelection: .none,
                       nightscoutEnabled: nightscoutEnabled, masterUploadsGlucoseToNightscout: masterUploadsGlucoseToNightscout,
                       followerUploadsGlucoseToNightscout: followerUploadsGlucoseToNightscout, nightscoutFollowType: nightscoutFollowType)
    }
}

// MARK: - Insulin activity (InsulinActivityStack.kt)

/// How fast logged insulin is acting, in units per hour, stacked by insulin.
///
/// Each dose's curve is a shape with its peak at 1; scaled by the dose and divided by the shape's
/// area it becomes the rate the dose works at, so a basal injection reads as a low, wide band and a
/// bolus as a taller, short one. A steady-state curve (Toujeo, Tresiba) was measured after days of
/// daily doses, so one dose's own action is taken as `S(t) − S(t + 24 h)`. Nothing is extrapolated:
/// a curve ends where its source stopped observing.
enum InsulinActivityStack {
    struct Layer: Sendable {
        let insulin: InsulinProfile
        /// Running total up to and including this layer, in units per hour.
        let tops: [Double]
        /// Total of the layers below, in units per hour.
        let bottoms: [Double]
        /// Units of this insulin still to act at each date (JugglucoNG `JournalIobMath` IOB).
        let onBoard: [Double]
    }

    /// One insulin's remaining units at a moment.
    struct OnBoard: Sendable, Hashable {
        let insulin: InsulinProfile
        let units: Double
        /// JugglucoNG eIOB: the remaining units weighted by how hard each dose is acting now
        /// (0 before onset, equal to `units` at the peak, never more).
        var effectiveUnits: Double = 0
        /// When the last of its doses stops acting.
        let activeUntil: Date
    }

    struct Band: Sendable {
        let dates: [Date]
        let layers: [Layer]
        var maximumRate: Double { layers.last?.tops.max() ?? 0 }
    }

    private static let dayMinutes = 24 * 60
    /// A steady-state curve longer than this was measured on once-weekly doses.
    private static let weeklyCurveMinutes = 3 * dayMinutes

    /// One dose's shape: steady-state curves are reduced to a single daily dose's action.
    static func shape(for insulin: InsulinProfile, units: Double, bodyWeightKg: Double? = nil) -> [InsulinCurvePoint] {
        let points = InsulinCurveCatalogue.curve(for: insulin, units: units, bodyWeightKg: bodyWeightKg)
        guard insulin.evidence == .sourceSteadyState, let end = points.last?.minute, end <= weeklyCurveMinutes else { return points }
        let minutes = Array(Set(points.map(\.minute) + points.map { $0.minute - dayMinutes } + [0]))
            .filter { $0 >= 0 && $0 <= end }.sorted()
        return minutes.map { minute in
            let activity = minute == 0 ? 0 : max(InsulinCurveCatalogue.interpolate(points, minute: Double(minute))
                - activityWithinCurve(points, minute: Double(minute + dayMinutes)), 0)
            return InsulinCurvePoint(minute: minute, activity: activity)
        }
    }

    /// Activity inside the observed curve, zero past its end.
    private static func activityWithinCurve(_ points: [InsulinCurvePoint], minute: Double) -> Double {
        guard let end = points.last?.minute, minute <= Double(end) else { return 0 }
        return InsulinCurveCatalogue.interpolate(points, minute: minute)
    }

    /// Rate in units per hour that `units` of insulin with this shape act at, `minutes` after the dose.
    static func rate(units: Double, shape: [InsulinCurvePoint], minutes: Double) -> Double {
        guard units.isFinite, units > 0, minutes >= 0, let end = shape.last?.minute, minutes <= Double(end) else { return 0 }
        let areaHours = InsulinCurveMath.integrate(shape, upTo: Double(end)) / 60
        guard areaHours > 0.0001 else { return 0 }
        return units * InsulinCurveCatalogue.interpolate(shape, minute: minutes) / areaHours
    }

    /// JugglucoNG `JournalIobMath.remainingCurveFraction`: the part of `units` whose action is still
    /// to come `minutes` after the dose: all of it at the injection, none before it or once spent.
    static func remaining(units: Double, shape: [InsulinCurvePoint], minutes: Double) -> Double {
        guard units.isFinite, units > 0, minutes >= 0, let end = shape.last?.minute, minutes < Double(end) else { return 0 }
        return units * (1 - InsulinCurveMath.cumulativeFraction(shape, elapsedMinutes: minutes))
    }

    /// JugglucoNG `JournalIobMath.activityFractionAt`: the dose's activity now as a share of its peak.
    static func activity(shape: [InsulinCurvePoint], minutes: Double) -> Double {
        guard minutes >= 0, let peak = shape.map(\.activity).max(), peak > 0 else { return 0 }
        return min(max(InsulinCurveCatalogue.interpolate(shape, minute: minutes) / peak, 0), 1)
    }

    /// What each insulin still has on board at `date`, largest first. Uses the same per-dose
    /// shapes as the chart band, so the units left are the area still to come under its curve.
    static func onBoard(treatments: [ExperimentalTreatment], at date: Date, bolusDefault: InsulinProfile,
                        basalDefault: InsulinProfile, bodyWeightKg: Double? = nil) -> [OnBoard] {
        var units: [InsulinProfile: Double] = [:]
        var effective: [InsulinProfile: Double] = [:]
        var until: [InsulinProfile: Date] = [:]
        for treatment in treatments where (treatment.kind == .bolus || treatment.kind == .basalInjection) && treatment.date <= date {
            guard treatment.amount.isFinite, treatment.amount > 0,
                  let insulin = treatment.insulin(bolusDefault: bolusDefault, basalDefault: basalDefault) else { continue }
            let doseShape = shape(for: insulin, units: treatment.amount, bodyWeightKg: bodyWeightKg)
            let left = remaining(units: treatment.amount, shape: doseShape, minutes: date.timeIntervalSince(treatment.date) / 60)
            guard left > 0.0005, let end = doseShape.last?.minute else { continue }
            units[insulin, default: 0] += left
            effective[insulin, default: 0] += left * activity(shape: doseShape, minutes: date.timeIntervalSince(treatment.date) / 60)
            until[insulin] = max(until[insulin] ?? .distantPast, treatment.date.addingTimeInterval(TimeInterval(end * 60)))
        }
        return units.map { OnBoard(insulin: $0.key, units: $0.value, effectiveUnits: effective[$0.key] ?? 0, activeUntil: until[$0.key] ?? date) }
            .sorted { $0.units > $1.units }
    }

    /// The stacked band over `dates`. Basal insulins sit at the bottom, then rapid ones.
    static func band(treatments: [ExperimentalTreatment], dates: [Date], bolusDefault: InsulinProfile, basalDefault: InsulinProfile,
                     bodyWeightKg: Double? = nil) -> Band {
        struct Dose { let date: Date; let units: Double; let shape: [InsulinCurvePoint] }
        var doses: [InsulinProfile: [Dose]] = [:]
        var shapes: [String: [InsulinCurvePoint]] = [:]
        for treatment in treatments where treatment.kind == .bolus || treatment.kind == .basalInjection {
            guard treatment.amount.isFinite, treatment.amount > 0,
                  let insulin = treatment.insulin(bolusDefault: bolusDefault, basalDefault: basalDefault) else { continue }
            let key = "\(insulin.rawValue)-\(InsulinCurveCatalogue.definition(insulin).doseAxis == .fixed ? 0 : treatment.amount)"
            let doseShape = shapes[key] ?? shape(for: insulin, units: treatment.amount, bodyWeightKg: bodyWeightKg)
            shapes[key] = doseShape
            doses[insulin, default: []].append(Dose(date: treatment.date, units: treatment.amount, shape: doseShape))
        }
        var order = InsulinProfile.basalChoices + InsulinProfile.bolusChoices
        // A custom insulin deleted from the pickers still draws for the doses logged with it.
        order += doses.keys.filter { !order.contains($0) }.sorted { $0.shortName < $1.shortName }
        var running = [Double](repeating: 0, count: dates.count)
        var layers: [Layer] = []
        for insulin in order {
            guard let insulinDoses = doses[insulin] else { continue }
            let bottoms = running
            var onBoard = [Double](repeating: 0, count: dates.count)
            for (index, date) in dates.enumerated() {
                for dose in insulinDoses {
                    let minutes = date.timeIntervalSince(dose.date) / 60
                    running[index] += rate(units: dose.units, shape: dose.shape, minutes: minutes)
                    onBoard[index] += remaining(units: dose.units, shape: dose.shape, minutes: minutes)
                }
            }
            layers.append(Layer(insulin: insulin, tops: running, bottoms: bottoms, onBoard: onBoard))
        }
        return Band(dates: dates, layers: layers)
    }

    /// Sample dates every five minutes, plus each dose's moment so the rise starts where it should.
    static func sampleDates(from start: Date, to end: Date, treatments: [ExperimentalTreatment]) -> [Date] {
        guard start < end else { return [] }
        var dates = Set<Date>([start, end])
        var time = ceil(start.timeIntervalSince1970 / 300) * 300
        while time < end.timeIntervalSince1970 {
            dates.insert(Date(timeIntervalSince1970: time))
            time += 300
        }
        for treatment in treatments where (treatment.kind == .bolus || treatment.kind == .basalInjection) && treatment.date > start && treatment.date < end {
            dates.insert(treatment.date)
        }
        return dates.sorted()
    }
}

/// Localised texts for the experimental features (SettingsViews table, `experimental.` keys).
enum ExperimentalTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("experimental." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

// MARK: - Main chart inputs

/// Prepares the experimental overlays of the main chart from its state and the logged treatments.
enum ExperimentalChartInputs {
    /// Changes whenever a setting that alters the overlays changes.
    static func settingsSignature(defaults: UserDefaults = .standard) -> String {
        let model = ExperimentalPredictionModel(defaults: defaults)
        let values: [String] = [defaults.experimentalGlucoseChartStyle.rawValue.description, defaults.experimentalPredictionEnabled.description,
                defaults.experimentalUncertaintyRibbonEnabled.description,
                defaults.experimentalInsulinsEnabled.description, model.horizonMinutes.description, model.trendMomentum.description,
                model.carbRatio.description, model.insulinSensitivityMgDl.description, model.carbAbsorption.description,
                model.bolusInsulin.rawValue, model.basalInsulin.rawValue, defaults.bloodGlucoseUnitIsMgDl.description,
                model.bodyWeightKg?.description ?? "-", ExperimentalPredictionPeriod.encode(model.periods), model.macrosEnabled.description,
                defaults.lowMarkValue.description, defaults.highMarkValue.description,
                defaults.experimentalPredictionAdaptive.description, defaults.experimentalDoseHintsEnabled.description,
                defaults.experimentalDoseTargetMgDl.description, defaults.experimentalDoseHintCorrectInRange.description,
                defaults.experimentalPredictionBlend.description, defaults.experimentalPredictionRange.description,
                defaults.experimentalUncoveredInsulinWarning.description, defaults.experimentalUncoveredInsulinWithoutCarbs.description,
                defaults.urgentLowMarkValue.description,
                defaults.healthActivityShowsSteps.description, defaults.healthActivityShowsHeartRate.description,
                defaults.healthActivityShowsBloodPressure.description,
                CustomInsulinStore.signature(defaults: defaults),
                defaults.string(forKey: GlucoseRangePalette.storageKey) ?? "", defaults.experimentalGlucoseDotScale.description]
        return values.joined(separator: "|")
    }

    /// How far back insulin can still be acting: two days, eight for a once-weekly basal, longer for a
    /// custom insulin that lasts longer.
    static func insulinLookBack(basal: InsulinProfile, defaults: UserDefaults = .standard) -> TimeInterval {
        let builtIn: TimeInterval = (basal == .icodec ? 8 : 2) * 24 * 60 * 60
        let longestCustom = CustomInsulinStore.all(defaults: defaults).map(\.durationMinutes).max() ?? 0
        return max(builtIn, TimeInterval(longestCustom * 60))
    }

    /// The forecast for widgets, Live Activity and the watch, while "Show prediction" is on.
    static func companionForecast(defaults: UserDefaults = .standard, now: Date = Date()) -> ExperimentalCompanionForecast? {
        guard defaults.experimentalPredictionEnabled, let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager else { return nil }
        let readings = BgReadingsAccessor(coreDataManager: coreDataManager)
            .getLatestBgReadings(limit: nil, fromDate: now.addingTimeInterval(-2 * 60 * 60), forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
            .map { (date: $0.timeStamp, mgDl: $0.finalValue) }
        var model = ExperimentalPredictionModel(defaults: defaults)
        let treatments = PredictedLowAlert.treatments(in: coreDataManager.mainManagedObjectContext, now: now)
        func standard(trendMomentum: Bool) -> [GlucosePredictionPoint] {
            model.trendMomentum = trendMomentum && defaults.experimentalPredictionTrendMomentum
            return model.forecast(readings: readings, treatments: treatments, isMmol: !defaults.bloodGlucoseUnitIsMgDl,
                                  targetLowMgDl: defaults.lowMarkValue, targetHighMgDl: defaults.highMarkValue, now: now)
        }
        var forecast = standard(trendMomentum: true)
        var isAdaptive = false
        if defaults.experimentalPredictionAdaptive {
            var recent = AdaptiveForecastStore.recentReadingsOnMainContext(coreDataManager: coreDataManager, now: now)
            recent?.appendNewer(dates: readings.map { $0.date }, values: readings.map { $0.mgDl }, until: now)
            let shown = AdaptiveForecastStore.shownForecast(readings: recent, standard: { standard(trendMomentum: $0) },
                                                           horizonMinutes: model.horizonMinutes,
                                                           treatments: AdaptiveTreatmentFeatures(model: ExperimentalPredictionModel(defaults: defaults),
                                                                                                 treatments: treatments),
                                                           defaults: defaults, now: now)
            forecast = shown.points
            isAdaptive = shown.isAdaptive
        }
        guard let first = forecast.first, forecast.count > 1 else { return nil }
        var companion = ExperimentalCompanionForecast(startAsDouble: first.date.timeIntervalSince1970,
                                                      valuesMgDl: forecast.map { ($0.value * 10).rounded() / 10 })
        companion.isAdaptive = isAdaptive ? true : nil
        return companion
    }

    static func onBoard(_ entry: InsulinActivityStack.OnBoard) -> GlucoseChartExperimentalPlots.OnBoard {
        GlucoseChartExperimentalPlots.OnBoard(id: entry.insulin.rawValue, name: entry.insulin.shortName, color: color(entry.insulin),
                                              countsTowardIOB: entry.insulin.countsTowardPrediction, units: entry.units,
                                              activeUntil: entry.activeUntil, effectiveUnits: entry.effectiveUnits)
    }

    static func color(_ insulin: InsulinProfile) -> Color {
        Color(red: Double((insulin.colorHex >> 16) & 0xFF) / 255,
              green: Double((insulin.colorHex >> 8) & 0xFF) / 255,
              blue: Double(insulin.colorHex & 0xFF) / 255)
    }

    static func plots(chartState: GlucoseChartState, dataStart: Date, dataEnd: Date, showsInsulin: Bool,
                      computesOnBoard: Bool = false, defaults: UserDefaults = .standard,
                      now: Date = Date()) async -> GlucoseChartExperimentalPlots {
        var plots = GlucoseChartExperimentalPlots()
        plots.drawsGlucoseAsLine = defaults.experimentalGlucoseChartStyle == .line
        if defaults.experimentalUncertaintyRibbonEnabled {
            plots.uncertainty = GlucoseUncertaintyStore.ribbon(
                entries: GlucoseUncertaintyStore.entries(from: dataStart.addingTimeInterval(-60), to: dataEnd.addingTimeInterval(60)),
                readingDates: chartState.bgReadingDates, readingValues: chartState.bgReadingValues)
        }
        // Apple Health steps and heart rate, along the bottom (Settings > Experimental > Apple Health activity).
        if showsInsulin, defaults.healthActivityShowsSteps || defaults.healthActivityShowsHeartRate {
            let activity = await HealthActivitySeries.load(from: dataStart, to: dataEnd, wantsSteps: defaults.healthActivityShowsSteps,
                                                           wantsHeartRate: defaults.healthActivityShowsHeartRate, now: now)
            plots.steps = activity.steps
            plots.heartRate = activity.heartRate
        }
        if showsInsulin, defaults.healthActivityShowsBloodPressure {
            plots.bloodPressure = await HealthBloodPressure.load(from: dataStart, to: dataEnd).map {
                GlucoseChartExperimentalPlots.BloodPressurePoint(id: $0.id, date: $0.date, systolic: $0.systolic,
                                                                 diastolic: $0.diastolic, pulse: $0.pulse)
            }
        }
        let model = ExperimentalPredictionModel(defaults: defaults)
        let atPresent = chartState.endDate.timeIntervalSince(now) > -ConstantsGlucoseChartSwiftUI.experimentalPredictionPresentTolerance
        let wantsPrediction = defaults.experimentalPredictionEnabled && atPresent
        let wantsInsulin = defaults.experimentalInsulinsEnabled && showsInsulin
        // What is left of each insulin now, for the IOB capsule, with or without the curves.
        let wantsOnBoard = defaults.experimentalInsulinsEnabled && (showsInsulin || computesOnBoard)
        let wantsHint = defaults.experimentalDoseHintsEnabled && showsInsulin && atPresent
        // A pump or AID system owns insulin on board: the logged treatments would not be the whole story.
        let wantsUncovered = defaults.experimentalUncoveredInsulinWarning && showsInsulin && atPresent
            && defaults.dataFlowPolicy.externalIOBSource == nil
        guard wantsPrediction || wantsOnBoard || wantsHint || wantsUncovered else { return plots }

        let futureEnd = now.addingTimeInterval(TimeInterval(model.horizonMinutes * 60))
        let lookBack = max(ExperimentalPredictionModel.lookBack, wantsOnBoard ? insulinLookBack(basal: model.basalInsulin) : 0)
        let fetchStart = min(dataStart, now).addingTimeInterval(-lookBack)
        guard let treatments = await TherapyMetricsManager.shared.experimentalTreatments(from: fetchStart, to: max(dataEnd, futureEnd)) else { return plots }

        if wantsPrediction {
            let readings = zip(chartState.bgReadingDates, chartState.bgReadingValues)
                .filter { $0.0 >= now.addingTimeInterval(-2 * 60 * 60) && $0.0 <= now }
                .map { (date: $0.0, mgDl: $0.1) }
            func standard(trendMomentum: Bool) -> [GlucosePredictionPoint] {
                var standardModel = model
                standardModel.trendMomentum = trendMomentum && model.trendMomentum
                return standardModel.forecast(readings: readings, treatments: treatments, isMmol: !defaults.bloodGlucoseUnitIsMgDl,
                                              targetLowMgDl: defaults.lowMarkValue, targetHighMgDl: defaults.highMarkValue, now: now)
            }
            var forecast = standard(trendMomentum: true)
            var forecastModel = RecordedForecast.standardModel
            if defaults.experimentalPredictionAdaptive, let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager {
                AdaptiveForecastStore.refreshIfDue(coreDataManager: coreDataManager, defaults: defaults, now: now)
                var recent = await AdaptiveForecastStore.recentReadings(coreDataManager: coreDataManager, now: now)
                recent?.appendNewer(dates: chartState.bgReadingDates, values: chartState.bgReadingValues, until: now)
                let shown = AdaptiveForecastStore.shownForecast(readings: recent, standard: { standard(trendMomentum: $0) },
                                                               horizonMinutes: model.horizonMinutes,
                                                               treatments: AdaptiveTreatmentFeatures(model: model, treatments: treatments),
                                                               defaults: defaults, now: now)
                forecast = shown.points
                forecastModel = shown.model
                plots.predictionIsAdaptive = shown.isAdaptive
            }
            plots.prediction = forecast.map { GlucoseChartExperimentalPlots.PredictionPoint(date: $0.date, mgDl: $0.value) }
            if defaults.experimentalPredictionRange, let summary = PredictionAccuracySummary.stored(defaults: defaults) {
                plots.predictionRange = PredictionRange.band(forecast: forecast, model: forecastModel, summary: summary) ?? []
            }
        }

        if wantsHint {
            let parameters = model.parameters(at: now)
            let recent = zip(chartState.bgReadingDates, chartState.bgReadingValues)
                .filter { $0.0 >= now.addingTimeInterval(-40 * 60) && $0.0 <= now }.map { (date: $0.0, mgDl: $0.1) }
            // All insulin of the forecast's insulins still to act, doses before onset included (IOB, not eIOB).
            let onBoard = ExperimentalDoseCalculator.insulinOnBoard(treatments: treatments, model: model, at: now)
            if let hint = DoseHintCalculator.hint(readings: recent, highMgDl: defaults.highMarkValue, targetMgDl: defaults.experimentalDoseTargetMgDl,
                                                  iobUnits: onBoard, insulinSensitivityMgDl: parameters.insulinSensitivityMgDl,
                                                  carbRatio: parameters.carbRatio, correctInRange: defaults.experimentalDoseHintCorrectInRange, now: now) {
                plots.doseHint = GlucoseChartExperimentalPlots.DoseHint(isCarbs: hint.isCarbs, amount: hint.amount, targetMgDl: hint.targetMgDl,
                                                                        minutesAhead: hint.minutesAhead)
            }
        }

        if wantsUncovered,
           let latest = zip(chartState.bgReadingDates, chartState.bgReadingValues)
               .filter({ $0.0 <= now && now.timeIntervalSince($0.0) <= DoseHintCalculator.maximumReadingAge })
               .max(by: { $0.0 < $1.0 }),
           let warning = ExperimentalIobCobRisk.warning(treatments: treatments, model: model, glucoseMgDl: latest.1,
                                                        lowMgDl: defaults.experimentalDoseMarksMgDl.low,
                                                        veryLowMgDl: defaults.experimentalDoseMarksMgDl.urgentLow,
                                                        includesNoCarbs: defaults.experimentalUncoveredInsulinWithoutCarbs, at: now) {
            plots.uncoveredInsulin = GlucoseChartExperimentalPlots.UncoveredInsulin(units: warning.uncoveredUnits,
                                                                                    isVeryLow: warning.level == .veryLow)
        }

        if wantsInsulin {
            let bandEnd = wantsPrediction ? max(dataEnd, futureEnd) : dataEnd
            let dates = InsulinActivityStack.sampleDates(from: dataStart, to: bandEnd, treatments: treatments)
            let band = InsulinActivityStack.band(treatments: treatments, dates: dates,
                                                 bolusDefault: model.bolusInsulin, basalDefault: model.basalInsulin,
                                                 bodyWeightKg: model.bodyWeightKg)
            plots.insulin = band.layers.map { layer in
                GlucoseChartExperimentalPlots.InsulinLayer(
                    id: layer.insulin.rawValue, name: layer.insulin.shortName, color: color(layer.insulin),
                    points: band.dates.indices.map {
                        GlucoseChartExperimentalPlots.InsulinPoint(date: band.dates[$0], bottom: layer.bottoms[$0], top: layer.tops[$0],
                                                                   onBoard: layer.onBoard[$0])
                    },
                    countsTowardIOB: layer.insulin.countsTowardPrediction)
            }
        }
        if wantsOnBoard {
            // Whatever window the chart shows.
            plots.onBoardNow = InsulinActivityStack.onBoard(treatments: treatments, at: now, bolusDefault: model.bolusInsulin,
                                                            basalDefault: model.basalInsulin, bodyWeightKg: model.bodyWeightKg)
                .map { onBoard($0) }
        }
        return plots
    }
}

// MARK: - Quiet window

/// JugglucoNG's quiet window: a temporary, self-ending reduction of alarm *output* for the cinema
/// or a lecture. Evaluation, thresholds and snoozes run as if there were no window; only sound (and
/// in notification-only mode vibration) is taken away. It always ends (at most 24 hours, checked
/// against the clock on every read), and an alarm that stays silenced for the breakthrough time
/// sounds anyway: a low always, every alarm or the very high only by choice.
enum ExperimentalQuietWindow {
    enum Mode: Int, CaseIterable { case vibrateOnly = 0, notificationOnly = 1 }
    enum Scope: Int, CaseIterable { case all = 0, veryHighOnly = 1 }
    enum Delivery: Equatable {
        case normal, vibrateOnly, silent
        var allowsSound: Bool { self == .normal }
        var allowsVibration: Bool { self != .silent }
    }

    static let maximumMinutes = 24 * 60
    static let presetMinutes = [30, 60, 120, 180]
    static let breakthroughChoices = [5, 10, 15, 20, 30]
    static let defaultBreakthroughMinutes = 10
    /// A silenced delivery this long after the previous one of the same alarm starts a new episode.
    static let silencedEpisodeStale: TimeInterval = 30 * 60

    static let untilKey = "experimentalQuietWindowUntil"
    private static let modeKey = "experimentalQuietWindowMode"
    private static let scopeKey = "experimentalQuietWindowScope"
    private static let breakthroughKey = "experimentalQuietWindowBreakthroughMinutes"
    private static let silencedKey = "experimentalQuietWindowSilenced"

    /// The end of the running window, nil when none runs (an end the clock has passed is cleared).
    static func until(now: Date = Date(), defaults: UserDefaults = .standard) -> Date? {
        guard let until = defaults.object(forKey: untilKey) as? Date else { return nil }
        guard until > now else {
            end(defaults: defaults)
            return nil
        }
        return until
    }

    @discardableResult
    static func start(minutes: Int, now: Date = Date(), defaults: UserDefaults = .standard) -> Date {
        let until = now.addingTimeInterval(TimeInterval(min(max(minutes, 1), maximumMinutes) * 60))
        defaults.set(until, forKey: untilKey)
        defaults.removeObject(forKey: silencedKey)
        return until
    }

    static func end(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: untilKey)
        defaults.removeObject(forKey: silencedKey)
    }

    static func mode(defaults: UserDefaults = .standard) -> Mode { Mode(rawValue: defaults.integer(forKey: modeKey)) ?? .vibrateOnly }
    static func setMode(_ mode: Mode, defaults: UserDefaults = .standard) { defaults.set(mode.rawValue, forKey: modeKey) }
    static func scope(defaults: UserDefaults = .standard) -> Scope { Scope(rawValue: defaults.integer(forKey: scopeKey)) ?? .all }
    static func setScope(_ scope: Scope, defaults: UserDefaults = .standard) { defaults.set(scope.rawValue, forKey: scopeKey) }

    static func breakthroughMinutes(defaults: UserDefaults = .standard) -> Int {
        let stored = defaults.integer(forKey: breakthroughKey)
        return (5...30).contains(stored) ? stored : defaultBreakthroughMinutes
    }

    static func setBreakthroughMinutes(_ minutes: Int, defaults: UserDefaults = .standard) {
        defaults.set((5...30).contains(minutes) ? minutes : defaultBreakthroughMinutes, forKey: breakthroughKey)
    }

    /// What an alarm that is silenced since `silencedSince` may do at `now`.
    static func decide(kind: AlertKind, mode: Mode, scope: Scope, breakthroughMinutes: Int,
                       silencedSince: Date, now: Date) -> Delivery {
        let hypo = kind == .low || kind == .verylow
        let mayBreakThrough = hypo || scope == .all || kind == .veryhigh
        if mayBreakThrough, now.timeIntervalSince(silencedSince) >= TimeInterval(breakthroughMinutes * 60) { return .normal }
        return mode == .notificationOnly ? .silent : .vibrateOnly
    }

    /// The delivery for an alarm being raised at `date`, remembering when its silenced episode began.
    static func delivery(for kind: AlertKind, at date: Date, now: Date = Date(), defaults: UserDefaults = .standard) -> Delivery {
        guard let until = until(now: now, defaults: defaults), date < until else { return .normal }
        var silenced = (defaults.dictionary(forKey: silencedKey) as? [String: [Double]]) ?? [:]
        let key = String(kind.rawValue)
        var since = date
        if let entry = silenced[key], entry.count == 2,
           date.timeIntervalSince1970 - entry[1] <= silencedEpisodeStale {
            since = Date(timeIntervalSince1970: entry[0])
        }
        let delivery = decide(kind: kind, mode: mode(defaults: defaults), scope: scope(defaults: defaults),
                              breakthroughMinutes: breakthroughMinutes(defaults: defaults), silencedSince: since, now: date)
        silenced[key] = [since.timeIntervalSince1970, date.timeIntervalSince1970]
        defaults.set(silenced, forKey: silencedKey)
        return delivery
    }
}

// MARK: - Uncertainty ribbon

/// JugglucoNG `GlucoseUncertainty` for the readings of an estimator that says how sure it is
/// (Sibionics Adaptive V2): the 90 % interval around each value, kept 36 hours in Application
/// Support. Display only — readings, alarms and uploads never see it.
enum GlucoseUncertaintyStore {
    struct Entry: Codable, Equatable {
        let date: Date
        /// The value the interval was computed around; the chart shifts the interval to the reading drawn.
        let mgDl: Double
        let lower: Double
        let upper: Double

        var isUsable: Bool { lower.isFinite && upper.isFinite && lower > 0 && upper >= lower }
    }

    static let keptFor: TimeInterval = 36 * 60 * 60
    private static let queue = DispatchQueue(label: "glucose.uncertainty", qos: .utility)
    private static var cache: [Entry]?

    static var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("experimental-glucose-uncertainty.json")
    }

    /// Entries oldest first, one per moment (a newer entry for the same second replaces the older one).
    static func merged(_ existing: [Entry], adding new: [Entry], now: Date) -> [Entry] {
        var byDate: [TimeInterval: Entry] = [:]
        for entry in existing + new where entry.isUsable && now.timeIntervalSince(entry.date) <= keptFor {
            byDate[entry.date.timeIntervalSince1970.rounded()] = entry
        }
        return byDate.values.sorted { $0.date < $1.date }
    }

    static func record(_ entries: [Entry], now: Date = Date()) {
        guard !entries.isEmpty else { return }
        queue.async {
            let updated = merged(loadLocked(), adding: entries, now: now)
            cache = updated
            guard let url = fileURL else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(updated).write(to: url, options: .atomic)
        }
    }

    static func entries(from start: Date, to end: Date) -> [Entry] {
        queue.sync { loadLocked().filter { $0.date >= start && $0.date <= end } }
    }

    static func clear() {
        queue.sync {
            cache = []
            if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        }
    }

    private static func loadLocked() -> [Entry] {
        if let cache { return cache }
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        cache = decoded
        return decoded
    }

    /// The ribbon around the readings drawn: each stored interval keeps its width and follows its
    /// reading (JugglucoNG `GlucoseUncertainty.shifted`, so calibration moves it with the line).
    /// A reading without an interval within 30 seconds leaves a hole.
    static func ribbon(entries: [Entry], readingDates: [Date], readingValues: [Double]) -> [GlucoseChartExperimentalPlots.UncertaintyPoint] {
        guard !entries.isEmpty else { return [] }
        let sorted = entries.sorted { $0.date < $1.date }
        var result: [GlucoseChartExperimentalPlots.UncertaintyPoint] = []
        for (date, value) in zip(readingDates, readingValues) where value > 0 {
            var low = 0, high = sorted.count
            while low < high {
                let middle = (low + high) / 2
                if sorted[middle].date < date { low = middle + 1 } else { high = middle }
            }
            let candidates = [low - 1, low].filter { sorted.indices.contains($0) }
            guard let nearest = candidates.min(by: { abs(sorted[$0].date.timeIntervalSince(date)) < abs(sorted[$1].date.timeIntervalSince(date)) }),
                  abs(sorted[nearest].date.timeIntervalSince(date)) <= 30 else { continue }
            let entry = sorted[nearest]
            let shift = value - entry.mgDl
            result.append(GlucoseChartExperimentalPlots.UncertaintyPoint(date: date, lower: entry.lower + shift, upper: entry.upper + shift))
        }
        return result.sorted { $0.date < $1.date }
    }
}

// MARK: - Amount assist

/// JugglucoNG `JournalAmountAssist`: where the treatment editor's steppers start and how far they
/// move, read only from what the person typed themselves. It estimates nothing and changes no
/// setting; it repeats the person's own logging back to them.
enum TreatmentAmountAssist {
    struct Habit: Equatable {
        /// What one press of the stepper adds.
        let step: Double
        /// What is usually logged around this time of day; nil until the log can say.
        let usual: Double?
    }

    struct Entry {
        let date: Date
        let amount: Double
    }

    static let defaultInsulinStep = 0.5
    static let defaultCarbStep = 5.0
    /// Coarsest first: the first one that fits the log wins.
    static let insulinSteps = [1, 0.5, 0.25, 0.1]
    static let carbSteps = [15.0, 10, 5]

    static let habitWindow: TimeInterval = 60 * 24 * 60 * 60
    private static let stepMinimumSamples = 8
    private static let stepMinimumShare = 0.85
    private static let gridTolerance = 1e-3
    private static let timeOfDayWindowMinutes = 120
    private static let usualMinimumAtThisTime = 3
    private static let usualMinimumOverall = 5
    static let mealWindow: TimeInterval = 90 * 60
    /// A dose this long before food is a pre-bolus for it, not an earlier meal's dose.
    static let preBolus: TimeInterval = 30 * 60

    static func insulinHabit(_ entries: [Entry], at date: Date, calendar: Calendar = .current) -> Habit {
        habit(entries, steps: insulinSteps, defaultStep: defaultInsulinStep, at: date, calendar: calendar)
    }

    static func carbHabit(_ entries: [Entry], at date: Date, calendar: Calendar = .current) -> Habit {
        habit(entries, steps: carbSteps, defaultStep: defaultCarbStep, at: date, calendar: calendar)
    }

    /// Carbs from the last 90 minutes with no dose after them (any dose, however small, so a split
    /// bolus reads as covered); nil when there are none.
    static func uncoveredCarbs(carbs: [Entry], doses: [Entry], at date: Date) -> Double? {
        let lastDose = doses.filter { $0.date <= date && $0.amount > 0 }.map(\.date).max()
        let meals = carbs.filter { entry in
            entry.amount > 0 && entry.date >= date.addingTimeInterval(-mealWindow) && entry.date <= date
                && (lastDose.map { entry.date > $0.addingTimeInterval(preBolus) } ?? true)
        }
        return meals.isEmpty ? nil : meals.reduce(0) { $0 + $1.amount }
    }

    /// One press away from `current`, landing on the step's grid: with 1 U steps, 2.5 goes to 3
    /// and 2. Never below zero.
    static func stepped(_ current: Double, direction: Int, step: Double) -> Double {
        let position = current / step
        let nearest = position.rounded()
        let next: Double
        if abs(position - nearest) < gridTolerance {
            next = nearest + Double(direction)
        } else {
            next = direction > 0 ? position.rounded(.up) : position.rounded(.down)
        }
        return max(0, next * step)
    }

    private static func habit(_ entries: [Entry], steps: [Double], defaultStep: Double, at date: Date, calendar: Calendar) -> Habit {
        let typed = entries.filter {
            $0.amount.isFinite && $0.amount > 0 && $0.date <= date && $0.date >= date.addingTimeInterval(-habitWindow)
        }
        let step = learnedStep(typed.map(\.amount), steps: steps, defaultStep: defaultStep)
        return Habit(step: step, usual: usualAmount(typed, step: step, at: date, calendar: calendar))
    }

    private static func learnedStep(_ amounts: [Double], steps: [Double], defaultStep: Double) -> Double {
        guard amounts.count >= stepMinimumSamples else { return defaultStep }
        return steps.first { step in
            Double(amounts.filter { onGrid($0, step: step) }.count) >= Double(amounts.count) * stepMinimumShare
        } ?? defaultStep
    }

    private static func onGrid(_ amount: Double, step: Double) -> Bool {
        let position = amount / step
        return abs(position - position.rounded()) < gridTolerance
    }

    /// The amount logged most often around this time of day, or across the whole log when this
    /// time of day has too few entries. With nothing repeated, the middle of the log.
    private static func usualAmount(_ entries: [Entry], step: Double, at date: Date, calendar: Calendar) -> Double? {
        let minute = minuteOfDay(date, calendar: calendar)
        let atThisTime = entries.filter { timeOfDayDistance(minuteOfDay($0.date, calendar: calendar), minute) <= timeOfDayWindowMinutes }
        let pool: [Entry]
        if atThisTime.count >= usualMinimumAtThisTime {
            pool = atThisTime
        } else if entries.count >= usualMinimumOverall {
            pool = entries
        } else {
            return nil
        }
        // Kotlin roundToInt rounds half up (towards positive infinity).
        let byAmount = Dictionary(grouping: pool) { Int(($0.amount / step + 0.5).rounded(.down)) }
        guard let best = byAmount.max(by: { lhs, rhs in
            if lhs.value.count != rhs.value.count { return lhs.value.count < rhs.value.count }
            return (lhs.value.map(\.date).max() ?? .distantPast) < (rhs.value.map(\.date).max() ?? .distantPast)
        }) else { return nil }
        let position: Int
        if best.value.count >= 2 {
            position = best.key
        } else {
            let keys = byAmount.keys.sorted()
            position = keys[(keys.count - 1) / 2]
        }
        return max(Double(position) * step, step)
    }

    private static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private static func timeOfDayDistance(_ first: Int, _ second: Int) -> Int {
        let distance = abs(first - second)
        return min(distance, 24 * 60 - distance)
    }
}

// MARK: - Bluetooth glucose meters

/// A finger-stick reading a meter sent: its record number on the meter, when, and mg/dL.
struct GlucoseMeterRecord: Equatable {
    let sequence: Int
    let date: Date
    let mgDl: Double
}

/// The Bluetooth SIG Glucose Profile (service 0x1808), as JugglucoNG `GlucoseMeterGatt` reads it:
/// Glucose Measurement 0x2A18 notifications answer a Record Access Control Point 0x2A52 request.
enum GlucoseMeterGATT {
    static let service = CBUUID(string: "1808")
    static let measurement = CBUUID(string: "2A18")
    static let context = CBUUID(string: "2A34")
    static let recordAccess = CBUUID(string: "2A52")
    static let mgDlPerMmol = 18.0182

    enum RecordAccessResult: Equatable {
        case success
        case noRecords
        case failed(Int)
    }

    /// IEEE-11073 16-bit SFLOAT; nil for NaN, NRes, ±infinity and reserved values.
    static func sfloat(_ raw: UInt16) -> Double? {
        guard ![0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801].contains(raw) else { return nil }
        var mantissa = Int(raw & 0x0FFF)
        if mantissa >= 0x0800 { mantissa -= 0x1000 }
        var exponent = Int(raw >> 12)
        if exponent >= 0x8 { exponent -= 0x10 }
        return Double(mantissa) * pow(10, Double(exponent))
    }

    /// One Glucose Measurement, in the meter's local time (the phone's time zone); nil for a control
    /// solution, a record without a concentration, or one that cannot be read.
    static func parseMeasurement(_ data: Data, timeZone: TimeZone = .current) -> GlucoseMeterRecord? {
        let bytes = [UInt8](data)
        guard bytes.count >= 10 else { return nil }
        let flags = bytes[0]
        let sequence = Int(bytes[1]) | Int(bytes[2]) << 8
        var components = DateComponents()
        components.year = Int(bytes[3]) | Int(bytes[4]) << 8
        components.month = Int(bytes[5])
        components.day = Int(bytes[6])
        components.hour = Int(bytes[7])
        components.minute = Int(bytes[8])
        components.second = Int(bytes[9])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard (2000...2100).contains(components.year ?? 0), var date = calendar.date(from: components) else { return nil }
        var offset = 10
        if flags & 0x01 != 0 {
            guard bytes.count >= offset + 2 else { return nil }
            let minutes = Int(Int16(bitPattern: UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8))
            date = date.addingTimeInterval(TimeInterval(minutes * 60))
            offset += 2
        }
        guard flags & 0x02 != 0, bytes.count >= offset + 3,
              let value = sfloat(UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8) else { return nil }
        // Type in the low nibble: 0x0A is control solution.
        if bytes[offset + 2] & 0x0F == 0x0A { return nil }
        let mgDl = flags & 0x04 != 0 ? value * 1000 * mgDlPerMmol : value * 100_000
        guard mgDl.isFinite, (10...700).contains(mgDl) else { return nil }
        return GlucoseMeterRecord(sequence: sequence, date: date, mgDl: mgDl)
    }

    /// Report stored records: all, or those from `sequence` on.
    static func reportRecords(from sequence: Int?) -> Data {
        guard let sequence else { return Data([0x01, 0x01]) }
        return Data([0x01, 0x03, 0x01, UInt8(sequence & 0xFF), UInt8((sequence >> 8) & 0xFF)])
    }

    /// The meter's answer to a request (op code 0x06); nil for anything else.
    static func recordAccessResult(_ data: Data) -> RecordAccessResult? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, bytes[0] == 0x06 else { return nil }
        switch bytes[3] {
        case 0x01: return .success
        case 0x06: return .noRecords
        default: return .failed(Int(bytes[3]))
        }
    }
}

/// CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF), as JugglucoNG `Crc16CcittFalse`.
enum CRC16CCITTFalse {
    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        return crc
    }

    /// The last two bytes are the little-endian CRC of the rest.
    static func validates(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 3 else { return false }
        let expected = checksum(Array(bytes.dropLast(2)))
        return expected == UInt16(bytes[bytes.count - 2]) | UInt16(bytes[bytes.count - 1]) << 8
    }
}

/// JugglucoNG `VerioSession`: the OneTouch Verio (Flex/Reflect) vendor protocol. One command at a
/// time, every data answer acked with 0x81; meter time, record counter, number of records, then
/// records from the newest down to what is already stored (at most 15 per connection).
struct VerioMeterSession {
    static let service = CBUUID(string: "AF9DF7A1-E595-11E3-96B4-0002A5D5C51B")
    static let write = CBUUID(string: "AF9DF7A2-E595-11E3-96B4-0002A5D5C51B")
    static let notify = CBUUID(string: "AF9DF7A3-E595-11E3-96B4-0002A5D5C51B")
    /// Meter timestamps count seconds from this offset.
    static let timeOffset: Int64 = 946_684_799
    static let maximumBackfillRecords = 15

    private enum Stage { case idle, time, recordCounter, recordCount, records, done }

    private var outbox: [Data] = []
    private(set) var readings: [GlucoseMeterRecord] = []
    private var stage = Stage.idle
    private(set) var isFailed = false
    private var meterTimeOffset: TimeInterval = 0
    private var haveMeterTime = false
    private var highestRecordNumber = -1
    private var numberOfRecords = -1
    private var requestedRecord = -1
    private var nextRecordToRequest = -1
    private var recordsRequested = 0
    private var walkFloor = 0
    /// Records the walk has had an answer for, whatever they held.
    private(set) var walkedRecords = Set<Int>()

    var isDone: Bool { stage == .done }
    /// The walk went down to what was already stored (or its 15-record limit) without failing.
    var completedWalk: Bool { stage == .done && !isFailed }

    mutating func begin() {
        self = VerioMeterSession()
        stage = .time
        outbox.append(Self.command(0x20, 0x02))
    }

    mutating func take() -> Data? { outbox.isEmpty ? nil : outbox.removeFirst() }
    mutating func putBack(_ command: Data) { outbox.insert(command, at: 0) }

    mutating func takeReadings() -> [GlucoseMeterRecord] {
        defer { readings = [] }
        return readings
    }

    /// Frames a payload: 0x01 | 0x02 size 0x00 0x03 payload 0x03 crc16-LE.
    static func command(_ payload: UInt8...) -> Data {
        var frame: [UInt8] = [0x02, UInt8(payload.count + 7), 0x00, 0x03] + payload + [0x03]
        let crc = CRC16CCITTFalse.checksum(frame)
        frame += [UInt8(crc & 0xFF), UInt8(crc >> 8)]
        return Data([0x01] + frame)
    }

    /// - Parameter alreadyHave: the highest record already stored; the walk stops there.
    mutating func onNotification(_ data: Data, alreadyHave: Int, now: Date = Date()) {
        guard stage != .idle else { return }
        let message = [UInt8](data)
        guard !message.isEmpty else { return }
        if message.count == 1 { return } // the meter's ack of a command
        guard message.count > 5 else { return reject() }
        guard Int(message[2]) == message.count - 1 else { return reject() }
        guard CRC16CCITTFalse.validates(Array(message.dropFirst())) else { return reject() }
        guard message[5] == 0x06 else { return reject() }
        handleData(Array(message[6..<(message.count - 3)]), alreadyHave: alreadyHave, now: now)
        outbox.append(Data([0x81]))
        if let next = advance() { outbox.append(next) }
    }

    private mutating func reject() {
        outbox.append(Data([0x81]))
        stage = .done
        isFailed = true
    }

    private static func uint32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }

    private mutating func handleData(_ result: [UInt8], alreadyHave: Int, now: Date) {
        switch stage {
        case .time:
            guard result.count == 4 else { return }
            let meterTime = TimeInterval(Int64(Int32(bitPattern: Self.uint32(result, 0))) + Self.timeOffset)
            meterTimeOffset = now.timeIntervalSince1970 - meterTime
            haveMeterTime = true
        case .recordCounter:
            guard result.count == 4 else { return }
            highestRecordNumber = Int(Int32(bitPattern: Self.uint32(result, 0)))
        case .recordCount:
            guard result.count == 2 else { return }
            numberOfRecords = Int(result[0]) | Int(result[1]) << 8
            startRecordRequests(alreadyHave: alreadyHave)
        case .records:
            let record = requestedRecord
            defer {
                // The walk moves on whatever the record says, or one bad record is asked for forever.
                nextRecordToRequest = record - 1
                recordsRequested += 1
                if record > 0 { walkedRecords.insert(record) }
            }
            guard record > 0, result.count >= 11, haveMeterTime else { return }
            let mgDl = Int(result[4]) | Int(result[5]) << 8
            guard (20...700).contains(mgDl) else { return }
            let seconds = TimeInterval(Int64(Self.uint32(result, 0)) + Self.timeOffset) + meterTimeOffset
            readings.append(GlucoseMeterRecord(sequence: record, date: Date(timeIntervalSince1970: seconds), mgDl: Double(mgDl)))
        case .idle, .done:
            break
        }
    }

    private mutating func startRecordRequests(alreadyHave: Int) {
        guard highestRecordNumber >= 0, numberOfRecords >= 0, numberOfRecords > 0 else {
            nextRecordToRequest = 0
            return
        }
        let oldest = max(highestRecordNumber - numberOfRecords, 0)
        walkFloor = max(oldest, alreadyHave)
        nextRecordToRequest = highestRecordNumber
        recordsRequested = 0
    }

    private mutating func advance() -> Data? {
        switch stage {
        case .time: stage = .recordCounter
        case .recordCounter: stage = .recordCount
        case .recordCount: stage = .records
        default: break
        }
        switch stage {
        case .recordCounter: return Self.command(0x0A, 0x02, 0x06)
        case .recordCount: return Self.command(0x27, 0x00)
        case .records:
            guard nextRecordToRequest > walkFloor, recordsRequested < Self.maximumBackfillRecords else {
                stage = .done
                return nil
            }
            requestedRecord = nextRecordToRequest
            return Self.command(0xB3, UInt8(requestedRecord & 0xFF), UInt8((requestedRecord >> 8) & 0xFF))
        default:
            return nil
        }
    }
}

/// JugglucoNG `SatelliteMeterProtocol`: the ELTA Satellite (Сателлит+) meter over the Nordic UART
/// service, ASCII commands one at a time: PIN, clock (UTC), then records `rd.000`… until an empty slot.
enum SatelliteMeterProtocol {
    static let service = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    static let rx = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    static let tx = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")
    static let maximumBackfillRecords = 10
    static let emptySlot = "rd000000000000000000"
    /// The meter reports capillary values; JugglucoNG converts them to plasma.
    static let capillaryToPlasma = 1.12

    /// A three-digit PIN as typed, or the PIN derived from the code printed on the meter
    /// (D or E and at least seven digits).
    static func resolvePin(_ input: String?) -> String? {
        let value = (input ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count == 3, value.allSatisfy(\.isASCII), value.allSatisfy(\.isNumber) { return value }
        guard let first = value.uppercased().first, first == "D" || first == "E" else { return nil }
        let digits = value.dropFirst()
        guard digits.count >= 7, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let number = UInt64(digits.suffix(6)) else { return nil }
        let scrambled = (number &* 599_681_139 &+ 123) & 0xFFFF_FFFF
        return String(format: "%03d", Int(scrambled % 1000))
    }

    static func pinCommand(_ pin: String) -> Data { Data("pin.\(pin)".utf8) }

    static func setTimeCommand(_ date: Date) -> Data {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return Data(String(format: "settime.%02d%02d%02d%02d%02d%02d", (parts.year ?? 0) % 100, parts.month ?? 0, parts.day ?? 0,
                           parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0).utf8)
    }

    static func recordCommand(_ index: Int) -> Data { Data(String(format: "rd.%03d", min(max(index, 0), 999)).utf8) }

    static func decode(_ data: Data) -> String {
        (String(data: data, encoding: .ascii) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `rd` + yyMMddHHmmss (UTC) + three digits + glucose in tenths of mmol/L (capillary).
    static func parseRecord(_ response: String, index: Int) -> GlucoseMeterRecord? {
        let text = Array(response.lowercased())
        guard text.count == 20, text[0] == "r", text[1] == "d", text[2...].allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        func number(_ range: Range<Int>) -> Int { Int(String(text[range])) ?? -1 }
        var components = DateComponents()
        components.year = 2000 + number(2..<4)
        components.month = number(4..<6)
        components.day = number(6..<8)
        components.hour = number(8..<10)
        components.minute = number(10..<12)
        components.second = number(12..<14)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else { return nil }
        let tenths = (Double(number(17..<20)) * capillaryToPlasma * GlucoseMeterGATT.mgDlPerMmol).rounded()
        guard (200...7000).contains(tenths) else { return nil }
        return GlucoseMeterRecord(sequence: index, date: date, mgDl: tenths / 10)
    }
}

/// JugglucoNG `SatelliteMeterSession`: authentication, clock sync and up to ten records.
struct SatelliteMeterSession {
    enum Update: Equatable {
        case send(Data)
        case complete
        case failed(String)
    }

    private enum Stage { case ready, awaitingPin, awaitingTimeAck, awaitingRecord, complete }

    let pin: String
    let now: Date
    private var stage = Stage.ready
    private var recordIndex = 0
    private(set) var readings: [GlucoseMeterRecord] = []

    init(pin: String, now: Date = Date()) {
        self.pin = pin
        self.now = now
    }

    mutating func notificationsEnabled() -> Update {
        guard stage == .ready else { return fail("Satellite session already started") }
        stage = .awaitingPin
        return .send(SatelliteMeterProtocol.pinCommand(pin))
    }

    mutating func onNotification(_ data: Data) -> Update {
        let response = SatelliteMeterProtocol.decode(data)
        switch stage {
        case .awaitingPin:
            guard response.lowercased() == "pin.ok" else { return fail(ExperimentalTexts.text("meter.pinRejected", "The meter refused the code.")) }
            stage = .awaitingTimeAck
            return .send(SatelliteMeterProtocol.setTimeCommand(now))
        case .awaitingTimeAck:
            stage = .awaitingRecord
            recordIndex = 0
            return .send(SatelliteMeterProtocol.recordCommand(0))
        case .awaitingRecord:
            if response.lowercased() == SatelliteMeterProtocol.emptySlot { return finish() }
            guard let reading = SatelliteMeterProtocol.parseRecord(response, index: recordIndex) else {
                return fail("Malformed Satellite record")
            }
            guard reading.date <= now.addingTimeInterval(24 * 60 * 60) else { return fail("Satellite record timestamp is in the future") }
            readings.append(reading)
            recordIndex += 1
            return recordIndex >= SatelliteMeterProtocol.maximumBackfillRecords ? finish() : .send(SatelliteMeterProtocol.recordCommand(recordIndex))
        case .ready:
            return fail("Satellite notification before authentication")
        case .complete:
            return .complete
        }
    }

    private mutating func finish() -> Update {
        stage = .complete
        return .complete
    }

    private mutating func fail(_ message: String) -> Update {
        stage = .complete
        return .failed(message)
    }
}

/// The paired meter and how far its records have been read (UserDefaults).
enum GlucoseMeterStore {
    enum Kind: String, Codable { case gatt, verio, satellite }

    struct Meter: Codable, Equatable {
        let identifier: UUID
        let name: String
        let kind: Kind
        /// Highest record number read (Satellite numbers its records from the newest, so not there).
        var lastSequence: Int?
        var lastSync: Date?
        /// Satellite: the PIN, from the code printed on the meter.
        var pin: String?
    }

    private static let key = "experimentalGlucoseMeter"

    /// The record cursor after a read. A completed read moves it to the newest record read; an
    /// interrupted one only as far as records were read without a gap above the old cursor, since a
    /// Verio walks newest first and the records below what arrived were never read. Without an old
    /// cursor an interrupted read leaves none, so the next read starts from the beginning again.
    static func nextCursor(previous: Int?, read: Set<Int>, completed: Bool) -> Int? {
        guard let newest = read.max() else { return previous }
        if completed { return max(previous ?? 0, newest) }
        guard var cursor = previous else { return nil }
        while read.contains(cursor + 1) { cursor += 1 }
        return cursor
    }

    static func meter(defaults: UserDefaults = .standard) -> Meter? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Meter.self, from: $0) }
    }

    static func save(_ meter: Meter?, defaults: UserDefaults = .standard) {
        if let meter, let data = try? JSONEncoder().encode(meter) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}

/// Stores meter readings as BG check treatments, skipping any already logged within a minute
/// with the same value.
enum GlucoseMeterImport {
    static func newRecords(_ records: [GlucoseMeterRecord], existing: [(date: Date, mgDl: Double)]) -> [GlucoseMeterRecord] {
        var seen = existing
        var result: [GlucoseMeterRecord] = []
        for record in records.sorted(by: { $0.date < $1.date }) {
            let duplicate = seen.contains { abs($0.date.timeIntervalSince(record.date)) <= 60 && abs($0.mgDl - record.mgDl) < 1 }
            guard !duplicate else { continue }
            result.append(record)
            seen.append((record.date, record.mgDl))
        }
        return result
    }

    @discardableResult
    static func save(_ records: [GlucoseMeterRecord], meterName: String, coreDataManager: CoreDataManager) -> Int {
        saveRecords(records, meterName: meterName, coreDataManager: coreDataManager).count
    }

    /// Saves what is new and returns exactly those records (oldest first), so that the newest can be offered for calibration.
    static func saveRecords(_ records: [GlucoseMeterRecord], meterName: String, coreDataManager: CoreDataManager) -> [GlucoseMeterRecord] {
        guard let earliest = records.map(\.date).min() else { return [] }
        let context = coreDataManager.mainManagedObjectContext
        let existing = TreatmentEntryAccessor(coreDataManager: coreDataManager)
            .getLatestTreatments(limit: nil, fromDate: earliest.addingTimeInterval(-120))
            .filter { $0.treatmentType == .BgCheck && !$0.treatmentdeleted }
            .map { (date: $0.date, mgDl: $0.value) }
        let fresh = newRecords(records, existing: existing)
        for record in fresh {
            _ = TreatmentEntry(date: record.date, value: record.mgDl, treatmentType: .BgCheck, nightscoutEventType: nil,
                               enteredBy: meterName, notes: nil, nsManagedObjectContext: context)
        }
        if !fresh.isEmpty { coreDataManager.saveChanges() }
        return fresh
    }
}

// MARK: - Meter readings as calibrations

extension Notification.Name {
    /// Posted when a meter read left a reading that may calibrate the sensor (`MeterCalibrationStore.offer`).
    static let meterCalibrationCandidateAvailable = Notification.Name("meterCalibrationCandidateAvailable")
}

/// What a new reading from the paired Bluetooth meter does to the calibration. Port of xDrip+
/// `bluetooth_meter_for_calibrations` (`ask`: the calibration prompt opens with the meter's value) and
/// `bluetooth_meter_for_calibrations_auto` (`automatic`: `BloodTest.opportunisticCalibration`). Off by default.
enum MeterCalibrationMode: Int, CaseIterable {
    case off = 0
    case ask = 1
    case automatic = 2
}

/// The newest reading a meter has delivered and nobody has dealt with yet.
struct MeterCalibrationCandidate: Codable, Equatable {
    let date: Date
    let mgDl: Double
    let meterName: String
}

/// What became of the last candidate, shown on the meter screen. `result` is "calibrated", "asked", "failed" or a
/// `MeterCalibration.Reason` raw value.
struct MeterCalibrationOutcome: Codable, Equatable {
    let result: String
    let measured: Date
    let mgDl: Double
    let recordedAt: Date
}

/// The decision rules (xDrip+ `BluetoothGlucoseMeter.evaluateLastRecords`, `BloodTest.opportunisticCalibration`,
/// `AddCalibration`). Differences from xDrip+, all because xDrip4iOS pairs a calibration with the latest reading and
/// stamps it with the current time (`Calibrator.createNewCalibration`), where xDrip+ can pair it with an older reading:
/// - ask: the prompt opens only for a reading at most `askWindow` old (xDrip+: 12 hours);
/// - automatic: waits for the sensor reading that corresponds to the measurement (`interstitialLag` later, within
///   `pairingTolerance`, as xDrip+) and gives up when the latest reading is already past that window, instead of using an
///   older reading;
/// - automatic: the trend must be steady by the Home calibration guidance (`CalibrationReadinessEvaluator`: at most
///   1 mg/dL per minute over the last 30 minutes, xDrip+ looks at one reading's slope) and the sensor noise not bad.
enum MeterCalibration {
    /// xDrip+ `AddCalibration.estimatedInterstitialLagSeconds`: the sensor follows blood glucose about 10 minutes late.
    static let interstitialLag: TimeInterval = 600
    /// xDrip+ `BgGraphBuilder.DEXCOM_PERIOD`: how far a sensor reading may be from the moment it is paired with.
    static let pairingTolerance: TimeInterval = 300
    /// xDrip+ `opportunisticCalibration`: no automatic calibration within an hour of the last one.
    static let minimumIntervalAfterCalibration: TimeInterval = 3600
    /// xDrip+ `BloodTest.create`: a reading up to 10 minutes ahead of the phone's clock counts as taken now.
    static let futureTolerance: TimeInterval = 600
    /// xDrip+ `evaluateLastRecords`: a reading older than 12 hours is ignored.
    static let maximumAge: TimeInterval = 12 * 3600
    /// Ask mode: the oldest reading that still opens the prompt.
    static let askWindow: TimeInterval = 20 * 60
    /// xDrip+ `BloodTest.createFromCal`: the values it accepts.
    static let valueRange: ClosedRange<Double> = 40...400

    /// Sensors whose own mg/dL value a fingerstick moves in the app (`getCalibrator`: `Sibionics2XDripCalibrator`).
    /// MQ is not in the list on purpose: its driver takes the fingerstick itself.
    static func supports(_ type: CGMTransmitterType) -> Bool {
        switch type {
        case .sibionics2, .iCan, .aiDex, .anytime, .ottai, .careSensAir, .sibionicsGs3China, .sibionicsGs1Pro: return true
        default: return false
        }
    }

    enum Reason: String, Equatable {
        case off, future, tooOld, valueOutOfRange, notNewerThanCalibration, tooLateForLatestReading
        case noCalibration, recentCalibration, missedWindow, unsupported
    }

    enum Decision: Equatable {
        /// Forget the reading, for this reason.
        case discard(Reason)
        /// Keep it and decide again at the next sensor reading.
        case wait
        /// Open the calibration prompt with the meter's value.
        case prompt
        /// Calibrate now.
        case calibrate
    }

    struct Context: Equatable {
        var mode: MeterCalibrationMode
        var now: Date
        /// The newest visible reading of the active sensor (nil when there is none in the last half hour).
        var latestReadingDate: Date?
        /// The newest real calibration of the active sensor.
        var lastCalibrationDate: Date?
        /// The Home calibration guidance calls the trend steady.
        var trendIsStable: Bool
        /// The Home calibration guidance does not call the sensor noise bad.
        var noiseIsAcceptable: Bool
    }

    static func decide(_ candidate: MeterCalibrationCandidate, in context: Context) -> Decision {
        guard context.mode != .off else { return .discard(.off) }
        let age = context.now.timeIntervalSince(candidate.date)
        if age < -futureTolerance { return .discard(.future) }
        if age > maximumAge { return .discard(.tooOld) }
        guard valueRange.contains(candidate.mgDl) else { return .discard(.valueOutOfRange) }
        let measured = min(candidate.date, context.now)
        if let last = context.lastCalibrationDate, measured <= last { return .discard(.notNewerThanCalibration) }
        switch context.mode {
        case .off:
            return .discard(.off)
        case .ask:
            return age > askWindow ? .discard(.tooLateForLatestReading) : .prompt
        case .automatic:
            guard let last = context.lastCalibrationDate else { return .discard(.noCalibration) }
            if context.now.timeIntervalSince(last) < minimumIntervalAfterCalibration { return .discard(.recentCalibration) }
            let target = measured.addingTimeInterval(interstitialLag)
            guard let latest = context.latestReadingDate else { return .wait }
            if latest < target.addingTimeInterval(-pairingTolerance) { return .wait }
            if latest > target.addingTimeInterval(pairingTolerance) { return .discard(.missedWindow) }
            return context.trendIsStable && context.noiseIsAcceptable ? .calibrate : .wait
        }
    }

    // MARK: Texts

    static func title(for mode: MeterCalibrationMode) -> String {
        switch mode {
        case .off: return ExperimentalTexts.text("meterCalibration.off", "Off")
        case .ask: return ExperimentalTexts.text("meterCalibration.ask", "Ask me")
        case .automatic: return ExperimentalTexts.text("meterCalibration.automatic", "Automatic")
        }
    }

    static func reasonText(_ reason: Reason) -> String {
        switch reason {
        case .off: return ExperimentalTexts.text("meterCalibration.reason.off", "calibrating from the meter is off")
        case .future: return ExperimentalTexts.text("meterCalibration.reason.future", "the meter's clock is more than 10 minutes ahead of the phone")
        case .tooOld: return ExperimentalTexts.text("meterCalibration.reason.tooOld", "the reading is more than 12 hours old")
        case .valueOutOfRange: return ExperimentalTexts.text("meterCalibration.reason.valueOutOfRange", "the value is outside 40 to 400 mg/dL (2.2 to 22.2 mmol/L)")
        case .notNewerThanCalibration: return ExperimentalTexts.text("meterCalibration.reason.notNewer", "it is not newer than the last calibration")
        case .tooLateForLatestReading: return ExperimentalTexts.text("meterCalibration.reason.tooLate", "it was read more than 20 minutes after the measurement")
        case .noCalibration: return ExperimentalTexts.text("meterCalibration.reason.noCalibration", "the sensor has no calibration yet, and the first one is yours to enter")
        case .recentCalibration: return ExperimentalTexts.text("meterCalibration.reason.recent", "the last calibration is less than an hour old")
        case .missedWindow: return ExperimentalTexts.text("meterCalibration.reason.missedWindow", "no steady, quiet moment came within 15 minutes of the measurement")
        case .unsupported: return ExperimentalTexts.text("meterCalibration.reason.unsupported", "there is no active sensor here that a meter reading can calibrate")
        }
    }

    /// One sentence for the meter screen, `glucose` and `time` already formatted for the person.
    static func outcomeText(_ outcome: MeterCalibrationOutcome, glucose: String, time: String) -> String {
        switch outcome.result {
        case "calibrated":
            return String(format: ExperimentalTexts.text("meterCalibration.outcome.calibrated", "Calibrated to the meter reading %@ (measured %@)."), glucose, time)
        case "asked":
            return String(format: ExperimentalTexts.text("meterCalibration.outcome.asked", "Asked whether to calibrate to the meter reading %@ (measured %@)."), glucose, time)
        case "failed":
            return String(format: ExperimentalTexts.text("meterCalibration.outcome.failed", "Could not calibrate to the meter reading %@ (measured %@)."), glucose, time)
        default:
            let reason = Reason(rawValue: outcome.result).map(reasonText) ?? outcome.result
            return String(format: ExperimentalTexts.text("meterCalibration.outcome.skipped", "The meter reading %@ (measured %@) was not used: %@."), glucose, time, reason)
        }
    }

    static func promptMessage(for candidate: MeterCalibrationCandidate, isMgDl: Bool) -> String {
        String(format: ExperimentalTexts.text("meterCalibration.prompt", "From %@: %@, measured at %@. Check the value before you confirm."),
               candidate.meterName, candidate.mgDl.mgDlToMmolAndToString(mgDl: isMgDl),
               candidate.date.formatted(date: .omitted, time: .shortened))
    }
}

/// The meter-calibration setting, the reading waiting for a decision, and what happened to the last one (UserDefaults).
/// Nothing here is part of a backup: it describes this phone's meter.
enum MeterCalibrationStore {
    static let modeKey = "experimentalMeterCalibrationMode"
    static let pendingKey = "experimentalMeterCalibrationPending"
    static let handledKey = "experimentalMeterCalibrationHandled"
    static let outcomeKey = "experimentalMeterCalibrationOutcome"

    static func mode(defaults: UserDefaults = .standard) -> MeterCalibrationMode {
        MeterCalibrationMode(rawValue: defaults.integer(forKey: modeKey)) ?? .off
    }

    static func setMode(_ mode: MeterCalibrationMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: modeKey)
    }

    static func pending(defaults: UserDefaults = .standard) -> MeterCalibrationCandidate? {
        defaults.data(forKey: pendingKey).flatMap { try? JSONDecoder().decode(MeterCalibrationCandidate.self, from: $0) }
    }

    /// The newest measurement time already dealt with: a reading that is not newer is never offered again (a deleted BG check
    /// that a later read brings back, a meter that sends its records again).
    static func handledUntil(defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: handledKey) == nil ? nil : Date(timeIntervalSince1970: defaults.double(forKey: handledKey))
    }

    static func lastOutcome(defaults: UserDefaults = .standard) -> MeterCalibrationOutcome? {
        defaults.data(forKey: outcomeKey).flatMap { try? JSONDecoder().decode(MeterCalibrationOutcome.self, from: $0) }
    }

    /// Keeps the newest of the records a read has just brought as the candidate. xDrip+ looks only at the newest record of a read.
    /// - returns: true when a candidate is waiting for a decision
    @discardableResult
    static func offer(_ records: [GlucoseMeterRecord], meterName: String, defaults: UserDefaults = .standard) -> Bool {
        guard mode(defaults: defaults) != .off, let newest = records.max(by: { $0.date < $1.date }) else { return false }
        if let handled = handledUntil(defaults: defaults), newest.date <= handled { return false }
        if let current = pending(defaults: defaults), current.date >= newest.date { return true }
        let candidate = MeterCalibrationCandidate(date: newest.date, mgDl: newest.mgDl, meterName: meterName)
        guard let data = try? JSONEncoder().encode(candidate) else { return false }
        defaults.set(data, forKey: pendingKey)
        return true
    }

    /// The candidate is dealt with: it is not offered again, and `result` is what the meter screen says about it.
    static func conclude(_ candidate: MeterCalibrationCandidate, result: String, now: Date = Date(), defaults: UserDefaults = .standard) {
        let handled = max(handledUntil(defaults: defaults)?.timeIntervalSince1970 ?? 0, candidate.date.timeIntervalSince1970)
        defaults.set(handled, forKey: handledKey)
        if pending(defaults: defaults) == candidate { defaults.removeObject(forKey: pendingKey) }
        let outcome = MeterCalibrationOutcome(result: result, measured: candidate.date, mgDl: candidate.mgDl, recordedAt: now)
        if let data = try? JSONEncoder().encode(outcome) { defaults.set(data, forKey: outcomeKey) }
    }
}

// MARK: - Journal blood glucose checks as calibrations

extension Notification.Name {
    /// Posted when the sheet that may have saved a blood glucose check in the journal has closed.
    static let journalCalibrationCandidateAvailable = Notification.Name("journalCalibrationCandidateAvailable")
}

/// A blood glucose check typed or dictated into the journal, waiting for the app to offer a calibration with it.
struct JournalCalibrationCandidate: Codable, Equatable {
    let date: Date
    let mgDl: Double
}

/// The journal's counterpart of the meter calibration: a blood glucose check entered by hand opens the calibration prompt with
/// its value, and the person confirms. Glucy can also calibrate from journal entries by itself; this only offers. Off by default.
enum JournalCalibration {
    static let enabledKey = "experimentalJournalCalibrationOffer"
    static let pendingKey = "experimentalJournalCalibrationPending"
    /// A calibration is paired with the latest reading and stamped now, so an older check is not offered, as for the meter.
    static let maximumAge = MeterCalibration.askWindow
    /// A time this far ahead still counts as now.
    static let futureTolerance: TimeInterval = 5 * 60
    /// A calibration this recent with about the same value is this check, already entered as a calibration.
    static let duplicateWindow: TimeInterval = 30 * 60
    static let duplicateToleranceMgDl = 2.0

    struct Context: Equatable {
        var now: Date
        /// The newest real calibration of the active sensor.
        var lastCalibrationDate: Date?
        var lastCalibrationMgDl: Double?
    }

    static func shouldOffer(_ candidate: JournalCalibrationCandidate, in context: Context) -> Bool {
        let age = context.now.timeIntervalSince(candidate.date)
        guard age <= maximumAge, age >= -futureTolerance, MeterCalibration.valueRange.contains(candidate.mgDl) else { return false }
        guard let last = context.lastCalibrationDate else { return true }
        guard min(candidate.date, context.now) > last else { return false }
        if let lastMgDl = context.lastCalibrationMgDl, context.now.timeIntervalSince(last) <= duplicateWindow,
           abs(lastMgDl - candidate.mgDl) <= duplicateToleranceMgDl {
            return false
        }
        return true
    }

    /// Keeps a newly entered check until the app can offer it, unless a newer one waits. Does nothing while the offer is off.
    static func record(date: Date, mgDl: Double, defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: enabledKey), mgDl.isFinite else { return }
        if let current = pending(defaults: defaults), current.date > date { return }
        guard let data = try? JSONEncoder().encode(JournalCalibrationCandidate(date: date, mgDl: mgDl)) else { return }
        defaults.set(data, forKey: pendingKey)
    }

    static func pending(defaults: UserDefaults = .standard) -> JournalCalibrationCandidate? {
        defaults.data(forKey: pendingKey).flatMap { try? JSONDecoder().decode(JournalCalibrationCandidate.self, from: $0) }
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: pendingKey)
    }

    static func promptMessage(for candidate: JournalCalibrationCandidate, isMgDl: Bool) -> String {
        String(format: ExperimentalTexts.text("journalCalibration.prompt", "From the journal: %@, measured at %@. Check the value before you confirm."),
               candidate.mgDl.mgDlToMmolAndToString(mgDl: isMgDl),
               candidate.date.formatted(date: .omitted, time: .shortened))
    }
}

/// Finds, pairs and reads a Bluetooth glucose meter with its own CoreBluetooth central, separate
/// from xDrip's CGM connections (JugglucoNG `MeterScanner` + `GlucoseMeterGatt`).
@MainActor
final class GlucoseMeterLink: NSObject, ObservableObject {
    struct Found: Identifiable, Equatable {
        let id: UUID
        let name: String
        let kind: GlucoseMeterStore.Kind
    }

    enum State: Equatable {
        case idle
        case scanning
        case reading(String)
        case finished(imported: Int)
        case failed(String)
    }

    static let shared = GlucoseMeterLink()
    static let readTimeout: TimeInterval = 45

    @Published private(set) var found: [Found] = []
    @Published private(set) var state = State.idle

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var meter: GlucoseMeterStore.Meter?
    private var pendingAction: (() -> Void)?
    private var records: [GlucoseMeterRecord] = []
    private var verio = VerioMeterSession()
    private var verioWrite: CBCharacteristic?
    private var satellite: SatelliteMeterSession?
    private var satelliteWrite: CBCharacteristic?
    /// The meter said it has sent every record asked for (Record Access Control Point).
    private var gattCompleted = false
    private var timeoutGeneration = 0
    private var coreDataManager: CoreDataManager? { TherapyMetricsManager.shared.configuredCoreDataManager }

    private func withCentral(_ action: @escaping () -> Void) {
        if let central, central.state == .poweredOn {
            action()
        } else {
            pendingAction = action
            if central == nil { central = CBCentralManager(delegate: self, queue: nil) }
        }
    }

    func startScan() {
        found = []
        state = .scanning
        withCentral { [weak self] in
            self?.central?.scanForPeripherals(withServices: [GlucoseMeterGATT.service, VerioMeterSession.service, SatelliteMeterProtocol.service])
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard let self, self.state == .scanning else { return }
                self.central?.stopScan()
                self.state = .idle
            }
        }
    }

    func stopScan() {
        central?.stopScan()
        if state == .scanning { state = .idle }
    }

    /// Pairs `meter` (iOS asks for its PIN when the meter needs one) and reads it. A Satellite needs
    /// the code printed on it (`pin`).
    func pair(_ found: Found, pin: String? = nil) {
        GlucoseMeterStore.save(GlucoseMeterStore.Meter(identifier: found.id, name: found.name, kind: found.kind, pin: pin))
        sync()
    }

    /// On returning to the app: reads the paired meter once it has not been read for 30 minutes.
    func syncIfDue(now: Date = Date()) {
        guard let saved = GlucoseMeterStore.meter(), state != .scanning else { return }
        if case .reading = state { return }
        guard saved.lastSync.map({ now.timeIntervalSince($0) >= 30 * 60 }) ?? true else { return }
        sync()
    }

    func forget() {
        disconnect()
        GlucoseMeterStore.save(nil)
        state = .idle
    }

    /// Reads the paired meter's new records. The meter must be on (most switch their Bluetooth on
    /// for a while after a measurement).
    func sync() {
        guard let saved = GlucoseMeterStore.meter() else { return }
        central?.stopScan()
        meter = saved
        records = []
        gattCompleted = false
        verio = VerioMeterSession()
        state = .reading(saved.name)
        withCentral { [weak self] in
            guard let self, let central = self.central,
                  let peripheral = central.retrievePeripherals(withIdentifiers: [saved.identifier]).first else {
                self?.finish(error: ExperimentalTexts.text("meter.notFound", "The meter was not found. Switch it on and try again."))
                return
            }
            self.peripheral = peripheral
            peripheral.delegate = self
            central.connect(peripheral)
            self.timeoutGeneration += 1
            let generation = self.timeoutGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.readTimeout) { [weak self] in
                guard let self, self.timeoutGeneration == generation, case .reading = self.state else { return }
                // Keep what arrived before the meter went quiet.
                self.finish(error: self.records.isEmpty
                            ? ExperimentalTexts.text("meter.timeout", "The meter did not answer. Switch it on, keep it close and try again.")
                            : nil)
            }
        }
    }

    private func disconnect() {
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        verioWrite = nil
        satelliteWrite = nil
        satellite = nil
    }

    private func finish(error: String? = nil) {
        timeoutGeneration += 1
        disconnect()
        var imported = 0
        if var saved = meter, let coreDataManager {
            let fresh = GlucoseMeterImport.saveRecords(records, meterName: saved.name, coreDataManager: coreDataManager)
            imported = fresh.count
            // The newest new reading may calibrate the sensor (Settings > Experimental features > Treatments and devices > Glucose meters).
            if MeterCalibrationStore.offer(fresh, meterName: saved.name) {
                NotificationCenter.default.post(name: .meterCalibrationCandidateAvailable, object: nil)
            }
            switch saved.kind {
            case .gatt:
                saved.lastSequence = GlucoseMeterStore.nextCursor(previous: saved.lastSequence, read: Set(records.map(\.sequence)),
                                                                  completed: gattCompleted)
            case .verio:
                saved.lastSequence = GlucoseMeterStore.nextCursor(previous: saved.lastSequence, read: verio.walkedRecords,
                                                                  completed: verio.completedWalk)
            case .satellite:
                break
            }
            if error == nil || !records.isEmpty { saved.lastSync = Date() }
            GlucoseMeterStore.save(saved)
            meter = saved
        }
        records = []
        state = error.map { .failed($0) } ?? .finished(imported: imported)
    }

    private func handleSatellite(_ update: SatelliteMeterSession.Update) {
        switch update {
        case .send(let command):
            if let peripheral, let satelliteWrite {
                peripheral.writeValue(command, for: satelliteWrite,
                                      type: satelliteWrite.properties.contains(.write) ? .withResponse : .withoutResponse)
            }
        case .complete:
            records += satellite?.readings ?? []
            finish()
        case .failed(let message):
            records += satellite?.readings ?? []
            finish(error: message)
        }
    }

    private func writeNextVerioCommand() {
        guard let peripheral, let verioWrite, let command = verio.take() else {
            if verio.isDone { finish() }
            return
        }
        peripheral.writeValue(command, for: verioWrite, type: .withResponse)
    }
}

extension GlucoseMeterLink: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            guard central.state == .poweredOn, let action = pendingAction else {
                if central.state == .unauthorized || central.state == .poweredOff {
                    state = .failed(ExperimentalTexts.text("meter.bluetoothOff", "Bluetooth is off or not allowed for xDrip."))
                }
                return
            }
            pendingAction = nil
            action()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? ExperimentalTexts.text("meter.unnamed", "Glucose meter")
        let identifier = peripheral.identifier
        MainActor.assumeIsolated {
            let kind: GlucoseMeterStore.Kind = services.contains(VerioMeterSession.service) ? .verio
                : services.contains(SatelliteMeterProtocol.service) ? .satellite : .gatt
            guard !found.contains(where: { $0.id == identifier }) else { return }
            found.append(Found(id: identifier, name: name, kind: kind))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            peripheral.discoverServices([GlucoseMeterGATT.service, VerioMeterSession.service, SatelliteMeterProtocol.service])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            finish(error: error?.localizedDescription ?? ExperimentalTexts.text("meter.timeout", "The meter did not answer. Switch it on, keep it close and try again."))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard case .reading = state else { return }
            // Many meters hang up once they have sent everything.
            finish(error: records.isEmpty && error != nil ? error?.localizedDescription : nil)
        }
    }
}

extension GlucoseMeterLink: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            for service in peripheral.services ?? []
            where [GlucoseMeterGATT.service, VerioMeterSession.service, SatelliteMeterProtocol.service].contains(service.uuid) {
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            let characteristics = service.characteristics ?? []
            if service.uuid == SatelliteMeterProtocol.service {
                satelliteWrite = characteristics.first { $0.uuid == SatelliteMeterProtocol.rx }
                if let notify = characteristics.first(where: { $0.uuid == SatelliteMeterProtocol.tx }) {
                    peripheral.setNotifyValue(true, for: notify)
                }
            } else if service.uuid == VerioMeterSession.service {
                verioWrite = characteristics.first { $0.uuid == VerioMeterSession.write }
                if let notify = characteristics.first(where: { $0.uuid == VerioMeterSession.notify }) {
                    peripheral.setNotifyValue(true, for: notify)
                }
            } else {
                // Measurements first, then the access point whose indication starts the request.
                for uuid in [GlucoseMeterGATT.measurement, GlucoseMeterGATT.context, GlucoseMeterGATT.recordAccess] {
                    if let characteristic = characteristics.first(where: { $0.uuid == uuid }) {
                        peripheral.setNotifyValue(true, for: characteristic)
                    }
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            if let error {
                finish(error: error.localizedDescription)
                return
            }
            switch characteristic.uuid {
            case GlucoseMeterGATT.recordAccess:
                let next = (meter?.lastSequence).map { $0 + 1 }
                peripheral.writeValue(GlucoseMeterGATT.reportRecords(from: next), for: characteristic, type: .withResponse)
            case VerioMeterSession.notify:
                verio.begin()
                writeNextVerioCommand()
            case SatelliteMeterProtocol.tx:
                guard let pin = SatelliteMeterProtocol.resolvePin(meter?.pin) else {
                    finish(error: ExperimentalTexts.text("meter.pinRejected", "The meter refused the code."))
                    return
                }
                var session = SatelliteMeterSession(pin: pin)
                let update = session.notificationsEnabled()
                satellite = session
                handleSatellite(update)
            default:
                break
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            if let error {
                finish(error: error.localizedDescription)
                return
            }
            if characteristic.uuid == VerioMeterSession.write { writeNextVerioCommand() }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let value = characteristic.value ?? Data()
        let uuid = characteristic.uuid
        MainActor.assumeIsolated {
            switch uuid {
            case GlucoseMeterGATT.measurement:
                if let record = GlucoseMeterGATT.parseMeasurement(value) { records.append(record) }
            case GlucoseMeterGATT.recordAccess:
                switch GlucoseMeterGATT.recordAccessResult(value) {
                case .success, .noRecords:
                    gattCompleted = true
                    finish()
                case .failed(let code): finish(error: String(format: ExperimentalTexts.text("meter.refused", "The meter refused the request (code %ld)."), code))
                case nil: break
                }
            case SatelliteMeterProtocol.tx:
                guard var session = satellite else { return }
                let update = session.onNotification(value)
                satellite = session
                handleSatellite(update)
            case VerioMeterSession.notify:
                verio.onNotification(value, alreadyHave: meter?.lastSequence ?? 0)
                records += verio.takeReadings()
                writeNextVerioCommand()
            default:
                break
            }
        }
    }
}

// MARK: - Trend engine (JugglucoNG logic/TrendEngine.kt, CausalGlucoseFilter.kt, TrendWindows.kt)

extension UserDefaults {
    /// JugglucoNG's trend engine for the slope and arrow of the readings of the sensor this phone reads. Off by default.
    /// It changes only `calculatedValueSlope` and `hideSlope`, never a glucose value.
    var experimentalTrendEngine: Bool {
        get { bool(forKey: "experimentalTrendEngine") }
        set { set(newValue, forKey: "experimentalTrendEngine") }
    }

    /// Feed the trend engine the readings as `CausalGlucoseFilter` estimates them. Only the trend is
    /// computed from the filtered series; the stored and uploaded values stay the measured ones. Off by default.
    var experimentalTrendEngineCausalFilter: Bool {
        get { bool(forKey: "experimentalTrendEngineCausalFilter") }
        set { set(newValue, forKey: "experimentalTrendEngineCausalFilter") }
    }
}

/// JugglucoNG `TrendEngine`: the velocity of glucose from a weighted sliding window, for sensors that
/// report every minute as well as every five.
///
/// The window is scaled to the sensor's measured reading interval (about 12 minutes at one reading a
/// minute, 20 at five, at most 25), the least-squares fit weights recent readings by `exp(-age / 5
/// intervals)` so a turn off a plateau is not averaged against the plateau it just left, and a jump of
/// more than 20 mg/dL per minute between neighbours (a calibration step) ends the window. Velocity is
/// mg/dL per minute.
///
/// Differences from the Kotlin original, which also measures the noise of a quadratic fit for its
/// signal-quality chip: that part is not ported (xDrip has its own sensor noise), and the acceleration
/// is the same constant 0 as there.
enum TrendEngine {
    /// JugglucoNG `TrendEngine.TrendState`.
    enum TrendState: Equatable, Sendable {
        case doubleUp, singleUp, fortyFiveUp, flat, fortyFiveDown, singleDown, doubleDown, unknown
    }

    /// One reading as the engine sees it: a time and a value in mg/dL.
    struct Point: Equatable, Sendable {
        let date: Date
        let mgDl: Double

        /// Milliseconds since 1970: JugglucoNG keeps its timestamps as `Long` milliseconds.
        var millis: Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
    }

    /// JugglucoNG `TrendEngine.TrendResult` without the noise fields.
    struct TrendResult: Equatable, Sendable {
        let state: TrendState
        /// mg/dL per minute, a `Float` as in the original so the arrow boundaries compare the same way.
        let velocity: Float
        let acceleration: Float
        /// 0 when there were fewer than two usable readings (no trend), otherwise 1.
        let confidence: Float

        static let noTrend = TrendResult(state: .flat, velocity: 0, acceleration: 0, confidence: 0)
    }

    /// Cadence the 20 minute window was chosen for: one reading per five minutes.
    static let referenceCadenceMinutes = 5.0
    static let referenceWindowMinutes = 20.0
    /// Never so short it rides jitter, never so long it outlives the trend.
    static let minimumWindowMinutes = 8.0
    static let maximumWindowMinutes = 25.0
    /// Recency half-weighting of the regression, as a multiple of the reading interval.
    static let decayCadenceMultiple = 5.0
    static let maximumWindowPoints = 30
    /// A jump faster than this between two neighbouring readings is not glucose.
    static let artifactRateMgDlPerMinute: Float = 20
    /// JugglucoNG `GlucoseValuePlausibility`: values above this are driver diagnostics, not glucose.
    static let maximumPlausibleMgDl = 600.0
    /// JugglucoNG `TrendWindows.DEFAULT_WINDOW_MS`: the context a row of a list measures its arrow over.
    static let defaultWindowMs: Int64 = 35 * 60_000
    /// JugglucoNG `DisplayTrendSource.TREND_WINDOW_MS`: the history the live arrow is supplied with,
    /// at least the longest window the engine can choose.
    static let supplyWindowMs: Int64 = 25 * 60_000

    /// Which arrow a rate in mg/dL per minute is (JugglucoNG `TrendEngine.stateFor`).
    static func state(forVelocity velocity: Float) -> TrendState {
        if velocity > 2.0 { return .doubleUp }
        if velocity > 1.0 { return .singleUp }
        if velocity > 0.5 { return .fortyFiveUp }
        if velocity > -0.5 { return .flat }
        if velocity > -1.0 { return .fortyFiveDown }
        if velocity > -2.0 { return .singleDown }
        return .doubleDown
    }

    /// The sensor's actual reading interval in minutes: the median of the first twelve forward gaps
    /// (so one disconnect does not stretch it), or five minutes with none. `newestFirst`.
    static func cadenceMinutes(newestFirst: [Point]) -> Double {
        var gaps = [Double]()
        if newestFirst.count >= 2 {
            for index in 0..<(newestFirst.count - 1) {
                let gap = Double(newestFirst[index].millis - newestFirst[index + 1].millis) / 60_000.0
                // Only forward gaps; duplicate timestamps say nothing about cadence.
                if gap > 0 { gaps.append(gap) }
                if gaps.count >= 12 { break }
            }
        }
        if gaps.isEmpty { return referenceCadenceMinutes }
        gaps.sort()
        return gaps[gaps.count / 2]
    }

    /// How far back the slope regresses: `20 min * cbrt(cadence / 5 min)` kept within 8...25 minutes, which
    /// holds the standard error of the slope constant across sensors. `newestFirst`.
    static func trendWindowMillis(newestFirst: [Point]) -> Int64 {
        let scaled = referenceWindowMinutes * cbrt(cadenceMinutes(newestFirst: newestFirst) / referenceCadenceMinutes)
        let windowMinutes = min(max(scaled, minimumWindowMinutes), maximumWindowMinutes)
        return Int64(windowMinutes * 60_000.0)
    }

    /// Recency-weighted least-squares slope in mg/dL per minute over the first `usableCount` readings of
    /// `newestFirst` (all of them when nil); nil with fewer than two or a degenerate fit.
    static func recencyWeightedSlope(newestFirst: [Point], usableCount: Int? = nil) -> Float? {
        let usable = min(max(usableCount ?? newestFirst.count, 0), newestFirst.count)
        guard usable >= 2, let newest = newestFirst.first else { return nil }
        let tauMinutes = decayCadenceMultiple * cadenceMinutes(newestFirst: newestFirst)
        guard tauMinutes.isFinite, tauMinutes > 0 else { return nil }
        let newestMillis = newest.millis
        var sw = 0.0, sx = 0.0, sy = 0.0, sxy = 0.0, sxx = 0.0
        for index in 0..<usable {
            let point = newestFirst[index]
            let x = Double(point.millis - newestMillis) / 60_000.0
            let y = point.mgDl
            guard y.isFinite else { return nil }
            // x <= 0 going back, so the weight decays from 1 at the newest reading.
            let weight = exp(x / tauMinutes)
            sw += weight
            sx += weight * x
            sy += weight * y
            sxy += weight * x * y
            sxx += weight * x * x
        }
        let denominator = sw * sxx - sx * sx
        guard denominator > 1e-6 else { return nil }
        let slope = Float((sw * sxy - sx * sy) / denominator)
        return slope.isFinite ? slope : nil
    }

    /// The trend at the newest reading of `history` (any order). A reading that is not a value
    /// (zero, above 600 mg/dL) is dropped before anything is measured; fewer than two left means no trend.
    static func calculateTrend(history: [Point]) -> TrendResult {
        guard history.count >= 2 else { return .noTrend }
        // Newest first.
        let ordered = history[0].millis < history[history.count - 1].millis ? Array(history.reversed()) : history
        let newestFirst = ordered.filter { $0.mgDl.isFinite && $0.mgDl > 0 && $0.mgDl <= maximumPlausibleMgDl }
        guard newestFirst.count >= 2 else { return .noTrend }

        let windowMillis = trendWindowMillis(newestFirst: newestFirst)
        let newestMillis = newestFirst[0].millis
        var validPoints = [Point]()
        for point in newestFirst {
            guard newestMillis - point.millis <= windowMillis else { break }
            validPoints.append(point)
            if validPoints.count >= maximumWindowPoints { break }
        }
        guard validPoints.count >= 2 else { return .noTrend }

        // A non-physiological jump between adjacent points ends the window: only the segment newer
        // than the artifact describes the current trend.
        var usable = validPoints.count
        for index in 0..<(validPoints.count - 1) {
            let newer = validPoints[index]
            let older = validPoints[index + 1]
            let minutes = Float(newer.millis - older.millis) / 60_000
            if minutes > 0 && abs((Float(newer.mgDl) - Float(older.mgDl)) / minutes) > artifactRateMgDlPerMinute {
                usable = index + 1
                break
            }
        }

        let velocity = recencyWeightedSlope(newestFirst: validPoints, usableCount: usable) ?? 0
        return TrendResult(state: state(forVelocity: velocity), velocity: velocity, acceleration: 0, confidence: 1)
    }

    /// JugglucoNG `TrendWindows.velocities`, keeping the whole result: the trend measured at each of
    /// `rows` over the `windowMs` of `historyAscending` that end at it, keyed by the row's milliseconds.
    /// A row with fewer than two readings behind it gets `TrendResult.noTrend`. One pass over rows and history.
    static func trends(historyAscending: [Point], rows: [Point], windowMs: Int64 = TrendEngine.defaultWindowMs) -> [Int64: TrendResult] {
        guard !rows.isEmpty, !historyAscending.isEmpty else { return [:] }
        let ordered = rows.sorted { $0.millis < $1.millis }
        var result = [Int64: TrendResult](minimumCapacity: ordered.count)
        var start = 0
        var end = 0
        for row in ordered {
            let rowMillis = row.millis
            let from = rowMillis - windowMs
            while start < historyAscending.count && historyAscending[start].millis < from { start += 1 }
            if end < start { end = start }
            while end < historyAscending.count && historyAscending[end].millis <= rowMillis { end += 1 }
            if end - start >= 2 {
                let trend = calculateTrend(history: Array(historyAscending[start..<end]))
                result[rowMillis] = trend.velocity.isFinite ? trend : TrendResult.noTrend
            } else {
                result[rowMillis] = TrendResult.noTrend
            }
        }
        return result
    }
}

/// JugglucoNG `CausalGlucoseFilter`: a causal level-and-trend Kalman filter for the newest reading.
///
/// An averaging window centred on a reading has no future at the live edge, so the newest value is the
/// noisiest one. This filter only looks back: the estimate for a sample comes from the samples of the
/// hour before it and nothing else, so a live estimate, a backfill and a redraw of the same minute agree.
/// State is `[G, dG/dt]` in mg/dL and mg/dL/min; `G' = G + dG/dt * dt`, `dG/dt' = dG/dt * exp(-dt / 30 min)`,
/// process noise scaled by `dt / 5 min` (AAPS UnscentedKalmanFilterPlugin, which for this linear model
/// is the ordinary filter). R is fixed on purpose: one learned over history would make the result depend
/// on what was processed before. A surprising sample is not dropped: its innovation is scored against
/// chi-squared and R is inflated onto the threshold, so a lone spike is mostly ignored and a sustained
/// move is followed.
enum CausalGlucoseFilter {
    /// How far back one estimate looks. Older readings never influence it.
    static let defaultWindowMs: Int64 = 60 * 60_000
    /// JugglucoNG `GlucoseChartGap.THRESHOLD_MS`: 15 minutes of history interval, a minute of write
    /// drift and a minute of margin. A larger spacing restarts the filter.
    static let defaultGapMs: Int64 = 17 * 60_000

    private static let millisPerMinute = 60_000.0
    /// The process noise is specified per five minutes and scaled by `dt` over this.
    private static let qReferenceMinutes = 5.0
    private static let minimumGlucoseVariance = 0.1
    private static let minimumRateVariance = 0.001

    struct Params: Equatable, Sendable {
        /// Glucose process noise, mg/dL^2 per five minutes.
        var qGlucose = 1.0
        /// Rate process noise, (mg/dL/min)^2 per five minutes.
        var qRate = 0.35
        /// Measurement noise, mg/dL^2.
        var r = 25.0
        /// Upper bound for R inflated by an outlier, mg/dL^2.
        var rEffMax = 400.0
        /// 99.99 % for one degree of freedom.
        var chiSquaredThreshold = 15.13
        var rateDecayMinutes = 30.0
        /// Physiological bound on the rate state, mg/dL/min.
        var maxRate = 4.0
        /// Rate variance the filter starts from, so the first moves teach it the slope fast.
        var initialRateVariance = 4.0
    }

    static let defaultParams = Params()

    struct Estimate: Equatable, Sendable {
        let mgDl: Double
        let rateMgDlPerMin: Double
    }

    /// Estimate at sample `at`, from the samples in `(t[at] - windowMs, t[at]]` only. `timesMs` ascending.
    /// A sample whose value is not finite or not positive is skipped, a spacing above `gapMs` restarts the
    /// filter at the first sample after it (a hole is not bridged by prediction) and a repeated timestamp
    /// keeps the first sample. nil when sample `at` is itself invalid.
    static func estimateAt(timesMs: [Int64], mgDl: [Double], at: Int, params: Params = CausalGlucoseFilter.defaultParams,
                           windowMs: Int64 = CausalGlucoseFilter.defaultWindowMs, gapMs: Int64 = CausalGlucoseFilter.defaultGapMs) -> Estimate? {
        guard timesMs.indices.contains(at), mgDl.indices.contains(at), isValid(mgDl[at]) else { return nil }
        let end = timesMs[at]
        var start = at
        while start > 0 && timesMs[start - 1] > end - windowMs { start -= 1 }

        var g = 0.0
        var rate = 0.0
        var p00 = 0.0
        var p01 = 0.0
        var p11 = 0.0
        var lastTime: Int64?

        for index in start...at {
            let z = mgDl[index]
            if !isValid(z) { continue }
            let t = timesMs[index]
            guard let previous = lastTime, t - previous <= gapMs else {
                g = z
                rate = 0
                p00 = params.r
                p01 = 0
                p11 = params.initialRateVariance
                lastTime = t
                continue
            }
            if t <= previous { continue }
            let dt = Double(t - previous) / millisPerMinute
            lastTime = t

            // Predict with F = [[1, dt], [0, d]].
            let d = exp(-dt / params.rateDecayMinutes)
            let gPred = g + rate * dt
            let ratePred = rate * d
            let qScale = dt / qReferenceMinutes
            let a00 = p00 + 2.0 * dt * p01 + dt * dt * p11 + params.qGlucose * qScale
            let a01 = d * (p01 + dt * p11)
            let a11 = d * d * p11 + params.qRate * qScale

            // Update with H = [1, 0]; an outlier gets R inflated onto the chi-squared threshold.
            let innovation = z - gPred
            var s = a00 + params.r
            if innovation * innovation / s > params.chiSquaredThreshold {
                let inflatedR = min(max(innovation * innovation / params.chiSquaredThreshold - a00, params.r), params.rEffMax)
                s = a00 + inflatedR
            }
            let k0 = a00 / s
            let k1 = a01 / s
            g = gPred + k0 * innovation
            rate = min(max(ratePred + k1 * innovation, -params.maxRate), params.maxRate)
            p00 = max(a00 - k0 * k0 * s, minimumGlucoseVariance)
            p01 = a01 - k0 * k1 * s
            p11 = max(a11 - k1 * k1 * s, minimumRateVariance)
        }
        return Estimate(mgDl: g, rateMgDlPerMin: rate)
    }

    /// `estimateAt` for every point of an ascending series, rounded to `Float` as in the original. An invalid
    /// point keeps its original value.
    /// `sameSource(a, b)` for neighbouring indices ends one filtered stretch and starts a new one: state
    /// is not carried across a change of sensor.
    static func filterLane(timesMs: [Int64], mgDl: [Double], params: Params = CausalGlucoseFilter.defaultParams,
                           sameSource: (Int, Int) -> Bool = { _, _ in true }) -> [Double] {
        let size = min(timesMs.count, mgDl.count)
        var filtered = [Double](repeating: 0, count: size)
        var start = 0
        while start < size {
            var end = start
            while end + 1 < size && sameSource(end, end + 1) { end += 1 }
            let times = Array(timesMs[start...end])
            let segment = Array(mgDl[start...end])
            for offset in times.indices {
                if let estimate = estimateAt(timesMs: times, mgDl: segment, at: offset, params: params) {
                    // The original returns a Float lane; keep its precision so what the trend reads is the same.
                    filtered[start + offset] = Double(Float(estimate.mgDl))
                } else {
                    filtered[start + offset] = mgDl[start + offset]
                }
            }
            start = end + 1
        }
        return filtered
    }

    private static func isValid(_ value: Double) -> Bool {
        value.isFinite && value > 0
    }
}

/// How the fork applies `TrendEngine` (fork code, not in JugglucoNG): the slope and arrow of the readings of
/// a sensor this phone reads. Fast Drop and Fast Rise, the delta, every glucose value and every upload of a value are
/// untouched, and the arrow keeps xDrip's own thresholds (stored slope in mg/dL per millisecond).
enum ExperimentalTrendEngine {
    /// Any sensor this phone reads itself, as JugglucoNG applies the engine to every sensor; a follower's
    /// readings keep their source's trend.
    static func appliesTo(isMaster: Bool, cgmTransmitterType: CGMTransmitterType?) -> Bool {
        isMaster && cgmTransmitterType != nil
    }

    static func isActive(defaults: UserDefaults = .standard) -> Bool {
        defaults.experimentalTrendEngine
            && appliesTo(isMaster: defaults.isMaster, cgmTransmitterType: defaults.cgmTransmitterType)
    }

    /// The engine's velocity in mg/dL per minute at each reading of an ascending series, nil where it has
    /// no trend (fewer than two readings in its window). With `causalFilter` the series is first replaced by
    /// `CausalGlucoseFilter` estimates, as in JugglucoNG when the causal method is on; that series feeds
    /// only the regression, nothing is returned or stored as a glucose value.
    static func velocities(readings: [(date: Date, mgDl: Double)], causalFilter: Bool) -> [Float?] {
        guard !readings.isEmpty else { return [] }
        var points = readings.map { TrendEngine.Point(date: $0.date, mgDl: $0.mgDl) }
        if causalFilter {
            let lane = CausalGlucoseFilter.filterLane(timesMs: points.map { $0.millis }, mgDl: points.map { $0.mgDl })
            points = zip(points, lane).map { TrendEngine.Point(date: $0.date, mgDl: $1) }
        }
        let trends = TrendEngine.trends(historyAscending: points, rows: points, windowMs: TrendEngine.supplyWindowMs)
        return points.map { point -> Float? in
            guard let trend = trends[point.millis], trend.confidence > 0 else { return nil }
            return trend.velocity
        }
    }

    /// Writes the engine's trend into `calculatedValueSlope` and `hideSlope` of every visible reading of
    /// `bgReadings` (ascending) that has one. Readings the five-minute cadence hides keep their own
    /// slope, but still count as engine input: they are measurements the engine can use. A reading with no
    /// engine trend keeps the slope xDrip calculated for it. The glucose values are only read.
    static func apply(to bgReadings: [BgReading], causalFilter: Bool) {
        let perReading = Self.velocities(
            readings: bgReadings.map { (date: $0.timeStamp, mgDl: $0.finalValue) },
            causalFilter: causalFilter
        )
        for (index, bgReading) in bgReadings.enumerated() where !bgReading.isSuppressedByFiveMinuteCadence {
            guard index < perReading.count, let velocity = perReading[index] else { continue }
            bgReading.calculatedValueSlope = Double(velocity) / 60_000
            bgReading.hideSlope = false
        }
    }
}

// MARK: - Glucose colours in the app

extension Notification.Name {
    /// The glucose colours changed in Settings.
    static let glucoseColoursDidChange = Notification.Name("experimentalGlucoseColoursDidChange")
}

extension GlucoseRangePalette {
    /// The colour of a reading in mg/dL against the app's limits, compared in the user's unit as
    /// `bgRangeDescription` does, or the given one where the palette leaves the band alone.
    func color(mgDl: Double, standard: Color, defaults: UserDefaults = .standard) -> Color {
        guard !isStandard else { return standard }
        return color(GlucoseRangeBand.of(mgDl: mgDl, defaults: defaults), standard: standard)
    }

    /// The colour of a value against the user's limits.
    func rangeColor(mgDl: Double, defaults: UserDefaults = .standard) -> Color {
        color(GlucoseRangeBand.of(mgDl: mgDl, defaults: defaults))
    }
}

extension GlucoseRangeBand {
    /// The band of a value against the user's limits.
    static func of(mgDl: Double, defaults: UserDefaults = .standard) -> GlucoseRangeBand {
        of(value: mgDl.mgDlToMmol(mgDl: defaults.bloodGlucoseUnitIsMgDl),
           urgentLow: defaults.urgentLowMarkValueInUserChosenUnit, low: defaults.lowMarkValueInUserChosenUnit,
           high: defaults.highMarkValueInUserChosenUnit, urgentHigh: defaults.urgentHighMarkValueInUserChosenUnit)
    }
}

