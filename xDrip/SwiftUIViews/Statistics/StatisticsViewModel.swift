//
//  StatisticsViewModel.swift
//  xdrip
//
//  Created by Paul Plant on 21/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation

/// What the Statistics screen shows: today, one of the rolling periods, or chosen calendar days.
enum StatisticsRange: Hashable {
    case today
    case period(GlucoseReportPeriod)
    case custom(first: Date, last: Date)

    /// The window to analyse, or nil for a rolling period, which is measured back from the time of
    /// the request.
    func window(now: Date, calendar: Calendar = .current) -> GlucoseReportWindow? {
        switch self {
        case .today:
            return GlucoseReportWindow.days(from: now, to: now, now: now, calendar: calendar)
        case .period:
            return nil
        case .custom(let first, let last):
            return GlucoseReportWindow.days(from: first, to: last, now: now, calendar: calendar)
        }
    }
}

/// A card of the Statistics screen that can be moved or hidden (Glucy `StatsLayout`).
enum StatisticsCardKind: String, CaseIterable, Identifiable {
    case timeInRange, tightRange, dayParts, weekdays, episodes, insights, skinTemperature, sensorAccuracy, summary, advanced, restingHeartRate
    case agp, calendar, trend, dailyPattern

    var id: Self { self }

    /// The screen from top to bottom. `tightRange` is a stored name from when it had a card of its own; the time in
    /// range card shows it now.
    static let feed: [StatisticsCardKind] = [.timeInRange, .summary, .insights, .dayParts, .agp, .weekdays, .episodes, .calendar,
                                             .trend, .dailyPattern, .sensorAccuracy, .advanced, .skinTemperature, .restingHeartRate]
    /// Cards that compare days, so one day alone has nothing for them.
    static let acrossDays: Set<StatisticsCardKind> = [.agp, .calendar, .trend, .dailyPattern]

    /// Cards in the rows of a wide screen: these pairs stand side by side when they are next to each other.
    static func rows(_ cards: [StatisticsCardKind]) -> [[StatisticsCardKind]] {
        let pairs: [Set<StatisticsCardKind>] = [[.trend, .dailyPattern]]
        var rows: [[StatisticsCardKind]] = []
        for card in cards {
            if let row = rows.last, row.count == 1, pairs.contains([row[0], card]) {
                rows[rows.count - 1].append(card)
            } else {
                rows.append([card])
            }
        }
        return rows
    }
}

/// The person's order of the cards and the ones they hid. A card the stored order does not know, such
/// as one added by an update, follows the known ones in its default place among them.
struct StatisticsCardLayout: Equatable {
    var order: [String] = []
    var hidden: Set<String> = []

    static let orderKey = "statisticsCardOrder"
    static let hiddenKey = "statisticsHiddenCards"

    init(order: [String] = [], hidden: Set<String> = []) {
        self.order = order
        self.hidden = hidden
    }

    init(defaults: UserDefaults) {
        self.init(order: defaults.stringArray(forKey: Self.orderKey) ?? [],
                  hidden: Set(defaults.stringArray(forKey: Self.hiddenKey) ?? []))
    }

    func save(to defaults: UserDefaults) {
        defaults.set(order, forKey: Self.orderKey)
        defaults.set(hidden.sorted(), forKey: Self.hiddenKey)
    }

    /// The given cards in the person's order.
    func arranged(_ page: [StatisticsCardKind]) -> [StatisticsCardKind] {
        var seen = Set<StatisticsCardKind>()
        let known = order.compactMap(StatisticsCardKind.init(rawValue:)).filter { page.contains($0) && seen.insert($0).inserted }
        return known + page.filter { !seen.contains($0) }
    }

    func shown(_ page: [StatisticsCardKind]) -> [StatisticsCardKind] {
        arranged(page).filter { !hidden.contains($0.rawValue) }
    }

    /// Keeps a new order of the given cards; the order of the others stays.
    mutating func setOrder(_ cards: [StatisticsCardKind]) {
        let moved = Set(cards.map(\.rawValue))
        order = order.filter { !moved.contains($0) } + cards.map(\.rawValue)
    }

    mutating func setShown(_ isShown: Bool, _ card: StatisticsCardKind) {
        if isShown {
            hidden.remove(card.rawValue)
        } else {
            hidden.insert(card.rawValue)
        }
    }
}

/// One zone of the time in range card.
struct GlucoseReportZone: Equatable {
    /// Exact, for the bar.
    let percentage: Double
    /// Whole percent; all zones together are 100.
    let percent: Int
    let minutes: Int

    /// Time that rounds to nothing is still time.
    var percentText: String { percent == 0 && percentage > 0 ? "<1%" : "\(percent)%" }
}

extension GlucoseReportRangeDistribution {
    /// The zones from low to high. The whole numbers of low, in range and high are the ones that the report and Home
    /// show; each end is then shared between its two zones.
    func zones(totalMinutes: Int, splitsEnds: Bool) -> [GlucoseReportZone] {
        let sides = GlucoseRangeDistribution(below: veryLow + low, inRange: target, above: high + veryHigh)
        let percents = sides.wholePercentages, minutes = sides.allocatedUnits(total: totalMinutes)
        guard splitsEnds else {
            return zip(sides.percentages, zip(percents, minutes)).map { GlucoseReportZone(percentage: $0, percent: $1.0, minutes: $1.1) }
        }
        func split(_ values: [Double], side: Int) -> [GlucoseReportZone] {
            let whole = ProportionalIntegerAllocator.allocate(values, total: percents[side])
            let time = ProportionalIntegerAllocator.allocate(values, total: minutes[side])
            return values.indices.map { GlucoseReportZone(percentage: values[$0], percent: whole[$0], minutes: time[$0]) }
        }
        return split([veryLow, low], side: 0)
            + [GlucoseReportZone(percentage: target, percent: percents[1], minutes: minutes[1])]
            + split([high, veryHigh], side: 2)
    }
}

// MARK: - Episodes and the day

/// The episodes of the last days on a grid: a row is a day, a bar an episode at its time of day.
struct StatisticsEpisodeMap {
    /// Rows of the map; a longer period shows its last days.
    static let maximumDays = 14
    /// An episode from this length on counts as a long one.
    static let longMinutes = 60

    struct Bar: Equatable {
        /// Minutes after midnight.
        let start: Double
        let end: Double
        let kind: GlucoseReportEpisode.Kind
        let isSevere: Bool
    }

    struct Row: Equatable, Identifiable {
        let day: Date
        let bars: [Bar]
        var id: Date { day }
    }

    /// The days in the order given. An episode over midnight is in both of its days.
    static func rows(_ episodes: [GlucoseReportEpisode], days: [Date], calendar: Calendar = .current) -> [Row] {
        days.map { date in
            let start = calendar.startOfDay(for: date)
            let following = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
            func minute(_ date: Date) -> Double {
                if date <= start { return 0 }
                if date >= following { return 24 * 60 }
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            }
            let bars = episodes.filter { $0.start < following && $0.end > start }.map {
                Bar(start: minute($0.start), end: minute($0.end), kind: $0.kind, isSevere: $0.isSevere)
            }
            return Row(day: start, bars: bars)
        }
    }
}

/// Carbs eaten at one time.
struct StatisticsMeal: Equatable {
    /// How long before a high a meal may be to be named beside it.
    static let interval: TimeInterval = 3 * 3600
    /// Entries this close together are one meal.
    static let mergeInterval: TimeInterval = 45 * 60

    let date: Date
    let grams: Double

    /// The last meal before a high began; nothing for a low, and nothing when none was entered. `carbs` in any order.
    static func before(_ episode: GlucoseReportEpisode, carbs: [StatisticsMeal]) -> StatisticsMeal? {
        guard episode.kind == .high else { return nil }
        let earlier = carbs.filter {
            $0.grams > 0 && $0.date <= episode.start && episode.start.timeIntervalSince($0.date) <= interval
        }
        guard let last = earlier.map(\.date).max() else { return nil }
        let meal = earlier.filter { last.timeIntervalSince($0.date) <= mergeInterval }
        return StatisticsMeal(date: meal.map(\.date).min() ?? last, grams: meal.reduce(0) { $0 + $1.grams })
    }
}

/// Carbs and boluses taken together, with their amounts under the day's curve.
struct StatisticsDayMark: Equatable, Identifiable {
    /// Entries this close together share one mark, so that the amounts do not cover each other.
    static let mergeInterval: TimeInterval = 75 * 60

    var date: Date
    var carbs: Double
    var bolus: Double
    var id: Date { date }

    /// `entries` in any order: when, grams of carbs, units of bolus.
    static func make(_ entries: [(date: Date, carbs: Double, bolus: Double)]) -> [StatisticsDayMark] {
        var marks: [StatisticsDayMark] = []
        for entry in entries.sorted(by: { $0.date < $1.date }) where entry.carbs > 0 || entry.bolus > 0 {
            if let last = marks.last, entry.date.timeIntervalSince(last.date) <= mergeInterval {
                marks[marks.count - 1].carbs += entry.carbs
                marks[marks.count - 1].bolus += entry.bolus
            } else {
                marks.append(StatisticsDayMark(date: entry.date, carbs: entry.carbs, bolus: entry.bolus))
            }
        }
        return marks
    }
}

/// Loads report analytics and period availability for the Statistics screen.
@MainActor
final class StatisticsViewModel: ObservableObject {
    @Published var range: StatisticsRange = .period(.ninety) {
        didSet {
            guard oldValue != range else { return }
            loadAnalytics()
        }
    }
    @Published var cardLayout = StatisticsCardLayout(defaults: .standard) {
        didSet { cardLayout.save(to: .standard) }
    }
    @Published private(set) var analytics: GlucoseReportAnalytics?
    @Published private(set) var availablePeriods: [GlucoseReportPeriod: Bool] = [:]
    /// The oldest stored reading, the lower bound of the date pickers.
    @Published private(set) var earliestReading: Date?
    @Published private(set) var isLoading = true

    private let statisticsManager: StatisticsManager
    private var analyticsTask: Task<Void, Never>?

    init(statisticsManager: StatisticsManager) {
        self.statisticsManager = statisticsManager
    }

    /// Loads available periods before requesting analytics for the selected range.
    func load() {
        Task {
            isLoading = true
            let availability = await statisticsManager.availableReportPeriods()
            availablePeriods = availability
            earliestReading = await statisticsManager.earliestReadingDate()
            // Today and chosen dates need no coverage, so only a period can become unavailable.
            if case .period(let period) = range, availability[period] != true {
                let fallback = StatisticsRange.period(defaultPeriod(from: availability))
                if fallback != range {
                    range = fallback
                    return
                }
            }
            loadAnalytics()
        }
    }

    func isPeriodAvailable(_ period: GlucoseReportPeriod) -> Bool {
        availablePeriods[period] ?? false
    }

    var selectablePeriods: [GlucoseReportPeriod] {
        GlucoseReportPeriod.allCases.filter { isPeriodAvailable($0) }
    }

    private func loadAnalytics() {
        analyticsTask?.cancel()
        let requestedRange = range
        // Ignored by the manager when a window is set.
        var period = GlucoseReportPeriod.seven
        if case .period(let chosen) = requestedRange { period = chosen }
        var configuration = GlucoseReportConfiguration(
            patientName: UserDefaults.standard.reportPatientName,
            patientID: UserDefaults.standard.reportPatientID,
            period: period,
            aidPeriod: .notIncluded,
            paperSize: UserDefaults.standard.reportPaperSize,
            language: UserDefaults.standard.reportLanguage
        )
        configuration.window = requestedRange.window(now: Date())

        analyticsTask = Task {
            isLoading = true
            let requestedAnalytics = await statisticsManager.reportAnalytics(for: configuration)
            guard !Task.isCancelled, range == requestedRange else { return }
            analytics = requestedAnalytics
            isLoading = false
        }
    }

    private func defaultPeriod(from availability: [GlucoseReportPeriod: Bool]) -> GlucoseReportPeriod {
        [.ninety, .sixty, .thirty, .fourteen, .seven, .oneEighty, .oneYear].first { availability[$0] == true } ?? .seven
    }
}
