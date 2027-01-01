//
//  GlucoseChartView.swift
//  xdrip
//
//  Created by Paul Plant on 13/01/2024.
//  Copyright © 2023 Johan Degraeve. All rights reserved.
//

import Charts
import SwiftUI
import Foundation

/// Owns delayed chart presentation changes without capturing a SwiftUI view or its previous state.
/// The queued closure holds this owner weakly, so replacing or releasing it cannot recursively
/// destroy a chain of old views and work items. Access is confined to the main queue.
final class ChartDelayedState<Value>: ObservableObject {
    @Published var value: Value
    private var pending: DispatchWorkItem?
    private var revision = UUID()

    init(_ value: Value) { self.value = value }

    func cancel() {
        // Invalidate callbacks even if cancellation races with a work item already dequeued.
        revision = UUID()
        pending?.cancel()
        pending = nil
    }

    func schedule(_ value: Value, after delay: TimeInterval, animation: Animation? = nil) {
        cancel()
        let revision = self.revision
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.revision == revision else { return }
            // Release ownership before publishing, which can synchronously trigger another update.
            self.pending = nil
            withAnimation(animation) { self.value = value }
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    deinit { pending?.cancel() }
}

/// Retains the largest upper domain encountered by an interactive chart until an explicit reset.
///
/// Keeping this as presentation state avoids coupling y-axis interaction behaviour to chart data
/// loading. Compact charts never opt into it and therefore remain fully adaptive.
struct GlucoseChartYAxisRetentionState {

    private(set) var retainedMaximumInMgDl: Double?

    mutating func retain(maximumInMgDl: Double) {
        retainedMaximumInMgDl = max(retainedMaximumInMgDl ?? maximumInMgDl, maximumInMgDl)
    }

    mutating func reset(to maximumInMgDl: Double) {
        retainedMaximumInMgDl = maximumInMgDl
    }

    func effectiveMaximum(for maximumInMgDl: Double) -> Double {
        max(retainedMaximumInMgDl ?? maximumInMgDl, maximumInMgDl)
    }
}

/// Reflect cached basal heights without changing treatment data or glucose-axis retention.
/// Trio uses the same top-minus-height mapping in its Home ChartElements/BasalChart.swift.
struct GlucoseChartBasalLayout {
    let cachedBaseline: Double
    let rendersDownwards: Bool
    let topSpace: Double
    private(set) var baseline: Double

    init(cachedBaseline: Double, values: [Double], rendersDownwards: Bool, contentTop: Double, chartTop: Double) {
        self.cachedBaseline = cachedBaseline
        self.rendersDownwards = rendersDownwards && !values.isEmpty
        let largestHeight = values.filter { $0.isFinite }.map { max(0, $0 - cachedBaseline) }.max() ?? 0
        // Reuse headroom from axis context and retention before extending the domain.
        // The depth of the marks stays unchanged, even when no extra space is needed.
        topSpace = self.rendersDownwards ? max(0, contentTop + largestHeight - chartTop) : 0
        baseline = self.rendersDownwards ? chartTop + topSpace : cachedBaseline
    }

    func anchored(to chartTop: Double) -> Self {
        var layout = self
        if rendersDownwards { layout.baseline = chartTop }
        return layout
    }

    func value(_ cachedValue: Double) -> Double {
        rendersDownwards ? baseline - max(0, cachedValue - cachedBaseline) : cachedValue
    }
}

/// Swift Charts implementation for rendering glucose readings and related chart annotations.
///
/// Lightweight callers can pass BG values and dates directly. Full-chart callers pass `chartState`,
/// which carries the visible range, glucose readings, calibrations, treatments and basal points.
///
/// The view does not load or mutate chart data. `GlucoseChartState` is the boundary between the
/// cached state manager and this renderer.
struct GlucoseChartView: View {
    // This renderer is shared with extensions that do not include the app's UserDefaults helpers.
    @AppStorage("smallBolusTreatmentThreshold") private var smallBolusTreatmentThreshold = 1.0
    @AppStorage("smallCarbTreatmentThreshold") private var smallCarbTreatmentThreshold = 5.0
    @AppStorage("useSmallDoseTreatmentScale") private var useSmallDoseTreatmentScale = false

    private var therapySeries = TherapyChartSeries()
    private var renderBasalDownwards = false
    private var experimentalPlotData = GlucoseChartExperimentalPlots()
    private var suppliedTreatmentPoints: GlucoseChartTreatmentPoints?
    private var cursorSelection: GlucoseChartCursor?
    private var cursorGeometry: GlucoseChartCursorGeometry?
    private var showsExtremes = false
    private var usesHomeStyle = false
    private var nowMarkerDate: Date?
    private var nowMarkerContent: ((GlucoseChartNowMarker.Geometry) -> AnyView)?
    private var draftMarkerDate: Date?
    private var draftMarkerContent: ((CGRect, CGFloat) -> AnyView)?

    // MARK: - Input Data

    var bgReadingValues: [Double]
    var bgReadingDates: [Date]
    var additionalBgReadingDataSets: [GlucoseChartDataSet]
    var backgroundBands: [GlucoseChartBackgroundBand]
    /// Optional AGP background, already mapped onto this chart's date axis.
    ///
    /// This keeps AGP inside the same chart as the glucose points. That avoids a second plot area
    /// with slightly different scaling or padding.
    var agpBackgroundPoints: [GlucoseChartAGPPoint]
    /// Multiplies the AGP colour opacity constants for compact chart views.
    let agpBackgroundOpacityMultiplier: Double
    /// Full cached/renderable chart state.
    ///
    /// When present, this overrides the direct BG arrays and enables the complete chart data set.
    var chartState: GlucoseChartState?
    /// Sensor start, site change and workout marks (Experimental > Chart and Home), on by default.
    @AppStorage("experimentalChartEventMarksEnabled") private var showsEventMarks = true
    /// The band colours and the dot size (Experimental > Chart and Home). The dot size applies to the main chart only.
    private let rangePalette = GlucoseRangePalette.current()
    private let glucoseDotScale = GlucoseDotScale.clamped(UserDefaults.standard.object(forKey: "experimentalGlucoseDotScale") as? Double)

    // MARK: - Configuration

    let chartType: GlucoseChartType // shortened to chartType to make reading easier below
    let isMgDl: Bool
    let urgentLowLimitInMgDl: Double
    let lowLimitInMgDl: Double
    let highLimitInMgDl: Double
    let urgentHighLimitInMgDl: Double
    let targetValueInMgDl: Double
    let liveActivityType: LiveActivityType
    let hoursToShow: Double
    let glucoseCircleDiameter: Double
    let showsTreatments: Bool
    let chartHeight: Double
    let chartWidth: Double
    let showHighContrast: Bool
    let overrideChartHeightWasPassed: Bool
    let explicitVisibleEndDate: Date?
    let visibleStartDate: Date
    let visibleEndDate: Date
    /// Opt-in fixed y-axis context for the main glucose chart.
    ///
    /// Widgets, watch, notification and Live Activity charts stay adaptive by default. The main Home
    /// chart keeps enough low and high context for visually coherent scrolling.
    var usesMainChartYAxisContext = false
    var mainChartYAxisResetRevision = 0

    @StateObject private var yAxisState = ChartDelayedState(GlucoseChartYAxisRetentionState())

    private var yAxisRetentionState: GlucoseChartYAxisRetentionState { yAxisState.value }

    private enum YAxisLabelStyle {
        case objective
        case secondaryObjective
        case dimmed
    }

    // MARK: - Initialisation

    /// Creates a glucose chart for widgets, live activities, notifications or the full SwiftUI chart state.
    /// - Parameters:
    ///   - glucoseChartType: Defines the default size, labels, colours and widget/live-activity layout behaviour.
    ///   - bgReadingValues: Glucose values in mg/dL. Ignored when `chartState` is supplied.
    ///   - bgReadingDates: Dates matching `bgReadingValues`. Ignored when `chartState` is supplied.
    ///   - additionalBgReadingDataSets: Optional extra glucose-like series, such as original/raw readings.
    ///   - isMgDl: Whether axis labels should be shown in mg/dL or mmol/L.
    ///   - urgentLowLimitInMgDl: Urgent low threshold in mg/dL.
    ///   - lowLimitInMgDl: Low threshold in mg/dL.
    ///   - highLimitInMgDl: High threshold in mg/dL.
    ///   - urgentHighLimitInMgDl: Urgent high threshold in mg/dL.
    ///   - targetValueInMgDl: Optional background target band; zero disables it.
    ///   - liveActivityType: Live activity size variant. Defaults to `.normal` when nil.
    ///   - hoursToShowScalingHours: Overrides the chart type's default visible duration.
    ///   - glucoseCircleDiameterScalingHours: Optional baseline used to scale glucose/treatment symbol sizes for wider or narrower ranges.
    ///   - showsTreatments: Whether treatment and basal marks should be rendered.
    ///   - overrideChartHeight: Optional explicit chart height.
    ///   - overrideChartWidth: Optional explicit chart width.
    ///   - highContrast: Optional high-contrast override for StandBy charts.
    ///   - chartState: Full SwiftUI chart state containing the visible range and all renderable chart series.
    init(glucoseChartType: GlucoseChartType, bgReadingValues: [Double]?, bgReadingDates: [Date]?, additionalBgReadingDataSets: [GlucoseChartDataSet]? = nil, backgroundBands: [GlucoseChartBackgroundBand]? = nil, agpBackgroundPoints: [GlucoseChartAGPPoint]? = nil, agpBackgroundOpacityMultiplier: Double? = nil, explicitVisibleEndDate: Date? = nil, isMgDl: Bool, urgentLowLimitInMgDl: Double, lowLimitInMgDl: Double, highLimitInMgDl: Double, urgentHighLimitInMgDl: Double, targetValueInMgDl: Double = 0, liveActivityType: LiveActivityType?, hoursToShowScalingHours: Double?, glucoseCircleDiameterScalingHours: Double?, showsTreatments: Bool = true, overrideChartHeight: Double?, overrideChartWidth: Double?, highContrast: Bool?, chartState: GlucoseChartState? = nil) {

        self.chartType = glucoseChartType
        self.isMgDl = isMgDl
        self.urgentLowLimitInMgDl = urgentLowLimitInMgDl
        self.lowLimitInMgDl = lowLimitInMgDl
        self.highLimitInMgDl = highLimitInMgDl
        self.urgentHighLimitInMgDl = urgentHighLimitInMgDl
        self.targetValueInMgDl = targetValueInMgDl
        self.liveActivityType = liveActivityType ?? .normal
        self.showHighContrast = highContrast ?? false
        self.overrideChartHeightWasPassed = overrideChartHeight != nil
        self.explicitVisibleEndDate = explicitVisibleEndDate
        self.showsTreatments = showsTreatments
        // clamp the multiplier so callers can only reduce or keep the normal AGP opacity
        self.agpBackgroundOpacityMultiplier = min(max(agpBackgroundOpacityMultiplier ?? 1, 0), 1)

        // here we want to automatically set the hoursToShow based upon the chart type, but some chart instances might need
        // this to be overriden such as for zooming in/out of the chart (i.e. the Watch App)
        self.hoursToShow = hoursToShowScalingHours ?? chartType.hoursToShow(liveActivityType: self.liveActivityType)

        self.chartHeight = overrideChartHeight ?? chartType.viewSize(liveActivityType: self.liveActivityType).height

        self.chartWidth = overrideChartWidth ?? chartType.viewSize(liveActivityType: self.liveActivityType).width

        // apply a scale to the glucoseCircleDiameter if an override value is passed
        self.glucoseCircleDiameter = chartType.glucoseCircleDiameter(liveActivityType: self.liveActivityType) * ((glucoseCircleDiameterScalingHours ?? self.hoursToShow) / self.hoursToShow)
        self.chartState = chartState

        let endDate = chartState?.endDate ?? explicitVisibleEndDate ?? Date()
        let startDate = chartState?.startDate ?? endDate.addingTimeInterval(-hoursToShow * 60 * 60)
        self.visibleStartDate = startDate
        self.visibleEndDate = endDate

        // as all widget instances are passed 12 hours of bg values, we must initialize this instance to use only the amount of hours of value required by the chartType passed
        self.bgReadingValues = []
        self.bgReadingDates = []
        self.additionalBgReadingDataSets = []
        self.backgroundBands = []
        self.agpBackgroundPoints = []

        let sourceBgReadingValues = chartState?.bgReadingValues ?? bgReadingValues
        let sourceBgReadingDates = chartState?.bgReadingDates ?? bgReadingDates

        if let bgReadingValues = sourceBgReadingValues, let bgReadingDates = sourceBgReadingDates {
            for (bgReadingValue, bgReadingDate) in zip(bgReadingValues, bgReadingDates) {
                if bgReadingDate >= startDate && bgReadingDate <= endDate {
                    self.bgReadingValues.append(bgReadingValue)
                    self.bgReadingDates.append(bgReadingDate)
                }
            }
        }

        if let additionalBgReadingDataSets = chartState?.additionalBgReadingDataSets ?? additionalBgReadingDataSets {
            self.additionalBgReadingDataSets = additionalBgReadingDataSets.map { dataSet in
                var filteredBgReadingValues = [Double]()
                var filteredBgReadingDates = [Date]()

                for (index, bgReadingDate) in dataSet.bgReadingDates.enumerated() {
                    if bgReadingDate >= startDate && bgReadingDate <= endDate, index < dataSet.bgReadingValues.count {
                        filteredBgReadingValues.append(dataSet.bgReadingValues[index])
                        filteredBgReadingDates.append(bgReadingDate)
                    }
                }

                return GlucoseChartDataSet(bgReadingValues: filteredBgReadingValues, bgReadingDates: filteredBgReadingDates, seriesIdentifier: dataSet.seriesIdentifier, lineColor: dataSet.lineColor, pointColor: dataSet.pointColor, lineWidth: dataSet.lineWidth, dash: dataSet.dash, showLine: dataSet.showLine, showPoints: dataSet.showPoints, pointSizeMultiplier: dataSet.pointSizeMultiplier, pointBorderColor: dataSet.pointBorderColor, pointBorderSizeMultiplier: dataSet.pointBorderSizeMultiplier)
            }
        }

        if let backgroundBands = chartState?.backgroundBands ?? backgroundBands {
            self.backgroundBands = backgroundBands.compactMap { backgroundBand in
                let clippedStartDate = max(backgroundBand.startDate, startDate)
                let clippedEndDate = min(backgroundBand.endDate, endDate)

                guard clippedStartDate < clippedEndDate else { return nil }

                return GlucoseChartBackgroundBand(
                    startDate: clippedStartDate,
                    endDate: clippedEndDate,
                    style: backgroundBand.style
                )
            }
        }

        if let agpBackgroundPoints = agpBackgroundPoints {
            // AGP points are filtered and sanity-checked here because they may arrive over Watch
            // Connectivity. Bad percentile ordering can make Swift Charts draw crossing bands.
            let agpBackgroundEndDate = endDate.addingTimeInterval(5 * 60)

            self.agpBackgroundPoints = agpBackgroundPoints.filter { point in
                point.date >= startDate &&
                    point.date <= agpBackgroundEndDate &&
                    point.p5MgDl <= point.p25MgDl &&
                    point.p25MgDl <= point.medianMgDl &&
                    point.medianMgDl <= point.p75MgDl &&
                    point.p75MgDl <= point.p95MgDl
            }
        }
    }

    // MARK: - Axis and Colour Helpers

    /// Opts the chart into the fixed-context y-axis used by the main glucose chart.
    ///
    /// Compact charts intentionally stay adaptive by default so widgets, watch charts,
    /// notifications and live activities do not reserve unnecessary vertical space.
    func mainChartYAxisContext(resetRevision: Int = 0, renderBasalDownwards: Bool = false) -> Self {
        var view = self
        view.usesMainChartYAxisContext = true
        view.mainChartYAxisResetRevision = resetRevision
        view.renderBasalDownwards = renderBasalDownwards

        return view
    }

    func therapyPlots(_ series: TherapyChartSeries) -> Self {
        var view = self
        view.therapySeries = series
        return view
    }

    /// Experimental prediction, insulin activity and line style. The mini overview chart, the Statistics day chart,
    /// the alarm screen, the alarm notification charts and Siri's chart set only the line style.
    func experimentalPlots(_ plots: GlucoseChartExperimentalPlots) -> Self {
        var view = self
        view.experimentalPlotData = plots
        return view
    }

    /// Treatment marks for a chart without a cached state: the watch app's (Glucy #1248).
    func treatmentMarks(_ points: GlucoseChartTreatmentPoints?) -> Self {
        var view = self
        view.suppliedTreatmentPoints = points
        return view
    }

    /// The main chart's cursor, and the object the chart reports its plot area to so a touch can be
    /// turned into a time and a glucose value.
    func cursor(_ cursor: GlucoseChartCursor?, geometry: GlucoseChartCursorGeometry?) -> Self {
        var view = self
        view.cursorSelection = cursor
        view.cursorGeometry = geometry
        return view
    }

    /// Glucy's values of the highest and lowest reading in the visible window. Only the app's main chart asks for them.
    func extremeValues(_ isShown: Bool) -> Self {
        var view = self
        view.showsExtremes = isShown
        return view
    }

    /// The phone's Home look, for its main chart and its overview: the target range as a band, only the user's own
    /// limits on the axis, and the values written beside the line. The watch app takes the band and the newest reading's
    /// halo from it. Every other chart keeps its look.
    func homeStyle(_ isOn: Bool) -> Self {
        var view = self
        view.usesHomeStyle = isOn
        return view
    }

    /// The line at "now" with what the app draws beside it: the chart gives the plot, the curves' height on the line
    /// and what must stay visible. A nil date draws nothing. Only the app's main chart sets it.
    func nowMarker<Content: View>(at date: Date?, @ViewBuilder content: @escaping (GlucoseChartNowMarker.Geometry) -> Content) -> Self {
        var view = self
        view.nowMarkerDate = date
        view.nowMarkerContent = { AnyView(content($0)) }
        return view
    }

    /// The entry being typed in Home's entry panel, drawn at its time. The content gets the plot and that time's x; a
    /// nil date, or one outside the window, draws nothing. Only the app's main chart sets it.
    func draftMarker<Content: View>(at date: Date?, @ViewBuilder content: @escaping (CGRect, CGFloat) -> Content) -> Self {
        var view = self
        view.draftMarkerDate = date
        view.draftMarkerContent = { AnyView(content($0, $1)) }
        return view
    }

    /// Hands the plot area, in the cursor's coordinate space, to `cursorGeometry`. Returns nothing:
    /// it is called from the overlay while the chart lays out.
    private func reportCursorGeometry(plotRect: CGRect, in geometryProxy: GeometryProxy, xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) {
        guard let cursorGeometry else { return }
        let origin = geometryProxy.frame(in: .named(GlucoseChartCursorGeometry.coordinateSpace)).origin
        cursorGeometry.update(plotRect: plotRect.offsetBy(dx: origin.x, dy: origin.y), xDomain: xDomain, yDomain: yDomain)
    }

    /// The plot area in the overlay's own coordinates. `plotFrame` needs iOS 17, and the availability check stays
    /// out of the view builder: the iOS 27 SDK warns that a builder holding one may crash on older systems.
    /// Only charts in the main chart's y-axis context ask (Home and the Statistics day chart), and those are drawn
    /// by the app alone (iOS 17), so older systems need no answer.
    private func plotArea(of chartProxy: ChartProxy, in geometryProxy: GeometryProxy) -> CGRect? {
        if #available(iOS 17.0, watchOS 10.0, *) {
            return chartProxy.plotFrame.map { geometryProxy[$0] }
        }
        return nil
    }

    /// The forecast is shown only while the chart ends at the present.
    private var showsPrediction: Bool {
        (usesMainChartYAxisContext || experimentalPlotData.showsInCompactCharts) && !experimentalPlotData.prediction.isEmpty
            && visibleEndDate.timeIntervalSinceNow > -ConstantsGlucoseChartSwiftUI.experimentalPredictionPresentTolerance
    }

    /// Issue #802: https://github.com/JohanDegraeve/xdripswift/issues/802
    /// Match the dot color to the glucose value and thresholds as displayed to the user.
    /// Blood glucose color dependant on the user defined limit values
    /// - Returns: a Color object either red, yellow or green
    func bgColor(bgValueInMgDl: Double) -> Color {
        if chartType != .widgetSystemSmallStandBy || !showHighContrast {
            let bgValueInUserUnit = bgValueInMgDl.mgDlToMmol(mgDl: isMgDl).bgValueRounded(mgDl: isMgDl)
            let urgentHighLimitInUserUnit = urgentHighLimitInMgDl.mgDlToMmol(mgDl: isMgDl).bgValueRounded(mgDl: isMgDl)
            let urgentLowLimitInUserUnit = urgentLowLimitInMgDl.mgDlToMmol(mgDl: isMgDl).bgValueRounded(mgDl: isMgDl)
            let highLimitInUserUnit = highLimitInMgDl.mgDlToMmol(mgDl: isMgDl).bgValueRounded(mgDl: isMgDl)
            let lowLimitInUserUnit = lowLimitInMgDl.mgDlToMmol(mgDl: isMgDl).bgValueRounded(mgDl: isMgDl)

            return rangePalette.color(GlucoseRangeBand.of(value: bgValueInUserUnit, urgentLow: urgentLowLimitInUserUnit,
                                                          low: lowLimitInUserUnit, high: highLimitInUserUnit,
                                                          urgentHigh: urgentHighLimitInUserUnit))
        } else {
            return .white
        }

    }

    private func xAxisLabelEveryHours() -> Int {
        if chartType == .miniChart {
            return chartType.xAxisLabelEveryHours()
        }

        switch hoursToShow {
        case 24...:
            return 4
        case 12...:
            return 2
        case 8...:
            return 2
        default:
            return chartType.xAxisLabelEveryHours()
        }
    }

    private func xAxisLabelDates(everyHours: Int) -> [Date] {
        if chartType == .miniChart {
            return miniChartXAxisLabelDates()
        }

        return ConstantsGlucoseChartSwiftUI.xAxisDates(from: visibleStartDate, to: visibleEndDate, everyHours: everyHours)
    }

    private func miniChartXAxisLabelDates() -> [Date] {
        let calendar = Calendar.current
        var dates = [Date]()
        var date = calendar.startOfDay(for: visibleStartDate)

        // The home mini-chart reference shows day boundaries rather than a dense hour grid. We keep
        // that behaviour here so the 24 hour overview has a clear midnight marker.
        while date <= visibleStartDate {
            guard let nextDate = calendar.date(byAdding: .day, value: 1, to: date), nextDate > date else {
                return dates
            }

            date = nextDate
        }

        while date < visibleEndDate {
            dates.append(date)

            guard let nextDate = calendar.date(byAdding: .day, value: 1, to: date), nextDate > date else {
                break
            }

            date = nextDate
        }

        return dates
    }

    private func xAxisMidnightDates() -> [Date] {
        let calendar = Calendar.current
        var dates = [Date]()
        var date = calendar.startOfDay(for: visibleStartDate)

        if date < visibleStartDate, let nextDate = calendar.date(byAdding: .day, value: 1, to: date) {
            date = nextDate
        }

        while date <= visibleEndDate {
            dates.append(date)

            guard let nextDate = calendar.date(byAdding: .day, value: 1, to: date), nextDate > date else {
                break
            }

            date = nextDate
        }

        return dates
    }

    private func mainChartYAxisContextMarks(maximumRenderableValue: Double) -> (labeledValues: [Double], gridOnlyValues: [Double]) {
        // The phone's Home shows only the user's own limits.
        guard usesMainChartYAxisContext, !usesHomeStyle else {
            return ([], [])
        }

        // These are context marks, not data-derived ticks. Keeping upper reference lines visible
        // makes scroll and zoom comparisons easier while compact charts remain adaptive.
        var labeledValues = [Double]()
        var gridOnlyValues = [Double]()

        if urgentLowLimitInMgDl >= ConstantsGlucoseChartSwiftUI.yAxisLowContextMinimumUrgentLowInMgDl {
            labeledValues.append(ConstantsGlucoseChartSwiftUI.yAxisLowContextGridLineInMgDl)
        }

        if urgentHighLimitInMgDl < 135 {
            labeledValues.append(150)
        }

        if urgentHighLimitInMgDl <= 190 {
            labeledValues.append(200)
        } else if urgentHighLimitInMgDl < 200 {
            gridOnlyValues.append(200)
        }

        var lastContextValue = max(labeledValues.last ?? urgentHighLimitInMgDl, gridOnlyValues.last ?? urgentHighLimitInMgDl)
        let additionalContextValues = ConstantsGlucoseChartSwiftUI.yAxisUpperContextGridLinesInMgDl.dropFirst(2)

        for value in additionalContextValues where lastContextValue < maximumRenderableValue {
            let threshold: Double

            switch value {
            case 250:
                threshold = 240
            case 300:
                threshold = 280
            case 350:
                threshold = 330
            case 400:
                threshold = 380
            default:
                threshold = value
            }

            let shouldAddContextValue = value == 250 ? urgentHighLimitInMgDl < threshold : urgentHighLimitInMgDl <= threshold

            if shouldAddContextValue {
                labeledValues.append(value)
                lastContextValue = value
            }
        }

        return (labeledValues, gridOnlyValues)
    }

    @ViewBuilder private func yAxisLabel(value: Double, style: YAxisLabelStyle) -> some View {
        Text(value.mgDlToMmolAndToString(mgDl: isMgDl))
            .foregroundStyle(yAxisLabelColor(style: style))
            .font(yAxisLabelFont(style: style))
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: yAxisLabelWidth(), alignment: yAxisLabelAlignment())
            .offset(x: yAxisLabelOffsetX(), y: chartType.yAxisLabelOffsetY())
    }

    private func yAxisLabelColor(style: YAxisLabelStyle) -> Color {
        guard usesMainChartYAxisContext else {
            switch style {
            case .objective:
                return ConstantsGlucoseChartSwiftUI.yAxisLabelPrimaryColor
            case .secondaryObjective, .dimmed:
                return ConstantsGlucoseChartSwiftUI.yAxisLabelSecondaryColor
            }
        }

        if usesHomeStyle, style == .secondaryObjective {
            return ConstantsGlucoseChartSwiftUI.yAxisLabelSecondaryColor
        }

        switch style {
        case .objective, .secondaryObjective:
            return ConstantsGlucoseChartSwiftUI.yAxisMainChartObjectiveLabelColor
        case .dimmed:
            return ConstantsGlucoseChartSwiftUI.yAxisMainChartDimmedLabelColor
        }
    }

    private func yAxisLabelFont(style: YAxisLabelStyle) -> Font {
        guard usesMainChartYAxisContext else {
            return .footnote
        }

        if usesHomeStyle {
            return .system(size: ConstantsGlucoseChartSwiftUI.homeLimitLabelFontSize, weight: style == .objective ? .semibold : .regular)
        }

        switch style {
        case .objective:
            return .system(size: ConstantsGlucoseChartSwiftUI.yAxisMainChartObjectiveLabelFontSize, weight: .bold)
        case .secondaryObjective, .dimmed:
            return .system(size: ConstantsGlucoseChartSwiftUI.yAxisMainChartSecondaryLabelFontSize)
        }
    }

    private func yAxisLabelOffsetX() -> CGFloat {
        usesMainChartYAxisContext ? ConstantsGlucoseChartSwiftUI.yAxisMainChartLabelOffsetX : chartType.yAxisLabelOffsetX()
    }

    private func yAxisLabelWidth() -> CGFloat {
        guard usesMainChartYAxisContext else {
            return ConstantsGlucoseChartSwiftUI.yAxisLabelWidth
        }

        if usesHomeStyle { return ConstantsGlucoseChartSwiftUI.homeLimitLabelWidth }

        return isMgDl
            ? ConstantsGlucoseChartSwiftUI.yAxisMainChartLabelWidthInMgDl
            : ConstantsGlucoseChartSwiftUI.yAxisMainChartLabelWidthInMmol
    }

    private func yAxisLabelAlignment() -> Alignment {
        // Main-chart labels share a fixed right-side lane and the same leading edge. Generated
        // widget and intent chart presets retain their trailing alignment.
        usesMainChartYAxisContext ? .leading : .trailing
    }

    /// Adds an empty trailing span only to mini-chart rendering, positioning the `now` edge clear
    /// of the view's rounded corner without creating future glucose values.
    private func renderedXScaleEndDate() -> Date {
        if usesMainChartYAxisContext {
            guard showsPrediction else { return visibleEndDate }
            return experimentalPlotData.forecastDrawingEnd(from: visibleStartDate, to: visibleEndDate)
        }

        // Widgets, Live Activity and the watch make the same room for an experimental forecast.
        if showsPrediction, let lastPredictionDate = experimentalPlotData.prediction.last?.date, lastPredictionDate > visibleEndDate {
            let futureSpan = max(visibleEndDate.timeIntervalSince(visibleStartDate) * ConstantsGlucoseChartSwiftUI.experimentalPredictionFutureShare,
                                 ConstantsGlucoseChartSwiftUI.experimentalPredictionMinimumFutureSpan)
            return min(lastPredictionDate, visibleEndDate.addingTimeInterval(futureSpan))
        }

        guard chartType == .miniChart else {
            return visibleEndDate.addingTimeInterval(5 * 60)
        }

        let visibleTimeInterval = visibleEndDate.timeIntervalSince(visibleStartDate)
        let edgeInsetTimeInterval = ConstantsGlucoseChartSwiftUI.miniChartEdgeInsetTimeInterval(
            visibleTimeInterval: visibleTimeInterval,
            chartWidth: chartWidth
        )

        return visibleEndDate.addingTimeInterval(edgeInsetTimeInterval)
    }

    private func overlayWindowClampedToVisibleRange(visibleRangeEndDate: Date) -> (startDate: Date, endDate: Date)? {
        guard let overlayWindowStartDate = chartState?.overlayWindowStartDate, let overlayWindowEndDate = chartState?.overlayWindowEndDate, overlayWindowStartDate < overlayWindowEndDate else {
            return nil
        }

        // Clamp only for dimming rectangles. Edge bars are calculated separately so a real boundary
        // is only drawn when that boundary is actually visible, except for the current-time tolerance
        // used to keep the right edge visible when the main chart ends at "now".
        let clampedStartDate = max(overlayWindowStartDate, visibleStartDate)
        let clampedEndDate = min(overlayWindowEndDate, visibleRangeEndDate)

        guard clampedStartDate < clampedEndDate else {
            return nil
        }

        return (clampedStartDate, clampedEndDate)
    }

    private func overlayWindowIsOutsideVisibleRange(visibleRangeEndDate: Date) -> Bool {
        guard let overlayWindowStartDate = chartState?.overlayWindowStartDate, let overlayWindowEndDate = chartState?.overlayWindowEndDate, overlayWindowStartDate < overlayWindowEndDate else {
            return false
        }

        return overlayWindowEndDate <= visibleStartDate || overlayWindowStartDate >= visibleRangeEndDate
    }

    private func overlayWindowStartEdgeDate(visibleRangeEndDate: Date) -> Date? {
        guard let overlayWindowStartDate = chartState?.overlayWindowStartDate, overlayWindowStartDate >= visibleStartDate, overlayWindowStartDate <= visibleRangeEndDate else {
            return nil
        }

        return overlayWindowStartDate
    }

    private func overlayWindowEndEdgeDate(visibleRangeEndDate: Date) -> Date? {
        guard let overlayWindowEndDate = chartState?.overlayWindowEndDate, overlayWindowEndDate >= visibleStartDate else {
            return nil
        }

        if overlayWindowEndDate <= visibleRangeEndDate {
            return overlayWindowEndDate
        }

        if overlayWindowEndDate.timeIntervalSince(visibleEndDate) <= ConstantsGlucoseChartSwiftUI.overlayWindowCurrentTimeEdgeTolerance {
            return visibleEndDate
        }

        return nil
    }

    @ChartContentBuilder
    private func therapyPlotMarks(series: TherapyChartSeries, scale: TherapyChartScale, opacityMultiplier: Double) -> some ChartContent {
        // Draw both fills before either outline. Separate segment identities preserve data gaps.
        ForEach(series.iob) { point in
            AreaMark(x: .value("Time", point.date),
                     yStart: .value("BG", scale.baseline),
                     yEnd: .value("BG", scale.glucoseValue(amount: point.amount, isIOB: true)),
                     series: .value("Series", "therapy-iob-fill-\(point.segment)"))
                .interpolationMethod(.linear)
                .foregroundStyle(GlucoseChartTreatmentStyle.bolusColor.opacity(ConstantsGlucoseChartSwiftUI.therapyPlotFillOpacity * opacityMultiplier))
                .accessibilityHidden(true)
        }
        ForEach(series.cob) { point in
            AreaMark(x: .value("Time", point.date),
                     yStart: .value("BG", scale.baseline),
                     yEnd: .value("BG", scale.glucoseValue(amount: point.amount, isIOB: false)),
                     series: .value("Series", "therapy-cob-fill-\(point.segment)"))
                .interpolationMethod(.linear)
                .foregroundStyle(GlucoseChartTreatmentStyle.carbsColor.opacity(ConstantsGlucoseChartSwiftUI.therapyPlotFillOpacity * opacityMultiplier))
                .accessibilityHidden(true)
        }
        ForEach(series.iob) { point in
            LineMark(x: .value("Time", point.date), y: .value("BG", scale.glucoseValue(amount: point.amount, isIOB: true)),
                series: .value("Series", "therapy-iob-\(point.segment)"))
                .interpolationMethod(.linear)
                .foregroundStyle(GlucoseChartTreatmentStyle.bolusColor.opacity(ConstantsGlucoseChartSwiftUI.therapyPlotLineOpacity * opacityMultiplier))
                .lineStyle(StrokeStyle(lineWidth: 1.4))
                .accessibilityLabel("IOB")
                .accessibilityValue("\(point.amount.formatted(.number.precision(.fractionLength(0...2)))) U")
        }
        ForEach(series.cob) { point in
            LineMark(x: .value("Time", point.date), y: .value("BG", scale.glucoseValue(amount: point.amount, isIOB: false)),
                series: .value("Series", "therapy-cob-\(point.segment)"))
                .interpolationMethod(.linear)
                .foregroundStyle(GlucoseChartTreatmentStyle.carbsColor.opacity(ConstantsGlucoseChartSwiftUI.therapyPlotLineOpacity * opacityMultiplier))
                .lineStyle(StrokeStyle(lineWidth: 1.4))
                .accessibilityLabel("COB")
                .accessibilityValue("\(point.amount.formatted(.number.precision(.fractionLength(0)))) g")
        }
    }

    /// Where an insulin activity rate, in U/h, is drawn in mg/dL.
    private func insulinActivityY(layers: [GlucoseChartExperimentalPlots.InsulinLayer], baseline: Double) -> (Double) -> Double {
        let maximumRate = max(layers.flatMap { $0.points.map(\.top) }.max() ?? 0, ConstantsGlucoseChartSwiftUI.experimentalInsulinMinimumScaleUnitsPerHour)
        let height = (ConstantsGlucoseChartSwiftUI.therapyPlotReferenceHeightInMgDl - baseline) * ConstantsGlucoseChartSwiftUI.therapyPlotHeightMultiplier
        return { baseline + height * $0 / (maximumRate * ConstantsGlucoseChartSwiftUI.experimentalInsulinScaleHeadroom) }
    }

    @ChartContentBuilder
    private func insulinActivityMarks(layers: [GlucoseChartExperimentalPlots.InsulinLayer], baseline: Double) -> some ChartContent {
        let y = insulinActivityY(layers: layers, baseline: baseline)
        ForEach(layers) { layer in
            ForEach(layer.points) { point in
                AreaMark(x: .value("Time", point.date),
                         yStart: .value("BG", y(point.bottom)),
                         yEnd: .value("BG", y(point.top)),
                         series: .value("Series", "insulin-fill-\(layer.id)"))
                    .interpolationMethod(.linear)
                    .foregroundStyle(layer.color.opacity(ConstantsGlucoseChartSwiftUI.experimentalInsulinFillOpacity))
                    .accessibilityHidden(true)
            }
        }
        ForEach(layers) { layer in
            ForEach(layer.points) { point in
                LineMark(x: .value("Time", point.date), y: .value("BG", y(point.top)),
                         series: .value("Series", "insulin-\(layer.id)"))
                    .interpolationMethod(.linear)
                    .foregroundStyle(layer.color.opacity(ConstantsGlucoseChartSwiftUI.experimentalInsulinLineOpacity))
                    .lineStyle(StrokeStyle(lineWidth: 1.2))
                    .accessibilityLabel(layer.name)
                    .accessibilityValue("\((point.top - point.bottom).formatted(.number.precision(.fractionLength(0...2)))) U/h")
            }
        }
    }

    /// Apple Health activity in a lane along the bottom: steps as faint bars, heart rate as a line.
    @ChartContentBuilder
    private func activityMarks(steps: [GlucoseChartExperimentalPlots.StepBucket], heartRate: [GlucoseChartExperimentalPlots.HeartRatePoint],
                               baseline: Double) -> some ChartContent {
        let laneHeight = ConstantsGlucoseChartSwiftUI.therapyPlotReferenceHeightInMgDl - baseline
        let height = laneHeight * ConstantsGlucoseChartSwiftUI.therapyPlotHeightMultiplier * ConstantsGlucoseChartSwiftUI.experimentalActivityLaneShare
        let busiestPace = max(steps.map(\.perMinute).max() ?? 0, ConstantsGlucoseChartSwiftUI.experimentalActivityMinimumStepsPerMinute)
        let maximumRate = busiestPace * ConstantsGlucoseChartSwiftUI.experimentalInsulinScaleHeadroom
        let heartRange = ConstantsGlucoseChartSwiftUI.experimentalActivityHeartRateRange
        let heartY: (Double) -> Double = { baseline + height * min(max(($0 - heartRange.lowerBound) / (heartRange.upperBound - heartRange.lowerBound), 0), 1) }
        ForEach(steps) { bucket in
            RectangleMark(xStart: .value("Start", bucket.start), xEnd: .value("End", bucket.end),
                          yStart: .value("BG", baseline),
                          yEnd: .value("BG", baseline + height * min(bucket.perMinute / maximumRate, 1)))
                .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalActivityStepsColor.opacity(ConstantsGlucoseChartSwiftUI.experimentalActivityStepsFillOpacity))
                .accessibilityLabel(ExperimentalChartTexts.steps)
                .accessibilityValue(Int(bucket.steps.rounded()).description)
        }
        let runs = GlucoseChartExperimentalPlots.heartRateRuns(heartRate, gapBuckets: ConstantsGlucoseChartSwiftUI.experimentalActivityHeartRateGapBuckets)
        ForEach(runs) { run in
            if run.points.count == 1, let point = run.points.first {
                PointMark(x: .value("Time", point.date), y: .value("BG", heartY(point.bpm)))
                    .symbol(Circle())
                    .symbolSize(14)
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalActivityHeartRateColor.opacity(ConstantsGlucoseChartSwiftUI.experimentalActivityHeartRateOpacity))
            } else {
                ForEach(run.points) { point in
                    LineMark(x: .value("Time", point.date), y: .value("BG", heartY(point.bpm)),
                             series: .value("Series", "activity-heart-\(run.id)"))
                        .interpolationMethod(.linear)
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalActivityHeartRateColor.opacity(ConstantsGlucoseChartSwiftUI.experimentalActivityHeartRateOpacity))
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                        .accessibilityLabel(ExperimentalChartTexts.heartRate)
                        .accessibilityValue(Int(point.bpm.rounded()).description)
                }
            }
        }
    }

    /// Apple Health blood pressure as Glucy marks it: at one height near the bottom, whatever the glucose,
    /// with "systolic/diastolic" above the symbol.
    @ChartContentBuilder
    private func bloodPressureMarks(points: [GlucoseChartExperimentalPlots.BloodPressurePoint], yValue: Double) -> some ChartContent {
        ForEach(points) { point in
            PointMark(x: .value("Time", point.date), y: .value("BG", yValue))
                .symbol {
                    ChartTreatmentSymbol(systemImage: "heart.text.square.fill", size: treatmentSymbolSize(),
                                         color: ConstantsGlucoseChartSwiftUI.experimentalBloodPressureColor)
                        .overlay(alignment: .top) {
                            treatmentLabel(point.label)
                                .fixedSize()
                                .frame(height: 0, alignment: .bottom)
                                .offset(y: -4)
                        }
                }
                .accessibilityLabel(GlucoseChartExperimentalPlots.bloodPressureTitle)
                .accessibilityValue(point.label)
        }
    }

    private func groupedBloodPressure(_ points: [GlucoseChartExperimentalPlots.BloodPressurePoint]) -> [GlucoseChartExperimentalPlots.BloodPressurePoint] {
        let pointsPerSecond = chartWidth / max(visibleEndDate.timeIntervalSince(visibleStartDate), 60)
        return GlucoseChartExperimentalPlots.groupedBloodPressure(
            points, minimumSeconds: GlucoseChartExperimentalPlots.bloodPressureGroupingWidth / max(pointsPerSecond, 0.000001))
    }

    @ChartContentBuilder
    private func predictionMarks(endDate: Date, domain: ClosedRange<Double>) -> some ChartContent {
        let points = experimentalPlotData.predictionPoints(until: endDate)
        ForEach(points) { point in
            LineMark(x: .value("Time", point.date),
                     y: .value("BG", min(max(point.mgDl, domain.lowerBound), domain.upperBound)),
                     series: .value("Series", "experimental-prediction"))
                .interpolationMethod(.monotone)
                .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalPredictionColor)
                .lineStyle(experimentalPlotData.predictionIsAdaptive
                           ? StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.1, 5])
                           : StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 4]))
                .accessibilityLabel(ExperimentalChartTexts.prediction)
        }
    }

    /// The forecast's likely range: a faint band in the forecast's colour.
    @ChartContentBuilder
    private func predictionRangeMarks(endDate: Date, domain: ClosedRange<Double>) -> some ChartContent {
        ForEach(experimentalPlotData.predictionRange.filter { $0.date <= endDate }) { point in
            AreaMark(x: .value("Time", point.date),
                     yStart: .value("Lower", min(max(point.lower, domain.lowerBound), domain.upperBound)),
                     yEnd: .value("Upper", min(max(point.upper, domain.lowerBound), domain.upperBound)),
                     series: .value("Series", "experimental-prediction-range"))
                .interpolationMethod(.monotone)
                .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalPredictionRangeColor)
        }
    }

    /// JugglucoNG's uncertainty ribbon: a faint band with a slightly stronger edge, under the readings.
    @ChartContentBuilder
    private func uncertaintyMarks(domain: ClosedRange<Double>) -> some ChartContent {
        let runs = GlucoseChartExperimentalPlots.uncertaintyRuns(experimentalPlotData.uncertainty, readingDates: bgReadingDates)
        ForEach(runs) { run in
            ForEach(run.points) { point in
                AreaMark(x: .value("Time", point.date),
                         yStart: .value("Lower", min(max(point.lower, domain.lowerBound), domain.upperBound)),
                         yEnd: .value("Upper", min(max(point.upper, domain.lowerBound), domain.upperBound)),
                         series: .value("Series", "uncertainty-\(run.id)"))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalUncertaintyFillColor)
            }
            ForEach(["lower", "upper"], id: \.self) { edge in
                ForEach(run.points) { point in
                    LineMark(x: .value("Time", point.date),
                             y: .value("BG", min(max(edge == "lower" ? point.lower : point.upper, domain.lowerBound), domain.upperBound)),
                             series: .value("Series", "uncertainty-\(run.id)-\(edge)"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 0.75))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalUncertaintyEdgeColor)
                }
            }
        }
    }

    /// Dashed lines with an icon where a sensor started or the infusion site changed.
    @ChartContentBuilder
    private func eventLineMarks(events: [GlucoseChartEventMark], top: Double, span: Double) -> some ChartContent {
        ForEach(events) { event in
            // On the phone's Home the sensor start is named by a label in the overlay instead of the icon.
            let isNamed = usesHomeStyle && event.kind == .sensorStart
            RuleMark(x: .value("Time", event.date))
                .lineStyle(StrokeStyle(lineWidth: ConstantsGlucoseChartSwiftUI.eventLineWidth, dash: ConstantsGlucoseChartSwiftUI.eventLineDash))
                .foregroundStyle(ConstantsGlucoseChartSwiftUI.eventLineColor)
                .accessibilityLabel(event.kind == .sensorStart ? ExperimentalChartTexts.sensorStart : ExperimentalChartTexts.siteChange)
                .accessibilityValue(event.date.formatted(date: .abbreviated, time: .shortened))

            PointMark(x: .value("Time", event.date),
                      y: .value("BG", top - span * ConstantsGlucoseChartSwiftUI.eventIconTopShare))
                .symbol {
                    Image(systemName: event.kind == .sensorStart ? "sensor.tag.radiowaves.forward.fill" : "cross.vial.fill")
                        .font(.system(size: ConstantsGlucoseChartSwiftUI.eventIconSize, weight: .semibold))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.eventIconColor)
                        .opacity(isNamed ? 0 : 1)
                }
                .accessibilityHidden(true)
        }
    }

    /// Workouts as bars near the top, thicker and stronger for a harder session.
    @ChartContentBuilder
    private func workoutMarks(workouts: [GlucoseChartWorkoutMark], xDomain: ClosedRange<Date>, top: Double, span: Double) -> some ChartContent {
        let labelledSeconds = xDomain.upperBound.timeIntervalSince(xDomain.lowerBound) * ConstantsGlucoseChartSwiftUI.workoutBarLabelShare
        let middle = top - span * ConstantsGlucoseChartSwiftUI.workoutBarTopShare
        ForEach(workouts) { workout in
            let level = min(max(workout.intensity, 0), ConstantsGlucoseChartSwiftUI.workoutBarHeightShares.count - 1)
            let start = max(workout.startDate, xDomain.lowerBound)
            let end = min(workout.endDate, xDomain.upperBound)
            let halfHeight = span * ConstantsGlucoseChartSwiftUI.workoutBarHeightShares[level] / 2
            RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end),
                          yStart: .value("BG", middle - halfHeight), yEnd: .value("BG", middle + halfHeight))
                .cornerRadius(2)
                .foregroundStyle(ConstantsGlucoseChartSwiftUI.workoutBarColor.opacity(ConstantsGlucoseChartSwiftUI.workoutBarOpacities[level]))
                .accessibilityLabel(ExperimentalChartTexts.workout)
                .accessibilityValue(ExperimentalChartTexts.minutes(workout.minutes))
                .annotation(position: .bottom, alignment: .center, spacing: 1) {
                    if end.timeIntervalSince(start) >= labelledSeconds {
                        Text(ExperimentalChartTexts.minutes(workout.minutes))
                            .font(.caption2)
                            .foregroundStyle(ConstantsGlucoseChartSwiftUI.workoutBarColor)
                    }
                }
        }
    }

    /// Glucose as a line in the reading's range colour. A run changes colour where the readings do
    /// and is broken where readings are more than JugglucoNG's 17-minute gap apart.
    @ChartContentBuilder
    private func glucoseLineMarks() -> some ChartContent {
        let runs = GlucoseChartExperimentalPlots.lineRuns(values: bgReadingValues, dates: bgReadingDates, color: bgColor(bgValueInMgDl:))
        ForEach(runs) { run in
            if run.points.count == 1, let point = run.points.first {
                PointMark(x: .value("Time", point.date), y: .value("BG", point.mgDl))
                    .symbol(Circle())
                    .symbolSize(glucosePointSymbolSize())
                    .foregroundStyle(run.color)
            } else {
                ForEach(run.points) { point in
                    LineMark(x: .value("Time", point.date), y: .value("BG", point.mgDl),
                             series: .value("Series", "glucose-line-\(run.id)"))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(run.color)
                        .lineStyle(StrokeStyle(lineWidth: usesMainChartYAxisContext ? ConstantsGlucoseChartSwiftUI.experimentalGlucoseLineWidth
                                                    : ConstantsGlucoseChartSwiftUI.experimentalCompactGlucoseLineWidth,
                                               lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    // MARK: - Home style

    /// The target range as a band across the plot.
    @ChartContentBuilder
    private func homeTargetBandMark(xDomain: ClosedRange<Date>) -> some ChartContent {
        if usesHomeStyle, lowLimitInMgDl < highLimitInMgDl {
            RectangleMark(xStart: .value("Start", xDomain.lowerBound), xEnd: .value("End", xDomain.upperBound),
                          yStart: .value("BG", lowLimitInMgDl), yEnd: .value("BG", highLimitInMgDl))
                .foregroundStyle(rangePalette.color(.inRange).opacity(ConstantsGlucoseChartSwiftUI.homeTargetBandOpacity))
                .accessibilityHidden(true)
        }
    }

    /// The newest reading with a halo, while the chart ends at the present and the reading is fresh.
    @ChartContentBuilder
    private func homeNewestReadingMark() -> some ChartContent {
        // The phone's readings are oldest first, the watch's newest first.
        if usesHomeStyle, usesMainChartYAxisContext || isWatchAppChart,
           let date = isWatchAppChart ? bgReadingDates.first : bgReadingDates.last,
           let mgDl = isWatchAppChart ? bgReadingValues.first : bgReadingValues.last,
           GlucoseChartNowMarker.isAtReading(latestReading: date, visibleEnd: visibleEndDate, now: Date()) {
            PointMark(x: .value("Time", date), y: .value("BG", mgDl))
                .symbol {
                    ZStack {
                        let size: CGFloat = isWatchAppChart ? 7 : 10
                        Circle().fill(bgColor(bgValueInMgDl: mgDl).opacity(0.28)).frame(width: size * 1.8, height: size * 1.8)
                        Circle().fill(bgColor(bgValueInMgDl: mgDl)).frame(width: size, height: size)
                    }
                }
                .accessibilityHidden(true)
        }
    }

    private var isWatchAppChart: Bool { chartType == .watchApp || chartType == .watchAppWithAIDStatus }

    private func limitLineColor(isUrgent: Bool) -> Color {
        guard usesHomeStyle else {
            return isUrgent ? chartType.yAxisUrgentLowHighLineColor() : chartType.yAxisLowHighLineColor()
        }
        // The watch keeps the lines of the urgent limits; its band shows the other two.
        if isWatchAppChart { return isUrgent ? chartType.yAxisUrgentLowHighLineColor() : .clear }
        // The overview has the band alone.
        guard usesMainChartYAxisContext else { return .clear }
        return rangePalette.color(isUrgent ? .urgentHigh : .inRange).opacity(ConstantsGlucoseChartSwiftUI.homeLimitLineOpacity)
    }

    private var xAxisGridLineColor: Color {
        usesHomeStyle ? ConstantsGlucoseChartSwiftUI.homeGridLineColor : ConstantsGlucoseChartSwiftUI.xAxisGridLineColor
    }

    /// "19:00" where the phone's clock has 24 hours; "7 PM" has no room for minutes.
    private func xAxisLabelText(for date: Date) -> String {
        if usesHomeStyle, Self.usesTwentyFourHourClock {
            return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        }
        return date.formatted(.dateTime.hour(.defaultDigits(amPM: hoursToShow >= 8 ? .narrow : .abbreviated)))
    }

    private static var usesTwentyFourHourClock: Bool {
        !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "").contains("a")
    }

    /// What the phone's Home writes beside the line, with its place.
    private struct HomeLabel: Identifiable {
        enum Kind { case highest, lowest, forecast, noise, sensorStart }
        let id: String
        let kind: Kind
        let text: String
        let frame: CGRect
    }

    private func homeLabels(plotRect: CGRect, xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) -> [HomeLabel] {
        guard usesHomeStyle else { return [] }
        let mapping = GlucoseChartCursorGeometry()
        mapping.update(plotRect: plotRect, xDomain: xDomain, yDomain: yDomain)
        func point(_ date: Date, _ mgDl: Double) -> CGPoint? {
            let shown = min(max(mgDl, yDomain.lowerBound), yDomain.upperBound)
            guard let x = mapping.x(for: date), let y = mapping.y(forMgDl: shown) else { return nil }
            return CGPoint(x: x, y: y)
        }
        let text: (Double) -> String = { $0.mgDlToMmolAndToString(mgDl: isMgDl) }
        var labels: [HomeLabel] = []

        // The names at the top of the plot first: the values keep clear of them.
        if showsTreatments, showsEventMarks, let events = chartState?.treatmentPoints.events {
            for event in events where event.kind == .sensorStart && xDomain.contains(event.date) {
                guard let x = mapping.x(for: event.date) else { continue }
                let frame = GlucoseChartHomeLabels.sensorStartFrame(lineX: x, text: ExperimentalChartTexts.newSensor, plot: plotRect)
                labels.append(HomeLabel(id: "sensor-" + event.id, kind: .sensorStart, text: ExperimentalChartTexts.newSensor, frame: frame))
            }
        }
        for band in backgroundBands {
            guard let start = mapping.x(for: band.startDate), let end = mapping.x(for: band.endDate) else { continue }
            let taken = labels.map(\.frame)
            if let frame = GlucoseChartHomeLabels.noiseFrame(from: start, to: end, text: ExperimentalChartTexts.noise, plot: plotRect, avoiding: taken) {
                labels.append(HomeLabel(id: "noise-" + band.id, kind: .noise, text: ExperimentalChartTexts.noise, frame: frame))
            }
        }

        let readings: [CGPoint] = zip(bgReadingDates, bgReadingValues).compactMap { point($0, $1) }
        var forecast: [CGPoint] = []
        if showsPrediction {
            let shown = experimentalPlotData.predictionPoints(until: xDomain.upperBound)
            forecast = shown.compactMap { point($0.date, $0.mgDl) }
            if let last = shown.last, let end = forecast.last {
                let label = text(last.mgDl)
                let frame = GlucoseChartHomeLabels.forecastFrame(end: end, text: label, plot: plotRect,
                                                                 line: readings + forecast, avoiding: labels.map(\.frame))
                labels.append(HomeLabel(id: "forecast", kind: .forecast, text: label, frame: frame))
            }
        }
        if showsExtremes {
            for mark in GlucoseChartExtremes.marks(values: bgReadingValues, dates: bgReadingDates, text: text) {
                guard let anchor = point(mark.date, mark.mgDl) else { continue }
                let label = text(mark.mgDl)
                let frame = GlucoseChartHomeLabels.extremeFrame(mark.kind, at: anchor, text: label, plot: plotRect,
                                                                line: readings + forecast, avoiding: labels.map(\.frame))
                labels.append(HomeLabel(id: mark.kind == .highest ? "highest" : "lowest",
                                        kind: mark.kind == .highest ? .highest : .lowest, text: label, frame: frame))
            }
        }
        return labels
    }

    private func homeLabelsOverlay(_ labels: [HomeLabel], overlaySize: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(labels) { label in
                homeLabelView(label)
                    .frame(width: label.frame.width, height: label.frame.height)
                    .offset(x: label.frame.minX, y: label.frame.minY)
            }
        }
        .frame(width: overlaySize.width, height: overlaySize.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func homeLabelView(_ label: HomeLabel) -> some View {
        let isValue = label.kind == .highest || label.kind == .lowest || label.kind == .forecast
        let color: Color
        switch label.kind {
        case .highest, .lowest: color = ConstantsGlucoseChartSwiftUI.extremeLabelColor
        case .forecast: color = ThemeColor.forecast
        case .noise: color = ConstantsGlucoseChartSwiftUI.yAxisLabelSecondaryColor
        case .sensorStart: color = ConstantsGlucoseChartSwiftUI.yAxisLabelPrimaryColor
        }
        return Text(label.text)
            .font(.system(size: isValue ? GlucoseChartHomeLabels.valueFontSize : GlucoseChartHomeLabels.nameFontSize,
                          weight: isValue ? .semibold : .medium))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, label.kind == .sensorStart ? 6 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if label.kind == .sensorStart {
                    Capsule()
                        .fill(ThemeColor.card)
                        .overlay(Capsule().strokeBorder(ConstantsGlucoseChartSwiftUI.eventIconColor, lineWidth: 0.9))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(homeLabelName(label))
            .accessibilityValue(isValue ? label.text : "")
    }

    private func homeLabelName(_ label: HomeLabel) -> String {
        switch label.kind {
        case .highest: return ExperimentalChartTexts.highest
        case .lowest: return ExperimentalChartTexts.lowest
        case .forecast: return ExperimentalChartTexts.prediction
        case .noise, .sensorStart: return label.text
        }
    }

    // MARK: - Body

    var body: some View {
        let additionalValues = additionalBgReadingDataSets.flatMap { $0.bgReadingValues }
        let visibleTreatmentPoints = showsTreatments
            ? (chartState?.treatmentPoints ?? suppliedTreatmentPoints)?.filter(from: visibleStartDate, to: visibleEndDate)
                ?? GlucoseChartTreatmentPoints()
            : GlucoseChartTreatmentPoints()
        let visibleCalibrationPoints = chartState?.calibrationPoints.filter { $0.date >= visibleStartDate && $0.date <= visibleEndDate } ?? []
        let basalValues = visibleTreatmentPoints.basalRenderableValues
        let downwardBasal = usesMainChartYAxisContext && renderBasalDownwards
        let treatmentValues = visibleCalibrationPoints.map { $0.value } + visibleTreatmentPoints.nonBasalRenderableValues
            + (downwardBasal ? [] : basalValues)
        let allBgValues = bgReadingValues + additionalValues + treatmentValues
        let cachedBasalBaseline = chartState?.minimumChartValueInMgDl ?? ConstantsGlucoseChartSwiftUI.yAxisAbsoluteMinimumChartValueInMgDl
        let basalMinimumChartValue = showsTreatments && !basalValues.isEmpty && !downwardBasal
            ? chartState?.minimumChartValueInMgDl ?? ConstantsGlucoseChartSwiftUI.yAxisAbsoluteMinimumChartValueInMgDl
            : ConstantsGlucoseChartSwiftUI.yAxisAbsoluteMinimumChartValueInMgDl
        // Gate curves at rendering too, so cached series cannot bypass treatment visibility.
        let experimentalXScaleEndDate = renderedXScaleEndDate()
        let visibleInsulinLayers = showsTreatments && usesMainChartYAxisContext
            ? experimentalPlotData.insulinLayers(from: visibleStartDate, to: experimentalXScaleEndDate) : []
        // The experimental insulin layers already show the insulin along the bottom: xDrip's own IOB
        // curve, in the same blue, would be drawn on top of them, so only COB stays beside them.
        let clippedTherapy = showsTreatments && usesMainChartYAxisContext ? therapySeries.clipped(from: visibleStartDate, to: visibleEndDate) : TherapyChartSeries()
        let visibleTherapy = visibleInsulinLayers.isEmpty ? clippedTherapy : TherapyChartSeries(iob: [], cob: clippedTherapy.cob)
        let visibleSteps = showsTreatments && usesMainChartYAxisContext
            ? experimentalPlotData.stepBuckets(from: visibleStartDate, to: experimentalXScaleEndDate) : []
        let visibleHeartRate = showsTreatments && usesMainChartYAxisContext
            ? experimentalPlotData.heartRatePoints(from: visibleStartDate, to: experimentalXScaleEndDate) : []
        let visibleBloodPressure = showsTreatments && usesMainChartYAxisContext
            ? groupedBloodPressure(experimentalPlotData.bloodPressurePoints(from: visibleStartDate, to: experimentalXScaleEndDate)) : []
        let hasTherapy = !visibleTherapy.iob.isEmpty || !visibleTherapy.cob.isEmpty || !visibleInsulinLayers.isEmpty
            || !visibleSteps.isEmpty || !visibleHeartRate.isEmpty
        let therapyBaseline = ConstantsGlucoseChartSwiftUI.minimumChartValueWithBottomSpace(hours: hoursToShow)
        let therapyScale = TherapyChartScale(series: visibleTherapy, baseline: therapyBaseline)
        let therapyMinimum = (visibleTherapy.iob.map { therapyScale.glucoseValue(amount: $0.amount, isIOB: true) }
            + visibleTherapy.cob.map { therapyScale.glucoseValue(amount: $0.amount, isIOB: false) }).min() ?? therapyBaseline
        let effectiveMinimumChartValue = hasTherapy
            ? min(basalMinimumChartValue, therapyBaseline, therapyMinimum) : basalMinimumChartValue
        let showsBasalDomain = effectiveMinimumChartValue < ConstantsGlucoseChartSwiftUI.yAxisAbsoluteMinimumChartValueInMgDl
        let lowerDomainPadding = showsBasalDomain ? ConstantsGlucoseChartSwiftUI.yAxisBasalDomainPaddingInMgDl : ConstantsGlucoseChartSwiftUI.yAxisDomainPaddingInMgDl
        let minimumDomainValue = min((allBgValues.min() ?? 40), urgentLowLimitInMgDl, effectiveMinimumChartValue)
        let maximumRenderableValue = max((allBgValues.max() ?? urgentHighLimitInMgDl), urgentHighLimitInMgDl)
        let calculatedYAxisContextMarks = mainChartYAxisContextMarks(maximumRenderableValue: maximumRenderableValue)
        let calculatedYAxisContextValues = calculatedYAxisContextMarks.labeledValues + calculatedYAxisContextMarks.gridOnlyValues
        let calculatedMaximumContextValue = calculatedYAxisContextValues.max() ?? maximumRenderableValue
        let contentMaximumDomainValue = max(maximumRenderableValue, calculatedMaximumContextValue)
        let upperDomainPadding = usesMainChartYAxisContext ? ConstantsGlucoseChartSwiftUI.yAxisMainChartContextTopPaddingInMgDl : ConstantsGlucoseChartSwiftUI.yAxisDomainPaddingInMgDl
        // Calculate clearance from current data, then retain the complete upper bound.
        // Using a retained bound here would feed previous clearance back into the next candidate.
        let requiredBasalLayout = GlucoseChartBasalLayout(cachedBaseline: cachedBasalBaseline, values: basalValues,
                                                         rendersDownwards: downwardBasal,
                                                         contentTop: (allBgValues.max() ?? minimumDomainValue) + upperDomainPadding,
                                                         chartTop: contentMaximumDomainValue + upperDomainPadding)
        let calculatedMaximumDomainValue = contentMaximumDomainValue + requiredBasalLayout.topSpace
        let maximumDomainValue = usesMainChartYAxisContext
            ? yAxisRetentionState.effectiveMaximum(for: calculatedMaximumDomainValue)
            : calculatedMaximumDomainValue
        // Retain the matching context marks as well as the scale so labels do not disappear while
        // the upper domain itself is being held steady.
        let yAxisContextMarks = mainChartYAxisContextMarks(maximumRenderableValue: maximumDomainValue)
        let yAxisContextValues = yAxisContextMarks.labeledValues + yAxisContextMarks.gridOnlyValues
        let basalLayout = requiredBasalLayout.anchored(to: maximumDomainValue + upperDomainPadding)
        let domain = (minimumDomainValue - lowerDomainPadding) ... (maximumDomainValue + upperDomainPadding)
        let bloodPressureY = domain.lowerBound
            + (domain.upperBound - domain.lowerBound) * ConstantsGlucoseChartSwiftUI.experimentalBloodPressureMarkerShare
        let xAxisLabelEveryHours = xAxisLabelEveryHours()
        let xAxisLabelDates = xAxisLabelDates(everyHours: xAxisLabelEveryHours)
        let xAxisMidnightDates = xAxisMidnightDates()
        let xScaleEndDate = renderedXScaleEndDate()
        let xScaleDomain = visibleStartDate ... xScaleEndDate
        // The phone's overview frames the window instead of dimming the rest (`RootHomeMiniChartView`).
        let overlayWindow = usesHomeStyle ? nil : overlayWindowClampedToVisibleRange(visibleRangeEndDate: xScaleEndDate)
        let overlayWindowIsOutsideVisibleRange = usesHomeStyle ? false : self.overlayWindowIsOutsideVisibleRange(visibleRangeEndDate: xScaleEndDate)
        let overlayWindowStartRuleDate = overlayWindowStartEdgeDate(visibleRangeEndDate: xScaleEndDate)
        let overlayWindowEndRuleDate = overlayWindowEndEdgeDate(visibleRangeEndDate: xScaleEndDate)
        let chartAspectRatio = chartType.aspectRatio()
        let chartPadding = chartType.padding()
        let yAxisLineSize = chartType.yAxisLineSize()
        let nowMarkerData = NowMarkerData(insulinLayers: visibleInsulinLayers, baseline: therapyBaseline, therapy: visibleTherapy,
                                          scale: therapyScale, treatments: visibleTreatmentPoints, calibrations: visibleCalibrationPoints,
                                          bloodPressure: visibleBloodPressure, bloodPressureY: bloodPressureY)

        // Swift Charts renders marks in declaration order: guides first, basal and treatments below
        // glucose, then calibration and overlay marks above the plot.
        Chart {
            homeTargetBandMark(xDomain: xScaleDomain)

            // Keep the target behind every other mark, including background annotations.
            if targetValueInMgDl > 0, domain.contains(targetValueInMgDl) {
                RuleMark(y: .value("", targetValueInMgDl))
                    .lineStyle(StrokeStyle(lineWidth: 6))
                    .foregroundStyle(rangePalette.color(.inRange).opacity(0.25))
            }

            ForEach(backgroundBands) { backgroundBand in
                RectangleMark(
                    xStart: .value("Sensor noise start", backgroundBand.startDate),
                    xEnd: .value("Sensor noise end", backgroundBand.endDate),
                    yStart: .value("Sensor noise minimum", domain.lowerBound),
                    yEnd: .value("Sensor noise maximum", domain.upperBound)
                )
                .foregroundStyle(backgroundBand.style.color)
            }

            if chartType != .miniChart {
                ForEach(xAxisMidnightDates, id: \.self) { xAxisMidnightDate in
                    RuleMark(x: .value("Midnight", xAxisMidnightDate))
                        .lineStyle(StrokeStyle(lineWidth: ConstantsGlucoseChartSwiftUI.xAxisMidnightGridLineSize))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.xAxisMidnightGridLineColor)
                }
            }

            // Range threshold guide lines.
            ForEach(yAxisContextValues, id: \.self) { contextValue in
                RuleMark(y: .value("", contextValue))
                    .lineStyle(StrokeStyle(lineWidth: yAxisLineSize))
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.yAxisContextGridLineColor)
            }

            if chartType.yAxisShowUrgentLowHighLines(), domain.contains(urgentLowLimitInMgDl) {
                RuleMark(y: .value("", urgentLowLimitInMgDl))
                    .lineStyle(StrokeStyle(lineWidth: yAxisLineSize, dash: [2 * yAxisLineSize, 6 * yAxisLineSize]))
                    .foregroundStyle(limitLineColor(isUrgent: true))
            }

            if chartType.yAxisShowUrgentLowHighLines(), domain.contains(urgentHighLimitInMgDl) {
                RuleMark(y: .value("", urgentHighLimitInMgDl))
                    .lineStyle(StrokeStyle(lineWidth: yAxisLineSize, dash: [2 * yAxisLineSize, 6 * yAxisLineSize]))
                    .foregroundStyle(limitLineColor(isUrgent: true))
            }

            if domain.contains(lowLimitInMgDl) {
                RuleMark(y: .value("", lowLimitInMgDl))
                    .lineStyle(StrokeStyle(lineWidth: yAxisLineSize, dash: [4 * yAxisLineSize, 3 * yAxisLineSize]))
                    .foregroundStyle(limitLineColor(isUrgent: false))
            }

            if domain.contains(highLimitInMgDl) {
                RuleMark(y: .value("", highLimitInMgDl))
                    .lineStyle(StrokeStyle(lineWidth: yAxisLineSize, dash: [4 * yAxisLineSize, 3 * yAxisLineSize]))
                    .foregroundStyle(limitLineColor(isUrgent: false))
            }

            // Optional AGP background. These marks deliberately do not feed the y-domain above, so
            // the foreground glucose points stay in exactly the same positions when AGP is shown.
            // Values outside the current chart domain are clipped by the chart instead of changing
            // the scale.
            agpBackgroundMarks()

            // Sensor starts, site changes and workouts sit behind the basal band, treatments and glucose.
            if showsTreatments && showsEventMarks && chartType != .miniChart {
                // Downward basal owns the very top, so the marks start below it.
                let marksTop = basalLayout.rendersDownwards ? basalLayout.value(basalValues.max() ?? cachedBasalBaseline) : domain.upperBound
                let marksSpan = marksTop - domain.lowerBound
                eventLineMarks(events: visibleTreatmentPoints.events, top: marksTop, span: marksSpan)
                workoutMarks(workouts: visibleTreatmentPoints.workouts, xDomain: xScaleDomain, top: marksTop, span: marksSpan)
            }

            // add a phantom glucose point at the beginning of the timeline to fix the start point in case there are no glucose values at that time (for instances after starting a new sensor)
            PointMark(x: .value("Time", visibleStartDate),
                      y: .value("BG", 100))
            .symbol(Circle())
            .symbolSize(glucoseCircleDiameter)
            .foregroundStyle(.clear)

            // Therapy fills and outlines sit behind basal in either rendering direction.
            therapyPlotMarks(series: visibleTherapy, scale: therapyScale,
                             opacityMultiplier: !basalValues.isEmpty && !downwardBasal
                                ? ConstantsGlucoseChartSwiftUI.therapyPlotBottomBasalOpacityMultiplier : 1)

            // Experimental: each insulin's activity, stacked along the bottom.
            insulinActivityMarks(layers: visibleInsulinLayers, baseline: therapyBaseline)

            // Experimental: Apple Health steps and heart rate, in the same lane.
            activityMarks(steps: visibleSteps, heartRate: visibleHeartRate, baseline: therapyBaseline)

            // Basal areas/lines and primary treatments are drawn below glucose points.
            //
            // The state manager has already produced scheduled and temporary basal step/fill points,
            // so the view only chooses the mark type and visual style.
            if chartState != nil || suppliedTreatmentPoints != nil {
                ForEach(visibleTreatmentPoints.basalRateFill) { point in
                    AreaMark(x: .value("Time", point.date),
                             yStart: .value("BG", basalLayout.baseline),
                             yEnd: .value("BG", basalLayout.value(point.value)))
                    .interpolationMethod(.stepStart)
                    .foregroundStyle(GlucoseChartTreatmentStyle.basalFillColor)
                }

                ForEach(visibleTreatmentPoints.basalRates) { point in
                    LineMark(x: .value("Time", point.date),
                             y: .value("BG", basalLayout.value(point.value)),
                             series: .value("Series", "tempBasal"))
                    .interpolationMethod(.stepStart)
                    .lineStyle(StrokeStyle(lineWidth: GlucoseChartTreatmentStyle.basalLineWidth))
                    .foregroundStyle(GlucoseChartTreatmentStyle.basalLineColor)
                }

                ForEach(visibleTreatmentPoints.automaticBasalPulses) { pulse in
                    RectangleMark(
                        xStart: .value("Start", pulse.startDate),
                        xEnd: .value("End", pulse.endDate),
                        yStart: .value("BG", basalLayout.baseline),
                        yEnd: .value("BG", basalLayout.value(pulse.value))
                    )
                    .foregroundStyle(GlucoseChartTreatmentStyle.automaticBasalPulseColor)
                }

                ForEach(visibleTreatmentPoints.scheduledBasalRates) { point in
                    LineMark(x: .value("Time", point.date),
                             y: .value("BG", basalLayout.value(point.value)),
                             series: .value("Series", "scheduledBasal"))
                    .interpolationMethod(.stepStart)
                    .lineStyle(StrokeStyle(lineWidth: GlucoseChartTreatmentStyle.scheduledBasalLineWidth, dash: [3, 2]))
                    .foregroundStyle(GlucoseChartTreatmentStyle.scheduledBasalLineColor)
                }

                // Experimental: Apple Health blood pressure, below the dose markers and the glucose line.
                bloodPressureMarks(points: visibleBloodPressure, yValue: bloodPressureY)

                // Note labels sit above basal lines and below dose treatments.
                noteTreatmentMarks(points: visibleTreatmentPoints.notes)

                // Basal injections share the bolus row; draw them first so carbs and boluses stay in front.
                treatmentSymbolMarks(points: visibleTreatmentPoints.basalInjections, systemImage: GlucoseChartTreatmentStyle.basalInjectionSymbol, size: { _ in treatmentSymbolSize() * GlucoseChartTreatmentStyle.basalInjectionScale }, color: GlucoseChartTreatmentStyle.basalInjectionColor, labelPosition: .bottom, xOffset: { basalInjectionOffset($0, boluses: visibleTreatmentPoints.boluses) })
                treatmentSymbolMarks(points: groupedTreatmentPoints(visibleTreatmentPoints.carbs, fractionDigits: 0, idPrefix: "carbs-group"), systemImage: GlucoseChartTreatmentStyle.carbsSymbol, size: carbsSymbolSizing.size, color: GlucoseChartTreatmentStyle.carbsColor, labelPosition: .top, minimumLabelValue: smallCarbTreatmentThreshold)
                treatmentSymbolMarks(points: groupedTreatmentPoints(visibleTreatmentPoints.boluses, fractionDigits: 2, idPrefix: "bolus-group"), systemImage: GlucoseChartTreatmentStyle.bolusSymbol, size: bolusSymbolSizing.size, color: GlucoseChartTreatmentStyle.bolusColor, labelPosition: .bottom, minimumLabelValue: smallBolusTreatmentThreshold)
            }

            // Draw the ring first so neighboring glucose points stay visible when they overlap.
            liveSmoothedReadingMark

            // Extra glucose-like data sets, such as original/raw glucose values, can provide lines, points or bordered points.
            ForEach(additionalBgReadingDataSets.indices, id: \.self) { dataSetIndex in
                let dataSet = additionalBgReadingDataSets[dataSetIndex]

                ForEach(dataSet.bgReadingValues.indices, id: \.self) { valueIndex in
                    if dataSet.showLine, let lineColor = dataSet.lineColor {
                        let bgReadingDate = dataSet.bgReadingDates[valueIndex]
                        let bgReadingValue = dataSet.bgReadingValues[valueIndex]
                        let strokeStyle = StrokeStyle(lineWidth: dataSet.lineWidth, dash: dataSet.dash)

                        LineMark(x: .value("Time", bgReadingDate),
                                 y: .value("BG", bgReadingValue),
                                 series: .value("Series", dataSet.seriesIdentifier))
                        .lineStyle(strokeStyle)
                        .foregroundStyle(lineColor)
                    }
                }
            }

            ForEach(additionalBgReadingDataSets.indices, id: \.self) { dataSetIndex in
                let dataSet = additionalBgReadingDataSets[dataSetIndex]

                ForEach(dataSet.bgReadingValues.indices, id: \.self) { valueIndex in
                    if dataSet.showPoints && dataSet.pointBorderColor == nil {
                        let bgReadingDate = dataSet.bgReadingDates[valueIndex]
                        let bgReadingValue = dataSet.bgReadingValues[valueIndex]
                        let pointColor = dataSet.pointColor ?? dataSet.lineColor ?? .clear

                        PointMark(x: .value("Time", bgReadingDate),
                                  y: .value("BG", bgReadingValue))
                        .symbol(Circle())
                        .symbolSize(glucosePointSymbolSize(scale: dataSet.pointSizeMultiplier))
                        .foregroundStyle(pointColor)
                    }
                }
            }

            // Experimental uncertainty ribbon (Sibionics Adaptive V2), under the readings.
            if usesMainChartYAxisContext, !experimentalPlotData.uncertainty.isEmpty {
                uncertaintyMarks(domain: domain)
            }

            // Main glucose points, or the experimental connected line (main, mini overview,
            // Statistics day, alarm screen, notification and Siri charts, widgets, Live Activity and watch).
            if experimentalPlotData.drawsGlucoseAsLine {
                glucoseLineMarks()
            } else {
                ForEach(bgReadingValues.indices, id: \.self) { index in
                    PointMark(x: .value("Time", bgReadingDates[index]),
                              y: .value("BG", bgReadingValues[index]))
                        .symbol(Circle())
                        .symbolSize(glucosePointSymbolSize())
                        .foregroundStyle(bgColor(bgValueInMgDl: bgReadingValues[index]))
                }
            }

            // Experimental forecast from the newest reading, kept inside the y-domain, over the
            // band of where glucose usually ended up around it.
            if showsPrediction {
                if usesMainChartYAxisContext, experimentalPlotData.predictionRange.count >= 2 {
                    predictionRangeMarks(endDate: experimentalXScaleEndDate, domain: domain)
                }
                predictionMarks(endDate: experimentalXScaleEndDate, domain: domain)
            }

            homeNewestReadingMark()

            // JugglucoNG's cursor: a vertical line at the chosen moment and a ring on its reading.
            if usesMainChartYAxisContext, let cursor = cursorSelection {
                RuleMark(x: .value("Cursor", cursor.date))
                    .lineStyle(StrokeStyle(lineWidth: ConstantsGlucoseChartSwiftUI.cursorLineWidth))
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.cursorLineColor)
                if let mgDl = cursor.mgDl {
                    PointMark(x: .value("Time", cursor.date), y: .value("BG", min(max(mgDl, domain.lowerBound), domain.upperBound)))
                        .symbol {
                            Circle()
                                .fill(cursor.isForecast ? ConstantsGlucoseChartSwiftUI.experimentalPredictionColor : bgColor(bgValueInMgDl: mgDl))
                                .overlay(Circle().stroke(ThemeColor.ink, lineWidth: 2))
                                .frame(width: ConstantsGlucoseChartSwiftUI.cursorRingDiameter, height: ConstantsGlucoseChartSwiftUI.cursorRingDiameter)
                        }
                }
            }

            // Calibration and BG check markers sit above glucose points.
            if chartState != nil || suppliedTreatmentPoints != nil {
                borderedCircleMarks(points: visibleCalibrationPoints, outerColor: GlucoseChartTreatmentStyle.calibrationOuterColor, innerColor: GlucoseChartTreatmentStyle.calibrationInnerColor, outerScale: GlucoseChartTreatmentStyle.calibrationOuterScale, innerScale: GlucoseChartTreatmentStyle.calibrationInnerScale)

                treatmentSymbolMarks(points: visibleTreatmentPoints.bgChecks.filter { domain.contains($0.yValue) }, systemImage: GlucoseChartTreatmentStyle.bgCheckSymbol, size: { _ in treatmentSymbolSize() }, color: GlucoseChartTreatmentStyle.bgCheckInnerColor, labelPosition: nil)
            }

            ForEach(additionalBgReadingDataSets.indices, id: \.self) { dataSetIndex in
                let dataSet = additionalBgReadingDataSets[dataSetIndex]

                ForEach(dataSet.bgReadingValues.indices, id: \.self) { valueIndex in
                    if dataSet.showPoints, let pointBorderColor = dataSet.pointBorderColor, let pointBorderSizeMultiplier = dataSet.pointBorderSizeMultiplier {
                        let bgReadingDate = dataSet.bgReadingDates[valueIndex]
                        let bgReadingValue = dataSet.bgReadingValues[valueIndex]
                        let pointColor = dataSet.pointColor ?? dataSet.lineColor ?? .clear

                        PointMark(x: .value("Time", bgReadingDate),
                                  y: .value("BG", bgReadingValue))
                        .symbol(Circle())
                        .symbolSize(glucosePointSymbolSize(scale: pointBorderSizeMultiplier))
                        .foregroundStyle(pointBorderColor)

                        PointMark(x: .value("Time", bgReadingDate),
                                  y: .value("BG", bgReadingValue))
                        .symbol(Circle())
                        .symbolSize(glucosePointSymbolSize(scale: dataSet.pointSizeMultiplier))
                        .foregroundStyle(pointColor)
                    }
                }
            }

            // Optional overview overlay used by mini charts to show the larger chart's visible time window.
            //
            // This is intentionally data-driven from `chartState` so normal charts ignore it. If the
            // clear window is completely off-screen, the whole plot area is dimmed with no edge bars.
            if overlayWindowIsOutsideVisibleRange {
                RectangleMark(xStart: .value("Overlay start", visibleStartDate),
                              xEnd: .value("Overlay end", xScaleEndDate),
                              yStart: .value("Overlay minimum", domain.lowerBound),
                              yEnd: .value("Overlay maximum", domain.upperBound))
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.overlayWindowShadeColor)

                RectangleMark(xStart: .value("Overlay start", visibleStartDate),
                              xEnd: .value("Overlay end", xScaleEndDate),
                              yStart: .value("Overlay minimum", domain.lowerBound),
                              yEnd: .value("Overlay maximum", domain.upperBound))
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.overlayWindowTintColor)
            } else if let overlayWindow = overlayWindow {
                if visibleStartDate < overlayWindow.startDate {
                    RectangleMark(xStart: .value("Overlay start", visibleStartDate),
                                  xEnd: .value("Overlay window start", overlayWindow.startDate),
                                  yStart: .value("Overlay minimum", domain.lowerBound),
                                  yEnd: .value("Overlay maximum", domain.upperBound))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.overlayWindowShadeColor)

                    RectangleMark(xStart: .value("Overlay start", visibleStartDate),
                                  xEnd: .value("Overlay window start", overlayWindow.startDate),
                                  yStart: .value("Overlay minimum", domain.lowerBound),
                                  yEnd: .value("Overlay maximum", domain.upperBound))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.overlayWindowTintColor)
                }

                if overlayWindow.endDate < xScaleEndDate {
                    RectangleMark(xStart: .value("Overlay window end", overlayWindow.endDate),
                                  xEnd: .value("Overlay end", xScaleEndDate),
                                  yStart: .value("Overlay minimum", domain.lowerBound),
                                  yEnd: .value("Overlay maximum", domain.upperBound))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.overlayWindowShadeColor)

                    RectangleMark(xStart: .value("Overlay window end", overlayWindow.endDate),
                                  xEnd: .value("Overlay end", xScaleEndDate),
                                  yStart: .value("Overlay minimum", domain.lowerBound),
                                  yEnd: .value("Overlay maximum", domain.upperBound))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.overlayWindowTintColor)
                }

                if let overlayWindowStartRuleDate = overlayWindowStartRuleDate {
                    RuleMark(x: .value("Overlay window start", overlayWindowStartRuleDate))
                        .lineStyle(StrokeStyle(lineWidth: ConstantsGlucoseChartSwiftUI.overlayWindowEdgeLineWidth))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.overlayWindowEdgeColor)
                }

                if let overlayWindowEndRuleDate = overlayWindowEndRuleDate {
                    RuleMark(x: .value("Overlay window end", overlayWindowEndRuleDate))
                        .lineStyle(StrokeStyle(lineWidth: ConstantsGlucoseChartSwiftUI.overlayWindowEdgeLineWidth))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.overlayWindowEdgeColor)
                }
            }

            // Mini-chart midnight markers are drawn above the optional inactive-window overlay.
            // This keeps day boundaries readable without needing a second brighter marker pass for
            // the dimmed regions.
            if chartType == .miniChart {
                ForEach(xAxisLabelDates, id: \.self) { xAxisLabelDate in
                    RuleMark(x: .value("Mini-chart midnight", xAxisLabelDate))
                        .lineStyle(StrokeStyle(lineWidth: ConstantsGlucoseChartSwiftUI.miniChartXAxisMidnightLineSize))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.miniChartXAxisMidnightLineColor)
                }
            }

            // add a phantom glucose point five minutes after the end of any BG values to fix the end point
            // we use it to make sure the chart ends "now" even if the last bg reading was some time ago
            // it also serves to make sure the last chartpoint circle isn't cut off by the y-axis
            PointMark(x: .value("Time", visibleEndDate.addingTimeInterval(5 * 60)),
                      y: .value("BG", 100))
            .symbol(Circle())
            .symbolSize(glucoseCircleDiameter)
            .foregroundStyle(.clear)
        }
        .chartXAxis {
            AxisMarks(values: xAxisLabelDates) {
                if let value = $0.as(Date.self) {
                    if chartType.xAxisShowLabels() {
                        AxisValueLabel {
                            let shouldHideLabel = abs(visibleEndDate.distance(to: value)) < ConstantsGlucoseChartSwiftUI.xAxisLabelFirstClippingInMinutes || abs(visibleStartDate.distance(to: value)) < ConstantsGlucoseChartSwiftUI.xAxisLabelLastClippingInMinutes ? true : false

                            Text(xAxisLabelText(for: value))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .opacity(shouldHideLabel ? 0 : 1)
                                .foregroundStyle(ConstantsGlucoseChartSwiftUI.xAxisLabelColor)
                                .font(.footnote)
                                .monospacedDigit()
                                .frame(width: ConstantsGlucoseChartSwiftUI.xAxisLabelWidth, alignment: .center)
                                .offset(x: chartType.xAxisLabelOffsetX(), y: chartType.xAxisLabelOffsetY())
                        }
                    }

                    if chartType != .miniChart {
                        AxisGridLine()
                            .foregroundStyle(xAxisGridLineColor)
                    }
                }
            }
        }
        .chartYAxis {
            if !yAxisContextMarks.labeledValues.isEmpty {
                AxisMarks(values: yAxisContextMarks.labeledValues) {
                    if let value = $0.as(Double.self) {
                        AxisValueLabel {
                            yAxisLabel(value: value, style: .dimmed)
                        }
                    }
                }
            }

            AxisMarks(values: [lowLimitInMgDl, highLimitInMgDl]) {
                if let value = $0.as(Double.self) {
                    AxisValueLabel {
                        yAxisLabel(value: value, style: .objective)
                    }
                }
            }

            if chartType.yAxisShowUrgentLowHighLines() {
                AxisMarks(values: [urgentLowLimitInMgDl, urgentHighLimitInMgDl]) {
                    if let value = $0.as(Double.self) {
                        AxisValueLabel {
                            yAxisLabel(value: value, style: .secondaryObjective)
                        }
                    }
                }
            }
        }
        .if(chartType.frame()) { view in
            view.frame(width: chartWidth, height: chartHeight)
        }
        .if(chartAspectRatio.enable && !overrideChartHeightWasPassed) { view in
            view.aspectRatio(chartAspectRatio.aspectRatio, contentMode: chartAspectRatio.contentMode)
        }
        .if(overrideChartHeightWasPassed) { view in
            view
                .frame(maxWidth: .infinity)
                .frame(height: chartHeight)
        }
        .if(chartPadding.enable) { view in
            view.padding(chartPadding.padding)
        }
        .chartYAxis(chartType.yAxisShowLabels())
        .chartXScale(domain: xScaleDomain)
        .chartYScale(domain: domain)
        .chartOverlay { chartProxy in
            GeometryReader { geometryProxy in
                if usesMainChartYAxisContext, let plotRect = plotArea(of: chartProxy, in: geometryProxy) {
                    let _ = reportCursorGeometry(plotRect: plotRect, in: geometryProxy, xDomain: xScaleDomain, yDomain: domain)
                    let labels = homeLabels(plotRect: plotRect, xDomain: xScaleDomain, yDomain: domain)
                    if usesHomeStyle {
                        homeLabelsOverlay(labels, overlaySize: geometryProxy.size)
                    } else {
                        mainChartPlotBorder(plotRect: plotRect, overlaySize: geometryProxy.size)
                        if showsExtremes {
                            extremeMarkers(plotRect: plotRect, overlaySize: geometryProxy.size, xDomain: xScaleDomain, yDomain: domain)
                        }
                    }
                    nowMarkerOverlay(plotRect: plotRect, xDomain: xScaleDomain, yDomain: domain, data: nowMarkerData,
                                     labels: labels.map(\.frame))
                    if let draftMarkerContent, let x = draftMarkerX(plotRect: plotRect, xDomain: xScaleDomain, yDomain: domain) {
                        draftMarkerContent(plotRect, x)
                    }
                }
            }
        }
        .modifier(ChartBackgroundModifier(chartType: chartType))
        .clipShape(RoundedRectangle(cornerRadius: chartType.cornerRadius()))
        .onAppear {
            guard usesMainChartYAxisContext else { return }

            resetRetainedYAxisMaximum(to: calculatedMaximumDomainValue)
        }
        .onCompatibleChange(of: calculatedMaximumDomainValue) { newMaximum in
            guard usesMainChartYAxisContext else { return }

            retainYAxisMaximum(newMaximum)
            // Cached chart data can arrive after scrolling stops. Restarting the idle period for
            // every candidate change prevents an older pending reset from superseding newer data.
            scheduleYAxisAutoReset(to: newMaximum)
        }
        .onCompatibleChange(of: visibleEndDate) { _ in
            guard usesMainChartYAxisContext else { return }

            retainYAxisMaximum(calculatedMaximumDomainValue)
            scheduleYAxisAutoReset(to: calculatedMaximumDomainValue)
        }
        .onCompatibleChange(of: renderBasalDownwards) { _ in
            guard usesMainChartYAxisContext else { return }

            resetRetainedYAxisMaximum(to: calculatedMaximumDomainValue)
        }
        .onCompatibleChange(of: mainChartYAxisResetRevision) { _ in
            guard usesMainChartYAxisContext else { return }

            resetRetainedYAxisMaximum(to: calculatedMaximumDomainValue)
        }
        .onDisappear {
            yAxisState.cancel()
        }
    }

    private func retainYAxisMaximum(_ maximumInMgDl: Double) {
        var retentionState = yAxisRetentionState
        retentionState.retain(maximumInMgDl: maximumInMgDl)
        yAxisState.value = retentionState
    }

    private func resetRetainedYAxisMaximum(to maximumInMgDl: Double) {
        yAxisState.cancel()

        var retentionState = yAxisRetentionState
        retentionState.reset(to: maximumInMgDl)
        yAxisState.value = retentionState
    }

    private func scheduleYAxisAutoReset(to maximumInMgDl: Double) {
        // Queue only the target value. Capturing this view here retained earlier work items and
        // caused recursive destruction to overflow the main-thread stack in TestFlight build 4240.
        var target = GlucoseChartYAxisRetentionState()
        target.reset(to: maximumInMgDl)
        yAxisState.schedule(target, after: ConstantsHomeView.mainChartYAxisAutoResetDelay)
    }

    /// What the line at "now" and the capsules beside it are placed by.
    private struct NowMarkerData {
        let insulinLayers: [GlucoseChartExperimentalPlots.InsulinLayer]
        let baseline: Double
        let therapy: TherapyChartSeries
        let scale: TherapyChartScale
        let treatments: GlucoseChartTreatmentPoints
        let calibrations: [GlucoseChartPoint]
        let bloodPressure: [GlucoseChartExperimentalPlots.BloodPressurePoint]
        let bloodPressureY: Double
    }

    /// The window ends where the chart was last moved to, so an entry dated now may lie a little after it.
    private func draftMarkerX(plotRect: CGRect, xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) -> CGFloat? {
        guard let date = draftMarkerDate, date >= xDomain.lowerBound,
              date <= xDomain.upperBound.addingTimeInterval(GlucoseChartNowMarker.draftTolerance) else { return nil }
        let mapping = GlucoseChartCursorGeometry()
        mapping.update(plotRect: plotRect, xDomain: xDomain, yDomain: yDomain)
        return mapping.x(for: min(date, xDomain.upperBound))
    }

    @ViewBuilder private func nowMarkerOverlay(plotRect: CGRect, xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>,
                                               data: NowMarkerData, labels: [CGRect]) -> some View {
        if let nowMarkerDate, let nowMarkerContent {
            nowMarkerContent(nowMarkerGeometry(at: nowMarkerDate, plotRect: plotRect, xDomain: xDomain, yDomain: yDomain, data: data,
                                               labels: labels))
        }
    }

    /// xDrip's IOB or COB curve at `date`.
    private func curveValue(at date: Date, on points: [TherapyChartPoint]) -> Double? {
        GlucoseChartNowMarker.value(at: date, on: points.map {
            GlucoseChartNowMarker.CurvePoint(date: $0.date, value: $0.amount, segment: $0.segment)
        })
    }

    private func nowMarkerGeometry(at date: Date, plotRect: CGRect, xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>,
                                   data: NowMarkerData, labels: [CGRect]) -> GlucoseChartNowMarker.Geometry {
        let mapping = GlucoseChartCursorGeometry()
        mapping.update(plotRect: plotRect, xDomain: xDomain, yDomain: yDomain)
        func point(_ date: Date, _ mgDl: Double) -> CGPoint? {
            guard let x = mapping.x(for: date), let y = mapping.y(forMgDl: mgDl) else { return nil }
            return CGPoint(x: x, y: y)
        }

        // Where the curves cross the line.
        var insulinY: CGFloat?
        if !data.insulinLayers.isEmpty {
            // The layers are stacked, so the highest top is the whole activity.
            let rates: [Double] = data.insulinLayers.compactMap { layer in
                let curve = layer.points.map { GlucoseChartNowMarker.CurvePoint(date: $0.date, value: $0.top) }
                return GlucoseChartNowMarker.value(at: date, on: curve)
            }
            if let rate = rates.max() {
                insulinY = mapping.y(forMgDl: insulinActivityY(layers: data.insulinLayers, baseline: data.baseline)(rate))
            }
        } else if let units = curveValue(at: date, on: data.therapy.iob) {
            insulinY = mapping.y(forMgDl: data.scale.glucoseValue(amount: units, isIOB: true))
        }
        var carbsY: CGFloat?
        if let grams = curveValue(at: date, on: data.therapy.cob), grams > 0.05 {
            carbsY = mapping.y(forMgDl: data.scale.glucoseValue(amount: grams, isIOB: false))
        }

        // What the capsules must not cover: the readings, the forecast and the markers with their labels.
        var obstacles: [CGRect] = labels
        func keep(_ point: CGPoint?, _ left: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            guard let point else { return }
            obstacles.append(CGRect(x: point.x - left, y: point.y - top, width: width, height: height))
        }
        for (date, mgDl) in zip(bgReadingDates, bgReadingValues) { keep(point(date, mgDl), 4, 4, 8, 8) }
        if showsPrediction {
            for forecast in experimentalPlotData.predictionPoints(until: xDomain.upperBound) { keep(point(forecast.date, forecast.mgDl), 3, 3, 6, 6) }
        }
        for carbs in data.treatments.carbs { keep(point(carbs.date, carbs.yValue), 16, 32, 32, 48) }
        for bolus in data.treatments.boluses { keep(point(bolus.date, bolus.yValue), 16, 16, 32, 48) }
        for injection in data.treatments.basalInjections { keep(point(injection.date, injection.yValue), 15, 15, 30, 30) }
        for check in data.treatments.bgChecks { keep(point(check.date, check.yValue), 11, 11, 22, 22) }
        for note in data.treatments.notes { keep(point(note.date, note.yValue), 10, 100, 20, 110) }
        for calibration in data.calibrations { keep(point(calibration.date, calibration.value), 10, 10, 20, 20) }
        for measurement in data.bloodPressure { keep(point(measurement.date, data.bloodPressureY), 24, 12, 48, 24) }

        // On the phone's Home the values stand beside the line, so the left edge is free.
        let hasValueColumn = showsExtremes && !usesHomeStyle
        return GlucoseChartNowMarker.Geometry(plot: plotRect, anchorX: mapping.x(for: date) ?? plotRect.maxX, insulinY: insulinY,
                                              carbsY: carbsY, obstacles: obstacles,
                                              minimumX: plotRect.minX + (hasValueColumn ? GlucoseChartExtremes.columnWidth : GlucoseChartNowMarker.gap))
    }

    /// The highest and lowest reading of the window, drawn over the plot: each value at the left edge, with a dashed
    /// line to its reading.
    private func extremeMarkers(plotRect: CGRect, overlaySize: CGSize, xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) -> some View {
        let text: (Double) -> String = { $0.mgDlToMmolAndToString(mgDl: isMgDl) }
        let marks = GlucoseChartExtremes.marks(values: bgReadingValues, dates: bgReadingDates, text: text)
        let geometry = GlucoseChartCursorGeometry()
        geometry.update(plotRect: plotRect, xDomain: xDomain, yDomain: yDomain)
        let anchors = marks.compactMap { mark -> GlucoseChartExtremes.Anchor? in
            guard let x = geometry.x(for: mark.date), let y = geometry.y(forMgDl: mark.mgDl) else { return nil }
            return GlucoseChartExtremes.Anchor(kind: mark.kind, point: CGPoint(x: x, y: y),
                                               labelWidth: GlucoseChartExtremes.labelWidth(of: text(mark.mgDl)))
        }
        let placements = GlucoseChartExtremes.placements(anchors, plot: plotRect)

        return ZStack(alignment: .topLeading) {
            // Lines first, so that a value covers a line that passes under it.
            ForEach(placements, id: \.kind) { placement in
                if let line = placement.line {
                    Path { path in
                        path.move(to: CGPoint(x: line.lowerBound, y: placement.lineY))
                        path.addLine(to: CGPoint(x: line.upperBound, y: placement.lineY))
                    }
                    .stroke(ConstantsGlucoseChartSwiftUI.extremeLineColor,
                            style: StrokeStyle(lineWidth: ConstantsGlucoseChartSwiftUI.extremeLineWidth,
                                               dash: ConstantsGlucoseChartSwiftUI.extremeLineDash))
                }
            }
            ForEach(marks, id: \.kind) { mark in
                if let placement = placements.first(where: { $0.kind == mark.kind }) {
                    Text(text(mark.mgDl))
                        .font(.system(size: GlucoseChartExtremes.fontSize, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.extremeLabelColor)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: placement.label.width, height: placement.label.height)
                        .background(ConstantsGlucoseChartSwiftUI.extremeLabelBackgroundColor, in: RoundedRectangle(cornerRadius: 4))
                        .offset(x: placement.label.minX, y: placement.label.minY)
                        .accessibilityLabel(mark.kind == .highest ? ExperimentalChartTexts.highest : ExperimentalChartTexts.lowest)
                        .accessibilityValue(text(mark.mgDl))
                }
            }
        }
        .frame(width: overlaySize.width, height: overlaySize.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    // MARK: - Chart Mark Helpers

    private func glucosePointSymbolSize(scale: Double = 1.0) -> Double {
        // Glucy scales the diameter, and the symbol size is an area.
        let dotScale = usesMainChartYAxisContext ? glucoseDotScale : 1
        return glucoseCircleDiameter * scale * ConstantsGlucoseChartSwiftUI.glucosePointSymbolSizeMultiplier * dotScale * dotScale
    }

    @ChartContentBuilder
    private var liveSmoothedReadingMark: some ChartContent {
        if let date = chartState?.liveSmoothedReadingDate, let index = bgReadingDates.lastIndex(of: date) {
            let strokeWidth: CGFloat = 2.5
            let gap: CGFloat = 1
            // Charts uses symbol area. Size the ring from the dot diameter to preserve the gap as the chart zooms.
            let dotDiameter = CGFloat(sqrt(4 * glucosePointSymbolSize() / .pi))
            let ringDiameter = dotDiameter + 2 * (gap + strokeWidth)
            PointMark(x: .value("Time", date), y: .value("BG", bgReadingValues[index]))
                .symbol {
                    Circle()
                        .strokeBorder(ThemeColor.ink.opacity(0.96), lineWidth: strokeWidth)
                        .frame(width: ringDiameter, height: ringDiameter)
                }
        }
    }

    private func mainChartPlotBorder(plotRect: CGRect, overlaySize: CGSize) -> some View {
        let lineInset = ConstantsGlucoseChartSwiftUI.chartPlotBorderLineWidth / 2
        let trailingXPosition = plotRect.maxX - lineInset
        let bottomYPosition = plotRect.maxY - lineInset

        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(ConstantsGlucoseChartSwiftUI.chartPlotBorderColor)
                .frame(width: ConstantsGlucoseChartSwiftUI.chartPlotBorderLineWidth, height: plotRect.height)
                .offset(x: trailingXPosition, y: plotRect.minY)

            Rectangle()
                .fill(ConstantsGlucoseChartSwiftUI.chartPlotBorderColor)
                .frame(width: plotRect.width, height: ConstantsGlucoseChartSwiftUI.chartPlotBorderLineWidth)
                .offset(x: plotRect.minX, y: bottomYPosition)
        }
        .frame(width: overlaySize.width, height: overlaySize.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private var usesNoteSymbolOverlay: Bool {
        if #available(iOS 27.0, watchOS 27.0, *) { return true }
        return false
    }

    @ChartContentBuilder
    private func noteTreatmentMarks(points: [GlucoseChartTreatmentPoint]) -> some ChartContent {
        // Use the runtime version, including when a newer Xcode builds for older devices.
        // Keep the original note annotations below OS 27 rather than relying on overlays
        // outside an empty symbol. OS 27 needs the overlay to avoid displaced annotations.
        if chartState == nil {
            // The watch chart has no room for vertical note text.
            treatmentSymbolMarks(points: points, systemImage: GlucoseChartTreatmentStyle.noteSymbol, size: { _ in treatmentSymbolSize() }, color: GlucoseChartTreatmentStyle.noteColor, labelPosition: nil)
        } else if usesNoteSymbolOverlay {
            treatmentSymbolMarks(points: points, systemImage: nil, size: { _ in 0 }, color: GlucoseChartTreatmentStyle.noteColor, labelPosition: .top, verticalLabel: true)
        } else {
            ForEach(points) { point in
                PointMark(x: .value("Time", point.date), y: .value("BG", point.yValue))
                    .symbol { Color.clear.frame(width: 0, height: 0) }
                    .annotation(position: .top) {
                        if let label = point.label {
                            verticalTreatmentLabel(label)
                        }
                    }
            }
        }
    }

    private func verticalTreatmentLabel(_ label: String) -> some View {
        // The leading arrow points down toward the reading after rotation.
        VerticalChartLabelLayout {
            treatmentLabel("← \(label)", fontSize: GlucoseChartTreatmentStyle.noteLabelFontSize, color: Color(.colorSecondary))
                .fixedSize()
                .rotationEffect(.degrees(-90))
        }
        .padding(.bottom, GlucoseChartTreatmentStyle.noteLabelExtraSpacing)
    }

    /// Keep labels in the symbol's coordinate space. With the iOS 27 SDK, Charts annotations
    /// on custom symbols can be displaced from the mark. An overlay preserves the symbol's
    /// size and data position while anchoring the label to its actual top or bottom edge.
    /// Boluses and carbs pass their own label thresholds; values equal to the threshold remain visible.
    private func treatmentSymbolMarks(points: [GlucoseChartTreatmentPoint], systemImage: String?, size: @escaping (Double) -> Double, color: Color, labelPosition: VerticalAlignment?, verticalLabel: Bool = false, minimumLabelValue: Double? = nil, xOffset: @escaping (GlucoseChartTreatmentPoint) -> Double = { _ in 0 }) -> some ChartContent {
        ForEach(points) { point in
            PointMark(x: .value("Time", point.date), y: .value("BG", point.yValue))
                .symbol {
                    Group {
                        if let systemImage {
                            // Smaller markers on the watch chart, which has no cached state.
                            ChartTreatmentSymbol(systemImage: systemImage, size: size(point.treatmentValue) * (chartState == nil ? 0.75 : 1), color: color)
                        } else {
                            // A zero-size anchor places note labels directly above the glucose value.
                            Color.clear.frame(width: 0, height: 0)
                        }
                    }
                    .overlay(alignment: labelPosition == .bottom ? .bottom : .top) {
                        if let labelPosition, let label = point.label,
                           minimumLabelValue.map({ !(point.treatmentValue < $0) }) ?? true {
                            Group {
                                if verticalLabel {
                                    verticalTreatmentLabel(label)
                                } else {
                                    treatmentLabel(label)
                                }
                            }
                            .fixedSize()
                            // Place the label outside the symbol without enlarging its layout bounds.
                            .frame(height: 0, alignment: labelPosition == .bottom ? .top : .bottom)
                            .offset(y: labelPosition == .bottom ? 4 : -4)
                        }
                    }
                    .offset(x: xOffset(point))
                }
        }
    }

    /// JugglucoNG groups journal markers that would overlap: doses of one kind closer together than
    /// a marker's width become one marker at the newest of them, labelled with their total and count
    /// ("7.5 ×3"). Only the main chart groups; the total also sets the marker's size.
    private func groupedTreatmentPoints(_ points: [GlucoseChartTreatmentPoint], fractionDigits: Int, idPrefix: String) -> [GlucoseChartTreatmentPoint] {
        guard usesMainChartYAxisContext || suppliedTreatmentPoints != nil, points.count > 1 else { return points }
        let pointsPerSecond = chartWidth / max(visibleEndDate.timeIntervalSince(visibleStartDate), 60)
        return GlucoseChartExperimentalPlots.grouped(points, minimumSeconds: GlucoseChartExperimentalPlots.markerGroupingWidth / max(pointsPerSecond, 0.000001),
                                                     fractionDigits: fractionDigits, idPrefix: idPrefix)
    }

    /// Moves a basal injection sideways when a bolus marker on the same row would cover it,
    /// so the two insulins sit side by side: before the bolus when injected earlier, else after it.
    private func basalInjectionOffset(_ point: GlucoseChartTreatmentPoint, boluses: [GlucoseChartTreatmentPoint]) -> Double {
        guard let nearest = boluses.min(by: { abs($0.date.timeIntervalSince(point.date)) < abs($1.date.timeIntervalSince(point.date)) }) else { return 0 }
        let pointsPerSecond = chartWidth / max(visibleEndDate.timeIntervalSince(visibleStartDate), 60)
        let basalSize = treatmentSymbolSize() * GlucoseChartTreatmentStyle.basalInjectionScale
        let gap = (bolusSymbolSizing.size(for: nearest.treatmentValue) + basalSize) / 2 + 2
        let distance = point.date.timeIntervalSince(nearest.date) * pointsPerSecond
        guard abs(distance) < gap else { return 0 }
        return (distance < 0 ? -gap : gap) - distance
    }

    /// Resolve marker ranges at render time so cached treatments respond immediately to scale changes.
    private var bolusSymbolSizing: GlucoseChartTreatmentSizeRange {
        useSmallDoseTreatmentScale ? GlucoseChartTreatmentStyle.smallDoseBolusSymbolSizing : GlucoseChartTreatmentStyle.bolusSymbolSizing
    }

    private var carbsSymbolSizing: GlucoseChartTreatmentSizeRange {
        useSmallDoseTreatmentScale ? GlucoseChartTreatmentStyle.smallDoseCarbsSymbolSizing : GlucoseChartTreatmentStyle.carbsSymbolSizing
    }

    /// Basal injection and BG check symbols follow the visible time range.
    /// Bolus and carb sizes depend only on the entered amount.
    private func treatmentSymbolSize() -> Double {
        switch hoursToShow {
        case 0...3:
            return GlucoseChartTreatmentStyle.treatmentSymbolSize3h
        case 3...8:
            return GlucoseChartTreatmentStyle.treatmentSymbolSize6h
        case 8...16:
            return GlucoseChartTreatmentStyle.treatmentSymbolSize12h
        default:
            return GlucoseChartTreatmentStyle.treatmentSymbolSize24h
        }
    }

    @ChartContentBuilder private func agpBackgroundMarks() -> some ChartContent {
        // draw the widest band first, then the inner band, then the median line
        // the glucose points are drawn afterwards so they stay as the main foreground data
        ForEach(agpBackgroundPoints) { point in
            AreaMark(x: .value("Time", point.date),
                     yStart: .value("AGP P5", point.p5MgDl),
                     yEnd: .value("AGP P95", point.p95MgDl),
                     series: .value("Series", "AGP 5-95%"))
            .interpolationMethod(.linear)
            .foregroundStyle(ConstantsGlucoseChartSwiftUI.agpOuterBand)
            .opacity(agpBackgroundOpacityMultiplier)
        }

        ForEach(agpBackgroundPoints) { point in
            AreaMark(x: .value("Time", point.date),
                     yStart: .value("AGP P25", point.p25MgDl),
                     yEnd: .value("AGP P75", point.p75MgDl),
                     series: .value("Series", "AGP 25-75%"))
            .interpolationMethod(.linear)
            .foregroundStyle(ConstantsGlucoseChartSwiftUI.agpInnerBand)
            .opacity(agpBackgroundOpacityMultiplier)
        }

        ForEach(agpBackgroundPoints) { point in
            LineMark(x: .value("Time", point.date),
                     y: .value("AGP median", point.medianMgDl),
                     series: .value("Series", "AGP median"))
            .interpolationMethod(.linear)
            .lineStyle(StrokeStyle(lineWidth: ConstantsGlucoseChartSwiftUI.agpMedianLineWidth))
            .foregroundStyle(ConstantsGlucoseChartSwiftUI.agpMedian)
            .opacity(agpBackgroundOpacityMultiplier)
        }
    }

    private func borderedCircleMarks(points: [GlucoseChartPoint], outerColor: Color, innerColor: Color, outerScale: Double, innerScale: Double) -> some ChartContent {
        ForEach(points) { point in
            PointMark(x: .value("Time", point.date),
                      y: .value("BG", point.value))
            .symbol(Circle())
            .symbolSize(glucoseCircleDiameter * outerScale)
            .foregroundStyle(outerColor)

            PointMark(x: .value("Time", point.date),
                      y: .value("BG", point.value))
            .symbol(Circle())
            .symbolSize(glucoseCircleDiameter * innerScale)
            .foregroundStyle(innerColor)
        }
    }

    private func treatmentLabel(_ label: String, fontSize: Double = GlucoseChartTreatmentStyle.treatmentLabelFontSize, color: Color = GlucoseChartTreatmentStyle.treatmentLabelFontColor) -> some View {
        Text(" \(label) ")
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(color)
            .background(GlucoseChartTreatmentStyle.treatmentLabelBackgroundColor)
    }
}

// MARK: - Visible Treatment Filtering

private extension GlucoseChartTreatmentPoints {

    /// Returns only points visible in the current chart window.
    ///
    /// Most markers can be filtered directly. Basal step series need synthetic edge points because
    /// the previous segment may have started before the visible start date or continue after the
    /// visible end date. Without this, the continuous basal graph clips at the chart edges.
    func filter(from startDate: Date, to endDate: Date) -> GlucoseChartTreatmentPoints {
        GlucoseChartTreatmentPoints(
            boluses: boluses.filter { $0.date >= startDate && $0.date <= endDate },
            basalInjections: basalInjections.filter { $0.date >= startDate && $0.date <= endDate },
            carbs: carbs.filter { $0.date >= startDate && $0.date <= endDate },
            bgChecks: bgChecks.filter { $0.date >= startDate && $0.date <= endDate },
            notes: notes.filter { $0.date >= startDate && $0.date <= endDate },
            scheduledBasalRates: scheduledBasalRates.visibleStepPoints(from: startDate, to: endDate, idPrefix: "visible-scheduled-basal"),
            basalRates: basalRates.visibleStepPoints(from: startDate, to: endDate, idPrefix: "visible-temp-basal"),
            basalRateFill: basalRateFill.visibleStepPoints(from: startDate, to: endDate, idPrefix: "visible-temp-basal-fill"),
            automaticBasalPulses: automaticBasalPulses.filter { $0.endDate >= startDate && $0.startDate <= endDate },
            workouts: GlucoseChartEventMarks.visible(workouts, from: startDate, to: endDate),
            events: events.filter { $0.date >= startDate && $0.date <= endDate }
        )
    }

    var nonBasalRenderableValues: [Double] {
        // Append each series explicitly. A long chain of overloaded array additions becomes
        // expensive for the Swift type checker as new treatment series are added.
        var values = boluses.map { $0.yValue }
        values.append(contentsOf: basalInjections.map { $0.yValue })
        values.append(contentsOf: carbs.map { $0.yValue })
        values.append(contentsOf: bgChecks.filter(\.includesInYAxis).map { $0.yValue })
        values.append(contentsOf: notes.map { $0.yValue })
        return values
    }

    var basalRenderableValues: [Double] {
        var values = scheduledBasalRates.map { $0.value }
        values.append(contentsOf: basalRates.map { $0.value })
        values.append(contentsOf: basalRateFill.map { $0.value })
        values.append(contentsOf: automaticBasalPulses.map { $0.value })
        return values
    }

}

// MARK: - Visible Step Series Edges

extension Array where Element == GlucoseChartPoint {

    /// Adds synthetic start/end edge points so step lines remain continuous when a visible range cuts through a basal segment.
    ///
    /// Applied at visible-filter time so the cached basal series can be wider than the chart without
    /// losing the first or last visible horizontal segment.
    func visibleStepPoints(from startDate: Date, to endDate: Date, idPrefix: String) -> [GlucoseChartPoint] {
        guard startDate < endDate, !isEmpty else { return [] }

        var visiblePoints = [GlucoseChartPoint]()
        // Equal-time step points must retain their original previous-rate then new-rate order.
        // Reversing that pair changes the rendered basal value while scrolling the same range.
        let points = enumerated().sorted { lhs, rhs in
            lhs.element.date == rhs.element.date
                ? lhs.offset < rhs.offset
                : lhs.element.date < rhs.element.date
        }.map(\.element)

        if let startPoint = points.last(where: { $0.date <= startDate }) {
            visiblePoints.append(GlucoseChartPoint(date: startDate, value: startPoint.value, idPrefix: "\(idPrefix)-start"))
        }

        visiblePoints.append(contentsOf: points.filter { $0.date > startDate && $0.date < endDate })

        if let endPoint = points.last(where: { $0.date <= endDate }) {
            visiblePoints.append(GlucoseChartPoint(date: endDate, value: endPoint.value, idPrefix: "\(idPrefix)-end"))
        }

        return visiblePoints
    }

}

/// Swap the label's layout dimensions to match its rotation. SwiftUI rotation alone changes
/// drawing but not layout, which would leave the annotation anchored by its unrotated width.
/// This uses the text's intrinsic size without geometry readers or state-driven measurement.
private struct VerticalChartLabelLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let label = subviews.first else { return .zero }
        let size = label.sizeThatFits(.unspecified)
        return CGSize(width: size.height, height: size.width)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified)
    }
}

/// Reusable SF Symbol marker with a subtle black edge for contrast over chart data.
///
/// A single centred shadow gives a soft halo without duplicating the symbol in several directions.
/// Keep the effect on treatment markers only, rather than the much denser glucose point series.
/// This view has no state or geometry measurement, and the halo does not change marker placement.
private struct ChartTreatmentSymbol: View {
    let systemImage: String
    let size: Double
    let color: Color

    var body: some View {
        Image(systemName: systemImage)
            .resizable()
            .scaledToFit()
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .shadow(color: ThemeColor.background, radius: GlucoseChartTreatmentStyle.symbolHaloRadius, x: 0, y: 0)
    }
}

// MARK: - Compatibility

private extension View {

    /// Uses the modern change handler while preserving targets that still support iOS 16.
    @ViewBuilder
    func onCompatibleChange<Value: Equatable>(
        of value: Value,
        perform action: @escaping (Value) -> Void
    ) -> some View {
        if #available(iOS 17.0, watchOS 10.0, *) {
            onChange(of: value) { _, newValue in
                action(newValue)
            }
        } else {
            onChange(of: value, perform: action)
        }
    }

}

// MARK: - Background

// apply a view modifier so that we can correctly show the chart views when displayed as a widget
// this ensures that the widgets can be displayed in tinted or clear styles (in iOS26)
private struct ChartBackgroundModifier: ViewModifier {
    let chartType: GlucoseChartType

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            if chartType == .miniChart {
                content
                    .background(chartType.backgroundColor())
                    .containerBackground(.clear, for: .widget)
            } else {
                content.containerBackground(.clear, for: .widget)
            }
        } else {
            content.background(chartType.backgroundColor())
        }
    }
}

// MARK: - Experimental plots

/// Experimental overlays for the main chart: the glucose forecast, each insulin's activity and
/// the connected glucose line. Values are prepared by the app; this file is shared with the
/// extensions, which never set them.
struct GlucoseChartExperimentalPlots {
    struct PredictionPoint: Identifiable, Equatable {
        let date: Date
        let mgDl: Double
        var id: TimeInterval { date.timeIntervalSince1970 }
    }

    /// One sample of an insulin layer, in units per hour: `top` includes the layers below.
    struct InsulinPoint: Identifiable {
        let date: Date
        let bottom: Double
        let top: Double
        /// Units of this insulin still to act at `date`.
        var onBoard: Double = 0
        var id: TimeInterval { date.timeIntervalSince1970 }
    }

    struct InsulinLayer: Identifiable {
        let id: String
        let name: String
        let color: Color
        let points: [InsulinPoint]
        /// Rapid, regular and NPH insulins make up IOB; basal and premixed ones are shown apart.
        var countsTowardIOB = true
    }

    /// What one insulin still has to deliver at a moment.
    struct OnBoard: Identifiable {
        let id: String
        let name: String
        let color: Color
        let countsTowardIOB: Bool
        let units: Double
        /// When its last dose stops acting; nil where only the amount is known.
        var activeUntil: Date?
        /// JugglucoNG eIOB: the units weighted by how hard the doses act now.
        var effectiveUnits: Double = 0
    }

    /// Apple Health steps in one bucket of the chart's window.
    struct StepBucket: Identifiable, Equatable {
        let start: Date
        let end: Date
        let steps: Double
        var id: TimeInterval { start.timeIntervalSince1970 }
        /// Steps per minute, so buckets of different widths share one scale.
        var perMinute: Double { steps / max(end.timeIntervalSince(start) / 60, 1) }
    }

    /// Apple Health heart rate averaged over one bucket, at the bucket's middle.
    struct HeartRatePoint: Identifiable, Equatable {
        let date: Date
        let bpm: Double
        /// Half the bucket's width: the heart rate holds for that long either side of `date`.
        let halfWidth: TimeInterval
        var id: TimeInterval { date.timeIntervalSince1970 }
    }

    struct HeartRateRun: Identifiable {
        let id: Int
        let points: [HeartRatePoint]
    }

    /// An Apple Health blood pressure measurement, or several taken too close together to draw apart.
    struct BloodPressurePoint: Identifiable, Equatable {
        let id: String
        let date: Date
        let systolic: Int
        let diastolic: Int
        var pulse: Int?
        /// Measurements the marker stands for.
        var count = 1
        var label: String { count > 1 ? "\(systolic)/\(diastolic) ×\(count)" : "\(systolic)/\(diastolic)" }
    }

    static var bloodPressureTitle: String {
        NSLocalizedString("experimental.healthActivity.bloodPressure", tableName: "SettingsViews", bundle: .main,
                          value: "Blood pressure", comment: "Title of blood pressure measurements")
    }

    /// Blood pressure markers closer than this many points are drawn as one: room for "124/80".
    static let bloodPressureGroupingWidth: Double = 44

    /// Merges measurements less than `minimumSeconds` after the first of their group into the newest one.
    static func groupedBloodPressure(_ points: [BloodPressurePoint], minimumSeconds: TimeInterval) -> [BloodPressurePoint] {
        var result: [BloodPressurePoint] = []
        var group: [BloodPressurePoint] = []
        func close() {
            guard var newest = group.last else { return }
            newest.count = group.count
            result.append(newest)
            group = []
        }
        for point in points.sorted(by: { $0.date < $1.date }) {
            if let first = group.first, point.date.timeIntervalSince(first.date) >= minimumSeconds { close() }
            group.append(point)
        }
        close()
        return result
    }

    /// Splits heart-rate points into runs. A gap of more than `gapBuckets` bucket widths breaks the line, so a
    /// stretch with no heart rate (the watch was off) is not drawn as a smooth change.
    static func heartRateRuns(_ points: [HeartRatePoint], gapBuckets: Double) -> [HeartRateRun] {
        var runs: [HeartRateRun] = []
        var current: [HeartRatePoint] = []
        for point in points.filter({ $0.bpm.isFinite }).sorted(by: { $0.date < $1.date }) {
            if let last = current.last, point.date.timeIntervalSince(last.date) > (last.halfWidth + point.halfWidth) * gapBuckets {
                runs.append(HeartRateRun(id: runs.count, points: current))
                current = []
            }
            current.append(point)
        }
        if !current.isEmpty { runs.append(HeartRateRun(id: runs.count, points: current)) }
        return runs
    }

    struct LinePoint: Identifiable {
        let date: Date
        let mgDl: Double
        var id: TimeInterval { date.timeIntervalSince1970 }
    }

    struct LineRun: Identifiable {
        let id: Int
        let color: Color
        let points: [LinePoint]
    }

    /// JugglucoNG `GlucoseUncertainty` around one reading, in mg/dL.
    struct UncertaintyPoint: Identifiable, Equatable {
        let date: Date
        let lower: Double
        let upper: Double
        var id: TimeInterval { date.timeIntervalSince1970 }
    }

    struct UncertaintyRun: Identifiable {
        let id: Int
        let points: [UncertaintyPoint]
    }

    /// JugglucoNG `UncertaintyBands.runs`: a missing interval or a gap breaks the band, and a lone
    /// interval is not drawn.
    static func uncertaintyRuns(_ points: [UncertaintyPoint], readingDates: [Date]) -> [UncertaintyRun] {
        var runs: [UncertaintyRun] = []
        var current: [UncertaintyPoint] = []
        let byDate = Dictionary(points.map { ($0.date, $0) }, uniquingKeysWith: { _, newer in newer })
        func close() {
            if current.count >= 2 { runs.append(UncertaintyRun(id: runs.count, points: current)) }
            current = []
        }
        for date in readingDates.sorted() {
            guard let point = byDate[date],
                  point.lower.isFinite, point.upper.isFinite, point.lower > 0, point.upper >= point.lower else {
                close()
                continue
            }
            if let last = current.last, date.timeIntervalSince(last.date) > lineGapThreshold { close() }
            current.append(point)
        }
        close()
        return runs
    }

    /// Markers of one kind closer than this many points are drawn as one.
    static let markerGroupingWidth: Double = 16

    /// Merges consecutive points less than `minimumSeconds` after the first of their group.
    static func grouped(_ points: [GlucoseChartTreatmentPoint], minimumSeconds: TimeInterval, fractionDigits: Int,
                        idPrefix: String) -> [GlucoseChartTreatmentPoint] {
        var result: [GlucoseChartTreatmentPoint] = []
        var group: [GlucoseChartTreatmentPoint] = []
        func close() {
            guard let last = group.last else { return }
            if group.count == 1 {
                result.append(last)
            } else {
                let total = group.reduce(0) { $0 + $1.treatmentValue }
                let text = total.formatted(.number.precision(.fractionLength(0...fractionDigits)))
                result.append(GlucoseChartTreatmentPoint(date: last.date, yValue: last.yValue, treatmentValue: total,
                                                         label: "\(text) ×\(group.count)", notes: nil, idPrefix: idPrefix))
            }
            group = []
        }
        for point in points.sorted(by: { $0.date < $1.date }) {
            if let first = group.first, point.date.timeIntervalSince(first.date) >= minimumSeconds { close() }
            group.append(point)
        }
        close()
        return result
    }

    /// JugglucoNG `GlucoseChartGap.THRESHOLD_MS`: readings further apart are not connected.
    static let lineGapThreshold: TimeInterval = 17 * 60

    var prediction: [PredictionPoint] = []
    /// Where glucose usually ended up around this forecast (`PredictionRange`); main chart only.
    var predictionRange: [UncertaintyPoint] = []
    /// Intervals of the readings that have one (Sibionics Adaptive V2); drawn on the main chart only.
    var uncertainty: [UncertaintyPoint] = []
    var insulin: [InsulinLayer] = []
    /// Apple Health steps and heart rate (Settings > Experimental > Apple Health activity); main chart only.
    var steps: [StepBucket] = []
    var heartRate: [HeartRatePoint] = []
    /// Apple Health blood pressure, oldest first (same settings screen); main chart only.
    var bloodPressure: [BloodPressurePoint] = []
    /// JugglucoNG dose hint for the current state (see `DoseHintCalculator`), when enabled.
    struct DoseHint: Equatable {
        let isCarbs: Bool
        let amount: Double
        let targetMgDl: Double
        let minutesAhead: Int?
    }

    var doseHint: DoseHint?
    /// Insulin acting soon that food does not cover (`ExperimentalIobCobRisk`), when the warning is on.
    struct UncoveredInsulin: Equatable {
        let units: Double
        /// Projected below the urgent low value rather than the low value.
        let isVeryLow: Bool
    }

    var uncoveredInsulin: UncoveredInsulin?
    /// Every insulin still on board now, largest first, whatever window the chart shows; nil until worked out.
    var onBoardNow: [OnBoard]?
    var drawsGlucoseAsLine = false
    /// The forecast is JugglucoNG's adaptive one: drawn dotted, as its forecast comparison does.
    var predictionIsAdaptive = false
    /// Lets widgets, Live Activity and the watch draw the forecast; the app's main chart always may.
    var showsInCompactCharts = false

    var showsActivity: Bool { !steps.isEmpty || !heartRate.isEmpty }

    /// The step buckets that overlap `start...end`.
    func stepBuckets(from start: Date, to end: Date) -> [StepBucket] {
        steps.filter { $0.end > start && $0.start < end }
    }

    /// The blood pressure measurements taken within `start...end`.
    func bloodPressurePoints(from start: Date, to end: Date) -> [BloodPressurePoint] {
        bloodPressure.filter { $0.date >= start && $0.date <= end }
    }

    /// The heart-rate points whose bucket overlaps `start...end`.
    func heartRatePoints(from start: Date, to end: Date) -> [HeartRatePoint] {
        heartRate.filter { $0.date.addingTimeInterval($0.halfWidth) > start && $0.date.addingTimeInterval(-$0.halfWidth) < end }
    }

    /// Steps per minute in the bucket that holds `date`.
    func stepsPerMinute(at date: Date) -> Double? {
        steps.first { $0.start <= date && date < $0.end }?.perMinute
    }

    /// The average heart rate of the bucket that holds `date`.
    func heartRate(at date: Date) -> Double? {
        heartRate.first { abs($0.date.timeIntervalSince(date)) <= $0.halfWidth }?.bpm
    }

    /// Layers inside the window that carry any insulin.
    func insulinLayers(from start: Date, to end: Date) -> [InsulinLayer] {
        insulin.compactMap { layer in
            let points = layer.points.filter { $0.date >= start && $0.date <= end }
            guard points.contains(where: { $0.top - $0.bottom > 0.0001 }) else { return nil }
            return InsulinLayer(id: layer.id, name: layer.name, color: layer.color, points: points, countsTowardIOB: layer.countsTowardIOB)
        }
    }

    /// Each insulin's units still on board at `date`, read from the nearest sample within five minutes.
    func onBoard(at date: Date) -> [OnBoard] {
        insulin.compactMap { layer in
            guard let nearest = layer.points.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }),
                  abs(nearest.date.timeIntervalSince(date)) <= 5 * 60, nearest.onBoard > 0.005 else { return nil }
            return OnBoard(id: layer.id, name: layer.name, color: layer.color, countsTowardIOB: layer.countsTowardIOB, units: nearest.onBoard)
        }
        .sorted { $0.units > $1.units }
    }

    /// The forecast up to `end`, ending exactly at `end` when it runs past it.
    func predictionPoints(until end: Date) -> [PredictionPoint] {
        var points = prediction.filter { $0.date <= end }
        if let last = points.last, let next = prediction.first(where: { $0.date > end }), last.date < end {
            let fraction = end.timeIntervalSince(last.date) / next.date.timeIntervalSince(last.date)
            points.append(PredictionPoint(date: end, mgDl: last.mgDl + (next.mgDl - last.mgDl) * fraction))
        }
        return points
    }

    /// Where the main chart stops drawing the forecast: a quarter of the visible span after its end, at least half an
    /// hour, never more than the forecast itself.
    func forecastDrawingEnd(from start: Date, to end: Date) -> Date {
        guard let lastDate = prediction.last?.date, lastDate > end else { return end }
        let span = max(end.timeIntervalSince(start) * ConstantsGlucoseChartSwiftUI.experimentalPredictionFutureShare,
                       ConstantsGlucoseChartSwiftUI.experimentalPredictionMinimumFutureSpan)
        return min(lastDate, end.addingTimeInterval(span))
    }

    /// The last point of the forecast a main chart from `start` to `end` draws, which Home puts into words. Nil while
    /// the chart is scrolled back and draws none.
    func shownForecastEnd(from start: Date, to end: Date, now: Date) -> PredictionPoint? {
        guard end.timeIntervalSince(now) > -ConstantsGlucoseChartSwiftUI.experimentalPredictionPresentTolerance else { return nil }
        return predictionPoints(until: forecastDrawingEnd(from: start, to: end)).last
    }

    /// The chart style alone, for a chart with no forecast or insulin layers.
    static func styleOnly(drawsGlucoseAsLine: Bool) -> GlucoseChartExperimentalPlots {
        var plots = GlucoseChartExperimentalPlots()
        plots.drawsGlucoseAsLine = drawsGlucoseAsLine
        return plots
    }

    /// Splits readings into connected runs of one colour. A run that is followed without a gap by
    /// a reading of another colour also takes that reading, so the line stays continuous.
    static func lineRuns(values: [Double], dates: [Date], color: (Double) -> Color) -> [LineRun] {
        let readings = zip(dates, values).filter { $0.1.isFinite }.sorted { $0.0 < $1.0 }
        var runs: [LineRun] = []
        var current: [LinePoint] = []
        var currentColor: Color?
        func close() {
            if let currentColor, !current.isEmpty { runs.append(LineRun(id: runs.count, color: currentColor, points: current)) }
            current = []
        }
        for (date, value) in readings {
            let point = LinePoint(date: date, mgDl: value)
            let pointColor = color(value)
            if let last = current.last, date.timeIntervalSince(last.date) > lineGapThreshold {
                close()
            } else if !current.isEmpty, pointColor != currentColor {
                current.append(point)
                close()
            }
            if current.isEmpty { currentColor = pointColor }
            current.append(point)
        }
        close()
        return runs
    }
}

/// A moment chosen with the main chart's cursor, and the glucose read there.
struct GlucoseChartCursor: Equatable {
    let date: Date
    let mgDl: Double?
    /// True when the value comes from the experimental forecast rather than a reading.
    var isForecast = false
}

/// Where the main chart's plot area sits and what time and glucose it spans, so a touch can be
/// turned into a moment and a moment into a position. The chart writes it while it lays out; it
/// is a plain object, so writing it does not trigger another redraw.
final class GlucoseChartCursorGeometry {
    static let coordinateSpace = "glucoseChartCursor"

    private(set) var plotRect: CGRect = .zero
    private(set) var xDomain: ClosedRange<Date>?
    private(set) var yDomain: ClosedRange<Double>?

    func update(plotRect: CGRect, xDomain: ClosedRange<Date>, yDomain: ClosedRange<Double>) {
        self.plotRect = plotRect
        self.xDomain = xDomain
        self.yDomain = yDomain
    }

    /// The time under `x`, clamped to the plot area.
    func date(atX x: CGFloat) -> Date? {
        guard let xDomain, plotRect.width > 0 else { return nil }
        let fraction = min(max((x - plotRect.minX) / plotRect.width, 0), 1)
        return xDomain.lowerBound.addingTimeInterval(Double(fraction) * xDomain.upperBound.timeIntervalSince(xDomain.lowerBound))
    }

    func x(for date: Date) -> CGFloat? {
        guard let xDomain, plotRect.width > 0 else { return nil }
        let span = xDomain.upperBound.timeIntervalSince(xDomain.lowerBound)
        guard span > 0 else { return nil }
        return plotRect.minX + CGFloat(date.timeIntervalSince(xDomain.lowerBound) / span) * plotRect.width
    }

    func y(forMgDl value: Double) -> CGFloat? {
        guard let yDomain, plotRect.height > 0, yDomain.upperBound > yDomain.lowerBound else { return nil }
        let fraction = (value - yDomain.lowerBound) / (yDomain.upperBound - yDomain.lowerBound)
        return plotRect.maxY - CGFloat(fraction) * plotRect.height
    }
}

// MARK: - Highest and lowest of the window

/// Glucy `DashboardChart` min/max indicators: the highest and the lowest reading of the visible window, each with its
/// value at the left edge and a dashed line to the reading. Only the rules and the geometry are here, so they can be
/// tested.
enum GlucoseChartExtremes {
    enum Kind: Equatable { case highest, lowest }

    struct Mark: Equatable {
        let kind: Kind
        let date: Date
        let mgDl: Double
    }

    /// The highest reading, and the lowest one unless it reads the same as the highest. The first of equal readings
    /// wins, as in Glucy. `text` is a value as its label shows it.
    static func marks(values: [Double], dates: [Date], text: (Double) -> String) -> [Mark] {
        var highest: Mark?
        var lowest: Mark?
        for (value, date) in zip(values, dates) where value.isFinite && value > 0 {
            if value > highest?.mgDl ?? -Double.infinity { highest = Mark(kind: .highest, date: date, mgDl: value) }
            if value < lowest?.mgDl ?? Double.infinity { lowest = Mark(kind: .lowest, date: date, mgDl: value) }
        }
        guard let highest else { return [] }
        guard let lowest, text(lowest.mgDl) != text(highest.mgDl) else { return [highest] }
        return [highest, lowest]
    }

    // MARK: Layout

    static let labelHeight: CGFloat = 16
    static let fontSize: CGFloat = 13
    /// From the plot's left edge to a value.
    static let inset: CGFloat = 6
    /// Between a value and its line.
    static let gap: CGFloat = 4
    /// How far a value moves off its line to leave the reading under it visible.
    static let clearance: CGFloat = 6
    /// The width the values take at the left edge. The cards over that corner of the chart start after it.
    static let columnWidth: CGFloat = 46

    /// The width of a value in monospaced digits at `fontSize`, with its padding. An estimate is all the layout needs.
    static func labelWidth(of text: String) -> CGFloat {
        text.reduce(6) { $0 + ($1.isNumber ? 8.4 : 4.2) }
    }

    /// A mark in the overlay's coordinates: where its reading is and how wide its value is.
    struct Anchor: Equatable {
        let kind: Kind
        let point: CGPoint
        let labelWidth: CGFloat
    }

    struct Placement: Equatable {
        let kind: Kind
        let label: CGRect
        /// The height of the reading.
        let lineY: CGFloat
        /// From the value to the reading; nil where there is no room for a line.
        let line: ClosedRange<CGFloat>?
    }

    /// Each value at the left edge of the plot, level with its reading, as in Glucy. A value moves only where it would
    /// hide something: off its line when the reading is under it, and away from the other value when the two lines are
    /// closer than a value is tall.
    static func placements(_ anchors: [Anchor], plot: CGRect) -> [Placement] {
        var frames = anchors.map { frame(for: $0, plot: plot) }
        if let top = anchors.firstIndex(where: { $0.kind == .highest }),
           let bottom = anchors.firstIndex(where: { $0.kind == .lowest }),
           frames[top].insetBy(dx: 0, dy: -1).intersects(frames[bottom]) {
            // Apart around their middle, and inside the plot.
            let distance = labelHeight + 1
            let middle = (frames[top].midY + frames[bottom].midY) / 2
            let upper = max(min(middle - distance / 2, plot.maxY - labelHeight / 2 - distance), plot.minY + labelHeight / 2)
            frames[top].origin.y = upper - labelHeight / 2
            frames[bottom].origin.y = upper + distance - labelHeight / 2
        }
        return zip(anchors, frames).map { anchor, label in
            // The line starts after the value when the value sits on it, and at the edge when it has moved off.
            let isOnLine = label.minY <= anchor.point.y && anchor.point.y <= label.maxY
            let start = isOnLine ? label.maxX + gap : plot.minX + inset
            return Placement(kind: anchor.kind, label: label, lineY: anchor.point.y,
                             line: start < anchor.point.x ? start...anchor.point.x : nil)
        }
    }

    private static func frame(for anchor: Anchor, plot: CGRect) -> CGRect {
        let center = min(max(anchor.point.y, plot.minY + labelHeight / 2), plot.maxY - labelHeight / 2)
        var label = CGRect(x: plot.minX + inset, y: center - labelHeight / 2, width: anchor.labelWidth, height: labelHeight)
        guard anchor.point.x >= label.minX - clearance, anchor.point.x <= label.maxX + gap else { return label }
        // The reading is under its own value: the value goes above the highest reading, below the lowest.
        let offset = labelHeight / 2 + clearance
        let moved = anchor.point.y + (anchor.kind == .highest ? -offset : offset)
        if moved - labelHeight / 2 >= plot.minY, moved + labelHeight / 2 <= plot.maxY {
            label.origin.y = moved - labelHeight / 2
        } else {
            // No room there: beside the reading.
            label.origin.x = anchor.point.x + clearance
        }
        return label
    }
}

// MARK: - Values beside the line

/// Where the phone's Home writes the highest and the lowest value, the end of the forecast, "noise" and "new sensor".
/// Only the geometry is here, so it can be tested. Widths are estimates: all the layout needs.
enum GlucoseChartHomeLabels {
    static let valueFontSize: CGFloat = 11.5
    static let nameFontSize: CGFloat = 10.5
    static let valueHeight: CGFloat = 14
    static let nameHeight: CGFloat = 20
    /// Between a value and its reading, above or below it and beside it.
    static let verticalGap: CGFloat = 5
    static let horizontalGap: CGFloat = 9
    /// Kept clear around each point of the line.
    static let lineMargin: CGFloat = 2

    static func valueWidth(of text: String) -> CGFloat {
        text.reduce(3) { $0 + ($1.isNumber ? 7.4 : 3.6) }
    }

    static func nameWidth(of text: String) -> CGFloat {
        CGFloat(text.count) * 6 + 14
    }

    /// Above the highest reading or below the lowest, else beside it.
    static func extremeFrame(_ kind: GlucoseChartExtremes.Kind, at point: CGPoint, text: String, plot: CGRect,
                             line: [CGPoint], avoiding taken: [CGRect]) -> CGRect {
        let size = CGSize(width: valueWidth(of: text), height: valueHeight)
        let middle = point.x - size.width / 2
        let above = CGRect(origin: CGPoint(x: middle, y: point.y - verticalGap - size.height), size: size)
        let below = CGRect(origin: CGPoint(x: middle, y: point.y + verticalGap), size: size)
        let left = CGRect(origin: CGPoint(x: point.x - horizontalGap - size.width, y: point.y - size.height / 2), size: size)
        let right = CGRect(origin: CGPoint(x: point.x + horizontalGap, y: point.y - size.height / 2), size: size)
        return place([kind == .highest ? above : below, left, right], plot: plot, line: line, avoiding: taken)
    }

    /// Left of the forecast's end at its height, which is free where the line slopes; else under or over it.
    static func forecastFrame(end: CGPoint, text: String, plot: CGRect, line: [CGPoint], avoiding taken: [CGRect]) -> CGRect {
        let size = CGSize(width: valueWidth(of: text), height: valueHeight)
        let x = end.x - horizontalGap - size.width
        let level = CGRect(origin: CGPoint(x: x, y: end.y - size.height / 2), size: size)
        let below = CGRect(origin: CGPoint(x: x, y: end.y + verticalGap), size: size)
        let above = CGRect(origin: CGPoint(x: x, y: end.y - verticalGap - size.height), size: size)
        return place([level, below, above], plot: plot, line: line, avoiding: taken)
    }

    /// Left of the sensor's line at the top of the plot, or right of it near the left edge.
    static func sensorStartFrame(lineX: CGFloat, text: String, plot: CGRect) -> CGRect {
        let width = nameWidth(of: text)
        let left = lineX - 6 - width
        let x = left >= plot.minX + 2 ? left : min(lineX + 6, plot.maxX - width)
        return CGRect(x: x, y: plot.minY + 4, width: width, height: nameHeight)
    }

    /// In the middle of a band of sensor noise at the top of the plot; nil where the band is narrower than the word or
    /// the place is taken.
    static func noiseFrame(from start: CGFloat, to end: CGFloat, text: String, plot: CGRect, avoiding taken: [CGRect]) -> CGRect? {
        let width = nameWidth(of: text) - 10
        guard end - start >= width else { return nil }
        let frame = CGRect(x: (start + end) / 2 - width / 2, y: plot.minY + 3, width: width, height: valueHeight)
        return taken.contains { $0.intersects(frame) } ? nil : frame
    }

    /// The first candidate that covers neither the line nor another label, kept inside the plot. With none free, the
    /// first that covers no label, else the first.
    private static func place(_ candidates: [CGRect], plot: CGRect, line: [CGPoint], avoiding taken: [CGRect]) -> CGRect {
        let inside = candidates.map { frame in
            CGRect(x: min(max(frame.minX, plot.minX + 2), plot.maxX - 2 - frame.width),
                   y: min(max(frame.minY, plot.minY), plot.maxY - frame.height), width: frame.width, height: frame.height)
        }
        let apart = inside.filter { frame in !taken.contains { $0.intersects(frame) } }
        let free = apart.first { frame in
            let kept = frame.insetBy(dx: -lineMargin, dy: -lineMargin)
            return !line.contains { kept.contains($0) }
        }
        return free ?? apart.first ?? inside[0]
    }
}

// MARK: - Now marker

/// The line at "now" on the Home chart, with a dot on the insulin and on the carb curve and the IOB and COB capsules
/// beside it. Only the rules and the geometry are here, so they can be tested.
enum GlucoseChartNowMarker {

    // MARK: Layout

    static let capsuleHeight: CGFloat = 22
    static let spacing: CGFloat = 3
    /// Between the line and the capsules.
    static let gap: CGFloat = 6
    static let bottomInset: CGFloat = 3
    /// Kept clear around whatever the capsules must leave visible.
    static let margin: CGFloat = 2
    /// How far the line reaches above the capsules and the dots.
    static let lineOverhang: CGFloat = 4
    /// An entry being typed is still drawn this long after the window's end, at its edge.
    static let draftTolerance: TimeInterval = 10 * 60
    /// The capsules do not climb above this share of the plot from its top: the warning and dose hint cards are there.
    static let highestShare: CGFloat = 0.35

    /// The chart at one moment, in the overlay's coordinates.
    struct Geometry: Equatable {
        var plot: CGRect
        /// Where the line stands.
        var anchorX: CGFloat
        /// Where the insulin and carb curves cross the line; nil where a curve is not drawn.
        var insulinY: CGFloat?
        var carbsY: CGFloat?
        /// Readings, treatments and the forecast, which the capsules must not cover.
        var obstacles: [CGRect]
        /// The leftmost the capsules may go: the highest and lowest values have the left edge.
        var minimumX: CGFloat
    }

    struct Placement: Equatable {
        /// The capsules' frames, in the order of their sizes.
        var capsules: [CGRect]
        var line: ClosedRange<CGFloat>
    }

    /// The capsules stacked left of the line at the bottom of the plot, or right of it where the left has no room.
    /// They move up past whatever they would cover, as far as `highestShare` allows; with no free place they stay at
    /// the bottom.
    static func placement(_ geometry: Geometry, sizes: [CGSize]) -> Placement {
        let plot = geometry.plot
        let height = sizes.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(sizes.count - 1, 0))
        let width = sizes.map(\.width).max() ?? 0
        let anchor = min(max(geometry.anchorX, plot.minX), plot.maxX)
        let isLeft = anchor - gap - width >= geometry.minimumX || anchor + gap + width > plot.maxX
        func frames(top: CGFloat) -> [CGRect] {
            var y = top
            var result: [CGRect] = []
            for size in sizes {
                let x = isLeft ? max(anchor - gap - size.width, geometry.minimumX) : anchor + gap
                result.append(CGRect(x: x, y: y, width: size.width, height: size.height))
                y += size.height + spacing
            }
            return result
        }
        // Only what lies in the capsules' column can be covered, and a day of one-minute readings is many points.
        let column = frames(top: 0).reduce(CGRect.null) { $0.union($1) }
        let keptClear = geometry.obstacles.map { $0.insetBy(dx: -margin, dy: -margin) }
            .filter { $0.minX < column.maxX && $0.maxX > column.minX }
        let lowest = plot.maxY - bottomInset - height
        let highest = plot.minY + plot.height * highestShare
        // The bottom first, then just above each thing in the way.
        var candidates = [lowest]
        var offset: CGFloat = 0
        for size in sizes {
            candidates += keptClear.map { $0.minY - size.height - offset }
            offset += size.height + spacing
        }
        let free = candidates.filter { $0 >= highest && $0 <= lowest }.sorted(by: >).first { top in
            !frames(top: top).contains { frame in keptClear.contains { overlaps(frame, $0) } }
        }
        let capsules = sizes.isEmpty ? [] : frames(top: free ?? max(lowest, plot.minY))
        let ys = capsules.map(\.minY) + [geometry.insulinY, geometry.carbsY].compactMap { $0 }
        let lineTop = min(ys.min() ?? lowest, plot.maxY) - lineOverhang
        return Placement(capsules: capsules, line: max(lineTop, plot.minY)...plot.maxY)
    }

    /// Strictly overlapping: rects that only touch do not cover each other.
    private static func overlaps(_ first: CGRect, _ second: CGRect) -> Bool {
        let tolerance: CGFloat = 0.01
        return first.minX < second.maxX - tolerance && second.minX < first.maxX - tolerance
            && first.minY < second.maxY - tolerance && second.minY < first.maxY - tolerance
    }

    // MARK: Values

    /// How old the newest reading may be for the line to stand at it.
    static let maximumReadingAge: TimeInterval = 10 * 60
    /// How far from a curve's end its value still counts.
    static let maximumCurveGap: TimeInterval = 5 * 60

    /// Where the line stands on a chart that ends at the present: the newest reading while it is fresh, else now.
    static func anchorDate(latestReading: Date?, now: Date) -> Date {
        guard let latestReading, now.timeIntervalSince(latestReading) <= maximumReadingAge else { return now }
        return min(latestReading, now)
    }

    /// Whether a chart ending at `visibleEnd` ends at the present with a fresh newest reading.
    static func isAtReading(latestReading: Date, visibleEnd: Date, now: Date) -> Bool {
        visibleEnd.timeIntervalSince(now) > -maximumCurveGap && now.timeIntervalSince(latestReading) <= maximumReadingAge
    }

    /// What a capsule shows: nothing, a dash, or an amount.
    enum Amount: Equatable {
        case hidden, unavailable, value(Double)
    }

    /// The IOB capsule. With the experimental insulins on and no pump, AID system or main phone owning insulin on
    /// board, it is the insulin left on its own curves (`curveUnits`, nil until worked out), as the old active-insulin
    /// card counted it: the owner picked that over the general model. `hasDoses` keeps it for a basal insulin alone,
    /// whose list it opens. Otherwise it is the value the old IOB panel showed. `showsMetric` is false with the Therapy
    /// Summary off.
    static func iob(curves: Bool, isLocal: Bool, curveUnits: Double?, hasDoses: Bool, showsMetric: Bool,
                    metric: Double?) -> Amount {
        if curves && isLocal {
            guard let curveUnits, hasDoses || showsMetric else { return .hidden }
            return .value(curveUnits)
        }
        guard showsMetric else { return .hidden }
        return metric.map(Amount.value) ?? .unavailable
    }

    /// One point of a drawn curve; points of different segments are not joined.
    struct CurvePoint: Equatable {
        let date: Date
        let value: Double
        var segment = 0
    }

    /// The curve's value at `date`, between two joined points or at a point at most `maximumCurveGap` away.
    static func value(at date: Date, on curve: [CurvePoint]) -> Double? {
        for (left, right) in zip(curve, curve.dropFirst()) where left.segment == right.segment && left.date <= date && date <= right.date {
            let span = right.date.timeIntervalSince(left.date)
            return left.value + (right.value - left.value) * (span > 0 ? date.timeIntervalSince(left.date) / span : 0)
        }
        return curve.filter { abs($0.date.timeIntervalSince(date)) <= maximumCurveGap }
            .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.value
    }
}

/// The experimental forecast as it crosses to widgets, Live Activity and the watch: a start and
/// five-minute mg/dL values, compact enough for ActivityKit's payload limit.
struct ExperimentalCompanionForecast: Codable, Hashable {
    var startAsDouble: Double
    var valuesMgDl: [Double]
    /// True for the adaptive forecast; optional so older payloads still decode.
    var isAdaptive: Bool?
    static let stepSeconds: TimeInterval = 5 * 60

    var plots: GlucoseChartExperimentalPlots {
        var plots = GlucoseChartExperimentalPlots()
        plots.showsInCompactCharts = true
        plots.predictionIsAdaptive = isAdaptive ?? false
        plots.prediction = valuesMgDl.enumerated().map {
            GlucoseChartExperimentalPlots.PredictionPoint(
                date: Date(timeIntervalSince1970: startAsDouble + Double($0.offset) * Self.stepSeconds), mgDl: $0.element)
        }
        return plots
    }

    /// Rebuilds the watch's copy from the dictionary WatchConnectivity delivers.
    init?(dictionary: Any?) {
        guard let dictionary = dictionary as? [String: Any], let start = dictionary["startAsDouble"] as? Double,
              let values = dictionary["valuesMgDl"] as? [Double], values.count > 1 else { return nil }
        self.init(startAsDouble: start, valuesMgDl: values)
        isAdaptive = dictionary["isAdaptive"] as? Bool
    }

    init(startAsDouble: Double, valuesMgDl: [Double]) {
        self.startAsDouble = startAsDouble
        self.valuesMgDl = valuesMgDl
    }
}

/// Texts for the experimental chart marks; the bundle default is English.
enum ExperimentalChartTexts {
    static let prediction = NSLocalizedString("experimental.prediction", tableName: "SettingsViews", bundle: .main, value: "Glucose prediction", comment: "Accessibility label of the forecast line")
    static let steps = NSLocalizedString("experimental.healthActivity.steps", tableName: "SettingsViews", bundle: .main, value: "Steps", comment: "Accessibility label of the steps bars")
    static let heartRate = NSLocalizedString("experimental.healthActivity.heartRate", tableName: "SettingsViews", bundle: .main, value: "Heart rate", comment: "Accessibility label of the heart rate line")
    static let highest = NSLocalizedString("experimental.chartExtremes.highest", tableName: "SettingsViews", bundle: .main, value: "Highest", comment: "Accessibility label of the highest reading's value on the chart")
    static let lowest = NSLocalizedString("experimental.chartExtremes.lowest", tableName: "SettingsViews", bundle: .main, value: "Lowest", comment: "Accessibility label of the lowest reading's value on the chart")
    static let newSensor = NSLocalizedString("experimental.chartHome.newSensor", tableName: "SettingsViews", bundle: .main, value: "new sensor", comment: "Label on the Home chart at the line where a sensor started")
    static let noise = NSLocalizedString("experimental.chartHome.noise", tableName: "SettingsViews", bundle: .main, value: "noise", comment: "Label on the Home chart over a stretch with sensor noise")
    static let sensorStart = NSLocalizedString("experimental.chartEvents.sensorStart", tableName: "SettingsViews", bundle: .main, value: "Sensor start", comment: "Accessibility label of the sensor start line on the chart")
    static let siteChange = NSLocalizedString("experimental.chartEvents.siteChange", tableName: "SettingsViews", bundle: .main, value: "Site change", comment: "Accessibility label of the infusion site change line on the chart")
    static let workout = NSLocalizedString("experimental.chartEvents.workout", tableName: "SettingsViews", bundle: .main, value: "Workout", comment: "Accessibility label of a workout bar on the chart")

    static func minutes(_ value: Int) -> String {
        String.localizedStringWithFormat(NSLocalizedString("experimental.chartEvents.minutes", tableName: "SettingsViews", bundle: .main, value: "%d min", comment: "Length of a workout, on the chart"), value)
    }
}
