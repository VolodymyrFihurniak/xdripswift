//
//  SensorNoiseHistoryView.swift
//  xdrip
//
//  Created by Paul Plant on 16/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Charts
import SwiftUI

/// Detailed sensor-session noise history opened from sensor management.
///
/// The view shows the latest persisted measurements and a selectable chart built from the current
/// sensor session. It defaults to the newest visible chart point and returns there whenever the
/// user changes the displayed time range.
struct SensorNoiseHistoryView: View {
    @StateObject private var viewModel: SensorNoiseHistoryViewModel
    @State private var selectedRange = SensorNoiseHistoryRange.day
    @State private var selectedPoint: SensorNoiseHistoryPoint?
    @State private var sensorNoiseSensitivity = UserDefaults.standard.sensorNoiseSensitivity

    private let sensorID: String
    private let sensorStartDate: Date
    private let isMgDl: Bool
    private let currentMeasurementsDetail: String?
    /// Stores a new sensitivity for this screen's parent too.
    private let sensitivityChanged: (SensorNoiseSensitivity) -> Void

    init(
        sensorID: String,
        sensorStartDate: Date,
        sensorNoiseManager: SensorNoiseManager,
        isMgDl: Bool,
        currentMeasurementsDetail: String? = nil,
        sensitivityChanged: @escaping (SensorNoiseSensitivity) -> Void
    ) {
        self.sensitivityChanged = sensitivityChanged
        self.sensorID = sensorID
        self.sensorStartDate = sensorStartDate
        self.isMgDl = isMgDl
        self.currentMeasurementsDetail = currentMeasurementsDetail
        // Open directly on the widest meaningful range so the history view immediately shows the
        // full sensor context, while still letting the picker keep user changes during this session.
        _selectedRange = State(
            initialValue: SensorNoiseHistoryRange.availableRanges(
                sensorStartDate: sensorStartDate,
                sensorEndDate: nil
            ).last ?? .day
        )
        _viewModel = StateObject(
            wrappedValue: SensorNoiseHistoryViewModel(
                sensorID: sensorID,
                sensorStartDate: sensorStartDate,
                sensorNoiseManager: sensorNoiseManager
            )
        )
    }

    // MARK: - view

    var body: some View {
        List {
            if let snapshot = viewModel.snapshot {
                let ranges = SensorNoiseHistoryRange.availableRanges(sensorStartDate: snapshot.sensorStartDate, sensorEndDate: snapshot.sensorEndDate)
                // The picker hides ranges that are not useful for the current sensor age. If the old state
                // points at a hidden range, use the widest currently available range until the user picks another one.
                let range = ranges.contains(selectedRange) ? selectedRange : (ranges.last ?? .day)

                Section {
                    stateCard(snapshot: snapshot)
                }

                if ranges.count > 1 {
                    Section {
                        rangePicker(ranges, selected: range, snapshot: snapshot)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }

                Section {
                    noiseHistoryChart(snapshot: snapshot, range: range)
                        .padding(.vertical, 6)
                }

                Section {
                    HStack(alignment: .top, spacing: 12) {
                        average(snapshot.shortTermNoise, title: Texts_HomeView.sensorNoiseHistoryShortCompact)
                        average(snapshot.longTermNoise, title: Texts_HomeView.sensorNoiseHistoryLongCompact)
                        average(snapshot.persistentNoise, title: Texts_HomeView.sensorNoiseHistoryPersistentCompact)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("\(Texts_HomeView.noiseAverages), \(unit)")
                        .font(.headline)
                        .foregroundStyle(Color(.colorPrimary))
                        .textCase(nil)
                } footer: {
                    Text(Texts_HomeView.noiseFooter)
                }

                Section {
                    NavigationLink {
                        SensorNoiseSensitivitySelectionView(selectedSensitivity: sensorNoiseSensitivity) { sensitivity in
                            sensorNoiseSensitivity = sensitivity
                            sensitivityChanged(sensitivity)
                        }
                    } label: {
                        LabeledContent {
                            Text(sensorNoiseSensitivity.description)
                        } label: {
                            Text(Texts_SettingsView.sensorNoiseSensitivity)
                        }
                    }
                }
            } else {
                Section {
                    ProgressView(Texts_HomeView.sensorNoiseHistoryLoading)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 28)
                }
            }
        }
        .listSectionSpacing(14)
        .navigationTitle(Texts_HomeView.sensorManagementNoiseTitle)
        .navigationBarTitleDisplayMode(.large)
        .onlineHelp(.sensorNoise)
        .onAppear {
            viewModel.load()
            refreshSensorNoiseSensitivity()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sensorNoiseHistoryDidChange)) { notification in
            guard notification.object as? String == sensorID else { return }
            viewModel.reloadCachedHistory()
        }
        .onChange(of: selectedRange) { _ in
            selectedPoint = nil
        }
    }

    // MARK: - current measurements

    /// The word, what it means and the number behind it.
    private func stateCard(snapshot: SensorNoiseHistorySnapshot) -> some View {
        let state = displayState(snapshot: snapshot)
        return HStack(spacing: 14) {
            Image(systemName: "waveform.path.ecg")
                .font(.title3.weight(.semibold))
                .foregroundStyle(state.displayColor)
                .frame(width: 50, height: 50)
                .background(state.displayColor.opacity(0.2), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(state.localizedTitle)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(state.displayColor)
                Text(state.meaning)
                    .font(.subheadline)
                    .foregroundStyle(Color(.colorPrimary))
                if let noise = snapshot.shortTermNoise {
                    Text(String(format: Texts_HomeView.noiseLastHalfHourFormat, displayNoiseValue(noise) + " " + unit))
                        .font(.footnote)
                        .foregroundStyle(Color(.colorSecondary))
                }
                if let currentMeasurementsDetail {
                    Text(currentMeasurementsDetail)
                        .font(.footnote)
                        .foregroundStyle(Color(.colorSecondary))
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var unit: String { isMgDl ? Texts_Common.mgdl : Texts_Common.mmol }

    private func average(_ noise: Double?, title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(noise.map(displayNoiseValue) ?? "–")
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(noise.map { ConstantsSensorNoise.state(for: $0, sensitivity: sensorNoiseSensitivity).displayColor } ?? Color(.colorSecondary))
            Text(title)
                .font(.footnote)
                .foregroundStyle(Color(.colorSecondary))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Keeps the local display state aligned with the persisted app-wide setting.
    private func refreshSensorNoiseSensitivity() {
        sensorNoiseSensitivity = UserDefaults.standard.sensorNoiseSensitivity
    }

    private func displayState(snapshot: SensorNoiseHistorySnapshot) -> SensorNoiseState {
        ConstantsSensorNoise.displayState(
            rawState: snapshot.state,
            shortTermNoise: snapshot.shortTermNoise,
            longTermNoise: snapshot.longTermNoise,
            sensitivity: sensorNoiseSensitivity
        )
    }

    // MARK: - history chart

    private func rangePicker(_ ranges: [SensorNoiseHistoryRange], selected: SensorNoiseHistoryRange, snapshot: SensorNoiseHistorySnapshot) -> some View {
        Picker(Texts_HomeView.sensorNoiseHistoryRangeTitle, selection: Binding(get: { selected }, set: { selectedRange = $0 })) {
            ForEach(ranges) { range in
                Text(range.localizedTitle(sensorStartDate: snapshot.sensorStartDate, sensorEndDate: snapshot.sensorEndDate)).tag(range)
            }
        }
        .pickerStyle(.segmented)
    }

    /// The noise of the preceding half hour at each moment, over the zones of the chosen sensitivity.
    private func noiseHistoryChart(snapshot: SensorNoiseHistorySnapshot, range: SensorNoiseHistoryRange) -> some View {
        let chartData = SensorNoiseChartData(snapshot: snapshot, range: range, isMgDl: isMgDl, sensitivity: sensorNoiseSensitivity)

        return VStack(alignment: .leading, spacing: 10) {
            if chartData.points.isEmpty {
                VStack(spacing: 9) {
                    if viewModel.isBuildingHistory {
                        ProgressView()
                    } else {
                        Image(systemName: "waveform.path.ecg.rectangle")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(Color(.systemGray))
                    }

                    Text(viewModel.isBuildingHistory ? Texts_HomeView.sensorNoiseHistoryLoading : Texts_HomeView.sensorNoiseHistoryNoDataTitle)
                        .font(.subheadline)
                        .fontWeight(.semibold)

                    Text(Texts_HomeView.sensorNoiseHistoryNoDataMessage)
                        .font(.caption)
                        .foregroundStyle(Color(.colorSecondary))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 220)
            } else {
                chart(chartData: chartData)
                // The finger's moment replaces the explanation of the line.
                Text(selectedPoint.map(selectedText) ?? Texts_HomeView.noiseLineCaption)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(selectedPoint == nil ? Color(.colorSecondary) : Color(.colorPrimary))
            }
        }
    }

    /// "31 Dec 2026 at 07:50 · 0.35 mmol/L".
    private func selectedText(_ point: SensorNoiseHistoryPoint) -> String {
        let noise = point.shortTermNoise.map { displayNoiseValue($0) + " " + unit } ?? Texts_Common.notAvailable
        return point.timeStamp.formatted(date: .abbreviated, time: .shortened) + " · " + noise
    }

    private func chart(chartData: SensorNoiseChartData) -> some View {
        // Without a finger on the chart, the newest value.
        let marked = selectedPoint ?? chartData.points.last
        return Chart {
            ForEach(chartData.zones) { zone in
                RectangleMark(
                    xStart: .value("Start", chartData.domain.lowerBound),
                    xEnd: .value("End", chartData.domain.upperBound),
                    yStart: .value("Zone start", zone.start),
                    yEnd: .value("Zone end", zone.end)
                )
                .foregroundStyle(zone.state.displayColor.opacity(0.18))
                .annotation(position: .overlay, alignment: .bottomLeading) {
                    Text(zone.state.localizedTitle.lowercased())
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(zone.state.displayColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
                .accessibilityHidden(true)
            }

            ForEach(chartData.segments) { segment in
                LineMark(x: .value("Time", segment.startDate), y: .value("Noise", segment.startValue), series: .value("Segment", segment.id))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(segment.isFlatline ? ConstantsAppColors.urgent : ThemeColor.ink)

                LineMark(x: .value("Time", segment.endDate), y: .value("Noise", segment.endValue), series: .value("Segment", segment.id))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(segment.isFlatline ? ConstantsAppColors.urgent : ThemeColor.ink)
            }

            if selectedPoint == nil, let peak = chartData.peak, let noise = peak.shortTermNoise {
                PointMark(x: .value("Time", peak.timeStamp), y: .value("Noise", chartData.displayValue(noise)))
                    .symbolSize(60)
                    .foregroundStyle(ConstantsSensorNoise.state(for: noise, sensitivity: sensorNoiseSensitivity).displayColor)
                    .annotation(position: .top, spacing: 2, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text(String(format: Texts_HomeView.noisePeakFormat, chartData.peakTimeText(peak.timeStamp)))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(.colorPrimary))
                    }
            }

            if selectedPoint != nil, let marked {
                RuleMark(x: .value("Time", marked.timeStamp))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(ThemeColor.ink.opacity(0.65))
            }
            if let marked, let noise = marked.shortTermNoise {
                PointMark(x: .value("Time", marked.timeStamp), y: .value("Noise", chartData.displayValue(noise)))
                    .symbolSize(60)
                    .foregroundStyle(ConstantsSensorNoise.state(for: noise, sensitivity: sensorNoiseSensitivity).displayColor)
            }
        }
        .chartXAxis {
            if let xAxisDates = chartData.xAxisDates {
                AxisMarks(values: xAxisDates) { value in timeMark(value, chartData: chartData) }
            } else {
                AxisMarks(values: .automatic(desiredCount: chartData.xAxisMarkCount)) { value in timeMark(value, chartData: chartData) }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: chartData.zones.dropFirst().map(\.start)) { value in
                AxisValueLabel {
                    if let noise = value.as(Double.self) {
                        Text(chartData.yAxisLabel(for: noise))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color(.colorSecondary))
                    }
                }
            }
        }
        .chartXScale(domain: chartData.domain)
        .chartYScale(domain: 0 ... chartData.yMaximum)
        .chartOverlay { chartProxy in
            GeometryReader { geometryProxy in
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { gesture in
                                let plotFrame = geometryProxy[chartProxy.plotAreaFrame]
                                let xPosition = gesture.location.x - plotFrame.origin.x

                                guard xPosition >= 0,
                                      xPosition <= plotFrame.width,
                                      let date: Date = chartProxy.value(atX: xPosition) else { return }

                                selectedPoint = chartData.nearestPoint(to: date)
                            }
                    )
            }
        }
        .frame(height: 220)
        .accessibilityLabel(Texts_HomeView.sensorNoiseHistoryChartAccessibility)
    }

    private func timeMark(_ value: AxisValue, chartData: SensorNoiseChartData) -> some AxisMark {
        AxisValueLabel {
            if let date = value.as(Date.self) {
                Text(chartData.xAxisLabel(for: date))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color(.colorSecondary))
            }
        }
    }

    private func displayNoiseValue(_ noiseInMgDl: Double) -> String {
        let value = noiseInMgDl.mgDlToMmol(mgDl: isMgDl)
        return isMgDl
            ? value.formatted(.number.precision(.fractionLength(1)))
            : value.formatted(.number.precision(.fractionLength(2)))
    }
}

// MARK: - view model

@MainActor private final class SensorNoiseHistoryViewModel: ObservableObject {
    @Published private(set) var snapshot: SensorNoiseHistorySnapshot?
    @Published private(set) var isBuildingHistory = false

    private let sensorID: String
    private let sensorStartDate: Date
    private let sensorNoiseManager: SensorNoiseManager
    private var hasLoaded = false

    init(sensorID: String, sensorStartDate: Date, sensorNoiseManager: SensorNoiseManager) {
        self.sensorID = sensorID
        self.sensorStartDate = sensorStartDate
        self.sensorNoiseManager = sensorNoiseManager
    }

    /// Loads cached points immediately and starts the one-time session rebuild when required.
    func load() {
        guard !hasLoaded else { return }
        hasLoaded = true
        snapshot = sensorNoiseManager.historySnapshot(sensorID: sensorID, sessionStartDate: sensorStartDate)
        isBuildingHistory = sensorNoiseManager.rebuildHistoryIfNeeded(sensorID: sensorID, sessionStartDate: sensorStartDate) { [weak self] in
            guard let self else { return }
            self.snapshot = self.sensorNoiseManager.historySnapshot(sensorID: self.sensorID, sessionStartDate: self.sensorStartDate)
            self.isBuildingHistory = false
        }
    }

    /// Refreshes the detached snapshot after the manager stores or rebuilds history.
    func reloadCachedHistory() {
        snapshot = sensorNoiseManager.historySnapshot(sensorID: sensorID, sessionStartDate: sensorStartDate)
    }
}

// MARK: - chart models

private enum SensorNoiseHistoryRange: String, CaseIterable, Identifiable {
    case day
    case threeDays
    case week
    case all

    private static let minimumFullSessionChartDuration: TimeInterval = 6 * 60 * 60
    private static let minimumDistinctRangeDifference: TimeInterval = 60 * 60

    var id: String { rawValue }

    var duration: TimeInterval? {
        switch self {
        case .day:
            return 24 * 60 * 60
        case .threeDays:
            return 3 * 24 * 60 * 60
        case .week:
            return 7 * 24 * 60 * 60
        case .all:
            return nil
        }
    }

    /// Only shows chart widths that add useful information for the current sensor age.
    ///
    /// The full-session option is always available for new sensors and replaces `1d` until the
    /// sensor has at least one extra hour of data. Fixed ranges are then added only when they are
    /// meaningfully smaller than the current full session.
    static func availableRanges(sensorStartDate: Date, sensorEndDate: Date?) -> [SensorNoiseHistoryRange] {
        let endDate = sensorEndDate ?? Date()
        let elapsed = max(endDate.timeIntervalSince(sensorStartDate), 0)
        var ranges = [SensorNoiseHistoryRange]()

        if elapsed >= ((SensorNoiseHistoryRange.day.duration ?? 0) + Self.minimumDistinctRangeDifference) {
            ranges.append(.day)
        }

        if elapsed >= (SensorNoiseHistoryRange.threeDays.duration ?? 0) {
            ranges.append(.threeDays)
        }

        if elapsed >= (SensorNoiseHistoryRange.week.duration ?? 0) {
            ranges.append(.week)
        }

        let widestFixedDuration = ranges.last?.duration ?? 0
        if ranges.isEmpty || elapsed >= widestFixedDuration + Self.minimumDistinctRangeDifference {
            ranges.append(.all)
        }

        return ranges
    }

    func chartDuration(sensorStartDate: Date, sensorEndDate: Date?) -> TimeInterval {
        if let duration { return duration }

        let endDate = sensorEndDate ?? Date()
        let elapsed = max(endDate.timeIntervalSince(sensorStartDate), 0)

        return max(elapsed, Self.minimumFullSessionChartDuration)
    }

    func localizedTitle(sensorStartDate: Date, sensorEndDate: Date?) -> String {
        switch self {
        case .day:
            return Texts_HomeView.sensorNoiseHistoryDayRange
        case .threeDays:
            return Texts_HomeView.sensorNoiseHistoryThreeDayRange
        case .week:
            return Texts_HomeView.sensorNoiseHistoryWeekRange
        case .all:
            return Self.fullSessionTitle(sensorStartDate: sensorStartDate, sensorEndDate: sensorEndDate)
        }
    }

    /// Shows the full sensor session as a compact chart-width label.
    private static func fullSessionTitle(sensorStartDate: Date, sensorEndDate: Date?) -> String {
        let endDate = sensorEndDate ?? Date()
        let elapsedHours = max(Int(endDate.timeIntervalSince(sensorStartDate) / (60 * 60)), 0)
        let days = elapsedHours / 24
        let hours = elapsedHours % 24

        // The selector is a chart-width label, so keep it rounded to complete hours. The general
        // Nightscout-style helper can show minutes for short durations, which is too noisy here.
        if days > 0 {
            return "\(days)\(Texts_Common.dayshort) \(hours)\(Texts_Common.hourshort)"
        }

        return "\(max(hours, 1))\(Texts_Common.hourshort)"
    }
}

private struct SensorNoiseChartSegment: Identifiable {
    let id: Int
    let startDate: Date
    let endDate: Date
    let startValue: Double
    let endValue: Double
    let isFlatline: Bool
}

/// A band of the chart between two limits of `ConstantsSensorNoise`.
private struct SensorNoiseChartZone: Identifiable {
    let state: SensorNoiseState
    let start: Double
    let end: Double
    var id: Int16 { state.rawValue }
}

private struct SensorNoiseChartData {
    let points: [SensorNoiseHistoryPoint]
    let domain: ClosedRange<Date>
    let yMaximum: Double
    /// From low up, as far as the chart reaches.
    let zones: [SensorNoiseChartZone]
    let isMgDl: Bool
    let segments: [SensorNoiseChartSegment]
    let xAxisDates: [Date]?
    /// The noisiest moment, when it left the low zone.
    let peak: SensorNoiseHistoryPoint?

    /// Prepares only the selected time range and reduces its render cost without bridging data gaps.
    init(snapshot: SensorNoiseHistorySnapshot, range: SensorNoiseHistoryRange, isMgDl: Bool, sensitivity: SensorNoiseSensitivity) {
        self.isMgDl = isMgDl

        let latestPointDate = snapshot.points.last?.timeStamp ?? snapshot.sensorStartDate
        let proposedEndDate = snapshot.sensorEndDate ?? max(Date(), latestPointDate)
        let endDate = max(proposedEndDate, snapshot.sensorStartDate.addingTimeInterval(60))
        let proposedStartDate = endDate.addingTimeInterval(-range.chartDuration(sensorStartDate: snapshot.sensorStartDate, sensorEndDate: snapshot.sensorEndDate))
        let startDate = range == .all ? proposedStartDate : max(snapshot.sensorStartDate, proposedStartDate)
        domain = startDate ... endDate
        switch range {
        case .day:
            xAxisDates = Self.hourlyXAxisDates(from: startDate, to: endDate)
        case .threeDays:
            xAxisDates = Self.dailyXAxisDates(from: startDate, to: endDate)
        case .week, .all:
            xAxisDates = nil
        }

        let visiblePoints = snapshot.points.filter { $0.timeStamp >= startDate && $0.timeStamp <= endDate }
        let contiguousGroups = Self.contiguousGroups(visiblePoints)
        let bucketsPerGroup = max(12, 180 / max(contiguousGroups.count, 1))
        let displayGroups = contiguousGroups.map { Self.downsample($0, maximumBuckets: bucketsPerGroup) }
        points = displayGroups.flatMap { $0 }
        segments = Self.segments(pointGroups: displayGroups, isMgDl: isMgDl)

        func limit(_ standardDeviation: Double) -> Double {
            ConstantsSensorNoise.threshold(standardDeviation, sensitivity: sensitivity).mgDlToMmol(mgDl: isMgDl)
        }
        let elevated = limit(ConstantsSensorNoise.elevatedNoiseStandardDeviation)
        let veryHigh = limit(ConstantsSensorNoise.veryHighNoiseStandardDeviation)
        let extreme = limit(ConstantsSensorNoise.extremeNoiseStandardDeviation)

        let noisiest = points.filter { $0.shortTermNoise != nil }.max { ($0.shortTermNoise ?? 0) < ($1.shortTermNoise ?? 0) }
        let largest = (noisiest?.shortTermNoise ?? 0).mgDlToMmol(mgDl: isMgDl)
        peak = largest > elevated ? noisiest : nil
        // Room for the third zone, and above the peak for its time.
        let top = max(veryHigh * 1.25, largest * 1.2)
        yMaximum = top
        let starts: [(SensorNoiseState, Double)] = [(.low, 0), (.elevated, elevated), (.veryHigh, veryHigh), (.extreme, extreme)]
        zones = starts.enumerated().compactMap { index, zone in
            guard zone.1 < top else { return nil }
            return SensorNoiseChartZone(state: zone.0, start: zone.1, end: index + 1 < starts.count ? min(top, starts[index + 1].1) : top)
        }
    }

    var xAxisMarkCount: Int {
        domain.upperBound.timeIntervalSince(domain.lowerBound) > 3 * 24 * 60 * 60 ? 4 : 5
    }

    /// "07:50" on a chart of a day, with the date on a longer one.
    func peakTimeText(_ date: Date) -> String {
        domain.upperBound.timeIntervalSince(domain.lowerBound) <= 24 * 60 * 60
            ? date.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
            : date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    func displayValue(_ noiseInMgDl: Double) -> Double {
        noiseInMgDl.mgDlToMmol(mgDl: isMgDl)
    }

    func nearestPoint(to date: Date) -> SensorNoiseHistoryPoint? {
        points.min { first, second in
            abs(first.timeStamp.timeIntervalSince(date)) < abs(second.timeStamp.timeIntervalSince(date))
        }
    }

    /// Uses hour labels for short ranges and compact calendar dates for longer ranges.
    func xAxisLabel(for date: Date) -> String {
        if domain.upperBound.timeIntervalSince(domain.lowerBound) <= 24 * 60 * 60 {
            return date.formatted(.dateTime.hour())
        }

        if domain.upperBound.timeIntervalSince(domain.lowerBound) >= 2 * 24 * 60 * 60 {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }

        return date.formatted(.dateTime.hour().minute())
    }

    func yAxisLabel(for value: Double) -> String {
        isMgDl
            ? value.formatted(.number.precision(.fractionLength(0)))
            : value.formatted(.number.precision(.fractionLength(0...2)))
    }

    /// Returns stable four-hour marks for the 24-hour view instead of shifting automatic labels.
    private static func hourlyXAxisDates(from startDate: Date, to endDate: Date) -> [Date] {
        let calendar = Calendar.current
        let startComponents = calendar.dateComponents([.year, .month, .day, .hour], from: startDate)

        guard var date = calendar.date(from: startComponents) else { return [] }

        if date <= startDate, let nextHour = calendar.date(byAdding: .hour, value: 1, to: date) {
            date = nextHour
        }

        var dates = [Date]()

        while date < endDate {
            if calendar.component(.hour, from: date) % 4 == 0 {
                dates.append(date)
            }

            guard let nextHour = calendar.date(byAdding: .hour, value: 1, to: date), nextHour > date else {
                break
            }

            date = nextHour
        }

        return dates
    }

    /// Returns one midnight marker per calendar day for the 3-day view.
    private static func dailyXAxisDates(from startDate: Date, to endDate: Date) -> [Date] {
        let calendar = Calendar.current
        guard var date = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: startDate)) else { return [] }

        var dates = [Date]()

        while date < endDate {
            dates.append(date)

            guard let nextDate = calendar.date(byAdding: .day, value: 1, to: date), nextDate > date else {
                break
            }

            date = nextDate
        }

        return dates
    }

    /// The line in pieces, so that a flatline stands out and a missing value leaves a gap.
    private static func segments(pointGroups: [[SensorNoiseHistoryPoint]], isMgDl: Bool) -> [SensorNoiseChartSegment] {
        var result = [SensorNoiseChartSegment]()
        for points in pointGroups where points.count > 1 {
            for pair in zip(points, points.dropFirst()) {
                guard let start = pair.0.shortTermNoise, let end = pair.1.shortTermNoise else { continue }
                result.append(SensorNoiseChartSegment(
                    id: result.count, startDate: pair.0.timeStamp, endDate: pair.1.timeStamp,
                    startValue: start.mgDlToMmol(mgDl: isMgDl), endValue: end.mgDlToMmol(mgDl: isMgDl),
                    isFlatline: pair.0.state == .flatlineSuspected || pair.1.state == .flatlineSuspected
                ))
            }
        }
        return result
    }

    /// Splits points at missing-reading gaps so the chart never draws a misleading connecting line.
    private static func contiguousGroups(_ points: [SensorNoiseHistoryPoint]) -> [[SensorNoiseHistoryPoint]] {
        guard let firstPoint = points.first else { return [] }

        var groups = [[firstPoint]]

        for point in points.dropFirst() {
            guard let previousPoint = groups.last?.last else { continue }

            if point.timeStamp.timeIntervalSince(previousPoint.timeStamp) > ConstantsSensorNoise.maximumGap {
                groups.append([point])
            } else {
                groups[groups.count - 1].append(point)
            }
        }

        return groups
    }

    /// Reduces rendering cost while preserving endpoints and the largest value.
    private static func downsample(
        _ points: [SensorNoiseHistoryPoint],
        maximumBuckets: Int
    ) -> [SensorNoiseHistoryPoint] {
        guard points.count > maximumBuckets * 4 else { return points }

        let bucketSize = Int(ceil(Double(points.count) / Double(maximumBuckets)))
        var reduced = [SensorNoiseHistoryPoint]()
        reduced.reserveCapacity(maximumBuckets * 3)

        for bucketStart in stride(from: 0, to: points.count, by: bucketSize) {
            let bucketEnd = min(bucketStart + bucketSize, points.count)
            let bucket = Array(points[bucketStart ..< bucketEnd])
            var candidates = [bucket.first, bucket.last]
            candidates.append(bucket.max { ($0.shortTermNoise ?? -1) < ($1.shortTermNoise ?? -1) })

            let uniqueCandidates = candidates.compactMap { $0 }.reduce(into: [String: SensorNoiseHistoryPoint]()) {
                $0[$1.id] = $1
            }
            reduced.append(contentsOf: uniqueCandidates.values.sorted { $0.timeStamp < $1.timeStamp })
        }

        return reduced.sorted { $0.timeStamp < $1.timeStamp }
    }
}

// MARK: - display helpers

extension SensorNoiseState {
    var localizedTitle: String {
        switch self {
        case .collecting:
            return Texts_HomeView.sensorManagementNoiseCollecting
        case .low:
            return Texts_HomeView.sensorManagementNoiseLow
        case .elevated:
            return Texts_HomeView.sensorManagementNoiseElevated
        case .veryHigh:
            return Texts_HomeView.sensorManagementNoiseVeryHigh
        case .extreme:
            return Texts_HomeView.sensorManagementNoiseExtreme
        case .flatlineSuspected:
            return Texts_HomeView.sensorNoiseWarningFlatlineTitle
        }
    }

    /// What the state says about the signal. Noise is not accuracy, so it promises nothing about the values.
    var meaning: String {
        switch self {
        case .collecting: return Texts_HomeView.noiseMeaningCollecting
        case .low: return Texts_HomeView.noiseMeaningLow
        case .elevated: return Texts_HomeView.noiseMeaningElevated
        case .veryHigh, .extreme: return Texts_HomeView.noiseMeaningHigh
        case .flatlineSuspected: return Texts_HomeView.noiseMeaningFlatline
        }
    }

    var displayColor: Color {
        switch self {
        case .collecting:
            return Color(.systemGray)
        case .low:
            return ConstantsAppColors.normal
        case .elevated:
            return ConstantsAppColors.warning
        case .veryHigh:
            return ConstantsAppColors.caution
        case .extreme, .flatlineSuspected:
            return ConstantsAppColors.urgent
        }
    }
}
