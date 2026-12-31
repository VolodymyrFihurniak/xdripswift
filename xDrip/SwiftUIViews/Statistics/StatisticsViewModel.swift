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

    static let summaryPage: [StatisticsCardKind] = [.timeInRange, .tightRange, .dayParts, .weekdays, .episodes, .insights,
                                                    .skinTemperature, .sensorAccuracy, .summary, .advanced, .restingHeartRate]
    static let trendsPage: [StatisticsCardKind] = [.agp, .calendar, .trend, .dailyPattern]

    /// Cards in the rows of a wide screen: these pairs stand side by side when they are next to each other.
    static func rows(_ cards: [StatisticsCardKind]) -> [[StatisticsCardKind]] {
        let pairs: [Set<StatisticsCardKind>] = [[.timeInRange, .tightRange], [.trend, .dailyPattern]]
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

    /// Every card of a page in the person's order.
    func arranged(_ page: [StatisticsCardKind]) -> [StatisticsCardKind] {
        var seen = Set<StatisticsCardKind>()
        let known = order.compactMap(StatisticsCardKind.init(rawValue:)).filter { page.contains($0) && seen.insert($0).inserted }
        return known + page.filter { !seen.contains($0) }
    }

    func shown(_ page: [StatisticsCardKind]) -> [StatisticsCardKind] {
        arranged(page).filter { !hidden.contains($0.rawValue) }
    }

    /// Keeps a new order of one page's cards; the other page's order stays.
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
