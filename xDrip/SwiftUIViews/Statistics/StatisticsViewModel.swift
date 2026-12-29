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

/// Loads report analytics and period availability for the Statistics screen.
@MainActor
final class StatisticsViewModel: ObservableObject {
    @Published var range: StatisticsRange = .period(.ninety) {
        didSet {
            guard oldValue != range else { return }
            loadAnalytics()
        }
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
