//
//  ConstantsGlucoseChartSwiftUI.swift
//  xDripWidgetExtension
//
//  Created by Paul Plant on 31/12/23.
//  Copyright © 2023 Johan Degraeve. All rights reserved.
//

import SwiftUI

/// The theme's colours. On the iPhone they come from the shared asset catalog, where each has a light
/// variant; widgets, the Live Activity and notifications force the dark one. The watch is always dark and
/// keeps the system's own status colours, which differ a little from the iPhone's.
enum ThemeColor {
    /// White on the dark theme, dark grey on the light one: lines, labels and tints drawn over the background.
    static let ink = Color("themeInk")
    /// The background's own colour family: veils that fade something towards the background.
    static let shade = Color("themeShade")
    static let background = Color("themeBackground")
    static let card = Color("themeCard")
    static let secondCard = Color("themeSecondCard")
    static let forecast = Color("themeForecast")
    static let insulinOnBoard = Color("themeIOB")
    static let carbsOnBoard = Color("themeCOB")
#if os(watchOS)
    static let normal = Color.green
    static let warning = Color.yellow
    static let caution = Color.orange
    static let urgent = Color.red
#else
    static let normal = Color("themeNormal")
    static let warning = Color("themeWarning")
    static let caution = Color("themeCaution")
    static let urgent = Color("themeUrgent")
#endif
}

enum ConstantsGlucoseChartSwiftUI {
    
    // ------------------------------------------
    // ----- SwiftUI Glucose Chart --------------
    // ------------------------------------------
    // Display-only therapy styling and relative scale. This ratio is not used for calculations.
    static let therapyPlotMaximumIOB: Double = 15
    static let therapyPlotMaximumCOB: Double = 70
    static let therapyPlotReferenceHeightInMgDl: Double = 100
    static let minimumChartValueWithBasal: Double = -10
    static let minimumChartValueWithBasal24Hours: Double = 0

    /// Shared bottom space for basal data and visible therapy plots.
    static func minimumChartValueWithBottomSpace(hours: Double) -> Double {
        hours >= 24 ? minimumChartValueWithBasal24Hours : minimumChartValueWithBasal
    }

    static let therapyPlotFillOpacity: Double = 0.17
    static let therapyPlotLineOpacity: Double = 0.7
    // Make therapy less prominent when it shares the bottom area with visible basal.
    static let therapyPlotBottomBasalOpacityMultiplier: Double = 0.7
    // Scale both curves and their fills around zero, preserving the shared carbs-to-insulin ratio.
    static let therapyPlotHeightMultiplier: Double = 0.7
    static let therapyPlotCarbsPerInsulinUnit: Double = 7

    // Experimental features (Settings > Experimental).
    /// The forecast is drawn while the chart ends within this of the present.
    static let experimentalPredictionPresentTolerance: TimeInterval = 5 * 60
    /// Share of the visible span added to the right of the main chart for the forecast.
    static let experimentalPredictionFutureShare: Double = 0.25
    static let experimentalPredictionMinimumFutureSpan: TimeInterval = 30 * 60
    static let experimentalPredictionColor = ThemeColor.forecast.opacity(0.9)
    /// JugglucoNG `UncertaintyBands.FILL_ALPHA` / `EDGE_ALPHA`.
    static let experimentalUncertaintyFillColor = Color.primary.opacity(0.13)
    /// Likely range around the forecast: the forecast's colour, faint.
    static let experimentalPredictionRangeColor = ThemeColor.forecast.opacity(0.2)
    static let experimentalUncertaintyEdgeColor = Color.primary.opacity(0.26)
    static let experimentalGlucoseLineWidth: CGFloat = 2.5
    /// Widgets, Live Activity and the watch draw smaller charts.
    static let experimentalCompactGlucoseLineWidth: CGFloat = 2
    /// Smallest top of the insulin activity scale, so a small dose is not drawn full height.
    static let experimentalInsulinMinimumScaleUnitsPerHour: Double = 2
    static let experimentalInsulinScaleHeadroom: Double = 1.1
    static let experimentalInsulinFillOpacity: Double = 0.28
    static let experimentalInsulinLineOpacity: Double = 0.8
    /// Apple Health activity along the bottom of the main chart: steps as bars, heart rate as a line.
    /// The lane is this share of the insulin activity lane, so the two stay readable together.
    static let experimentalActivityLaneShare: Double = 0.6
    /// Smallest top of the steps scale (steps per minute), so a few steps are not drawn full height.
    static let experimentalActivityMinimumStepsPerMinute: Double = 60
    /// Heart rate drawn from the bottom of the lane (40 bpm) to its top (180 bpm).
    static let experimentalActivityHeartRateRange: ClosedRange<Double> = 40...180
    /// Heart-rate points further apart than this many buckets are not joined.
    static let experimentalActivityHeartRateGapBuckets: Double = 3
    static let experimentalActivityStepsColor = Color(red: 0.30, green: 0.72, blue: 0.45)
    static let experimentalActivityStepsFillOpacity: Double = 0.35
    static let experimentalActivityHeartRateColor = Color(red: 0.92, green: 0.30, blue: 0.35)
    static let experimentalActivityHeartRateOpacity: Double = 0.85
    /// Apple Health blood pressure: Glucy's teal, lightened for the dark chart.
    static let experimentalBloodPressureColor = Color(red: 0.36, green: 0.70, blue: 0.72)
    /// Height of its markers, as a share of the chart's range from the bottom: above the activity lane
    /// and normally below the glucose line.
    static let experimentalBloodPressureMarkerShare: Double = 0.14
    /// The cursor card names the measurements taken this close to the cursor.
    static let experimentalBloodPressureCursorWindow: TimeInterval = 5 * 60
    /// JugglucoNG's chart cursor: a thin vertical line and a ring on the reading it points at.
    static let cursorLineColor = ThemeColor.ink.opacity(0.55)
    static let cursorLineWidth: CGFloat = 1.5
    static let cursorRingDiameter: CGFloat = 13

    /// Workouts as bars near the top of the chart (Glucy's activity ribbon): their thickness, as a share of the
    /// chart's value range, and strength, without an intensity and for light, moderate and intense.
    static let workoutBarColor = Color(red: 0.7, green: 0.25, blue: 0.85)
    static let workoutBarHeightShares: [Double] = [0.012, 0.018, 0.028, 0.038]
    static let workoutBarOpacities: [Double] = [0.30, 0.44, 0.54, 0.64]
    /// How far below the top the middle of a bar is, as a share of the value range.
    static let workoutBarTopShare: Double = 0.07
    /// A bar at least this share of the visible time gets its duration written under it.
    static let workoutBarLabelShare: Double = 0.09

    /// Dashed lines where a sensor started or the infusion site changed, with an icon under the workout bars.
    static let eventLineColor = ThemeColor.warning.opacity(0.55)
    static let eventLineWidth: CGFloat = 1
    static let eventLineDash: [CGFloat] = [2, 3]
    static let eventIconColor = ThemeColor.warning
    static let eventIconSize: CGFloat = 11
    static let eventIconTopShare: Double = 0.17

    /// Glucy's values of the highest and lowest reading on the main chart, and the dashed lines to the readings.
    static let extremeLabelColor = ThemeColor.ink
    static let extremeLabelBackgroundColor = ThemeColor.shade.opacity(0.7)
    static let extremeLineColor = ThemeColor.ink.opacity(0.6)
    static let extremeLineWidth: CGFloat = 1
    static let extremeLineDash: [CGFloat] = [3, 3]

    // The phone's Home chart: the target range is a band, and the axis has the user's own limits only.
    static let homeTargetBandOpacity: Double = 0.12
    static let homeLimitLineOpacity: Double = 0.55
    static let homeGridLineColor = ThemeColor.ink.opacity(0.11)
    static let homeLimitLabelFontSize: CGFloat = 11.5
    static let homeLimitLabelWidth: CGFloat = 28
    /// The frame around the main chart's window on the overview.
    static let homeWindowColor = Color(red: 0.35, green: 0.56, blue: 0.84)
    static let homeWindowFillColor = ThemeColor.ink.opacity(0.07)

    static func xAxisDates(from startDate: Date, to endDate: Date, everyHours: Int) -> [Date] {
        // Keep labels anchored to real clock hours so a small scroll cannot switch between odd and
        // even hour labels.
        let hourInterval = max(everyHours, 1)
        let calendar = Calendar.current
        let startOfVisibleHourComponents = calendar.dateComponents([.year, .month, .day, .hour], from: startDate)

        guard var date = calendar.date(from: startOfVisibleHourComponents) else { return [] }

        if date < startDate, let nextHourDate = calendar.date(byAdding: .hour, value: 1, to: date) {
            date = nextHourDate
        }

        var dates = [Date]()

        while date <= endDate {
            let hour = calendar.component(.hour, from: date)

            if hourInterval == 1 || hour % hourInterval == 0 {
                dates.append(date)
            }

            guard let nextDate = calendar.date(byAdding: .hour, value: 1, to: date), nextDate > date else {
                break
            }

            date = nextDate
        }

        return dates
    }

    // shared chart defaults
    static let yAxisLineSize: Double = 0.8
    static let yAxisAbsoluteMinimumChartValueInMgDl: Double = 38
    static let yAxisDomainPaddingInMgDl: Double = 6
    static let yAxisBasalDomainPaddingInMgDl: Double = 0
    static let yAxisLabelOffsetX: CGFloat = 0
    static let yAxisLabelOffsetY: CGFloat = 0
    static let yAxisLabelWidth: CGFloat = 38
    static let yAxisLabelPrimaryColor = Color(.colorPrimary)
    static let yAxisLabelSecondaryColor = Color(.colorSecondary)
    static let yAxisContextGridLineColor = ThemeColor.ink.opacity(0.3)
    static let yAxisLowHighLineColor = ThemeColor.ink.opacity(0.7)
    static let yAxisUrgentLowHighLineColor = ThemeColor.ink.opacity(0.6)
    
    static let xAxisGridLineColor = ThemeColor.ink.opacity(0.4)
    static let xAxisLabelColor = Color(.colorSecondary)
    // separate midnight styling keeps day-boundary markers visible without changing normal gridlines
    static let xAxisMidnightGridLineColor = ThemeColor.ink.opacity(0.35)
    static let xAxisMidnightGridLineSize: Double = 1.25
    static let chartPlotBorderColor = ThemeColor.ink.opacity(0.5)
    static let chartPlotBorderLineWidth: Double = 1.0
    // x-axis labels use a fixed width, so the negative offset visually centers the hour over its gridline
    static let xAxisLabelOffsetX: CGFloat = -25
    static let xAxisLabelOffsetY: CGFloat = -2
    static let xAxisLabelWidth: CGFloat = 44
    static let xAxisIntervalBetweenValues: Int = 1
    static let xAxisLabelFirstClippingInMinutes: Double = 8 * 60
    static let xAxisLabelLastClippingInMinutes: Double = 12 * 60
    
    static let cornerRadius: CGFloat = 0
    static let backgroundColor = ThemeColor.background
    
    // Swift Charts `symbolSize` is area-based, so small changes here make a visible but controlled
    // difference to point diameter without changing every chart type's base size.
    static let glucosePointSymbolSizeMultiplier: Double = 1.2

    // AGP background styling
    // keep these values in the shared glucose chart constants so the same renderer can be used
    // for normal glucose points with or without an AGP background
    static let agpOuterBand = Color.cyan.opacity(0.32)
    static let agpInnerBand = Color.cyan.opacity(0.36)
    static let agpMedian = Color.cyan.opacity(0.85)
    static let agpMedianLineWidth: Double = 1.2

    // use recent history for the Watch app AGP background because it is a current-context chart
    static let agpDaysBackWatchApp: Int = 7

    // reduce the AGP background opacity on the Watch app so the glucose points stay dominant
    static let agpOpacityMultiplierWatchApp: Double = 0.8
    
    
    // ------------------------------------------
    // ----- Main Chart Context -----------------
    // ------------------------------------------
    // main chart y-axis context values
    //
    // The main Home chart always keeps fixed vertical context, even when visible glucose and
    // treatment values are clustered into a smaller range. Compact charts remain data-driven.
    static let yAxisLowContextGridLineInMgDl: Double = 40
    static let yAxisLowContextMinimumUrgentLowInMgDl: Double = 50
    static let yAxisMainChartContextTopPaddingInMgDl: Double = 8
    static let yAxisUpperContextGridLinesInMgDl = [150.0, 200.0, 250.0, 300.0, 350.0, 400.0]
    static let yAxisMainChartObjectiveLabelFontSize: CGFloat = 15
    static let yAxisMainChartSecondaryLabelFontSize: CGFloat = 14
    // the main y-axis keeps a fixed trailing lane for each unit. Values in mmol/L need room for
    // four-character labels such as "10.0", while mg/dL normally uses three digits
    static let yAxisMainChartLabelWidthInMgDl: CGFloat = 30
    static let yAxisMainChartLabelWidthInMmol: CGFloat = 38
    static let yAxisMainChartLabelOffsetX: CGFloat = 0
    static let yAxisMainChartObjectiveLabelColor = ThemeColor.ink
    static let yAxisMainChartDimmedLabelColor = Color.gray


    // ------------------------------------------
    // ----- Mini Chart -------------------------
    // ------------------------------------------
    static let miniChartViewWidth: CGFloat = 300
    static let miniChartViewHeight: CGFloat = 48
    static let miniChartHoursToShow: Double = 24
    static let miniChartGlucoseCircleDiameter: Double = 3
    static let miniChartBackgroundColor = ThemeColor.card
    static let miniChartYAxisLineSize: Double = 0.5
    static let miniChartXAxisMidnightLineColor = ThemeColor.ink.opacity(0.3)
    static let miniChartXAxisMidnightLineSize: Double = 1.25

    // optional overview window, used by the home mini-chart to provide
    // a Nightscout style overview context when scrolling the main chart
    //
    // If a chart state supplies overlay start/end dates, the renderer dims the plot area outside
    // that window and draws visible edge bars. Normal charts will never render this unless the
    // optional state values are present.
    static let overlayWindowShadeColor = ThemeColor.shade.opacity(0.4)
    static let overlayWindowTintColor = ThemeColor.ink.opacity(0.12)
    static let overlayWindowEdgeColor = Color.blue.opacity(0.6)
    static let overlayWindowEdgeLineWidth: CGFloat = 2.0
    static let overlayWindowCurrentTimeEdgeTolerance: TimeInterval = 5 * 60

    /// Converts the mini-chart's desired edge clearance from points into time.
    ///
    /// The same interval extends the rendered x-axis after `now` and keeps overview-driven dragging
    /// clear of the leading rounded corner. It does not extend the glucose-data range.
    ///
    /// For visible duration `D`, chart width `W` and desired point inset `m`, the `now` edge must
    /// satisfy `D / (D + padding) = (W - m) / W`. Solving gives
    /// `padding = D * m / (W - m)`.
    static func miniChartEdgeInsetTimeInterval(
        visibleTimeInterval: TimeInterval,
        chartWidth: CGFloat
    ) -> TimeInterval {
        let edgeInsetWidth = ConstantsHomeView.standardCornerRadius
        let widthBeforeInset = chartWidth - edgeInsetWidth

        guard visibleTimeInterval > 0, widthBeforeInset > 0 else { return 0 }

        return visibleTimeInterval * Double(edgeInsetWidth / widthBeforeInset)
    }

    // muted enough to stay behind glucose points, but visible enough during chart scrolling
    static let sensorNoiseWarningBandColor = ThemeColor.warning.opacity(0.22)
    static let sensorNoiseUrgentBandColor = ThemeColor.urgent.opacity(0.27)

    // ------------------------------------------
    // ----- Live Activities --------------------
    // ------------------------------------------
    // live activity (normal)
    static let viewWidthLiveActivityNormal: CGFloat = 180
    static let viewHeightLiveActivityNormal: CGFloat = 70
    static let hoursToShowLiveActivityNormal: Double = 5
    static let glucoseCircleDiameterLiveActivityNormal: Double = 36
    
    // live activity (large)
    static let viewWidthLiveActivityLarge: CGFloat = 340
    static let viewHeightLiveActivityLarge: CGFloat = 80
    static let hoursToShowLiveActivityLarge: Double = 8
    static let glucoseCircleDiameterLiveActivityLarge: Double = 24
    
    // dynamic island bottom (expanded)
    static let viewWidthDynamicIsland: CGFloat = 330
    static let viewHeightDynamicIsland: CGFloat = 70
    
    static let hoursToShowDynamicIsland: Double = 12
    static let glucoseCircleDiameterDynamicIsland: Double = 14
    
    
    // ------------------------------------------
    // ----- Watch app --------------------------
    // ------------------------------------------
    // watch chart
    static let viewWidthWatchApp: CGFloat = 190
    static let viewHeightWatchApp: CGFloat = 90
    static let viewHeightWatchAppWithAIDStatus: CGFloat = 60
    static let hoursToShowWatchApp: Double = 4
    static let glucoseCircleDiameterWatchApp: Double = 20
    
    // watch chart sizes for smaller watches
    static let viewWidthWatchAppSmall: CGFloat = 155
    static let viewHeightWatchAppSmall: CGFloat = 75
    static let viewWidthWatchAppSmallWithAIDStatus: CGFloat = 155
    static let viewHeightWatchAppSmallWithAIDStatus: CGFloat = 60
    
    
    // ------------------------------------------
    // ----- Watch Widgets/Complications --------
    // ------------------------------------------
    // watch complication .accessoryRectangular chart
    static let viewWidthWatchAccessoryRectangular: CGFloat = 180
    static let viewHeightWatchAccessoryRectangular: CGFloat = 55
    static let hoursToShowWatchAccessoryRectangular: Double = 5
    static let glucoseCircleDiameterWatchAccessoryRectangular: Double = 14
    static let backgroundColorWatchAccessoryRectangular: Color = .clear
    
    // watch complication sizes for smaller watches
    static let viewWidthWatchAccessoryRectangularSmall: CGFloat = 160
    static let viewHeightWatchAccessoryRectangularSmall: CGFloat = 45
    
    
    // ------------------------------------------
    // ----- iOS Widgets ------------------------
    // ------------------------------------------
    // widget systemSmall chart
    static let viewWidthWidgetSystemSmall: CGFloat = 120
    static let viewHeightWidgetSystemSmall: CGFloat = 80
    static let hoursToShowWidgetSystemSmall: Double = 3
    static let glucoseCircleDiameterWidgetSystemSmall: Double = 20
    
    // widget systemSmall StandBy chart
    static let viewWidthWidgetSystemSmallStandBy: CGFloat = 140
    static let viewHeightWidgetSystemSmallStandBy: CGFloat = 100
    static let hoursToShowWidgetSystemSmallStandBy: Double = 43
    static let glucoseCircleDiameterWidgetSystemSmallStandBy: Double = 20
    static let yAxisLineSizeSystemSmallStandBy: Double = 1.0
    static let yAxisLowHighLineColorSystemSmallStandBy = Color(white: 1.0)
    static let yAxisUrgentLowHighLineColorSystemSmallStandBy = Color(white: 0.8)
    
    // widget systemMedium chart
    static let viewWidthWidgetSystemMedium: CGFloat = 300
    static let viewHeightWidgetSystemMedium: CGFloat = 80
    static let hoursToShowWidgetSystemMedium: Double = 8
    static let glucoseCircleDiameterWidgetSystemMedium: Double = 14
    
    // widget systemLarge chart
    static let viewWidthWidgetSystemLarge: CGFloat = 300
    static let viewHeightWidgetSystemLarge: CGFloat = 250
    static let hoursToShowWidgetSystemLarge: Double = 4
    static let glucoseCircleDiameterWidgetSystemLarge: Double = 30
    
    // widget (lock screen) .accessoryRectangular chart
    static let viewWidthWidgetAccessoryRectangular: CGFloat = 130
    static let viewHeightWidgetAccessoryRectangular: CGFloat = 40
    static let hoursToShowWidgetAccessoryRectangular: Double = 4
    static let glucoseCircleDiameterWidgetAccessoryRectangular: Double = 14
    
    
    // ------------------------------------------
    // ----- Siri Intent Chart ------------------
    // ------------------------------------------
    static let viewWidthWidgetSiriGlucoseIntent: CGFloat = 320
    static let viewHeightWidgetSiriGlucoseIntent: CGFloat = 150
    static let hoursToShowWidgetSiriGlucoseIntent: Double = 4
    static let glucoseCircleDiameterSiriGlucoseIntent: Double = 20
    static let cornerRadiusSiriGlucoseIntent: Double = 0
    static let paddingSiriGlucoseIntent: Double = 10
    static let backgroundColorSiriGlucoseIntent: Color = .black
    

    // ------------------------------------------
    // ----- Notification Charts ----------------
    // ------------------------------------------
    // iOS notification chart - thumbnail image
    static let viewWidthNotificationThumbnailImage: CGFloat = 80
    static let viewHeightNotificationThumbnailImage: CGFloat = 80
    static let hoursToShowNotificationThumbnailImage: Double = 0.5
    static let glucoseCircleDiameterNotificationThumbnailImage: Double = 100
    static let filenameNotificationThumbnailImage: String = "notificationThumbnailImage"
    
    // iOS notification chart
    static let viewWidthNotificationExpanded: CGFloat = 373
    static let viewHeightNotificationExpanded: CGFloat = 170
    static let hoursToShowNotificationExpanded: Double = 3
    static let glucoseCircleDiameterNotificationExpanded: Double = 40
    
    // watch notification image
    static let viewWidthNotificationWatch: CGFloat = 160
    static let viewHeightNotificationWatch: CGFloat = 60
    static let hoursToShowNotificationWatch: Double = 3
    static let glucoseCircleDiameterNotificationWatch: Double = 20
    static let backgroundColorNotificationWatch: Color = Color(red: 0.1, green: 0.1, blue: 0.1, opacity: 1)
}

// MARK: - Glucose range colours

/// The five glucose bands, each with its own colour.
enum GlucoseRangeBand: String, CaseIterable, Identifiable {
    case urgentLow, low, inRange, high, urgentHigh

    var id: String { rawValue }

    /// The band of a value, with the limits in the same unit. A value on a limit belongs to the band beyond it, as in
    /// the app's colouring, and the urgent limits are checked first.
    static func of(value: Double, urgentLow: Double, low: Double, high: Double, urgentHigh: Double) -> GlucoseRangeBand {
        if value >= urgentHigh { return .urgentHigh }
        if value <= urgentLow { return .urgentLow }
        if value >= high { return .high }
        if value <= low { return .low }
        return .inRange
    }

    /// The band of one step of a gauge's gradient. Unlike a reading, a step on a high limit still counts below it, as
    /// the gauges have always drawn it.
    static func gaugeStep(value: Double, urgentLow: Double, low: Double, high: Double, urgentHigh: Double) -> GlucoseRangeBand {
        if value > urgentHigh { return .urgentHigh }
        if value <= urgentLow { return .urgentLow }
        if value > high { return .high }
        if value <= low { return .low }
        return .inRange
    }
}

/// The colours of the glucose bands: one of the ready-made palettes, with any band replaced by an own colour. Glucy's
/// `GlucoseRangeColors` (its dark variants, as this app is dark) plus a palette for colour-blind eyes.
struct GlucoseRangePalette: Equatable {

    enum Preset: String, CaseIterable, Identifiable {
        case standard, muted, vibrant, aurora, gdh, colorBlind

        var id: String { rawValue }

        /// RGB of the bands in order. Nil keeps the app's own red, yellow and green.
        var colors: [UInt32]? {
            switch self {
            case .standard: return nil
            case .muted: return [0xC7655C, 0xC97970, 0x4E8A55, 0xD0A23A, 0xC56F33]
            case .vibrant: return [0xEF5350, 0xE57373, 0x81C784, 0xFFCA28, 0xFFA726]
            case .aurora: return [0xF06292, 0xFF8A80, 0x4DB6AC, 0xFFD54F, 0xFF8A65]
            case .gdh: return [0xFF0000, 0xFFDC00, 0x00FF00, 0xFFDC00, 0xFF0000]
            // Okabe and Ito's colours, which stay apart without red-green vision.
            case .colorBlind: return [0xD55E00, 0xF0E442, 0x56B4E9, 0xF0E442, 0xD55E00]
            }
        }
    }

    var preset: Preset
    var custom: [GlucoseRangeBand: UInt32]

    init(preset: Preset = .standard, custom: [GlucoseRangeBand: UInt32] = [:]) {
        self.preset = preset
        self.custom = custom
    }

    /// Reads "vibrant;urgentLow=D55E00". Anything unknown is ignored.
    init(storageString: String?) {
        let parts = (storageString ?? "").split(separator: ";")
        self.init(preset: parts.first.flatMap { Preset(rawValue: String($0)) } ?? .standard)
        for part in parts.dropFirst() {
            let pair = part.split(separator: "=")
            guard pair.count == 2, let band = GlucoseRangeBand(rawValue: String(pair[0])),
                  pair[1].count == 6, let rgb = UInt32(pair[1], radix: 16) else { continue }
            custom[band] = rgb
        }
    }

    var storageString: String {
        let own = GlucoseRangeBand.allCases.compactMap { band in
            custom[band].map { "\(band.rawValue)=" + String(format: "%06X", $0) }
        }
        return ([preset.rawValue] + own).joined(separator: ";")
    }

    var isStandard: Bool { preset == .standard && custom.isEmpty }

    /// The RGB of a band, nil where the app's standard colour stays.
    func rgb(_ band: GlucoseRangeBand) -> UInt32? {
        if let own = custom[band] { return own }
        guard let colors = preset.colors, let index = GlucoseRangeBand.allCases.firstIndex(of: band) else { return nil }
        return colors[index]
    }

    /// The RGB of a picked colour. Components outside 0...1, which wide-gamut colours have, are clamped.
    static func packed(red: Double, green: Double, blue: Double) -> UInt32 {
        [red, green, blue].reduce(0) { $0 << 8 | UInt32((min(max($1, 0), 1) * 255).rounded()) }
    }

    /// Choosing a preset also drops the own colours.
    mutating func choose(_ preset: Preset) {
        self = GlucoseRangePalette(preset: preset)
    }

}

extension GlucoseRangePalette {
    static let storageKey = "experimentalGlucosePalette"

    /// The app group, where the widgets, Live Activity, notification and complication read the choice.
    static var appGroupDefaults: UserDefaults? {
        (Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String).flatMap { UserDefaults(suiteName: $0) }
    }

    /// The choice as this process sees it: the app and the watch app keep their own copy, the extensions read the
    /// app group.
    static func current() -> GlucoseRangePalette {
        let defaults = Bundle.main.bundlePath.hasSuffix(".appex") ? appGroupDefaults : .standard
        return GlucoseRangePalette(storageString: defaults?.string(forKey: storageKey))
    }

    /// Keeps the choice in the app's own defaults and in the app group. Returns whether anything changed.
    @discardableResult
    func save() -> Bool {
        var changed = false
        for defaults in [UserDefaults.standard, Self.appGroupDefaults].compactMap({ $0 })
        where defaults.string(forKey: Self.storageKey) != storageString {
            defaults.set(storageString, forKey: Self.storageKey)
            changed = true
        }
        return changed
    }
}

#if canImport(SwiftUI)
extension GlucoseRangePalette {
    /// The app's colour of a band: red for urgent, yellow for low and high, green in range.
    static func standardColor(_ band: GlucoseRangeBand) -> Color {
        switch band {
        case .urgentLow, .urgentHigh: return ThemeColor.urgent
        case .low, .high: return ThemeColor.warning
        case .inRange: return ThemeColor.normal
        }
    }

    /// The band's colour, or the given one where the palette leaves the band alone.
    func color(_ band: GlucoseRangeBand, standard: Color) -> Color {
        guard let rgb = rgb(band) else { return standard }
        return Color(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }

    func color(_ band: GlucoseRangeBand) -> Color {
        color(band, standard: Self.standardColor(band))
    }

    /// The colour of a reading against the limits, all in the same unit.
    func color(value: Double, urgentLow: Double, low: Double, high: Double, urgentHigh: Double) -> Color {
        color(GlucoseRangeBand.of(value: value, urgentLow: urgentLow, low: low, high: high, urgentHigh: urgentHigh))
    }

    /// The colour of one step of a gauge's gradient, see `GlucoseRangeBand.gaugeStep`.
    func gaugeColor(step: Double, urgentLow: Double, low: Double, high: Double, urgentHigh: Double) -> Color {
        color(GlucoseRangeBand.gaugeStep(value: step, urgentLow: urgentLow, low: low, high: high, urgentHigh: urgentHigh))
    }
}
#endif

/// Glucy's size of the glucose dots: a factor of the diameter from half to double.
enum GlucoseDotScale {
    static let range: ClosedRange<Double> = 0.5...2
    static let step = 0.1

    static func clamped(_ value: Double?) -> Double {
        guard let value, value.isFinite else { return 1 }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}
