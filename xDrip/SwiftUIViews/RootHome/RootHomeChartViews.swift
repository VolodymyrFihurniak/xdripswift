//
//  RootHomeChartViews.swift
//  xdrip
//
//  Created by Paul Plant on 22/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import Charts

/// IOB and COB for the capsules at "now" on the main chart, which took the place of the panel above it.
struct RootHomeNowTherapy {
    /// The therapy state of the moment shown.
    let loop: RootHomeLoopState
    /// That moment while the chart is scrolled back; nil while it ends at the present.
    let referenceDate: Date?
    /// The Therapy Summary setting, which showed the panel.
    let showsSummary: Bool
    /// Opens the pump or AID system's status, where its IOB and COB come from.
    let showAIDStatus: () -> Void
    /// A capsule opens its details only while no entry panel is over Home: the system shows one sheet at a time.
    var opensDetails = true
}

/// Main interactive chart with loading state and the reading shown at the panned end date.
struct RootHomeMainChartView: View {
    @AppStorage(UserDefaults.Key.targetMarkValue.rawValue) private var targetValueInMgDl = 0.0
    @Binding var selectedRange: RootHomeChartRange
    let showsTreatments: Bool
    var allowsTherapyCharts = true
    /// nil where the chart shows no treatments: no line at "now" and no capsules.
    var nowTherapy: RootHomeNowTherapy? = nil
    /// The entry being typed in the panel under the chart.
    var draftMark: TreatmentDraftMark? = nil
    /// The phone's look: values beside the line, only the user's own limits, edge to edge.
    var usesHomeStyle = false
    /// Tells the row above the chart where the drawn forecast ends.
    var forecastEndChanged: (GlucoseChartExperimentalPlots.PredictionPoint?) -> Void = { _ in }
    let chartState: GlucoseChartState
    let isLoading: Bool
    let scrollCoordinator: GlucoseChartScrollCoordinator
    let yAxisResetRevision: Int
    let updateChartStateIfNeeded: () -> Void
    let finishChartScroll: (_ forceReset: Bool, _ showsLoading: Bool) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var rangeOverlay = ChartDelayedState(false)
    @State private var hasUpdatedRangeDuringPinch = false
    @AppStorage("showIOBCOB") private var showIOBCOB = UserDefaults.standard.showIOBCOB
    @AppStorage(UserDefaults.Key.renderBasalDownwards.rawValue) private var renderBasalDownwards = true
    @State private var therapySeries = TherapyChartSeries()
    @State private var therapyRevision = 0
    @State private var experimentalPlots = GlucoseChartExperimentalPlots()
    @State private var experimentalRevision = 0
    @State private var experimentalSettingsSignature = ExperimentalChartInputs.settingsSignature()
    // JugglucoNG's chart cursor (Settings > Experimental).
    @AppStorage("experimentalChartCursorEnabled") private var cursorEnabled = true
    @State private var cursor: GlucoseChartCursor?
    @State private var cursorGeometry = GlucoseChartCursorGeometry()
    @State private var touchMode: ChartTouchMode?
    @State private var cursorHold: DispatchWorkItem?
    @AppStorage("experimentalInsulinsEnabled") private var insulinsEnabled = false
    /// What a tap on a capsule opened.
    @State private var nowDetails: ChartNowDetails?
    // Glucy's lowest and highest value of the window (Settings > Experimental > Chart and Home).
    @AppStorage("experimentalChartExtremesEnabled") private var extremesEnabled = true

    /// What the current touch on the main chart does, decided when it starts or after a hold.
    private enum ChartTouchMode { case undecided, pan, cursor }
    // Hide curves immediately and cancel pending chart work when Treatments is off.
    private var hasIOB: Bool { showsTreatments && allowsTherapyCharts && showIOBCOB && !therapySeries.iob.isEmpty }
    private var hasCOB: Bool { showsTreatments && allowsTherapyCharts && showIOBCOB && !therapySeries.cob.isEmpty }
    // Reuse the glucose cache's buffered coverage, rounded outward so tiny pans do
    // not dispatch another fetch and rebuild for each visible-range change.
    private var therapyStart: Date { Date(timeIntervalSince1970: floor(chartState.dataStartDate.timeIntervalSince1970 / 3600) * 3600) }
    private var therapyEnd: Date { Date(timeIntervalSince1970: ceil(chartState.dataEndDate.timeIntervalSince1970 / 3600) * 3600) }
    private var seriesKey: String { scenePhase != .active ? "inactive" : "\(therapyStart)-\(therapyEnd)-\(showIOBCOB)-\(showsTreatments)-\(allowsTherapyCharts)-\(therapyRevision)-\(refreshBucket)" }
    /// The minute that redraws IOB/COB, forecast and insulin; five minutes while power saving.
    private var refreshBucket: Double {
        floor(Date().timeIntervalSince1970 / (ExperimentalPowerSaving.isActive() ? ExperimentalPowerSaving.interval : 60))
    }
    private var experimentalKey: String {
        scenePhase != .active ? "inactive" : "\(therapyStart)-\(therapyEnd)-\(showsTreatments)-\(allowsTherapyCharts)-\(experimentalRevision)-\(experimentalSettingsSignature)-\(chartState.endDate.timeIntervalSinceNow > -ConstantsGlucoseChartSwiftUI.experimentalPredictionPresentTolerance)-\(chartState.bgReadingDates.last?.timeIntervalSince1970 ?? 0)-\(refreshBucket)"
    }

    private enum Layout {
        static let rangeOverlayTopInset: CGFloat = 8
        static let rangeOverlayHorizontalPadding: CGFloat = 10
        static let rangeOverlayVerticalPadding: CGFloat = 5
        static let rangeOverlayFontSize: CGFloat = 16
        static let rangeOverlayMinimumWidth: CGFloat = 70
        /// JugglucoNG starts the cursor when a touch lands this close to the glucose line (32 dp there).
        static let cursorLineTouchDistance: CGFloat = 26
        /// Holding a finger still this long anywhere on the chart also starts the cursor.
        static let cursorHoldDelay: TimeInterval = 0.4
        static let cursorHoldSlop: CGFloat = 8
        /// JugglucoNG picks the nearest reading only within 15 minutes of the touch.
        static let cursorMaximumReadingDistance: TimeInterval = 15 * 60
        static let overlayInset: CGFloat = 6
    }

    var body: some View {
        let capsules = nowCapsules
        return GeometryReader { geometry in
            ZStack(alignment: .top) {
                GlucoseChartView(
                    glucoseChartType: .widgetSystemLarge,
                    bgReadingValues: nil,
                    bgReadingDates: nil,
                    isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl,
                    urgentLowLimitInMgDl: UserDefaults.standard.urgentLowMarkValue,
                    lowLimitInMgDl: UserDefaults.standard.lowMarkValue,
                    highLimitInMgDl: UserDefaults.standard.highMarkValue,
                    urgentHighLimitInMgDl: UserDefaults.standard.urgentHighMarkValue,
                    targetValueInMgDl: targetValueInMgDl,
                    liveActivityType: nil,
                    hoursToShowScalingHours: selectedRange.rawValue,
                    glucoseCircleDiameterScalingHours: selectedRange.glucoseCircleDiameterScalingHours,
                    showsTreatments: showsTreatments,
                    overrideChartHeight: geometry.size.height,
                    overrideChartWidth: geometry.size.width,
                    highContrast: nil,
                    chartState: chartState
                )
                .mainChartYAxisContext(
                    resetRevision: yAxisResetRevision, renderBasalDownwards: renderBasalDownwards
                )
                .therapyPlots(TherapyChartSeries(iob: hasIOB ? therapySeries.iob : [], cob: hasCOB ? therapySeries.cob : []))
                .experimentalPlots(experimentalPlots)
                .cursor(cursorEnabled ? cursor : nil, geometry: cursorGeometry)
                .extremeValues(extremesEnabled)
                .homeStyle(usesHomeStyle)
                .nowMarker(at: capsules?.date) { marker in
                    if let capsules {
                        ChartNowMarker(geometry: marker, capsules: capsules.items, isHistorical: capsules.isHistorical) { showDetails($0, capsules) }
                    }
                }
                .draftMarker(at: draftMark?.date) { plot, x in
                    if let draftMark {
                        ChartDraftMarker(mark: draftMark, plot: plot, x: x)
                    }
                }
                .transaction { transaction in
                    transaction.animation = nil
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(GlucoseChartCursorGeometry.coordinateSpace))
                        .onChanged { value in
                            if touchMode == nil { beginTouch(at: value.location) }
                            if touchMode == .cursor {
                                moveCursor(toX: value.location.x)
                                return
                            }
                            if touchMode == .undecided,
                               max(abs(value.translation.width), abs(value.translation.height)) > Layout.cursorHoldSlop {
                                touchMode = .pan
                                cancelCursorHold()
                            }
                            scrollCoordinator.updateVisibleRange(value: value, chartWidth: geometry.size.width)
                            updateChartStateIfNeeded()
                        }
                        .onEnded { value in
                            cancelCursorHold()
                            let mode = touchMode
                            touchMode = nil
                            // The cursor stays where the finger left it until the next touch.
                            guard mode != .cursor else { return }
                            scrollCoordinator.finishUpdatingVisibleRange(value: value, chartWidth: geometry.size.width)
                            finishChartScroll(false, false)
                        }
                )
                .simultaneousGesture(TapGesture(count: 2).onEnded {
                    cursor = nil
                    scrollCoordinator.resetToNow()
                    finishChartScroll(true, true)
                })
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged(updateRange)
                        .onEnded { _ in
                            hasUpdatedRangeDuringPinch = false
                        }
                )
                .clipped()

                // Experimental: warnings and hints, and the Apple Health legend. Hidden under the cursor.
                if showsTreatments && allowsTherapyCharts && cursor == nil
                    && (experimentalPlots.doseHint != nil || experimentalPlots.uncoveredInsulin != nil || experimentalPlots.showsActivity) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let warning = experimentalPlots.uncoveredInsulin {
                            UncoveredInsulinChip(units: warning.units, isVeryLow: warning.isVeryLow)
                                .allowsHitTesting(false)
                        }
                        if let hint = experimentalPlots.doseHint {
                            DoseHintChip(hint: hint)
                                .allowsHitTesting(false)
                        }
                        if experimentalPlots.showsActivity {
                            HealthActivityLegend(showsSteps: !experimentalPlots.steps.isEmpty, showsHeartRate: !experimentalPlots.heartRate.isEmpty)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    // The highest and lowest values have the left edge, so the cards start after them.
                    .padding(.leading, extremesEnabled && !usesHomeStyle ? GlucoseChartExtremes.columnWidth : Layout.overlayInset)
                    .padding(.top, 4)
                }

                // JugglucoNG's cursor card: the moment, its glucose and the insulin acting then.
                if cursorEnabled, let cursor, let cursorX = cursorGeometry.x(for: cursor.date) {
                    ChartCursorCardLayout(centerX: cursorX, inset: Layout.overlayInset) {
                        ChartCursorCard(cursor: cursor, details: cursorDetails(for: cursor))
                    }
                    .padding(.top, 4)
                    .allowsHitTesting(false)
                }

                if rangeOverlay.value {
                    HStack(spacing: 4) {
                        Text("\(Int(selectedRange.rawValue))")
                            .fontWeight(.semibold)
                            .monospacedDigit()
                        Text(Texts_Common.hours)
                    }
                    .font(.system(size: Layout.rangeOverlayFontSize))
                    .foregroundStyle(ConstantsAppColors.secondaryText)
                    .frame(minWidth: Layout.rangeOverlayMinimumWidth)
                    .padding(.horizontal, Layout.rangeOverlayHorizontalPadding)
                    .padding(.vertical, Layout.rangeOverlayVerticalPadding)
                    .background(
                        ConstantsAppColors.homePanelBackground,
                        in: RoundedRectangle(cornerRadius: ConstantsHomeView.standardCornerRadius, style: .continuous)
                    )
                    .padding(.top, Layout.rangeOverlayTopInset)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .combine)
                }

                if isLoading {
                    ProgressView()
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .coordinateSpace(name: GlucoseChartCursorGeometry.coordinateSpace)
        }
        .onChange(of: cursorEnabled) { _, isEnabled in
            if !isEnabled { cursor = nil }
        }
        .onChange(of: forecastEnd, initial: true) { _, end in
            forecastEndChanged(end)
        }
        .sheet(item: $nowDetails) { details in
            NavigationStack {
                switch details {
                case let .insulin(onBoard, isHistorical):
                    InsulinOnBoardDetails(onBoard: onBoard, isHistorical: isHistorical)
                case let .metric(metric, isIOB):
                    TherapyMetricDetailsView(metric: metric, isIOB: isIOB)
                }
            }
            .presentationDetents([.medium, .large])
        }
        .task(id: seriesKey) {
            guard scenePhase == .active else { return }
            guard showsTreatments && allowsTherapyCharts && showIOBCOB else {
                therapySeries = TherapyChartSeries()
                return
            }
            let result = await TherapyMetricsManager.shared.chart(from: therapyStart, to: therapyEnd)
            guard !Task.isCancelled else { return }
            therapySeries = result
        }
        .onReceive(NotificationCenter.default.publisher(for: TherapyMetricsManager.changed)) { _ in
            if scenePhase == .active { therapyRevision &+= 1; experimentalRevision &+= 1 }
        }
        .task(id: experimentalKey) {
            guard scenePhase == .active else { return }
            // The IOB capsule reads what is left of each insulin even where the curves are hidden (a locked screen).
            let plots = await ExperimentalChartInputs.plots(
                chartState: chartState, dataStart: therapyStart, dataEnd: therapyEnd,
                showsInsulin: showsTreatments && allowsTherapyCharts, computesOnBoard: showsTreatments)
            guard !Task.isCancelled else { return }
            experimentalPlots = plots
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            // Defaults can change on any thread; compare on the main queue.
            DispatchQueue.main.async {
                let signature = ExperimentalChartInputs.settingsSignature()
                if signature != experimentalSettingsSignature { experimentalSettingsSignature = signature }
            }
        }
        .onDisappear {
            rangeOverlay.cancel()
        }
    }

    private var forecastEnd: GlucoseChartExperimentalPlots.PredictionPoint? {
        experimentalPlots.shownForecastEnd(from: chartState.startDate, to: chartState.endDate, now: Date())
    }

    private func updateRange(magnification: CGFloat) {
        guard !hasUpdatedRangeDuringPinch else { return }

        let threshold = ConstantsHomeView.mainChartZoomMagnificationThreshold
        let newRange: RootHomeChartRange?

        // One pinch changes one range step as soon as it crosses the deliberate threshold.
        if magnification >= 1 + threshold {
            newRange = selectedRange.nextShorterRange
        } else if magnification <= 1 - threshold {
            newRange = selectedRange.nextLongerRange
        } else {
            newRange = nil
        }

        guard let newRange else { return }

        hasUpdatedRangeDuringPinch = true
        cursor = nil
        selectedRange = newRange
        showRangeOverlay()
    }

    // MARK: - Capsules at "now"

    /// The capsules and the moment the line stands at.
    private struct NowCapsules {
        let date: Date
        let items: [ChartNowCapsule]
        let isHistorical: Bool
        /// The insulin behind the IOB capsule when its value comes from the insulin curves.
        let onBoard: [GlucoseChartExperimentalPlots.OnBoard]?
        let metrics: TherapyMetricsSnapshot?
    }

    /// IOB above COB, each where the old panel or the active insulin card showed it. Hidden under the cursor, whose
    /// card says the same for its moment.
    private var nowCapsules: NowCapsules? {
        guard showsTreatments, cursor == nil, let therapy = nowTherapy else { return nil }
        let date = therapy.referenceDate
            ?? GlucoseChartNowMarker.anchorDate(latestReading: chartState.bgReadingDates.last, now: Date())
        let metrics = therapy.loop.therapyMetrics
        let isHistorical = therapy.referenceDate != nil
        let usesCurves = insulinsEnabled && metrics?.iob.source == .local
        var onBoard: [GlucoseChartExperimentalPlots.OnBoard]?
        if usesCurves, let now = experimentalPlots.onBoardNow {
            // Scrolled back, the drawn curves say what was left then; hidden curves cannot.
            onBoard = isHistorical ? (allowsTherapyCharts ? experimentalPlots.onBoard(at: date) : nil) : now
        }
        // Summed apart so that the call stays quick to type-check.
        let curveUnits: Double? = onBoard.map { doses in doses.filter(\.countsTowardIOB).reduce(0.0) { $0 + $1.units } }
        let metricIOB: Double? = metrics.flatMap { $0.iob.value(at: $0.iob.referenceDate) }
        let iob = GlucoseChartNowMarker.iob(curves: insulinsEnabled, isLocal: metrics?.iob.source == .local, curveUnits: curveUnits,
                                            hasDoses: allowsTherapyCharts && onBoard?.isEmpty == false,
                                            showsMetric: therapy.showsSummary && metrics != nil && therapy.loop.showsIOB,
                                            metric: metricIOB)
        var cob = GlucoseChartNowMarker.Amount.hidden
        if therapy.showsSummary, therapy.loop.showsCOB, let metric = metrics?.cob {
            cob = metric.value(at: metric.referenceDate).map(GlucoseChartNowMarker.Amount.value) ?? .unavailable
        }
        let items = [ChartNowCapsule.iob(iob, metric: metrics?.iob), ChartNowCapsule.cob(cob, metric: metrics?.cob)].compactMap { $0 }
        guard !items.isEmpty else { return nil }
        return NowCapsules(date: date, items: items, isHistorical: isHistorical, onBoard: onBoard, metrics: metrics)
    }

    /// A tap on a capsule: the insulin list for the curves' IOB, the calculation's details for xDrip's own or the
    /// main phone's numbers, and the pump or AID status for theirs.
    private func showDetails(_ kind: ChartNowCapsule.Kind, _ capsules: NowCapsules) {
        guard nowTherapy?.opensDetails == true else { return }
        if kind == .iob, let onBoard = capsules.onBoard {
            nowDetails = .insulin(onBoard, isHistorical: capsules.isHistorical)
            return
        }
        let isIOB = kind == .iob
        guard let metric = isIOB ? capsules.metrics?.iob : capsules.metrics?.cob,
              metric.source == .local || metric.source == .remote else {
            nowTherapy?.showAIDStatus()
            return
        }
        nowDetails = .metric(metric, isIOB: isIOB)
    }

    // MARK: - Cursor

    /// A new touch clears the cursor. It starts a new one at once when it lands on the glucose line,
    /// as in JugglucoNG, or once the finger has been held still; otherwise it pans the chart.
    private func beginTouch(at location: CGPoint) {
        touchMode = .undecided
        cursor = nil
        guard cursorEnabled else { return }
        if let target = cursorTarget(atX: location.x), let mgDl = target.mgDl, let lineY = cursorGeometry.y(forMgDl: mgDl),
           abs(location.y - lineY) <= Layout.cursorLineTouchDistance {
            startCursor(atX: location.x)
            return
        }
        let hold = DispatchWorkItem {
            guard touchMode == .undecided else { return }
            // Undo the few points the chart moved before the hold was recognised.
            scrollCoordinator.cancelDrag()
            updateChartStateIfNeeded()
            startCursor(atX: location.x)
        }
        cursorHold = hold
        DispatchQueue.main.asyncAfter(deadline: .now() + Layout.cursorHoldDelay, execute: hold)
    }

    private func startCursor(atX x: CGFloat) {
        touchMode = .cursor
        scrollCoordinator.stopDeceleration()
        moveCursor(toX: x)
    }

    private func moveCursor(toX x: CGFloat) {
        guard let target = cursorTarget(atX: x) else { return }
        // A light tick for each new reading under the finger, as JugglucoNG's scrub haptic.
        if target.date != cursor?.date { UISelectionFeedbackGenerator().selectionChanged() }
        cursor = target
    }

    private func cancelCursorHold() {
        cursorHold?.cancel()
        cursorHold = nil
    }

    /// The reading nearest the touch, within 15 minutes; past the newest reading, the forecast
    /// point while one is drawn; otherwise just the time, without a glucose value.
    private func cursorTarget(atX x: CGFloat) -> GlucoseChartCursor? {
        guard let date = cursorGeometry.date(atX: x) else { return nil }
        let dates = chartState.bgReadingDates
        let values = chartState.bgReadingValues
        if let newest = dates.last, date > newest.addingTimeInterval(ExperimentalCompanionForecast.stepSeconds / 2),
           let point = experimentalPlots.prediction.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }),
           point.date > newest, abs(point.date.timeIntervalSince(date)) <= ExperimentalCompanionForecast.stepSeconds {
            return GlucoseChartCursor(date: point.date, mgDl: point.mgDl, isForecast: true)
        }
        if let index = Self.nearestIndex(in: dates, to: date), index < values.count,
           abs(dates[index].timeIntervalSince(date)) <= Layout.cursorMaximumReadingDistance {
            return GlucoseChartCursor(date: dates[index], mgDl: values[index])
        }
        return GlucoseChartCursor(date: date, mgDl: nil)
    }

    /// Binary search in ascending dates for the one closest to `date`.
    static func nearestIndex(in dates: [Date], to date: Date) -> Int? {
        guard !dates.isEmpty else { return nil }
        var low = 0
        var high = dates.count - 1
        while low < high {
            let middle = (low + high) / 2
            if dates[middle] < date { low = middle + 1 } else { high = middle }
        }
        if low > 0, abs(dates[low - 1].timeIntervalSince(date)) <= abs(dates[low].timeIntervalSince(date)) { return low - 1 }
        return low
    }

    /// The insulin on board, xDrip's own IOB/COB where the experimental insulins are off, and the
    /// doses logged at the cursor's moment.
    private func cursorDetails(for cursor: GlucoseChartCursor) -> ChartCursorCard.Details {
        var details = ChartCursorCard.Details()
        details.onBoard = experimentalPlots.onBoard(at: cursor.date)
        details.heartRate = experimentalPlots.heartRate(at: cursor.date)
        details.stepsPerMinute = experimentalPlots.stepsPerMinute(at: cursor.date)
        if details.onBoard.isEmpty {
            details.therapyIOB = Self.nearestAmount(in: hasIOB ? therapySeries.iob : [], to: cursor.date)
            details.therapyCOB = Self.nearestAmount(in: hasCOB ? therapySeries.cob : [], to: cursor.date)
        }
        guard showsTreatments, !cursor.isForecast else { return details }
        let pressureWindow = ConstantsGlucoseChartSwiftUI.experimentalBloodPressureCursorWindow
        details.bloodPressure = experimentalPlots.bloodPressurePoints(from: cursor.date.addingTimeInterval(-pressureWindow),
                                                                      to: cursor.date.addingTimeInterval(pressureWindow))
            .suffix(3).map { ChartCursorCard.bloodPressureText($0) }
        let window = ExperimentalCompanionForecast.stepSeconds / 2
        let points = chartState.treatmentPoints
        var doses: [ChartCursorCard.Dose] = []
        for point in points.boluses where abs(point.date.timeIntervalSince(cursor.date)) <= window {
            doses.append(ChartCursorCard.Dose(id: "bolus-\(point.date.timeIntervalSince1970)", title: TreatmentType.Insulin.asString(),
                                              insulin: InsulinProfile.matching(notes: point.notes)?.shortName,
                                              amount: ChartCursorCard.units(point.treatmentValue)))
        }
        for point in points.basalInjections where abs(point.date.timeIntervalSince(cursor.date)) <= window {
            doses.append(ChartCursorCard.Dose(id: "basal-\(point.date.timeIntervalSince1970)", title: TreatmentType.BasalInjection.asString(),
                                              insulin: InsulinProfile.matching(notes: point.notes)?.shortName,
                                              amount: ChartCursorCard.units(point.treatmentValue)))
        }
        for point in points.carbs where abs(point.date.timeIntervalSince(cursor.date)) <= window {
            doses.append(ChartCursorCard.Dose(id: "carbs-\(point.date.timeIntervalSince1970)", title: TreatmentType.Carbs.asString(),
                                              insulin: nil, amount: ChartCursorCard.grams(point.treatmentValue)))
        }
        details.doses = doses
        return details
    }

    private static func nearestAmount(in points: [TherapyChartPoint], to date: Date) -> Double? {
        guard let nearest = points.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }),
              abs(nearest.date.timeIntervalSince(date)) <= 5 * 60 else { return nil }
        return nearest.amount
    }

    private func showRangeOverlay() {
        rangeOverlay.cancel()

        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            rangeOverlay.value = true
        }

        // The owner schedules a value change without retaining this view and its old work item.
        rangeOverlay.schedule(
            false,
            after: ConstantsHomeView.mainChartZoomOverlayVisibleDuration,
            animation: .easeOut(duration: ConstantsHomeView.mainChartZoomOverlayFadeDuration)
        )
    }
}

/// Historical overview chart and the active main-chart window.
struct RootHomeMiniChartView: View {
    @AppStorage(UserDefaults.Key.targetMarkValue.rawValue) private var targetValueInMgDl = 0.0
    // The overview draws glucose as the main chart does (Settings > Experimental > Chart and Home).
    @AppStorage("experimentalGlucoseChartStyle") private var glucoseChartStyle = ExperimentalGlucoseChartStyle.points
    let miniChartHoursToShow: Double
    let chartState: GlucoseChartState
    let scrollCoordinator: GlucoseChartScrollCoordinator
    let updateChartStateIfNeeded: () -> Void
    let finishChartScroll: () -> Void
    let cycleMiniChartHoursToShow: () -> Void
    /// The phone's look: lower, with the target range as a band and a frame around the main chart's window.
    var usesHomeStyle = false

    /// `nil` until a new drag is classified. The result is then held for the whole gesture because
    /// the active window moves away from its original touch point during a valid drag.
    @State private var activeWindowDragIsEnabled: Bool?

    private enum Layout {
        static let chartHeight: CGFloat = 60
        static let homeChartHeight: CGFloat = 42
        static let homeCornerRadius: CGFloat = 12
        /// A short window on a long overview stays wide enough to see and to grab.
        static let minimumWindowWidth: CGFloat = 16
    }

    var body: some View {
        GeometryReader { geometry in
            let overviewStartDate = chartState.startDate
            let edgeInsetTimeInterval = overviewEdgeInsetTimeInterval(chartWidth: geometry.size.width)
            let renderedOverviewEndDate = chartState.endDate.addingTimeInterval(edgeInsetTimeInterval)

            ZStack(alignment: .leading) {
                GlucoseChartView(
                    glucoseChartType: .miniChart,
                    bgReadingValues: nil,
                    bgReadingDates: nil,
                    isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl,
                    urgentLowLimitInMgDl: UserDefaults.standard.urgentLowMarkValue,
                    lowLimitInMgDl: UserDefaults.standard.lowMarkValue,
                    highLimitInMgDl: UserDefaults.standard.highMarkValue,
                    urgentHighLimitInMgDl: UserDefaults.standard.urgentHighMarkValue,
                    targetValueInMgDl: targetValueInMgDl,
                    liveActivityType: nil,
                    hoursToShowScalingHours: miniChartHoursToShow,
                    glucoseCircleDiameterScalingHours: miniChartHoursToShow,
                    overrideChartHeight: geometry.size.height,
                    overrideChartWidth: geometry.size.width,
                    highContrast: nil,
                    chartState: chartState
                )
                .experimentalPlots(.styleOnly(glucoseChartStyle))
                .homeStyle(usesHomeStyle)
                .overlay(alignment: .topLeading) {
                    windowFrame(in: geometry.size, overviewStartDate: overviewStartDate, overviewEndDate: renderedOverviewEndDate)
                }
                .transaction { transaction in
                    transaction.animation = nil
                }
                .contentShape(Rectangle())
                // Treat the fixed mini-chart as a scrubber: moving its active window updates the shared
                // coordinator and therefore the main chart, while the overview data stays stationary.
                .gesture(
                    DragGesture(minimumDistance: 5)
                        .onChanged { value in
                            if activeWindowDragIsEnabled == nil {
                                activeWindowDragIsEnabled = activeWindowContains(
                                    xPosition: value.startLocation.x,
                                    chartWidth: geometry.size.width,
                                    overviewStartDate: overviewStartDate,
                                    overviewEndDate: renderedOverviewEndDate
                                )
                            }

                            guard activeWindowDragIsEnabled == true else { return }

                            scrollCoordinator.updateVisibleRangeFromOverview(
                                value: value,
                                overviewStartDate: overviewStartDate,
                                overviewEndDate: renderedOverviewEndDate,
                                leadingEdgeInsetTimeInterval: edgeInsetTimeInterval,
                                chartWidth: geometry.size.width
                            )
                            updateChartStateIfNeeded()
                        }
                        .onEnded { value in
                            let shouldFinishDrag = activeWindowDragIsEnabled ?? activeWindowContains(
                                xPosition: value.startLocation.x,
                                chartWidth: geometry.size.width,
                                overviewStartDate: overviewStartDate,
                                overviewEndDate: renderedOverviewEndDate
                            )
                            activeWindowDragIsEnabled = nil

                            guard shouldFinishDrag else { return }

                            scrollCoordinator.finishUpdatingVisibleRangeFromOverview(
                                value: value,
                                overviewStartDate: overviewStartDate,
                                overviewEndDate: renderedOverviewEndDate,
                                leadingEdgeInsetTimeInterval: edgeInsetTimeInterval,
                                chartWidth: geometry.size.width
                            )
                            finishChartScroll()
                        }
                )
                .simultaneousGesture(TapGesture(count: 2).onEnded(cycleMiniChartHoursToShow))
                .clipped()
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
        }
        .frame(height: usesHomeStyle ? Layout.homeChartHeight : Layout.chartHeight)
        .clipShape(RoundedRectangle(cornerRadius: usesHomeStyle ? Layout.homeCornerRadius : 0, style: .continuous))
    }

    /// The part of the overview that the main chart shows, framed on the phone where the other look dims the rest.
    @ViewBuilder private func windowFrame(in size: CGSize, overviewStartDate: Date, overviewEndDate: Date) -> some View {
        if usesHomeStyle, let window = activeWindow(chartWidth: size.width, overviewStartDate: overviewStartDate,
                                                    overviewEndDate: overviewEndDate) {
            let width = min(max(window.upperBound - window.lowerBound, Layout.minimumWindowWidth), size.width)
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            shape
                .fill(ConstantsGlucoseChartSwiftUI.homeWindowFillColor)
                .overlay(shape.strokeBorder(ConstantsGlucoseChartSwiftUI.homeWindowColor, lineWidth: 1.4))
                .frame(width: width, height: size.height)
                .offset(x: min(max(window.upperBound - width, 0), size.width - width))
                .allowsHitTesting(false)
        }
    }

    /// Converts the active window's dates into the same extended coordinate space used to render
    /// the mini-chart, so only touches that begin within the visible window can move it.
    private func activeWindowContains(
        xPosition: CGFloat,
        chartWidth: CGFloat,
        overviewStartDate: Date,
        overviewEndDate: Date
    ) -> Bool {
        guard let window = activeWindow(chartWidth: chartWidth, overviewStartDate: overviewStartDate, overviewEndDate: overviewEndDate)
        else { return false }

        return xPosition >= window.lowerBound && xPosition <= window.upperBound
    }

    /// The visible part of the main chart's window, in points; nil while it lies outside the overview.
    private func activeWindow(chartWidth: CGFloat, overviewStartDate: Date, overviewEndDate: Date) -> ClosedRange<CGFloat>? {
        guard chartWidth > 0,
              let activeWindowStartDate = chartState.overlayWindowStartDate,
              let activeWindowEndDate = chartState.overlayWindowEndDate,
              activeWindowStartDate < activeWindowEndDate else {
            return nil
        }

        let overviewTimeInterval = overviewEndDate.timeIntervalSince(overviewStartDate)
        let visibleActiveStartDate = max(activeWindowStartDate, overviewStartDate)
        let visibleActiveEndDate = min(activeWindowEndDate, overviewEndDate)

        guard overviewTimeInterval > 0, visibleActiveStartDate < visibleActiveEndDate else { return nil }

        let activeStartX = CGFloat(visibleActiveStartDate.timeIntervalSince(overviewStartDate) / overviewTimeInterval) * chartWidth
        let activeEndX = CGFloat(visibleActiveEndDate.timeIntervalSince(overviewStartDate) / overviewTimeInterval) * chartWidth

        return activeStartX...activeEndX
    }

    /// Uses one time-equivalent inset for both rounded corners without changing chart data. The
    /// trailing span protects the `now` edge. The overview-only clamp protects the leading edge.
    private func overviewEdgeInsetTimeInterval(chartWidth: CGFloat) -> TimeInterval {
        let visibleTimeInterval = chartState.endDate.timeIntervalSince(chartState.startDate)
        return ConstantsGlucoseChartSwiftUI.miniChartEdgeInsetTimeInterval(
            visibleTimeInterval: visibleTimeInterval,
            chartWidth: chartWidth
        )
    }
}

/// Compact legend for the Apple Health activity along the bottom of the chart: which colour is steps, which heart rate.
struct HealthActivityLegend: View {
    let showsSteps: Bool
    let showsHeartRate: Bool

    var body: some View {
        HStack(spacing: 8) {
            if showsSteps {
                HStack(spacing: 3) {
                    Circle().fill(ConstantsGlucoseChartSwiftUI.experimentalActivityStepsColor).frame(width: 7, height: 7)
                    Text(ExperimentalChartTexts.steps).font(.caption2).foregroundStyle(ConstantsAppColors.secondaryText).lineLimit(1)
                }
            }
            if showsHeartRate {
                HStack(spacing: 3) {
                    Circle().fill(ConstantsGlucoseChartSwiftUI.experimentalActivityHeartRateColor).frame(width: 7, height: 7)
                    Text(ExperimentalChartTexts.heartRate).font(.caption2).foregroundStyle(ConstantsAppColors.secondaryText).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(ConstantsAppColors.homePanelBackground.opacity(0.75), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// One capsule at "now": the insulin or the carbs still on board.
struct ChartNowCapsule: Identifiable {
    enum Kind { case iob, cob }

    let kind: Kind
    let number: String
    let unit: String
    /// The numbers another phone sent (`ExperimentalRemoteIob`).
    let isRemote: Bool
    let accessibilityName: String
    var id: Kind { kind }

    var symbol: String { kind == .iob ? "drop.fill" : GlucoseChartTreatmentStyle.carbsSymbol }
    var color: Color { kind == .iob ? GlucoseChartTreatmentStyle.bolusColor : GlucoseChartTreatmentStyle.carbsColor }

    static func iob(_ amount: GlucoseChartNowMarker.Amount, metric: TherapyMetricState?) -> Self? {
        // One decimal below ten units, as the insulin card had it.
        make(.iob, amount, metric: metric, unit: ExperimentalTexts.text("chartNow.units", "U")) { $0 < 10 ? 1 : 0 }
    }

    static func cob(_ amount: GlucoseChartNowMarker.Amount, metric: TherapyMetricState?) -> Self? {
        make(.cob, amount, metric: metric, unit: ExperimentalTexts.text("chartNow.grams", "g")) { _ in 0 }
    }

    private static func make(_ kind: Kind, _ amount: GlucoseChartNowMarker.Amount, metric: TherapyMetricState?,
                             unit: String, decimals: (Double) -> Int) -> Self? {
        let isIOB = kind == .iob
        let number: String
        switch amount {
        case .hidden: return nil
        case .unavailable: number = "–"
        case let .value(value): number = value.formatted(.number.precision(.fractionLength(decimals(value))))
        }
        let isRemote = metric?.source == .remote
        let name = isRemote
            ? ExperimentalTexts.text(isIOB ? "remoteIobAccessibility" : "remoteCobAccessibility",
                                     isIOB ? "Insulin on board from the main phone" : "Carbohydrates on board from the main phone")
            : metric?.accessibilityName(isIOB: isIOB) ?? (isIOB ? "IOB" : "COB")
        return Self(kind: kind, number: number, unit: unit, isRemote: isRemote, accessibilityName: name)
    }
}

/// The line at "now", the dots where the insulin and carb curves cross it, and the capsules beside it.
struct ChartNowMarker: View {
    let geometry: GlucoseChartNowMarker.Geometry
    let capsules: [ChartNowCapsule]
    let isHistorical: Bool
    let select: (ChartNowCapsule.Kind) -> Void

    var body: some View {
        ChartNowMarkerLayout(geometry: geometry) {
            Rectangle()
                .fill(ConstantsAppColors.primaryText.opacity(0.35))
                .allowsHitTesting(false)
                .layoutValue(key: ChartNowMarkerLayout.PartKey.self, value: .line)
            if geometry.insulinY != nil {
                dot(GlucoseChartTreatmentStyle.bolusColor, .insulinDot)
            }
            if geometry.carbsY != nil {
                dot(GlucoseChartTreatmentStyle.carbsColor, .carbsDot)
            }
            ForEach(capsules) { capsule in
                Button {
                    select(capsule.kind)
                } label: {
                    label(capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(capsule.accessibilityName)
                .accessibilityValue("\(capsule.number) \(capsule.unit)")
            }
        }
    }

    private func dot(_ color: Color, _ part: ChartNowMarkerLayout.Part) -> some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
            .allowsHitTesting(false)
            .layoutValue(key: ChartNowMarkerLayout.PartKey.self, value: part)
    }

    private func label(_ capsule: ChartNowCapsule) -> some View {
        HStack(spacing: 4) {
            Image(systemName: capsule.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(capsule.color)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(capsule.number)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ConstantsAppColors.primaryText)
                Text(capsule.unit)
                    .font(.system(size: 12))
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
            if capsule.isRemote {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 9))
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
        // A scrolled-back value is dimmed, as the panel dimmed it.
        .opacity(isHistorical ? 0.7 : 1)
        .padding(.horizontal, 8)
        .frame(height: GlucoseChartNowMarker.capsuleHeight)
        .background(ConstantsAppColors.homePanelBackground.opacity(0.92), in: Capsule())
        .overlay(Capsule().strokeBorder(capsule.color.opacity(0.75), lineWidth: 1))
        .contentShape(Capsule())
    }
}

/// The entry being typed, before it is saved: a dashed line at its time with the type and amount at the top.
struct ChartDraftMarker: View {
    let mark: TreatmentDraftMark
    let plot: CGRect
    let x: CGFloat

    var body: some View {
        let color = TreatmentEntryColors.tint(for: mark.type)

        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: x, y: plot.minY))
                path.addLine(to: CGPoint(x: x, y: plot.maxY))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))

            ChartCursorCardLayout(centerX: x, inset: 6) {
                HStack(spacing: 5) {
                    Image(systemName: mark.type.iconSystemName)
                        .font(.system(size: 10, weight: .semibold))
                    if let amount = mark.amount {
                        Text(amount)
                            .font(.system(size: 14, weight: .bold))
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(TreatmentEntryColors.text(on: mark.type))
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(color, in: Capsule())
            }
            .padding(.top, plot.minY + 6)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Places the line, its dots and the capsules where `GlucoseChartNowMarker` puts them, at the capsules' own sizes.
struct ChartNowMarkerLayout: Layout {
    enum Part { case capsule, line, insulinDot, carbsDot }

    struct PartKey: LayoutValueKey {
        static let defaultValue = Part.capsule
    }

    let geometry: GlucoseChartNowMarker.Geometry

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let capsules = subviews.filter { $0[PartKey.self] == .capsule }
        let placement = GlucoseChartNowMarker.placement(geometry, sizes: capsules.map { $0.sizeThatFits(.unspecified) })
        for (capsule, frame) in zip(capsules, placement.capsules) {
            capsule.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
        let x = bounds.minX + min(max(geometry.anchorX, geometry.plot.minX), geometry.plot.maxX)
        for subview in subviews {
            switch subview[PartKey.self] {
            case .capsule:
                break
            case .line:
                subview.place(at: CGPoint(x: x, y: bounds.minY + placement.line.lowerBound), anchor: .top,
                              proposal: ProposedViewSize(width: 1, height: placement.line.upperBound - placement.line.lowerBound))
            case .insulinDot:
                subview.place(at: CGPoint(x: x, y: bounds.minY + (geometry.insulinY ?? 0)), anchor: .center, proposal: .unspecified)
            case .carbsDot:
                subview.place(at: CGPoint(x: x, y: bounds.minY + (geometry.carbsY ?? 0)), anchor: .center, proposal: .unspecified)
            }
        }
    }
}

/// A capsule's details.
enum ChartNowDetails: Identifiable {
    case insulin([GlucoseChartExperimentalPlots.OnBoard], isHistorical: Bool)
    case metric(TherapyMetricState, isIOB: Bool)

    var id: String {
        switch self {
        case .insulin: return "insulin"
        case let .metric(_, isIOB): return isIOB ? "iob" : "cob"
        }
    }
}

/// The insulin still on board behind the blue capsule: what the active insulin card and the legend showed.
struct InsulinOnBoardDetails: View {
    let onBoard: [GlucoseChartExperimentalPlots.OnBoard]
    let isHistorical: Bool

    private var iob: Double { onBoard.filter(\.countsTowardIOB).reduce(0) { $0 + $1.units } }
    private var basal: Double { onBoard.filter { !$0.countsTowardIOB }.reduce(0) { $0 + $1.units } }
    private var effective: Double { onBoard.filter(\.countsTowardIOB).reduce(0) { $0 + $1.effectiveUnits } }

    var body: some View {
        List {
            Section {
                LabeledContent("IOB", value: ChartCursorCard.units(iob))
                // How much of it works right now (JugglucoNG eIOB); only known for the present.
                if !isHistorical && iob > ChartCursorCard.minimumUnits {
                    LabeledContent("eIOB", value: ChartCursorCard.units(effective))
                }
                if basal > ChartCursorCard.minimumUnits {
                    LabeledContent(ExperimentalTexts.text("chartNow.basal", "Basal"), value: ChartCursorCard.units(basal))
                }
            } footer: {
                Text(ExperimentalTexts.text("chartNow.curveNote", "Units still to act. The blue area shows how fast they act."))
            }
            Section {
                ForEach(onBoard) { item in
                    LabeledContent {
                        Text(ChartCursorCard.units(item.units))
                            .monospacedDigit()
                    } label: {
                        HStack(spacing: 8) {
                            Circle().fill(item.color).frame(width: 9, height: 9)
                            VStack(alignment: .leading) {
                                Text(item.name)
                                if let activeUntil = item.activeUntil {
                                    Text(String(format: ChartCursorCard.untilFormat, ChartCursorCard.time(activeUntil)))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(ExperimentalTexts.text("chartNow.insulinTitle", "Insulin on board"))
    }
}

/// JugglucoNG's cursor card: when, the glucose then, the insulin still acting at that moment and
/// the doses logged at it.
struct ChartCursorCard: View {
    struct Dose: Identifiable {
        let id: String
        let title: String
        let insulin: String?
        let amount: String
    }

    struct Details {
        var onBoard: [GlucoseChartExperimentalPlots.OnBoard] = []
        /// xDrip's own IOB and COB, shown when the experimental insulins are off.
        var therapyIOB: Double?
        var therapyCOB: Double?
        var doses: [Dose] = []
        /// Apple Health activity of the bucket under the cursor.
        var heartRate: Double?
        var stepsPerMinute: Double?
        /// Apple Health blood pressure measured around the cursor's moment, oldest first.
        var bloodPressure: [String] = []
    }

    let cursor: GlucoseChartCursor
    let details: Details

    static let minimumUnits = 0.005
    static var iobFormat: String { ExperimentalTexts.text("iobValue", "IOB %@") }
    static var eiobFormat: String { ExperimentalTexts.text("eiobValue", "eIOB %@") }
    static var cobFormat: String { ExperimentalTexts.text("cobValue", "COB %@") }
    static var basalFormat: String { ExperimentalTexts.text("basalOnBoardValue", "Basal %@") }
    static var untilFormat: String { ExperimentalTexts.text("activeUntil", "until %@") }

    /// Insulin units: one decimal below ten units, as JugglucoNG's card.
    static func units(_ value: Double) -> String {
        String(format: ExperimentalTexts.text("unitsValue", "%@ U"),
               value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0))))
    }

    static func grams(_ value: Double) -> String {
        String(format: ExperimentalTexts.text("gramsValue", "%@ g"), value.formatted(.number.precision(.fractionLength(0))))
    }

    /// The time, with the weekday when it is not today.
    static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    private static func glucose(_ mgDl: Double) -> String {
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        return "\(mgDl.mgDlToMmolAndToString(mgDl: isMgDl)) \(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)"
    }

    static var heartRateFormat: String { ExperimentalTexts.text("healthActivity.heartRateValue", "%@ bpm") }
    static var stepsFormat: String { ExperimentalTexts.text("healthActivity.stepsValue", "%@ steps/min") }

    static func bloodPressureText(_ point: GlucoseChartExperimentalPlots.BloodPressurePoint) -> String {
        let pressure = String(format: ExperimentalTexts.text("healthActivity.bloodPressureValue", "%@ mmHg"),
                              "\(point.systolic)/\(point.diastolic)")
        guard let pulse = point.pulse else { return pressure }
        return pressure + " · " + String(format: heartRateFormat, String(pulse))
    }

    private var iob: Double { details.onBoard.filter(\.countsTowardIOB).reduce(0) { $0 + $1.units } }

    /// Heart rate and walking pace from Apple Health, when the chart shows them.
    private var activityLine: String? {
        let parts = [details.heartRate.map { String(format: Self.heartRateFormat, $0.formatted(.number.precision(.fractionLength(0)))) },
                     details.stepsPerMinute.map { String(format: Self.stepsFormat, $0.formatted(.number.precision(.fractionLength(0)))) }]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var therapyLine: String? {
        let parts = [details.therapyIOB.map { String(format: Self.iobFormat, Self.units($0)) },
                     details.therapyCOB.map { String(format: Self.cobFormat, Self.grams($0)) }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(Self.time(cursor.date))
                if cursor.isForecast {
                    Text(ExperimentalTexts.text("cursorForecast", "forecast"))
                        .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalPredictionColor)
                }
            }
            .font(.caption2)
            .foregroundStyle(ConstantsAppColors.secondaryText)

            if let mgDl = cursor.mgDl {
                Text(Self.glucose(mgDl))
                    .font(.subheadline.weight(.semibold))
            }

            if iob > Self.minimumUnits {
                Text(String(format: Self.iobFormat, Self.units(iob)))
                    .fontWeight(.semibold)
            }
            ForEach(details.onBoard) { item in
                HStack(spacing: 4) {
                    Circle().fill(item.color).frame(width: 6, height: 6)
                    Text(item.name)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                    Text(Self.units(item.units))
                }
            }
            if let therapyLine {
                Text(therapyLine)
            }
            if let activityLine {
                Text(activityLine)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
            ForEach(Array(details.bloodPressure.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalBloodPressureColor)
            }
            ForEach(details.doses) { dose in
                Text([dose.title, dose.insulin, dose.amount].compactMap { $0 }.joined(separator: " "))
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .foregroundStyle(ConstantsAppColors.primaryText)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(ConstantsAppColors.homePanelBackground.opacity(0.95),
                    in: RoundedRectangle(cornerRadius: ConstantsHomeView.standardCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Places the cursor card centred over the cursor, kept inside the chart's edges.
struct ChartCursorCardLayout: Layout {
    /// The cursor's x, from the chart's leading edge.
    let centerX: CGFloat
    let inset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let card = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: proposal.width ?? card.width, height: card.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let size = card.sizeThatFits(.unspecified)
        let leading = bounds.minX + inset
        let trailing = max(bounds.maxX - size.width - inset, leading)
        let x = min(max(bounds.minX + centerX - size.width / 2, leading), trailing)
        card.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(size))
    }
}

/// Insulin acting soon that food does not cover (`ExperimentalIobCobRisk`).
struct UncoveredInsulinChip: View {
    let units: Double
    let isVeryLow: Bool

    var body: some View {
        Label(Self.text(units: units, isVeryLow: isVeryLow), systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .monospacedDigit()
            .lineLimit(2)
            .foregroundStyle(isVeryLow ? Color(.systemRed) : Color(.systemOrange))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(ConstantsAppColors.homePanelBackground.opacity(0.85),
                        in: RoundedRectangle(cornerRadius: ConstantsHomeView.standardCornerRadius, style: .continuous))
            .accessibilityElement(children: .combine)
    }

    static func text(units: Double, isVeryLow: Bool) -> String {
        let amount = String(format: ExperimentalTexts.text("unitsValue", "%@ U"), units.formatted(.number.precision(.fractionLength(1))))
        return String(format: isVeryLow
            ? ExperimentalTexts.text("uncoveredInsulinVeryLow", "%@ not covered by food: glucose may go very low")
            : ExperimentalTexts.text("uncoveredInsulinLow", "%@ not covered by food: glucose may go low"), amount)
    }
}

/// JugglucoNG's dose hint beside IOB: carbs for a fall under way, or a correction for a high that
/// is not coming down. Arithmetic on the logged treatments, not advice.
struct DoseHintChip: View {
    let hint: GlucoseChartExperimentalPlots.DoseHint

    private var text: String {
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let target = "\(hint.targetMgDl.mgDlToMmolAndToString(mgDl: isMgDl)) \(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)"
        if hint.isCarbs {
            return String(format: ExperimentalTexts.text("doseHintCarbs", "Hint: %@ carbs, below %@ in ~%ld min"),
                          ChartCursorCard.grams(hint.amount), target, hint.minutesAhead ?? 0)
        }
        return String(format: ExperimentalTexts.text("doseHintInsulin", "Hint: %@ correction to %@"), ChartCursorCard.units(hint.amount), target)
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .monospacedDigit()
            .lineLimit(2)
            .foregroundStyle(ConstantsAppColors.primaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(ConstantsAppColors.homePanelBackground.opacity(0.85),
                        in: RoundedRectangle(cornerRadius: ConstantsHomeView.standardCornerRadius, style: .continuous))
            .accessibilityElement(children: .combine)
    }
}

/// Glucy's "jump to date": a day of the stored readings, shown around its noon.
struct ChartDateJumpSheet: View {
    let range: ClosedRange<Date>
    let show: (Date) -> Void
    let showNow: () -> Void
    @State private var date: Date
    @Environment(\.dismiss) private var dismiss

    init(range: ClosedRange<Date>, date: Date, show: @escaping (Date) -> Void, showNow: @escaping () -> Void) {
        self.range = range
        self.show = show
        self.showNow = showNow
        _date = State(initialValue: date)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker(ExperimentalTexts.text("chartDateJump.title", "Go to date"), selection: $date, in: range, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .padding(.horizontal)
            }
            .navigationTitle(ExperimentalTexts.text("chartDateJump.title", "Go to date"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Texts_Common.Cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(ExperimentalTexts.text("chartDateJump.show", "Show")) {
                        show(date)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button(ExperimentalTexts.text("chartDateJump.now", "Now")) {
                        showNow()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

