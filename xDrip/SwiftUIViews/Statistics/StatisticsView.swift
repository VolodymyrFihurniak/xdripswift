//
//  StatisticsView.swift
//  xdrip
//
//  Created by Paul Plant on 21/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Charts
import CoreData
import SwiftUI

/// Presents CGM, AGP and trend statistics for the selected period, today or chosen dates.
struct StatisticsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @StateObject private var viewModel: StatisticsViewModel
    @State private var isShowingReportGenerator = false
    @State private var isShowingDatePicker = false
    @State private var isArrangingCards = false
    /// The day of the calendar that was tapped.
    @State private var openedDay: StatisticsOpenedDay?
    private let statisticsManager: StatisticsManager
    private let coreDataManager: CoreDataManager
    private let nightscoutSyncManager: NightscoutSyncManager
    private let refreshRevision: Int

    init(statisticsManager: StatisticsManager, coreDataManager: CoreDataManager, nightscoutSyncManager: NightscoutSyncManager, refreshRevision: Int = 0) {
        self.statisticsManager = statisticsManager
        self.coreDataManager = coreDataManager
        self.nightscoutSyncManager = nightscoutSyncManager
        self.refreshRevision = refreshRevision
        _viewModel = StateObject(wrappedValue: StatisticsViewModel(statisticsManager: statisticsManager))
    }

    var body: some View {
        VStack(spacing: 0) {
            periodHeader

            contentArea
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(Texts_Common.statisticsTitle)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    isShowingReportGenerator = true
                } label: {
                    Label(Texts_Common.reportGenerateTitle, systemImage: StatisticsReportButton.systemImage)
                        .labelStyle(.iconOnly)
                }
                .tint(ConstantsAppColors.toolbarAction)

                Menu {
                    Button {
                        isArrangingCards = true
                    } label: {
                        Label(Texts_Common.statisticsArrangeCards, systemImage: "slider.horizontal.3")
                    }
                    Button {
                        OnlineHelp.open(.statistics) { openURL($0) }
                    } label: {
                        Label(Texts_SettingsView.showOnlineHelp, systemImage: "questionmark.circle")
                    }
                } label: {
                    Label(Texts_Common.statisticsMore, systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                }
                .tint(ConstantsAppColors.toolbarAction)
            }
        }
        .sheet(isPresented: $isShowingReportGenerator) {
            GenerateReportView(statisticsManager: statisticsManager)
                .ipadLargeSheet(width: 980, height: 840)
        }
        .sheet(isPresented: $isShowingDatePicker) {
            StatisticsDateRangeSheet(range: viewModel.range, earliest: viewModel.earliestReading) { first, last in
                viewModel.range = .custom(first: first, last: last)
            }
        }
        .sheet(isPresented: $isArrangingCards) {
            StatisticsCardsSheet(layout: $viewModel.cardLayout)
        }
        .statisticsDaySheet($openedDay, episodes: viewModel.analytics?.episodes ?? [], source: chartSource)
        .task(id: refreshRevision) {
            // The manager invalidates cached calculations after Core Data changes. Re-run the view
            // request as well so a Statistics tab that remains open cannot retain the old result.
            viewModel.load()
        }
    }

    @ViewBuilder private var contentArea: some View {
        if viewModel.isLoading && viewModel.analytics == nil {
            ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let analytics = viewModel.analytics, analytics.hasData {
            if UIDevice.current.userInterfaceIdiom == .pad {
                GeometryReader { geometry in
                    if IPadLayoutClass.resolve(
                        isPad: true,
                        width: geometry.size.width,
                        usesAccessibilityText: dynamicTypeSize.isAccessibilitySize
                    ) == .compact {
                        phoneContent(analytics: analytics)
                    } else {
                        ipadContent(analytics: analytics, width: geometry.size.width)
                    }
                }
            } else {
                phoneContent(analytics: analytics)
            }
        } else {
            StatisticsEmptyStateView()
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var chartSource: StatisticsChartSource {
        StatisticsChartSource(coreDataManager: coreDataManager, nightscoutSyncManager: nightscoutSyncManager, statisticsManager: statisticsManager, refreshRevision: refreshRevision)
    }

    private func phoneContent(analytics: GlucoseReportAnalytics) -> some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                feed(analytics: analytics, columnCount: 2, isWide: false)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
    }

    private func ipadContent(analytics: GlucoseReportAnalytics, width: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                feed(analytics: analytics, columnCount: width >= 980 ? 4 : 2, isWide: true)
            }
            .frame(maxWidth: 1240)
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
    }

    /// Every card in the person's order. One day shows its chart after the first cards, in place of the cards that
    /// compare days.
    @ViewBuilder private func feed(analytics: GlucoseReportAnalytics, columnCount: Int, isWide: Bool) -> some View {
        let cards = viewModel.cardLayout.shown(StatisticsCardKind.feed)
        if let day = analytics.singleDay {
            let dayCards = cards.filter { !StatisticsCardKind.acrossDays.contains($0) }
            cardRows(Array(dayCards.prefix(2)), analytics: analytics, columnCount: columnCount, isWide: isWide)
            StatisticsDayChartSection(day: day.date, source: chartSource)
                .id(day.date)
            cardRows(Array(dayCards.dropFirst(2)), analytics: analytics, columnCount: columnCount, isWide: isWide)
        } else {
            cardRows(cards, analytics: analytics, columnCount: columnCount, isWide: isWide)
        }
    }

    private func cardRows(_ cards: [StatisticsCardKind], analytics: GlucoseReportAnalytics, columnCount: Int, isWide: Bool) -> some View {
        ForEach(isWide ? StatisticsCardKind.rows(cards) : cards.map { [$0] }, id: \.self) { row in
            if row.count == 1 {
                StatisticsCardView(card: row[0], analytics: analytics, columnCount: columnCount, source: chartSource,
                                   open: { openedDay = StatisticsOpenedDay(date: $0.date) })
            } else {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(row) { card in
                        StatisticsCardView(card: card, analytics: analytics, columnCount: columnCount, source: chartSource,
                                   open: { openedDay = StatisticsOpenedDay(date: $0.date) })
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    /// Today, the periods with enough readings, and chosen dates, in one row that scrolls.
    private var rangeSelector: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    rangeChip(Texts_Common.today, range: .today) { viewModel.range = .today }
                    ForEach(shownPeriods) { period in
                        rangeChip(period.title, range: .period(period)) { viewModel.range = .period(period) }
                    }
                    Button { isShowingDatePicker = true } label: {
                        rangeChipLabel(datesChipTitle, systemImage: "calendar", isSelected: isShowingDates)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isShowingDates ? .isSelected : [])
                    .id(StatisticsRange.datesChipID)
                }
                .padding(.horizontal, 16)
            }
            .onAppear { proxy.scrollTo(viewModel.range.chipID) }
            .onChange(of: viewModel.range) { _, range in
                withAnimation { proxy.scrollTo(range.chipID) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Texts_Common.statisticsPeriod)
    }

    private var shownPeriods: [GlucoseReportPeriod] {
        if !viewModel.selectablePeriods.isEmpty { return viewModel.selectablePeriods }
        if case .period(let period) = viewModel.range { return [period] }
        return []
    }

    private var isShowingDates: Bool {
        if case .custom = viewModel.range { return true }
        return false
    }

    private var datesChipTitle: String {
        guard case .custom(let first, let last) = viewModel.range else { return Texts_Common.statisticsDates }
        return StatisticsDuration.dates(from: first, to: last)
    }

    private func rangeChip(_ title: String, range: StatisticsRange, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            rangeChipLabel(title, isSelected: viewModel.range == range)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(viewModel.range == range ? .isSelected : [])
        .id(range.chipID)
    }

    private func rangeChipLabel(_ title: String, systemImage: String? = nil, isSelected: Bool) -> some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
            }
            Text(title)
        }
        .font(.subheadline.weight(isSelected ? .semibold : .regular))
        .foregroundStyle(isSelected ? Color.white : Color(.colorPrimary))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Capsule().fill(isSelected ? ConstantsAppColors.accent : Color(.secondarySystemGroupedBackground)))
    }

    private var periodHeader: some View {
        VStack(spacing: 0) {
            rangeSelector
                .padding(.top, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 560 : .infinity)

            Divider()
                .overlay(Color(.separator))
        }
        .frame(maxWidth: .infinity)
        .background(Color(.systemGroupedBackground))
    }

}

private enum StatisticsReportButton {
    static let systemImage = "chart.line.text.clipboard"
}

private extension StatisticsRange {
    static let datesChipID = "dates"

    var chipID: String {
        switch self {
        case .today: return "today"
        case .period(let period): return "period\(period.rawValue)"
        case .custom: return Self.datesChipID
        }
    }
}

private extension GlucoseReportAnalytics {
    /// The day of a window of one day, which shows its chart instead of the trends.
    var singleDay: GlucoseReportDailySummary? {
        dailySummaries.count == 1 ? dailySummaries.first : nil
    }
}

/// Durations under the time-in-range percentages, and the dates of the chosen range.
private enum StatisticsDuration {
    static func text(minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return String(format: Texts_Common.statisticsDurationMinutes, rest) }
        if rest == 0 { return String(format: Texts_Common.statisticsDurationHours, hours) }
        return String(format: Texts_Common.statisticsDurationHoursMinutes, hours, rest)
    }

    /// What the durations stand for: an average day, or today so far.
    static func note(for analytics: GlucoseReportAnalytics) -> String {
        analytics.isRunningDay ? Texts_Common.statisticsTimeSoFar : Texts_Common.statisticsTimePerDay
    }

    static func dates(from first: Date, to last: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("d MMM")
        let start = formatter.string(from: first)
        return Calendar.current.isDate(first, inSameDayAs: last) ? start : "\(start) – \(formatter.string(from: last))"
    }
}

/// One card of the Statistics screen; a card without data draws nothing.
private struct StatisticsCardView: View {
    let card: StatisticsCardKind
    let analytics: GlucoseReportAnalytics
    var columnCount = 2
    let source: StatisticsChartSource
    var open: (GlucoseReportDailySummary) -> Void = { _ in }
    @AppStorage(HealthActivityKey.restingHeartRate) private var showsRestingHeartRate = false

    @ViewBuilder var body: some View {
        switch card {
        case .timeInRange, .tightRange:
            StatisticsTimeInRangeCard(analytics: analytics)
        case .dayParts:
            if analytics.hourlyRanges.count == 24, analytics.hourlyRanges.contains(where: { $0.total > 0 }) {
                StatisticsSection(title: card.title) {
                    StatisticsDayPartsCard(hourlyRanges: analytics.hourlyRanges, usesMgDl: analytics.usesMgDl, measuredMinutes: analytics.measuredMinutesSoFar, timeNote: StatisticsDuration.note(for: analytics))
                }
            }
        case .weekdays:
            // Three days of the week at least, or there is nothing to compare.
            if analytics.weekdays.filter({ $0.readingCount > 0 }).count >= 3 {
                StatisticsSection(title: card.title) {
                    StatisticsWeekdaysCard(weekdays: analytics.weekdays, usesMgDl: analytics.usesMgDl)
                }
            }
        case .episodes:
            StatisticsSection(title: card.title) {
                StatisticsEpisodesCard(analytics: analytics, source: source)
            }
        case .insights:
            if !analytics.findings.isEmpty || !analytics.insights.isEmpty {
                StatisticsSection(title: card.title) {
                    StatisticsInsightsCard(findings: analytics.findings, insights: analytics.insights, usesMgDl: analytics.usesMgDl)
                }
            }
        case .skinTemperature:
            // The Sibionics sensor's own thermometer, when one has reported in the last 48 hours.
            let skinTemperature = SibionicsSkinTemperatureStore.activeSeries()
            if skinTemperature.count >= 2 {
                StatisticsSection(title: card.title) {
                    StatisticsSkinTemperatureCard(samples: skinTemperature)
                }
            }
        case .sensorAccuracy:
            if !analytics.sensorAccuracy.isEmpty {
                StatisticsSection(title: card.title) {
                    StatisticsSensorAccuracyCard(report: analytics.sensorAccuracy, usesMgDl: analytics.usesMgDl)
                }
            }
        case .summary:
            StatisticsSummaryView(analytics: analytics)
        case .advanced:
            if let metrics = analytics.advancedMetrics, metrics.readingCount > 0 {
                StatisticsAdvancedMetricsView(analytics: analytics, metrics: metrics, columnCount: columnCount)
            }
        case .restingHeartRate:
            // Apple Health's resting heart rate, while Settings > Experimental features shows it.
            if showsRestingHeartRate {
                StatisticsSection(title: card.title) {
                    StatisticsRestingHeartRateCard(periodStart: analytics.periodStart, periodEnd: analytics.periodEnd)
                }
            }
        case .agp:
            StatisticsAGPCard(analytics: analytics)
        case .calendar:
            StatisticsCalendarSection(analytics: analytics, open: open)
        case .trend:
            StatisticsTrendCard(trendPoints: analytics.trendPoints)
        case .dailyPattern:
            StatisticsDailyPatternCard(analytics: analytics)
        }
    }
}

private extension StatisticsCardKind {
    var title: String {
        switch self {
        case .timeInRange: return Texts_Common.statisticsTimeInRange
        case .tightRange: return Texts_Common.statisticsTimeInTightRange
        case .dayParts: return Texts_Common.statisticsDayParts
        case .weekdays: return Texts_Common.statisticsWeekdays
        case .episodes: return Texts_Common.statisticsEpisodes
        case .insights: return Texts_Common.statisticsInsights
        case .skinTemperature: return Texts_Common.statisticsSkinTemperature
        case .sensorAccuracy: return Texts_Common.statisticsSensorAccuracy
        case .summary: return Texts_Common.statisticsSummaryFigures
        case .advanced: return Texts_Common.statisticsAdvancedMetrics
        case .restingHeartRate: return ExperimentalTexts.text("healthActivity.restingHeartRate", "Resting heart rate")
        case .agp: return Texts_Common.statisticsAmbulatoryGlucoseProfile
        case .calendar: return Texts_Common.statisticsCalendar
        case .trend: return Texts_Common.statisticsTrendCharts
        case .dailyPattern: return Texts_Common.statisticsDailyPattern
        }
    }
}

/// The order of the cards and which of them show.
private struct StatisticsCardsSheet: View {
    @Binding var layout: StatisticsCardLayout
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(layout.arranged(StatisticsCardKind.feed)) { card in
                        Toggle(card.title, isOn: Binding(get: { !layout.hidden.contains(card.rawValue) },
                                                         set: { layout.setShown($0, card) }))
                    }
                    .onMove { source, destination in
                        var cards = layout.arranged(StatisticsCardKind.feed)
                        cards.move(fromOffsets: source, toOffset: destination)
                        layout.setOrder(cards)
                    }
                }
                Section {
                    Button(Texts_Common.statisticsCardsReset) { layout = StatisticsCardLayout() }
                } footer: {
                    Text(Texts_Common.statisticsCardsFooter)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(Texts_Common.statisticsArrangeCards)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.Ok) { dismiss() }
                }
            }
        }
    }

}

/// JugglucoNG's Statistics temperature card: the latest skin temperature, its last 48 hours and
/// the lowest, average and highest value (`SibionicsSkinTemperatureStore`). Display only.
private struct StatisticsSkinTemperatureCard: View {
    let samples: [SibionicsSkinTemperatureStore.Sample]

    var body: some View {
        StatisticsCard {
            if let latest = samples.last, let summary = SibionicsSkinTemperatureStore.summary(of: samples) {
                HStack(alignment: .firstTextBaseline) {
                    Text(SibionicsSkinTemperatureStore.text(latest.celsius))
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Color(.colorPrimary))
                        .monospacedDigit()
                    Spacer()
                    Text(RelativeDateTimeFormatter().localizedString(for: latest.date, relativeTo: Date()))
                        .font(.caption)
                        .foregroundStyle(Color(.colorSecondary))
                }

                Chart(samples, id: \.date) { sample in
                    LineMark(
                        x: .value("Time", sample.date),
                        y: .value("Temperature", sample.celsius)
                    )
                    .lineStyle(StrokeStyle(lineWidth: 2.0))
                    .foregroundStyle(Color.cyan)
                    .interpolationMethod(.catmullRom)
                }
                .chartLegend(.hidden)
                .chartYScale(domain: (summary.minimum - 0.5)...(summary.maximum + 0.5))
                .chartYAxis {
                    AxisMarks(position: .trailing) { value in
                        AxisGridLine()
                            .foregroundStyle(Color(.colorSecondary).opacity(0.55))
                        AxisValueLabel {
                            if let celsius = value.as(Double.self) {
                                Text(GlucoseReportFormatting.number(celsius, decimalPlaces: 1))
                                    .font(.caption2)
                                    .foregroundStyle(Color(.colorSecondary))
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine()
                            .foregroundStyle(Color(.colorSecondary).opacity(0.55))
                        AxisValueLabel(format: .dateTime.weekday(.abbreviated).hour(), centered: false)
                    }
                }
                .frame(height: 140)

                HStack {
                    valueColumn(title: Texts_Common.statisticsMinimum, celsius: summary.minimum)
                    Spacer()
                    valueColumn(title: Texts_Common.averageStatistics, celsius: summary.average)
                    Spacer()
                    valueColumn(title: Texts_Common.statisticsMaximum, celsius: summary.maximum)
                }

                Text(Texts_Common.statisticsSkinTemperatureFooter)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
        }
    }

    private func valueColumn(title: String, celsius: Double) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Color(.colorSecondary))
            Text(SibionicsSkinTemperatureStore.text(celsius))
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color(.colorPrimary))
                .monospacedDigit()
        }
    }
}

/// Apple Health resting heart rate over the period (Settings > Experimental > Apple Health activity):
/// one value a day, their average and range, and the change against the period before. Display only.
private struct StatisticsRestingHeartRateCard: View {
    let periodStart: Date
    let periodEnd: Date
    @State private var summary: HealthRestingHeartRateSummary?
    @State private var isLoading = true

    private var periodDays: Int {
        Int((periodEnd.timeIntervalSince(periodStart) / 86_400).rounded())
    }

    var body: some View {
        StatisticsCard {
            if let summary {
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.bpm(summary.average))
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Color(.colorPrimary))
                        .monospacedDigit()
                    Spacer()
                    if let previous = summary.previousAverage {
                        Text(changeText(summary.average - previous))
                            .font(.caption)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                }

                chart(summary)

                HStack {
                    valueColumn(title: Texts_Common.statisticsMinimum, value: Self.bpm(summary.lowest))
                    Spacer()
                    valueColumn(title: ExperimentalTexts.text("healthActivity.restingHeartRate.days", "Days with a value"),
                                value: summary.days.count.formatted())
                    Spacer()
                    valueColumn(title: Texts_Common.statisticsMaximum, value: Self.bpm(summary.highest))
                }

                Text(ExperimentalTexts.text("healthActivity.restingHeartRate.footer", "Resting heart rate from Apple Health, mostly recorded by an Apple Watch. A day with several values counts as their average."))
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            } else if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else {
                Text(ExperimentalTexts.text("healthActivity.restingHeartRate.empty", "Apple Health has no resting heart rate for this period. If you expect some, allow Resting Heart Rate for xDrip in Settings > Health > Data Access & Devices."))
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
        }
        .task(id: periodStart) {
            let loaded = await HealthRestingHeartRate.load(periodStart: periodStart, periodEnd: periodEnd)
            guard !Task.isCancelled else { return }
            summary = loaded
            isLoading = false
        }
    }

    private func chart(_ summary: HealthRestingHeartRateSummary) -> some View {
        Chart(summary.days) { day in
            LineMark(x: .value("Day", day.day, unit: .day), y: .value("Heart rate", day.bpm))
                .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalActivityHeartRateColor)
            // Points would crowd the line over a long period.
            if summary.days.count <= 60 {
                PointMark(x: .value("Day", day.day, unit: .day), y: .value("Heart rate", day.bpm))
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalActivityHeartRateColor)
                    .symbolSize(18)
            }
        }
        .chartLegend(.hidden)
        .chartYScale(domain: (summary.lowest - 3)...(summary.highest + 3))
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisGridLine()
                    .foregroundStyle(Color(.colorSecondary).opacity(0.55))
                AxisValueLabel {
                    if let bpm = value.as(Double.self) {
                        Text(bpm.formatted(.number.precision(.fractionLength(0))))
                            .font(.caption2)
                            .foregroundStyle(Color(.colorSecondary))
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                    .foregroundStyle(Color(.colorSecondary).opacity(0.55))
                AxisValueLabel(format: .dateTime.day().month(.abbreviated), centered: false)
            }
        }
        .frame(height: 120)
    }

    private func changeText(_ change: Double) -> String {
        let beats = Int(change.rounded())
        guard beats != 0 else {
            return String(format: ExperimentalTexts.text("healthActivity.restingHeartRate.same", "Same as the %d days before"), periodDays)
        }
        return String(format: ExperimentalTexts.text("healthActivity.restingHeartRate.change", "%@ vs. the %d days before"),
                      beats.formatted(.number.sign(strategy: .always(includingZero: false))), periodDays)
    }

    private static func bpm(_ value: Double) -> String {
        String(format: ExperimentalTexts.text("healthActivity.heartRateValue", "%@ bpm"),
               value.formatted(.number.precision(.fractionLength(0))))
    }

    private func valueColumn(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Color(.colorSecondary))
            Text(value)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color(.colorPrimary))
                .monospacedDigit()
        }
    }
}

/// xDrip+'s accuracy evaluation: how far the readings were from the blood glucose checks of the period, overall and for each
/// sensor with the glucose model and calibration mode it ran with (`SensorAccuracyEngine`). Display only.
private struct StatisticsSensorAccuracyCard: View {
    let report: SensorAccuracyReport
    let usesMgDl: Bool

    var body: some View {
        StatisticsCard {
            if let overall = report.overall {
                HStack(alignment: .top) {
                    valueColumn(title: Texts_Common.statisticsAccuracyMard, value: GlucoseReportFormatting.percentage(overall.mardPercent, decimals: 1))
                    valueColumn(title: Texts_Common.statisticsAccuracyMeanDifference, value: "±" + GlucoseReportFormatting.glucose(overall.meanAbsoluteDifferenceMgDl, usesMgDl: usesMgDl))
                    valueColumn(title: Texts_Common.statisticsAccuracyBias, value: signedGlucose(overall.meanDifferenceMgDl))
                }
                HStack(alignment: .top) {
                    valueColumn(title: Texts_Common.statisticsAccuracyWithin1515, value: GlucoseReportFormatting.percentage(overall.within15Percent))
                    valueColumn(title: Texts_Common.statisticsAccuracyWithin2020, value: GlucoseReportFormatting.percentage(overall.within20Percent))
                    valueColumn(title: Texts_Common.statisticsAccuracyChecks, value: String(overall.count))
                }
                if let tendency = overall.tendency {
                    note(tendencyText(tendency))
                }
                Divider()
                ForEach(report.groups) { group in
                    groupRow(group)
                }
            } else {
                note(Texts_Common.statisticsAccuracyNoUsableChecks)
            }
            if report.usedForCalibrationCount > 0 {
                note(String(format: Texts_Common.statisticsAccuracyUsedForCalibration, report.usedForCalibrationCount))
            }
            if report.unpairedCount > 0 {
                note(String(format: Texts_Common.statisticsAccuracyNoReading, report.unpairedCount))
            }
            note(Texts_Common.statisticsSensorAccuracyFooter)
        }
    }

    private func valueColumn(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Color(.colorSecondary))
                .multilineTextAlignment(.center)
            Text(value)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color(.colorPrimary))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    private func groupRow(_ group: SensorAccuracyGroup) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.source ?? Texts_Common.statisticsAccuracySensorFallback)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.colorPrimary))
                Spacer()
                Text(Texts_Common.statisticsAccuracyMard + " " + GlucoseReportFormatting.percentage(group.summary.mardPercent, decimals: 1))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.colorPrimary))
                    .monospacedDigit()
            }
            HStack(alignment: .firstTextBaseline) {
                Text(groupDetail(group))
                    .font(.caption)
                    .foregroundStyle(Color(.colorSecondary))
                Spacer()
                Text(String(format: Texts_Common.statisticsAccuracyCount, group.summary.count))
                    .font(.caption)
                    .foregroundStyle(Color(.colorSecondary))
                    .monospacedDigit()
            }
        }
    }

    private func groupDetail(_ group: SensorAccuracyGroup) -> String {
        var parts = [String]()
        if let start = group.sensorStart {
            parts.append(GlucoseReportFormatting.dateFormatter.string(from: start))
        }
        parts.append(contentsOf: group.algorithmTitles)
        return parts.joined(separator: " · ")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Color(.colorSecondary))
    }

    private func signedGlucose(_ mgDl: Double) -> String {
        let text = GlucoseReportFormatting.glucose(abs(mgDl), usesMgDl: usesMgDl)
        // A bias that rounds to nothing carries no sign.
        if text == GlucoseReportFormatting.glucose(0, usesMgDl: usesMgDl) { return text }
        return (mgDl < 0 ? "-" : "+") + text
    }

    private func tendencyText(_ tendency: SensorAccuracySummary.Tendency) -> String {
        switch tendency {
        case .low: return Texts_Common.statisticsAccuracyTendencyLow
        case .high: return Texts_Common.statisticsAccuracyTendencyHigh
        case .balanced: return Texts_Common.statisticsAccuracyTendencyBalanced
        }
    }
}

/// Recurring lows and very highs by time of day and the average rise after meals (`GlucoseReportInsights`).
private struct StatisticsInsightsCard: View {
    let findings: [GlucoseReportFinding]
    let insights: GlucoseReportInsights
    let usesMgDl: Bool

    private struct Line: Identifiable {
        let id: String
        let symbol: String
        let color: Color
        let text: String
    }

    private var findingLines: [Line] {
        findings.enumerated().map { index, finding in
            let parts = content(of: finding)
            return Line(id: "finding\(index)", symbol: parts.symbol, color: parts.color, text: parts.text)
        }
    }

    private func content(of finding: GlucoseReportFinding) -> (symbol: String, color: Color, text: String) {
        switch finding {
        case .sensorGaps(let coverage):
            return ("exclamationmark.triangle", Color(.colorSecondary),
                    String(format: Texts_Common.statisticsFindingGaps, GlucoseReportFormatting.percentage(coverage)))
        case .severeLows(let count, let lowMinutes):
            return ("arrow.down.circle.fill", ConstantsAppColors.urgent,
                    String(format: Texts_Common.statisticsFindingSevereLows, glucose(GlucoseReportClinicalConstants.veryLowMgDl),
                           count, StatisticsDuration.text(minutes: lowMinutes)))
        case .longHighs(let longest, let count):
            return ("arrow.up.circle.fill", ConstantsAppColors.urgent,
                    String(format: Texts_Common.statisticsFindingLongHighs, StatisticsDuration.text(minutes: longest), count))
        case .dayPartHigh(let part, let average, let difference):
            return (part.symbol, ConstantsAppColors.statisticsHigh,
                    String(format: Texts_Common.statisticsFindingDayPartHigh, part.title, glucose(average), glucose(difference)))
        case .dayPartLow(let part, let average, let difference):
            return (part.symbol, ConstantsAppColors.statisticsLow,
                    String(format: Texts_Common.statisticsFindingDayPartLow, part.title, glucose(average), glucose(difference)))
        case .nightDrift(let night, let day):
            return ("moon.zzz.fill", ConstantsAppColors.statisticsHigh,
                    String(format: Texts_Common.statisticsFindingNightDrift, glucose(night), glucose(day)))
        case .trendUp(let points, let previous):
            return ("arrow.up.right.circle", ConstantsAppColors.statisticsInRange,
                    String(format: Texts_Common.statisticsFindingTrendUp, points, GlucoseReportFormatting.percentage(previous)))
        case .trendDown(let points, let previous):
            return ("arrow.down.right.circle", ConstantsAppColors.statisticsHigh,
                    String(format: Texts_Common.statisticsFindingTrendDown, points, GlucoseReportFormatting.percentage(previous)))
        case .steadyDays(let days):
            return ("checkmark.circle", ConstantsAppColors.statisticsInRange,
                    String(format: Texts_Common.statisticsFindingSteady, days,
                           GlucoseReportFormatting.percentage(Int(GlucoseReportFinding.goodDayPercent))))
        case .unevenDays(let count, let days):
            return ("calendar.badge.exclamationmark", ConstantsAppColors.statisticsHigh,
                    String(format: Texts_Common.statisticsFindingUneven,
                           GlucoseReportFormatting.percentage(Int(GlucoseReportFinding.roughDayPercent)), count, days))
        case .variability(let cv):
            return ("waveform.path.ecg", ConstantsAppColors.statisticsHigh,
                    String(format: Texts_Common.statisticsFindingVariability, GlucoseReportFormatting.percentage(cv),
                           GlucoseReportFormatting.percentage(Int(GlucoseReportFinding.variabilityCVPercent))))
        case .onTarget(let inRange, let cv):
            return ("checkmark.seal", ConstantsAppColors.statisticsInRange,
                    String(format: Texts_Common.statisticsFindingOnTarget, GlucoseReportFormatting.percentage(inRange),
                           GlucoseReportFormatting.percentage(cv)))
        }
    }

    private func glucose(_ mgDl: Double) -> String {
        GlucoseReportFormatting.axisGlucose(mgDl, usesMgDl: usesMgDl) + " " + (usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
    }

    private var lines: [Line] {
        func hours(_ start: Int) -> (String, String) {
            (String(format: "%02d:00", start), String(format: "%02d:00", (start + GlucoseReportInsights.blockHours) % 24))
        }
        var lines: [Line] = insights.recurringLows.map { block in
            let (from, to) = hours(block.startHour)
            return Line(id: "low\(block.startHour)", symbol: "arrow.down.circle", color: ConstantsAppColors.statisticsLow,
                        text: String(format: Texts_Common.statisticsRecurringLows, from, to, block.days))
        }
        lines += insights.recurringHighs.map { block in
            let (from, to) = hours(block.startHour)
            return Line(id: "high\(block.startHour)", symbol: "arrow.up.circle", color: ConstantsAppColors.urgent,
                        text: String(format: Texts_Common.statisticsRecurringHighs, from, to, block.days))
        }
        lines += insights.mealRises.map { rise in
            let format: String
            switch rise.meal {
            case .breakfast: format = Texts_Common.statisticsRiseAfterBreakfast
            case .lunch: format = Texts_Common.statisticsRiseAfterLunch
            case .dinner: format = Texts_Common.statisticsRiseAfterDinner
            }
            let rise_ = rise.averageRiseMgDl.mgDlToMmolAndToString(mgDl: usesMgDl) + " " + (usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
            return Line(id: "meal\(rise.meal.rawValue)", symbol: "fork.knife.circle", color: ConstantsAppColors.statisticsHigh,
                        text: String(format: format, rise_, rise.meals))
        }
        return lines
    }

    var body: some View {
        StatisticsCard {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(findingLines + lines) { line in
                    Label {
                        Text(line.text)
                            .font(.subheadline)
                            .foregroundStyle(Color(.colorPrimary))
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: line.symbol)
                            .foregroundStyle(line.color)
                    }
                }
                Text(Texts_Common.statisticsInsightsFooter)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
        }
    }
}

/// Glucy's days of the week: the five bands, the time in range and the average of all Mondays, Tuesdays
/// and so on in the period; the day with the most time in range is in bold.
private struct StatisticsWeekdaysCard: View {
    let weekdays: [GlucoseReportWeekday]
    let usesMgDl: Bool

    private struct Segment: Identifiable {
        let id: Int
        let percentage: Double
        let color: Color
    }

    private var best: Int? {
        let days = weekdays.filter { $0.readingCount > 0 }
        let day = days.max { ($0.ranges.distribution?.target ?? 0) < ($1.ranges.distribution?.target ?? 0) }
        return day?.weekday
    }

    var body: some View {
        StatisticsCard {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 9) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Text("TIR").gridColumnAlignment(.trailing)
                    Text(Texts_Common.averageStatistics).gridColumnAlignment(.trailing)
                }
                .font(.caption2)
                .foregroundStyle(Color(.colorSecondary))
                .accessibilityHidden(true)

                ForEach(weekdays) { day in
                    row(day)
                }
            }
            legend
            Text(Texts_Common.statisticsWeekdaysFooter)
                .font(.footnote)
                .foregroundStyle(Color(.colorSecondary))
        }
    }

    private func row(_ day: GlucoseReportWeekday) -> some View {
        let name = Calendar.current.shortStandaloneWeekdaySymbols[day.weekday - 1]
        let inRange = day.ranges.distribution.map { GlucoseReportFormatting.percentage($0.target) }
        let average = day.readingCount > 0 ? GlucoseReportFormatting.axisGlucose(day.averageMgDl, usesMgDl: usesMgDl) : "–"
        return GridRow {
            Text(name)
                .accessibilityLabel(accessibilityText(day, inRange: inRange, average: average))
            bar(day)
                .accessibilityHidden(true)
            Text(inRange ?? "–")
                .monospacedDigit()
                .accessibilityHidden(true)
            Text(average)
                .monospacedDigit()
                .accessibilityHidden(true)
        }
        .font(day.weekday == best ? .subheadline.weight(.bold) : .subheadline)
        .foregroundStyle(Color(.colorPrimary))
    }

    private func accessibilityText(_ day: GlucoseReportWeekday, inRange: String?, average: String) -> String {
        let name = Calendar.current.standaloneWeekdaySymbols[day.weekday - 1]
        guard let inRange else { return name }
        return "\(name), \(Texts_Common.statisticsTimeInRange) \(inRange), \(Texts_Common.averageStatistics) \(average)"
    }

    /// The five bands of the day side by side, high on the right.
    private func bar(_ day: GlucoseReportWeekday) -> some View {
        let distribution = day.ranges.distribution
        let segments = [
            Segment(id: 0, percentage: distribution?.veryLow ?? 0, color: ConstantsAppColors.urgent),
            Segment(id: 1, percentage: distribution?.low ?? 0, color: ConstantsAppColors.statisticsLow),
            Segment(id: 2, percentage: distribution?.target ?? 0, color: ConstantsAppColors.statisticsInRange),
            Segment(id: 3, percentage: distribution?.high ?? 0, color: ConstantsAppColors.statisticsHigh),
            Segment(id: 4, percentage: distribution?.veryHigh ?? 0, color: ConstantsAppColors.urgent)
        ].filter { $0.percentage > 0 }
        return GeometryReader { geometry in
            let gap: CGFloat = 2
            let width = max(0, geometry.size.width - gap * CGFloat(max(0, segments.count - 1)))
            HStack(spacing: gap) {
                ForEach(segments) { segment in
                    Rectangle()
                        .fill(segment.color)
                        .frame(width: width * CGFloat(segment.percentage / 100))
                }
            }
        }
        .frame(height: 10)
        .background(distribution == nil ? Color(.tertiarySystemFill) : Color.clear)
        .clipShape(Capsule())
    }

    private var legend: some View {
        let entries: [(String, Color)] = [
            (Texts_Common.statisticsVeryLow, ConstantsAppColors.urgent),
            (Texts_Common.lowStatistics, ConstantsAppColors.statisticsLow),
            (Texts_Common.inRangeStatistics, ConstantsAppColors.statisticsInRange),
            (Texts_Common.highStatistics, ConstantsAppColors.statisticsHigh),
            (Texts_Common.statisticsVeryHigh, ConstantsAppColors.urgent)
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(entries.indices, id: \.self) { index in
                HStack(spacing: 4) {
                    Circle()
                        .fill(entries[index].1)
                        .frame(width: 8, height: 8)
                    Text(entries[index].0)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(Color(.colorSecondary))
        .accessibilityHidden(true)
    }
}

/// Glucy's low and high episodes: when they happen, how many and how long, and the way to all of them.
private struct StatisticsEpisodesCard: View {
    let analytics: GlucoseReportAnalytics
    let source: StatisticsChartSource

    var body: some View {
        StatisticsCard {
            if !analytics.episodes.isEmpty {
                StatisticsEpisodeMapView(analytics: analytics, filter: .all)
            }
            StatisticsEpisodeFindings(analytics: analytics)
            if !analytics.episodes.isEmpty {
                NavigationLink {
                    StatisticsEpisodesView(analytics: analytics, source: source)
                } label: {
                    Text(String(format: Texts_Common.statisticsEpisodesShowAll, analytics.episodes.count))
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
            }
            StatisticsEpisodesFootnote(usesMgDl: analytics.usesMgDl)
        }
    }
}

/// What an episode is.
private struct StatisticsEpisodesFootnote: View {
    let usesMgDl: Bool

    var body: some View {
        Text(String(format: Texts_Common.statisticsEpisodesFooter,
                    StatisticsEpisodeText.glucose(GlucoseReportClinicalConstants.timeInRangeLowMgDl, usesMgDl: usesMgDl),
                    StatisticsEpisodeText.glucose(GlucoseReportClinicalConstants.timeInRangeHighMgDl, usesMgDl: usesMgDl)))
            .font(.footnote)
            .foregroundStyle(Color(.colorSecondary))
    }
}

private enum StatisticsEpisodeFilter: CaseIterable {
    case all, low, high, long

    func includes(_ episode: GlucoseReportEpisode) -> Bool {
        switch self {
        case .all: return true
        case .low: return episode.kind == .low
        case .high: return episode.kind == .high
        case .long: return episode.durationMinutes >= StatisticsEpisodeMap.longMinutes
        }
    }

    var titleFormat: String {
        switch self {
        case .all: return Texts_Common.statisticsEpisodesAllFormat
        case .low: return Texts_Common.statisticsEpisodesLowsFormat
        case .high: return Texts_Common.statisticsEpisodesHighsFormat
        case .long: return Texts_Common.statisticsEpisodesLongFormat
        }
    }
}

private enum StatisticsEpisodeText {
    static func glucose(_ mgDl: Double, usesMgDl: Bool) -> String {
        GlucoseReportFormatting.axisGlucose(mgDl, usesMgDl: usesMgDl) + " " + (usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
    }

    /// "04:00–08:00", the hours in which most of them start; nil when they do not cluster.
    static func busiestHours(_ summary: GlucoseReportEpisodeSummary) -> String? {
        guard summary.busiestBlockCount >= 2 else { return nil }
        let end = (summary.busiestBlockStartHour + GlucoseReportEpisodes.blockHours) % 24
        return String(format: "%02d:00–%02d:00", summary.busiestBlockStartHour, end)
    }

    static func day(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return Texts_Common.today }
        if calendar.isDateInYesterday(day) { return Texts_Common.statisticsYesterday }
        let text = day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func color(_ kind: GlucoseReportEpisode.Kind) -> Color {
        kind == .low ? ConstantsAppColors.statisticsLow : ConstantsAppColors.statisticsHigh
    }
}

/// The last days as rows, with every episode at its time of day and the hours in which most of them start.
private struct StatisticsEpisodeMapView: View {
    let analytics: GlucoseReportAnalytics
    let filter: StatisticsEpisodeFilter

    private enum Layout {
        static let rowHeight: CGFloat = 17
        static let labelWidth: CGFloat = 50
        static let axisHeight: CGFloat = 18
        static let barHeight: CGFloat = 8
    }

    var body: some View {
        let days = Array(analytics.dailySummaries.suffix(StatisticsEpisodeMap.maximumDays).reversed().map(\.date))
        let rows = StatisticsEpisodeMap.rows(analytics.episodes.filter { filter.includes($0) }, days: days)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Texts_Common.statisticsEpisodesMap)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.colorPrimary))
                Spacer(minLength: 8)
                if analytics.dailySummaries.count > days.count {
                    Text(String(format: Texts_Common.statisticsEpisodesLastDaysFormat, days.count))
                        .font(.footnote)
                        .foregroundStyle(Color(.colorSecondary))
                }
            }
            Canvas { context, size in
                draw(rows, in: &context, size: size)
            }
            .frame(height: CGFloat(rows.count) * Layout.rowHeight + Layout.axisHeight)
            .accessibilityHidden(true)
            Text(String(format: Texts_Common.statisticsEpisodesMapNoteFormat,
                        StatisticsEpisodeText.glucose(GlucoseReportClinicalConstants.veryLowMgDl, usesMgDl: analytics.usesMgDl),
                        StatisticsEpisodeText.glucose(GlucoseReportClinicalConstants.veryHighMgDl, usesMgDl: analytics.usesMgDl)))
                .font(.caption)
                .foregroundStyle(Color(.colorSecondary))
        }
    }

    private func draw(_ rows: [StatisticsEpisodeMap.Row], in context: inout GraphicsContext, size: CGSize) {
        let plotWidth = size.width - Layout.labelWidth
        let plotHeight = CGFloat(rows.count) * Layout.rowHeight
        func x(_ minute: Double) -> CGFloat { Layout.labelWidth + plotWidth * CGFloat(minute / (24 * 60)) }

        for (kind, summary) in [(GlucoseReportEpisode.Kind.low, analytics.lowEpisodes), (.high, analytics.highEpisodes)] {
            guard summary.busiestBlockCount >= 2, filter == .all || filter == (kind == .low ? .low : .high) else { continue }
            let start = Double(summary.busiestBlockStartHour * 60)
            let end = start + Double(GlucoseReportEpisodes.blockHours * 60)
            let band = CGRect(x: x(start), y: 0, width: x(end) - x(start), height: plotHeight)
            context.fill(Path(roundedRect: band, cornerRadius: 4), with: .color(StatisticsEpisodeText.color(kind).opacity(0.18)))
        }

        for (index, row) in rows.enumerated() {
            let middle = (CGFloat(index) + 0.5) * Layout.rowHeight
            var line = Path()
            line.move(to: CGPoint(x: Layout.labelWidth, y: middle))
            line.addLine(to: CGPoint(x: size.width, y: middle))
            context.stroke(line, with: .color(Color(.separator).opacity(0.5)), lineWidth: 1)
            if index.isMultiple(of: 2) {
                let label = Text(row.day.formatted(.dateTime.day().month(.abbreviated))).font(.caption2).foregroundColor(Color(.colorSecondary))
                context.draw(label, at: CGPoint(x: 0, y: middle), anchor: .leading)
            }
            for bar in row.bars {
                let width = max(Layout.barHeight, x(bar.end) - x(bar.start))
                let left = min(x(bar.start), size.width - width)
                let shape = Path(roundedRect: CGRect(x: left, y: middle - Layout.barHeight / 2, width: width, height: Layout.barHeight),
                                 cornerRadius: Layout.barHeight / 2)
                context.fill(shape, with: .color(StatisticsEpisodeText.color(bar.kind)))
                if bar.isSevere { context.stroke(shape, with: .color(Color(.colorPrimary)), lineWidth: 1.5) }
            }
        }

        for hour in [0, 6, 12, 18, 24] {
            let label = Text(String(format: "%02d", hour)).font(.caption2).foregroundColor(Color(.colorSecondary))
            let anchor: UnitPoint = hour == 0 ? .bottomLeading : (hour == 24 ? .bottomTrailing : .bottom)
            context.draw(label, at: CGPoint(x: x(Double(hour * 60)), y: size.height), anchor: anchor)
        }
    }
}

/// Lows and highs in a line each; a tap opens the other figures.
private struct StatisticsEpisodeFindings: View {
    let analytics: GlucoseReportAnalytics
    @State private var opened: Set<Bool> = []

    var body: some View {
        VStack(spacing: 8) {
            finding(isLow: true, analytics.lowEpisodes)
            finding(isLow: false, analytics.highEpisodes)
        }
    }

    private func finding(isLow: Bool, _ summary: GlucoseReportEpisodeSummary) -> some View {
        let isOpen = opened.contains(isLow)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isOpen { opened.remove(isLow) } else { opened.insert(isLow) }
                }
            } label: {
                HStack(spacing: 10) {
                    Capsule()
                        .fill(StatisticsEpisodeText.color(isLow ? .low : .high))
                        .frame(width: 4, height: 34)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(isLow: isLow, summary))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(.colorPrimary))
                        Text(detail(summary))
                            .font(.footnote)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                    Spacer(minLength: 8)
                    if summary.count > 0 {
                        Image(systemName: "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color(.colorTertiary))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(summary.count == 0)
            // Never behind a tap: these are the episodes to act on.
            if summary.severeCount > 0 {
                Label(severeText(isLow: isLow, summary), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(ConstantsAppColors.urgent)
                    .padding(.leading, 14)
            }
            if isOpen { figures(summary) }
        }
        .padding(12)
        .background(Color(.tertiarySystemFill).opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func title(isLow: Bool, _ summary: GlucoseReportEpisodeSummary) -> String {
        guard let hours = StatisticsEpisodeText.busiestHours(summary) else {
            return isLow ? Texts_Common.statisticsEpisodesLows : Texts_Common.statisticsEpisodesHighs
        }
        return String(format: isLow ? Texts_Common.statisticsEpisodesLowsMostlyFormat : Texts_Common.statisticsEpisodesHighsMostlyFormat, hours)
    }

    private func detail(_ summary: GlucoseReportEpisodeSummary) -> String {
        guard summary.count > 0 else { return Texts_Common.statisticsEpisodesNone }
        return String(format: Texts_Common.statisticsEpisodesCountFormat, summary.count, analytics.dailySummaries.count,
                      StatisticsDuration.text(minutes: summary.medianDurationMinutes))
    }

    /// How many went below 3.0 mmol/L or above 13.9 mmol/L.
    private func severeText(isLow: Bool, _ summary: GlucoseReportEpisodeSummary) -> String {
        let limit = StatisticsEpisodeText.glucose(isLow ? GlucoseReportClinicalConstants.veryLowMgDl : GlucoseReportClinicalConstants.veryHighMgDl,
                                                  usesMgDl: analytics.usesMgDl)
        return String(format: isLow ? Texts_Common.statisticsEpisodesBelow : Texts_Common.statisticsEpisodesAbove, summary.severeCount, limit)
    }

    private func figures(_ summary: GlucoseReportEpisodeSummary) -> some View {
        HStack(alignment: .top, spacing: 8) {
            figure(Texts_Common.statisticsEpisodesPerDay, GlucoseReportFormatting.number(summary.perDay, decimalPlaces: 1))
            figure(Texts_Common.statisticsEpisodesLongest, StatisticsDuration.text(minutes: summary.longestDurationMinutes))
            figure(Texts_Common.statisticsEpisodesTotal, StatisticsDuration.text(minutes: summary.totalMinutes))
        }
        .padding(.leading, 14)
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color(.colorSecondary))
            Text(value)
                .font(.subheadline)
                .foregroundStyle(Color(.colorPrimary))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Every episode of the period, newest first, under the map. A tap opens its day.
private struct StatisticsEpisodesView: View {
    let analytics: GlucoseReportAnalytics
    let source: StatisticsChartSource
    @State private var filter = StatisticsEpisodeFilter.all
    @State private var carbs: [StatisticsMeal] = []
    @State private var openedDay: StatisticsOpenedDay?

    private struct Day: Identifiable {
        let id: Date
        let episodes: [GlucoseReportEpisode]
    }

    private var days: [Day] {
        let shown = analytics.episodes.filter { filter.includes($0) }
        return Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.start) }
            .map { Day(id: $0.key, episodes: $0.value.sorted { $0.start > $1.start }) }
            .sorted { $0.id > $1.id }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                filters
                StatisticsCard { StatisticsEpisodeMapView(analytics: analytics, filter: filter) }
                StatisticsCard {
                    StatisticsEpisodeFindings(analytics: analytics)
                    StatisticsEpisodesFootnote(usesMgDl: analytics.usesMgDl)
                }
                ForEach(days) { day in
                    Text(StatisticsEpisodeText.day(day.id))
                        .font(.headline)
                        .foregroundStyle(Color(.colorPrimary))
                        .padding(.top, 8)
                        .padding(.horizontal, 16)
                    StatisticsCard {
                        ForEach(day.episodes) { episode in
                            if episode.id != day.episodes.first?.id { Divider() }
                            Button { openedDay = StatisticsOpenedDay(date: day.id) } label: {
                                StatisticsEpisodeRow(episode: episode, meal: StatisticsMeal.before(episode, carbs: carbs), usesMgDl: analytics.usesMgDl, showsChevron: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: 760)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(Texts_Common.statisticsEpisodesTitle)
        .statisticsDaySheet($openedDay, episodes: analytics.episodes, source: source)
        .task { carbs = await StatisticsMealLoader.carbs(from: analytics.periodStart, to: analytics.periodEnd, coreDataManager: source.coreDataManager) }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(StatisticsEpisodeFilter.allCases, id: \.self) { item in
                    let count = analytics.episodes.filter { item.includes($0) }.count
                    Button { filter = item } label: {
                        Text(String(format: item.titleFormat, count))
                            .font(.subheadline.weight(filter == item ? .semibold : .regular))
                            .foregroundStyle(filter == item ? Color.white : Color(.colorPrimary))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(Capsule().fill(filter == item ? ConstantsAppColors.accent : Color(.secondarySystemGroupedBackground)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filter == item ? .isSelected : [])
                }
            }
        }
    }
}

private struct StatisticsEpisodeRow: View {
    let episode: GlucoseReportEpisode
    let meal: StatisticsMeal?
    let usesMgDl: Bool
    var showsChevron = false

    private var color: Color { StatisticsEpisodeText.color(episode.kind) }

    private var title: String {
        String(format: episode.kind == .low ? Texts_Common.statisticsEpisodeLowFormat : Texts_Common.statisticsEpisodeHighFormat,
               episode.start.formatted(date: .omitted, time: .shortened))
    }

    private var detail: String {
        let duration = StatisticsDuration.text(minutes: episode.durationMinutes)
        guard let meal else { return duration }
        return duration + ", " + String(format: Texts_Common.statisticsEpisodeAfterMealFormat, TreatmentTotals.amount(meal.grams) + " " + Texts_TreatmentsView.carbsUnit)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: episode.kind == .low ? "arrowtriangle.down.fill" : "arrowtriangle.up.fill")
                .font(.footnote)
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.2), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(Color(.colorPrimary))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            Spacer(minLength: 8)
            if episode.isSevere {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(ConstantsAppColors.urgent)
                    .accessibilityLabel(episode.kind == .low ? Texts_Common.statisticsVeryLow : Texts_Common.statisticsVeryHigh)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(GlucoseReportFormatting.axisGlucose(episode.extremeMgDl, usesMgDl: usesMgDl))
                    .font(.headline)
                    .foregroundStyle(episode.isSevere ? ConstantsAppColors.urgent : color)
                    .monospacedDigit()
                Text(usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
                    .font(.caption)
                    .foregroundStyle(Color(.colorSecondary))
            }
            .fixedSize()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.colorTertiary))
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private enum StatisticsMealLoader {
    /// The carbs entered in the period and just before it.
    static func carbs(from start: Date, to end: Date, coreDataManager: CoreDataManager) async -> [StatisticsMeal] {
        let context = coreDataManager.privateManagedObjectContext
        let first = start.addingTimeInterval(-StatisticsMeal.interval)
        return await context.perform {
            let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
            request.predicate = NSPredicate(format: "date >= %@ AND date <= %@ AND treatmentType == %d AND (treatmentdeleted == NO OR treatmentdeleted == nil)",
                                            first as NSDate, end as NSDate, Int(TreatmentType.Carbs.rawValue))
            request.returnsObjectsAsFaults = false
            let entries = (try? context.fetch(request)) ?? []
            return entries.map { StatisticsMeal(date: $0.date, grams: $0.value) }
        }
    }
}

/// JugglucoNG's range flow with its day-part strip: the five bands for the chosen hours, high to
/// low, and the day's four six-hour blocks with their own time in range. Blocks combine; none
/// chosen is the whole day.
private struct StatisticsDayPartsCard: View {
    let hourlyRanges: [GlucoseReportHourRanges]
    let usesMgDl: Bool
    /// Set for the running day: the minutes measured so far, which the hours share.
    let measuredMinutes: Int?
    let timeNote: String
    @State private var hourMask = 0

    private struct Band: Identifiable {
        let id: String
        let title: String
        let detail: String
        let percentage: Double
        let color: Color
        var minutes = 0
    }

    private var bands: [Band] {
        let combined = GlucoseReportHourRanges.combined(hourlyRanges, mask: hourMask)
        guard let distribution = combined.distribution else { return [] }
        let veryLow = GlucoseReportClinicalConstants.veryLowMgDl, low = GlucoseReportClinicalConstants.timeInRangeLowMgDl
        let high = GlucoseReportClinicalConstants.timeInRangeHighMgDl, veryHigh = GlucoseReportClinicalConstants.veryHighMgDl
        let minutes = ProportionalIntegerAllocator.allocate(
            [distribution.veryHigh, distribution.high, distribution.target, distribution.low, distribution.veryLow],
            total: GlucoseReportHourRanges.minutes(hourlyRanges, mask: hourMask, measuredMinutes: measuredMinutes))
        let bands = [
            Band(id: "veryHigh", title: Texts_Common.statisticsVeryHigh, detail: "> \(format(veryHigh))",
                 percentage: distribution.veryHigh, color: ConstantsAppColors.urgent),
            Band(id: "high", title: Texts_Common.highStatistics, detail: "\(format(high))–\(format(veryHigh))",
                 percentage: distribution.high, color: ConstantsAppColors.statisticsHigh),
            Band(id: "target", title: Texts_Common.inRangeStatistics, detail: "\(format(low))–\(format(high))",
                 percentage: distribution.target, color: ConstantsAppColors.statisticsInRange),
            Band(id: "low", title: Texts_Common.lowStatistics, detail: "\(format(veryLow))–\(format(low))",
                 percentage: distribution.low, color: ConstantsAppColors.statisticsLow),
            Band(id: "veryLow", title: Texts_Common.statisticsVeryLow, detail: "< \(format(veryLow))",
                 percentage: distribution.veryLow, color: ConstantsAppColors.urgent)
        ]
        return zip(bands, minutes).map { band, value in
            var band = band
            band.minutes = value
            return band
        }
    }

    var body: some View {
        StatisticsCard {
            HStack(alignment: .top, spacing: 12) {
                ForEach(GlucoseReportDayPart.allCases) { part in
                    partColumn(part)
                }
            }

            // A part that is tapped shows its zones; several add up.
            let bands = hourMask == 0 ? [] : bands
            if hourMask == 0 {
                EmptyView()
            } else if bands.isEmpty {
                Text(Texts_Common.statisticsDayPartsNoData)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            } else {
                HStack(alignment: .top, spacing: 12) {
                    // The stacked bar: each band as tall as its share of the time.
                    GeometryReader { geometry in
                        VStack(spacing: 1) {
                            ForEach(bands) { band in
                                if band.percentage > 0.05 {
                                    Rectangle()
                                        .fill(band.color)
                                        .frame(height: max(2, geometry.size.height * band.percentage / 100))
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(width: 14)
                    .clipShape(RoundedRectangle(cornerRadius: 7))

                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(bands) { band in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Circle().fill(band.color).frame(width: 7, height: 7)
                                Text(band.title)
                                    .font(band.id == "target" ? .callout.weight(.semibold) : .caption)
                                    .foregroundStyle(Color(.colorPrimary))
                                Text(band.detail)
                                    .font(.caption2)
                                    .foregroundStyle(Color(.colorSecondary))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Spacer(minLength: 4)
                                Text(StatisticsDuration.text(minutes: band.minutes))
                                    .font(.caption2)
                                    .foregroundStyle(Color(.colorSecondary))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Text(GlucoseReportFormatting.percentage(band.percentage))
                                    .font(band.id == "target" ? .title3.weight(.bold) : .callout.weight(.semibold))
                                    .foregroundStyle(Color(.colorPrimary))
                                    .monospacedDigit()
                            }
                            .padding(.vertical, 2)
                            .padding(.horizontal, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(band.color.opacity(0.03 + 0.11 * band.percentage / 100)))
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                Text(timeNote)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
        }
    }

    private func partColumn(_ part: GlucoseReportDayPart) -> some View {
        let chosen = hourMask != 0 && hourMask & part.hourMask == part.hourMask
        let percent = GlucoseReportHourRanges.combined(hourlyRanges, mask: part.hourMask).distribution?.target
        // 70% is the target that the calendar and the findings use.
        let color = (percent ?? 0) >= GlucoseReportFinding.goodDayPercent ? ConstantsAppColors.statisticsInRange : ConstantsAppColors.statisticsHigh
        return Button {
            withAnimation { hourMask = GlucoseReportDayPart.toggled(part, in: hourMask) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: part.symbol)
                        .font(.caption)
                    Text(part.title)
                        .font(.subheadline)
                }
                .foregroundStyle(chosen ? Color(.systemBlue) : Color(.colorSecondary))
                Text(percent.map { GlucoseReportFormatting.percentage($0) } ?? "–")
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color(.colorPrimary))
                GeometryReader { geometry in
                    Capsule()
                        .fill(color)
                        .frame(width: geometry.size.width * (percent ?? 0) / 100)
                }
                .frame(height: 8)
                .background(Color(.tertiarySystemFill), in: Capsule())
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }

    private func format(_ mgDl: Double) -> String {
        usesMgDl ? String(Int(mgDl)) : String(format: "%.1f", mgDl / 18.0182)
    }
}

extension GlucoseReportDayPart {
    var symbol: String {
        switch self {
        case .night: return "moon.zzz.fill"
        case .morning: return "sunrise.fill"
        case .afternoon: return "sun.max.fill"
        case .evening: return "sunset.fill"
        }
    }

    var title: String {
        switch self {
        case .night: return Texts_Common.statisticsNight
        case .morning: return Texts_Common.statisticsMorning
        case .afternoon: return Texts_Common.statisticsAfternoon
        case .evening: return Texts_Common.statisticsEvening
        }
    }
}

/// The average, the GMI or the estimated HbA1c, and the variation against its target.
private struct StatisticsSummaryView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("useIFCCA1C") private var usesIFCC = false
    @AppStorage("statisticsUseHbA1c") private var useHbA1c = false
    let analytics: GlucoseReportAnalytics

    var body: some View {
        let target = GlucoseReportClinicalConstants.coefficientOfVariationTargetPercentage
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            tile(Texts_Common.averageStatistics, GlucoseReportFormatting.axisGlucose(analytics.averageMgDl, usesMgDl: analytics.usesMgDl),
                 unit: analytics.usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
            tile(useHbA1c ? Texts_Common.a1cStatistics : Texts_Common.statisticsGMI,
                 GlucoseReportFormatting.gmi(GlucoseReportClinicalMath.statisticsPercentage(forAverageMgDl: analytics.averageMgDl, useHbA1c: useHbA1c), usesIFCC: usesIFCC))
                .accessibilityHint(useHbA1c ? Texts_Common.statisticsEstimatedA1c : Texts_Common.statisticsCGMEstimate)
            tile(String(format: Texts_Common.statisticsCVTarget, GlucoseReportFormatting.percentage(target)),
                 GlucoseReportFormatting.percentage(analytics.coefficientOfVariation),
                 color: analytics.coefficientOfVariation <= target ? ConstantsAppColors.statisticsInRange : ConstantsAppColors.statisticsHigh)
        }
    }

    private func tile(_ title: String, _ value: String, unit: String? = nil, color: Color = Color(.colorPrimary)) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .layoutPriority(1)
                if let unit {
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(Color(.colorSecondary))
                }
            }
            Text(title)
                .font(.caption)
                .foregroundStyle(Color(.colorSecondary))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// How a number reads next to its threshold: the colour of the word under it.
private enum StatisticsMetricTone {
    case good, caution, bad, neutral

    var color: Color {
        switch self {
        case .good: return ConstantsAppColors.statisticsInRange
        case .caution: return ConstantsAppColors.statisticsHigh
        case .bad: return ConstantsAppColors.statisticsLow
        case .neutral: return Color(.colorSecondary)
        }
    }
}

private struct StatisticsMetricTile: View {
    let title: String
    let value: String
    var status: String?
    var detail: String?
    var tone = StatisticsMetricTone.neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color(.colorSecondary))
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Color(.colorPrimary))
            if let status {
                Text(status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tone.color)
            }
            if let detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(Color(.colorTertiary))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Glycemia Risk Index with LBGI and HBGI, the variability and spread numbers (GVI, MAGE, day to day, dawn rise, IQR, PGS, best
/// streak) and the comparison with the period before (`GlucoseAdvancedMetrics`, JugglucoNG statistics). The words under the
/// numbers use JugglucoNG's thresholds: rough guides, not a diagnosis.
private struct StatisticsAdvancedMetricsView: View {
    let analytics: GlucoseReportAnalytics
    let metrics: GlucoseAdvancedMetrics
    var columnCount = 2

    private let tileSpacing: CGFloat = 10
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: tileSpacing), count: columnCount)
    }

    private var usesMgDl: Bool { analytics.usesMgDl }

    private var periodDays: Int {
        analytics.dailySummaries.count
    }

    var body: some View {
        VStack(spacing: 10) {
            if let comparison = metrics.comparison {
                StatisticsSection(title: String(format: Texts_Common.statisticsComparisonTitle, periodDays)) {
                    comparisonCard(comparison)
                }
            }

            StatisticsSection(title: Texts_Common.statisticsRiskTitle, detail: "GRI") {
                VStack(alignment: .leading, spacing: 8) {
                    griTile
                    LazyVGrid(columns: columns, spacing: tileSpacing) {
                        lbgiTile
                        hbgiTile
                    }
                    footnote(Texts_Common.statisticsRiskFooter)
                        .padding(.horizontal, 10)
                }
            }

            StatisticsSection(title: Texts_Common.statisticsVariabilityTitle) {
                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(columns: columns, spacing: tileSpacing) {
                        StatisticsMetricTile(
                            title: Texts_Common.statisticsMedian,
                            value: GlucoseReportFormatting.glucose(metrics.medianMgDl, usesMgDl: usesMgDl),
                            detail: String(format: Texts_Common.statisticsMedianDetail,
                                           GlucoseReportFormatting.axisGlucose(metrics.firstQuartileMgDl, usesMgDl: usesMgDl),
                                           GlucoseReportFormatting.axisGlucose(metrics.thirdQuartileMgDl, usesMgDl: usesMgDl))
                        )
                        StatisticsMetricTile(
                            title: "IQR",
                            value: GlucoseReportFormatting.glucose(metrics.interquartileRangeMgDl, usesMgDl: usesMgDl),
                            detail: Texts_Common.statisticsIqrDetail
                        )
                        gviTile
                        pgsTile
                        mageTile
                        moddTile
                        dawnTile
                        StatisticsMetricTile(
                            title: Texts_Common.statisticsBestStreak,
                            value: String(metrics.bestStreakDays),
                            detail: Texts_Common.statisticsBestStreakDetail,
                            tone: metrics.bestStreakDays >= 3 ? .good : .caution
                        )
                    }
                    footnote(Texts_Common.statisticsVariabilityFooter)
                        .padding(.horizontal, 10)
                }
            }
        }
    }

    // MARK: Risk

    private var griTile: some View {
        let gri = metrics.gri
        let zoneText: String
        switch gri.zone {
        case .a: zoneText = String(format: Texts_Common.statisticsGriZoneLowest, gri.zone.letter)
        case .e: zoneText = String(format: Texts_Common.statisticsGriZoneHighest, gri.zone.letter)
        default: zoneText = String(format: Texts_Common.statisticsGriZone, gri.zone.letter)
        }
        let tone: StatisticsMetricTone
        switch gri.zone {
        case .a, .b: tone = .good
        case .c: tone = .caution
        case .d, .e: tone = .bad
        }
        return StatisticsMetricTile(
            title: "GRI",
            value: GlucoseReportFormatting.number(gri.value, decimalPlaces: 1),
            status: zoneText,
            detail: String(format: Texts_Common.statisticsGriComponents,
                           GlucoseReportFormatting.number(gri.hypoComponent, decimalPlaces: 0),
                           GlucoseReportFormatting.number(gri.hyperComponent, decimalPlaces: 0)),
            tone: tone
        )
    }

    private var lbgiTile: some View {
        let value = metrics.risk.lbgi
        let word: String
        if value < 1.1 {
            word = Texts_Common.statisticsRiskMinimal
        } else if value < 2.5 {
            word = Texts_Common.statisticsRiskLow
        } else if value < 5 {
            word = Texts_Common.statisticsRiskModerate
        } else {
            word = Texts_Common.statisticsRiskHigh
        }
        return StatisticsMetricTile(
            title: "LBGI",
            value: GlucoseReportFormatting.number(value, decimalPlaces: 1),
            status: word,
            detail: "< " + GlucoseReportFormatting.number(2.5, decimalPlaces: 1),
            tone: value < 2.5 ? .good : .bad
        )
    }

    private var hbgiTile: some View {
        let value = metrics.risk.hbgi
        let word: String
        if value < 4.5 {
            word = Texts_Common.statisticsRiskLow
        } else if value < 9 {
            word = Texts_Common.statisticsRiskModerate
        } else {
            word = Texts_Common.statisticsRiskHigh
        }
        return StatisticsMetricTile(
            title: "HBGI",
            value: GlucoseReportFormatting.number(value, decimalPlaces: 1),
            status: word,
            detail: "< " + GlucoseReportFormatting.number(4.5, decimalPlaces: 1),
            tone: value < 4.5 ? .good : .bad
        )
    }

    // MARK: Variability and spread

    private var gviTile: some View {
        let gvi = metrics.gvi
        let word: String
        switch gvi.level {
        case .veryStable: word = Texts_Common.statisticsLevelVeryStable
        case .stable: word = Texts_Common.statisticsLevelStable
        case .moderate: word = Texts_Common.statisticsLevelModerate
        case .unstable: word = Texts_Common.statisticsLevelUnstable
        }
        return StatisticsMetricTile(
            title: "GVI",
            value: GlucoseReportFormatting.number(gvi.value, decimalPlaces: 2),
            status: word,
            detail: "< " + GlucoseReportFormatting.number(1.55, decimalPlaces: 2),
            tone: gvi.value < 1.55 ? .good : (gvi.value < 1.90 ? .caution : .bad)
        )
    }

    private var pgsTile: some View {
        let psg = metrics.psg
        let word: String
        let tone: StatisticsMetricTone
        switch psg.state {
        case .stable:
            word = Texts_Common.statisticsLevelStable
            tone = .good
        case .elevated:
            word = Texts_Common.statisticsStateElevated
            tone = .bad
        case .low:
            word = Texts_Common.statisticsStateLow
            tone = .bad
        case .unstable:
            word = Texts_Common.statisticsLevelUnstable
            tone = .caution
        }
        return StatisticsMetricTile(
            title: "PGS",
            value: GlucoseReportFormatting.glucose(psg.baselineMgDl, usesMgDl: usesMgDl),
            status: word,
            detail: String(format: Texts_Common.statisticsPgsConfidence, GlucoseReportFormatting.percentage(psg.confidencePercent)),
            tone: tone
        )
    }

    private var mageTile: some View {
        let value = metrics.mageMgDl
        let (word, tone) = spreadWord(value, steadyBelow: 45, moderateBelow: 90)
        return StatisticsMetricTile(
            title: "MAGE",
            value: GlucoseReportFormatting.glucose(value, usesMgDl: usesMgDl),
            status: word,
            detail: "< " + GlucoseReportFormatting.glucose(45, usesMgDl: usesMgDl),
            tone: tone
        )
    }

    private var moddTile: some View {
        let value = metrics.moddMgDl
        let (word, tone) = value > 0 ? spreadWord(value, steadyBelow: 36, moderateBelow: 60) : (Texts_Common.statisticsNone, StatisticsMetricTone.neutral)
        return StatisticsMetricTile(
            title: Texts_Common.statisticsDayToDay,
            value: value > 0 ? GlucoseReportFormatting.glucose(value, usesMgDl: usesMgDl) : "—",
            status: word,
            detail: "< " + GlucoseReportFormatting.glucose(36, usesMgDl: usesMgDl),
            tone: tone
        )
    }

    private var dawnTile: some View {
        let value = metrics.dawnRiseMgDl
        let (word, tone) = value > 0 ? spreadWord(value, steadyBelow: 30, moderateBelow: 55) : (Texts_Common.statisticsNone, StatisticsMetricTone.neutral)
        return StatisticsMetricTile(
            title: Texts_Common.statisticsDawnRise,
            value: value > 0 ? "+" + GlucoseReportFormatting.glucose(value, usesMgDl: usesMgDl) : "—",
            status: word,
            detail: Texts_Common.statisticsDawnRiseDetail,
            tone: tone
        )
    }

    /// Stable / Moderate / Unstable by two thresholds, as JugglucoNG words MAGE, day to day and dawn rise.
    private func spreadWord(_ value: Double, steadyBelow: Double, moderateBelow: Double) -> (String, StatisticsMetricTone) {
        if value < steadyBelow { return (Texts_Common.statisticsLevelStable, .good) }
        if value < moderateBelow { return (Texts_Common.statisticsLevelModerate, .caution) }
        return (Texts_Common.statisticsLevelUnstable, .bad)
    }

    // MARK: Comparison

    private func comparisonCard(_ comparison: GlucosePeriodComparison) -> some View {
        StatisticsCard {
            comparisonRow(
                title: Texts_Common.statisticsTimeInRange,
                value: GlucoseReportFormatting.percentage(comparison.current.inRangePercent, decimals: 1),
                before: GlucoseReportFormatting.percentage(comparison.previous.inRangePercent, decimals: 1),
                delta: signed(comparison.inRangeDelta, text: GlucoseReportFormatting.percentage(abs(comparison.inRangeDelta), decimals: 1), decimals: 1),
                tone: trendTone(comparison.inRangeDelta, higherIsBetter: true)
            )
            Divider()
            comparisonRow(
                title: Texts_Common.averageStatistics,
                value: GlucoseReportFormatting.glucose(comparison.current.averageMgDl, usesMgDl: usesMgDl),
                before: GlucoseReportFormatting.glucose(comparison.previous.averageMgDl, usesMgDl: usesMgDl),
                delta: signed(comparison.averageDelta, text: GlucoseReportFormatting.glucose(abs(comparison.averageDelta), usesMgDl: usesMgDl), decimals: usesMgDl ? 0 : 1),
                tone: .neutral
            )
            Divider()
            comparisonRow(
                title: Texts_Common.cvStatistics,
                value: GlucoseReportFormatting.percentage(comparison.current.cvPercent, decimals: 1),
                before: GlucoseReportFormatting.percentage(comparison.previous.cvPercent, decimals: 1),
                delta: signed(comparison.cvDelta, text: GlucoseReportFormatting.percentage(abs(comparison.cvDelta), decimals: 1), decimals: 1),
                tone: trendTone(comparison.cvDelta, higherIsBetter: false)
            )
            Divider()
            comparisonRow(
                title: "GRI",
                value: GlucoseReportFormatting.number(comparison.current.griValue, decimalPlaces: 1),
                before: GlucoseReportFormatting.number(comparison.previous.griValue, decimalPlaces: 1),
                delta: signed(comparison.griDelta, text: GlucoseReportFormatting.number(abs(comparison.griDelta), decimalPlaces: 1), decimals: 1),
                tone: trendTone(comparison.griDelta, higherIsBetter: false)
            )
            footnote(Texts_Common.statisticsComparisonFooter)
        }
    }

    private func comparisonRow(title: String, value: String, before: String, delta: String, tone: StatisticsMetricTone) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.colorPrimary))
                Text(String(format: Texts_Common.statisticsComparisonBefore, before))
                    .font(.caption)
                    .foregroundStyle(Color(.colorSecondary))
                    .monospacedDigit()
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.colorPrimary))
                    .monospacedDigit()
                Text(delta)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tone.color)
                    .monospacedDigit()
            }
        }
    }

    /// A change of three points or more is worth a colour, anything smaller is ordinary variation.
    private func trendTone(_ delta: Double, higherIsBetter: Bool) -> StatisticsMetricTone {
        guard abs(delta) >= 3 else { return .neutral }
        return (delta > 0) == higherIsBetter ? .good : .caution
    }

    /// `text` is the magnitude already formatted; a change that rounds to nothing carries no sign.
    private func signed(_ delta: Double, text: String, decimals: Int) -> String {
        let rounded = abs(delta).round(toDecimalPlaces: decimals)
        guard rounded > 0 else { return text }
        return (delta < 0 ? "-" : "+") + text
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Color(.colorSecondary))
    }
}

/// Time in range: the percentage, the five zones, the change from the period before and how much of the day the
/// readings cover. The switch shows the tight range instead.
private struct StatisticsTimeInRangeCard: View {
    let analytics: GlucoseReportAnalytics
    @AppStorage("statisticsShowsTightRange") private var showsTightRange = false
    @ScaledMetric(relativeTo: .largeTitle) private var percentSize: CGFloat = 54

    private struct Zone: Identifiable {
        let id: Int
        let range: String
        let color: Color
        let value: GlucoseReportZone
    }

    private var zones: [Zone] {
        let minutes = analytics.measuredMinutesSoFar ?? 24 * 60
        let low = limit(GlucoseReportClinicalConstants.timeInRangeLowMgDl)
        if showsTightRange {
            let high = limit(GlucoseReportClinicalConstants.timeInTightRangeHighMgDl)
            return make(analytics.tightRangeDistribution.zones(totalMinutes: minutes, splitsEnds: false), [
                ("< \(low)", ConstantsAppColors.statisticsLow), ("\(low)–\(high)", ConstantsAppColors.statisticsInRange),
                ("> \(high)", ConstantsAppColors.statisticsHigh)
            ])
        }
        let veryLow = limit(GlucoseReportClinicalConstants.veryLowMgDl)
        let high = limit(GlucoseReportClinicalConstants.timeInRangeHighMgDl)
        let veryHigh = limit(GlucoseReportClinicalConstants.veryHighMgDl)
        return make(analytics.rangeDistribution.zones(totalMinutes: minutes, splitsEnds: true), [
            ("< \(veryLow)", ConstantsAppColors.urgent), ("\(veryLow)–\(low)", ConstantsAppColors.statisticsLow),
            ("\(low)–\(high)", ConstantsAppColors.statisticsInRange), ("\(high)–\(veryHigh)", ConstantsAppColors.statisticsHigh),
            ("> \(veryHigh)", ConstantsAppColors.urgent)
        ])
    }

    private func make(_ values: [GlucoseReportZone], _ looks: [(String, Color)]) -> [Zone] {
        zip(values, looks).enumerated().map { Zone(id: $0.offset, range: $0.element.1.0, color: $0.element.1.1, value: $0.element.0) }
    }

    var body: some View {
        let zones = zones
        let inRange = zones[zones.count / 2]
        StatisticsCard {
            HStack(spacing: 8) {
                Text(Texts_Common.statisticsTimeInRange)
                    .font(.headline)
                    .foregroundStyle(Color(.colorPrimary))
                    .lineLimit(2)
                Spacer(minLength: 0)
                Picker(Texts_Common.statisticsTimeInRange, selection: $showsTightRange) {
                    Text(rangeTitle(GlucoseReportClinicalConstants.timeInRangeHighMgDl)).tag(false)
                    Text(rangeTitle(GlucoseReportClinicalConstants.timeInTightRangeHighMgDl)).tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 180)
            }

            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(inRange.value.percent)")
                        .font(.system(size: percentSize, weight: .semibold))
                        .monospacedDigit()
                    Text("%")
                        .font(.title2.weight(.semibold))
                }
                .foregroundStyle(ConstantsAppColors.statisticsInRange)
                .layoutPriority(1)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(StatisticsDuration.text(minutes: inRange.value.minutes))
                        .font(.headline)
                        .foregroundStyle(Color(.colorPrimary))
                    Text(StatisticsDuration.note(for: analytics))
                        .font(.footnote)
                        .foregroundStyle(Color(.colorSecondary))
                    if !showsTightRange, let comparison = analytics.advancedMetrics?.comparison {
                        change(comparison.inRangeDelta)
                    }
                }
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
            }

            StatisticsZoneBar(zones: zones.map { ($0.value.percentage, $0.color) })
                .frame(height: 20)
                .accessibilityHidden(true)

            HStack(alignment: .top, spacing: 4) {
                ForEach(zones) { zone in
                    VStack(spacing: 2) {
                        Text(zone.value.percentText)
                            .font(.headline)
                            .foregroundStyle(zone.color)
                        Text(zone.range)
                            .font(.caption)
                            .foregroundStyle(Color(.colorPrimary))
                        Text(StatisticsDuration.text(minutes: zone.value.minutes))
                            .font(.caption2)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }

            Divider()

            let isCovered = analytics.dataCapturePercentage >= GlucoseReportClinicalConstants.minimumDataCapturePercentage
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: Texts_Common.statisticsReadingsCover, GlucoseReportFormatting.percentage(analytics.dataCapturePercentage)))
                    if !isCovered {
                        Text(String(format: Texts_Common.statisticsTargetGreaterThanOrEqual,
                                    GlucoseReportFormatting.percentage(GlucoseReportClinicalConstants.minimumDataCapturePercentage)))
                            .foregroundStyle(ConstantsAppColors.statisticsHigh)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: isCovered ? "checkmark" : "exclamationmark.triangle.fill")
                    .foregroundStyle(isCovered ? ConstantsAppColors.statisticsInRange : ConstantsAppColors.statisticsHigh)
                    .accessibilityHidden(true)
            }
            .font(.footnote)
            .foregroundStyle(Color(.colorSecondary))
        }
    }

    private func change(_ delta: Double) -> some View {
        let points = Int(delta.rounded())
        let days = Int((analytics.periodEnd.timeIntervalSince(analytics.periodStart) / 86_400).rounded())
        let value = points > 0 ? "+\(points)" : points < 0 ? "−\(-points)" : "0"
        let text = GlucoseReportPeriod(rawValue: days) == nil
            ? String(format: Texts_Common.statisticsChangeFromPreviousPeriod, value)
            : String(format: Texts_Common.statisticsChangeFromPreviousDays, value, days)
        return Text(text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(points > 0 ? ConstantsAppColors.statisticsInRange : points < 0 ? ConstantsAppColors.statisticsHigh : Color(.colorSecondary))
    }

    private func rangeTitle(_ high: Double) -> String {
        "\(limit(GlucoseReportClinicalConstants.timeInRangeLowMgDl))–\(limit(high))"
    }

    /// A limit without an empty decimal: 3.9, 10.
    private func limit(_ mgDl: Double) -> String {
        let text = GlucoseReportFormatting.axisGlucose(mgDl, usesMgDl: analytics.usesMgDl)
        guard !analytics.usesMgDl, text.count > 2, text.hasSuffix("0") else { return text }
        return String(text.dropLast(2))
    }
}

/// The zones side by side, low on the left; a zone with any time keeps a visible sliver.
private struct StatisticsZoneBar: View {
    let zones: [(percentage: Double, color: Color)]

    var body: some View {
        let shown = zones.filter { $0.percentage > 0 }
        GeometryReader { geometry in
            let gap: CGFloat = 2
            let width = max(0, geometry.size.width - gap * CGFloat(max(0, shown.count - 1)))
            let slivers = shown.map { max(3, width * CGFloat($0.percentage / 100)) }
            let scale = width / max(1, slivers.reduce(0, +))
            HStack(spacing: gap) {
                ForEach(shown.indices, id: \.self) { index in
                    Rectangle()
                        .fill(shown[index].color)
                        .frame(width: slivers[index] * scale)
                }
            }
        }
        .background(shown.isEmpty ? Color(.tertiarySystemFill) : Color.clear)
        .clipShape(Capsule())
    }
}

private struct StatisticsAGPCard: View {
    let analytics: GlucoseReportAnalytics

    var body: some View {
        StatisticsSection(title: Texts_Common.statisticsAmbulatoryGlucoseProfile) {
            StatisticsCard {
                StatisticsAGPChart(points: analytics.agpPoints, usesMgDl: analytics.usesMgDl)
            }
        }
    }
}

private struct StatisticsAGPChart: View {
    let points: [GlucoseReportAGPPoint]
    let usesMgDl: Bool

    var body: some View {
        GeometryReader { geometry in
            AGPChartView(
                points: points,
                usesMgDl: usesMgDl,
                presentation: .statistics,
                emptyMessage: Texts_Common.statisticsInsufficientAGPData,
                fixedPlotWidth: plotWidth(for: geometry.size.width)
            )
        }
        .frame(height: 165)
    }

    private func plotWidth(for availableWidth: CGFloat) -> CGFloat {
        max(0, availableWidth - ConstantsStatistics.chartTrailingAxisWidth)
    }
}

private struct StatisticsTrendCard: View {
    @AppStorage("useIFCCA1C") private var usesIFCC = false
    @AppStorage("statisticsUseHbA1c") private var useHbA1c = false
    let trendPoints: [GlucoseReportTrendPoint]

    var body: some View {
        VStack(spacing: 10) {
            StatisticsSection(title: estimateTrendTitle, detail: trendIntervalTitle) {
                StatisticsCard {
                    trendChart(
                        title: estimateTrendTitle,
                        yDomain: gmiDomain,
                        decimalPlaces: usesIFCC ? 0 : 1,
                        value: { GlucoseReportClinicalMath.gmiValue(estimatePercentage($0), usesIFCC: usesIFCC) },
                        labelText: { GlucoseReportFormatting.number($0, decimalPlaces: usesIFCC ? 0 : 1) + (usesIFCC ? " mmol/mol" : "%") }
                    )
                }
            }

            StatisticsSection(title: Texts_Common.statisticsCVTrend) {
                StatisticsCard {
                    trendChart(
                        title: Texts_Common.statisticsCVTrend,
                        yDomain: 0 ... 60,
                        decimalPlaces: 0,
                        value: { $0.coefficientOfVariation },
                        labelText: { "\(GlucoseReportFormatting.number($0, decimalPlaces: 0))%" }
                    )
                }
            }

            if hasTDDTrendData {
                StatisticsSection(title: Texts_Common.statisticsAverageTDD) {
                    StatisticsCard {
                        trendChart(
                            title: Texts_Common.statisticsAverageTDD,
                            yDomain: upperDomain(values: trendPoints.compactMap(\.averageTDDPerDay), minimum: 20),
                            decimalPlaces: 0,
                            value: { $0.averageTDDPerDay },
                            labelText: { "\(GlucoseReportFormatting.number($0, decimalPlaces: 1)) U" }
                        )
                    }
                }
            }

            if hasCarbTrendData {
                StatisticsSection(title: Texts_Common.statisticsAverageCarbs) {
                    StatisticsCard {
                        trendChart(
                            title: Texts_Common.statisticsAverageCarbs,
                            yDomain: upperDomain(values: trendPoints.compactMap(\.averageCarbsPerDay), minimum: 100),
                            decimalPlaces: 0,
                            value: { $0.averageCarbsPerDay },
                            labelText: { "\(GlucoseReportFormatting.number($0, decimalPlaces: 0)) g" }
                        )
                    }
                }
            }
        }
    }

    private func trendChart(
        title: String,
        yDomain: ClosedRange<Double>,
        decimalPlaces: Int,
        value: @escaping (GlucoseReportTrendPoint) -> Double?,
        labelText: @escaping (Double) -> String
    ) -> some View {
        GeometryReader { geometry in
            Chart {
                ForEach(trendPoints) { point in
                    if let valueForPoint = value(point) {
                        LineMark(
                            x: .value("Date", point.date),
                            y: .value(title, valueForPoint)
                        )
                        .lineStyle(StrokeStyle(lineWidth: 2.0))
                        .foregroundStyle(Color.cyan)
                        .interpolationMethod(.catmullRom)

                        PointMark(
                            x: .value("Date", point.date),
                            y: .value(title, valueForPoint)
                        )
                        .symbolSize(10)
                        .foregroundStyle(Color.cyan)
                        .annotation(position: .top, alignment: annotationAlignment(for: point)) {
                            if isTerminalTrendPoint(point) {
                                Text(labelText(valueForPoint))
                                    .font(.system(size: ConstantsStatistics.chartAxisLabelFontSize + 1, weight: .semibold))
                                    .foregroundStyle(ConstantsAppColors.warning)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
            .chartLegend(.hidden)
            .chartXScale(domain: xDomain)
            .chartYScale(domain: yDomain)
            .chartYAxis {
                AxisMarks(position: .trailing, values: yAxisValues(for: yDomain)) { value in
                    AxisGridLine()
                        .foregroundStyle(Color(.colorSecondary).opacity(0.55))
                    AxisValueLabel {
                        if let axisValue = value.as(Double.self) {
                            Text(GlucoseReportFormatting.number(axisValue, decimalPlaces: decimalPlaces))
                                .font(.system(size: ConstantsStatistics.chartAxisLabelFontSize + 1))
                                .foregroundStyle(Color(.colorSecondary))
                                .monospacedDigit()
                                .frame(width: ConstantsStatistics.chartYAxisLabelWidth, alignment: .leading)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: xGridDates) { _ in
                    AxisGridLine()
                        .foregroundStyle(Color(.colorSecondary).opacity(0.55))
                }
            }
            // Fix the plot width itself so differing axis values cannot move the final time point.
            .chartPlotStyle { plotArea in
                plotArea.frame(width: max(0, geometry.size.width - ConstantsStatistics.chartTrailingAxisWidth))
            }
            .overlay {
                if trendPoints.isEmpty {
                    Text(Texts_Common.statisticsInsufficientData)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(.colorSecondary))
                }
            }
        }
        .frame(height: 76)
    }

    private var hasTDDTrendData: Bool {
        trendPoints.contains { $0.averageTDDPerDay != nil }
    }

    private var hasCarbTrendData: Bool {
        trendPoints.contains { $0.averageCarbsPerDay != nil }
    }

    private var trendIntervalTitle: String {
        switch trendPoints.first?.interval {
        case .daily: return Texts_Common.statisticsDaily
        case .threeDay: return Texts_Common.statisticsThreeDay
        case .weekly: return Texts_Common.statisticsWeekly
        case .none: return ""
        }
    }

    private var estimateTrendTitle: String {
        useHbA1c ? Texts_Common.statisticsEstimatedA1cTrend : Texts_Common.statisticsGMITrend
    }

    private func estimatePercentage(_ point: GlucoseReportTrendPoint) -> Double {
        GlucoseReportClinicalMath.statisticsPercentage(forAverageMgDl: point.averageMgDl, useHbA1c: useHbA1c)
    }

    private var gmiDomain: ClosedRange<Double> {
        GlucoseReportClinicalMath.gmiDomain(percentages: trendPoints.map(estimatePercentage), usesIFCC: usesIFCC)
    }

    private func upperDomain(values: [Double], minimum: Double) -> ClosedRange<Double> {
        guard let maximum = values.max(), maximum > 0 else { return 0 ... minimum }
        return 0 ... max(minimum, ceil(maximum * 1.15 / 10) * 10)
    }

    private var orderedTrendPoints: [GlucoseReportTrendPoint] {
        trendPoints.sorted { $0.date < $1.date }
    }

    private var xDomain: ClosedRange<Date> {
        guard let firstDate = orderedTrendPoints.first?.date,
              let lastDate = orderedTrendPoints.last?.date,
              firstDate < lastDate else {
            let now = Date()
            return now.addingTimeInterval(-24 * 60 * 60) ... now
        }

        return firstDate ... lastDate
    }

    private var xGridDates: [Date] {
        let duration = xDomain.upperBound.timeIntervalSince(xDomain.lowerBound)
        return (0 ... 4).map { index in
            xDomain.lowerBound.addingTimeInterval(duration * Double(index) / 4)
        }
    }

    private func isTerminalTrendPoint(_ point: GlucoseReportTrendPoint) -> Bool {
        point.date == orderedTrendPoints.first?.date || point.date == orderedTrendPoints.last?.date
    }

    private func annotationAlignment(for point: GlucoseReportTrendPoint) -> Alignment {
        guard let firstDate = orderedTrendPoints.first?.date,
              let lastDate = orderedTrendPoints.last?.date else {
            return .center
        }

        if point.date == firstDate {
            return .leading
        }

        if point.date == lastDate {
            return .trailing
        }

        return .center
    }

    private func yAxisValues(for domain: ClosedRange<Double>) -> [Double] {
        let midpoint = (domain.lowerBound + domain.upperBound) / 2
        return [domain.lowerBound, midpoint, domain.upperBound]
    }

}

private struct StatisticsDailyPatternCard: View {
    let analytics: GlucoseReportAnalytics

    private var dayCount: Int { analytics.dailySummaries.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            StatisticsSection(title: Texts_Common.statisticsDailyPattern, detail: String(format: Texts_Common.statisticsAverageFormat, GlucoseReportFormatting.percentage(overallInRangePercentage))) {
                StatisticsCard {
                    Chart {
                    ForEach(analytics.dailySummaries) { summary in
                        if summary.sampleCount > 0 {
                            BarMark(
                                x: .value("Date", summary.date, unit: .day),
                                y: .value("In Range", summary.targetPercentage)
                            )
                            .foregroundStyle(ConstantsAppColors.statisticsInRange)
                        }
                    }

                    RuleMark(y: .value("Target", GlucoseReportClinicalConstants.dailyTimeInRangeTargetPercentage))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [3, 4]))
                        .foregroundStyle(ThemeColor.ink.opacity(0.9))
                }
                .chartYScale(domain: 0 ... 100)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0.0, 25.0, 50.0, 75.0, 100.0]) { value in
                        AxisGridLine()
                            .foregroundStyle(Color(.separator).opacity(0.45))
                        AxisValueLabel {
                            if let axisValue = value.as(Double.self) {
                                Text(axisValue.round(toDecimalPlaces: 0).stringWithoutTrailingZeroes)
                                    .font(.system(size: ConstantsStatistics.chartAxisLabelFontSize + 1))
                                    .foregroundStyle(Color(.colorSecondary))
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: xAxisDates) { value in
                        AxisTick()
                            .foregroundStyle(Color(.colorSecondary))
                        AxisGridLine()
                            .foregroundStyle(Color(.separator).opacity(0.45))
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(axisLabel(for: date))
                                    .font(.system(size: ConstantsStatistics.chartAxisLabelFontSize + 1))
                                    .foregroundStyle(Color(.colorSecondary))
                            }
                        }
                    }
                }
                .frame(height: 175)
                }
            }

            Text(dailyPatternFooter)
                .font(.caption2)
                .foregroundStyle(Color(.colorSecondary))
                .padding(.horizontal, 12)
        }
    }

    /// Format the fixed clinical range in the same units as the rest of this report.
    private var dailyPatternFooter: String {
        let low = GlucoseReportClinicalConstants.timeInRangeLowMgDl.mgDlToMmolAndToString(mgDl: analytics.usesMgDl)
        let high = GlucoseReportClinicalConstants.timeInRangeHighMgDl.mgDlToMmolAndToString(mgDl: analytics.usesMgDl)
        let unit = analytics.usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        return Texts_Common.statisticsDailyPatternFooter(range: "\(low)-\(high) \(unit)")
    }

    private var overallInRangePercentage: Double {
        // Weight the summary with every sample in the selected report period, exactly like the TIR
        // card above. Averaging daily percentages equally produces a different answer whenever one
        // day has less CGM coverage than another.
        analytics.rangeDistribution.target
    }

    private var xAxisDates: [Date] {
        let calendar = Calendar.current
        let dates = analytics.dailySummaries.map(\.date)

        // Weekly and fortnightly dates up to 75 days, then month starts.
        switch dayCount {
        case ...30:
            return dates.enumerated().compactMap { index, date in index.isMultiple(of: 7) ? date : nil }
        case ...75:
            return dates.enumerated().compactMap { index, date in index.isMultiple(of: 14) ? date : nil }
        case ...135:
            return dates.filter { calendar.component(.day, from: $0) == 1 }
        case ...270:
            return dates.filter {
                calendar.component(.day, from: $0) == 1 && calendar.component(.month, from: $0).isMultiple(of: 2)
            }
        default:
            return dates.filter {
                calendar.component(.day, from: $0) == 1 && (calendar.component(.month, from: $0) - 1).isMultiple(of: 4)
            }
        }
    }

    private func axisLabel(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(dayCount <= 75 ? "d MMM" : "MMM")
        return formatter.string(from: date)
    }
}

/// What a day's glucose chart is loaded from.
private struct StatisticsChartSource {
    let coreDataManager: CoreDataManager
    let nightscoutSyncManager: NightscoutSyncManager
    let statisticsManager: StatisticsManager
    let refreshRevision: Int
}

/// Two dates, one day or many, no later than today and no earlier than the first reading.
private struct StatisticsDateRangeSheet: View {
    private let bounds: ClosedRange<Date>
    private let apply: (Date, Date) -> Void
    @State private var first: Date
    @State private var last: Date
    @Environment(\.dismiss) private var dismiss

    init(range: StatisticsRange, earliest: Date?, apply: @escaping (Date, Date) -> Void) {
        let now = Date()
        let calendar = Calendar.current
        let oldest = earliest ?? calendar.date(byAdding: .year, value: -1, to: now) ?? now
        let lower = calendar.startOfDay(for: min(oldest, now))
        bounds = lower...now
        self.apply = apply

        var start = calendar.date(byAdding: .day, value: -6, to: now) ?? now
        var end = now
        if case .custom(let chosenFirst, let chosenLast) = range {
            start = chosenFirst
            end = chosenLast
        }
        _first = State(initialValue: min(max(start, lower), now))
        _last = State(initialValue: min(max(end, lower), now))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(Texts_Common.csvFrom, selection: $first, in: bounds, displayedComponents: .date)
                    DatePicker(Texts_Common.csvTo, selection: $last, in: bounds, displayedComponents: .date)
                } footer: {
                    Text(String(format: Texts_Common.statisticsDaysCount, GlucoseReportWindow.days(from: first, to: last, now: Date()).dayCount))
                }
            }
            .onChange(of: first) { _, value in
                if Calendar.current.compare(last, to: value, toGranularity: .day) == .orderedAscending { last = value }
            }
            .onChange(of: last) { _, value in
                if Calendar.current.compare(value, to: first, toGranularity: .day) == .orderedAscending { first = value }
            }
            .navigationTitle(Texts_Common.statisticsDates)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Texts_Common.Cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.Ok) {
                        apply(first, last)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Glucy's "Day by day": one square per day of the window, shaded by time in range; a tap opens
/// the day.
private struct StatisticsCalendarSection: View {
    let analytics: GlucoseReportAnalytics
    let open: (GlucoseReportDailySummary) -> Void
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        StatisticsSection(title: Texts_Common.statisticsCalendar) {
            StatisticsCard {
                // One month per row on a phone, side by side on a wide screen.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 440), spacing: 20, alignment: .top)], alignment: .leading, spacing: 16) {
                    ForEach(GlucoseReportCalendarMonth.make(analytics.dailySummaries)) { month in
                        monthView(month)
                    }
                }
                legend
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
        }
    }

    private func monthView(_ month: GlucoseReportCalendarMonth) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(month.id.formatted(.dateTime.month(.wide).year()))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(.colorPrimary))
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(GlucoseReportCalendarMonth.weekdaySymbols(), id: \.self) { symbol in
                    Text(symbol)
                        .font(.caption2)
                        .foregroundStyle(Color(.colorSecondary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                // Negative ids keep the empty cells apart from the days.
                ForEach((0..<month.leadingBlanks).map { -1 - $0 }, id: \.self) { _ in
                    Color.clear.aspectRatio(1, contentMode: .fit)
                }
                ForEach(month.days) { day in
                    cell(day)
                }
            }
        }
    }

    @ViewBuilder private func cell(_ day: GlucoseReportDailySummary) -> some View {
        let number = day.date.formatted(.dateTime.day())
        if day.sampleCount > 0 {
            Button {
                open(day)
            } label: {
                StatisticsHeatSquare(percent: day.targetPercentage)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 0) {
                            Text(number)
                                .font(.caption.weight(.semibold))
                            // For those who cannot tell the colours apart, the value itself.
                            if differentiateWithoutColor {
                                Text(GlucoseReportFormatting.percentage(day.targetPercentage))
                                    .font(.caption2)
                            }
                        }
                        .foregroundStyle(Color.black.opacity(0.75))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(day.date.formatted(date: .long, time: .omitted)), \(Texts_Common.statisticsTimeInRange) \(GlucoseReportFormatting.percentage(day.targetPercentage))")
        } else {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.tertiarySystemFill))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Text(number)
                        .font(.caption)
                        .foregroundStyle(Color(.colorTertiary))
                }
                .accessibilityHidden(true)
        }
    }

    private var legend: some View {
        HStack(spacing: 8) {
            Text("< " + GlucoseReportFormatting.percentage(25.0))
            LinearGradient(stops: [
                .init(color: StatisticsHeatSquare.color(.poor), location: 0),
                .init(color: StatisticsHeatSquare.color(.poor), location: 0.25),
                .init(color: StatisticsHeatSquare.color(.middle), location: 0.5),
                .init(color: StatisticsHeatSquare.color(.good), location: 0.7),
                .init(color: StatisticsHeatSquare.color(.good), location: 1)
            ], startPoint: .leading, endPoint: .trailing)
                .frame(height: 10)
                .clipShape(Capsule())
            Text("≥ " + GlucoseReportFormatting.percentage(70.0))
        }
        .font(.caption2)
        .foregroundStyle(Color(.colorSecondary))
        .monospacedDigit()
        .accessibilityHidden(true)
    }

    private var footer: String {
        let low = GlucoseReportClinicalConstants.timeInRangeLowMgDl.mgDlToMmolAndToString(mgDl: analytics.usesMgDl)
        let high = GlucoseReportClinicalConstants.timeInRangeHighMgDl.mgDlToMmolAndToString(mgDl: analytics.usesMgDl)
        let unit = analytics.usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        return String(format: Texts_Common.statisticsCalendarFooter, "\(low)-\(high) \(unit)")
    }
}

private struct StatisticsHeatSquare: View {
    let percent: Double

    var body: some View {
        let heat = GlucoseReportDayHeat.of(inRangePercent: percent)
        RoundedRectangle(cornerRadius: 8)
            .fill(Self.color(heat.base))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Self.color(heat.blend))
                    .opacity(heat.amount)
            }
    }

    static func color(_ tone: GlucoseReportDayHeat.Tone) -> Color {
        switch tone {
        case .poor: return ConstantsAppColors.statisticsLow
        case .middle: return ConstantsAppColors.statisticsHigh
        case .good: return ConstantsAppColors.statisticsInRange
        }
    }
}

/// A day to show in a sheet.
private struct StatisticsOpenedDay: Identifiable {
    let date: Date
    var id: Date { date }
}

private extension View {
    func statisticsDaySheet(_ day: Binding<StatisticsOpenedDay?>, episodes: [GlucoseReportEpisode], source: StatisticsChartSource) -> some View {
        // A blood glucose check entered in the day's list may be offered as a calibration, once no sheet is in the way.
        sheet(item: day, onDismiss: { NotificationCenter.default.post(name: .journalCalibrationCandidateAvailable, object: nil) }) { opened in
            StatisticsDaySheet(day: opened.date, periodEpisodes: episodes, source: source)
        }
    }
}

/// One day: its ranges and values, the curve with food and doses under it, its episodes and totals. The arrows and a
/// swipe go to the next day.
private struct StatisticsDaySheet: View {
    /// The episodes of the period on the screen behind. They are whole where the day alone would cut them at midnight.
    let periodEpisodes: [GlucoseReportEpisode]
    let source: StatisticsChartSource
    @State private var day: Date
    @State private var analytics: GlucoseReportAnalytics?
    @State private var selected: GlucoseReportEpisode?
    @State private var carbs: [StatisticsMeal] = []
    @StateObject private var entries: TreatmentsViewModel
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var percentSize: CGFloat = 48

    init(day: Date, periodEpisodes: [GlucoseReportEpisode], source: StatisticsChartSource) {
        self.periodEpisodes = periodEpisodes
        self.source = source
        _day = State(initialValue: Calendar.current.startOfDay(for: day))
        _entries = StateObject(wrappedValue: TreatmentsViewModel(coreDataManager: source.coreDataManager, day: day))
    }

    private var usesMgDl: Bool { UserDefaults.standard.bloodGlucoseUnitIsMgDl }
    private var interval: DateInterval { DayGlucoseCurve.interval(of: day) }

    /// The day's episodes, newest first.
    private var episodes: [GlucoseReportEpisode] {
        let interval = interval
        let ofPeriod = periodEpisodes.filter { $0.start < interval.end && $0.end > interval.start }
        return (ofPeriod.isEmpty ? analytics?.episodes ?? [] : ofPeriod).sorted { $0.start > $1.start }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    DayNavigator(day: $day)
                    summaryCard
                    chartCard
                    if !episodes.isEmpty { episodesCard }
                    if entries.dayTotals != TreatmentTotals() { totalsCard }
                    NavigationLink {
                        StatisticsDayEntriesView(coreDataManager: source.coreDataManager, day: day)
                    } label: {
                        Label(Texts_Common.statisticsDayEntries, systemImage: "list.bullet.rectangle")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { value in
                // Sideways only, so that scrolling does not change the day.
                guard abs(value.translation.width) > 80, abs(value.translation.width) > abs(value.translation.height) * 2 else { return }
                move(by: value.translation.width < 0 ? 1 : -1)
            })
            // On the root of the stack, so that it also runs on the way back from the day's list.
            .task(id: "\(day.timeIntervalSince1970)-\(source.refreshRevision)") { await load() }
            .navigationTitle(Texts_Common.statisticsDayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Texts_Common.close)
                }
            }
        }
    }

    private func move(by days: Int) {
        guard let other = Calendar.current.date(byAdding: .day, value: days, to: day), other <= Date() else { return }
        day = Calendar.current.startOfDay(for: other)
    }

    @MainActor private func load() async {
        let requested = day
        selected = nil
        if entries.selectedDate != requested {
            analytics = nil
            entries.selectedDateChanged(requested)
        } else {
            entries.reloadTreatments()
        }
        var configuration = GlucoseReportConfiguration(
            patientName: "", patientID: "", period: .seven, aidPeriod: .notIncluded,
            paperSize: UserDefaults.standard.reportPaperSize, language: UserDefaults.standard.reportLanguage)
        configuration.window = GlucoseReportWindow.days(from: requested, to: requested, now: Date())
        let result = await source.statisticsManager.reportAnalytics(for: configuration)
        let interval = DayGlucoseCurve.interval(of: requested)
        let eaten = await StatisticsMealLoader.carbs(from: interval.start, to: interval.end, coreDataManager: source.coreDataManager)
        guard !Task.isCancelled, day == requested else { return }
        analytics = result
        carbs = eaten
    }

    // MARK: cards

    private var summaryCard: some View {
        StatisticsCard {
            if let analytics, analytics.hasData, let summary = analytics.dailySummaries.last {
                let zones = analytics.rangeDistribution.zones(totalMinutes: summary.measuredMinutes, splitsEnds: true)
                HStack(alignment: .center, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("\(zones[2].percent)")
                            .font(.system(size: percentSize, weight: .semibold))
                        Text("%")
                            .font(.title3.weight(.semibold))
                    }
                    .foregroundStyle(ConstantsAppColors.statisticsInRange)
                    .layoutPriority(1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Texts_Common.statisticsDayInRange)
                        Text(StatisticsDuration.text(minutes: zones[2].minutes))
                    }
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack(alignment: .top, spacing: 12) {
                            column(Texts_Common.statisticsMinimum, summary.minimumMgDl)
                            column(Texts_Common.averageStatistics, summary.averageMgDl)
                            column(Texts_Common.statisticsMaximum, summary.maximumMgDl)
                        }
                        // Once for the three; VoiceOver reads it with each.
                        Text(usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
                            .font(.caption2)
                            .foregroundStyle(Color(.colorSecondary))
                            .accessibilityHidden(true)
                    }
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                StatisticsZoneBar(zones: zip(zones, Self.colors).map { ($0.percentage, $1) })
                    .frame(height: 12)
                    .accessibilityHidden(true)
                Text(Self.zoneText(zones))
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            } else if analytics == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                Text(Texts_Common.statisticsDayEmpty)
                    .foregroundStyle(Color(.colorSecondary))
            }
        }
    }

    private static var colors: [Color] {
        [ConstantsAppColors.urgent, ConstantsAppColors.statisticsLow, ConstantsAppColors.statisticsInRange, ConstantsAppColors.statisticsHigh, ConstantsAppColors.urgent]
    }

    /// "high 12%, very high 3%, low 0%"; the very high and the very low only when there was any.
    private static func zoneText(_ zones: [GlucoseReportZone]) -> String {
        var parts = [Texts_Common.highStatistics + " " + zones[3].percentText]
        if zones[4].percentage > 0 { parts.append(Texts_Common.statisticsVeryHigh + " " + zones[4].percentText) }
        parts.append(Texts_Common.lowStatistics + " " + zones[1].percentText)
        if zones[0].percentage > 0 { parts.append(Texts_Common.statisticsVeryLow + " " + zones[0].percentText) }
        return parts.map { $0.lowercased() }.joined(separator: ", ")
    }

    private func column(_ title: String, _ mgDl: Double) -> some View {
        let isVeryLow = mgDl < GlucoseReportClinicalConstants.veryLowMgDl
        let isSevere = isVeryLow || mgDl > GlucoseReportClinicalConstants.veryHighMgDl
        return VStack(spacing: 2) {
            HStack(spacing: 3) {
                if isSevere {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .accessibilityLabel(isVeryLow ? Texts_Common.statisticsVeryLow : Texts_Common.statisticsVeryHigh)
                }
                Text(GlucoseReportFormatting.axisGlucose(mgDl, usesMgDl: usesMgDl))
                    .font(.headline)
                    .accessibilityLabel(StatisticsEpisodeText.glucose(mgDl, usesMgDl: usesMgDl))
            }
            .foregroundStyle(isSevere ? ConstantsAppColors.urgent : Color(.colorPrimary))
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color(.colorSecondary))
        }
        .accessibilityElement(children: .combine)
    }

    private var chartCard: some View {
        StatisticsCard {
            VStack(spacing: 6) {
                DayGlucoseCurve(points: entries.dayGlucose, interval: interval, cursor: cursor,
                                highlights: (selected.map { [$0] } ?? episodes).map { DateInterval(start: $0.start, end: max($0.start, $0.end)) },
                                showsLimits: true)
                    .frame(height: 200)
                VStack(spacing: 6) {
                    StatisticsDayMarksRow(marks: marks, interval: interval)
                    DayHourLabels()
                }
                .padding(.trailing, DayGlucoseCurve.limitsWidth)
            }
            .accessibilityHidden(true)
        }
    }

    private var marks: [StatisticsDayMark] {
        StatisticsDayMark.make(entries.dayMarks.compactMap { entry in
            switch entry.treatmentType {
            case .Carbs: return (date: entry.date, carbs: entry.rawValue, bolus: 0)
            // A loop's many small doses would hide the meals; they are in the totals.
            case .Insulin where !entry.isSmallBolus: return (date: entry.date, carbs: 0, bolus: entry.rawValue)
            default: return nil
            }
        })
    }

    /// The lowest or highest reading of the chosen episode.
    private var cursor: DayGlucosePoint? {
        guard let selected else { return nil }
        let points = entries.dayGlucose.filter { $0.date >= selected.start && $0.date <= selected.end }
        return selected.kind == .low ? points.min { $0.mgDl < $1.mgDl } : points.max { $0.mgDl < $1.mgDl }
    }

    private var episodesCard: some View {
        StatisticsSection(title: Texts_Common.statisticsDayEpisodes, detail: String(episodes.count)) {
            StatisticsCard {
                ForEach(episodes) { episode in
                    if episode.id != episodes.first?.id { Divider() }
                    Button { selected = selected == episode ? nil : episode } label: {
                        StatisticsEpisodeRow(episode: episode, meal: StatisticsMeal.before(episode, carbs: carbs), usesMgDl: usesMgDl)
                            .opacity(selected == nil || selected == episode ? 1 : 0.5)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var totalsCard: some View {
        StatisticsSection(title: Texts_Common.statisticsDayTotals) {
            StatisticsCard {
                HStack(alignment: .top, spacing: 8) {
                    total(entries.dayTotals.carbs, Texts_TreatmentsView.carbsUnit, Texts_Common.statisticsDayCarbs, ThemeColor.carbsOnBoard)
                    total(entries.dayTotals.bolus, Texts_TreatmentsView.insulinUnit, Texts_Common.statisticsDayBoluses, ThemeColor.insulinOnBoard)
                    total(entries.dayTotals.basal, Texts_TreatmentsView.insulinUnit, Texts_Common.statisticsDayBasal, ConstantsGlucoseChart.basalInjectionTreatmentColor)
                }
            }
        }
    }

    private func total(_ value: Double, _ unit: String, _ title: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(TreatmentTotals.amount(value) + " " + unit)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
            Text(title)
                .font(.footnote)
                .foregroundStyle(Color(.colorSecondary))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Meals and boluses at their time, with the amounts, under the day's curve.
private struct StatisticsDayMarksRow: View {
    let marks: [StatisticsDayMark]
    let interval: DateInterval

    var body: some View {
        GeometryReader { geometry in
            ForEach(marks) { mark in
                VStack(spacing: 1) {
                    Image(systemName: "arrowtriangle.up.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(mark.carbs > 0 ? ThemeColor.carbsOnBoard : ThemeColor.insulinOnBoard)
                    if mark.carbs > 0 {
                        Text(TreatmentTotals.amount(mark.carbs) + " " + Texts_TreatmentsView.carbsUnit)
                            .foregroundStyle(ThemeColor.carbsOnBoard)
                    }
                    if mark.bolus > 0 {
                        Text(TreatmentTotals.amount(mark.bolus) + " " + Texts_TreatmentsView.insulinUnit)
                            .foregroundStyle(ThemeColor.insulinOnBoard)
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: geometry.size.height, alignment: .top)
                .position(x: min(max(geometry.size.width * interval.fraction(of: mark.date), 18), max(18, geometry.size.width - 18)),
                          y: geometry.size.height / 2)
            }
        }
        .frame(height: marks.isEmpty ? 0 : 40)
    }
}

/// The Treatments screen on the day of the sheet.
private struct StatisticsDayEntriesView: View {
    let coreDataManager: CoreDataManager
    let day: Date
    @StateObject private var novoPenDevices = NovoPenDevicesModel()

    var body: some View {
        TreatmentsView(coreDataManager: coreDataManager, novoPenDevices: novoPenDevices, day: day)
    }
}

private struct StatisticsDayChartSection: View {
    let day: Date
    let source: StatisticsChartSource

    var body: some View {
        StatisticsSection(title: Texts_Common.statisticsDayChart) {
            StatisticsCard {
                StatisticsDayChart(day: day, source: source)
            }
        }
    }
}

/// The app's glucose chart for one day, midnight to midnight, with treatments as on Home.
private struct StatisticsDayChart: View {
    let day: Date
    let refreshRevision: Int
    @StateObject private var chartStateManager: GlucoseChartStateManager
    @State private var loadedDay: Date?
    @AppStorage(UserDefaults.Key.renderBasalDownwards.rawValue) private var renderBasalDownwards = true
    @AppStorage(UserDefaults.Key.targetMarkValue.rawValue) private var targetValueInMgDl: Double = 0.0
    @AppStorage("experimentalGlucoseChartStyle") private var glucoseChartStyle = ExperimentalGlucoseChartStyle.points

    init(day: Date, source: StatisticsChartSource) {
        self.day = day
        refreshRevision = source.refreshRevision
        _chartStateManager = StateObject(wrappedValue: GlucoseChartStateManager(coreDataManager: source.coreDataManager, nightscoutSyncManager: source.nightscoutSyncManager))
    }

    var body: some View {
        GeometryReader { geometry in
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
                hoursToShowScalingHours: RootHomeChartRange.twentyFourHours.rawValue,
                glucoseCircleDiameterScalingHours: RootHomeChartRange.twentyFourHours.glucoseCircleDiameterScalingHours,
                showsTreatments: UserDefaults.standard.showTreatmentsOnChart,
                overrideChartHeight: geometry.size.height,
                overrideChartWidth: geometry.size.width,
                highContrast: nil,
                chartState: chartStateManager.state
            )
            .mainChartYAxisContext(renderBasalDownwards: renderBasalDownwards)
            .experimentalPlots(.styleOnly(glucoseChartStyle))
        }
        .frame(height: 240)
        .overlay {
            if loadedDay != day {
                ProgressView()
            }
        }
        .task(id: "\(day.timeIntervalSince1970)-\(refreshRevision)") {
            load()
        }
    }

    @MainActor private func load() {
        let requestedDay = day
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: requestedDay)
        let end = calendar.date(byAdding: .day, value: 1, to: start)?.addingTimeInterval(-1) ?? start.addingTimeInterval(.hours(24) - 1)
        chartStateManager.updateState(endDate: end, startDate: start, refreshCachedData: true,
                                      showTreatments: UserDefaults.standard.showTreatmentsOnChart) { _ in
            loadedDay = requestedDay
        }
    }
}

/// A titled card. The cards inside it draw no background of their own.
private struct StatisticsSection<Content: View>: View {
    let title: String
    let detail: String?
    @ViewBuilder let content: Content

    init(title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color(.colorPrimary))

                Spacer()

                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Color(.colorSecondary))
                        .monospacedDigit()
                }
            }

            content
                .environment(\.isInStatisticsSection, true)
        }
        .statisticsCardBackground()
    }
}

private struct StatisticsSectionKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var isInStatisticsSection: Bool {
        get { self[StatisticsSectionKey.self] }
        set { self[StatisticsSectionKey.self] = newValue }
    }
}

private extension View {
    func statisticsCardBackground() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct StatisticsCard<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.isInStatisticsSection) private var isInSection

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let stack = VStack(alignment: .leading, spacing: 12) { content }
        if isInSection {
            stack.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            stack.statisticsCardBackground()
        }
    }
}

private struct StatisticsEmptyStateView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(Color(.colorTertiary))
            Text(Texts_Common.statisticsNoDataTitle)
                .font(.headline)
                .foregroundStyle(Color(.colorPrimary))
            Text(Texts_Common.statisticsNoDataMessage)
                .font(.subheadline)
                .foregroundStyle(Color(.colorSecondary))
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 220)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
